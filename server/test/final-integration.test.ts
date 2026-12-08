// 2026-11-24 最終統合: iPhone の新しい選択肢・改善方法をサーバーの契約で受け付ける
import { test } from "node:test";
import assert from "node:assert/strict";
import { validateInsightRequest } from "../src/contract.ts";
import { validateCheckInRequest } from "../src/checkin.ts";
import { validRequest } from "./fixtures.ts";

test("改善方法: スライドパズル・手のツボ押しのセッションを受け付ける（未知の値は拒否のまま）", () => {
  for (const exercise of ["slide_puzzle", "hand_acupressure"]) {
    const r = validRequest();
    (r.session as { exercise: string }).exercise = exercise;
    assert.equal(validateInsightRequest(r).ok, true, exercise);
  }
  const bad = validRequest();
  (bad.session as { exercise: string }).exercise = "jogging";
  assert.equal(validateInsightRequest(bad).ok, false);
});

test("状況確認: 気持ち「楽しみ」「楽しみだけど不安もある」・気がかり「特にない」を受け付ける", () => {
  const base = { causes: [], body_signals: [], declined: [], asked: [], remaining_slots: [] };
  assert.equal(validateCheckInRequest({ ...base, emotion: "excited" }), null);
  assert.equal(validateCheckInRequest({ ...base, emotion: "mixed", causes: ["none"] }), null);
  assert.notEqual(validateCheckInRequest({ ...base, emotion: "happy" }), null, "未知の値は拒否");
});
