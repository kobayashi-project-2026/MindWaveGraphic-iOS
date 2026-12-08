// AcuteV2Engine.swift
// Experimental
//
// 急性緊張スコア v2（acute_context_v2・試験実装・未検証）。2026-11-25。
// 1223 の v1（MWAcuteTensionEngine）は変更せず、同じ心拍を受け取って並行して計算する。通常のグラフィックには v1 を使う。
//
//   S₂(t) = clamp( 10·Q0ₖ + β·( R̄(t) − Rₖ ), 0, 100 )
//   R(tᵢ)  = HR(tᵢ) − P(tᵢ)                       … 体の動きでは説明できない心拍（試料ごと）
//   R̄(t)  = 直近 30 秒の R の平均（v1 の HR₃₀ と同じ窓・同じ鮮度の決まり）
//   P(t)   : 体の動きによる心拍の上昇。目標 g·I(t) へ 1 次遅れで近づく（上がるとき τ_on、下がるとき τ_off）
//            P(t+Δ) = target + (P(t) − target)·exp(−Δ/τ)   … 区間ごとに I が一定なら厳密
//   k      : 基準の番号（開始 0。本人が 3 択に答え直すたびに 1 つ進む）
//   Rₖ     : k 番目の基準の R の平均（開始は最初の 30 秒。答え直しはその時点の直近 30 秒）
//
// 体の動きがなく（P ≡ 0）答え直しもない（k = 0）とき、S₂ は v1 と同じ値になる（テストで確認）。
// 強さの分からない運動のあと（3τ_off の間）は P を推定できないため、本人の回答（10·Q0ₖ）を表示し「推定できない」とする。
// 開始直後に強さ不明の運動があったときは、その影響が消えてから基準（R₀）を取る（基準を体の動きで汚さない）。

import Foundation

nonisolated enum AcuteV2Status: String, Codable, Equatable, Sendable {
    case awaitingBaseline = "awaiting_baseline"
    /// 強さの分からない運動の影響が残っている（基準待ちを含む）
    case physicalUnknown = "physical_unknown"
    /// 答え直した基準の心拍がまだない
    case awaitingAnchor = "awaiting_anchor"
    case live = "live_v2_unvalidated"
    case staleHR = "stale_hr_holding_last_score"
}

nonisolated enum AnchorReason: String, Codable, Sendable {
    case start
    case proactiveAnswer = "proactive_answer"
    case userCorrection = "user_correction"
}

nonisolated struct AcuteV2Anchor: Equatable, Codable, Sendable {
    var q0: Double
    var at: Date
    var reason: AnchorReason
    /// この基準の R の平均（未確定は nil）
    var residual: Double?
}

nonisolated struct AcuteV2Result: Equatable, Sendable {
    let score: Double
    let status: AcuteV2Status
    /// 推定の幅（± 点）
    let bandPoints: Double
    /// 0〜1
    let confidence: Double
    /// 直近 30 秒の P の平均（bpm）
    let physicalBPM: Double
    /// 直近 30 秒の R の平均（bpm）
    let residualBPM: Double?
    /// 直近 30 秒の心拍の平均（bpm）
    let heartRateMeanBPM: Double?
    let anchorIndex: Int
    let anchorQ0: Double
    let anchorResidual: Double?
    let parametersVersion: String

    static let modelVersion = "acute_context_v2_unvalidated"
}

private nonisolated struct V2Sample: Equatable {
    let bpm: Double
    let at: Date
}

final class AcuteV2Engine {
    private(set) var parameters: AcuteV2Parameters
    private(set) var startDate: Date?
    private(set) var anchors: [AcuteV2Anchor] = []
    private(set) var activities: [ActivityEpisode] = []
    private(set) var contextFactors: Set<ContextFactor> = []
    private var samples: [V2Sample] = []
    private var sampleSource: String?
    private var lastLive: AcuteV2Result?

    static let baselineSeconds: TimeInterval = MWAcuteTensionEngine.baselineSeconds
    static let windowSeconds: TimeInterval = MWAcuteTensionEngine.movingAverageSeconds
    static let maxSampleAge: TimeInterval = MWAcuteTensionEngine.maxHRSampleAge
    static let minimumSamples = MWAcuteTensionEngine.minimumSamples
    /// 残す試料の長さ（答え直し・さかのぼった活動の再計算に使う）
    static let retainSeconds: TimeInterval = 15 * 60

    init(parameters: AcuteV2Parameters = .provisional) {
        self.parameters = parameters
    }

    var hasActiveSession: Bool { startDate != nil }
    var activeSource: String? { sampleSource }

    /// 計測の開始。recentExercise が true なら「直近 5 分に強さ不明の運動」として扱う
    @discardableResult
    func begin(q0: Double, recentExercise: Bool, contextFactors: Set<ContextFactor> = [], at date: Date = Date()) -> Bool {
        guard q0.isFinite, (0...10).contains(q0), date.timeIntervalSince1970.isFinite else { return false }
        startDate = date
        anchors = [AcuteV2Anchor(q0: q0, at: date, reason: .start, residual: nil)]
        activities = recentExercise
            ? [ActivityEpisode(kind: .unknownExercise, start: date.addingTimeInterval(-300), end: date, source: .startDeclaration)]
            : []
        self.contextFactors = contextFactors
        samples = []
        sampleSource = nil
        lastLive = nil
        return true
    }

    func finish() {
        startDate = nil
        anchors = []
        activities = []
        contextFactors = []
        samples = []
        sampleSource = nil
        lastLive = nil
    }

    /// 長期の学習で検証済みになった係数に差し替える（実験の設定でオンのときだけ呼ぶ）
    func apply(parameters: AcuteV2Parameters) {
        self.parameters = parameters
        recomputeAnchors()
    }

    func setContextFactors(_ factors: Set<ContextFactor>) { contextFactors = factors }
    func addContextFactor(_ factor: ContextFactor) { contextFactors.insert(factor) }

    /// v1 と同じ受け付けの決まり（範囲・時刻・鮮度・経路の固定・重複）
    @discardableResult
    func ingest(_ bpm: Double, measuredAt date: Date, source: String, receivedAt now: Date = Date()) -> Bool {
        guard let startDate,
              bpm.isFinite, (35...220).contains(bpm),
              date.timeIntervalSince1970.isFinite, now.timeIntervalSince1970.isFinite,
              date >= startDate, date <= now,
              now.timeIntervalSince(date) <= Self.windowSeconds,
              !source.isEmpty, sampleSource == nil || sampleSource == source,
              !samples.contains(where: { $0.at == date }) else { return false }
        sampleSource = source
        samples.append(V2Sample(bpm: bpm, at: date))
        samples.sort { $0.at < $1.at }
        let keepFrom = now.addingTimeInterval(-Self.retainSeconds)
        let baselineEnd = baselineWindow().end
        samples = samples.filter { $0.at >= keepFrom || $0.at <= baselineEnd }
        return true
    }

    /// 活動を加える（さかのぼってもよい）。基準も計算し直す
    func addActivity(_ episode: ActivityEpisode) {
        guard startDate != nil else { return }
        activities.append(episode)
        activities.sort { $0.start < $1.start }
        recomputeAnchors()
    }

    /// 本人の 3 択の答えで基準を取り直す（一時的な補正。この計測の中だけ）
    @discardableResult
    func reanchor(q0: Double, reason: AnchorReason, at date: Date = Date()) -> Bool {
        guard startDate != nil, q0.isFinite, (0...10).contains(q0) else { return false }
        var anchor = AcuteV2Anchor(q0: q0, at: date, reason: reason, residual: nil)
        anchor.residual = residualMean(in: date.addingTimeInterval(-Self.windowSeconds)...date, now: date)
        anchors.append(anchor)
        return true
    }

    // MARK: - 体の動き P(t)

    /// 時刻 t の P（bpm）と、強さ不明の運動の影響が残っているか
    func physicalComponent(at t: Date) -> (bpm: Double, unknown: Bool) {
        guard let startDate else { return (0, false) }
        let g = parameters.gainPerMET.value
        let tauOn = max(1, parameters.tauOn.value)
        let tauOff = max(1, parameters.tauOff.value)
        let unknownSpan = parameters.unknownRecoveryTauMultiple.value * tauOff
        var unknown = false
        // 区間の境目（活動の開始・終了）で区切り、各区間で目標 g·I は一定
        let origin = min(startDate, activities.map(\.start).min() ?? startDate)
        var edges: [Date] = [origin]
        for a in activities {
            if a.start > origin && a.start < t { edges.append(a.start) }
            if let e = a.end, e > origin, e < t { edges.append(e) }
            if a.kind.intensity == nil {
                let end = a.end ?? t
                if a.start <= t && t <= end.addingTimeInterval(unknownSpan) { unknown = true }
            }
        }
        edges.append(t)
        edges.sort()
        var p = 0.0
        for i in 0..<(edges.count - 1) {
            let a = edges[i], b = edges[i + 1]
            let dt = b.timeIntervalSince(a)
            guard dt > 0 else { continue }
            let mid = a.addingTimeInterval(dt / 2)
            // 区間中に続いている活動のうち強い方（重なりは最大を使う）。強さ不明は 0 として扱い unknown で示す
            let target = activities
                .filter { $0.start <= mid && ($0.end ?? .distantFuture) >= mid }
                .compactMap { $0.kind.intensity }
                .max()
                .map { g * $0 } ?? 0
            let tau = target > p ? tauOn : tauOff
            p = target + (p - target) * exp(-dt / tau)
        }
        return (max(0, p), unknown)
    }

    // MARK: - 評価

    func evaluate(at now: Date = Date()) -> AcuteV2Result? {
        guard let startDate, now.timeIntervalSince1970.isFinite, now >= startDate, !anchors.isEmpty else { return nil }
        let params = parameters
        let beta = params.beta.value
        let physicalNow = physicalComponent(at: now)

        // 基準 R₀ の確定（強さ不明の運動の影響が消えてから最初の 30 秒）
        if anchors[0].residual == nil {
            let w = baselineWindow()
            if now >= w.end {
                let initial = samples.filter { $0.at >= w.start && $0.at <= w.end && $0.at <= now }
                if initial.count >= Self.minimumSamples, let f = initial.first, let l = initial.last,
                   l.at.timeIntervalSince(f.at) >= 15 {
                    anchors[0].residual = initial.map { residual($0) }.reduce(0, +) / Double(initial.count)
                }
            }
        }
        // 答え直しの基準がまだなら、その後に届いた試料で確定する
        for i in anchors.indices where i > 0 && anchors[i].residual == nil {
            let a = anchors[i]
            anchors[i].residual = residualMean(in: a.at.addingTimeInterval(-Self.windowSeconds)...a.at.addingTimeInterval(Self.windowSeconds), now: now)
        }

        let k = anchors.count - 1
        let anchor = anchors[k]
        let subjective = min(100, max(0, 10 * anchor.q0))
        let ctxSigma = ContextFactorTable.uncertaintyBPM(contextFactors)

        func result(_ score: Double, _ status: AcuteV2Status, band: Double, physical: Double,
                    residual: Double?, hr: Double?) -> AcuteV2Result {
            let zero = max(1, params.confidenceZeroBandPoints.value)
            return AcuteV2Result(score: score, status: status, bandPoints: band,
                                 confidence: min(1, max(0, 1 - band / zero)),
                                 physicalBPM: physical, residualBPM: residual, heartRateMeanBPM: hr,
                                 anchorIndex: k, anchorQ0: anchor.q0, anchorResidual: anchor.residual,
                                 parametersVersion: params.version)
        }

        if physicalNow.unknown {
            // 運動の影響を推定できない: 本人の回答を表示（緊張がないとはみなさない）。幅は最大
            return result(subjective, .physicalUnknown, band: params.confidenceZeroBandPoints.value, physical: physicalNow.bpm, residual: nil, hr: nil)
        }
        guard anchors[0].residual != nil else {
            return result(subjective, .awaitingBaseline, band: params.confidenceZeroBandPoints.value, physical: physicalNow.bpm, residual: nil, hr: nil)
        }
        guard let anchorResidual = anchor.residual else {
            return result(subjective, .awaitingAnchor, band: params.confidenceZeroBandPoints.value / 2, physical: physicalNow.bpm, residual: nil, hr: nil)
        }
        let fresh = samples.filter {
            let age = now.timeIntervalSince($0.at)
            return age >= 0 && age <= Self.windowSeconds
        }
        let newestAge = samples.last.map { now.timeIntervalSince($0.at) } ?? .infinity
        guard newestAge >= 0, newestAge <= Self.maxSampleAge, !fresh.isEmpty else {
            if let lastLive {
                return AcuteV2Result(score: lastLive.score, status: .staleHR, bandPoints: lastLive.bandPoints,
                                     confidence: lastLive.confidence * 0.5, physicalBPM: lastLive.physicalBPM,
                                     residualBPM: lastLive.residualBPM, heartRateMeanBPM: lastLive.heartRateMeanBPM,
                                     anchorIndex: lastLive.anchorIndex, anchorQ0: lastLive.anchorQ0,
                                     anchorResidual: lastLive.anchorResidual, parametersVersion: lastLive.parametersVersion)
            }
            return result(subjective, .staleHR, band: params.confidenceZeroBandPoints.value, physical: physicalNow.bpm, residual: nil, hr: nil)
        }
        let n = Double(fresh.count)
        let hrMean = fresh.map(\.bpm).reduce(0, +) / n
        let pMean = fresh.map { physicalComponent(at: $0.at).bpm }.reduce(0, +) / n
        let rMean = hrMean - pMean
        let score = min(100, max(0, subjective + beta * (rMean - anchorResidual)))
        let sigmaPhys = params.physicalSigmaRatio.value * pMean
        let sigmaMeas = params.measurementSigmaBPM.value / n.squareRoot()
        let sigmaBPM = (sigmaPhys * sigmaPhys + sigmaMeas * sigmaMeas + ctxSigma * ctxSigma).squareRoot()
        let live = result(score, .live, band: beta * sigmaBPM, physical: pMean, residual: rMean, hr: hrMean)
        lastLive = live
        return live
    }

    // MARK: - 内部

    private func residual(_ s: V2Sample) -> Double { s.bpm - physicalComponent(at: s.at).bpm }

    private func residualMean(in range: ClosedRange<Date>, now: Date) -> Double? {
        let xs = samples.filter { range.contains($0.at) && $0.at <= now }
        guard !xs.isEmpty else { return nil }
        return xs.map { residual($0) }.reduce(0, +) / Double(xs.count)
    }

    /// 基準の窓。開始直後に強さ不明の運動の影響が残るときは、その影響が消えてから 30 秒
    private func baselineWindow() -> (start: Date, end: Date) {
        guard let startDate else { return (.distantPast, .distantPast) }
        let span = parameters.unknownRecoveryTauMultiple.value * max(1, parameters.tauOff.value)
        let unknownEnd = activities
            .filter { $0.kind.intensity == nil && $0.start <= startDate.addingTimeInterval(Self.baselineSeconds) }
            .map { ($0.end ?? startDate).addingTimeInterval(span) }
            .max()
        let s = max(startDate, unknownEnd ?? startDate)
        return (s, s.addingTimeInterval(Self.baselineSeconds))
    }

    /// 活動をさかのぼって加えたとき・係数を変えたときに、基準の R を計算し直す（試料が残っている範囲で）
    private func recomputeAnchors() {
        guard !anchors.isEmpty else { return }
        let w = baselineWindow()
        let initial = samples.filter { $0.at >= w.start && $0.at <= w.end }
        if initial.count >= Self.minimumSamples, let f = initial.first, let l = initial.last, l.at.timeIntervalSince(f.at) >= 15 {
            anchors[0].residual = initial.map { residual($0) }.reduce(0, +) / Double(initial.count)
        } else {
            anchors[0].residual = nil
        }
        for i in anchors.indices where i > 0 {
            let a = anchors[i]
            if let r = residualMean(in: a.at.addingTimeInterval(-Self.windowSeconds)...a.at, now: a.at) {
                anchors[i].residual = r
            }
        }
        lastLive = nil
    }
}
