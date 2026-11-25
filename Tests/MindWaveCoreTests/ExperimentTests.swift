// ExperimentTests.swift
// 2026-11-25 実験モード: v2 の式（v1 との整合・計算例）・欠損・状況の補正・問いかけ・訂正・長期の学習・改善方法の評価・記録の互換性

import Foundation

enum ExperimentTests {
    typealias T = TestHarness
    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    static let beta = 0.5772094747906776

    /// v1 と v2 に同じ心拍を 1 秒ごとに入れる（from..<to 秒、hr は秒 → bpm）
    @MainActor
    static func feed(_ v1: MWAcuteTensionEngine?, _ v2: AcuteV2Engine, from: Int, to: Int, hr: (Int) -> Double) {
        for s in from..<to {
            let d = t0.addingTimeInterval(Double(s))
            v1?.ingestHeartRate(hr(s), measuredAt: d, source: "watchLive", receivedAt: d)
            v2.ingest(hr(s), measuredAt: d, source: "watchLive", receivedAt: d)
        }
    }

    static func at(_ s: Int) -> Date { t0.addingTimeInterval(Double(s)) }

    static func params(g: Double) -> AcuteV2Parameters {
        var p = AcuteV2Parameters.provisional
        p.gainPerMET.value = g
        return p
    }

    @MainActor
    static func makeSession(_ name: String, flags: [ExperimentFlag] = [.v2Parallel, .proactiveDialogue, .userCorrection]) -> ExperimentSession {
        let d = T.freshDefaults("exp-\(name)")
        let f = ExperimentFlags(defaults: d)
        for x in flags { f.set(x, true) }
        return ExperimentSession(flags: f, store: ExperimentStore(defaults: d))
    }

    @MainActor
    static func run() async {
        T.suite("実験モード / v2 の式・問いかけ・訂正・学習・評価")

        // MARK: v1 との整合

        T.test("β の初期値は 1223 の係数と同じ・状態は「1223 指定」") {
            T.expectEqual(AcuteV2Parameters.provisional.beta.value, MWAcuteTensionEngine.hrCoefficientPointsPerBPM)
            T.expectEqual(AcuteV2Parameters.provisional.beta.status, .researchSpecified)
            for p in AcuteV2Parameters.provisional.all where p.name != "β（点/bpm）" {
                T.expectEqual(p.parameter.status, .provisional, "\(p.name) は仮値")
            }
        }

        T.test("体の動きがなく答え直しもなければ、v2 は v1 と同じ値（基準待ち・計算中・心拍が古いとき）") {
            let v1 = MWAcuteTensionEngine(), v2 = AcuteV2Engine()
            _ = v1.begin(tensionRating: 5, exercisedRecently: false, at: t0)
            _ = v2.begin(q0: 5, recentExercise: false, at: t0)
            feed(v1, v2, from: 0, to: 120) { 70 + Double($0 % 7) + ($0 > 60 ? 10 : 0) }
            for s in [10, 31, 45, 90, 119] {
                let a = v1.evaluate(at: at(s))!, b = v2.evaluate(at: at(s))!
                T.expect(abs(a.score - b.score) < 1e-9, "t=\(s): v1 \(a.score) v2 \(b.score)")
            }
            // 心拍が途切れた（最新が 15 秒より古い）: どちらも最後の値を保つ
            let a = v1.evaluate(at: at(140))!, b = v2.evaluate(at: at(140))!
            T.expectEqual(a.status, .staleHR); T.expectEqual(b.status, .staleHR)
            T.expect(abs(a.score - b.score) < 1e-9, "古いとき v1 \(a.score) v2 \(b.score)")
        }

        // MARK: 計算例（設計の例 A〜E。g は例に合わせて 8 bpm/MET・歩く 3.5 METs → 目標 20 bpm）

        T.test("例 A: 座って緊張が高まる（84 bpm）→ v1 = v2 = 56.9") {
            let v1 = MWAcuteTensionEngine(), v2 = AcuteV2Engine(parameters: params(g: 8))
            _ = v1.begin(tensionRating: 5, exercisedRecently: false, at: t0); _ = v2.begin(q0: 5, recentExercise: false, at: t0)
            feed(v1, v2, from: 0, to: 31) { _ in 72 }   // 1223 の基準の窓は開始〜30 秒（30 秒ちょうどを含む）
            feed(v1, v2, from: 31, to: 100) { _ in 84 }
            T.expect(abs(v1.evaluate(at: at(99))!.score - 56.93) < 0.05, "v1")
            T.expect(abs(v2.evaluate(at: at(99))!.score - 56.93) < 0.05, "v2")
        }

        T.test("例 B・C: 早歩き（P≈20）で 92 bpm → v1 61.5 だが v2 50.0。さらに緊張して 104 bpm → v1 68.5、v2 56.9（緊張を残す）") {
            for (hr, v1Expected, v2Expected) in [(92.0, 61.54, 50.0), (104.0, 68.47, 56.93)] {
                let v1 = MWAcuteTensionEngine(), v2 = AcuteV2Engine(parameters: params(g: 8))
                _ = v1.begin(tensionRating: 5, exercisedRecently: false, at: t0); _ = v2.begin(q0: 5, recentExercise: false, at: t0)
                feed(v1, v2, from: 0, to: 31) { _ in 72 }   // 1223 の基準の窓は開始〜30 秒（30 秒ちょうどを含む）
                v2.addActivity(ActivityEpisode(kind: .walking, start: at(30), end: nil, source: .proactiveAnswer))
                feed(v1, v2, from: 31, to: 400) { _ in hr }
                let a = v1.evaluate(at: at(399))!, b = v2.evaluate(at: at(399))!
                T.expect(abs(a.score - v1Expected) < 0.05, "v1 \(a.score)")
                T.expect(abs(b.score - v2Expected) < 0.2, "v2 \(b.score)（HR \(hr)）")
                T.expect(abs(b.physicalBPM - 20) < 0.3, "P ≈ 20: \(b.physicalBPM)")
                T.expect(b.bandPoints > 3, "体の動きを差し引いた分だけ幅が広がる: \(b.bandPoints)")
            }
        }

        T.test("v1 で運動と答えた場合は 50 のまま（緊張を見落とす）。v2 は同じ場面で 56.9") {
            let v1 = MWAcuteTensionEngine()
            _ = v1.begin(tensionRating: 5, exercisedRecently: false, at: t0)
            for s in 0..<30 { v1.ingestHeartRate(72, measuredAt: at(s), source: "watchLive", receivedAt: at(s)) }
            v1.pauseForExercise()
            for s in 30..<100 { v1.ingestHeartRate(104, measuredAt: at(s), source: "watchLive", receivedAt: at(s)) }
            T.expectEqual(v1.evaluate(at: at(99))!.score, 50)
        }

        T.test("例 D: 歩くのをやめて 60 秒（τ_off）後 → P ≈ 20·e⁻¹ = 7.4。80 bpm で v1 54.6、v2 ≈ 50.3") {
            let v2 = AcuteV2Engine(parameters: params(g: 8))
            _ = v2.begin(q0: 5, recentExercise: false, at: t0)
            feed(nil, v2, from: 0, to: 31) { _ in 72 }   // 1223 の基準の窓は開始〜30 秒（30 秒ちょうどを含む）
            v2.addActivity(ActivityEpisode(kind: .walking, start: at(30), end: at(400), source: .proactiveAnswer))
            let p = v2.physicalComponent(at: at(460)).bpm
            T.expect(abs(p - 20 * exp(-1)) < 0.2, "P(60秒後) = \(p)")
            feed(nil, v2, from: 31, to: 460) { $0 < 400 ? 92 : 80 }
            // 直近 30 秒（430〜459 秒）の P の平均を使うため、ちょうど 7.4 ではなく少し大きい（≈ 9.6）
            let r = v2.evaluate(at: at(459))!
            T.expect(abs(r.score - (50 + beta * (80 - r.physicalBPM - 72))) < 0.01, "式どおり: \(r.score) P=\(r.physicalBPM)")
            T.expect(r.score < 54.6 && abs(r.score - 50) < 1.5, "v1（54.6）より回答の 50 に近い: \(r.score)")
        }

        T.test("例 E: 答え直し（とても強く）で基準を取り直す → 83.3 + β·(R の変化)") {
            let v2 = AcuteV2Engine()
            _ = v2.begin(q0: 5, recentExercise: false, at: t0)
            feed(nil, v2, from: 0, to: 31) { _ in 72 }   // 1223 の基準の窓は開始〜30 秒（30 秒ちょうどを含む）
            feed(nil, v2, from: 31, to: 100) { _ in 84 }
            T.expect(v2.reanchor(q0: AcuteTensionChoice.strong.q0, reason: .proactiveAnswer, at: at(99)), "答え直せる")
            feed(nil, v2, from: 100, to: 160) { _ in 86 }
            let r = v2.evaluate(at: at(159))!
            T.expectEqual(r.anchorIndex, 1)
            T.expect(abs(r.score - (500.0 / 6 + beta * 2)) < 0.05, "\(r.score)")
        }

        // MARK: 欠損・強さ不明の運動

        T.test("直前に運動（強さ不明）: 3τ_off の間は「推定できない」で本人の回答を表示し、基準はそのあとに取る") {
            let v2 = AcuteV2Engine()
            _ = v2.begin(q0: 5, recentExercise: true, at: t0)
            feed(nil, v2, from: 0, to: 260) { s in 72 + max(0, 30 * exp(-Double(s) / 60)) }   // 回復中の心拍
            let early = v2.evaluate(at: at(60))!
            T.expectEqual(early.status, .physicalUnknown)
            T.expectEqual(early.score, 50, "緊張がないとはみなさず、本人の回答（50）")
            T.expect(early.confidence < 0.01, "信頼度は最低")
            let later = v2.evaluate(at: at(259))!
            T.expectEqual(later.status, .live)
            T.expect(abs(later.score - 50) < 2, "回復しきってからの基準なので 50 付近: \(later.score)")
        }

        T.test("欠損: 心拍がない → 基準待ちで本人の回答・範囲外や別経路の心拍は受け付けない・開始していなければ nil") {
            let v2 = AcuteV2Engine()
            T.expect(v2.evaluate(at: t0) == nil, "未開始")
            _ = v2.begin(q0: 500.0 / 60, recentExercise: false, at: t0)
            let r = v2.evaluate(at: at(40))!
            T.expectEqual(r.status, .awaitingBaseline); T.expect(abs(r.score - 83.33) < 0.01, "回答のまま")
            T.expect(!v2.ingest(250, measuredAt: at(41), source: "watchLive", receivedAt: at(41)), "範囲外")
            T.expect(v2.ingest(80, measuredAt: at(41), source: "watchLive", receivedAt: at(41)), "受け付ける")
            T.expect(!v2.ingest(80, measuredAt: at(42), source: "healthKit:x", receivedAt: at(42)), "別経路は混ぜない")
            T.expect(!v2.begin(q0: 11, recentExercise: false), "Q0 の範囲外")
        }

        T.test("状況（睡眠不足・カフェインなど）は不確かさだけを広げ、スコアは足し引きしない") {
            @MainActor func run(_ f: Set<ContextFactor>) -> AcuteV2Result {
                let v2 = AcuteV2Engine()
                _ = v2.begin(q0: 5, recentExercise: false, contextFactors: f, at: t0)
                feed(nil, v2, from: 0, to: 90) { $0 < 30 ? 72 : 80 }
                return v2.evaluate(at: at(89))!
            }
            let a = run([]), b = run([.sleepLack, .caffeine, .unwell])
            T.expectEqual(a.score, b.score, "スコアは同じ")
            T.expect(b.bandPoints > a.bandPoints && b.confidence < a.confidence, "幅が広がり信頼度が下がる")
        }

        T.test("状況確認の答えから状況を選ぶのは、本人が答えた値だけ（推測は使わない）") {
            var c = MokorinCheckIn()
            c.sleep = CheckInValue(value: .under3, source: .inferred, updatedAt: t0, confidence: 0.6)
            c.condition = CheckInValue(value: .unwell, source: .user, updatedAt: t0, confidence: 1)
            T.expectEqual(ContextFactorTable.factors(from: c), [.unwell])
            c.sleep?.source = .user
            T.expectEqual(ContextFactorTable.factors(from: c), [.unwell, .sleepLack])
        }

        // MARK: 問いかけ

        T.test("急な上昇の検知: 体の動きで説明できない上昇だけ。基準は既定 10 bpm（仮値）") {
            var d = SuddenRiseDetector()
            T.expectEqual(d.thresholdBPM, 10)
            var hit: Double?
            for s in 0..<90 {
                let r = s < 60 ? 0.0 : 12.0
                if let x = d.add(residual: r, physicalBPM: 0, status: .live, at: at(s)) { hit = x }
            }
            T.expect(hit != nil, "12 bpm の上昇を見つける")
            var d2 = SuddenRiseDetector()
            var hit2: Double?
            for s in 0..<90 { if let x = d2.add(residual: s < 60 ? 0 : 6, physicalBPM: 0, status: .live, at: at(s)) { hit2 = x } }
            T.expect(hit2 == nil, "6 bpm は見つけない")
            var d3 = SuddenRiseDetector()
            var hit3: Double?
            for s in 0..<90 { if let x = d3.add(residual: s < 60 ? 0 : 20, physicalBPM: 0, status: .physicalUnknown, at: at(s)) { hit3 = x } }
            T.expect(hit3 == nil, "推定できないときは見ない")
        }

        T.test("頻度の上限: 5 分の間隔・1 回の計測で 3 回・無視が続くと間隔を延ばす・「今回は話しかけない」") {
            var l = ProactiveRateLimiter()
            T.expect(l.canAsk(at: at(0)), "最初は話しかけられる")
            l.recordAsked(at: at(0))
            T.expect(!l.canAsk(at: at(299)) && l.canAsk(at: at(300)), "5 分あける")
            l.recordAsked(at: at(300)); l.recordAsked(at: at(600))
            T.expect(!l.canAsk(at: at(2000)), "1 回の計測で 3 回まで")
            l.newSession()
            l.recordIgnoredOrDeclined(); l.recordIgnoredOrDeclined()
            T.expectEqual(l.currentInterval, 600, "2 回無視されたら間隔は 2 倍")
            l.muteForSession()
            T.expect(!l.canAsk(at: at(99_999)), "話しかけない")
        }

        T.test("質問は状況で変わる（予定・これまでの傾向・気になること・場所・既定）・同じ質問を続けない") {
            let w = TemplateQuestionWriter()
            var c = ProactiveContext.empty
            T.expectEqual(w.prompt(for: .suddenRise, context: c, avoiding: nil, at: t0).questionID, "rise_default")
            T.expectEqual(w.prompt(for: .suddenRise, context: c, avoiding: "rise_default", at: t0).questionID, "rise_default2")
            c.mainCause = .speaking
            T.expectEqual(w.prompt(for: .suddenRise, context: c, avoiding: nil, at: t0).questionID, "rise_speaking")
            c.situation = .interviewExam; c.oftenStrongInSituation = true
            let p = w.prompt(for: .suddenRise, context: c, avoiding: nil, at: t0)
            T.expectEqual(p.questionID, "rise_tendency"); T.expect(p.text.contains("面接・試験"), p.text)
            c.upcomingEvent = CalendarSignal(category: .presentation, startsInMinutes: 20, atKnownPlace: nil)
            let e = w.prompt(for: .suddenRise, context: c, avoiding: nil, at: t0)
            T.expectEqual(e.questionID, "rise_event"); T.expect(e.text.contains("20分"), e.text)
            let post = w.prompt(for: .postExercise, context: ProactiveContext(recentActivity: .running), avoiding: nil, at: t0)
            T.expect(post.text.contains("走った") && post.choices.contains(.q0(.strong)), "運動のあとは緊張の強さを聞く")
            T.expect(p.choices.contains(.decline), "答えないを選べる")
        }

        T.test("自由入力の理解（端末内）: 動き・カフェイン・予定・緊張・なんでもない・拒否、2 段目は 3 択") {
            let f = ProactiveFreeTextInterpreter.interpret
            T.expectEqual(f("駅から走ってきた", false), .moved(.running))
            T.expectEqual(f("階段をのぼった", false), .moved(.stairs))
            T.expectEqual(f("コーヒー飲んだ", false), .caffeine)
            T.expectEqual(f("面接のことを考えてた", false), .eventWorry)
            T.expectEqual(f("急にドキッとした", false), .tense)
            T.expectEqual(f("別に何も", false), .nothing)
            T.expectEqual(f("答えたくない", false), .decline)
            T.expect(f("ふむ", false) == nil, "分からなければ nil")
            T.expectEqual(f("すごく緊張してる", true), .q0(.strong))
            T.expectEqual(f("ちょっとだけ", true), .q0(.slight))
        }

        T.test("問いかけの流れ: 急な上昇 → 「歩いた」で活動を加えて計算し直す。本文は保存しない") {
            let s = makeSession(#function)
            s.begin(q0: 5, recentExercise: false, checkIn: nil, at: t0)
            let v1 = MWAcuteTensionEngine(); _ = v1.begin(tensionRating: 5, exercisedRecently: false, at: t0)
            var shownAt: Int?
            for sec in 0..<200 {
                let hr: Double = sec < 100 ? 72 : 92
                s.ingest(hr, measuredAt: at(sec), source: "watchLive", receivedAt: at(sec))
                v1.ingestHeartRate(hr, measuredAt: at(sec), source: "watchLive", receivedAt: at(sec))
                s.tick(now: at(sec), v1: v1.evaluate(at: at(sec)), sdnn: nil)
                if s.activePrompt != nil { shownAt = sec; break }
            }
            T.expect(shownAt != nil, "もこりんが話しかける")
            T.expectEqual(s.activePrompt?.trigger, .suddenRise)
            let before = s.v2Result!.score
            s.answerFreeText("駅から歩いてきた", at: at(shownAt! + 5))
            T.expect(s.activePrompt == nil, "閉じる")
            T.expectEqual(s.v2.activities.last?.kind, .walking)
            s.tick(now: at(shownAt! + 5), v1: nil, sdnn: nil)
            T.expect(s.v2Result!.score < before, "歩いた分を差し引いて下がる: \(before) → \(s.v2Result!.score)")
            let rec = s.store.document.prompts.first!
            T.expect(rec.answeredByFreeText && rec.answer == "moved_walking" && rec.action == "activity_added", "分類だけを記録")
            let json = String(data: try MindWaveContract.makeEncoder().encode(s.store.document), encoding: .utf8)!
            T.expect(!json.contains("駅から"), "自由入力の本文は保存しない")
        }

        T.test("問いかけの流れ: 「緊張してきた」→ 3 択で基準を取り直す。「答えない」「今回は話しかけない」もできる") {
            let s = makeSession(#function)
            s.begin(q0: 5, recentExercise: false, checkIn: nil, at: t0)
            for sec in 0..<60 { s.ingest(72, measuredAt: at(sec), source: "watchLive", receivedAt: at(sec)) }
            s.tick(now: at(59), v1: nil, sdnn: nil)
            // 問いかけを直接出す（検知の確認は上のテスト）
            s.debugShow(TemplateQuestionWriter().prompt(for: .suddenRise, context: .empty, avoiding: nil, at: at(59)))
            s.answer(.tense, at: at(60))
            T.expect(s.activePrompt?.isTensionFollowUp == true, "2 段目は 3 択")
            s.answer(.q0(.strong), at: at(61))
            T.expectEqual(s.v2.anchors.count, 2); T.expectEqual(s.v2.anchors.last?.reason, .proactiveAnswer)
            s.debugShow(TemplateQuestionWriter().prompt(for: .suddenRise, context: .empty, avoiding: nil, at: at(70)))
            s.answer(.decline, at: at(71))
            T.expectEqual(s.v2.anchors.count, 2, "答えないときは何も変えない")
            s.debugShow(TemplateQuestionWriter().prompt(for: .suddenRise, context: .empty, avoiding: nil, at: at(80)))
            s.dismissPrompt(muteSession: true, at: at(81))
            T.expect(!s.limiter.canAsk(at: at(10_000)), "今回の計測ではもう話しかけない")
            T.expectEqual(s.store.document.prompts.map(\.action), ["muted", "declined", "reanchored", "follow_up"])
        }

        T.test("問いかけはフラグがオフなら出ない・答えないまま 90 秒で閉じる") {
            let off = makeSession(#function + "off", flags: [.v2Parallel])
            off.begin(q0: 5, recentExercise: true, checkIn: nil, at: t0)
            for sec in 0..<400 { off.ingest(72, measuredAt: at(sec), source: "watchLive", receivedAt: at(sec)); off.tick(now: at(sec), v1: nil, sdnn: nil) }
            T.expect(off.activePrompt == nil && off.store.document.prompts.isEmpty, "出ない")
            let on = makeSession(#function + "on")
            on.begin(q0: 5, recentExercise: true, checkIn: nil, at: t0)
            var asked: Int?
            for sec in 0..<400 {
                on.ingest(72, measuredAt: at(sec), source: "watchLive", receivedAt: at(sec)); on.tick(now: at(sec), v1: nil, sdnn: nil)
                if asked == nil, on.activePrompt != nil { asked = sec }
            }
            T.expectEqual(asked, 150, "運動のあと 150 秒（仮値）で落ち着いたか尋ねる")
            T.expect(on.activePrompt == nil, "90 秒で閉じる")
            T.expectEqual(on.store.document.prompts.first?.action, "timeout")
        }

        // MARK: 訂正

        T.test("訂正: 数値の違いは v2 の基準をこの計測の中だけ取り直す（v1 は変えない）。見え方の違いは記録だけ") {
            let s = makeSession(#function)
            let v1 = MWAcuteTensionEngine(); _ = v1.begin(tensionRating: 5, exercisedRecently: false, at: t0)
            s.begin(q0: 5, recentExercise: false, checkIn: nil, at: t0)
            for sec in 0..<60 { s.ingest(72, measuredAt: at(sec), source: "watchLive", receivedAt: at(sec)); v1.ingestHeartRate(72, measuredAt: at(sec), source: "watchLive", receivedAt: at(sec)) }
            s.tick(now: at(59), v1: v1.evaluate(at: at(59)), sdnn: nil)
            let msg = s.correct(.feelsHigher, displayedScore: 50, displayedModelVersion: MWAcuteTensionEngine.modelVersion, newTension: .strong, at: at(59))
            T.expect(msg.contains("今回の計測だけ"), msg)
            T.expectEqual(v1.evaluate(at: at(59))!.score, 50, "v1 はそのまま")
            s.tick(now: at(59), v1: nil, sdnn: nil)
            T.expect(abs(s.v2Result!.score - 83.33) < 0.1, "v2 は答えを基準に: \(s.v2Result!.score)")
            let m2 = s.correct(.motionTooStrong, displayedScore: 50, displayedModelVersion: nil, newTension: nil, at: at(60))
            T.expect(m2.contains("数値は変えない"), m2)
            T.expectEqual(s.v2.anchors.count, 2, "見え方の訂正では基準を変えない")
            let recs = s.store.document.corrections
            T.expectEqual(recs.map(\.kind), [.motionTooStrong, .feelsHigher])
            T.expect(recs[1].appliedTemporarily && recs[1].newQ0 == AcuteTensionChoice.strong.q0, "数値の訂正の記録")
            T.expect(!recs[0].appliedTemporarily && recs[0].newQ0 == nil, "見え方の訂正の記録")
            s.finish(at: at(61))
            let after = s.correct(.feelsLower, displayedScore: 50, displayedModelVersion: nil, newTension: .slight, at: at(62))
            T.expect(after.contains("計算し直さない"), "計測していないときは記録だけ")
        }

        // MARK: 長期の学習

        T.test("β の学習: 時刻で学習用 70%・評価用 30% に分け、評価用で既定値より良いときだけ採用・範囲内に収める") {
            func pairs(_ n: Int, trueBeta: Double) -> [AnchorPair] {
                (0..<n).map { i in
                    let dx = Double((i % 7) - 3) * 4 + (i % 2 == 0 ? 1 : -1)
                    return AnchorPair(at: at(i * 60), deltaResidual: dx, deltaPoints: trueBeta * dx + (i % 3 == 0 ? 0.5 : -0.5))
                }
            }
            let (tr, ev) = PersonalCalibrationLearner.split(pairs(20, trueBeta: 0.8))
            T.expectEqual(tr.count, 14); T.expectEqual(ev.count, 6)
            T.expect(tr.last!.at < ev.first!.at, "評価用は新しい記録")
            let good = PersonalCalibrationLearner.learnBeta(pairs: pairs(20, trueBeta: 0.8), defaultBeta: beta)
            T.expect(good.accepted && good.beta > beta && good.beta < 0.8, "既定値へ寄せつつ採用: \(good.beta) \(good.reason)")
            let few = PersonalCalibrationLearner.learnBeta(pairs: pairs(8, trueBeta: 0.8), defaultBeta: beta)
            T.expect(!few.accepted, "件数不足は不採用: \(few.reason)")
            let same = PersonalCalibrationLearner.learnBeta(pairs: pairs(30, trueBeta: beta), defaultBeta: beta)
            T.expect(!same.accepted, "良くならなければ不採用")
            let huge = PersonalCalibrationLearner.learnBeta(pairs: pairs(200, trueBeta: 5), defaultBeta: beta)
            T.expect(abs(huge.beta - beta * 1.5) < 1e-9, "上限 1.5 倍: \(huge.beta)")
        }

        T.test("学習の採用・元に戻す・個人の係数はフラグがオンのときだけ使う") {
            let s = makeSession(#function)
            var sessions: [ComparisonSession] = []
            for i in 0..<20 {
                let dx = Double((i % 5) + 2) * (i % 2 == 0 ? 1 : -1) * 3
                let a0 = AcuteV2Anchor(q0: 5, at: at(i * 1000), reason: .start, residual: 0)
                let a1 = AcuteV2Anchor(q0: 5 + 0.08 * dx, at: at(i * 1000 + 100), reason: .userCorrection, residual: dx)
                sessions.append(ComparisonSession(id: UUID(), startedAt: at(i * 1000), endedAt: nil, v2ParametersVersion: "t",
                                                  contextFactors: [], anchors: [a0, a1], activities: [], points: [], situation: nil))
            }
            for x in sessions { s.store.upsertSession(x) }
            let c = s.runLongTermLearning()
            T.expect(c.accepted, c.reason)
            T.expectEqual(s.currentParameters().beta.value, beta, "フラグがオフなら既定値")
            s.flags.set(.personalCalibration, true)
            T.expectEqual(s.currentParameters().beta.status, .personalValidated)
            s.revertCalibration()
            T.expectEqual(s.currentParameters().beta.value, beta, "元に戻す")
        }

        T.test("傾向の要約: 状況別の強い緊張・訂正の向き・見え方の訂正・運動後の回復") {
            func sess(_ sit: String, q0: Double, i: Int, recovery: Bool) -> ComparisonSession {
                let start = at(i * 10_000)
                var pts: [ComparisonPoint] = []
                var acts: [ActivityEpisode] = []
                if recovery {
                    pts.append(ComparisonPoint(t: start, v1: 50, v1Status: "x", heartRate: 70))
                    acts = [ActivityEpisode(kind: .walking, start: start.addingTimeInterval(10), end: start.addingTimeInterval(200), source: .proactiveAnswer)]
                    for k in 0...30 {
                        let t = Double(k * 10)
                        pts.append(ComparisonPoint(t: start.addingTimeInterval(200 + t), v1: 50, v1Status: "x", heartRate: 70 + 30 * exp(-t / 70)))
                    }
                }
                return ComparisonSession(id: UUID(), startedAt: start, endedAt: nil, v2ParametersVersion: "t", contextFactors: [],
                                         anchors: [AcuteV2Anchor(q0: q0, at: start, reason: .start, residual: 0)],
                                         activities: acts, points: pts, situation: sit)
            }
            let ss = [sess("interview_exam", q0: 500.0 / 60, i: 0, recovery: true), sess("interview_exam", q0: 500.0 / 60, i: 1, recovery: true),
                      sess("interview_exam", q0: 5, i: 2, recovery: true), sess("communication", q0: 5, i: 3, recovery: false)]
            let cs = [CorrectionRecord(id: UUID(), at: t0, kind: .feelsHigher, appliedTemporarily: true),
                      CorrectionRecord(id: UUID(), at: t0, kind: .feelsHigher, appliedTemporarily: true),
                      CorrectionRecord(id: UUID(), at: t0, kind: .colorMismatch, appliedTemporarily: false)]
            let t = PersonalTendencySummary.make(sessions: ss, corrections: cs)
            T.expect(t.isOftenStrong("interview_exam") && !t.isOftenStrong("communication"), "面接の前は強めになりやすい")
            T.expectEqual(t.numericCorrectionBias, 1.0); T.expectEqual(t.expressionCorrectionCounts, ["color_mismatch": 1])
            T.expectEqual(t.recoverySegments, 3)
            T.expect(t.recoveryTauSeconds.map { abs($0 - 70) <= 10 } ?? false, "回復の時定数 ≈ 70 秒: \(String(describing: t.recoveryTauSeconds))")
        }

        // MARK: 改善方法の評価

        T.test("目標への近さ: 予定の前は適度な範囲（33〜69）。下げすぎは良い結果にしない・式の版が違えば比べない") {
            @MainActor func m(_ score: Double, _ v: String? = MWAcuteTensionEngine.modelVersion) -> OutcomeMeasurement {
                OutcomeMeasurement(at: t0, score: score, modelVersion: v, scoreStatus: MWAcuteScoreStatus.liveExperimental.rawValue)
            }
            @MainActor func rec(_ b: Double, _ a: Double, scene: String = "interview", feeling: String? = nil, av: String? = MWAcuteTensionEngine.modelVersion) -> MethodOutcomeRecord {
                MethodOutcomeRecord(id: UUID(), method: "breathing478", recommendedBy: .rules, scene: scene, startedAt: t0, completedAt: t0,
                                    completed: true, before: m(b), after: m(a, av), feeling: feeling, goalFit: nil, guideRecordID: nil)
            }
            T.expectEqual(MethodOutcomeEvaluator.closenessGain(rec(85, 60)), 0.8, "85 → 60: 範囲へ 16 近づいた")
            T.expectEqual(MethodOutcomeEvaluator.closenessGain(rec(50, 15)), -0.9, "50 → 15: 下げすぎ")
            T.expectEqual(MethodOutcomeEvaluator.closenessGain(rec(50, 15, scene: "daily")), 0.25, "ふだんの場面は 0〜45 が目標（50 → 15 は近づいた）")
            T.expect(MethodOutcomeEvaluator.closenessGain(rec(85, 60, av: "other_model")) == nil, "式の版が違えば比べない")
            let feltWorse = MethodOutcomeEvaluator.evaluate(rec(85, 60, feeling: "worse"))!
            T.expect(feltWorse.value < 0.5, "数値は近づいても「逆に気になった」なら良い結果にしない: \(feltWorse.value)")
            var notDone = rec(85, 60, feeling: "muchCalmer"); notDone.completed = false
            T.expect(MethodOutcomeEvaluator.evaluate(notDone) == nil, "途中でやめたものは効果に数えない")
        }

        T.test("並べ替え: ルールの候補の中だけ・結果が 3 回分以上ある方法だけを入れ替える") {
            let recs = [MethodRecommendation(method: .breathing478, reason: "a", suggestedSeconds: 60),
                        MethodRecommendation(method: .stretch, reason: "b", suggestedSeconds: 60),
                        MethodRecommendation(method: .breathing214, reason: "c", suggestedSeconds: 60)]
            func r(_ method: String, _ feeling: String) -> MethodOutcomeRecord {
                MethodOutcomeRecord(id: UUID(), method: method, recommendedBy: .user, scene: "interview", startedAt: t0, completedAt: t0,
                                    completed: true, before: nil, after: nil, feeling: feeling, goalFit: nil, guideRecordID: nil)
            }
            let outcomes = (0..<3).map { _ in r("breathing214", "muchCalmer") } + (0..<3).map { _ in r("breathing478", "worse") }
                + [r("grounding", "muchCalmer")]
            let out = MethodOutcomeEvaluator.rerank(recs, records: outcomes, scene: "interview").map(\.method)
            T.expectEqual(out, [.breathing214, .stretch, .breathing478], "結果の良い 2-1-4 が前へ。ストレッチの位置は変えない・候補外は加えない")
            T.expectEqual(MethodOutcomeEvaluator.rerank(recs, records: [r("breathing214", "muchCalmer")], scene: nil).map(\.method),
                          recs.map(\.method), "1 回だけなら並べ替えない")
        }

        T.test("改善方法の記録: 開始・完了・再測定・感想・目的・ガイドの記録との結びつき（すべての方法）") {
            let store = ExperimentStore(defaults: T.freshDefaults("exp-recorder"))
            let rec = MethodOutcomeRecorder()
            let snap = GuideSnapshot(timestamp: t0, score: 70, confidence: 0, state: .overTense, heartRate: 90, hrv: nil,
                                     isMockData: false, heartRateSampleDate: t0, hrvSampleDate: nil,
                                     modelVersion: MWAcuteTensionEngine.modelVersion, scoreStatus: MWAcuteScoreStatus.liveExperimental.rawValue)
            rec.start(method: .muscleRelaxation, origin: .chat, scene: .interview, before: snap, store: store, at: t0)
            rec.completed(true, at: at(60)); rec.remeasured(after: snap); rec.feeling(.littleCalmer); rec.goalFit(true)
            let id = UUID(); rec.linkGuideRecord(id)
            let r = store.document.outcomes.first!
            T.expect(r.method == "muscle_relaxation" && r.recommendedBy == .chat && r.completed && r.remeasured
                     && r.feeling == "littleCalmer" && r.goalFit == true && r.guideRecordID == id, "\(r)")
            rec.start(method: .slidePuzzle, origin: .user, scene: nil, before: nil, store: store)
            rec.abandon()
            T.expect(store.document.outcomes.first!.completed == false, "途中でやめた記録も残す")
            let reloaded = ExperimentStore(defaults: UserDefaults(suiteName: "mindwave.tests.exp-recorder")!)
            T.expectEqual(reloaded.document.outcomes.count, 2, "端末内に保存される")
            reloaded.deleteAll()
            T.expect(ExperimentStore(defaults: UserDefaults(suiteName: "mindwave.tests.exp-recorder")!).document.outcomes.isEmpty, "すべて消せる")
        }

        // MARK: 記録の互換性・フラグ・接続口

        T.test("記録の互換性: 旧形式（式の版なし）を読める・旧形式の書き出しは変えない・新しい項目は往復する") {
            let old = #"{"captured_at":"2026-11-01T00:00:00Z","score":40,"confidence":0.5,"state":"optimal_tension","heart_rate_bpm":null,"hrv_sdnn_ms":null,"is_mock":false,"heart_rate_measured_at":null,"hrv_measured_at":null,"source":null}"#
            let dto = try MindWaveContract.makeDecoder().decode(GuideSnapshotDTO.self, from: Data(old.utf8))
            T.expect(dto.modelVersion == nil && dto.v2Score == nil, "旧形式は nil")
            let reencoded = String(data: try MindWaveContract.makeEncoder().encode(dto), encoding: .utf8)!
            T.expect(!reencoded.contains("model_version") && !reencoded.contains("v2_score"), "旧形式の出力に新しい項目を足さない")
            var withNew = dto; withNew.modelVersion = MWAcuteTensionEngine.modelVersion; withNew.scoreStatus = "live_experimental_unvalidated"; withNew.v2Score = 51.5
            let back = try MindWaveContract.makeDecoder().decode(GuideSnapshotDTO.self, from: try MindWaveContract.makeEncoder().encode(withNew))
            T.expectEqual(back, withNew)
            T.expectEqual(back.domainSnapshot.modelVersion, MWAcuteTensionEngine.modelVersion)
        }

        T.test("フラグは既定ですべてオフ・前提のフラグがオフなら使えない") {
            let f = ExperimentFlags(defaults: T.freshDefaults("exp-flags"))
            for x in ExperimentFlag.allCases { T.expect(!f.isOn(x), "\(x) は既定オフ") }
            f.set(.v2DrivesGraphic, true)
            T.expect(!f.isOn(.v2DrivesGraphic), "v2Parallel がオフなら使えない")
            f.set(.v2Parallel, true)
            T.expect(f.isOn(.v2DrivesGraphic), "両方オンで使える")
            let s = ExperimentSession(flags: ExperimentFlags(defaults: T.freshDefaults("exp-flags2")), store: ExperimentStore(defaults: T.freshDefaults("exp-flags2s")))
            s.begin(q0: 5, recentExercise: false, checkIn: nil, at: t0)
            T.expect(!s.v2.hasActiveSession && s.v2Result == nil, "オフなら v2 は計算しない")
        }

        T.test("カレンダー・位置情報: 未接続（既定）は許可を求めず何も返さない。予定の題名は端末内で分類だけ") {
            T.expect(!DisconnectedCalendarProvider().isAuthorized && DisconnectedCalendarProvider().upcoming(within: 60, now: t0).isEmpty, "予定")
            T.expect(!DisconnectedLocationProvider().isAuthorized && DisconnectedLocationProvider().currentPlace(now: t0) == nil, "場所")
            T.expectEqual(EventTitleClassifier.classify("○○社 一次面接"), .interviewExam)
            T.expectEqual(EventTitleClassifier.classify("ゼミ発表"), .presentation)
            T.expectEqual(EventTitleClassifier.classify("歯医者"), .other)
        }

        T.test("活動強度の表: METs − 1。強さ不明は nil（推定できないと扱う）") {
            T.expectEqual(ActivityKind.still.intensity, 0)
            T.expectEqual(ActivityKind.walking.intensity, 2.5)
            T.expect(ActivityKind.unknownExercise.intensity == nil, "強さ不明")
            for k in ActivityKind.allCases where k != .unknownExercise { T.expect((k.mets ?? 0) >= 1, "\(k)") }
        }
    }
}
