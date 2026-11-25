// PersonalLearning.swift
// Experimental
//
// 個人差の学習（長期）と、改善方法の評価。2026-11-25。端末内だけで計算する（外部 AI は使わない）。
//
// 一時的な補正と長期的な学習を分ける:
// - 一時的な補正: その計測の中の基準の取り直し（AcuteV2Engine.reanchor）。計測が終わったら消える
// - 長期的な学習: 記録（ExperimentStore）から計算し直す。学習用（古い 70%）と評価用（新しい 30%）を時刻で分け、
//   評価用で既定値より誤差が小さくなったときだけ「採用候補」にする。採用は実験の設定がオンのときだけ・元に戻せる

import Foundation

// MARK: - β の学習

/// 同じ計測の中で続けて答えた 2 回の基準から作る組（x: R の変化 bpm、y: 本人の答えの変化 点）
nonisolated struct AnchorPair: Equatable, Sendable {
    var at: Date
    var deltaResidual: Double
    var deltaPoints: Double
}

nonisolated struct CalibrationCandidate: Codable, Equatable, Sendable {
    var beta: Double
    var betaRaw: Double?
    var nTrain: Int
    var nEval: Int
    var maeDefault: Double?
    var maePersonal: Double?
    var accepted: Bool
    var reason: String
    var computedAt: Date
}

nonisolated enum PersonalCalibrationLearner {
    /// 既定値へ寄せる強さ（件数 k で半分ずつ）。仮値
    static let shrinkK: Double = 10
    /// 学習用の最低件数。仮値（模擬データでの確認: テスト参照）
    static let minTrain = 10
    static let minEval = 3
    /// 評価用で、既定値より何割以上誤差が小さいと採用するか。仮値
    static let minImprovement = 0.05
    /// β の範囲（既定値の何倍まで）
    static let betaRange: ClosedRange<Double> = 0.5...1.5
    /// 基準の組として使う条件: 体の動きの推定が大きくない・R の変化が小さすぎない
    static let minAbsDeltaResidual: Double = 2

    /// 記録から組を作る（強さ不明の運動の影響があった基準・未確定の基準は使わない）
    static func pairs(from sessions: [ComparisonSession]) -> [AnchorPair] {
        var out: [AnchorPair] = []
        for s in sessions {
            let anchors = s.anchors.sorted { $0.at < $1.at }
            guard anchors.count >= 2 else { continue }
            for i in 1..<anchors.count {
                guard let r0 = anchors[i - 1].residual, let r1 = anchors[i].residual else { continue }
                let dx = r1 - r0
                guard abs(dx) >= minAbsDeltaResidual else { continue }
                out.append(AnchorPair(at: anchors[i].at, deltaResidual: dx, deltaPoints: 10 * (anchors[i].q0 - anchors[i - 1].q0)))
            }
        }
        return out.sorted { $0.at < $1.at }
    }

    /// 時刻で学習用・評価用に分ける（新しい 30% を評価用）
    static func split(_ pairs: [AnchorPair]) -> (train: [AnchorPair], eval: [AnchorPair]) {
        let sorted = pairs.sorted { $0.at < $1.at }
        let nEval = Int((Double(sorted.count) * 0.3).rounded(.up))
        return (Array(sorted.dropLast(nEval)), Array(sorted.suffix(nEval)))
    }

    static func mae(_ xs: [AnchorPair], beta: Double) -> Double? {
        guard !xs.isEmpty else { return nil }
        return xs.map { abs($0.deltaPoints - beta * $0.deltaResidual) }.reduce(0, +) / Double(xs.count)
    }

    static func learnBeta(pairs: [AnchorPair], defaultBeta: Double, now: Date = Date()) -> CalibrationCandidate {
        let (train, eval) = split(pairs)
        let sxx = train.map { $0.deltaResidual * $0.deltaResidual }.reduce(0, +)
        let sxy = train.map { $0.deltaResidual * $0.deltaPoints }.reduce(0, +)
        let raw: Double? = sxx > 0 ? sxy / sxx : nil
        let n = Double(train.count)
        let shrunk = raw.map { (n * $0 + shrinkK * defaultBeta) / (n + shrinkK) } ?? defaultBeta
        let beta = min(defaultBeta * betaRange.upperBound, max(defaultBeta * betaRange.lowerBound, shrunk))
        let maeD = mae(eval, beta: defaultBeta), maeP = mae(eval, beta: beta)
        var accepted = false
        let reason: String
        if train.count < minTrain {
            reason = "学習用の組が \(train.count) 件（\(minTrain) 件以上で判定）"
        } else if eval.count < minEval {
            reason = "評価用の組が \(eval.count) 件（\(minEval) 件以上で判定）"
        } else if let d = maeD, let p = maeP, p <= d * (1 - minImprovement) {
            accepted = true
            reason = "評価用で誤差が既定値 \(String(format: "%.1f", d)) → \(String(format: "%.1f", p)) 点に減った"
        } else {
            reason = "評価用で既定値より十分に良くならなかった"
        }
        return CalibrationCandidate(beta: beta, betaRaw: raw, nTrain: train.count, nEval: eval.count,
                                    maeDefault: maeD, maePersonal: maeP, accepted: accepted, reason: reason, computedAt: now)
    }
}

// MARK: - 傾向（長期）の要約

/// 状況別の緊張の傾向・訂正の傾向・運動後の回復など（端末内の要約。問いかけの選び方と報告に使い、スコアは動かさない）
nonisolated struct PersonalTendencySummary: Equatable, Sendable {
    /// 状況（SituationKind.rawValue）ごとの、開始時の答えが「とても強く」だった割合と件数
    var strongShareBySituation: [String: (share: Double, n: Int)]
    /// 数値の訂正の向き（＋ = 実際はもっと緊張していると言うことが多い）
    var numericCorrectionBias: Double?
    var numericCorrectionCount: Int
    /// 見え方の訂正の件数（グラフィック担当への資料）
    var expressionCorrectionCounts: [String: Int]
    /// 運動後の回復の時定数の推定（秒）。データが足りなければ nil
    var recoveryTauSeconds: Double?
    var recoverySegments: Int

    static func == (a: Self, b: Self) -> Bool {
        a.numericCorrectionBias == b.numericCorrectionBias && a.numericCorrectionCount == b.numericCorrectionCount
            && a.expressionCorrectionCounts == b.expressionCorrectionCounts && a.recoveryTauSeconds == b.recoveryTauSeconds
            && a.strongShareBySituation.mapValues(\.n) == b.strongShareBySituation.mapValues(\.n)
    }

    /// その状況で強い緊張が多いか（3 件以上・半分以上）
    func isOftenStrong(_ situation: String?) -> Bool {
        guard let situation, let v = strongShareBySituation[situation] else { return false }
        return v.n >= 3 && v.share >= 0.5
    }

    static func make(sessions: [ComparisonSession], corrections: [CorrectionRecord]) -> PersonalTendencySummary {
        var bySituation: [String: (strong: Int, n: Int)] = [:]
        for s in sessions {
            guard let sit = s.situation, let first = s.anchors.first else { continue }
            var v = bySituation[sit] ?? (0, 0)
            v.n += 1
            if first.q0 >= AcuteTensionChoice.strong.q0 - 0.01 { v.strong += 1 }
            bySituation[sit] = v
        }
        let numeric = corrections.filter { $0.kind.isNumeric }
        let higher: Int = numeric.filter { $0.kind == .feelsHigher }.count
        let lower: Int = numeric.filter { $0.kind == .feelsLower }.count
        let bias: Double? = numeric.isEmpty ? nil : Double(higher - lower) / Double(numeric.count)
        var expr: [String: Int] = [:]
        for c in corrections where !c.kind.isNumeric { expr[c.kind.rawValue, default: 0] += 1 }
        let recovery = RecoveryEstimator.estimate(sessions: sessions)
        return PersonalTendencySummary(
            strongShareBySituation: bySituation.mapValues { (Double($0.strong) / Double(max(1, $0.n)), $0.n) },
            numericCorrectionBias: bias, numericCorrectionCount: numeric.count,
            expressionCorrectionCounts: expr, recoveryTauSeconds: recovery.tau, recoverySegments: recovery.segments)
    }
}

/// 運動後の回復の速さの推定（記録の心拍から。活動の終わりのあと、心拍の上昇分が 1/e まで下がる時間）
nonisolated enum RecoveryEstimator {
    static func estimate(sessions: [ComparisonSession]) -> (tau: Double?, segments: Int) {
        var taus: [Double] = []
        for s in sessions {
            for a in s.activities where a.kind.intensity != nil {
                guard let end = a.end else { continue }
                // 活動の前の最初の心拍を、その人の落ち着いた心拍の目安にする
                let beforePoints: [ComparisonPoint] = s.points.filter { (p: ComparisonPoint) -> Bool in p.heartRate != nil && p.t < a.start }
                guard let rest: Double = beforePoints.first?.heartRate else { continue }
                let limit: Date = end.addingTimeInterval(300)
                let after: [ComparisonPoint] = s.points.filter { (p: ComparisonPoint) -> Bool in p.t >= end && p.t <= limit && p.heartRate != nil }
                guard let peak: Double = after.first?.heartRate, peak - rest >= 10 else { continue }
                let target: Double = rest + (peak - rest) / M_E
                if let hit = after.first(where: { (p: ComparisonPoint) -> Bool in (p.heartRate ?? Double.infinity) <= target }) {
                    taus.append(hit.t.timeIntervalSince(end))
                }
            }
        }
        guard taus.count >= 3 else { return (nil, taus.count) }
        let sorted = taus.sorted()
        return (sorted[sorted.count / 2], taus.count)
    }
}

// MARK: - 改善方法の評価（目標の状態への近さ＋本人の感想）

enum MethodOutcomeEvaluator {
    /// 状況ごとの目標の範囲（仮値。1223・チームで決める）。
    /// 予定の前は「適度な緊張」（MindState の適度な範囲 33〜69）、それ以外は落ち着いた範囲
    static func targetBand(scene: String) -> ClosedRange<Double> {
        switch MeasurementScene(rawValue: scene) {
        case .interview, .speech, .meeting, .sports, .study, .social: return 33...69
        default: return 0...45
        }
    }

    static func distance(_ x: Double, to band: ClosedRange<Double>) -> Double {
        x < band.lowerBound ? band.lowerBound - x : (x > band.upperBound ? x - band.upperBound : 0)
    }

    /// 目標への近づき（−1〜1）。同じ式の版の実測が前後にそろっているときだけ
    static func closenessGain(_ r: MethodOutcomeRecord) -> Double? {
        guard let b = r.before, let a = r.after, b.isLiveMeasurement, a.isLiveMeasurement,
              b.modelVersion != nil, b.modelVersion == a.modelVersion else { return nil }
        let band = targetBand(scene: r.scene)
        return max(-1, min(1, (distance(b.score, to: band) - distance(a.score, to: band)) / 20))
    }

    /// 感想（0〜1）。分からない・未回答は nil
    static func feelingValue(_ raw: String?) -> Double? {
        switch raw.flatMap(ReflectionAnswer.init(rawValue:)) {
        case .muchCalmer: return 1
        case .littleCalmer: return 0.75
        case .noChange: return 0.4
        case .worse: return 0
        default: return nil
        }
    }

    /// 1 回の結果の良さ（0〜1）と重み。最後まで行っていない・どちらの手がかりもないものは数えない
    static func evaluate(_ r: MethodOutcomeRecord) -> (value: Double, weight: Double)? {
        guard r.completed else { return nil }
        let feel = feelingValue(r.feeling)
        let close = closenessGain(r).map { ($0 + 1) / 2 }
        var value: Double
        var weight: Double
        switch (feel, close) {
        case let (f?, c?): value = 0.6 * f + 0.4 * c; weight = 1
        case let (f?, nil): value = f; weight = 0.8
        case let (nil, c?): value = c; weight = 0.5   // 本人の感想がない数値だけの結果は軽く数える
        default: return nil
        }
        if let fit = r.goalFit { value = min(1, max(0, value + (fit ? 0.1 : -0.1))) }
        // 感想と数値が食い違う（数値は近づいたのに「逆に気になった」など）ときは本人の感想を優先（上の重みで 6 割以上）
        return (value, weight)
    }

    /// 方法ごとの評価（事前分布 Beta(1,1) を使った平均）
    static func scores(_ records: [MethodOutcomeRecord], scene: String? = nil) -> [String: (mean: Double, weight: Double, n: Int)] {
        var acc: [String: (s: Double, w: Double, n: Int)] = [:]
        for r in records where scene == nil || r.scene == scene {
            guard let e = evaluate(r) else { continue }
            var v = acc[r.method] ?? (0, 0, 0)
            v.s += e.value * e.weight; v.w += e.weight; v.n += 1
            acc[r.method] = v
        }
        return acc.mapValues { ((1 + $0.s) / (2 + $0.w), $0.w, $0.n) }
    }

    /// 重みの合計がこれ以上の方法だけ、並べ替えに使う（約 3 回分）。仮値
    static let minWeightForRanking = 2.0

    /// ルールの候補の中で、本人の結果の良い順に並べ替える（候補にない方法は加えない。結果の少ない方法は元の順のまま）
    static func rerank(_ recs: [MethodRecommendation], records: [MethodOutcomeRecord], scene: String?) -> [MethodRecommendation] {
        let sc = scores(records, scene: scene)
        let scoreAll = scores(records)
        func key(_ m: ImprovementMethod) -> Double? {
            let v = sc[m.rawValue] ?? scoreAll[m.rawValue]
            guard let v, v.weight >= minWeightForRanking else { return nil }
            return v.mean
        }
        // 結果のある方法だけを、その位置の中で良い順に入れ替える（結果のない方法の位置は変えない）
        let keyed = recs.enumerated().compactMap { i, r in key(r.method).map { (i, r, $0) } }
        let sortedKeyed = keyed.sorted { $0.2 != $1.2 ? $0.2 > $1.2 : $0.0 < $1.0 }
        var out = recs
        for (slot, item) in zip(keyed.map(\.0), sortedKeyed) { out[slot] = item.1 }
        return out
    }
}
