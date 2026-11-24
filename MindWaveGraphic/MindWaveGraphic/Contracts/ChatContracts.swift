// ChatContracts.swift
// Contracts
//
// iOS アプリ ⇄ 自前APIサーバー（server/src/chat.ts）間の AI 相談（POST /v1/chat）の JSON 契約。
// 片方を変更したら、もう片方・docs/OPENAI_CHAT_ARCHITECTURE.md・テストを同時に更新すること。
//
// データ最小化の方針:
// - 送るのは「利用者が入力した文章と直近の会話」「利用者が選んだ場面」だけ
// - 計測の要約（context.measurement）は、利用者の同意と本物の利用者認証が揃うまで常に null
// - 端末ID・氏名・メール・日時・メモは送らない

import Foundation

/// 発言者
nonisolated enum ChatRoleCode: String, Codable, Equatable, Sendable {
    case user, assistant
}

/// 1 発言
nonisolated struct ChatMessageDTO: Codable, Equatable, Sendable {
    var role: ChatRoleCode
    var content: String
}

/// 計測の要約（数値ではなく分類のみ）。現在は送信しない（ChatBiometricPolicy）
nonisolated struct ChatMeasurementContextDTO: Codable, Equatable, Sendable {
    var source: DataSourceCode
    var isMock: Bool
    var state: MindStateCode?
    var hrvStatus: String
    var baselineStatus: String
    var dataAgeSeconds: Int?

    enum CodingKeys: String, CodingKey {
        case source, state
        case isMock         = "is_mock"
        case hrvStatus      = "hrv_status"
        case baselineStatus = "baseline_status"
        case dataAgeSeconds = "data_age_seconds"
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(source, forKey: .source)
        try c.encode(isMock, forKey: .isMock)
        try c.encode(state, forKey: .state)
        try c.encode(hrvStatus, forKey: .hrvStatus)
        try c.encode(baselineStatus, forKey: .baselineStatus)
        try c.encode(dataAgeSeconds, forKey: .dataAgeSeconds)
    }
}

/// 会話の補足情報
nonisolated struct ChatContextDTO: Codable, Equatable, Sendable {
    /// 状況確認で選んだ場面（ContextScene.rawValue）。未選択は null
    var scene: String?
    var measurement: ChatMeasurementContextDTO?
    /// 測定前の会話（STEP 0〜6）と AI 相談で本人が答えた内容（列挙値のみ。計測値ではない）。
    /// 分かっている項目がないときは送らない（2026-11-17 追加。古いサーバーとの互換のため省略可能）
    var checkIn: ContextAssistCheckInDTO? = nil

    enum CodingKeys: String, CodingKey {
        case scene, measurement
        case checkIn = "check_in"
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(scene, forKey: .scene)
        try c.encode(measurement, forKey: .measurement)
        try c.encodeIfPresent(checkIn, forKey: .checkIn)
    }
}

/// 同意情報（計測の要約の送信に対する同意）
nonisolated struct ChatConsentDTO: Codable, Equatable, Sendable {
    var biometricContextConsented: Bool
    var consentVersion: Int

    enum CodingKeys: String, CodingKey {
        case biometricContextConsented = "biometric_context_consented"
        case consentVersion            = "consent_version"
    }
}

/// POST /v1/chat リクエスト
nonisolated struct ChatRequestDTO: Codable, Equatable, Sendable {
    var schemaVersion: Int = MindWaveContract.schemaVersion
    var requestId: UUID
    /// アプリ起動中の1つの会話を表す ID（リセットで作り直す。端末・利用者の識別には使わない）
    var conversationId: UUID
    var locale: String = "ja-JP"
    /// 古い順。最後は必ず user
    var messages: [ChatMessageDTO]
    var context: ChatContextDTO
    var consent: ChatConsentDTO

    enum CodingKeys: String, CodingKey {
        case schemaVersion  = "schema_version"
        case requestId      = "request_id"
        case conversationId = "conversation_id"
        case locale, messages, context, consent
    }
}

/// 利用量（監視用）
nonisolated struct ChatUsageDTO: Codable, Equatable, Sendable {
    var inputTokens: Int
    var outputTokens: Int
    var reasoningTokens: Int
    var totalTokens: Int

    enum CodingKeys: String, CodingKey {
        case inputTokens     = "input_tokens"
        case outputTokens    = "output_tokens"
        case reasoningTokens = "reasoning_tokens"
        case totalTokens     = "total_tokens"
    }
}

/// 返答本文
nonisolated struct ChatReplyDTO: Codable, Equatable, Sendable {
    var text: String
    /// 出力トークン上限で途中終了した
    var truncated: Bool
}

/// POST /v1/chat の 200 レスポンス
nonisolated struct ChatResponseDTO: Codable, Equatable, Sendable {
    var schemaVersion: Int
    var requestId: UUID
    var conversationId: UUID
    /// "openai" = 実際の OpenAI / "openai-stub" = ローカル開発用スタブ（実際の AI ではない）
    var provider: String
    var model: String
    var generatedAt: Date
    var reply: ChatReplyDTO
    /// 構造化された返答（2026-11-24 追加。古いサーバーでは nil）
    var result: ChatStructuredResultDTO? = nil
    var usage: ChatUsageDTO?

    enum CodingKeys: String, CodingKey {
        case schemaVersion  = "schema_version"
        case requestId      = "request_id"
        case conversationId = "conversation_id"
        case provider, model, reply, usage, result
        case generatedAt    = "generated_at"
    }

    /// スタブ（実際の AI ではない）による返答か
    var isStub: Bool { provider != "openai" }
}

/// AI の構造化された返答（server/src/chat.ts の ChatStructuredResult）。値はアプリ側でも検証してから使う
nonisolated struct ChatStructuredResultDTO: Codable, Equatable, Sendable {
    var reply: String
    var checkIn: ContextAssistCheckInResultDTO?
    var suggestedMethods: [String]
    var proposal: String
    var safety: String
    var emotion: String
    var action: String

    enum CodingKeys: String, CodingKey {
        case reply, proposal, safety, emotion, action
        case checkIn = "check_in", suggestedMethods = "suggested_methods"
    }
}

/// AI からの操作の提案（アプリで検証済み）。どれも利用者がボタンを押したときだけ画面を開く（自動では実行しない）
nonisolated struct ChatAIProposal: Equatable, Sendable {
    enum Action: String, Equatable, Sendable {
        case none
        /// 改善方法の画面を開く（方法の開始は、その画面で本人が「開始」を押す）
        case openImprovement = "open_improvement"
        /// 状況確認を開く
        case openCheckin = "open_checkin"
        /// ホームへ（計測の開始は、ホームの「計測開始」と計測前の確認で本人が行う）
        case goMeasure = "go_measure"
    }
    var methods: [ImprovementMethod]
    var action: Action
    /// 深刻な症状の可能性（相談先の案内を表示し、方法を出さない）
    var seekHelp: Bool
    var emotion: MokorinEmotion
    var motion: MokorinAction
    /// AI が勧めた方法のうち、アプリにない（または上限を超えた）ために使わなかったものがある
    var droppedMethods: Bool = false

    static let empty = ChatAIProposal(methods: [], action: .none, seekHelp: false, emotion: .calm, motion: .nod)

    /// サーバーの値をアプリ側でも検証する（未知の値は使わない・方法は最大 2 つ・深刻な症状では提案を出さない）
    static func validated(_ r: ChatStructuredResultDTO?) -> ChatAIProposal {
        guard let r else { return .empty }
        let seekHelp = r.safety == "seek_help"
        var seen = Set<ImprovementMethod>()
        let methods = r.suggestedMethods.compactMap(ImprovementMethod.init(rawValue:)).filter { seen.insert($0).inserted }
        return ChatAIProposal(
            methods: seekHelp ? [] : Array(methods.prefix(2)),
            action: seekHelp ? .none : (Action(rawValue: r.proposal) ?? .none),
            seekHelp: seekHelp,
            emotion: MokorinEmotion(rawValue: r.emotion) ?? .calm,
            motion: MokorinAction(rawValue: r.action) ?? .nod,
            droppedMethods: !seekHelp && Set(r.suggestedMethods).count > min(methods.count, 2))
    }
}

/// 上限（server/src/chat.ts の CHAT_DEFAULTS と同じ値）
nonisolated enum ChatLimits {
    static let maxMessages = 12
    static let maxUserChars = 500
    static let maxAssistantChars = 1500
    static let maxTotalChars = 8000
    static let maxReplyChars = 1500
}

/// 応答の検証（サーバーでも検証済みだが、アプリ側でも確認する）
nonisolated enum ChatResponseValidation {
    static func validate(_ r: ChatResponseDTO, expectedRequestId: UUID, expectedConversationId: UUID) throws {
        guard MindWaveContract.isSupported(schemaVersion: r.schemaVersion) else { throw ContractError.unsupportedSchemaVersion(r.schemaVersion) }
        guard r.requestId == expectedRequestId else { throw ContractError.inconsistent("request_id mismatch") }
        guard r.conversationId == expectedConversationId else { throw ContractError.inconsistent("conversation_id mismatch") }
        let text = r.reply.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw ContractError.inconsistent("reply empty") }
        guard text.count <= ChatLimits.maxReplyChars else { throw ContractError.inconsistent("reply too long") }
        guard r.provider == "openai" || r.provider == "openai-stub" else { throw ContractError.inconsistent("unknown provider") }
    }
}
