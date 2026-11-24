// privacy.ts
// 外部 AI（OpenAI）へ送る前の自由入力の保護（2026-11-24 追加）。
//
// アプリ（iPhone）でも同じ処理をしてから送るが、サーバーでも必ず行う（多重の防御）。
// - 健康に関する数値（心拍・HRV・血圧・体温・酸素・スコア・体重など）は数値を伏せる（「心拍が[数値]」）
// - メールアドレス・電話番号は伏せる
// 言葉の意味（「ドキドキする」「眠れなかった」など）は残す。会話の理解に必要なため。

const HEALTH_TERMS = "(心拍数?|脈拍?|脈|HRV|SDNN|RMSSD|血圧|上の血圧|下の血圧|体温|熱|酸素|SpO2|血中酸素|血糖値?|体重|スコア|緊張度|ストレス値)";
const UNITS = "(bpm|BPM|拍|回\\/分|mmHg|ｍｍHg|ms|ミリ秒|℃|度|%|％|kg|キロ|mg\\/dL|点)";

/** 健康の数値・連絡先を伏せた文章を返す（変えた箇所の数も返す） */
export function redactOutboundText(text: string): { text: string; redactions: number } {
  let n = 0;
  const mask = (re: RegExp, replace: (m: string, ...g: string[]) => string, s: string) =>
    s.replace(re, (...args) => { n += 1; return replace(...(args as [string, ...string[]])); });
  let s = text;
  // メールアドレス・電話番号
  s = mask(/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/g, () => "[メール]", s);
  s = mask(/(?:\+81[- ]?|0)\d{1,4}-\d{1,4}-\d{3,4}|(?<![\d-])0\d{9,10}(?![\d-])/g, () => "[電話番号]", s);
  // 「心拍 120」「血圧は130/80」「HRV:45」のような 項目＋数値
  s = mask(new RegExp(`${HEALTH_TERMS}([はがをも：:= ]*(?:約|およそ)?)[0-9０-９.．/／]+(\\s*${UNITS})?`, "g"),
    (_m, term: string, mid: string) => `${term}${mid}[数値]`, s);
  // 「120bpm」「36.8℃」「98%」のような 数値＋健康の単位（項目名がなくても）
  s = mask(new RegExp(`[0-9０-９]+(?:[.．][0-9０-９]+)?\\s*(bpm|BPM|拍|mmHg|ｍｍHg|ms|ミリ秒|℃|mg\\/dL)`, "g"),
    (_m, unit: string) => `[数値]${unit}`, s);
  return { text: s, redactions: n };
}
