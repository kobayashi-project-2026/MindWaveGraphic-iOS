// AIConnectionTests.swift
// 2026-11-24 AI 接続: 構造化された返答の検証・送信前の保護・AI 相談と状況確認画面の AI の使い方（通信は偽のクライアント。実際の AI ではない）

import Foundation

enum AIConnectionTests {
    typealias T = TestHarness

    static let config = RemoteInsightConfiguration(baseURL: URL(string: "https://ai.example.test")!,
                                                   clientToken: "test-client-token-0123456789", timeout: 2)

    static func structured(methods: [String] = [], proposal: String = "none", safety: String = "none",
                           checkIn: ContextAssistCheckInResultDTO? = nil, emotion: String = "calm") -> ChatStructuredResultDTO {
        ChatStructuredResultDTO(reply: "r", checkIn: checkIn, suggestedMethods: methods, proposal: proposal,
                                safety: safety, emotion: emotion, action: "nod")
    }

    static func aiClient(reply: String = "明日は面接なんだね。2-1-4 呼吸を試してみる？",
                         result: ChatStructuredResultDTO?) -> FakeChatClient {
        FakeChatClient { req in
            ChatResponseDTO(schemaVersion: 1, requestId: req.requestId, conversationId: req.conversationId,
                            provider: "openai", model: "test-model", generatedAt: Date(),
                            reply: ChatReplyDTO(text: reply, truncated: false), result: result, usage: nil)
        }
    }

    @MainActor
    static func makeChat(_ client: FakeChatClient, name: String = #function) -> ChatViewModel {
        let store = ChatTextConsentStore(defaults: T.freshDefaults("ai-\(name)"))
        store.setConsented(true)
        return ChatViewModel(consentStore: store, configurationProvider: { config }, clientFactory: { _ in client })
    }

    @MainActor
    static func run() async {
        T.suite("AI 接続 / 送信前の保護・提案の検証")

        T.test("送信前の保護: 健康の数値と連絡先を伏せ、気持ちの言葉・予定の数字は残す（サーバーと同じ規則）") {
            let r = OutboundTextGuard.redact("心拍が120bpmで血圧は130/80、体温36.8℃。ドキドキする。a.b@example.com 090-1234-5678")
            for s in ["120", "130/80", "36.8", "example.com", "1234"] { T.expect(!r.text.contains(s), "\(s) を伏せる: \(r.text)") }
            T.expect(r.text.contains("ドキドキする"), "気持ちは残す")
            T.expectEqual(OutboundTextGuard.redact("明日の10時から面接。3回目の練習").text, "明日の10時から面接。3回目の練習")
        }

        T.test("AI の提案をアプリでも検証: 未知の方法・操作は使わない、方法は最大 2 つ、深刻な症状では提案を出さない") {
            let p = ChatAIProposal.validated(structured(methods: ["breathing214", "jogging", "slide_puzzle", "hand_acupressure"],
                                                        proposal: "start_now", emotion: "angry"))
            T.expectEqual(p.methods, [.breathing214, .slidePuzzle])
            T.expectEqual(p.action, .none, "自動で始める提案は受け付けない")
            T.expectEqual(p.emotion, .calm)
            let help = ChatAIProposal.validated(structured(methods: ["breathing478"], proposal: "open_improvement", safety: "seek_help"))
            T.expect(help.seekHelp && help.methods.isEmpty && help.action == .none, "相談先の案内だけ")
            T.expectEqual(ChatAIProposal.validated(nil), .empty, "古いサーバー（構造化なし）")
        }

        T.test("2026-11-25 再監査: 数値だけでなく、病名・服薬・名前・住所・年齢・URL・施設名も伏せる。ふつうの言葉は残す") {
            let r = OutboundTextGuard.redact("田中さんと面接。うつ病で通院中、睡眠薬を飲んでる。東京都新宿区の20歳。https://example.com 山田病院")
            for x in ["田中", "うつ病", "通院", "睡眠薬", "新宿", "20歳", "example.com", "山田病院"] { T.expect(!r.text.contains(x), "\(x) を伏せる: \(r.text)") }
            T.expect(r.text.contains("面接"), "予定は残す")
            T.expectEqual(OutboundTextGuard.redact("お母さんに話した。担任の先生も来る。昨日はあまり眠れなかった").text,
                          "お母さんに話した。担任の先生も来る。昨日はあまり眠れなかった", "家族・役割の言葉はそのまま")
        }

        T.test("改善方法の照合: AI が勧められる方法はすべてアプリで実行・表示できる（呼吸・パズル・ツボ押し・手順の方法）") {
            for m in ImprovementMethod.allCases {
                let runnable = m.guideExercise != nil || m.interactiveExercise != nil || !m.steps.isEmpty
                T.expect(runnable, "\(m.rawValue) の行き先がある")
            }
            T.expectEqual(ImprovementMethod.allCases.count, 16, "サーバーの IMPROVEMENT_METHODS と同じ 16 種類")
        }

        T.suite("AI 接続 / AI 相談（偽のクライアント）")

        await T.test("AI が勧めた方法がアプリにないときは、別の方法に置き換えない（おすすめを出さない）") {
            let vm = makeChat(aiClient(result: structured(methods: ["yoga", "aromatherapy"], proposal: "open_improvement")))
            await vm.submit("気分転換したい")
            T.expect(vm.latestProposal?.droppedMethods == true, "使わなかった方法がある")
            T.expect(vm.recommendations.isEmpty, "端末内の規則の方法に置き換えない")
        }

        await T.test("状況確認の外部AIの同意: 既定はオフ。本人が選んだときだけ変わる") {
            let store = ChatTextConsentStore(defaults: T.freshDefaults("checkin-consent"))
            let service = CheckInAIService(consentStore: store, configurationProvider: { config },
                                           clientFactory: { _ in FakeContextClient.returning(reply: "x", scene: nil) })
            T.expect(!service.isConsented && service.isServerConfigured, "既定はオフ")
            T.expect(service.unavailableReason != nil, "同意がなければ端末内")
            service.setConsented(true)
            T.expect(service.isConsented && service.unavailableReason == nil, "本人が同意すると使える")
            service.setConsented(false)
            T.expect(!service.isConsented, "取り消せる")
        }


        await T.test("AI の読み取りで会話の記録を更新し、AI が勧めた方法をおすすめに出す（出どころは AI）。緊張の強さは使わない") {
            var ci = ContextAssistCheckInResultDTO()
            ci.situation = "interview_exam"; ci.timing = "tomorrow_or_later"; ci.tensionLevel = 90
            let vm = makeChat(aiClient(result: structured(methods: ["breathing214"], proposal: "open_improvement", checkIn: ci)))
            await vm.submit("あしたが本番でずっとそわそわしてる")
            T.expectEqual(vm.learned.situation?.value, .interviewExam, "AI の読み取り")
            T.expectEqual(vm.learned.timing?.value, .tomorrowOrLater)
            T.expect(vm.learned.tension == nil && vm.learned.acuteQ0 == nil, "緊張の強さは AI から決めない")
            T.expectEqual(vm.recommendations.first?.method, .breathing214)
            T.expectEqual(vm.recommendationSource, .ai)
            T.expectEqual(vm.messages.last?.origin, .openAI(model: "test-model"))
            T.expectEqual(vm.latestProposal?.action, .openImprovement)
            vm.undoLastExchange()
            T.expect(vm.learned.situation == nil, "取り消すと AI の読み取りも消える")
        }

        await T.test("外部へ送る文章は健康の数値を伏せる（画面の表示は変えない）") {
            let client = aiClient(result: structured())
            let vm = makeChat(client)
            await vm.submit("さっき心拍が125だった")
            let sent = client.requests.last?.messages.last?.content ?? ""
            T.expect(!sent.contains("125") && sent.contains("[数値]"), sent)
            T.expect(vm.messages.first?.text.contains("125") == true, "表示はそのまま")
        }

        await T.test("深刻な症状の言葉は外部へ送らず、端末内で相談先を案内（方法は出さない）") {
            let client = aiClient(result: structured(methods: ["breathing478"]))
            let vm = makeChat(client)
            await vm.submit("さっきから胸が痛くて苦しい")
            T.expect(client.requests.isEmpty, "送らない")
            T.expect(vm.needsHelpGuidance, "相談先の案内")
            T.expect(vm.recommendations.isEmpty, "方法を出さない")
            T.expectEqual(vm.messages.last?.text, MokorinAdviceEngine.seekHelpMessage)
        }

        await T.test("構造化された返答がない（古いサーバー）・通信失敗: 端末内の規則で動き、AI と表示しない") {
            let vm = makeChat(aiClient(result: nil))
            await vm.submit("気分転換したい")
            T.expectEqual(vm.recommendationSource, .rules)
            let failing = FakeChatClient { _ in throw InsightClientError.httpStatus(502, errorCode: "upstream_error") }
            let vm2 = makeChat(failing, name: "fail")
            await vm2.submit("こんにちは")
            if case .local = vm2.messages.last?.origin {} else { T.expect(false, "端末内の応答と表示") }
            T.expect(vm2.lastFailureMessage != nil, "失敗を伝える")
        }

        T.suite("AI 接続 / 状況確認画面（1033 × 1223 の STEP 3.5）")

        T.test("AI の読み取りで今の質問に答えたら次へ。AI の返答を表示。緊張の強さ・STEP 3.5 は AI に任せない") {
            var q = CheckInQuestionnaire()
            var ci = ContextAssistCheckInResultDTO(); ci.sleep = "3_5h"; ci.tensionLevel = 80
            let r = q.consult("4時間くらいかな", ai: (ci, "4時間くらいだったんだね。"), now: Date())
            T.expect(r.answeredCurrent, "睡眠に答えた")
            T.expectEqual(r.reply, "4時間くらいだったんだね。")
            T.expectEqual(q.checkIn.sleep?.value, .h3to5)
            T.expect(q.checkIn.acuteQ0 == nil && q.checkIn.tension == nil, "緊張の強さは決めない")
            for i in [2, 0, 0, 1] { q.answer(optionAt: i); q.advance() }
            T.expectEqual(q.current?.slot, .tension)
            T.expect(!q.canAskAI(about: "かなり緊張してる"), "STEP 3.5 の質問中は AI に送らない")
            var q2 = CheckInQuestionnaire()  // consult で変更する
            T.expect(!q2.canAskAI(about: "胸が痛い"), "深刻な症状は送らない")
            T.expect(q2.canAskAI(about: "昨日はあまり眠れなかった"), "ふつうの発言は送れる")
            _ = q2.consult("雑談だよ", ai: (nil, "そうなんだね。昨日はどのくらい眠れた？"), now: Date())
            T.expectEqual(q2.current?.slot, .sleep, "答えていなければ同じ質問のまま")
        }

        T.test("実通信（2026-11-25）の再現: 「あまり眠れなかった」を AI が『覚えていない』と読んでも回答にしない。「4時間くらい」は回答") {
            var q = CheckInQuestionnaire()
            var unknown = ContextAssistCheckInResultDTO(); unknown.sleep = "unknown"
            let r = q.consult("昨日はあまり眠れなかった", ai: (unknown, "あまり眠れなかったんだね。つらかったね。"), now: Date())
            T.expect(!r.answeredCurrent, "回答済みにしない")
            T.expectEqual(q.current?.slot, .sleep, "睡眠の質問のまま（選択肢で答えてもらう）")
            T.expect(q.checkIn.sleep == nil, "記録しない")
            var hours = ContextAssistCheckInResultDTO(); hours.sleep = "3_5h"
            let r2 = q.consult("昨日は4時間くらいしか眠れなかった", ai: (hours, "4時間くらいだったんだね。睡眠が短くて大変だったね。"), now: Date())
            T.expect(r2.answeredCurrent, "時間が分かれば回答")
            T.expectEqual(q.checkIn.sleep?.value, .h3to5)
            var q2 = CheckInQuestionnaire()
            let r3 = q2.consult("覚えてないな", ai: (unknown, "覚えていなくても大丈夫だよ。"), now: Date())
            T.expect(r3.answeredCurrent && q2.checkIn.sleep?.value == .unknown, "本人が覚えていないと言えば『あまり覚えていない』")
        }

        await T.test("状況確認の AI: 同意とサーバー設定があるときだけ送る。step=checkin・今の質問・伏せた文章・緊張の強さなし。失敗は端末内") {
            let store = ChatTextConsentStore(defaults: T.freshDefaults("checkin-ai"))
            let client = FakeContextClient.returning(reply: "なるほど、4時間だったんだね。", scene: nil)
            let service = CheckInAIService(consentStore: store, configurationProvider: { config }, clientFactory: { _ in client })
            var q = CheckInQuestionnaire()
            q.answer(optionAt: 0); q.advance()
            let none = await service.ask("脈が110で落ち着かない", questionnaire: q, context: MeasurementContext())
            T.expect(none.outcome == nil && client.requests.isEmpty, "同意がなければ送らない")
            store.setConsented(true)
            let r = await service.ask("脈が110で落ち着かない", questionnaire: q, context: MeasurementContext())
            T.expectEqual(r.outcome?.reply, "なるほど、4時間だったんだね。")
            T.expectEqual(r.outcome?.origin, .openAI(model: "test-model"))
            let req = client.requests.last
            T.expectEqual(req?.step, .checkin)
            T.expectEqual(req?.current.nextSlot, "activity")
            T.expect(req?.current.checkIn?.tensionLevel == nil, "緊張の強さは送らない")
            T.expect(!(req?.messages.last?.content.contains("110") ?? true), "健康の数値を伏せる")
            let failing = CheckInAIService(consentStore: store, configurationProvider: { config },
                                           clientFactory: { _ in FakeContextClient { _ in throw InsightClientError.timeout } })
            let f = await failing.ask("こんにちは", questionnaire: q, context: MeasurementContext())
            T.expect(f.outcome == nil && f.fallbackReason != nil, "失敗は端末内")
        }
    }
}
