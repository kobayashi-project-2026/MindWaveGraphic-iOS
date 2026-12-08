import SwiftUI

struct MokorinAvatarView: View {
    var size: CGFloat = 64
    var pose = MokorinPose()

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        MokoRinView(emotion: pose.emotion, speaking: pose.speaking, reduceMotion: reduceMotion)
            .phaseAnimator(reduceMotion ? [false] : [false, true]) { content, raised in
                content.offset(y: reduceMotion ? 0 : (raised ? -8 : 8))
            } animation: { _ in .easeInOut(duration: 2) }
            .keyframeAnimator(initialValue: 0.0, trigger: pose.actionID) { content, amount in
                let phase = reduceMotion ? 0 : amount
                content
                    .rotationEffect(.degrees(pose.action == .wave ? 8 * phase : pose.action == .nod ? -5 * phase : 0))
                    .scaleEffect(pose.action == .jump ? 1 + 0.12 * phase : 1)
            } keyframes: { _ in
                SpringKeyframe(1.0, duration: 0.4, spring: .bouncy)
                CubicKeyframe(0.0, duration: 0.35)
            }
            .scaleEffect(size / 190)
            .frame(width: size, height: size)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("もこりん")
            .accessibilityValue(Self.emotionDescription(pose.emotion))
            .accessibilityIdentifier("mokorin_avatar")
    }

    static func emotionDescription(_ e: MokorinEmotion) -> String {
        switch e {
        case .happy:  return "うれしそう"
        case .calm:   return "おだやか"
        case .sad:    return "かなしそう"
        case .sleepy: return "ねむそう"
        }
    }
}

private struct MokoRinView: View {
    let emotion: MokorinEmotion
    let speaking: Bool
    let reduceMotion: Bool

    private var colors: [Color] {
        switch emotion {
        case .happy:
            return [
                Color(hex: 0xFFB5D8),
                Color(hex: 0xC58BFF),
                Color(hex: 0x8C9DFF)
            ]
        case .sad:
            return [
                Color(hex: 0x899BFF),
                Color(hex: 0x9B8AEF),
                Color(hex: 0x6576D8)
            ]
        case .sleepy:
            return [
                Color(hex: 0xA9B5FF),
                Color(hex: 0xB9A4E8),
                Color(hex: 0x8C9AD9)
            ]
        case .calm:
            return [
                Color(hex: 0x8CF0F0),
                Color(hex: 0x8EAEFF),
                Color(hex: 0xB69AFF)
            ]
        }
    }

    var body: some View {
        ZStack {
            // 光のオーラ
            Circle()
                .fill(colors[1].opacity(0.2))
                .frame(width: 165, height: 165)
                .blur(radius: 35)

            // ぷにぷにの本体
            BlobShape()
                .fill(
                    LinearGradient(
                        colors: colors,
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay {
                    BlobShape()
                        .stroke(
                            LinearGradient(
                                colors: [
                                    .white.opacity(0.9),
                                    .white.opacity(0.1)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 3
                        )
                }
                .shadow(
                    color: colors[1].opacity(0.5),
                    radius: 20,
                    y: 12
                )

            // 光の反射
            Ellipse()
                .fill(.white.opacity(0.55))
                .frame(width: 43, height: 15)
                .rotationEffect(.degrees(-35))
                .offset(x: -40, y: -53)
                .blur(radius: 1)

            Circle()
                .fill(.white.opacity(0.65))
                .frame(width: 8, height: 8)
                .offset(x: 48, y: -35)

            // 顔
            VStack(spacing: 13) {
                HStack(spacing: 32) {
                    eye
                    eye
                }

                mouth
                    .phaseAnimator(speaking && !reduceMotion ? [false, true] : [false]) { content, open in
                        content.scaleEffect(x: open ? 0.92 : 1, y: open ? 1.45 : 1)
                    } animation: { _ in .easeInOut(duration: 0.18) }
            }
            .offset(y: 8)

            // ほっぺ
            HStack(spacing: 83) {
                Ellipse()
                    .fill(Color.pink.opacity(0.35))
                    .frame(width: 20, height: 10)

                Ellipse()
                    .fill(Color.pink.opacity(0.35))
                    .frame(width: 20, height: 10)
            }
            .offset(y: 23)

            // 小さな浮遊する泡
            Circle()
                .fill(.white.opacity(0.8))
                .frame(width: 10, height: 10)
                .offset(x: 87, y: -65)

            Circle()
                .fill(colors[0].opacity(0.8))
                .frame(width: 7, height: 7)
                .offset(x: -91, y: -35)
        }
        .frame(width: 190, height: 175)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.5), value: emotion)
    }

    @ViewBuilder
    private var eye: some View {
        if emotion == .sleepy {
            Capsule()
                .fill(Color(hex: 0x34365E))
                .frame(width: 19, height: 4)
        } else {
            ZStack {
                Ellipse()
                    .fill(Color(hex: 0x292943))
                    .frame(width: 19, height: 24)

                Circle()
                    .fill(.white)
                    .frame(width: 6, height: 6)
                    .offset(x: -3, y: -5)
            }
        }
    }

    @ViewBuilder
    private var mouth: some View {
        switch emotion {
        case .happy:
            Ellipse()
                .fill(Color(hex: 0x75466E))
                .frame(width: 16, height: 12)

        case .sad:
            Capsule()
                .fill(Color(hex: 0x75466E))
                .frame(width: 15, height: 4)

        case .sleepy:
            Capsule()
                .fill(Color(hex: 0x75466E))
                .frame(width: 10, height: 4)

        case .calm:
            Capsule()
                .fill(Color(hex: 0x75466E))
                .frame(width: 12, height: 5)
        }
    }
}

// MARK: - 不思議なゼリー型のシルエット

private struct BlobShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()

        path.move(to: CGPoint(
            x: rect.width * 0.50,
            y: rect.height * 0.04
        ))

        path.addCurve(
            to: CGPoint(x: rect.width * 0.93, y: rect.height * 0.35),
            control1: CGPoint(x: rect.width * 0.78, y: rect.height * 0.00),
            control2: CGPoint(x: rect.width * 1.02, y: rect.height * 0.12)
        )

        path.addCurve(
            to: CGPoint(x: rect.width * 0.85, y: rect.height * 0.82),
            control1: CGPoint(x: rect.width * 1.03, y: rect.height * 0.60),
            control2: CGPoint(x: rect.width * 0.98, y: rect.height * 0.86)
        )

        path.addCurve(
            to: CGPoint(x: rect.width * 0.48, y: rect.height * 0.96),
            control1: CGPoint(x: rect.width * 0.72, y: rect.height * 1.03),
            control2: CGPoint(x: rect.width * 0.59, y: rect.height * 0.99)
        )

        path.addCurve(
            to: CGPoint(x: rect.width * 0.08, y: rect.height * 0.72),
            control1: CGPoint(x: rect.width * 0.28, y: rect.height * 0.95),
            control2: CGPoint(x: rect.width * 0.02, y: rect.height * 0.92)
        )

        path.addCurve(
            to: CGPoint(x: rect.width * 0.13, y: rect.height * 0.28),
            control1: CGPoint(x: rect.width * 0.00, y: rect.height * 0.53),
            control2: CGPoint(x: rect.width * 0.01, y: rect.height * 0.36)
        )

        path.addCurve(
            to: CGPoint(x: rect.width * 0.50, y: rect.height * 0.04),
            control1: CGPoint(x: rect.width * 0.25, y: rect.height * 0.08),
            control2: CGPoint(x: rect.width * 0.35, y: rect.height * 0.02)
        )

        path.closeSubpath()
        return path
    }
}

private extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }
}

#Preview {
    VStack(spacing: 20) {
        MokorinAvatarView(size: 160, pose: MokorinPose(emotion: .calm))
        HStack(spacing: 16) {
            MokorinAvatarView(size: 80, pose: MokorinPose(emotion: .happy))
            MokorinAvatarView(size: 80, pose: MokorinPose(emotion: .sad))
            MokorinAvatarView(size: 80, pose: MokorinPose(emotion: .sleepy))
        }
    }
    .padding()
    .background(Color.black)
}
