// ExperimentRecords.swift
// Experimental
//
// 実験モードの機能フラグと、改善方法の結果・訂正・もこりんの問いかけ・v1/v2 の比較の記録。2026-11-25。
//
// - 記録は端末内（UserDefaults の "mindwave.experiment.v1.json"）だけに保存し、外部へは送らない
// - 既存の履歴（mindwave.guideHistory.v3.json / v2）の形式は変えない。改善方法の結果はガイドの記録と id で結ぶ
// - 自由入力の本文は保存しない（分類した結果だけ）。設定からすべて消せる

import Foundation
import Combine

// MARK: - 機能フラグ（すべて既定オフ）

nonisolated enum ExperimentFlag: String, CaseIterable, Sendable {
    /// v2 を v1 と並行して計算し、比較を記録・表示する
    case v2Parallel = "exp.v2Parallel"
    /// グラフィックに v2 を使う（v2Parallel が必要。既定は v1）
    case v2DrivesGraphic = "exp.v2DrivesGraphic"
    /// もこりんからの問いかけ（急な変化の検知）
    case proactiveDialogue = "exp.proactiveDialogue"
    /// 「違う？」の訂正
    case userCorrection = "exp.userCorrection"
    /// 本人の結果で改善方法の並びを変える
    case personalizedRanking = "exp.personalizedRanking"
    /// 検証を通った個人の係数を v2 に使う
    case personalCalibration = "exp.personalCalibration"

    var title: String {
        switch self {
        case .v2Parallel: return "v2 を並行して計算する"
        case .v2DrivesGraphic: return "グラフィックに v2 を使う"
        case .proactiveDialogue: return "もこりんから話しかける"
        case .userCorrection: return "「違う？」で伝える"
        case .personalizedRanking: return "自分の結果で改善方法を並べる"
        case .personalCalibration: return "検証済みの個人の係数を使う"
        }
    }

    var detail: String {
        switch self {
        case .v2Parallel: return "体の動きの推定・答え直し・信頼度を含む試作の式（未検証）を、1223 の式と並べて計算します。表示は変わりません。"
        case .v2DrivesGraphic: return "グラフィックの元を v2 に切り替えます（研究用）。オフなら 1223 の式です。"
        case .proactiveDialogue: return "計測中に心拍が急に上がったときなどに、もこりんが短く尋ねます。無視・拒否できます。"
        case .userCorrection: return "グラフィックが実際と違うときに、数値の違いか見え方の違いかを伝えられます。"
        case .personalizedRanking: return "これまでの結果（目標への近さと感想）で、おすすめの順番を変えます。"
        case .personalCalibration: return "学習用と評価用を分けた検証を通った係数だけを使います。"
        }
    }

    /// 前提になるフラグ
    var requires: ExperimentFlag? {
        switch self {
        case .v2DrivesGraphic, .proactiveDialogue, .personalCalibration: return .v2Parallel
        default: return nil
        }
    }
}

nonisolated struct ExperimentFlags {
    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func isOn(_ flag: ExperimentFlag) -> Bool {
        #if DEBUG
        if ProcessInfo.processInfo.environment["MW_EXP_ALL"] == "1" { return flag != .v2DrivesGraphic || ProcessInfo.processInfo.environment["MW_EXP_V2_GRAPHIC"] == "1" }
        #endif
        guard defaults.bool(forKey: flag.rawValue) else { return false }
        if let r = flag.requires { return isOn(r) }
        return true
    }

    func set(_ flag: ExperimentFlag, _ on: Bool) { defaults.set(on, forKey: flag.rawValue) }
}

// MARK: - 記録

/// だれ（何）が勧めた方法か
nonisolated enum RecommendationOrigin: String, Codable, Sendable {
    /// AI 相談（OpenAI）で選ばれた（将来、相談の出どころを引き継いだとき）
    case ai
    /// AI 相談の画面で選ばれた（AI・スタブ・端末内のルールのどれかは区別していない）
    case chat
    /// 端末内のルール（MokorinMethodAdvisor）の 1 番目
    case rules
    /// 本人が一覧から選んだ
    case user
    case unknown
}

/// 改善前後の測定 1 回分
nonisolated struct OutcomeMeasurement: Codable, Equatable, Sendable {
    var at: Date
    var score: Double
    var modelVersion: String?
    var scoreStatus: String?
    var v2Score: Double?
    var v2Confidence: Double?
    var heartRate: Double?
    var isMock: Bool

    @MainActor init(snapshot s: GuideSnapshot) {
        at = s.timestamp; score = s.score; modelVersion = s.modelVersion; scoreStatus = s.scoreStatus
        v2Score = s.v2Score; v2Confidence = s.v2Confidence; heartRate = s.heartRate; isMock = s.isMockData
    }

    init(at: Date, score: Double, modelVersion: String?, scoreStatus: String?, v2Score: Double? = nil,
         v2Confidence: Double? = nil, heartRate: Double? = nil, isMock: Bool = false) {
        self.at = at; self.score = score; self.modelVersion = modelVersion; self.scoreStatus = scoreStatus
        self.v2Score = v2Score; self.v2Confidence = v2Confidence; self.heartRate = heartRate; self.isMock = isMock
    }

    /// 比較に使える実測か（Mock でなく、v1 が心拍で更新されていた）
    var isLiveMeasurement: Bool { !isMock && scoreStatus == MWAcuteScoreStatus.liveExperimental.rawValue }
}

/// 改善方法を 1 回行った記録（すべての方法: 呼吸法・パズル・ツボ押し・手順だけの方法）
nonisolated struct MethodOutcomeRecord: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    /// ImprovementMethod.rawValue
    var method: String
    var recommendedBy: RecommendationOrigin
    /// その時点の場面（MeasurementScene.rawValue）
    var scene: String
    var startedAt: Date
    var completedAt: Date?
    /// 最後まで行ったか（途中でやめたら false）
    var completed: Bool
    var before: OutcomeMeasurement?
    var after: OutcomeMeasurement?
    /// ReflectionAnswer.rawValue（本人の感想）
    var feeling: String?
    /// 目的に合っていたか（nil = 未回答）
    var goalFit: Bool?
    /// 結びつくガイドの記録（GuideSessionRecord.id。保存されたときだけ）
    var guideRecordID: UUID?

    var remeasured: Bool { after != nil }
}

/// 本人による訂正の種類（数値の誤りと、グラフィックの表現の誤りを分ける）
nonisolated enum CorrectionKind: String, Codable, CaseIterable, Sendable {
    // 数値（緊張の強さ）の違い → この計測の中で基準を取り直す（一時的）。長期の学習には記録として使う
    case feelsHigher = "feels_higher"
    case feelsLower = "feels_lower"
    // グラフィックの表現の違い → 数値は変えない。見え方の記録（グラフィック担当への資料）
    case motionTooStrong = "motion_too_strong"
    case motionTooWeak = "motion_too_weak"
    case colorMismatch = "color_mismatch"
    case moodMismatch = "mood_mismatch"
    case expressionOther = "expression_other"

    var isNumeric: Bool { self == .feelsHigher || self == .feelsLower }

    var label: String {
        switch self {
        case .feelsHigher: return "実際はもっと緊張している"
        case .feelsLower: return "実際はもっと落ち着いている"
        case .motionTooStrong: return "動き（揺れ）が強すぎる"
        case .motionTooWeak: return "動き（揺れ）が弱すぎる"
        case .colorMismatch: return "色が気持ちと合わない"
        case .moodMismatch: return "雰囲気が気持ちと合わない"
        case .expressionOther: return "そのほかの見え方"
        }
    }

    static let numeric: [CorrectionKind] = [.feelsHigher, .feelsLower]
    static let expression: [CorrectionKind] = [.motionTooStrong, .motionTooWeak, .colorMismatch, .moodMismatch, .expressionOther]
}

nonisolated struct CorrectionRecord: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var at: Date
    var kind: CorrectionKind
    /// そのとき表示していた値（v1）と v2
    var displayedScore: Double?
    var displayedModelVersion: String?
    var v2Score: Double?
    /// 数値の訂正で本人が答え直した Q0（3 択の値）
    var newQ0: Double?
    /// 計測中で、基準の取り直し（一時的な補正）をしたか
    var appliedTemporarily: Bool
}

/// もこりんからの問いかけ 1 回分（本文は保存しない。分類だけ）
nonisolated struct ProactivePromptRecord: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var at: Date
    var trigger: String
    var questionID: String
    /// 選んだ答え（ProactiveAnswer の識別子）。nil = 無視・閉じた
    var answer: String?
    /// 自由入力で答えたか（本文は保存しない）
    var answeredByFreeText: Bool
    /// 答えで行ったこと（例: activity_added / reanchored / factor_added / none）
    var action: String
    var respondedAfterSeconds: Double?
}

/// v1 と v2 の比較の 1 点（10 秒ごとに間引く）
nonisolated struct ComparisonPoint: Codable, Equatable, Sendable {
    var t: Date
    var v1: Double
    var v1Status: String
    var v2: Double?
    var v2Status: String?
    var v2Band: Double?
    var physicalBPM: Double?
    var heartRate: Double?
    /// SDNN（記録だけ。計算には使わない）
    var sdnn: Double?
}

/// 1 回の計測（急性セッション）の比較の記録
nonisolated struct ComparisonSession: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var startedAt: Date
    var endedAt: Date?
    var v2ParametersVersion: String
    var contextFactors: [String]
    var anchors: [AcuteV2Anchor]
    var activities: [ActivityEpisode]
    var points: [ComparisonPoint]
    /// その計測の場面（SituationKind.rawValue。分かるときだけ）
    var situation: String?
}

/// 長期の学習で採用した個人の係数（版の番号つき・元に戻せる）
nonisolated struct PersonalCalibrationState: Codable, Equatable, Sendable {
    var acceptedBeta: Double?
    var acceptedAt: Date?
    var lastCandidate: CalibrationCandidate?
    /// 1 つ前の採用値（元に戻す用）
    var previousBeta: Double?
}

nonisolated struct ExperimentDocument: Codable, Equatable, Sendable {
    var schemaVersion: Int = 1
    var outcomes: [MethodOutcomeRecord] = []
    var corrections: [CorrectionRecord] = []
    var prompts: [ProactivePromptRecord] = []
    var sessions: [ComparisonSession] = []
    var calibration = PersonalCalibrationState()
}

/// 実験の記録の保存先（端末内のみ）
final class ExperimentStore: ObservableObject {
    static let defaultsKey = "mindwave.experiment.v1.json"
    static let maxOutcomes = 500, maxCorrections = 500, maxPrompts = 500, maxSessions = 60, maxPointsPerSession = 720

    @Published private(set) var document = ExperimentDocument()
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.defaultsKey),
           let doc = try? MindWaveContract.makeDecoder().decode(ExperimentDocument.self, from: data) {
            document = doc
        }
    }

    // 改善方法の結果
    func upsertOutcome(_ r: MethodOutcomeRecord) {
        if let i = document.outcomes.firstIndex(where: { $0.id == r.id }) { document.outcomes[i] = r }
        else { document.outcomes.insert(r, at: 0) }
        document.outcomes = Array(document.outcomes.prefix(Self.maxOutcomes))
        save()
    }

    func outcome(id: UUID) -> MethodOutcomeRecord? { document.outcomes.first { $0.id == id } }

    func updateOutcome(id: UUID, _ change: (inout MethodOutcomeRecord) -> Void) {
        guard var r = outcome(id: id) else { return }
        change(&r)
        upsertOutcome(r)
    }

    func addCorrection(_ c: CorrectionRecord) {
        document.corrections.insert(c, at: 0)
        document.corrections = Array(document.corrections.prefix(Self.maxCorrections))
        save()
    }

    func addPrompt(_ p: ProactivePromptRecord) {
        document.prompts.insert(p, at: 0)
        document.prompts = Array(document.prompts.prefix(Self.maxPrompts))
        save()
    }

    func upsertSession(_ s: ComparisonSession) {
        var s = s
        if s.points.count > Self.maxPointsPerSession { s.points = Array(s.points.suffix(Self.maxPointsPerSession)) }
        if let i = document.sessions.firstIndex(where: { $0.id == s.id }) { document.sessions[i] = s }
        else { document.sessions.insert(s, at: 0) }
        document.sessions = Array(document.sessions.prefix(Self.maxSessions))
        save()
    }

    func setCalibration(_ c: PersonalCalibrationState) {
        document.calibration = c
        save()
    }

    /// すべて消す（設定から）
    func deleteAll() {
        document = ExperimentDocument()
        defaults.removeObject(forKey: Self.defaultsKey)
    }

    private func save() {
        guard let data = try? MindWaveContract.makeEncoder().encode(document) else {
            MindWaveDebugLogger.log(.error, "[Experiment] encode failed")
            return
        }
        defaults.set(data, forKey: Self.defaultsKey)
    }
}
