// chat.ts
// 複数往復の AI 相談（POST /v1/chat）。docs/OPENAI_CHAT_ARCHITECTURE.md
//
// 会話状態の方針:
// - 会話履歴はアプリ（iPhone）側が保持し、直近の数往復だけを毎回送る（サーバー・OpenAI には保存しない）
// - OpenAI へは store: false で送る（Responses API の会話保存機能・Conversations API は使わない）
// - 計測データ（生体由来の情報）は既定で受け付けない。利用者の同意と本物の利用者認証が整うまで 403 にする
//
// iOS 側の正本: MindWaveGraphic/MindWaveGraphic/Contracts/ChatContracts.swift

import { CHECKIN_JSON_SCHEMA, normalizeCheckIn, validateCheckInRequest, type CheckInResult } from "./checkin.ts";
import { MOKORIN_ACTIONS, MOKORIN_EMOTIONS } from "./mokorin-shared.ts";
import { redactOutboundText } from "./privacy.ts";
import { SCHEMA_VERSION, type Validation } from "./contract.ts";
import { UpstreamError, upstreamErrorFromResponse } from "./openai.ts";

/** 状況確認画面（ContextCalibrationView / ContextScene）の場面 */
export const CHAT_SCENES = ["calm", "interview", "sports", "important", "work", "other"] as const;
export const CHAT_ROLES = ["user", "assistant"] as const;
export const MEASUREMENT_SOURCES = ["mock", "watch_live", "health_kit", "unavailable"] as const;
export const MEASUREMENT_STATES = ["under_aroused", "optimal_tension", "over_tense"] as const;
export const HRV_STATUSES = ["measured", "missing", "stale", "not_applicable"] as const;
export const BASELINE_STATUSES = ["personal", "provisional", "not_applicable"] as const;

/** 既定の上限（環境変数で変更可能。docs/OPENAI_CHAT_SETUP.md） */
export const CHAT_DEFAULTS = {
  maxMessages: 12,          // 送信できる発言数（直近 6 往復）
  maxUserChars: 500,        // 利用者の1発言の最大文字数
  maxAssistantChars: 1500,  // 過去の AI 発言の最大文字数（履歴として送り返す分）
  maxTotalChars: 8000,      // 履歴全体の最大文字数
  maxReplyChars: 1500,      // AI 返答として受け付ける最大文字数
  maxOutputTokens: 600,     // OpenAI の max_output_tokens（推論トークンを含む）
} as const;

export interface ChatLimits {
  maxMessages: number;
  maxUserChars: number;
  maxAssistantChars: number;
  maxTotalChars: number;
}

export interface ChatMessage {
  role: (typeof CHAT_ROLES)[number];
  content: string;
}

/** 計測の要約（値ではなく分類のみ）。現在は既定で受け付けない */
export interface ChatMeasurementContext {
  source: (typeof MEASUREMENT_SOURCES)[number];
  is_mock: boolean;
  state: (typeof MEASUREMENT_STATES)[number] | null;
  hrv_status: (typeof HRV_STATUSES)[number];
  baseline_status: (typeof BASELINE_STATUSES)[number];
  data_age_seconds: number | null;
}

export interface ChatRequest {
  schema_version: number;
  request_id: string;
  conversation_id: string;
  locale: "ja-JP";
  messages: ChatMessage[];
  context: {
    scene: (typeof CHAT_SCENES)[number] | null;
    measurement: ChatMeasurementContext | null;
    /** 測定前の会話（STEP 0〜6）と AI 相談で本人が答えた内容（列挙値のみ。計測値ではない）。2026-11-17 追加・省略可能 */
    check_in?: Record<string, unknown>;
  };
  consent: { biometric_context_consented: boolean; consent_version: number };
}

export interface ChatUsage {
  input_tokens: number;
  output_tokens: number;
  reasoning_tokens: number;
  total_tokens: number;
}

/** アプリの改善方法（iOS ImprovementMethod の rawValue）。AI が勧めてよいのはこの中だけ */
export const IMPROVEMENT_METHODS = [
  "breathing478", "box", "breathing214", "muscle_relaxation", "stretch", "grounding", "short_break", "worry_sort",
  "opening_practice", "strength_review", "answer_practice", "state_check", "talk_more", "rest", "slide_puzzle", "hand_acupressure",
] as const;
/** AI からアプリへの操作の提案。アプリが検証し、利用者がボタンを押したときだけ画面を開く（自動では実行しない）
 *  none / open_improvement=改善方法を開く / open_checkin=状況確認を開く / go_measure=ホームで計測の準備をすすめる */
export const CHAT_PROPOSALS = ["none", "open_improvement", "open_checkin", "go_measure"] as const;
/** seek_help = 深刻な症状・危険の可能性。アプリは相談先の案内を表示し、改善の提案を出さない */
export const CHAT_SAFETY = ["none", "seek_help"] as const;

/** AI の構造化された返答（2026-11-24 追加。古いアプリは reply.text だけを使う） */
export interface ChatStructuredResult {
  reply: string;
  check_in: CheckInResult;
  suggested_methods: Array<(typeof IMPROVEMENT_METHODS)[number]>;
  proposal: (typeof CHAT_PROPOSALS)[number];
  safety: (typeof CHAT_SAFETY)[number];
  emotion: (typeof MOKORIN_EMOTIONS)[number];
  action: (typeof MOKORIN_ACTIONS)[number];
}

export interface ChatResponse {
  schema_version: number;
  request_id: string;
  conversation_id: string;
  /** "openai" = 実際の OpenAI、"openai-stub" = ローカル開発用スタブ（実際の AI ではない） */
  provider: "openai" | "openai-stub";
  model: string;
  generated_at: string;
  reply: { text: string; truncated: boolean };
  /** 構造化された返答（アプリが検証してから使う） */
  result: ChatStructuredResult;
  usage: ChatUsage | null;
}

/** 返答に含めない医療的断定表現。会話は自然な表現を優先するため、単発インサイトより対象を絞っている */
export const CHAT_PROHIBITED_PHRASES = ["と診断します", "と診断されます", "診断結果", "処方します", "服薬してください"];

const UUID_RE = /^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$/;

function isObject(v: unknown): v is Record<string, unknown> {
  return typeof v === "object" && v !== null && !Array.isArray(v);
}

function extraKeys(obj: Record<string, unknown>, allowed: readonly string[], path: string): string | null {
  const extra = Object.keys(obj).filter((k) => !allowed.includes(k));
  return extra.length > 0 ? `${path} に未知のキー: ${extra.join(",")}` : null;
}

function isOneOf<T extends string>(v: unknown, list: readonly T[]): v is T {
  return typeof v === "string" && (list as readonly string[]).includes(v);
}

function charCount(s: string): number {
  return [...s].length;
}

function validateMeasurement(m: unknown): string | null {
  if (!isObject(m)) return "context.measurement がオブジェクトではない";
  const extra = extraKeys(m, ["source", "is_mock", "state", "hrv_status", "baseline_status", "data_age_seconds"], "context.measurement");
  if (extra) return extra;
  if (!isOneOf(m.source, MEASUREMENT_SOURCES)) return "context.measurement.source が不正";
  if (typeof m.is_mock !== "boolean" || m.is_mock !== (m.source === "mock")) return "context.measurement.is_mock が source と一致しない";
  if (!(m.state === null || isOneOf(m.state, MEASUREMENT_STATES))) return "context.measurement.state が不正";
  if (!isOneOf(m.hrv_status, HRV_STATUSES)) return "context.measurement.hrv_status が不正";
  if (!isOneOf(m.baseline_status, BASELINE_STATUSES)) return "context.measurement.baseline_status が不正";
  const age = m.data_age_seconds;
  if (!(age === null || (typeof age === "number" && Number.isInteger(age) && age >= 0 && age <= 7 * 86400))) {
    return "context.measurement.data_age_seconds が不正";
  }
  return null;
}

/** リクエストの形式検証（同意・計測の可否は handler 側で 403 を返す） */
export function validateChatRequest(body: unknown, limits: ChatLimits): Validation<ChatRequest> {
  const fail = (message: string): Validation<ChatRequest> => ({ ok: false, message });
  if (!isObject(body)) return fail("本文が JSON オブジェクトではない");
  const extra = extraKeys(body, ["schema_version", "request_id", "conversation_id", "locale", "messages", "context", "consent"], "request");
  if (extra) return fail(extra);
  if (body.schema_version !== SCHEMA_VERSION) return fail(`schema_version は ${SCHEMA_VERSION} のみ対応`);
  if (typeof body.request_id !== "string" || !UUID_RE.test(body.request_id)) return fail("request_id は UUID");
  if (typeof body.conversation_id !== "string" || !UUID_RE.test(body.conversation_id)) return fail("conversation_id は UUID");
  if (body.locale !== "ja-JP") return fail("locale は ja-JP のみ対応");

  const messages = body.messages;
  if (!Array.isArray(messages) || messages.length === 0) return fail("messages が空");
  if (messages.length > limits.maxMessages) return fail(`messages は ${limits.maxMessages} 件まで`);
  let total = 0;
  for (const [i, m] of messages.entries()) {
    if (!isObject(m)) return fail(`messages[${i}] がオブジェクトではない`);
    const mExtra = extraKeys(m, ["role", "content"], `messages[${i}]`);
    if (mExtra) return fail(mExtra);
    if (!isOneOf(m.role, CHAT_ROLES)) return fail(`messages[${i}].role が不正`);
    if (typeof m.content !== "string" || m.content.trim().length === 0) return fail(`messages[${i}].content が空`);
    const limit = m.role === "user" ? limits.maxUserChars : limits.maxAssistantChars;
    const n = charCount(m.content);
    if (n > limit) return fail(`messages[${i}].content は ${limit} 文字まで`);
    total += n;
  }
  if (total > limits.maxTotalChars) return fail(`messages の合計は ${limits.maxTotalChars} 文字まで`);
  if ((messages[messages.length - 1] as ChatMessage).role !== "user") return fail("最後の発言は user であること");

  const context = body.context;
  if (!isObject(context)) return fail("context がない");
  const cExtra = extraKeys(context, ["scene", "measurement", "check_in"], "context");
  if (cExtra) return fail(cExtra);
  if (!(context.scene === null || isOneOf(context.scene, CHAT_SCENES))) return fail("context.scene が不正");
  if (context.measurement !== null) {
    const err = validateMeasurement(context.measurement);
    if (err) return fail(err);
  }
  const checkInError = validateCheckInRequest(context.check_in);
  if (checkInError) return fail(checkInError.replace("current.check_in", "context.check_in"));

  const consent = body.consent;
  if (!isObject(consent)) return fail("consent がない");
  const consentExtra = extraKeys(consent, ["biometric_context_consented", "consent_version"], "consent");
  if (consentExtra) return fail(consentExtra);
  if (typeof consent.biometric_context_consented !== "boolean") return fail("consent.biometric_context_consented は bool");
  if (typeof consent.consent_version !== "number" || !Number.isInteger(consent.consent_version) || consent.consent_version < 1) {
    return fail("consent.consent_version が不正");
  }
  return { ok: true, value: body as unknown as ChatRequest };
}

const SCENE_LABELS: Record<(typeof CHAT_SCENES)[number], string> = {
  calm: "安静・日常", interview: "面接・発表前", sports: "試合・大会前",
  important: "大切な予定の前", work: "作業・集中", other: "その他",
};

/** モデルへの指示（もこりんの人格・安全・構造化された返答）。2026-11-24 改訂 */
export const CHAT_INSTRUCTIONS = [
  "あなたはアプリ「Mind Wave Graphic」のキャラクター「もこりん」です。利用者の今の状態を一緒に整理し、合ったセルフケアを選べるように支える相談相手です。",
  "話し方: 親しみやすく自然な日本語（です・ます は使わず、やさしい話し言葉）。1 回の返答は 2〜3 文、120 文字程度まで。読み上げられるため、記号や箇条書きはできるだけ使わない。アプリはそのまま文字を表示するので、Markdown の記号（** や # など）は使わない。",
  "- 利用者の言葉をそのまま繰り返さない（「〇〇なんだね」とおうむ返しで始めない）。書き出しを毎回変える: 共感・ねぎらい・短い感想・すぐ役立つ一言など、状況に合う反応から入る。直前の返答と同じ書き出し・相づち・言い回しを使わない。",
  "必ず守ること:",
  "- 心理状態を断定しない（「あなたは不安障害」「強いストレス状態です」などと言わない）。本人の言葉を受け止め、「〜みたいだね」「〜かもしれないね」と柔らかく言う。不安を煽らない。",
  "- 医療的な診断・病名・薬や治療の指示はしない。体調が心配な相談は医師など専門家への相談をすすめる。",
  "- 深刻な症状（胸の痛み・強い息苦しさ・失神・自傷や命の危険）を示す内容では、safety=seek_help にし、身近な人・医療機関・緊急時は救急（119）への相談を短くやさしく伝える。そのときは方法を勧めない（suggested_methods は空、proposal は none）。",
  "- 入力にない事実を作らない。本人が言っていない予定・気持ち・症状を前提にしない。心拍・HRV・緊張スコアなどの数値は受け取っていないので、数値に触れない・推測しない。文章中の [数値] [メール] [電話番号] はアプリが伏せた部分で、内容を推測しない。",
  "- 測定・改善の開始はアプリの画面で本人が行う。「測定を始めたよ」「結果は〜だった」など、実行や結果を作って言わない。",
  "会話の進め方:",
  "- これまでの会話と「本人が答えた内容」を覚えている前提で話す。分かっていることを聞き直さない。「答えたくない項目」には触れない。",
  "- 本人が言い直した・訂正したときは最新の内容を正とし、古い内容を前提にしない（「発表だったんだね、了解」）。",
  "- 質問は、方法を選ぶのに本当に必要なときだけ最後に 1 つ。分かっていることで十分なら質問せずに提案で終える。毎回質問で終わらない。",
  "- 改善方法を勧めるときは suggested_methods にアプリの方法から最大 2 つ入れ、reply でも理由を一言そえる。方法: breathing478=4-7-8 呼吸, box=ボックス呼吸, breathing214=2-1-4 呼吸（息を長く止めない）, muscle_relaxation=筋弛緩, stretch=肩・首のストレッチ, grounding=グラウンディング, short_break=小休憩, worry_sort=心配ごとの整理, opening_practice=冒頭の練習, strength_review=できたことの振り返り, answer_practice=回答の練習, state_check=今の状態を確かめる, talk_more=もこりんと話して整理, rest=休む, slide_puzzle=スライドパズル（気分転換）, hand_acupressure=手のツボ押し（体のこわばり）。息苦しさがある人に 4-7-8・ボックス呼吸は勧めない。",
  "- proposal: 方法を勧めて、本人が試してみたい様子なら open_improvement。状況がほとんど分からず整理したほうがよいときは open_checkin。本人が測ってみたいと言ったら go_measure。それ以外は none。押すかどうかは本人が決める。",
  "- 改善を終えたあとの感想（「あまり変わらなかった」など）には、ねぎらってから、続ける・別の方法を試す・休むの選択肢を押しつけずに示す。",
  "- check_in には、今回の利用者の発言で本人がはっきり言った項目だけを入れる（前の発言の内容・推測は入れない。例:「何ができる？」から support を決めない）。言っていない項目は null / 空。tension_level は常に null（緊張の強さは本人がアプリの 3 択で答えるため、会話から決めない）。",
  "- emotion はもこりんの表情（happy / calm / sad / sleepy）、action は動作（wave / jump / nod）。返答の雰囲気に合わせる。",
].join("\n");

/** Structured Outputs（strict） */
export const CHAT_JSON_SCHEMA = {
  type: "object",
  additionalProperties: false,
  required: ["reply", "check_in", "suggested_methods", "proposal", "safety", "emotion", "action"],
  properties: {
    reply: { type: "string", description: "もこりんの返答（150 文字程度まで）" },
    check_in: CHECKIN_JSON_SCHEMA,
    suggested_methods: { type: "array", items: { type: "string", enum: [...IMPROVEMENT_METHODS] }, description: "勧める方法（最大 2 つ）" },
    proposal: { type: "string", enum: [...CHAT_PROPOSALS] },
    safety: { type: "string", enum: [...CHAT_SAFETY] },
    emotion: { type: "string", enum: [...MOKORIN_EMOTIONS] },
    action: { type: "string", enum: [...MOKORIN_ACTIONS] },
  },
} as const;

const CHECK_IN_LABELS: Record<string, string> = {
  sleep: "昨夜の睡眠", activity: "今日の活動", condition: "体調", situation: "場面", timing: "出来事の時期",
  emotion: "気持ち", tension_level: "緊張の強さ（本人の評価 0〜100）", causes: "気になること", body_signals: "体の変化", support: "してみたいこと",
};

/** 本人が答えた内容（列挙値）を 1 行にする。分かっている項目がなければ null */
export function buildChatCheckInNote(checkIn: Record<string, unknown> | undefined): string | null {
  if (!checkIn) return null;
  const known: string[] = [];
  for (const [key, label] of Object.entries(CHECK_IN_LABELS)) {
    const v = checkIn[key];
    if (typeof v === "string" || typeof v === "number") known.push(`${label}=${v}`);
    else if (Array.isArray(v) && v.length > 0) known.push(`${label}=${v.join("/")}`);
  }
  const declined = Array.isArray(checkIn.declined) ? (checkIn.declined as string[]) : [];
  if (known.length === 0 && declined.length === 0) return null;
  return `本人が答えた内容（本人の言葉・選択から。計測値ではない）: ${known.join("、") || "なし"}` +
    (declined.length > 0 ? `。答えたくない項目: ${declined.join(",")}` : "");
}

/** 場面・会話の情報・計測の補足（会話の先頭に developer メッセージとして添える） */
export function buildContextNote(req: ChatRequest): string | null {
  const parts: string[] = [];
  if (req.context.scene) parts.push(`利用者が選んだ場面: ${SCENE_LABELS[req.context.scene]}`);
  const checkInNote = buildChatCheckInNote(req.context.check_in);
  if (checkInNote) parts.push(checkInNote);
  const m = req.context.measurement;
  if (m) {
    parts.push(
      `計測の要約（参考情報。医療的な判断に使わない）: source=${m.source}, mock=${m.is_mock}, state=${m.state ?? "不明"}, ` +
      `hrv_status=${m.hrv_status}, baseline_status=${m.baseline_status}, data_age_seconds=${m.data_age_seconds ?? "不明"}`,
    );
    if (m.is_mock) parts.push("この計測はデモ用の Mock データで、利用者本人の計測ではない。");
  }
  return parts.length > 0 ? parts.join("\n") : null;
}

export interface ChatOpenAIConfig {
  apiKey: string;
  model: string;
  baseUrl: string;
  timeoutMs: number;
  maxOutputTokens: number;
  /** 推論の深さ（"none" / "low" など）。未設定ならパラメーター自体を送らない（非推論モデル向け） */
  reasoningEffort?: string;
  fetchImpl: typeof fetch;
}

/** Responses API のリクエスト本文（APIキーは含めない）。会話は input に順番どおり並べる */
export function buildChatResponsesRequest(req: ChatRequest, cfg: Pick<ChatOpenAIConfig, "model" | "maxOutputTokens" | "reasoningEffort">): Record<string, unknown> {
  const input: Array<{ role: string; content: string }> = [];
  const note = buildContextNote(req);
  if (note) input.push({ role: "developer", content: note });
  // 利用者の発言は、健康の数値・連絡先を伏せてから送る（アプリでも伏せている。多重の防御）
  for (const m of req.messages) input.push({ role: m.role, content: m.role === "user" ? redactOutboundText(m.content).text : m.content });
  const body: Record<string, unknown> = {
    model: cfg.model,
    instructions: CHAT_INSTRUCTIONS,
    input,
    text: { format: { type: "json_schema", name: "mokorin_chat", schema: CHAT_JSON_SCHEMA, strict: true } },
    max_output_tokens: cfg.maxOutputTokens,
    // 入出力を OpenAI 側に保存しない（会話履歴はアプリが保持する）
    store: false,
  };
  if (cfg.reasoningEffort) body.reasoning = { effort: cfg.reasoningEffort };
  return body;
}

function num(v: unknown): number {
  return typeof v === "number" && Number.isFinite(v) ? v : 0;
}

/** Responses API の usage を取り出す（利用量の監視用） */
export function extractUsage(json: Record<string, unknown>): ChatUsage | null {
  const u = json.usage;
  if (!isObject(u)) return null;
  const details = isObject(u.output_tokens_details) ? u.output_tokens_details : {};
  return {
    input_tokens: num(u.input_tokens),
    output_tokens: num(u.output_tokens),
    reasoning_tokens: num(details.reasoning_tokens),
    total_tokens: num(u.total_tokens),
  };
}

/** 応答から返答テキストを取り出す。出力上限で途中終了した場合は truncated=true で返す */
export function extractChatText(json: unknown): { text: string; truncated: boolean } {
  if (!isObject(json)) throw new UpstreamError("invalid_upstream_response", "応答が JSON オブジェクトではない");
  let truncated = false;
  if (json.status !== undefined && json.status !== "completed") {
    const reason = isObject(json.incomplete_details) ? json.incomplete_details.reason : undefined;
    if (json.status === "incomplete" && reason === "max_output_tokens") truncated = true;
    else throw new UpstreamError("invalid_upstream_response", `status=${String(json.status)}`);
  }
  const texts: string[] = [];
  const output = Array.isArray(json.output) ? json.output : [];
  for (const item of output) {
    if (!isObject(item) || item.type !== "message" || !Array.isArray(item.content)) continue;
    for (const part of item.content) {
      if (!isObject(part)) continue;
      if (part.type === "refusal") throw new UpstreamError("upstream_refusal", "モデルが応答を拒否");
      if (part.type === "output_text" && typeof part.text === "string") texts.push(part.text);
    }
  }
  const text = texts.join("").trim();
  if (text.length === 0) {
    // 推論だけで出力上限に達した場合など
    throw new UpstreamError("invalid_upstream_response", truncated ? "出力上限で本文が空" : "output_text がない");
  }
  return { text, truncated };
}

/** 表示用に Markdown の強調・見出し記号を取り除く（アプリはそのまま表示するため。2026-11-04 の実通信で ** が返った） */
export function sanitizeChatText(text: string): string {
  return text
    .replace(/\*\*(.+?)\*\*/g, "$1")
    .replace(/__(.+?)__/g, "$1")
    .replace(/^#{1,6}\s+/gm, "")
    .replace(/^\* /gm, "・")
    .replace(/[ \t]+$/gm, "")
    .replace(/\n{3,}/g, "\n\n")
    .trim();
}

/** 返答の検証（長さ・医療的断定表現） */
export function validateChatReply(text: string, maxChars: number = CHAT_DEFAULTS.maxReplyChars): Validation<string> {
  if (charCount(text) > maxChars) return { ok: false, message: `返答が ${maxChars} 文字超` };
  const phrase = CHAT_PROHIBITED_PHRASES.find((p) => text.includes(p));
  if (phrase) return { ok: false, message: "返答に医療的断定表現" };
  return { ok: true, value: text };
}

/** OpenAI のエラー状態をサーバーのエラーへ変換する（応答本文は読まない・ログに出さない） */
export function mapUpstreamStatus(status: number): UpstreamError {
  if (status === 429) return new UpstreamError("upstream_rate_limited", `openai status=${status}`, status);
  if (status === 401 || status === 403) return new UpstreamError("upstream_auth_error", `openai status=${status}`, status);
  return new UpstreamError("upstream_error", `openai status=${status}`, status);
}

/** モデルの構造化された返答の検証と正規化（不正な値は採用しない。返答本文が不正なら全体を不採用） */
export function validateChatStructured(raw: string): Validation<ChatStructuredResult> {
  let v: unknown;
  try { v = JSON.parse(raw); } catch { return { ok: false, message: "構造化された返答が JSON ではない" }; }
  if (!isObject(v)) return { ok: false, message: "構造化された返答がオブジェクトではない" };
  if (typeof v.reply !== "string" || v.reply.trim().length === 0) return { ok: false, message: "reply が空" };
  const reply = validateChatReply(sanitizeChatText(v.reply));
  if (!reply.ok) return { ok: false, message: reply.message };
  const safety = isOneOf(v.safety, CHAT_SAFETY) ? v.safety : "none";
  const methods = Array.isArray(v.suggested_methods)
    ? [...new Set(v.suggested_methods.filter((m): m is (typeof IMPROVEMENT_METHODS)[number] => isOneOf(m, IMPROVEMENT_METHODS)))].slice(0, 2)
    : [];
  const checkIn = normalizeCheckIn(v.check_in);
  checkIn.tension_level = null;  // 緊張の強さは本人の 3 択だけ（1223 の計算式の基準を AI に決めさせない）
  return {
    ok: true,
    value: {
      reply: reply.value,
      check_in: checkIn,
      // 深刻な症状の可能性があるときは、方法・操作の提案を出さない
      suggested_methods: safety === "seek_help" ? [] : methods,
      proposal: safety === "seek_help" ? "none" : (isOneOf(v.proposal, CHAT_PROPOSALS) ? v.proposal : "none"),
      safety,
      emotion: isOneOf(v.emotion, MOKORIN_EMOTIONS) ? v.emotion : "calm",
      action: isOneOf(v.action, MOKORIN_ACTIONS) ? v.action : "nod",
    },
  };
}

/** OpenAI を呼び出して会話の返答を得る */
export async function generateChatReply(
  req: ChatRequest,
  cfg: ChatOpenAIConfig,
): Promise<{ text: string; truncated: boolean; model: string; usage: ChatUsage | null; result: ChatStructuredResult }> {
  const controller = new AbortController();
  // タイムアウトは応答本文の受信完了まで含める
  const timer = setTimeout(() => controller.abort(), cfg.timeoutMs);
  let json: unknown;
  try {
    let response: Response;
    try {
      response = await cfg.fetchImpl(`${cfg.baseUrl.replace(/\/$/, "")}/responses`, {
        method: "POST",
        headers: { "Content-Type": "application/json", Authorization: `Bearer ${cfg.apiKey}` },
        body: JSON.stringify(buildChatResponsesRequest(req, cfg)),
        signal: controller.signal,
      });
    } catch {
      if (controller.signal.aborted) throw new UpstreamError("upstream_timeout", `timeout after ${cfg.timeoutMs}ms`);
      throw new UpstreamError("upstream_error", "network error");
    }
    if (!response.ok) throw await upstreamErrorFromResponse(response);
    try {
      json = await response.json();
    } catch {
      if (controller.signal.aborted) throw new UpstreamError("upstream_timeout", `timeout after ${cfg.timeoutMs}ms (body)`);
      throw new UpstreamError("invalid_upstream_response", "応答が JSON ではない");
    }
  } finally {
    clearTimeout(timer);
  }
  const extracted = extractChatText(json);
  // 出力上限で途中終了した JSON は使わない（不完全な操作の提案を実行しないため）
  if (extracted.truncated) throw new UpstreamError("invalid_upstream_response", "出力上限で返答が途中で終了");
  const validated = validateChatStructured(extracted.text);
  if (!validated.ok) throw new UpstreamError("invalid_upstream_response", validated.message);
  const res = json as Record<string, unknown>;
  return {
    text: validated.value.reply,
    result: validated.value,
    truncated: false,
    model: typeof res.model === "string" ? res.model : cfg.model,
    usage: extractUsage(res),
  };
}
