// CheckInAIService.swift
// Mokorin
//
// 状況確認画面（1033 の ContextCalibrationView）の自由入力・音声を、外部 AI（自前サーバー POST /v1/context-assist、step=checkin）で理解する。2026-11-24。
//
// - 使うのは、サーバーが設定済み かつ 利用者が外部AIへの文章送信に同意しているときだけ（同意は AI 相談・設定画面と共通）
// - 送るのは、この画面で利用者が入力した文章（健康の数値・連絡先は伏せる）と、選択肢で答えた内容（列挙値）だけ。
//   心拍・HRV・緊張スコアなどの計測値は送らない
// - 深刻な症状の言葉・STEP 3.5 の質問中は送らない（呼び出し側が CheckInQuestionnaire.canAskAI で判定）
// - 失敗したら端末内の処理に切り替え、AI が答えたようには表示しない（返答の出どころを画面に表示する）

import Foundation

@MainActor
final class CheckInAIService {

    /// 返答の出どころ（画面に表示する）
    enum Origin: Equatable {
        case openAI(model: String)
        case stub(model: String)
        /// 端末内（理由）
        case local(reason: String)

        var label: String {
            switch self {
            case .openAI: return "AI（OpenAI）"
            case .stub: return "スタブ（実際のAIではありません）"
            case .local: return "端末内"
            }
        }
    }

    struct Outcome {
        let checkIn: ContextAssistCheckInResultDTO?
        let reply: String
        let origin: Origin
        let emotion: MokorinEmotion
        let action: MokorinAction
    }

    private let consentStore: ChatTextConsentStore
    private let configurationProvider: () -> RemoteInsightConfiguration?
    private let clientFactory: (RemoteInsightConfiguration) -> ContextAssistClient
    private let conversationId = UUID()
    /// この画面の自由入力の会話（外部 AI へ送った発言と AI の返答だけ。メモリのみ・保存しない）
    private(set) var history: [ChatMessageDTO] = []

    init(consentStore: ChatTextConsentStore = ChatTextConsentStore(),
         configurationProvider: @escaping () -> RemoteInsightConfiguration? = { RemoteInsightConfiguration.load() },
         clientFactory: @escaping (RemoteInsightConfiguration) -> ContextAssistClient = { RemoteContextAssistClient(configuration: $0) }) {
        self.consentStore = consentStore
        self.configurationProvider = configurationProvider
        self.clientFactory = clientFactory
    }

    /// サーバーが設定済みか（未設定なら同意の案内も出さない）
    var isServerConfigured: Bool { configurationProvider() != nil }
    /// 外部 AI への文章送信に同意しているか（AI 相談・設定と共通。既定は未同意）
    var isConsented: Bool { consentStore.isConsented }
    /// 本人が同意・取り消しを選んだときだけ呼ぶ（自動では変えない）
    func setConsented(_ consented: Bool) { consentStore.setConsented(consented) }

    /// 外部 AI を使えない理由（nil = 使える）
    var unavailableReason: String? {
        if configurationProvider() == nil { return "サーバーが未設定のため端末内で応答しています" }
        if !consentStore.isConsented { return "外部AIへの送信に同意していないため端末内で応答しています（AI相談・設定で変更できます）" }
        return nil
    }

    /// 外部 AI に尋ねる。使えない・失敗したときは nil（呼び出し側が端末内で応答する）と理由を返す
    func ask(_ text: String, questionnaire: CheckInQuestionnaire, context: MeasurementContext) async -> (outcome: Outcome?, fallbackReason: String?) {
        if let reason = unavailableReason { return (nil, reason) }
        guard let configuration = configurationProvider() else { return (nil, "サーバーが未設定のため端末内で応答しています") }
        let redacted = OutboundTextGuard.redact(String(text.prefix(300))).text
        var messages = history.suffix(10).map { $0 }
        messages.append(ChatMessageDTO(role: .user, content: redacted))
        // 「回答済み」として伝えるのは本人が答えた内容だけ（推定は含めない）
        var checkIn = ContextAssistCheckInDTO(questionnaire.confirmedCheckIn)
        checkIn.tensionLevel = nil   // 緊張の強さ（3 択）は AI に渡さない・決めさせない
        let request = ContextAssistRequestDTO(
            requestId: UUID(), conversationId: conversationId, step: .checkin, messages: messages,
            current: ContextAssistCurrentDTO(scene: context.scene.rawValue,
                                             conditions: context.conditions.map(\.rawValue).sorted(),
                                             checkIn: checkIn, nextSlot: questionnaire.current?.slot.rawValue))
        do {
            let response = try await clientFactory(configuration).send(request)
            let reply = response.result.reply.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !reply.isEmpty else { return (nil, "AIの返答が空だったため端末内で応答しています") }
            history = Array((messages + [ChatMessageDTO(role: .assistant, content: String(reply.prefix(300)))]).suffix(12))
            var aiCheckIn = response.result.checkIn
            aiCheckIn?.tensionLevel = nil
            let expression = response.result.typedExpression
            let origin: Origin = response.provider == "openai" ? .openAI(model: response.model) : .stub(model: response.model)
            MindWaveDebugLogger.log(.insight, "checkin ai reply provider=\(response.provider) model=\(response.model)")
            return (Outcome(checkIn: aiCheckIn, reply: reply, origin: origin, emotion: expression.emotion, action: expression.action), nil)
        } catch {
            let code = (error as? InsightClientError)?.logCode ?? "unknown_error"
            MindWaveDebugLogger.log(.insight, "checkin ai failed -> local reason=\(code)")
            return (nil, "外部AIに接続できなかったため端末内で応答しています")
        }
    }
}
