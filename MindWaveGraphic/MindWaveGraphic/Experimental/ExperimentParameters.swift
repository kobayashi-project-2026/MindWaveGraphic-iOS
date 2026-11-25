// ExperimentParameters.swift
// Experimental
//
// v2（acute_context_v2・試験実装・未検証）の係数・活動強度の表・状況の補正表。2026-11-25。
//
// 決まり:
// - 係数にはすべて「状態」を付ける（1223 の指定 / 仮値 / 本人で検証済み）。仮値は研究上の根拠が確認されるまで仮値のまま扱う
// - AI は係数・補正値を作らない。AI（または端末内の処理）が出すのは決められた分類名だけで、
//   分類名 → 計算への影響は、この表（版の番号つき）でアプリが決める
// - 1223 の式（MWAcuteTensionEngine）は変更しない。v2 は並行して計算し、通常のグラフィックには v1 を使う

import Foundation

/// 係数の状態
nonisolated enum ParameterStatus: String, Codable, Equatable, Sendable {
    /// 1223（ne241223-rgb）が指定した値。母集団の回帰から求めた値で、個人内の時間変化への転用は未検証
    case researchSpecified = "research_specified"
    /// 仮値（工学的に置いた値。文献・データでの確認が必要）
    case provisional
    /// 本人のデータで学習し、学習用と評価用を分けた検証を通った値
    case personalValidated = "personal_validated"

    var label: String {
        switch self {
        case .researchSpecified: return "1223 指定（個人内は未検証）"
        case .provisional: return "仮値"
        case .personalValidated: return "本人で検証済み"
        }
    }
}

nonisolated struct ExperimentParameter: Equatable, Codable, Sendable {
    var value: Double
    var status: ParameterStatus
    /// 根拠・出典のメモ（画面・報告に出す）
    var note: String
}

/// v2 の係数一式
nonisolated struct AcuteV2Parameters: Equatable, Codable, Sendable {
    /// 表の版（記録に残す）
    var version: String
    /// β: 心拍 1 bpm あたりの点（v1 と同じ値から始める）
    var beta: ExperimentParameter
    /// g: 活動強度 1（METs − 1）あたりの、定常状態での心拍の上昇（bpm）
    var gainPerMET: ExperimentParameter
    /// τ_on: 活動を始めたときに心拍が上がる時定数（秒）
    var tauOn: ExperimentParameter
    /// τ_off: 活動をやめたあとに心拍が戻る時定数（秒）
    var tauOff: ExperimentParameter
    /// 体の動きの推定の不確かさ（P の何割か）
    var physicalSigmaRatio: ExperimentParameter
    /// 心拍 1 件あたりの測定のばらつき（bpm）
    var measurementSigmaBPM: ExperimentParameter
    /// 強さの分からない運動の影響が続くとみなす時間（τ_off の何倍か）
    var unknownRecoveryTauMultiple: ExperimentParameter
    /// 信頼度 0 になる推定の幅（点）
    var confidenceZeroBandPoints: ExperimentParameter

    static let defaultVersion = "acute_context_v2_provisional_20261125"

    static let provisional = AcuteV2Parameters(
        version: defaultVersion,
        beta: .init(value: 0.5772094747906776, status: .researchSpecified,
                    note: "1223 e60c8d4 の係数（GalaxyPPG 23人の回帰 0.03463 × 100/6）。個人内の時間変化・運動を除いた心拍への転用は未検証"),
        gainPerMET: .init(value: 10, status: .provisional,
                          note: "心拍予備能と酸素摂取予備能がほぼ比例するという関係から、安静 70・最大 190 bpm・最大 12 METs の人で約 11 bpm/MET。体力で 8〜12 と幅がある。本人のデータで更新する"),
        tauOn: .init(value: 30, status: .provisional, note: "運動開始時の心拍の立ち上がり（数十秒）。文献での確認が必要"),
        tauOff: .init(value: 60, status: .provisional, note: "運動後の心拍回復の速い成分（数十秒〜1分程度）。体力・強度で変わる。本人のデータで更新する"),
        physicalSigmaRatio: .init(value: 0.3, status: .provisional, note: "活動強度の推定（申告・表）の誤差をおおまかに 3 割とした"),
        measurementSigmaBPM: .init(value: 3, status: .provisional, note: "Apple Watch の光学式心拍の短時間のばらつきの目安。安静・運動で変わる"),
        unknownRecoveryTauMultiple: .init(value: 3, status: .provisional, note: "1 次遅れで 3τ たつと影響は約 5% まで減る"),
        confidenceZeroBandPoints: .init(value: 20, status: .provisional, note: "推定の幅が ±20 点を超えたら、数値はほぼ参考にならないとみなす")
    )

    /// 一覧（画面・報告用）
    var all: [(name: String, parameter: ExperimentParameter)] {
        [("β（点/bpm）", beta), ("g（bpm/MET）", gainPerMET), ("τ_on（秒）", tauOn), ("τ_off（秒）", tauOff),
         ("体の動きの不確かさ（割合）", physicalSigmaRatio), ("測定のばらつき（bpm）", measurementSigmaBPM),
         ("強さ不明の運動の影響（τ_off の倍数）", unknownRecoveryTauMultiple), ("信頼度 0 の幅（点）", confidenceZeroBandPoints)]
    }
}

// MARK: - 活動強度（METs）

/// 体の動きの種類。強さは METs（安静 = 1）。
/// 値は身体活動の METs 一覧（Compendium of Physical Activities, Ainsworth ら 2011）のおおよその値で、すべて仮値（確認が必要）
nonisolated enum ActivityKind: String, CaseIterable, Codable, Sendable {
    case still
    case walkingSlow = "walking_slow"
    case walking
    case briskWalking = "brisk_walking"
    case stairs
    case cycling
    case running
    /// 運動したが強さが分からない（「直近 5 分に運動した」など）
    case unknownExercise = "unknown_exercise"

    var label: String {
        switch self {
        case .still: return "じっとしていた"
        case .walkingSlow: return "ゆっくり歩いた"
        case .walking: return "歩いた"
        case .briskWalking: return "急いで歩いた"
        case .stairs: return "階段をのぼった"
        case .cycling: return "自転車に乗った"
        case .running: return "走った"
        case .unknownExercise: return "運動した（強さは不明）"
        }
    }

    /// METs（nil = 分からない）
    var mets: Double? {
        switch self {
        case .still: return 1.0
        case .walkingSlow: return 2.8      // 3.2 km/h 前後
        case .walking: return 3.5          // 4.8 km/h 前後
        case .briskWalking: return 4.3     // 5.6 km/h 前後
        case .stairs: return 6.0           // ゆっくり 4.0〜速く 8.8 の中間（幅が大きい）
        case .cycling: return 7.0          // 一般的な速さ
        case .running: return 8.0          // ジョギング 7.0〜8 km/h 走 8.3
        case .unknownExercise: return nil
        }
    }

    /// 活動強度 I = METs − 1（安静 = 0）。分からないときは nil
    var intensity: Double? { mets.map { max(0, $0 - 1) } }

    /// 自発的な対話で本人が選べる動き
    static let selectable: [ActivityKind] = [.walking, .briskWalking, .stairs, .running, .cycling]
}

/// 活動の出どころ
nonisolated enum ActivitySource: String, Codable, Sendable {
    /// 計測開始前の「直近 5 分に運動した」
    case startDeclaration = "start_declaration"
    /// 計測中のボタン「計測中に運動した」
    case manualButton = "manual_button"
    /// もこりんの問いかけへの答え
    case proactiveAnswer = "proactive_answer"
    /// 体の動きのセンサー（未実装。将来）
    case motionSensor = "motion_sensor"
}

/// 計測中のひとまとまりの活動（終わりが nil = 続いている）
nonisolated struct ActivityEpisode: Equatable, Codable, Sendable {
    var kind: ActivityKind
    var start: Date
    var end: Date?
    var source: ActivitySource
}

// MARK: - 状況の補正（AI・本人の答え → 計算への影響）

/// 計算に影響しうる状況（分類名）。AI は分類名を提案するだけで、確定は本人（source = .user）
nonisolated enum ContextFactor: String, CaseIterable, Codable, Sendable {
    case sleepLack = "sleep_lack"
    case caffeine
    case fatigue
    case unwell

    var label: String {
        switch self {
        case .sleepLack: return "睡眠不足"
        case .caffeine: return "カフェイン"
        case .fatigue: return "疲れ"
        case .unwell: return "体調不良"
        }
    }
}

/// 状況の影響の種類（どこに効くか）
nonisolated enum ContextEffect: Equatable, Sendable {
    /// 心拍の測定の不確かさを広げる（bpm）。スコアそのものは動かさない
    case widenUncertainty(bpm: Double)
}

/// 状況 → 計算への影響の表（版の番号つき）。
/// 睡眠不足・カフェイン・疲れ・体調不良は心拍を上げうるが、上がり幅は人と状況で大きく違い、
/// 1223 の係数の学習にも使っていないため、スコアを足し引きしない。不確かさ（推定の幅・信頼度）だけを変える
nonisolated enum ContextFactorTable {
    static let version = "context_factor_table_20261125"

    static func effect(of factor: ContextFactor) -> ContextEffect {
        switch factor {
        case .sleepLack: return .widenUncertainty(bpm: 2)   // 仮値
        case .caffeine: return .widenUncertainty(bpm: 3)    // 仮値（習慣的な摂取では心拍への影響が小さいという報告もある）
        case .fatigue: return .widenUncertainty(bpm: 2)     // 仮値
        case .unwell: return .widenUncertainty(bpm: 5)      // 仮値（発熱では心拍が上がるが、体温が分からない）
        }
    }

    /// 状況確認で本人が答えた内容（source = .user のものだけ）から、計算に関わる状況を選ぶ。
    /// 推測（.inferred）・AI の提案のままの値は使わない
    static func factors(from checkIn: MokorinCheckIn?) -> Set<ContextFactor> {
        guard let c = checkIn else { return [] }
        var out: Set<ContextFactor> = []
        if let s = c.sleep, s.source == .user, s.value == .under3 || s.value == .h3to5 { out.insert(.sleepLack) }
        if let d = c.condition, d.source == .user {
            switch d.value {
            case .veryTired, .sluggish: out.insert(.fatigue)
            case .unwell: out.insert(.unwell)
            default: break
            }
        }
        return out
    }

    /// 状況の不確かさの合計（bpm、二乗和の平方根）
    static func uncertaintyBPM(_ factors: Set<ContextFactor>) -> Double {
        let sq = factors.reduce(0.0) { acc, f in
            if case .widenUncertainty(let b) = effect(of: f) { return acc + b * b }
            return acc
        }
        return sq.squareRoot()
    }
}
