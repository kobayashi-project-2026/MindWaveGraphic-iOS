import SwiftUI

struct IntegratedRelaxationView: View {
    @EnvironmentObject private var viewModel: MindWaveViewModel
    @Environment(\.dismiss) private var dismiss

    let exercise: MWExercise
    let scene: MeasurementScene?
    let origin: RecommendationOrigin

    @State private var recorder = MethodOutcomeRecorder()
    @State private var recording = false
    @State private var started = false
    @State private var finished = false
    @State private var finishedAt: Date?
    @State private var reflection: ReflectionAnswer?
    @State private var measurementMessage = ""
    @State private var measured = false
    @State private var goalFitAnswer: Bool?

    private var method: ImprovementMethod {
        exercise == .muscle ? .muscleRelaxation : .stretch
    }

    var body: some View {
        Group {
            if finished {
                result
            } else {
                exerciseScreen
                    .safeAreaInset(edge: .bottom) {
                        Button("終了して振り返る") {
                            if recording { recorder.completed(true) }
                            finishedAt = Date()
                            finished = true
                        }
                        .buttonStyle(.borderedProminent)
                        .padding()
                        .frame(maxWidth: .infinity)
                        .background(Color.black)
                    }
            }
        }
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled(true)
        .onAppear {
            guard !started else { return }
            started = true
            guard !viewModel.isMockMode else { return }

            recorder.start(
                method: method,
                origin: origin,
                scene: scene,
                before: viewModel.isAcuteSessionRunning
                    ? viewModel.makeGuideSnapshot() : nil,
                store: viewModel.experiment.store
            )
            recording = true
        }
        .onDisappear {
            if recording && !finished {
                recorder.abandon()
                recording = false
            }
        }
    }

    @ViewBuilder
    private var exerciseScreen: some View {
        switch exercise {
        case .shoulder:
            ShoulderStretchView(onBack: { dismiss() })
        case .neck:
            NeckStretchView(onBack: { dismiss() })
        case .chest:
            ChestStretchView(onBack: { dismiss() })
        case .muscle:
            MuscleRelaxationView(onBack: { dismiss() })
        }
    }

    private var result: some View {
        ScrollView {
            VStack(spacing: 20) {
                Text(exercise.guide.title)
                    .font(.title2.bold())

                Text("おつかれさま！")
                    .font(.headline)

                if recording {
                    Button("新しい心拍を記録する") {
                        recordMeasurement()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(measured)

                    Text(measurementMessage)
                        .font(.caption)

                    MokorinReflectionView(
                        alternative: nil,
                        answer: $reflection
                    ) { _ in }
                    .onChange(of: reflection) { _, answer in
                        if answer != nil {
                            recorder.feeling(answer)
                        }
                    }

                    if viewModel.experiment.flags.isOn(.personalizedRanking) {
                        GoalFitQuestion(
                            sceneLabel: (scene ?? .other).displayName,
                            answer: $goalFitAnswer
                        )
                        .onChange(of: goalFitAnswer) { _, answer in
                            recorder.goalFit(answer)
                        }
                    }
                } else {
                    Text("デモ結果は個人学習に使用しません。")
                        .font(.caption)
                }

                Button("改善一覧へ戻る") { dismiss() }
                    .buttonStyle(.bordered)
            }
            .padding(24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
    }

    private func recordMeasurement() {
        guard viewModel.isAcuteSessionRunning,
              !viewModel.isMockMode else {
            measurementMessage = "実測データがありません。"
            return
        }

        let snapshot = viewModel.makeGuideSnapshot()

        guard let date = snapshot.heartRateSampleDate,
              let finishedAt,
              date > finishedAt,
              Date().timeIntervalSince(date) >= 0,
              Date().timeIntervalSince(date) <= 15,
              snapshot.heartRate != nil,
              !snapshot.isMockData else {
            measurementMessage = "終了後の新しい心拍を受信してから再試行してください。"
            return
        }

        recorder.remeasured(after: snapshot)
        measurementMessage = "測定結果を記録しました。"
        measured = true
    }
}
