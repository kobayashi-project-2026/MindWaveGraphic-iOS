// MokorinCockpitPopup.swift
// Home
//
// グラフィック画面（HomeView）の右端からひょこっと横スライドで登場し、
// 吹き出しで語りかけるもこりん演出＆過緊張時の上部通知バナー。
// アラート以上（過緊張状態）のときは常時表示を継続する。

import SwiftUI

/// 計測や表示状態が変化したときに、もこりんから声をかける。
struct MokorinCockpitPopupView: View {
    let isHyperTension: Bool
    let isMeasuring: Bool
    let onOpenChat: () -> Void
    let onTapNavigateToGuide: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var notice: Notice?
    @State private var hasGreeted = false

    private enum Notice {
        case greeting, started, finished, tension

        var text: String {
            switch self {
            case .greeting: return "もこりんだよ。少しお話しする？"
            case .started: return "計測を始めたよ。いつも通りに過ごしてね。"
            case .finished: return "計測おつかれさま。少し一息つこう。"
            case .tension: return "今の感じはどうかな？　一緒に整えてみようか。"
            }
        }
    }

    private func openConversation() {
        if notice == .greeting { notice = nil }
        onOpenChat()
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if let notice {
                HStack(alignment: .center, spacing: 8) {
                    Button {
                        if notice == .greeting { openConversation() } else { onTapNavigateToGuide() }
                    } label: {
                        HStack(spacing: 8) {
                            Text(notice.text).multilineTextAlignment(.leading)
                            Image(systemName: "chevron.right").font(.caption.bold())
                        }
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14).padding(.vertical, 12)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.cyan.opacity(0.30)))
                    }
                    .accessibilityHint(notice == .greeting ? "もこりんのAI相談を開きます" : "改善画面を開きます")
                    .accessibilityIdentifier("home_mokorin_notice")
                    Button {
                        openConversation()
                    } label: {
                        MokorinAvatarView(size: 88, pose: MokorinPose(emotion: notice == .tension ? .calm : .happy))
                    }
                    .accessibilityLabel("AIもこりんと話す")
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 16)
                .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.32), value: notice)
        .onAppear {
            guard !hasGreeted else { return }
            hasGreeted = true
            notice = isHyperTension ? .tension : (isMeasuring ? .started : .greeting)
        }
        .onChange(of: isMeasuring) { _, measuring in
            if !isHyperTension { notice = measuring ? .started : .finished }
        }
        .onChange(of: isHyperTension) { _, high in
            if high { notice = .tension } else if notice == .tension { notice = nil }
        }
        .task(id: notice) {
            guard let notice, notice != .tension else { return }
            do { try await Task.sleep(for: .seconds(notice == .greeting ? 18 : 6)) } catch { return }
            if self.notice == notice { self.notice = nil }
        }
    }
}

/// 過緊張時に画面上部へ降りてくる通知バナー
struct HyperTensionTopBanner: View {
    let isVisible: Bool
    /// 表示する文言（既定は PR #5 の文言。試作スコアのときはホームが参考値である旨の文言を渡す）
    var message: String = "過緊張状態を検知しました — 「整える」で落ち着こう"
    let onTapGuide: () -> Void

    var body: some View {
        if isVisible {
            Button(action: onTapGuide) {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(MindWaveCyberTheme.orange)

                    Text(message)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white.opacity(0.75))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(
                    Capsule()
                        .fill(Color(red: 0.22, green: 0.08, blue: 0.05).opacity(0.92))
                )
                .overlay(
                    Capsule()
                        .strokeBorder(MindWaveCyberTheme.orange.opacity(0.8), lineWidth: 1.2)
                )
                .shadow(color: MindWaveCyberTheme.orange.opacity(0.45), radius: 10, x: 0, y: 3)
            }
            .buttonStyle(.plain)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}
