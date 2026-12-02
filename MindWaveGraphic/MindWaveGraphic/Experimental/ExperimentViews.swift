// ExperimentViews.swift
// Experimental
//
// 実験モードの画面部品（2026-11-25）。フラグがオフ（既定）のときは何も表示しない。
// 1033 の画面の配置・Haruka のグラフィックは変えず、上に重ねる・設定に 1 つ加えるだけにする。

import SwiftUI

// MARK: - 改善方法の結果の記録（すべての方法で共通）

/// 改善方法 1 回分の記録を進める（開始 → 完了 → 再測定 → 感想）。端末内の ExperimentStore に保存する
final class MethodOutcomeRecorder {
    private(set) var currentID: UUID?
    private weak var store: ExperimentStore?

    func start(method: ImprovementMethod, origin: RecommendationOrigin, scene: MeasurementScene?,
               before: GuideSnapshot?, store: ExperimentStore, at now: Date = Date()) {
        self.store = store
        let r = MethodOutcomeRecord(id: UUID(), method: method.rawValue, recommendedBy: origin,
                                    scene: (scene ?? .other).rawValue, startedAt: now, completedAt: nil, completed: false,
                                    before: before.map(OutcomeMeasurement.init(snapshot:)), after: nil,
                                    feeling: nil, goalFit: nil, guideRecordID: nil)
        currentID = r.id
        store.upsertOutcome(r)
    }

    func completed(_ done: Bool, at now: Date = Date()) {
        update { $0.completed = done; $0.completedAt = now }
    }

    func remeasured(after: GuideSnapshot) {
        let m = OutcomeMeasurement(snapshot: after)
        update { $0.after = m }
    }

    func feeling(_ answer: ReflectionAnswer?) { update { $0.feeling = answer?.rawValue } }
    func goalFit(_ fit: Bool?) { update { $0.goalFit = fit } }
    func linkGuideRecord(_ id: UUID) { update { $0.guideRecordID = id } }

    /// 途中でやめた（記録は残す。completed = false）
    func abandon() {
        update { if $0.completedAt == nil { $0.completed = false } }
        currentID = nil
    }

    func reset() { currentID = nil }

    var current: MethodOutcomeRecord? { currentID.flatMap { store?.outcome(id: $0) } }

    private func update(_ change: (inout MethodOutcomeRecord) -> Void) {
        guard let id = currentID, let store else { return }
        store.updateOutcome(id: id, change)
    }
}

/// 結果画面: 使った計算式の版を示す（ホームと同じ 1223 の式の値だけを使う）
struct ResultScoreModelNote: View {
    let before: GuideSnapshot?
    let after: GuideSnapshot?

    private var text: String {
        let v = before?.modelVersion ?? after?.modelVersion
        if before?.isMockData == true || after?.isMockData == true { return "計算式: デモの値（実測ではありません）" }
        guard let v else { return "計算式: 計測していないため、数値はありません" }
        var s = v.hasPrefix("galaxyppg") ? "計算式: 1223 の急性緊張スコア（試作・検証中）" : "計算式: \(v)"
        if before?.scoreStatus == "session_ended_holding_last" || after?.scoreStatus == "session_ended_holding_last" {
            s += "\n計測を止めたあとの値を含むため、前後の比較は参考です"
        }
        if let b = before?.v2Score, let a = after?.v2Score {
            s += "\nv2（試験・未検証）: \(Int(b.rounded())) → \(Int(a.rounded()))"
        }
        return s
    }

    var body: some View {
        Text(text)
            .font(.system(size: 10))
            .foregroundStyle(.white.opacity(0.5))
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("result_score_model_note")
    }
}

/// 結果画面: 目的に合っていたか（「自分の結果で改善方法を並べる」がオンのときだけ）
struct GoalFitQuestion: View {
    let sceneLabel: String
    @Binding var answer: Bool?
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("いまの目的（\(sceneLabel)）に合っていた？")
                .font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
            HStack(spacing: 8) {
                choice("合っていた", true)
                choice("合わなかった", false)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.05)))
        .accessibilityIdentifier("result_goal_fit")
    }

    private func choice(_ title: String, _ v: Bool) -> some View {
        Button { answer = (answer == v) ? nil : v } label: {
            Text(title).font(.system(size: 12, weight: .medium))
                .foregroundStyle(answer == v ? .black : .white.opacity(0.8))
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(Capsule().fill(answer == v ? Color.cyan : Color.white.opacity(0.08)))
        }
        .buttonStyle(.plain)
    }
}

/// 手順だけの方法（筋弛緩など）の記録: はじめる → やってみた／やめた → 感想 → 今の値で再測定
struct StepMethodOutcomeControls: View {
    let method: ImprovementMethod
    let canRemeasure: Bool
    let onStart: () -> Void
    let onFinish: (_ completed: Bool) -> Void
    let onRemeasure: () -> Void
    let onFeeling: (ReflectionAnswer) -> Void

    @State private var phase = 0   // 0: 未開始 1: 実施中 2: 終わった
    @State private var feeling: ReflectionAnswer?
    @State private var remeasured = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch phase {
            case 0:
                pill("はじめる（前の値を記録）") { onStart(); phase = 1 }
                    .accessibilityIdentifier("step_method_start")
            case 1:
                HStack(spacing: 8) {
                    pill("やってみた") { onFinish(true); phase = 2 }
                        .accessibilityIdentifier("step_method_done")
                    pill("途中でやめた", filled: false) { onFinish(false); phase = 2 }
                }
            default:
                if canRemeasure && !remeasured {
                    pill("今の値で再測定") { onRemeasure(); remeasured = true }
                        .accessibilityIdentifier("step_method_remeasure")
                } else if remeasured {
                    Text("再測定の値を記録したよ").font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
                } else {
                    Text("計測中ではないので、再測定の値はないよ（ホームで計測を始めると記録できるよ）")
                        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("やってみてどうだった？").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
                ExperimentChoiceChips(items: ReflectionAnswer.allCases, selected: feeling, label: \.label) { a in
                    feeling = a
                    onFeeling(a)
                }
            }
        }
        .padding(.top, 4)
    }

    private func pill(_ title: String, filled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 12, weight: .bold))
                .foregroundStyle(filled ? .black : .white.opacity(0.85))
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(Capsule().fill(filled ? Color.cyan : Color.white.opacity(0.1)))
        }
        .buttonStyle(.plain)
    }
}

/// 折り返して並ぶ選択肢
struct ExperimentChoiceChips<Item: Hashable>: View {
    let items: [Item]
    let selected: Item?
    let label: KeyPath<Item, String>
    let onTap: (Item) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(stride(from: 0, to: items.count, by: 2)), id: \.self) { i in
                HStack(spacing: 6) {
                    ForEach(items[i..<min(i + 2, items.count)], id: \.self) { item in
                        Button { onTap(item) } label: {
                            Text(item[keyPath: label]).font(.system(size: 12))
                                .foregroundStyle(selected == item ? .black : .white.opacity(0.85))
                                .padding(.horizontal, 10).padding(.vertical, 7)
                                .frame(maxWidth: .infinity)
                                .background(RoundedRectangle(cornerRadius: 9).fill(selected == item ? Color.cyan : Color.white.opacity(0.08)))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

// MARK: - ホーム: もこりんからの問いかけ・「違う？」

/// ホームに重ねる実験の部品。フラグがオフ・計測中でないときは何も出さない
struct ExperimentHomeOverlay: View {
    @ObservedObject var experiment: ExperimentSession
    let isMeasuring: Bool
    let displayedScore: Double
    let displayedModelVersion: String?

    @State private var freeText = ""
    @State private var showCorrection = false

    private var showsPrompt: Bool { experiment.flags.isOn(.proactiveDialogue) && experiment.activePrompt != nil }
    private var showsCorrection: Bool { experiment.flags.isOn(.userCorrection) }

    var body: some View {
        VStack(spacing: 8) {
            if let p = experiment.activePrompt, showsPrompt {
                promptCard(p)
            } else if let r = experiment.reply {
                replyBubble(r)
            }
            if showsCorrection && experiment.activePrompt == nil {
                HStack {
                    Spacer()
                    Button { showCorrection = true } label: {
                        Label("違う？", systemImage: "hand.raised")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(Capsule().fill(Color.black.opacity(0.55)).overlay(Capsule().strokeBorder(Color.cyan.opacity(0.6))))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("experiment_correction_button")
                }
            }
        }
        .padding(.horizontal, 16)
        #if DEBUG
        .onAppear {
            // シミュレーター確認用: MW_EXP_DEMO_PROMPT=<きっかけ> で問いかけを出す・MW_EXP_DEMO_CORRECTION=1 で「違う？」を開く
            let env = ProcessInfo.processInfo.environment
            if let kind = env["MW_EXP_DEMO_PROMPT"] {
                var c = ProactiveContext.empty
                c.situation = .interviewExam
                if kind == "event" { c.upcomingEvent = CalendarSignal(category: .interviewExam, startsInMinutes: 25, atKnownPlace: nil) }
                if kind == "tendency" { c.oftenStrongInSituation = true }
                let trigger: ProactiveTrigger = kind == "post" ? .postExercise : .suddenRise
                experiment.debugShow(experiment.questionWriter.prompt(for: trigger, context: c, avoiding: nil, at: Date()))
            }
            if env["MW_EXP_DEMO_CORRECTION"] == "1" { showCorrection = true }
        }
        #endif
        .mokorinSheet(isPresented: $showCorrection) {
            CorrectionSheet(experiment: experiment, isMeasuring: isMeasuring,
                            displayedScore: displayedScore, displayedModelVersion: displayedModelVersion)
        }
    }

    private func promptCard(_ p: ProactivePrompt) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                MokorinAvatarView(size: 40, pose: MokorinPose().with(.calm, .nod))
                    .frame(width: 40, height: 40)
                Text(p.text)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ExperimentChoiceChips(items: p.choices.filter { $0 != .decline }, selected: nil, label: \.label) { experiment.answer($0) }
            HStack(spacing: 6) {
                TextField("自由に書いてもいいよ", text: $freeText)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 13))
                    .submitLabel(.send)
                    .onSubmit(sendFreeText)
                Button("送る", action: sendFreeText)
                    .font(.system(size: 13, weight: .semibold))
                    .disabled(freeText.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            HStack(spacing: 14) {
                Button("答えない") { experiment.answer(.decline) }
                Button("あとで") { experiment.dismissPrompt(muteSession: false) }
                Button("今回は話しかけない") { experiment.dismissPrompt(muteSession: true) }
            }
            .font(.system(size: 11))
            .foregroundStyle(.white.opacity(0.65))
            Text("実験モード・試作の式（v2）の計算に使います。文章は端末の外へ送らず、保存もしません。")
                .font(.system(size: 9)).foregroundStyle(.white.opacity(0.45))
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16).fill(Color(red: 0.04, green: 0.06, blue: 0.14).opacity(0.94))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.cyan.opacity(0.5))))
        .accessibilityIdentifier("experiment_prompt_card")
    }

    private func replyBubble(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(text).font(.system(size: 13)).foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button { experiment.clearReply() } label: { Image(systemName: "xmark").font(.system(size: 11)) }
                .foregroundStyle(.white.opacity(0.6))
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.black.opacity(0.6)))
        .accessibilityIdentifier("experiment_reply")
    }

    private func sendFreeText() {
        let t = freeText
        freeText = ""
        experiment.answerFreeText(t)
    }
}

/// 「違う？」: 数値の違いと、グラフィックの見え方の違いを分けて聞く
struct CorrectionSheet: View {
    @ObservedObject var experiment: ExperimentSession
    let isMeasuring: Bool
    let displayedScore: Double
    let displayedModelVersion: String?
    @Environment(\.dismiss) private var dismiss
    @State private var numericKind: CorrectionKind?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("どこが違う？").font(.system(size: 17, weight: .bold))
                    section("数値（緊張の強さ）が違う", note: isMeasuring
                            ? "答えると、今回の計測の中だけ、その答えを基準にします（1223 の式の表示はそのまま）。"
                            : "計測中ではないので記録だけします。") {
                        ForEach(CorrectionKind.numeric, id: \.self) { k in
                            row(k.label, selected: numericKind == k) { numericKind = k }
                        }
                        if numericKind != nil {
                            Text("いま、どのくらい緊張やストレスを感じている？").font(.system(size: 13, weight: .semibold)).padding(.top, 4)
                            ForEach(AcuteTensionChoice.allCases, id: \.self) { c in
                                row(c.label, selected: false) { submit(numericKind!, tension: c) }
                            }
                            row("答えない（記録だけ）", selected: false) { submit(numericKind!, tension: nil) }
                        }
                    }
                    section("グラフィックの見え方が違う", note: "数値は変えずに、見え方のこととして記録します。") {
                        ForEach(CorrectionKind.expression, id: \.self) { k in
                            row(k.label, selected: false) { submit(k, tension: nil) }
                        }
                    }
                    Text("記録は端末の中だけに残ります（設定の「実験モード」から消せます）。")
                        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
                }
                .padding(20)
                .foregroundStyle(.white.opacity(0.92))
            }
            .background(Color(red: 0.02, green: 0.02, blue: 0.07).ignoresSafeArea())
            .navigationTitle("グラフィックが違う？")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("閉じる") { dismiss() } } }
        }
        .preferredColorScheme(.dark)
    }

    private func submit(_ k: CorrectionKind, tension: AcuteTensionChoice?) {
        experiment.correct(k, displayedScore: displayedScore, displayedModelVersion: displayedModelVersion, newTension: tension)
        dismiss()
    }

    private func section<C: View>(_ title: String, note: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(.cyan)
            Text(note).font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)).fixedSize(horizontal: false, vertical: true)
            content()
        }
    }

    private func row(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).font(.system(size: 14))
                Spacer()
                Image(systemName: selected ? "checkmark.circle.fill" : "chevron.right").font(.system(size: 12))
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(selected ? 0.14 : 0.06)))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - ホームの計測の詳細: v1 と v2 の比較

struct V2ComparisonRows: View {
    @ObservedObject var experiment: ExperimentSession
    let v1Score: Double?

    var body: some View {
        if experiment.isV2On, let r = experiment.v2Result {
            VStack(alignment: .leading, spacing: 4) {
                Text("v2（試験・未検証）との比較").font(.system(size: 13, weight: .semibold)).foregroundStyle(.orange)
                row("v1（1223・表示中）", v1Score.map { String(format: "%.1f", $0) } ?? "—")
                row("v2", String(format: "%.1f ±%.1f", r.score, r.bandPoints))
                row("v2 の状態", r.status.rawValue)
                row("信頼度", String(format: "%.2f", r.confidence))
                row("体の動きによる心拍 P", String(format: "%.1f bpm", r.physicalBPM))
                row("説明のつかない心拍 R − 基準", r.residualBPM.flatMap { rv in r.anchorResidual.map { String(format: "%+.1f bpm", rv - $0) } } ?? "—")
                row("基準（答え直し）", "\(r.anchorIndex) 回目・Q0 \(String(format: "%.2f", r.anchorQ0))")
                Text("係数は仮値を含みます（設定 > 実験モード で一覧）。グラフィックは\(experiment.drivesGraphic ? " v2 " : " 1223 の v1 ")を使っています。")
                    .font(.system(size: 10)).foregroundStyle(.white.opacity(0.5))
            }
            .accessibilityIdentifier("v2_comparison_rows")
        }
    }

    private func row(_ k: String, _ v: String) -> some View {
        HStack { Text(k).font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)); Spacer(); Text(v).font(.system(size: 11, design: .monospaced)).foregroundStyle(.white.opacity(0.85)) }
    }
}

// MARK: - 設定: 実験モード

struct ExperimentSettingsSection: View {
    @ObservedObject var experiment: ExperimentSession
    @State private var refresh = 0
    @State private var lastCandidate: CalibrationCandidate?
    @State private var confirmDelete = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("研究用の試験機能です。すべて既定でオフで、記録は端末の中だけに残ります。外部へは送りません。")
                .font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)).fixedSize(horizontal: false, vertical: true)
            ForEach(ExperimentFlag.allCases, id: \.self) { f in
                Toggle(isOn: Binding(get: { _ = refresh; return experiment.flags.isOn(f) },
                                     set: { experiment.flags.set(f, $0); refresh += 1 })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(f.title).font(.system(size: 13, weight: .medium))
                        Text(f.detail).font(.system(size: 10)).foregroundStyle(.white.opacity(0.55)).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .tint(.orange)
                .disabled(f.requires.map { !experiment.flags.isOn($0) } ?? false)
                .accessibilityIdentifier("experiment_flag_\(f.rawValue)")
            }
            DisclosureGroup("v2 の係数（状態つき）") {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(experiment.currentParameters().all.enumerated()), id: \.offset) { _, p in
                        VStack(alignment: .leading, spacing: 1) {
                            Text("\(p.name) = \(String(format: "%.4g", p.parameter.value))（\(p.parameter.status.label)）").font(.system(size: 11, weight: .medium))
                            Text(p.parameter.note).font(.system(size: 9)).foregroundStyle(.white.opacity(0.5)).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .font(.system(size: 12)).tint(.orange)
            let doc = experiment.store.document
            Text("記録: 改善 \(doc.outcomes.count) 件・訂正 \(doc.corrections.count) 件・問いかけ \(doc.prompts.count) 件・比較 \(doc.sessions.count) 回")
                .font(.system(size: 11)).foregroundStyle(.white.opacity(0.7))
            HStack(spacing: 12) {
                Button("個人の係数を学習する") { lastCandidate = experiment.runLongTermLearning(); refresh += 1 }
                if doc.calibration.acceptedBeta != nil {
                    Button("元に戻す") { experiment.revertCalibration(); refresh += 1 }
                }
            }
            .font(.system(size: 12, weight: .semibold))
            if let c = lastCandidate ?? doc.calibration.lastCandidate {
                Text("β 候補 \(String(format: "%.3f", c.beta))（学習 \(c.nTrain) / 評価 \(c.nEval)）: \(c.accepted ? "採用" : "不採用") — \(c.reason)")
                    .font(.system(size: 10)).foregroundStyle(.white.opacity(0.6)).fixedSize(horizontal: false, vertical: true)
            }
            Button("実験の記録をすべて消す", role: .destructive) { confirmDelete = true }
                .font(.system(size: 12))
                .confirmationDialog("実験の記録をすべて消しますか？", isPresented: $confirmDelete) {
                    Button("消す", role: .destructive) { experiment.store.deleteAll(); refresh += 1 }
                }
        }
        .id(refresh)
    }
}
