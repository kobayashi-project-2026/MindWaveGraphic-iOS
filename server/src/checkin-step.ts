// checkin-step.ts
// 1033 の状況確認画面（POST /v1/context-assist、step=checkin）専用の、短い指示と構造化出力。2026-11-25。
//
// 旧来の会話型の状況整理（tension / scene / condition / review）の長い指示を使わず、
// 「今の質問への自由な答えを理解して短く返す」ことだけに絞る（入力トークンと応答時間を減らす）。
// - 緊張の強さ（1223 の Q0）はスキーマに含めない（AI は扱えない）
// - 本人がはっきり言ったことだけを入れる。分からなければ null / 空

import { ACTIVITY, BODY, CAUSES, CONDITION, EMOTION, SITUATION, SLEEP, SUPPORT, TIMING, normalizeCheckIn, type CheckInResult } from "./checkin.ts";
import { MOKORIN_ACTIONS, MOKORIN_EMOTIONS } from "./mokorin-shared.ts";

/** 画面の選択肢の意味（AI が値を選ぶため。今尋ねている項目のものだけを送る） */
const VALUE_LABELS: Record<string, Record<string, string>> = {
  sleep: { under_3h: "3時間未満", "3_5h": "3〜5時間", "5_7h": "5〜7時間", "7_9h": "7〜9時間", over_9h: "9時間以上", unknown: "覚えていない" },
  activity: { exercised: "運動した", light: "軽く動いた", usual: "普段通り", little: "ほとんど動いていない" },
  condition: { energetic: "元気", slightly_tired: "少し疲れ", very_tired: "かなり疲れ", sluggish: "だるい", unwell: "体調が悪い" },
  situation: { interview_exam: "面接・就職活動・試験", presentation: "発表・プレゼン", communication: "人と会う", important_event: "大切な予定", other: "特に決まっていない" },
  emotion: { excited: "楽しみ", tense: "緊張", anxious: "不安", mixed: "楽しみだけど不安", unsure: "分からない" },
  causes: { failure: "失敗が不安", speaking: "うまく話せるか", others_view: "周りの目", outcome: "結果", unknown: "理由は分からない", none: "特にない" },
  support: { calm_down: "深呼吸でリラックス", organize: "不安を整理", refresh: "気分転換", confidence: "自信をつけたい" },
};
/** アプリの CheckInSlot → check_in のキー */
const SLOT_KEY: Record<string, string> = {
  sleep: "sleep", activity: "activity", condition: "condition", situation: "situation", emotion: "emotion", cause: "causes", support: "support",
};
const SLOT_NAME: Record<string, string> = {
  sleep: "昨日の睡眠時間", activity: "今日の活動", condition: "今の体調", situation: "これからの予定", emotion: "予定についての気持ち",
  cause: "一番気になっていること", support: "してみたいサポート",
};

export const CHECKIN_STEP_INSTRUCTIONS = [
  "あなたはアプリ Mind Wave Graphic のキャラクター「もこりん」。測定前の状況確認で、画面が質問と選択肢を順番に出している。利用者が選択肢の代わりに話した言葉を理解して、短く返す。",
  "reply（1〜2 文・60 文字程度・やさしい話し言葉）:",
  "- 利用者の言葉をそのまま繰り返さない。「〜なんだね」で始めない。ねぎらい・共感・短い感想など、毎回ちがう自然な反応にする。",
  "- 今の質問に答えていたら、受け止めるだけにして質問しない（次の質問は画面が出す）。",
  "- 選択肢を決めるのに足りないときは、足りない点だけを 1 つ聞く（例: 時間が分からない睡眠 →「だいたい何時間くらいだった？」）。",
  "- 答えではない話・質問には短く答えてから、今の質問にやさしく戻す。",
  "- 気持ちや体調を断定しない。診断しない。胸の痛み・強い息苦しさなど深刻な症状には、近くの人や医療機関・救急への相談を短く伝える。",
  "check_in（今回の発言から、本人がはっきり言ったことだけ。推測しない。分からなければ null / 空）:",
  "- 前の発言の内容は入れない。言っていない項目を埋めない。",
  "- sleep は時間が分かるときだけ（「あまり眠れなかった」「寝不足」だけなら null）。unknown は「覚えていない」と言ったときだけ。emotion の unsure・causes の unknown・body_signals の unsure も、本人がそう言ったときだけ。",
  "- answered_current は、今の質問の値を check_in に入れたときだけ true。",
].join("\n");

const nullableEnum = (values: readonly string[]) => ({ type: ["string", "null"], enum: [...values, null] });

/** Structured Outputs（strict）。緊張の強さの項目はない */
export const CHECKIN_STEP_SCHEMA = {
  type: "object",
  additionalProperties: false,
  required: ["reply", "answered_current", "check_in", "emotion", "action"],
  properties: {
    reply: { type: "string" },
    answered_current: { type: "boolean" },
    check_in: {
      type: "object",
      additionalProperties: false,
      required: ["sleep", "activity", "condition", "situation", "timing", "emotion", "causes", "body_signals", "support"],
      properties: {
        sleep: nullableEnum(SLEEP), activity: nullableEnum(ACTIVITY), condition: nullableEnum(CONDITION),
        situation: nullableEnum(SITUATION), timing: nullableEnum(TIMING), emotion: nullableEnum(EMOTION),
        causes: { type: "array", items: { type: "string", enum: [...CAUSES] } },
        body_signals: { type: "array", items: { type: "string", enum: [...BODY] } },
        support: nullableEnum(SUPPORT),
      },
    },
    emotion: { type: "string", enum: [...MOKORIN_EMOTIONS] },
    action: { type: "string", enum: [...MOKORIN_ACTIONS] },
  },
} as const;

/** 今の質問と分かっていること（短く） */
export function buildCheckinStepNote(checkIn: Record<string, unknown> | undefined, nextSlot: unknown): string {
  const slot = typeof nextSlot === "string" ? nextSlot : "";
  const key = SLOT_KEY[slot];
  const parts: string[] = [];
  if (key && SLOT_NAME[slot]) {
    const values = Object.entries(VALUE_LABELS[key] ?? {}).map(([v, l]) => `${v}=${l}`).join(", ");
    parts.push(`今の質問: ${SLOT_NAME[slot]}（check_in.${key}: ${values}）`);
  } else {
    parts.push("今の質問: なし");
  }
  if (checkIn) {
    const known = Object.keys(SLOT_KEY).map((s) => SLOT_KEY[s]!).filter((k) => {
      const v = checkIn[k];
      return (typeof v === "string") || (Array.isArray(v) && v.length > 0);
    });
    if (known.length > 0) parts.push(`回答済み（聞き直さない）: ${known.join(", ")}`);
  }
  return parts.join("\n");
}

export interface CheckinStepResult {
  reply: string;
  answered_current: boolean;
  check_in: CheckInResult;
  emotion: (typeof MOKORIN_EMOTIONS)[number];
  action: (typeof MOKORIN_ACTIONS)[number];
}

/** モデル出力の正規化（未知の値は使わない。緊張の強さは常に null） */
export function normalizeCheckinStep(v: Record<string, unknown>): CheckinStepResult | null {
  if (typeof v.reply !== "string" || v.reply.trim().length === 0) return null;
  const checkIn = normalizeCheckIn(v.check_in);
  checkIn.tension_level = null;
  checkIn.declined = [];
  return {
    reply: v.reply.trim(),
    answered_current: v.answered_current === true,
    check_in: checkIn,
    emotion: (MOKORIN_EMOTIONS as readonly string[]).includes(v.emotion as string) ? (v.emotion as CheckinStepResult["emotion"]) : "calm",
    action: (MOKORIN_ACTIONS as readonly string[]).includes(v.action as string) ? (v.action as CheckinStepResult["action"]) : "nod",
  };
}
