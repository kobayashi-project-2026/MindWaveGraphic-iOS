// dev-server.ts
// Worker（src/index.ts）を Node の http サーバーで動かすローカル開発用サーバー（wrangler 不要）。
//
//   node scripts/dev-server.ts                # .dev.vars / 環境変数の OPENAI_API_KEY で実際に OpenAI を呼ぶ
//   node scripts/dev-server.ts --stub-openai  # OpenAI を呼ばずスタブ応答（APIキー不要・課金なし）
//
// PORT（既定 8787）で待ち受ける。iOS シミュレーターからは http://127.0.0.1:8787 で接続できる。

import { createServer } from "node:http";
import { existsSync, readFileSync } from "node:fs";
import { createHandler, type Env } from "../src/index.ts";
import { createStubFetch, type StubMode } from "./stub-openai.ts";
import { resolveListenHost } from "./dev-host.ts";

function loadDevVars(): Record<string, string> {
  const path = new URL("../.dev.vars", import.meta.url);
  if (!existsSync(path)) return {};
  const vars: Record<string, string> = {};
  for (const line of readFileSync(path, "utf8").split("\n")) {
    const m = /^\s*([A-Z0-9_]+)\s*=\s*(.*)\s*$/.exec(line);
    if (m && m[1] && m[2] !== undefined && !line.trim().startsWith("#")) vars[m[1]] = m[2];
  }
  return vars;
}

const useStub = process.argv.includes("--stub-openai");
const fileVars = loadDevVars();
const env: Env = {
  OPENAI_API_KEY: process.env.OPENAI_API_KEY ?? fileVars.OPENAI_API_KEY,
  OPENAI_MODEL: process.env.OPENAI_MODEL ?? fileVars.OPENAI_MODEL,
  OPENAI_BASE_URL: process.env.OPENAI_BASE_URL ?? fileVars.OPENAI_BASE_URL,
  OPENAI_TIMEOUT_MS: process.env.OPENAI_TIMEOUT_MS ?? fileVars.OPENAI_TIMEOUT_MS,
  CLIENT_TOKENS: process.env.CLIENT_TOKENS ?? fileVars.CLIENT_TOKENS,
  OPENAI_REASONING_EFFORT: process.env.OPENAI_REASONING_EFFORT ?? fileVars.OPENAI_REASONING_EFFORT,
  OPENAI_CHAT_MODEL: process.env.OPENAI_CHAT_MODEL ?? fileVars.OPENAI_CHAT_MODEL,
  CHAT_MAX_OUTPUT_TOKENS: process.env.CHAT_MAX_OUTPUT_TOKENS ?? fileVars.CHAT_MAX_OUTPUT_TOKENS,
  CHAT_MAX_MESSAGES: process.env.CHAT_MAX_MESSAGES ?? fileVars.CHAT_MAX_MESSAGES,
  CHAT_MAX_USER_CHARS: process.env.CHAT_MAX_USER_CHARS ?? fileVars.CHAT_MAX_USER_CHARS,
  CHAT_MAX_TOTAL_CHARS: process.env.CHAT_MAX_TOTAL_CHARS ?? fileVars.CHAT_MAX_TOTAL_CHARS,
  CHAT_ALLOW_MEASUREMENT_CONTEXT: process.env.CHAT_ALLOW_MEASUREMENT_CONTEXT ?? fileVars.CHAT_ALLOW_MEASUREMENT_CONTEXT,
  RATE_LIMIT_PER_MINUTE: process.env.RATE_LIMIT_PER_MINUTE ?? fileVars.RATE_LIMIT_PER_MINUTE,
  CONTEXT_REASONING_EFFORT: process.env.CONTEXT_REASONING_EFFORT ?? fileVars.CONTEXT_REASONING_EFFORT,
  CONTEXT_MAX_OUTPUT_TOKENS: process.env.CONTEXT_MAX_OUTPUT_TOKENS ?? fileVars.CONTEXT_MAX_OUTPUT_TOKENS,
  CHAT_REASONING_EFFORT: process.env.CHAT_REASONING_EFFORT ?? fileVars.CHAT_REASONING_EFFORT,
};

// 実通信の件数の上限（ローカル開発用。2026-11-25）。REAL_REQUEST_BUDGET=N で、OpenAI へ送る件数を N 件までにする。
// 上限に達したら OpenAI へ送らず 429 を返す（アプリ・スクリプトのどちらから来ても数える）。未設定なら上限なし
const realBudget = process.env.REAL_REQUEST_BUDGET !== undefined ? Number(process.env.REAL_REQUEST_BUDGET) : null;
let realSent = 0;
const usageTotals = { input: 0, output: 0, reasoning: 0 };
// 料金（gpt-6-luna、100 万トークンあたり USD。公式の料金表 2026-11-24 確認）。キャッシュ入力は考慮しない（上限側）
const PRICE_INPUT = Number(process.env.PRICE_INPUT ?? 0.10);
const PRICE_OUTPUT = Number(process.env.PRICE_OUTPUT ?? 0.50);
const budgetedFetch: typeof fetch = (async (input: RequestInfo | URL, init?: RequestInit) => {
  if (realBudget !== null && realSent >= realBudget) {
    console.warn(`[dev-server] 実通信の上限 ${realBudget} 件に達したため OpenAI へ送りません`);
    return new Response(JSON.stringify({ error: { message: "local budget reached", type: "rate_limit_exceeded" } }), { status: 429 });
  }
  realSent += 1;
  console.warn(`[dev-server] OpenAI へ送信 ${realSent}${realBudget !== null ? `/${realBudget}` : ""} 件目`);
  return fetch(input, init);
}) as typeof fetch;
/** 利用量を合計して表示する（会話本文・キーは出さない。ハンドラーのログは分類とトークン数だけ） */
function logWithUsage(entry: Record<string, unknown>) {
  console.log(JSON.stringify(entry));
  const i = Number(entry.input_tokens ?? 0), o = Number(entry.output_tokens ?? 0), r = Number(entry.reasoning_tokens ?? 0);
  if (i || o) {
    usageTotals.input += i; usageTotals.output += o; usageTotals.reasoning += r;
    const cost = (usageTotals.input * PRICE_INPUT + usageTotals.output * PRICE_OUTPUT) / 1_000_000;
    console.warn(`[dev-server] 利用量の合計: 入力 ${usageTotals.input} / 出力 ${usageTotals.output}（推論 ${usageTotals.reasoning}）トークン・概算 $${cost.toFixed(6)}`);
  }
}

if (useStub) {
  // スタブ時は実キーを使わない（誤って課金リクエストを送らないため）
  env.OPENAI_API_KEY = "stub-key-not-a-real-secret";
  console.warn("[dev-server] STUB MODE: OpenAI へは送信しません（STUB_OPENAI_MODE=%s）", process.env.STUB_OPENAI_MODE ?? "ok");
}
if (!useStub && env.OPENAI_API_KEY) {
  console.warn("[dev-server] REAL MODE: OpenAI API へ実際に送信します（API 利用料が発生します）。モデル=%s", env.OPENAI_CHAT_MODEL || env.OPENAI_MODEL || "gpt-6-luna");
}
if (!env.CLIENT_TOKENS) {
  console.warn("[dev-server] CLIENT_TOKENS が未設定のため /v1/insights は全て 401 になります");
}

const handler = createHandler({
  fetchImpl: useStub ? createStubFetch((process.env.STUB_OPENAI_MODE as StubMode) ?? "ok") : budgetedFetch,
  log: logWithUsage,
  // スタブ時は provider を "openai-stub" にし、アプリ側で「実際のAIではない」と表示させる
  providerName: useStub ? "openai-stub" : "openai",
});

const port = Number(process.env.PORT ?? 8787);
// 待ち受けアドレス（既定 127.0.0.1。LAN は DEV_LAN_ACCESS=1 と HOST=<プライベート IP> の明示時のみ）
const listen = resolveListenHost(process.env);
if ("error" in listen) {
  console.error(`[dev-server] ${listen.error}`);
  process.exit(1);
}
if (listen.lan) {
  console.warn("[dev-server] LAN MODE: 同じネットワークの機器から http（暗号化なし）で接続できます。信頼できる Wi-Fi でのみ使い、終わったら停止してください。CLIENT_TOKENS は定期的に変更してください");
  console.warn(`[dev-server] iPhone（Debug ビルド）の Xcode スキームに MW_INSIGHT_BASE_URL=http://${listen.host}:${process.env.PORT ?? 8787} を設定してください`);
}
createServer(async (req, res) => {
  const chunks: Buffer[] = [];
  for await (const chunk of req) chunks.push(chunk as Buffer);
  const body = Buffer.concat(chunks);
  const headers = new Headers();
  for (const [k, v] of Object.entries(req.headers)) if (typeof v === "string") headers.set(k, v);
  const request = new Request(`http://${listen.host}:${port}${req.url ?? "/"}`, {
    method: req.method,
    headers,
    body: req.method === "GET" || req.method === "HEAD" ? undefined : body,
  });
  const response = await handler(request, env);
  const out = Buffer.from(await response.arrayBuffer());
  // 実通信テストの確認用（架空のデータだけで使う）: DEV_SHOW_REPLY_TEXT=1 のとき、AI の返答と構造化された結果をこの端末に表示する。
  // 既定では表示しない（会話本文をログに残さない）。ファイルには書かない
  if (process.env.DEV_SHOW_REPLY_TEXT === "1" && response.status === 200 && req.url !== "/v1/health") {
    try {
      const j = JSON.parse(out.toString("utf8"));
      console.warn(`[dev-server][reply] ${req.url} ${JSON.stringify({ provider: j.provider, model: j.model, reply: j.reply?.text ?? j.result?.reply, result: j.result, usage: j.usage })}`);
    } catch { /* 表示しない */ }
  }
  res.writeHead(response.status, Object.fromEntries(response.headers.entries()));
  res.end(out);
}).listen(port, listen.host, () => {
  console.log(`[dev-server] listening on http://${listen.host}:${port} (stub=${useStub}${listen.lan ? ", lan=true" : ""})`);
});
