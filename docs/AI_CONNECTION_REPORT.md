# もこりんの AI（OpenAI）接続の報告（2026-11-24〜25）

ブランチ `integration/team-sync-20261124`（e3ec9c5 の続き。ローカルのみ・push なし）。
維持したもの: 1033 の UI・1223 の計算式（差分なし）・Haruka のグラフィック・Apple Watch 連携・呼吸法/パズル/ツボ押し・再測定と履歴。

## 1. どこが本物の AI で、どこが固定応答・スタブか

| 場所 | 実際の AI（OpenAI） | 固定応答・端末内 | スタブ（開発用） |
|---|---|---|---|
| AI 相談（AIChatView → POST /v1/chat） | 同意＋サーバー設定があるとき返答・読み取り・方法の提案・操作の提案 | 未同意・未設定・通信失敗・深刻な症状の言葉のとき（`LocalChatResponder`・相談先の案内） | `npm run dev:stub` のとき（返答に「スタブ応答・実際のAIではありません」と表示） |
| 状況確認画面（1033）の自由入力・音声（→ POST /v1/context-assist step=checkin） | 同意＋設定があるとき、発言の理解と返答（**今回接続**） | 選択肢の回答・STEP 3.5（3 択）・深刻な症状・未同意・失敗時（`CheckInExtractor` のキーワード） | 同上 |
| 状況確認の質問・選択肢・順番 | 使わない（1033 の固定の質問） | 固定（`CheckInQuestionnaire`） | — |
| 改善方法の推薦 | AI 相談の返答が勧めた方法（アプリで検証） | 端末内の規則 `MokorinMethodAdvisor`（AI の提案がないとき） | スタブはキーワードで方法を返す |
| 改善後の振り返り（/v1/insights） | 同意があるときだけ（既存） | 端末内の `LocalMindWaveAIEngine` | — |
| 結果の説明（もこりんと結果を見る） | 自由な質問は AI 相談と同じ経路 | 結果の説明自体は端末内（計測値を外へ出さない） | — |
| 音声認識・読み上げ | 端末内（Apple の Speech・AVSpeechSynthesizer）。AI の返答を読み上げる | — | — |
| 急性緊張スコア（1223） | **AI は一切使わない**（計算はアプリ内） | — | — |

画面では返答ごとに出どころを表示する（AI 相談: 「OpenAI（モデル名）」「スタブ応答」「端末内」／状況確認: 「AI（OpenAI）」「スタブ（実際のAIではありません）」「端末内」）。

## 2. 接続前にあった問題

1. **APIキーの有効期限切れ**: `server/.dev.vars` の OPENAI_API_KEY（sk-proj- 形式・値は表示していない）は OpenAI から `expired_secret_key`（401）。実通信は不可能な状態だった（モデル一覧 GET /v1/models の確認で判明。課金なし）
2. AI 相談の返答が**自由な文章だけ**で、アプリへの操作の提案・読み取った内容を構造化して返していなかった（推薦は端末内の規則だけ）
3. 1033 の新しい状況確認画面は**外部 AI に未接続**（自由入力は端末内のキーワードだけ）。旧来の会話型の画面用 API（/v1/context-assist）は残っていたが、新しい画面の流れ（固定の質問）に合っていなかった
4. AI 相談で深刻な症状の言葉も外部 AI へ送っていた（返答は AI 任せ）
5. 自由入力の健康の数値（「心拍 120」など）をそのまま外部へ送っていた
6. 会話の読み取り（/v1/context-assist）が緊張の強さ（0〜100）を推定する指示のままで、1223 の「Q0 は本人の 3 択だけ」と矛盾していた

## 3. 今回の変更

### サーバー（server/）
| ファイル | 内容 |
|---|---|
| `src/chat.ts` | /v1/chat を Structured Outputs（strict, `mokorin_chat`）に。返答・読み取り（check_in）・勧める方法（アプリの方法の列挙値のみ・最大 2）・操作の提案（none / open_improvement / open_checkin / go_measure）・安全（none / seek_help）・表情。もこりんの人格の指示を改訂（断定しない・診断しない・短い・繰り返さない・捏造しない・測定や改善を実行したと言わない）。検証: 未知の値は捨てる、seek_help では方法・提案を出さない、**tension_level は常に null**、出力上限で途中終了した JSON は使わない |
| `src/context.ts` | step `checkin`（1033 の状況確認画面用）を追加。今の質問に答えていれば短い受け止めだけ、答えていなければ短く返して話を戻す。step=checkin では緊張の強さを常に null |
| `src/privacy.ts`（新規） | 外部へ送る前の保護: 健康の数値（心拍・血圧・体温・SpO2・スコア等）とメール・電話番号を伏せる。/v1/chat・/v1/context-assist の利用者の発言に適用 |
| `src/mokorin-shared.ts`（新規） | 表情・動作の許可値（共有） |
| `src/index.ts` | 応答に `result`（構造化）を追加。ログは分類（提案・安全・方法の数・トークン数）だけで本文は出さない |
| `scripts/stub-openai.ts` | スタブも構造化された返答を返す（キーワードによる機械的なもの） |
| `scripts/smoke.ts` | `--scenario ai`（状況確認 1 件＋AI 相談 3 往復＝最大 4 件・架空の内容）。実通信は `--allow-real` がない限り送らない。件数の上限 `--budget` |
| `test/ai-structured.test.ts`（新規） | 8 件 |

### アプリ（iOS）
| ファイル | 内容 |
|---|---|
| `Contracts/ChatContracts.swift` | `ChatStructuredResultDTO`・`ChatAIProposal.validated`（アプリでも検証: 未知の方法・操作は使わない、最大 2、seek_help では出さない） |
| `Chat/OutboundTextGuard.swift`（新規） | 送信前の保護（サーバーと同じ規則） |
| `Chat/ChatViewModel.swift` | AI の読み取りで会話の記録を更新（取り消すと一緒に消える。緊張の強さは使わない）、AI が勧めた方法をおすすめに（出どころ AI / スタブ / 規則を区別）、深刻な症状の言葉は外部へ送らず相談先を案内、送る文章を保護 |
| `Chat/AIChatView.swift` | おすすめの出どころの表示、相談先のカード、操作の提案のボタン（状況確認を開く・ホームへ）。**押したときだけ**画面を開く。AI の表情・動作をもこりんに反映 |
| `Navigation/AppModalDestinationView.swift`・`App/AppFlowState.swift`・`GuideFlowView.swift` | 「改善方法を見る」で選んだ方法を改善の画面で選んだ状態にする（開始は本人が「開始」） |
| `Mokorin/CheckInAIService.swift`（新規） | 状況確認画面の自由入力を /v1/context-assist（step=checkin）へ。同意・設定があるときだけ。STEP 3.5 の質問中・深刻な症状は送らない。失敗は端末内 |
| `Mokorin/CheckInQuestionnaire.swift`・`Authentication/ContextCalibrationView.swift` | AI の読み取りを検証して記録、AI の返答を表示（出どころ付き）、考え中の表示、答えたあとは返答を少し残してから次の質問へ |
| `Tests/MindWaveCoreTests/AIConnectionTests.swift`（新規） | 8 件 |

### 操作の安全
- AI が返すのは「提案」だけ。アプリが列挙値で検証し、ボタンを表示する。測定（ホームの「計測開始」＋計測前の確認）と改善（「開始」）は本人が押す
- 1223 の計算式（`MWAcuteTensionEngine`）・Q0（STEP 3.5 の 3 択）は AI から変更できない（サーバーとアプリの両方で緊張の強さを捨てる）

## 4. モデル

| 候補 | 料金（100 万トークンあたり、入力 / 出力） | 速度 | 判断 |
|---|---|---|---|
| **gpt-6-luna（採用）** | $0.10 / $0.50（キャッシュ入力 $0.01） | 公式の速度評価「fast」。11-04 の実通信で 1 往復 約 2〜4 秒 | 最も安価。Structured Outputs 対応。11-04 の実通信で日本語の自然さ・スキーマの一致を確認済み。推論 none〜max（短い返答のため low / none） |
| gpt-6.2 Sol | Luna より高価（公式で「知能とコストのバランス」） | — | 返答の質が足りないときの候補。`OPENAI_CHAT_MODEL` で切り替え |

設定: `OPENAI_MODEL`（既定 gpt-6-luna）、`OPENAI_CHAT_MODEL`（AI 相談・状況確認。空なら OPENAI_MODEL）、`OPENAI_REASONING_EFFORT`（low）、`CONTEXT_REASONING_EFFORT`、`CHAT_MAX_OUTPUT_TOKENS`（600）、`OPENAI_TIMEOUT_MS`（15000）、`RATE_LIMIT_PER_MINUTE`（20）。
**アカウントで実際に使えるモデルの確認は、新しいキーで行う必要がある**（今のキーは期限切れのため一覧を取得できなかった）。

## 5. APIキー

| 項目 | 状態 |
|---|---|
| 置き場所 | `server/.dev.vars`（Git 管理外・権限 600・コミット履歴なし） |
| OPENAI_API_KEY | **期限切れ**（`expired_secret_key`）。Mind Wave Graphic 専用のキーを新しく発行して置き換える必要がある |
| CLIENT_TOKENS | 設定あり（アプリ ⇔ サーバーの認証） |
| Swift コード・Git・ログ・スクリーンショット | キーは含まれていない（`scripts/check-secrets.sh` 問題なし） |

## 6. 接続結果

| 区分 | 内容 | 結果 |
|---|---|---|
| **スタブ**（実際の AI ではない） | サーバーの自動テスト 89 件 | 全件成功 |
| **スタブ** | iOS の自動テスト（偽のクライアント） | 295 / 295 成功 |
| **スタブ** | `smoke.ts --scenario ai`（状況確認 1 件＋相談 3 往復） | 4 件すべて 200、スキーマ一致（スタブはキーワードだけで、4 時間の睡眠は読み取れない＝「要確認」。実際の AI の確認が必要） |
| **スタブ** | シミュレーターのアプリ → 自前サーバー（8788）: AI 相談 2 往復・状況確認の自由入力 1 件 | 返答・出どころの表示（スタブ）・おすすめ（スタブの提案）・状況確認で睡眠を記録して次の質問へ |
| **実際の OpenAI** | — | **未実施**（キーが期限切れ。新しいキーと承認のあとに行う） |

## 7. 実通信テストの計画と費用（承認待ち）

送るのは架空の内容だけ（計測値・個人情報なし）。

| # | 経路 | 内容 | 件数 |
|---|---|---|---|
| 1 | サーバー → OpenAI（`smoke.ts --scenario ai --allow-real --budget 4`） | 状況確認 step=checkin「昨日は4時間くらいしか眠れなかった」 | 1 |
| 2〜4 | 同上 | AI 相談 3 往復（発表で緊張 → 訂正「実は面接」→ 肩に力が入っている、今できることは？） | 3 |
| 5〜7 | シミュレーターのアプリ → サーバー → OpenAI | AI 相談 2 往復＋状況確認の自由入力 1 件（読み上げは端末内で確認） | 3 |
| （8） | 通信エラー | サーバーのタイムアウト・不正なキーはスタブで確認済み。実通信では行わない | 0 |

**合計 7 件。** 1 件あたり入力 約 3,000〜4,000 トークン（指示・スキーマを含む）、出力 約 150〜300 トークン →
**1 件 最大 約 $0.0006、7 件で 約 $0.003〜0.004（1 円未満）。多めに見ても $0.01（約 1.5 円）未満。**
実際の値は `smoke.ts` が応答の usage から表示する（キャッシュ入力は上限側で計算）。

利用時の目安: AI 相談 1 往復 約 $0.0005 → 1 人 1 日 20 往復で約 $0.01、30 日で約 $0.3（約 45 円）。

## 8. 利用者が行う操作

### A. APIキーの設定（Mind Wave Graphic 専用。Pictri のキーは使わない）
1. https://platform.openai.com → Mind Wave Graphic 用のプロジェクト → API keys → 新しいキーを発行（必要なら権限を Responses に限定）
2. 同じプロジェクトの Limits で月の上限額（例 $5）と通知を設定。Billing に残高があることを確認
3. ターミナルで次を実行し、**キーはエディタに貼り付ける**（チャット・コマンドの引数・スクリーンショットに貼らない）
   ```bash
   cd ~/Developer/mind-wave-graphic/server
   open -e .dev.vars        # OPENAI_API_KEY= の右側だけを新しいキーに置き換えて保存
   chmod 600 .dev.vars
   git status --short       # .dev.vars が表示されないこと
   ```
4. 古いキー（期限切れ）は OpenAI の画面で削除してよい
5. 設定が終わったら「キーを設定した」と伝える → 値を表示せずに形式とモデル一覧（無料）を確認する

### B. 実通信の承認
上の 7 の内容（7 件・1 円未満）でよければ「実通信テストを承認」と伝える。承認前に有料の通信はしない。

### C. 実機（任意）
実機で試すときは docs/DEVICE_CONNECTION.md（同じ Wi-Fi の Mac のサーバーへ接続。Debug ビルドのみ）。

## 9. テスト（スタブ・偽のクライアント）
- サーバー: 89 / 89 成功、`tsc --noEmit` エラーなし
- iOS: 295 / 295 成功（AIConnectionTests 8 件を含む）。iOS ビルド成功
- 実際の OpenAI: 未実施

## 10. 残っている問題
1. APIキーの期限切れ（利用者の操作待ち）。実際の AI の返答の質（自然さ・訂正・繰り返しの回避）は実通信で確認が必要
2. 状況確認画面の外部 AI の利用は「外部AIへの文章送信」の同意（AI 相談の同意カード・設定）と共通。状況確認画面には同意の操作がない（端末内で応答中は理由を表示）
3. 旧来の会話型の状況確認（`MokorinContextViewModel`）は未使用のまま（前回の報告どおり）
4. AI 相談の上限: 直近 12 発言・合計 8,000 文字。長い会話は古い発言から送らない（アプリ側で保持）
5. 本番（Cloudflare）へのデプロイは未実施（`wrangler secret put OPENAI_API_KEY`）
