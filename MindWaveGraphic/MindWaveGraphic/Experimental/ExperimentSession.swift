// ExperimentSession.swift
// Experimental
//
// 実験モードのまとめ役（MindWaveViewModel が持つ）。2026-11-25。
// - v2 を v1 と同じ心拍で並行して計算し、比較を 10 秒ごとに記録する
// - もこりんからの問いかけ（検知 → 頻度の上限 → 質問 → 答え → 再計算）
// - 本人の訂正（数値の違いは一時的な基準の取り直し、見え方の違いは記録だけ）
// - 長期の学習（記録から計算。採用は検証を通ったときだけ）
// フラグがすべてオフ（既定）のときは何もしない。外部への送信はしない。

import Foundation
import Combine

final class ExperimentSession: ObservableObject {
    let flags: ExperimentFlags
    let store: ExperimentStore
    let v2: AcuteV2Engine
    var questionWriter: ProactiveQuestionWriter = TemplateQuestionWriter()
    var calendar: CalendarContextProviding = DisconnectedCalendarProvider()
    var location: LocationContextProviding = DisconnectedLocationProvider()

    @Published private(set) var v2Result: AcuteV2Result?
    @Published private(set) var activePrompt: ProactivePrompt?
    /// もこりんの短い返事（答えたあと・訂正のあと）
    @Published private(set) var reply: String?

    private(set) var detector = SuddenRiseDetector()
    private(set) var limiter = ProactiveRateLimiter()
    private var comparison: ComparisonSession?
    private var lastPointAt: Date?
    private var lastQuestionID: String?
    private var promptShownAt: Date?
    /// 運動の終わり（落ち着いたころに尋ねる）
    private var pendingPostExerciseSince: Date?
    private var baseContext = ProactiveContext.empty

    init(flags: ExperimentFlags = ExperimentFlags(), store: ExperimentStore = ExperimentStore(), v2: AcuteV2Engine = AcuteV2Engine()) {
        self.flags = flags
        self.store = store
        self.v2 = v2
    }

    var isV2On: Bool { flags.isOn(.v2Parallel) }
    var drivesGraphic: Bool { flags.isOn(.v2DrivesGraphic) && v2.hasActiveSession }

    /// 使う係数（検証を通った個人の β は、フラグがオンのときだけ）
    func currentParameters() -> AcuteV2Parameters {
        var p = AcuteV2Parameters.provisional
        if flags.isOn(.personalCalibration), let b = store.document.calibration.acceptedBeta {
            p.beta = ExperimentParameter(value: b, status: .personalValidated, note: "本人の記録で学習（学習用と評価用を分けた検証を通過）")
            p.version += "+personal_beta"
        }
        return p
    }

    // MARK: - 計測

    func begin(q0: Double, recentExercise: Bool, checkIn: MokorinCheckIn?, at now: Date = Date()) {
        guard isV2On else { return }
        v2.apply(parameters: currentParameters())
        let factors = ContextFactorTable.factors(from: checkIn)
        guard v2.begin(q0: q0, recentExercise: recentExercise, contextFactors: factors, at: now) else { return }
        let situation = checkIn?.situation.flatMap { $0.source == .user ? $0.value : nil }
        let cause = checkIn?.causes.flatMap { $0.source == .user ? $0.value.sorted { $0.rawValue < $1.rawValue }.first : nil }
        let tendency = PersonalTendencySummary.make(sessions: store.document.sessions, corrections: store.document.corrections)
        baseContext = ProactiveContext(situation: situation, mainCause: cause,
                                       oftenStrongInSituation: tendency.isOftenStrong(situation?.rawValue),
                                       hour: Calendar.current.component(.hour, from: now))
        comparison = ComparisonSession(id: UUID(), startedAt: now, endedAt: nil, v2ParametersVersion: v2.parameters.version,
                                       contextFactors: factors.map(\.rawValue).sorted(), anchors: v2.anchors,
                                       activities: v2.activities, points: [], situation: situation?.rawValue)
        detector = SuddenRiseDetector()
        limiter.newSession()
        activePrompt = nil
        reply = nil
        lastPointAt = nil
        pendingPostExerciseSince = recentExercise ? now : nil
    }

    func ingest(_ bpm: Double, measuredAt: Date, source: String, receivedAt: Date) {
        guard v2.hasActiveSession else { return }
        v2.ingest(bpm, measuredAt: measuredAt, source: source, receivedAt: receivedAt)
    }

    /// 「計測中に運動した」（強さ不明。直前 2 分を運動として扱い、落ち着いたら尋ねる）
    func markExercise(at now: Date = Date()) {
        guard v2.hasActiveSession else { return }
        v2.addActivity(ActivityEpisode(kind: .unknownExercise, start: now.addingTimeInterval(-120), end: now, source: .manualButton))
        pendingPostExerciseSince = now
    }

    /// 1 秒ごと（MindWaveViewModel.refreshAcuteScore から）
    func tick(now: Date, v1: MWAcuteScoreResult?, sdnn: Double?) {
        guard v2.hasActiveSession else { return }
        let r = v2.evaluate(at: now)
        v2Result = r
        if let r, let v1, lastPointAt.map({ now.timeIntervalSince($0) >= 10 }) ?? true {
            lastPointAt = now
            comparison?.points.append(ComparisonPoint(t: now, v1: v1.score, v1Status: v1.status.rawValue, v2: r.score,
                                                      v2Status: r.status.rawValue, v2Band: r.bandPoints,
                                                      physicalBPM: r.physicalBPM, heartRate: r.heartRateMeanBPM, sdnn: sdnn))
            saveComparison()
        }
        if let p = activePrompt, let shown = promptShownAt, now.timeIntervalSince(shown) >= limiter.policy.answerTimeout {
            record(p, answer: nil, freeText: false, action: "timeout", now: now)
            limiter.recordIgnoredOrDeclined()
            activePrompt = nil
        }
        guard flags.isOn(.proactiveDialogue), activePrompt == nil, let r else { return }
        let rise = detector.add(residual: r.residualBPM, physicalBPM: r.physicalBPM, status: r.status, at: now)
        var trigger: ProactiveTrigger?
        if let since = pendingPostExerciseSince, now.timeIntervalSince(since) >= limiter.policy.postExerciseDelay {
            trigger = .postExercise
        } else if rise != nil {
            trigger = .suddenRise
        } else if let e = calendar.upcoming(within: 30, now: now).first, e.startsInMinutes <= 30, lastQuestionID?.hasPrefix("event") != true {
            trigger = .upcomingEvent
        }
        guard let trigger, limiter.canAsk(at: now) else { return }
        if trigger == .postExercise { pendingPostExerciseSince = nil }
        var ctx = baseContext
        ctx.recentActivity = v2.activities.last?.kind
        ctx.upcomingEvent = calendar.upcoming(within: 120, now: now).first
        ctx.place = location.currentPlace(now: now)
        ctx.hour = Calendar.current.component(.hour, from: now)
        show(questionWriter.prompt(for: trigger, context: ctx, avoiding: lastQuestionID, at: now), now: now)
        limiter.recordAsked(at: now)
    }

    func finish(at now: Date = Date()) {
        guard v2.hasActiveSession else { return }
        if let p = activePrompt { record(p, answer: nil, freeText: false, action: "session_ended", now: now) }
        comparison?.endedAt = now
        saveComparison()
        comparison = nil
        v2.finish()
        activePrompt = nil
        pendingPostExerciseSince = nil
    }

    // MARK: - 問いかけへの答え

    func answer(_ a: ProactiveAnswer, byFreeText: Bool = false, at now: Date = Date()) {
        guard let p = activePrompt else { return }
        var action = "none"
        switch a {
        case .moved(let kind):
            v2.addActivity(ActivityEpisode(kind: kind, start: p.detectedAt.addingTimeInterval(-90), end: now, source: .proactiveAnswer))
            pendingPostExerciseSince = now
            action = "activity_added"
            reply = "\(kind.label)ぶんの心拍を差し引いて、計算し直したよ。落ち着いたころにまた聞くね。"
        case .tense, .eventWorry:
            record(p, answer: a, freeText: byFreeText, action: "follow_up", now: now)
            limiter.recordAnswered()
            activePrompt = TemplateQuestionWriter.tensionFollowUp(after: p, at: now)
            promptShownAt = now
            return
        case .q0(let c):
            v2.reanchor(q0: c.q0, reason: .proactiveAnswer, at: now)
            action = "reanchored"
            reply = "教えてくれてありがとう。「\(c.label)」を基準にして、計算し直したよ。"
        case .caffeine:
            v2.addContextFactor(.caffeine)
            action = "factor_added"
            reply = "わかった。カフェインのぶん、推定の幅を広めにしたよ（数値は足し引きしないよ）。"
        case .nothing:
            reply = "わかった。そのまま続けるね。"
        case .decline:
            limiter.recordIgnoredOrDeclined()
            reply = "うん、答えなくて大丈夫だよ。"
            record(p, answer: a, freeText: byFreeText, action: "declined", now: now)
            activePrompt = nil
            syncComparison()
            return
        }
        limiter.recordAnswered()
        record(p, answer: a, freeText: byFreeText, action: action, now: now)
        activePrompt = nil
        syncComparison()
    }

    /// 自由入力（本文は保存しない）。分からなければ false（ボタンで選んでもらう）
    @discardableResult
    func answerFreeText(_ text: String, at now: Date = Date()) -> Bool {
        guard let p = activePrompt else { return false }
        guard let a = ProactiveFreeTextInterpreter.interpret(text, followUp: p.isTensionFollowUp) else {
            reply = "ありがとう。うまく分からなかったから、ボタンから選んでくれる？"
            return false
        }
        answer(a, byFreeText: true, at: now)
        return true
    }

    /// 閉じる（無視）・「今日は話しかけない」
    func dismissPrompt(muteSession: Bool, at now: Date = Date()) {
        guard let p = activePrompt else { return }
        record(p, answer: nil, freeText: false, action: muteSession ? "muted" : "dismissed", now: now)
        limiter.recordIgnoredOrDeclined()
        if muteSession { limiter.muteForSession() }
        activePrompt = nil
        reply = muteSession ? "わかった。今回の計測ではもう話しかけないね。" : nil
    }

    func clearReply() { reply = nil }

    // MARK: - 本人の訂正

    /// 訂正を記録する。数値の違いで 3 択の答えがあり計測中なら、この計測の中だけ基準を取り直す（v1 は変えない）
    @discardableResult
    func correct(_ kind: CorrectionKind, displayedScore: Double?, displayedModelVersion: String?,
                 newTension: AcuteTensionChoice?, at now: Date = Date()) -> String {
        var applied = false
        if kind.isNumeric, let c = newTension, v2.hasActiveSession {
            applied = v2.reanchor(q0: c.q0, reason: .userCorrection, at: now)
            syncComparison()
        }
        store.addCorrection(CorrectionRecord(id: UUID(), at: now, kind: kind, displayedScore: displayedScore,
                                             displayedModelVersion: displayedModelVersion, v2Score: v2Result?.score,
                                             newQ0: kind.isNumeric ? newTension?.q0 : nil, appliedTemporarily: applied))
        let message: String
        if !kind.isNumeric {
            message = "見え方のこととして記録したよ。数値は変えないよ。"
        } else if applied {
            message = drivesGraphic
                ? "教えてくれてありがとう。今回の計測だけ、その答えを基準にしてグラフィックを計算し直したよ。"
                : "教えてくれてありがとう。今回の計測だけ、試作の式（v2）をその答えで計算し直したよ。表示の式（1223）はそのままだよ。"
        } else {
            message = "教えてくれてありがとう。記録したよ（計測中ではないので、数値は計算し直さないよ）。"
        }
        reply = message
        return message
    }

    // MARK: - 長期の学習

    /// 記録から β を学習して候補を残す（採用は accepted のときだけ・フラグがオンのとき使われる）
    @discardableResult
    func runLongTermLearning(at now: Date = Date()) -> CalibrationCandidate {
        let pairs = PersonalCalibrationLearner.pairs(from: store.document.sessions)
        let cand = PersonalCalibrationLearner.learnBeta(pairs: pairs, defaultBeta: AcuteV2Parameters.provisional.beta.value, now: now)
        var state = store.document.calibration
        state.lastCandidate = cand
        if cand.accepted {
            state.previousBeta = state.acceptedBeta
            state.acceptedBeta = cand.beta
            state.acceptedAt = now
        }
        store.setCalibration(state)
        return cand
    }

    /// 採用した個人の係数を元に戻す
    func revertCalibration() {
        var state = store.document.calibration
        state.acceptedBeta = state.previousBeta
        state.previousBeta = nil
        state.acceptedAt = state.acceptedBeta == nil ? nil : state.acceptedAt
        store.setCalibration(state)
    }

    var tendency: PersonalTendencySummary {
        PersonalTendencySummary.make(sessions: store.document.sessions, corrections: store.document.corrections)
    }

    #if DEBUG
    /// テスト・画面確認用: 問いかけを直接出す（検知を通さない）
    func debugShow(_ p: ProactivePrompt, at now: Date? = nil) { show(p, now: now ?? p.detectedAt) }
    #endif

    // MARK: - 内部

    private func show(_ p: ProactivePrompt, now: Date) {
        activePrompt = p
        promptShownAt = now
        lastQuestionID = p.questionID
        reply = nil
    }

    private func record(_ p: ProactivePrompt, answer: ProactiveAnswer?, freeText: Bool, action: String, now: Date) {
        store.addPrompt(ProactivePromptRecord(id: UUID(), at: now, trigger: p.trigger.rawValue, questionID: p.questionID,
                                              answer: answer?.id, answeredByFreeText: freeText, action: action,
                                              respondedAfterSeconds: promptShownAt.map { now.timeIntervalSince($0) }))
    }

    private func syncComparison() {
        comparison?.anchors = v2.anchors
        comparison?.activities = v2.activities
        comparison?.contextFactors = v2.contextFactors.map(\.rawValue).sorted()
        saveComparison()
    }

    private func saveComparison() {
        guard var c = comparison else { return }
        c.anchors = v2.anchors
        c.activities = v2.activities
        store.upsertSession(c)
    }
}
