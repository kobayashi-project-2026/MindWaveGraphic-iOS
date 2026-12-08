// FinalIntegrationTests.swift
// 2026-11-24 最終統合（UI: ne241033-znt fda5271 / 計算式: ne241223-rgb e60c8d4 / グラフィック: HarukaSasaki-bit 014d590）のテスト
//
// - 状況確認（1033 の質問・順番）と会話の記録の接続、STEP 3.5（1223）の組み込み、聞き直しの防止、訂正、安全の案内
// - 改善方法: パズル・ツボ押しの追加（推薦・記録・サーバー契約）
// - スライドパズルの盤面（解ける配置・クリア判定）、ツボ押しのデータ

import Foundation

enum FinalIntegrationTests {
    typealias T = TestHarness

    static let now = Date(timeIntervalSince1970: 1_800_000_000)

    @MainActor
    static func run() async {
        T.suite("最終統合 / 状況確認（1033 の質問 × 1223 の STEP 3.5）")

        T.test("質問の順番は 1033 の画面どおり。STEP 3.5 は気持ちの直後（1223 の決まり）で、文言・3 択・Q0 は 1223 の定義") {
            T.expectEqual(CheckInQuestionnaire.questions.map(\.slot),
                          [.sleep, .activity, .condition, .situation, .emotion, .tension, .cause, .support])
            T.expectEqual(CheckInQuestionnaire.questions.map(\.step), [1, 1, 1, 2, 2, 2, 2, 3])
            let t = CheckInQuestionnaire.questions[5]
            T.expectEqual(t.prompt, "今、どのくらい緊張やストレスを感じている？")
            T.expectEqual(t.labels, ["少し感じる", "ある程度感じる", "とても強く感じる"])
            T.expectEqual(t.options, AcuteTensionChoice.allCases.map { .acuteTension($0) })
            for q in CheckInQuestionnaire.questions {
                T.expectEqual(q.labels.count, q.options.count, "\(q.slot) 選択肢の数")
                T.expectEqual(q.labels.count, q.responses.count, "\(q.slot) 返答の数")
            }
            T.expectEqual(CheckInQuestionnaire.questions[4].labels, ["楽しみ！", "少し緊張している", "かなり不安", "楽しみだけど不安もある", "よく分からない"], "1033 の文言")
        }

        T.test("選択肢で最後まで答えると、会話の記録（推薦・ホームの計測・AI 相談）へ引き継ぐ。Q0 は丸めない") {
            var q = CheckInQuestionnaire()
            for i in [1, 2, 1, 0, 2, 2, 0, 0] {   // 3〜5時間・普段通り・少し疲れ・面接・かなり不安・とても強く・失敗・深呼吸
                T.expect(q.answer(optionAt: i, now: now) != nil, "答えられる \(String(describing: q.current?.slot))")
                q.advance()
            }
            T.expect(q.isFinished, "すべて終わった")
            let c = q.checkIn
            T.expectEqual(c.sleep?.value, .h3to5)
            T.expectEqual(c.situation?.value, .interviewExam)
            T.expectEqual(c.emotion?.value, .anxious)
            T.expectEqual(c.acuteQ0, 500.0 / 60.0, "Q0 は 3 択の値のまま")
            T.expect(c.tension == nil, "旧 0〜100 は作らない")
            T.expectEqual(c.causes?.value, [.failure])
            T.expectEqual(c.support?.value, .calmDown)
            let memory = q.sessionMemory(base: MeasurementContext(), now: now)
            T.expectEqual(memory.checkIn?.acuteQ0, 500.0 / 60.0, "ホームの計測前の確認が使う値")
            T.expectEqual(memory.scene, .interview)
            T.expect(memory.conditions.contains(.sleepLack), "睡眠不足")
            T.expectEqual(memory.tension, .high, "10×Q0 = 83 → 強い")
            let picks = MokorinMethodAdvisor.recommend(c)
            T.expect(!picks.isEmpty, "推薦がある")
            T.expect(picks.contains { $0.method.guideExercise != nil }, "落ち着きたい → 呼吸法")
            T.expectEqual(ContextAssistCheckInDTO(c).tensionLevel, 83, "AI 相談への補足")
        }

        T.test("STEP 3.5 の自由入力: 数値・曖昧な言葉では Q0 を作らず、3 択の言葉だけ受け付ける。とばすと欠損のまま") {
            var q = CheckInQuestionnaire()
            for i in [2, 2, 0, 0, 1] { q.answer(optionAt: i, now: now); q.advance() }
            T.expectEqual(q.current?.slot, .tension)
            for text in ["75", "すごく緊張してる", "測定したい"] {
                let r = q.consult(text, now: now)
                T.expect(!r.answeredCurrent && q.checkIn.acuteQ0 == nil, "Q0 なし: \(text)")
                T.expectEqual(q.current?.slot, .tension, "同じ質問のまま: \(text)")
            }
            let r = q.consult(" ある程度感じる ", now: now)
            T.expect(r.answeredCurrent, "完全一致で回答")
            T.expectEqual(q.checkIn.acuteQ0, 5.0)
            T.expectEqual(q.current?.slot, .cause)
            q.goBack()
            T.expectEqual(q.current?.slot, .tension, "戻る")
            T.expectEqual(q.selectedIndex(for: q.current!), 1, "前の答えが選ばれた状態")
            q.skipCurrent()
            T.expect(q.checkIn.acuteQ0 == nil, "とばすと Q0 なし（計測は始められない）")
            T.expect(q.checkIn.declined.contains(.tension), "答えない選択を残す")
        }

        // 2026-11-25 変更（利用者の指示「本人が答えていない項目を回答済みにしない・推測と本人の発言を区別する」）:
        // まだ尋ねていない質問について自由入力で話した内容は「推定」として、その質問で選ばれた状態で表示し、本人がタップして確定する。
        // 以前は回答済みとして質問を飛ばしていた（AI の誤読がそのまま回答になるおそれがあった）
        T.test("自由入力で分かった、まだ尋ねていない質問は推定として選んでおき、本人のタップで確定する（勝手に回答済みにしない）") {
            var q = CheckInQuestionnaire()
            let r = q.consult("明日面接があって不安", now: now)
            T.expect(!r.answeredCurrent, "睡眠の答えではない")
            T.expectEqual(q.current?.slot, .sleep)
            T.expectEqual(q.checkIn.situation?.value, .interviewExam)
            T.expectEqual(q.checkIn.situation?.source, .inferred, "推定として記録")
            T.expect(!q.isAnswered(.situation), "回答済みにしない")
            T.expect(q.confirmedCheckIn.situation == nil, "AI へ『回答済み』として伝えない")
            for i in [2, 2, 0] { q.answer(optionAt: i, now: now); q.advance() }
            T.expectEqual(q.current?.slot, .situation, "飛ばさずに表示する")
            T.expect(q.currentHasInferredSuggestion, "推定が選ばれた状態")
            T.expectEqual(q.selectedIndex(for: q.current!), 0, "面接・就職活動が選ばれている")
            q.answer(optionAt: 0, now: now); q.advance()
            T.expectEqual(q.checkIn.situation?.source, .user, "タップで本人の回答になる")
            T.expectEqual(q.current?.slot, .emotion)
            T.expect(q.currentHasInferredSuggestion, "気持ちも推定が選ばれた状態")
        }

        T.test("自由入力で今の質問に答えると次へ。最新の発言で訂正") {
            var q = CheckInQuestionnaire()
            let r = q.consult("昨日は7時間くらい寝た", now: now)
            T.expect(r.answeredCurrent, "睡眠の答え")
            T.expectEqual(q.current?.slot, .activity)
            _ = q.consult("やっぱり3時間しか寝てない", now: now)
            T.expect(q.checkIn.sleep?.value.isShort == true, "訂正（最新の発言を優先）")
            T.expectEqual(q.current?.slot, .activity, "今の質問は変わらない")
        }

        T.test("戻って選び直すと上書きし、次の質問を 1 つずつ表示する（1033 の動き）") {
            var q = CheckInQuestionnaire()
            for i in [0, 0, 0] { q.answer(optionAt: i, now: now); q.advance() }
            q.goBack(); q.goBack(); q.goBack()
            T.expectEqual(q.current?.slot, .sleep)
            q.answer(optionAt: 3, now: now); q.advance()
            T.expectEqual(q.checkIn.sleep?.value, .h7to9, "上書き")
            T.expectEqual(q.current?.slot, .activity, "飛ばさない")
        }

        T.test("深刻な症状の言葉: 質問と推薦を止めて相談を案内する（外部へ送らない）") {
            var q = CheckInQuestionnaire()
            let r = q.consult("さっきから胸が痛い", now: now)
            T.expectEqual(r.reply, MokorinAdviceEngine.seekHelpMessage)
            T.expect(q.safetyStop && q.current == nil, "質問を止める")
        }

        T.test("開き直したとき: まだの STEP 3.5 から始め、ほかの答えは残す") {
            var prev = MokorinCheckIn()
            var e = CheckInExtraction()
            e.sleep = .h5to7; e.activity = .usual; e.condition = .energetic; e.situation = .presentation; e.emotion = .tense
            prev.apply(e, at: now)
            prev.declined.insert(.tension)
            let q = CheckInQuestionnaire(resuming: prev)
            T.expectEqual(q.current?.slot, .tension, "とばした STEP 3.5 をもう一度たずねる")
            T.expectEqual(q.checkIn.situation?.value, .presentation)
        }

        T.test("新しい選択肢（楽しみ・特にない）はサーバーの契約の値で送る") {
            var c = MokorinCheckIn()
            c.emotion = CheckInValue(value: .excited, source: .user, updatedAt: now, confidence: 1)
            c.causes = CheckInValue(value: [.nothing], source: .user, updatedAt: now, confidence: 1)
            let dto = ContextAssistCheckInDTO(c)
            T.expectEqual(dto.emotion, "excited")
            T.expectEqual(dto.causes, ["none"])
            T.expect(c.isSettled(.cause), "「特にない」も回答")
        }

        T.suite("最終統合 / 改善方法（呼吸・パズル・ツボ押し）")

        T.test("呼吸法の一覧は 3 つのまま。パズル・ツボ押しは記録の種類として追加（互換の値）") {
            T.expectEqual(GuideExercise.breathingCases, [.breathing478, .box, .breathing214])
            T.expectEqual(GuideExercise.slidePuzzle.rawValue, "slide_puzzle")
            T.expectEqual(GuideExercise.handAcupressure.rawValue, "hand_acupressure")
            T.expect(!GuideExercise.slidePuzzle.isBreathing && GuideExercise.slidePuzzle.cycleTotal == 0, "呼吸のタイマーを使わない")
            T.expectEqual(ImprovementMethod.from(.slidePuzzle), .slidePuzzle)
            T.expectEqual(ImprovementMethod.handAcupressure.interactiveExercise, .handAcupressure)
            T.expect(ImprovementMethod.slidePuzzle.guideExercise == nil, "呼吸のガイドではない")
        }

        T.test("推薦: 気分転換したい → パズル、体に力が入って落ち着きたい → ツボ押し") {
            var c = MokorinCheckIn()
            c.support = CheckInValue(value: .refresh, source: .user, updatedAt: now, confidence: 1)
            T.expect(MokorinMethodAdvisor.recommend(c).contains { $0.method == .slidePuzzle }, "パズル")
            var d = MokorinCheckIn()
            d.support = CheckInValue(value: .calmDown, source: .user, updatedAt: now, confidence: 1)
            d.body = CheckInValue(value: [.tenseMuscles], source: .user, updatedAt: now, confidence: 1)
            T.expect(MokorinMethodAdvisor.recommend(d).contains { $0.method == .handAcupressure }, "ツボ押し")
        }

        T.test("パズル・ツボ押しの記録はサーバーの契約で受け付けられる値（JSON）") {
            let snap = GuideSnapshot(timestamp: now, score: 40, confidence: 0, state: .optimalTension,
                                     heartRate: 80, hrv: nil, isMockData: false, heartRateSampleDate: now, hrvSampleDate: nil)
            let rec = GuideSessionRecord(id: UUID(), startedAt: now, scene: .other, exercise: .slidePuzzle,
                                         durationSeconds: 95, before: snap, after: snap, hrvUpdated: false)
            T.expectEqual(GuideSessionRecordDTO(record: rec).exercise, "slide_puzzle")
        }

        T.suite("最終統合 / スライドパズル・ツボ押し（ne241033-znt）")

        T.test("パズルの盤面は解ける配置（3×3: 転倒数が偶数）で、すべての数字が 1 回ずつ") {
            for _ in 0..<20 {
                let g = PuzzleGame()
                T.expectEqual(g.tiles.sorted(), Array(0..<9))
                let seq = g.tiles.filter { $0 != 0 }
                var inv = 0
                for i in seq.indices { for j in seq.indices where j > i && seq[i] > seq[j] { inv += 1 } }
                T.expect(inv % 2 == 0, "解ける")
                T.expectEqual(g.tiles[g.emptyIndex], 0, "空白の位置")
            }
        }

        await T.test("パズル: となりのタイルだけ動き、そろうとクリア") {
            let g = PuzzleGame()
            g.tiles = [1, 2, 3, 4, 5, 6, 7, 0, 8]
            g.emptyIndex = 7
            g.tryMove(at: 0)   // となりではない
            try? await Task.sleep(for: .milliseconds(250))
            T.expectEqual(g.moves, 0, "動かない")
            g.tryMove(at: 8)
            try? await Task.sleep(for: .milliseconds(250))
            T.expectEqual(g.moves, 1)
            T.expect(g.isComplete, "クリア")
            g.nextLevel()
            T.expectEqual(g.size, 4, "次は 4×4")
            T.expect(!g.isComplete && g.moves == 0, "新しい盤面")
        }

        T.test("ツボ押しのガイド: 4 つのツボ（名前・押し方・医療目的でない旨は画面に表示）") {
            T.expectEqual(handPressurePoints.map(\.name), ["労宮", "合谷", "神門", "内関"])
            T.expect(handPressurePoints.allSatisfy { !$0.howTo.isEmpty && !$0.effect.isEmpty }, "押し方・説明")
        }
    }
}
