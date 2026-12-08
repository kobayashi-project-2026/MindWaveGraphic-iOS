// 2026-11-24 AI 接続: 構造化された返答（/v1/chat）・状況確認画面（/v1/context-assist step=checkin）・送信前の保護
import { test } from "node:test";
import assert from "node:assert/strict";
import { createHandler, type Env } from "../src/index.ts";
import { buildChatResponsesRequest, validateChatStructured, type ChatRequest } from "../src/chat.ts";
import { buildContextResponsesRequest, generateContextAssist, type ContextAssistRequest } from "../src/context.ts";
import { redactOutboundText } from "../src/privacy.ts";
import { createStubFetch, responsesApiBody, type StubCall } from "../scripts/stub-openai.ts";
import { TOKEN } from "./fixtures.ts";

const ENV: Env = { OPENAI_API_KEY: "sk-test-not-real", CLIENT_TOKENS: TOKEN, OPENAI_TIMEOUT_MS: "200" };

function chatRequest(messages: ChatRequest["messages"]): ChatRequest {
  return {
    schema_version: 1, request_id: "1B2C3D4E-5F60-4718-89AB-CDEF01234567", conversation_id: "AAAAAAAA-BBBB-4CCC-8DDD-EEEEEEEEEEEE",
    locale: "ja-JP", messages, context: { scene: null, measurement: null }, consent: { biometric_context_consented: false, consent_version: 1 },
  };
}

const EMPTY_CHECKIN = { sleep: null, activity: null, condition: null, situation: null, timing: null, emotion: null, tension_level: null,
  causes: [], body_signals: [], support: null, declined: [] };

function structured(overrides: Record<string, unknown> = {}): string {
  return JSON.stringify({ reply: "明日は面接なんだね。ゆっくり吐く呼吸を試してみる？", check_in: EMPTY_CHECKIN,
    suggested_methods: ["breathing214"], proposal: "open_improvement", safety: "none", emotion: "calm", action: "nod", ...overrides });
}

test("構造化: 正しい返答は採用。方法は既知のものだけ・最大 2 つ。緊張の強さは常に null（1223 の基準を AI に決めさせない）", () => {
  const r = validateChatStructured(structured({
    suggested_methods: ["breathing214", "jogging", "slide_puzzle", "hand_acupressure", "breathing214"],
    check_in: { ...EMPTY_CHECKIN, tension_level: 90, situation: "interview_exam", emotion: "happy" },
  }));
  assert.equal(r.ok, true);
  if (!r.ok) return;
  assert.deepEqual(r.value.suggested_methods, ["breathing214", "slide_puzzle"]);
  assert.equal(r.value.check_in.tension_level, null);
  assert.equal(r.value.check_in.situation, "interview_exam");
  assert.equal(r.value.check_in.emotion, null, "未知の値は採用しない");
});

test("構造化: 深刻な症状（seek_help）では方法・操作の提案を出さない。未知の提案・表情は既定値", () => {
  const r = validateChatStructured(structured({ safety: "seek_help", proposal: "go_measure", emotion: "angry", action: "dance" }));
  assert.equal(r.ok, true);
  if (!r.ok) return;
  assert.deepEqual(r.value.suggested_methods, []);
  assert.equal(r.value.proposal, "none");
  assert.equal(r.value.emotion, "calm");
  assert.equal(r.value.action, "nod");
  const unknownProposal = validateChatStructured(structured({ proposal: "start_session_now" }));
  assert.equal(unknownProposal.ok && unknownProposal.value.proposal, "none", "自動実行の提案は受け付けない");
});

test("構造化: JSON でない・空の返答・医療的断定は不採用（アプリは端末内の応答に切り替える）", () => {
  assert.equal(validateChatStructured("ただの文章").ok, false);
  assert.equal(validateChatStructured(structured({ reply: "  " })).ok, false);
  assert.equal(validateChatStructured(structured({ reply: "あなたは不安障害と診断します。" })).ok, false);
});

test("要求: Structured Outputs（strict）・store:false・利用者の発言の健康の数値は伏せて送る", () => {
  const body = buildChatResponsesRequest(chatRequest([{ role: "user", content: "心拍が120bpmで、血圧は130/80です" }]), { model: "m", maxOutputTokens: 600 });
  const format = (body.text as { format: { type: string; name: string; strict: boolean } }).format;
  assert.equal(format.type, "json_schema");
  assert.equal(format.name, "mokorin_chat");
  assert.equal(format.strict, true);
  assert.equal(body.store, false);
  const sent = JSON.stringify(body.input);
  assert.ok(!sent.includes("120") && !sent.includes("130/80"), sent);
  assert.ok(sent.includes("[数値]"));
});

test("送信前の保護: 健康の数値・連絡先を伏せ、気持ちの言葉は残す", () => {
  const r = redactOutboundText("脈拍は98、体温36.8℃、SpO2 97%。不安でドキドキする。連絡は a.b@example.com / 090-1234-5678");
  for (const s of ["98", "36.8", "97", "example.com", "1234"]) assert.ok(!r.text.includes(s), `${s} が残っている: ${r.text}`);
  assert.ok(r.text.includes("不安でドキドキする"));
  assert.ok(r.redactions >= 5);
  assert.equal(redactOutboundText("明日の10時から面接。3回目の練習").text, "明日の10時から面接。3回目の練習", "健康の数値でないものは変えない");
});

test("/v1/chat（スタブ）: 応答に構造化された結果が入り、ログに会話本文を出さない", async () => {
  const logs: Array<Record<string, unknown>> = [];
  const handler = createHandler({ fetchImpl: createStubFetch("ok"), log: (e) => logs.push(e), providerName: "openai-stub" });
  const res = await handler(new Request("https://x.test/v1/chat", {
    method: "POST", headers: { Authorization: `Bearer ${TOKEN}`, "Content-Type": "application/json" },
    body: JSON.stringify(chatRequest([{ role: "user", content: "面接前で緊張して落ち着かない" }])),
  }), ENV);
  assert.equal(res.status, 200);
  const json = await res.json() as { provider: string; reply: { text: string }; result: { suggested_methods: string[]; proposal: string } };
  assert.equal(json.provider, "openai-stub", "スタブはスタブと名乗る");
  assert.ok(json.reply.text.length > 0);
  assert.deepEqual(json.result.suggested_methods, ["breathing478"]);
  assert.equal(json.result.proposal, "open_improvement");
  const logText = JSON.stringify(logs);
  assert.ok(!logText.includes("面接前で緊張"), "ログに本文を出さない");
  assert.equal(logs[0]?.proposal, "open_improvement");
});

test("/v1/chat: 出力上限で途中終了した構造化 JSON は使わない（502 → アプリは端末内の応答）", async () => {
  const truncated: typeof fetch = (async () => Response.json({ ...responsesApiBody('{"reply":"途中'), status: "incomplete",
    incomplete_details: { reason: "max_output_tokens" } })) as typeof fetch;
  const handler = createHandler({ fetchImpl: truncated, log: () => {} });
  const res = await handler(new Request("https://x.test/v1/chat", {
    method: "POST", headers: { Authorization: `Bearer ${TOKEN}`, "Content-Type": "application/json" },
    body: JSON.stringify(chatRequest([{ role: "user", content: "こんにちは" }])),
  }), ENV);
  assert.equal(res.status, 502);
});

function checkinRequest(text: string): ContextAssistRequest {
  return {
    schema_version: 1, request_id: "1B2C3D4E-5F60-4718-89AB-CDEF01234567", conversation_id: "AAAAAAAA-BBBB-4CCC-8DDD-EEEEEEEEEEEE",
    locale: "ja-JP", step: "checkin", messages: [{ role: "user", content: text }],
    current: { scene: null, conditions: [], check_in: { causes: [], body_signals: [], declined: [], asked: ["sleep"], remaining_slots: ["sleep"] }, next_slot: "sleep" },
  };
}

test("/v1/context-assist step=checkin: 緊張の強さを AI に決めさせない・発言の数値を伏せる", async () => {
  const calls: StubCall[] = [];
  const result = await generateContextAssist(checkinRequest("すごく緊張してて心拍110くらい"), {
    apiKey: "sk-test", model: "m", baseUrl: "https://x.test", timeoutMs: 200, maxOutputTokens: 500, fetchImpl: createStubFetch("ok", calls),
  });
  assert.equal(result.result.check_in.tension_level, null);
  assert.equal(result.result.tension_candidate, null);
  assert.ok(!JSON.stringify(calls[0]?.body.input).includes("110"));
  const body = buildContextResponsesRequest(checkinRequest("こんにちは"), { model: "m", maxOutputTokens: 500 });
  // 2026-11-25: step=checkin は専用の短い指示とスキーマ（緊張の強さの項目なし）
  assert.equal((body.text as { format: { name: string } }).format.name, "mokorin_checkin");
  assert.ok(String(body.instructions).includes("状況確認"));
  assert.ok(!JSON.stringify(body.text).includes("tension"), "スキーマに緊張の強さがない");
  assert.equal(body.store, false);
});

test("/v1/chat の推論: 既定は none（出力上限を推論で使い切らない）。CHAT_REASONING_EFFORT で変更できる", async () => {
  for (const [env, expected] of [[{ OPENAI_REASONING_EFFORT: "low" }, { effort: "none" }], [{ OPENAI_REASONING_EFFORT: "low", CHAT_REASONING_EFFORT: "low" }, { effort: "low" }], [{}, undefined]] as const) {
    const calls: StubCall[] = [];
    const handler = createHandler({ fetchImpl: createStubFetch("ok", calls), log: () => {}, providerName: "openai-stub" });
    const res = await handler(new Request("https://x.test/v1/chat", {
      method: "POST", headers: { Authorization: `Bearer ${TOKEN}`, "Content-Type": "application/json" },
      body: JSON.stringify(chatRequest([{ role: "user", content: "こんにちは" }])),
    }), { ...ENV, ...env });
    assert.equal(res.status, 200);
    assert.deepEqual(calls[0]?.body.reasoning, expected);
  }
});

test("2026-11-25 再監査: 病名・服薬・名前・住所・年齢・URL・施設名も伏せる。家族・役割の言葉は残す", () => {
  const r = redactOutboundText("田中さんと面接。うつ病で通院中、睡眠薬を飲んでる。東京都新宿区の20歳。https://example.com 山田病院");
  for (const x of ["田中", "うつ病", "通院", "睡眠薬", "新宿", "20歳", "example.com", "山田病院"]) assert.ok(!r.text.includes(x), `${x}: ${r.text}`);
  assert.ok(r.text.includes("面接"));
  const keep = "お母さんに話した。担任の先生も来る。昨日はあまり眠れなかった";
  assert.equal(redactOutboundText(keep).text, keep);
});

test("step=checkin の専用スキーマ: 緊張の強さの項目がなく、未知の値は使わない", async () => {
  const fake: typeof fetch = (async () => Response.json(responsesApiBody(JSON.stringify({
    reply: "ゆっくり休めなかったのはしんどいね。だいたい何時間くらい眠れた？", answered_current: false,
    check_in: { sleep: null, activity: null, condition: null, situation: "party", timing: null, emotion: null, causes: [], body_signals: [], support: null },
    emotion: "calm", action: "nod",
  }), "gpt-6-luna"))) as typeof fetch;
  const r = await generateContextAssist(checkinRequest("昨日はあまり眠れなかった"), {
    apiKey: "sk-test", model: "m", baseUrl: "https://x.test", timeoutMs: 200, maxOutputTokens: 500, fetchImpl: fake,
  });
  assert.equal(r.result.check_in.sleep, null);
  assert.equal(r.result.check_in.situation, null, "未知の値は使わない");
  assert.equal(r.result.check_in.tension_level, null);
  assert.equal(r.result.needs_clarification, true);
});
