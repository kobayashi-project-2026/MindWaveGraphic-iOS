// ContextCalibrationView.swift
// Authentication
//
// 測定前コンテキスト選択・状況確認画面（STEP 1〜3）。画面のデザイン・質問・もこりんの言葉: ne241033-znt（fda5271 2026-11-24 22:54）
// ・もこりんを大きく表示し、挨拶と設問を1つの「もこりんの吹き出し」に統合
// ・選択肢をタップすると、もこりんのリアクションを表示したあと自動で次の設問へ進行
//
// 2026-11-24 統合:
// ・質問・回答は CheckInQuestionnaire（Mokorin/）で管理し、会話の記録（MokorinCheckIn）として
//   改善方法の推薦・ホームの計測・AI 相談・結果の説明へ引き継ぐ（flowState.mokorinMemory・measurementContext）
// ・ne241223-rgb（e60c8d4）の STEP 3.5「今、どのくらい緊張やストレスを感じている？」を、気持ちの質問の直後に表示する。
//   3 択の値（Q0）がホームの「計測開始」で急性緊張スコアの基準になる
// ・自由入力・音声は端末内で読み取り、答えが分かった質問は聞き直さない。深刻な症状の言葉では相談を案内する（外部へ送らない）
// ・2026-11-24: 外部AIへの文章送信に同意していてサーバーが設定済みなら、自由入力を AI（/v1/context-assist step=checkin）で理解する。
//   STEP 3.5 の質問中・深刻な症状の言葉は送らない。失敗したら端末内で応答し、返答の出どころ（AI / スタブ / 端末内）を表示する

import SwiftUI

// MARK: - 吹き出し用しっぽシェイプ

private struct SpeechBubbleTail: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX - 10, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.midX + 10, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

// MARK: - メイン画面（対話・状況確認画面）

struct ContextCalibrationView: View {
    var flowState: AppFlowState
    var onComplete: (() -> Void)? = nil

    /// 質問と回答（会話の記録）
    @State private var questionnaire: CheckInQuestionnaire
    /// 今の質問で選んだ答え（リアクション表示中）
    @State private var selectedAnswer: Int? = nil

    // 自動遷移タスク（連打・戻る操作時のキャンセル用）
    @State private var autoAdvanceTask: Task<Void, Never>? = nil

    // 本物の MokorinAvatarView 用のポーズ状態
    @State private var mascotPose = MokorinPose().with(.calm, .wave)

    // 自由相談（テキスト入力＆音声）
    @State private var consultText: String = ""
    @State private var consultResponse: String? = nil
    @StateObject private var voice = MokorinVoiceController()
    @FocusState private var isConsultFocused: Bool
    /// 自由入力の AI（同意・サーバー設定があるときだけ使う）
    @State private var aiService = CheckInAIService()
    /// AI の返答を待っている
    @State private var isThinking = false
    /// 直近の自由入力への返答の出どころ（AI / スタブ / 端末内）と、端末内になった理由
    @State private var consultOrigin: CheckInAIService.Origin? = nil
    /// 自由入力で今の質問に答えて次の質問へ進んだとき、もこりんの返答を少しのあいだ残す
    @State private var keepConsultOnAdvance = false
    /// 外部AIへの文章送信の同意（AI 相談・設定と共通。既定オフ。本人が選んだときだけ変える）
    @State private var aiConsented = ChatTextConsentStore().isConsented
    @State private var showAIConsentSheet = false

    init(flowState: AppFlowState, onComplete: (() -> Void)? = nil) {
        self.flowState = flowState
        self.onComplete = onComplete
        // メインアプリ内から開き直したときは、6 時間以内の回答の続きから（まだの STEP 3.5 などを先に聞く）
        if onComplete != nil, let m = flowState.mokorinMemory, let c = m.checkIn,
           Date().timeIntervalSince(m.capturedAt) <= 6 * 3600 {
            _questionnaire = State(initialValue: CheckInQuestionnaire(resuming: c))
        } else {
            _questionnaire = State(initialValue: CheckInQuestionnaire())
        }
    }

    private var current: CheckInQuestion? { questionnaire.current }
    private var currentStep: Int { questionnaire.currentStep }

    /// もこりんの吹き出しに表示する統合セリフ（挨拶＋設問／リアクション）
    private var speechBubbleText: String {
        if voice.isListening {
            let partial = voice.partialTranscript
            return partial.isEmpty ? "聴いているよ…そのまま話してね" : partial
        }
        if let problem = voice.problem {
            return problem
        }
        if isThinking {
            return "うんうん、考えているよ…"
        }
        if let consultResponse {
            return consultResponse
        }
        guard let q = current else {
            return questionnaire.safetyStop ? MokorinAdviceEngine.seekHelpMessage : "教えてくれてありがとう！"
        }
        if let answer = selectedAnswer, q.responses.indices.contains(answer) {
            return q.responses[answer]
        }
        if questionnaire.currentHasInferredSuggestion {
            return q.prompt + "\nさっきの話から選んでおいたよ。合っていたらタップしてね。"
        }
        return q.prompt
    }

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.015, green: 0.025, blue: 0.12),
                    Color(red: 0.06, green: 0.04, blue: 0.25),
                    Color(red: 0.12, green: 0.07, blue: 0.32)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            VStack(spacing: 0) {
                // ▼ 1. 画面上部固定：コンパクトヘッダー ＋ 大きなもこりん ＋ 統合吹き出し ＋ 進行バー
                VStack(spacing: 6) {
                    header
                    fixedMascotSpeechArea
                    progressSection
                }
                .padding(.horizontal, 20)
                .padding(.top, 6)
                .padding(.bottom, 8)

                // ▼ 2. 中央スクロール領域：選択肢カードのみ（タップで自動進行）
                ScrollViewReader { proxy in
                    ScrollView(showsIndicators: false) {
                        VStack(spacing: 12) {
                            Color.clear
                                .frame(height: 1)
                                .id("top")

                            if questionnaire.safetyStop {
                                safetyStopSection
                            } else if currentStep <= 2 {
                                questionOptionsSection
                            } else {
                                supportOptionsSection
                            }

                            Color.clear
                                .frame(height: 12)
                                .id("bottom")
                        }
                        .padding(.horizontal, 20)
                        .padding(.top, 2)
                        .padding(.bottom, 12)
                    }
                    .onChange(of: questionnaire.index) { _, _ in
                        if keepConsultOnAdvance { keepConsultOnAdvance = false } else { consultResponse = nil }
                        updateMascotPose()
                        withAnimation(.easeInOut) {
                            proxy.scrollTo("top", anchor: .top)
                        }
                    }
                }

                // ▼ 3. 画面下部固定：外部AIの利用（任意・既定オフ）の案内 ＋ 相談テキスト入力 ＋ 音声マイクバー
                if showsAIConsentPrompt {
                    aiConsentPrompt
                }
                consultBar
            }
        }
        .preferredColorScheme(.dark)
        .mokorinSheet(isPresented: $showAIConsentSheet) {
            CheckInAIConsentSheet { agreed in
                aiService.setConsented(agreed)
                aiConsented = aiService.isConsented
                showAIConsentSheet = false
            }
            .presentationDetents([.medium, .large])
        }
        .onAppear {
            #if DEBUG
            // シミュレーター検証用: MW_CHECKIN_START=<質問の名前（例: tension・support）> でその質問から表示する
            if let raw = ProcessInfo.processInfo.environment["MW_CHECKIN_START"], let slot = CheckInSlot(rawValue: raw),
               questionnaire.index == 0 {
                questionnaire.debugAnswerFirstOptions(until: slot)
            }
            // シミュレーター検証用: MW_CHECKIN_SAY="文" で自由入力を 1 回送る（MW_CHAT_TEST_CONSENT=1 で外部AIへの送信に同意した状態にする）
            if ProcessInfo.processInfo.environment["MW_CHAT_TEST_CONSENT"] == "1" { ChatTextConsentStore().setConsented(true); aiConsented = true }
            if ProcessInfo.processInfo.environment["MW_CHAT_TEST_CONSENT"] == "0" { ChatTextConsentStore().setConsented(false); aiConsented = false }
            if let say = ProcessInfo.processInfo.environment["MW_CHECKIN_SAY"], !say.isEmpty, consultResponse == nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { processConsultation(say) }
            }
            #endif
            voice.onUtterance = { spokenText in
                processConsultation(spokenText)
            }
            voice.onSpeakingChanged = { speaking in
                var next = mascotPose
                next.speaking = speaking
                mascotPose = next
            }
        }
        .onDisappear {
            autoAdvanceTask?.cancel()
            voice.cancelAll()
        }
    }

    // MARK: - ヘッダー（省スペース化）

    private var header: some View {
        HStack(spacing: 8) {
            if questionnaire.index == 0 && onComplete != nil {
                Button {
                    autoAdvanceTask?.cancel()
                    saveContextToFlowState()
                    voice.cancelAll()
                    onComplete?()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "xmark")
                        Text("閉じる")
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(.white.opacity(0.14)))
                }
                .accessibilityIdentifier("checkin_close")
            } else {
                Button {
                    handleBackNavigation()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                        Text("戻る")
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(.white.opacity(0.14)))
                }
                .accessibilityIdentifier("checkin_back")
            }

            Spacer()

            Text("MindWaveGraphic")
                .font(.title3.bold())
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(
                    LinearGradient(
                        colors: [.white, .cyan, .purple],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )

            Spacer()

            // 音声読み上げON/OFF切替
            Button {
                voice.speaksReplies.toggle()
                if !voice.speaksReplies { voice.stopSpeaking() }
            } label: {
                Image(systemName: voice.speaksReplies ? "speaker.wave.2.fill" : "speaker.slash")
                    .font(.system(size: 13))
                    .foregroundStyle(voice.speaksReplies ? .cyan : .white.opacity(0.6))
                    .padding(7)
                    .background(Circle().fill(.white.opacity(0.12)))
            }
            .accessibilityLabel(voice.speaksReplies ? "読み上げをオフにする" : "読み上げをオンにする")

            Button {
                completeCalibrationAndProceed()
            } label: {
                Text("スキップ")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.7))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(.white.opacity(0.12)))
            }
            .accessibilityIdentifier("checkin_skip_all")
        }
    }

    // MARK: - 大きなもこりん＆しっぽ付き吹き出し（挨拶＋設問を統合）

    private var fixedMascotSpeechArea: some View {
        VStack(spacing: 0) {
            // もこりんを大きく主役表示（iPhone SE など縦が短い画面では少し小さく）
            MokorinAvatarView(size: isCompactHeight ? 130 : 185, pose: mascotPose)
                .frame(width: isCompactHeight ? 130 : 185, height: isCompactHeight ? 116 : 170)

            // もこりんの口元へ向かう吹き出しのしっぽ
            SpeechBubbleTail()
                .fill(
                    (selectedAnswer != nil || consultResponse != nil || voice.isListening)
                    ? Color.cyan.opacity(0.18)
                    : Color.white.opacity(0.12)
                )
                .frame(width: 22, height: 10)
                .overlay(
                    SpeechBubbleTail()
                        .stroke(Color.cyan.opacity(0.5), lineWidth: 1)
                )
                .zIndex(1)
                .offset(y: 1)

            // 吹き出し本体（挨拶と設問を統合）
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text("もこりん")
                        .font(.caption2.bold())
                        .foregroundStyle(.cyan)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.cyan.opacity(0.18)))

                    if let origin = consultOrigin, consultResponse != nil {
                        Text(origin.label)
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.6))
                            .accessibilityIdentifier("checkin_reply_origin")
                    }

                    Spacer()

                    Text(stepCategoryBadge)
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.65))
                }

                Text(speechBubbleText)
                    .font(.callout.weight(.medium))
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("checkin_speech")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(
                (selectedAnswer != nil || consultResponse != nil || voice.isListening)
                ? Color.cyan.opacity(0.16)
                : Color.white.opacity(0.11)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(Color.cyan.opacity(0.45), lineWidth: 1.2)
            }
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    private var isCompactHeight: Bool { UIScreen.main.bounds.height < 700 }

    private var stepCategoryBadge: String {
        if current?.slot == .tension { return "今の緊張" }
        return CheckInQuestionnaire.stepTitles[currentStep] ?? "サポート選択"
    }

    // MARK: - STEP進行状況バー

    private var progressSection: some View {
        let p = questionnaire.progressInStep
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("STEP \(currentStep) / 3")
                    .bold()

                Spacer()

                if currentStep <= 2 {
                    Text("\(p.position) / \(p.total)")
                } else {
                    Text("最終ステップ")
                }
            }
            .font(.caption2)
            .foregroundStyle(.cyan)

            GeometryReader { geometry in
                let progress: CGFloat = currentStep <= 2 ? CGFloat(p.position) / CGFloat(max(p.total, 1)) : 1.0

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(.white.opacity(0.15))

                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [.cyan, .purple],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: geometry.size.width * progress)
                }
            }
            .frame(height: 4)
        }
        .padding(.top, 2)
        .accessibilityElement(children: .combine)
    }

    // MARK: - STEP1・STEP2 選択肢のみ（タップで自動進行）

    private var questionOptionsSection: some View {
        Group {
            if let q = current {
                VStack(spacing: 10) {
                    ForEach(q.labels.indices, id: \.self) { index in
                        let isSelected = (selectedAnswer ?? questionnaire.selectedIndex(for: q)) == index
                        Button {
                            selectOptionAndAutoAdvance(index)
                        } label: {
                            HStack {
                                Text(q.labels[index])
                                    .multilineTextAlignment(.leading)

                                Spacer()

                                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(isSelected ? .cyan : .white.opacity(0.55))
                            }
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 13)
                            .frame(maxWidth: .infinity)
                            .background(isSelected ? Color.purple.opacity(0.42) : Color.white.opacity(0.08))
                            .overlay {
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(isSelected ? Color.cyan : Color.white.opacity(0.18), lineWidth: 1)
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }

                    // STEP 3.5 は答えなくてもよい（1223 の決まり。答えない場合は急性緊張スコアの計測を始められない）
                    if q.slot == .tension {
                        Button {
                            autoAdvanceTask?.cancel()
                            consultResponse = nil
                            selectedAnswer = nil
                            questionnaire.skipCurrent()
                            saveContextToFlowState()
                            if questionnaire.isFinished { completeCalibrationAndProceed() }
                        } label: {
                            Text("この質問はとばす（計測は始められません）")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.6))
                                .padding(.vertical, 6)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("checkin_skip_tension")
                    }
                }
            }
        }
    }

    /// 選択肢をタップした瞬間にリアクションを表示し、1.6秒後に自動で次の設問（または次のSTEP）へ進む
    private func selectOptionAndAutoAdvance(_ index: Int) {
        guard current != nil, !isThinking else { return }

        autoAdvanceTask?.cancel()
        consultResponse = nil

        let reply = questionnaire.answer(optionAt: index)
        saveContextToFlowState()
        withAnimation(.easeInOut(duration: 0.2)) {
            selectedAnswer = index
        }
        updateMascotPose()
        if let reply { voice.speakReply(reply) }

        let delay: Double = currentStep == 3 ? 1.8 : 1.6
        autoAdvanceTask = Task {
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(.easeInOut(duration: 0.25)) {
                    selectedAnswer = nil
                    questionnaire.advance()
                }
                if questionnaire.isFinished { completeCalibrationAndProceed() }
            }
        }
    }

    // MARK: - STEP3 サポート選択肢のみ（タップで自動完了）

    private var supportOptionsSection: some View {
        VStack(spacing: 10) {
            if let q = current {
                ForEach(q.labels.indices, id: \.self) { index in
                    let isSelected = (selectedAnswer ?? questionnaire.selectedIndex(for: q)) == index
                    Button {
                        selectOptionAndAutoAdvance(index)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: supportIcon(for: index))
                                .font(.body)
                                .foregroundStyle(.cyan)
                                .frame(width: 28)

                            Text(q.labels[index])
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.white)
                                .multilineTextAlignment(.leading)

                            Spacer()

                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(isSelected ? .cyan : .white.opacity(0.55))
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 13)
                        .frame(maxWidth: .infinity)
                        .background(isSelected ? Color.purple.opacity(0.38) : Color.white.opacity(0.08))
                        .overlay {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(isSelected ? Color.cyan : Color.white.opacity(0.18), lineWidth: 1)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    /// 深刻な症状の言葉があったとき: 質問と推薦を止め、相談を案内する
    private var safetyStopSection: some View {
        VStack(spacing: 10) {
            Text("無理をしないでね。いまは改善方法のおすすめはお休みするよ。")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.85))
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                completeCalibrationAndProceed()
            } label: {
                Text("閉じる")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(RoundedRectangle(cornerRadius: 14).fill(Color.cyan))
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - 外部AIの利用の案内（任意・既定オフ。2026-11-25）

    /// サーバーが設定済みで、まだ同意していないときだけ表示（拒否してもそのまま使える）
    private var showsAIConsentPrompt: Bool {
        aiService.isServerConfigured && !aiConsented && !questionnaire.safetyStop
    }

    private var aiConsentPrompt: some View {
        Button { showAIConsentSheet = true } label: {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                Text("話した言葉をAIで読み取る（任意・いまはオフ）")
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
            }
            .font(.caption2)
            .foregroundStyle(.white.opacity(0.75))
            .padding(.horizontal, 12).padding(.vertical, 5)
            .background(Capsule().fill(Color.white.opacity(0.08)))
        }
        .buttonStyle(.plain)
        .padding(.top, 2)
        .accessibilityIdentifier("checkin_ai_consent_prompt")
    }

    // MARK: - 下部固定：自由相談＆音声入力バー

    private var consultBar: some View {
        HStack(spacing: 8) {
            // 音声マイク入力ボタン
            Button {
                Task { await voice.micTapped() }
            } label: {
                Image(systemName: voice.isListening ? "mic.fill" : "mic")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(voice.isListening ? .black : .cyan)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(voice.isListening ? Color.cyan : Color.white.opacity(0.14)))
            }
            .accessibilityLabel(voice.isListening ? "音声入力を止める" : "音声で話す")

            TextField("もこりんに相談する・話しかける…", text: $consultText)
                .focused($isConsultFocused)
                .font(.subheadline)
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: 18).fill(Color.white.opacity(0.10)))
                .onSubmit {
                    sendConsultation()
                }
                .accessibilityIdentifier("checkin_text_field")

            Button {
                sendConsultation()
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(
                        consultText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? .white.opacity(0.25)
                        : .cyan
                    )
            }
            .disabled(consultText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isThinking)
            .accessibilityLabel("送る")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color.black.opacity(0.35))
    }

    private func sendConsultation() {
        let trimmed = consultText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        consultText = ""
        isConsultFocused = false
        processConsultation(trimmed)
    }

    /// 自由入力・音声: 外部 AI（同意・設定があるとき）または端末内で読み取り、今の質問の答えなら次へ進む
    private func processConsultation(_ text: String) {
        guard !isThinking else { return }
        autoAdvanceTask?.cancel()
        selectedAnswer = nil
        consultResponse = nil
        if questionnaire.canAskAI(about: text), aiService.unavailableReason == nil {
            isThinking = true
            mascotPose = mascotPose.with(.calm, .nod)
            let snapshot = questionnaire
            let context = flowState.measurementContext
            Task { @MainActor in
                let (outcome, fallbackReason) = await aiService.ask(text, questionnaire: snapshot, context: context)
                isThinking = false
                if let outcome {
                    applyConsultation(text, ai: outcome)
                } else {
                    applyConsultation(text, ai: nil, localReason: fallbackReason)
                }
            }
        } else {
            applyConsultation(text, ai: nil, localReason: aiService.unavailableReason)
        }
    }

    private func applyConsultation(_ text: String, ai: CheckInAIService.Outcome?, localReason: String? = nil) {
        let before = questionnaire.index
        keepConsultOnAdvance = true
        let result = questionnaire.consult(text, ai: ai.map { ($0.checkIn, $0.reply) })
        if questionnaire.index == before { keepConsultOnAdvance = false }
        guard !result.reply.isEmpty else { return }
        saveContextToFlowState()
        consultOrigin = ai?.origin ?? .local(reason: localReason ?? "端末内で応答しています")

        if questionnaire.safetyStop {
            mascotPose = mascotPose.with(.sad, .nod)
        } else if let ai {
            mascotPose = mascotPose.with(ai.emotion, ai.action)
        } else if text.contains("眠") || text.contains("寝") || text.contains("疲") || text.contains("だる") {
            mascotPose = mascotPose.with(.sleepy, .nod)
        } else if text.contains("緊張") || text.contains("不安") || text.contains("怖") {
            mascotPose = mascotPose.with(.sad, .wave)
        } else if text.contains("楽し") || text.contains("嬉") || text.contains("元気") {
            mascotPose = mascotPose.with(.happy, .jump)
        } else {
            mascotPose = mascotPose.with(.happy, .nod)
        }

        withAnimation(.easeInOut) {
            consultResponse = result.reply
        }
        voice.speakReply(result.reply)
        if result.answeredCurrent {
            // 答えを受け止めたあと、次の質問を表示する
            let shown = result.reply
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
                if consultResponse == shown { withAnimation(.easeInOut) { consultResponse = nil } }
            }
        }
        if questionnaire.isFinished && !questionnaire.safetyStop {
            autoAdvanceTask = Task {
                try? await Task.sleep(for: .seconds(1.8))
                guard !Task.isCancelled else { return }
                await MainActor.run { completeCalibrationAndProceed() }
            }
        }
    }

    // MARK: - もこりんポーズ更新 & 進行制御

    private func updateMascotPose() {
        guard let q = current else { return }
        if q.step == 3 {
            mascotPose = selectedAnswer != nil ? mascotPose.with(.happy, .jump) : mascotPose.with(.happy, .wave)
            return
        }
        guard let answer = selectedAnswer, q.options.indices.contains(answer) else {
            mascotPose = mascotPose.with(.calm, .wave)
            return
        }
        let emotion: MokorinEmotion
        switch q.options[answer] {
        case .sleep(let v): emotion = v.isShort ? .sleepy : (v == .h7to9 || v == .over9 ? .happy : .calm)
        case .condition(let v): emotion = v == .energetic ? .happy : (v == .unwell ? .sad : .calm)
        case .emotion(let v): emotion = v == .anxious ? .sad : (v == .excited ? .happy : .calm)
        default: emotion = .calm
        }
        let action: MokorinAction = answer == 0 ? .jump : .nod
        mascotPose = mascotPose.with(emotion, action)
    }

    private func supportIcon(for index: Int) -> String {
        switch index {
        case 0: return "wind"
        case 1: return "bubble.left.and.bubble.right"
        case 2: return "music.note"
        default: return "star"
        }
    }

    private func handleBackNavigation() {
        autoAdvanceTask?.cancel()
        consultResponse = nil
        withAnimation(.easeInOut) {
            if questionnaire.index > 0 {
                selectedAnswer = nil
                questionnaire.goBack()
            } else if let onComplete {
                saveContextToFlowState()
                voice.cancelAll()
                onComplete()
            } else {
                saveContextToFlowState()
                voice.cancelAll()
                flowState.authStatus = .accountGuidance
            }
        }
    }

    private func completeCalibrationAndProceed() {
        autoAdvanceTask?.cancel()
        questionnaire.finishNow()
        saveContextToFlowState()
        voice.cancelAll()
        if let onComplete {
            onComplete()
        } else {
            flowState.authStatus = .mainApp
        }
    }

    /// 回答を会話の記録として保存し、メイン画面の測定・改善方法の推薦・AI相談画面（AIChatView）へ引き継ぐ
    private func saveContextToFlowState() {
        flowState.measurementContext = questionnaire.measurementContext(base: flowState.measurementContext)
        flowState.mokorinMemory = questionnaire.sessionMemory(base: flowState.measurementContext)
    }
}

// MARK: - 共通星空背景（スプラッシュ・タイトル・ギャラリー等で参照）

struct LaunchStarfieldBG: View {
    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.015, green: 0.025, blue: 0.12),
                    Color(red: 0.06, green: 0.04, blue: 0.25),
                    Color(red: 0.12, green: 0.07, blue: 0.32)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            GeometryReader { geo in
                ForEach(0..<45, id: \.self) { i in
                    Circle()
                        .fill(Color.white.opacity(i % 3 == 0 ? 0.85 : 0.35))
                        .frame(width: i % 4 == 0 ? 2.5 : 1.5, height: i % 4 == 0 ? 2.5 : 1.5)
                        .position(
                            x: geo.size.width * CGFloat((i * 37) % 97) / 100.0,
                            y: geo.size.height * CGFloat((i * 61) % 97) / 100.0
                        )
                }
            }
        }
    }
}

#Preview {
    ContextCalibrationView(flowState: AppFlowState())
}

// MARK: - 外部AIの利用の同意（状況確認画面から。AI 相談・設定と同じ同意）

private struct CheckInAIConsentSheet: View {
    let onChoose: (Bool) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("話した言葉をAIで読み取りますか？")
                    .font(.headline)
                Text("オンにすると、この画面の入力欄やマイクで話した言葉を、自前のサーバーを通して外部のAI（OpenAI）へ送り、もこりんの返事と選択肢の読み取りに使います。オフのままでも、選択肢だけでこれまでどおり使えます。")
                    .font(.subheadline)
                VStack(alignment: .leading, spacing: 6) {
                    Label("送るもの: この画面で入力・話した文章と、選んだ答え（睡眠・予定・気持ちなどの選択肢）", systemImage: "arrow.up.circle")
                    Label("送らないもの: 心拍・HRV・緊張スコアなどの計測値、今の緊張の強さ（3択）、体のつらさが強いときの言葉", systemImage: "nosign")
                    Label("送る前に、健康の数値・病名や服薬の言葉・名前・連絡先・住所などを伏せます", systemImage: "eye.slash")
                    Label("会話はAI側・サーバーに保存しません", systemImage: "lock")
                    Label("設定の「AI相談・もこりんの文章を外部AIへ送信」でいつでも取り消せます", systemImage: "gearshape")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                Button { onChoose(true) } label: {
                    Text("同意してAIを使う").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.cyan)
                .accessibilityIdentifier("checkin_ai_consent_agree")
                Button { onChoose(false) } label: {
                    Text("使わない（選択肢だけで続ける）").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("checkin_ai_consent_decline")
            }
            .padding(22)
        }
        .preferredColorScheme(.dark)
    }
}
