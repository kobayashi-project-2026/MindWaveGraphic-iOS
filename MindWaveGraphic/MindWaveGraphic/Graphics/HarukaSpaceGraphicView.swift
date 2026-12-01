// HarukaSpaceGraphicView.swift
// Graphics
//
// 宇宙グラフィック。制作: HarukaSasaki-bit さん（GitHub ブランチ feature/HarukaSasaki-bit-space、
// 2967634「Update spaceship state graphic effects」の SpaceshipStateGraphicView.swift にある
// StarfieldView・LightningView・MocorinSeatView）を、本番の GraphicInput で動くように移植したもの。
//
// 219b7be のコックピット・惑星・濃紺の背景・座席位置を本番画面に反映。
// 未計測では待機表示にし、視差効果を減らす設定では揺れ・点滅を抑える。
// 隕石は watermark → inseki → 図形の順で表示する。
//
// データの取得・計算はしない（GraphicInput と表示用の状態だけを受け取る。Graphics/README.md の決まり）。

import SwiftUI
import UIKit

// MARK: - 表示用のデータの状態

/// グラフィックに渡す「値の出どころ」。GraphicInput は変えずに、ホームから環境値で渡す
enum GraphicDataStatus: Equatable, Sendable {
    /// 計測していない（値は既定の 50）。待機の表示にする
    case unmeasured
    /// デモ用の値（Mock・シミュレーターのデモ）
    case demo
    /// 本人の評価からの試作スコア
    case prototype
    /// 実測
    case measured
}

private struct GraphicDataStatusKey: EnvironmentKey {
    static let defaultValue: GraphicDataStatus = .measured
}

extension EnvironmentValues {
    var graphicDataStatus: GraphicDataStatus {
        get { self[GraphicDataStatusKey.self] }
        set { self[GraphicDataStatusKey.self] = newValue }
    }
}

// MARK: - 本体

struct HarukaSpaceGraphicView: View {
    let input: GraphicInput
    var showsSeat = true
    var reservedBottom: CGFloat = 0

    @Environment(\.graphicDataStatus) private var dataStatus
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isStandby: Bool { dataStatus == .unmeasured }
    /// 演出に使うスコア（待機中は 0 = いちばん静か。値そのものは表示しない）
    private var score: Double { isStandby ? 0 : min(100, max(0, input.score)) }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                backgroundColor
                    .animation(.easeInOut(duration: 1.0), value: score)

                HarukaStarfieldCanvas(score: score, confidence: input.confidence,
                                      standby: isStandby, reduceMotion: reduceMotion)

                if !isStandby {
                    HarukaLightningCanvas(score: score, reduceMotion: reduceMotion)
                }

                HarukaShake(active: shakes, amplitude: 8) {
                    HarukaCockpitView(score: score)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .scaleEffect(x: 1.05, y: 1.15)
                        .offset(y: 40)
                }
                .accessibilityHidden(true)

                if showsSeat {
                    let scale = min(1.1, max(0.8, geo.size.width / 393))
                    HarukaShake(active: shakes, amplitude: 4) {
                        HarukaMocorinSeatView(pose: mokorinPose)
                            .scaleEffect(scale)
                    }
                    .position(x: geo.size.width * 0.8,
                              y: min(geo.size.height * 0.89, geo.size.height - reservedBottom - 60 * scale))
                    .accessibilityHidden(true)
                }

                // 赤い重ね（元: ContentView の Color.red.opacity(redOverlayOpacity)）
                Color.red
                    .opacity(redOverlayOpacity)
                    .animation(.easeInOut(duration: 1.0), value: score)
            }
            .clipped()
        }
        .allowsHitTesting(false)
        .accessibilityElement()
        .accessibilityLabel(accessibilityText)
    }

    private var backgroundColor: Color {
        if isStandby { return .black }
        if score <= 30 { return Color(red: 0.02, green: 0.10, blue: 0.30) }
        if score <= 60 { return .black }
        return .red
    }

    /// 元の式: 60 以下 0、60 超で (score − 60) / 40 × 0.3（最大 0.3）
    private var redOverlayOpacity: Double {
        guard !isStandby, score > 60 else { return 0 }
        return min((score - 60) / 40 * 0.3, 0.3)
    }

    /// 元の条件: スコア 80 以上で揺れる（Reduce Motion・未計測では揺らさない）
    private var shakes: Bool { !isStandby && !reduceMotion && score >= 80 }

    private var mokorinPose: MokorinPose {
        if isStandby { return MokorinPose(emotion: .sleepy) }
        return MokorinPose(emotion: input.state == .overTense ? .calm : .happy)
    }

    private var accessibilityText: String {
        if isStandby { return "宇宙のグラフィック。計測前のため待機中" }
        switch input.state {
        case .underAroused: return "宇宙のグラフィック。星がゆっくり流れている"
        case .optimalTension: return "宇宙のグラフィック。星と隕石が流れている"
        case .overTense: return "宇宙のグラフィック。星が速く流れ、雷が光っている"
        }
    }
}



private struct HarukaCockpitView: View {
    let score: Double

    private var frameColor: Color {
        if score < 33 {
            return .cyan
        } else if score < 70 {
            return .blue
        } else if score < 90 {
            return .purple
        } else {
            return .red
        }
    }

    // コックピットの基本色
    private let dark = Color(red: 0.015, green: 0.025, blue: 0.07)
    private let gray = Color(red: 0.035, green: 0.065, blue: 0.13)
    private let screenGreen = Color(red: 0.015, green: 0.08, blue: 0.16)
    var body: some View {
        GeometryReader { geometry in
            let w = geometry.size.width
            let h = geometry.size.height

            ZStack {
                // MARK: - 上部の天井パネル
                Path { p in
                    p.move(to: CGPoint(x: 0, y: 0))
                    p.addLine(to: CGPoint(x: w, y: 0))
                    p.addLine(to: CGPoint(x: w * 0.66, y: h * 0.095))
                    p.addLine(to: CGPoint(x: w * 0.34, y: h * 0.095))
                    p.closeSubpath()
                }
                .fill(dark)

                // 上部の計器
                HStack(spacing: 18) {
                    ForEach(0..<3) { _ in
                        Circle()
                            .stroke(Color.gray, lineWidth: 4)
                            .frame(width: 32, height: 32)
                    }
                }
                .position(x: w * 0.5, y: h * 0.043)

                HStack(spacing: 7) {
                    ForEach(0..<5) { i in
                        RoundedRectangle(cornerRadius: 4)
                            .fill(
                                i == 0 ? .red :
                                i == 1 ? .green :
                                Color.black.opacity(0.6)
                            )
                            .frame(width: 15, height: 10)
                    }
                }
                .position(x: w * 0.5, y: h * 0.083)
                // MARK: - 左側の細い支柱
                Path { p in
                    p.move(to: CGPoint(x: w * 0.16, y: h * 0.01))
                    p.addLine(to: CGPoint(x: w * 0.185, y: h * 0.01))
                    p.addLine(to: CGPoint(x: w * 0.29, y: h * 0.73))
                    p.addLine(to: CGPoint(x: w * 0.265, y: h * 0.73))
                    p.closeSubpath()
                }
                .fill(gray)

                // 青い光のライン
                Path { p in
                    p.move(to: CGPoint(x: w * 0.18, y: h * 0.02))
                    p.addLine(to: CGPoint(x: w * 0.277, y: h * 0.72))
                }
                .stroke(
                    frameColor.opacity(0.8),
                    style: StrokeStyle(lineWidth: 2, lineCap: .round)
                )
                .shadow(color: frameColor.opacity(0.7), radius: 5)
                // MARK: - 右側の細い支柱
                Path { p in
                    p.move(to: CGPoint(x: w * 0.84, y: h * 0.01))
                    p.addLine(to: CGPoint(x: w * 0.815, y: h * 0.01))
                    p.addLine(to: CGPoint(x: w * 0.71, y: h * 0.73))
                    p.addLine(to: CGPoint(x: w * 0.735, y: h * 0.73))
                    p.closeSubpath()
                }
                .fill(gray)

                // 青い光のライン
                Path { p in
                    p.move(to: CGPoint(x: w * 0.82, y: h * 0.02))
                    p.addLine(to: CGPoint(x: w * 0.723, y: h * 0.72))
                }
                .stroke(
                    frameColor.opacity(0.8),
                    style: StrokeStyle(lineWidth: 2, lineCap: .round)
                )
                .shadow(color: frameColor.opacity(0.7), radius: 5)

                // MARK: - 左右の下側の斜めフレーム
                Path { p in
                    // 左側
                    p.move(to: CGPoint(x: 0, y: h * 0.57))
                    p.addLine(to: CGPoint(x: w * 0.29, y: h * 0.72))
                    p.addLine(to: CGPoint(x: w * 0.26, y: h * 0.76))
                    p.addLine(to: CGPoint(x: 0, y: h * 0.65))
                    p.closeSubpath()

                    // 右側
                    p.move(to: CGPoint(x: w, y: h * 0.57))
                    p.addLine(to: CGPoint(x: w * 0.71, y: h * 0.72))
                    p.addLine(to: CGPoint(x: w * 0.74, y: h * 0.76))
                    p.addLine(to: CGPoint(x: w, y: h * 0.65))
                    p.closeSubpath()
                }
                .fill(gray)

                // MARK: - 斜めフレームの青い発光ライン
                Path { p in
                    // 左側のライン
                    p.move(to: CGPoint(x: 0, y: h * 0.57))
                    p.addLine(to: CGPoint(x: w * 0.29, y: h * 0.72))

                    // 右側のライン
                    p.move(to: CGPoint(x: w, y: h * 0.57))
                    p.addLine(to: CGPoint(x: w * 0.71, y: h * 0.72))
                }
                .stroke(
                    frameColor.opacity(0.8),
                    style: StrokeStyle(lineWidth: 2, lineCap: .round)
                )
                .shadow(color: frameColor.opacity(0.7), radius: 5)

                // MARK: - 下部のメインダッシュボード
                Path { p in
                    p.move(to: CGPoint(x: 0, y: h * 0.72))
                    p.addLine(to: CGPoint(x: w * 0.25, y: h * 0.70))
                    p.addLine(to: CGPoint(x: w * 0.75, y: h * 0.70))
                    p.addLine(to: CGPoint(x: w, y: h * 0.72))
                    p.addLine(to: CGPoint(x: w, y: h))
                    p.addLine(to: CGPoint(x: 0, y: h))
                    p.closeSubpath()
                }
                .fill(dark)

                // MARK: - 左側の操作パネル
                VStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 5)
                        .fill(screenGreen)
                        .overlay {
                            VStack {
                                Image(systemName: "waveform.path")
                                    .font(.system(size: 35, weight: .bold))
                                    .foregroundColor(.green)
                                Spacer()
                                HStack {
                                    ForEach(0..<3) { _ in
                                        RoundedRectangle(cornerRadius: 2)
                                            .fill(.green.opacity(0.7))
                                            .frame(width: 9, height: 25)
                                    }
                                }
                            }
                            .padding(10)
                        }

                    HStack(spacing: 5) {
                        ForEach(0..<3) { i in
                            RoundedRectangle(cornerRadius: 3)
                                .fill(i == 1 ? .green : .red)
                                .frame(width: 14, height: 20)
                        }
                    }
                }
                .padding(10)
                .frame(width: w * 0.29, height: h * 0.15)
                .background(gray)
                .rotationEffect(.degrees(-20))
                .position(x: w * 0.13, y: h * 0.79)

                // MARK: - 右側の操作パネル
                VStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 5)
                        .fill(screenGreen)
                        .overlay {
                            VStack {
                                Image(systemName: "circle.circle")
                                    .font(.system(size: 35, weight: .bold))
                                    .foregroundColor(.green)
                                Spacer()
                                HStack {
                                    ForEach(0..<3) { _ in
                                        RoundedRectangle(cornerRadius: 2)
                                            .fill(.green.opacity(0.7))
                                            .frame(width: 9, height: 25)
                                    }
                                }
                            }
                            .padding(10)
                        }

                    HStack(spacing: 5) {
                        ForEach(0..<3) { i in
                            RoundedRectangle(cornerRadius: 3)
                                .fill(i == 1 ? .green : .red)
                                .frame(width: 14, height: 20)
                        }
                    }
                }
                .padding(10)
                .frame(width: w * 0.29, height: h * 0.15)
                .background(gray)
                .rotationEffect(.degrees(20))
                .position(x: w * 0.87, y: h * 0.79)

                // MARK: - 中央のメインモニター土台
                Path { p in
                    p.move(to: CGPoint(x: w * 0.36, y: h * 0.66))
                    p.addLine(to: CGPoint(x: w * 0.64, y: h * 0.66))
                    p.addLine(to: CGPoint(x: w * 0.70, y: h * 0.87))
                    p.addLine(to: CGPoint(x: w * 0.30, y: h * 0.87))
                    p.closeSubpath()
                }
                .fill(gray)

                // 中央の画面
                RoundedRectangle(cornerRadius: 9)
                    .fill(screenGreen)
                    .overlay {
                        VStack(spacing: 12) {
                            HStack {
                                VStack(alignment: .leading, spacing: 5) {
                                    ForEach(0..<3) { _ in
                                        Capsule()
                                            .fill(.green.opacity(0.7))
                                            .frame(width: 55, height: 5)
                                    }
                                }
                                Spacer()
                                Image(systemName: "circle.circle")
                                    .font(.system(size: 42))
                                    .foregroundColor(.green.opacity(0.7))
                            }

                            HStack {
                                Image(systemName: "chart.bar.fill")
                                    .font(.system(size: 28))
                                    .foregroundColor(.green)
                                Spacer()
                                Image(systemName: "waveform")
                                    .font(.system(size: 30))
                                    .foregroundColor(.green)
                            }
                        }
                        .padding(14)
                    }
                    .frame(width: w * 0.30, height: h * 0.105)
                    .position(x: w * 0.5, y: h * 0.765)

                // MARK: - 中央モニター下の操作レバー
                Capsule()
                    .fill(Color.black.opacity(0.8))
                    .frame(width: 35, height: h * 0.11)
                    .position(x: w * 0.5, y: h * 0.91)

                Circle()
                    .fill(.red)
                    .frame(width: 20, height: 20)
                    .position(x: w * 0.5, y: h * 0.865)

                // MARK: - 床のオレンジライン
                Path { p in
                    p.move(to: CGPoint(x: 0, y: h * 0.91))
                    p.addLine(to: CGPoint(x: w * 0.25, y: h * 0.82))
                    p.move(to: CGPoint(x: w, y: h * 0.91))
                    p.addLine(to: CGPoint(x: w * 0.75, y: h * 0.82))
                }
                .stroke(
                    Color.orange.opacity(0.7),
                    style: StrokeStyle(lineWidth: 4, lineCap: .round)
                )

                // MARK: - 下部の床
                Path { p in
                    p.move(to: CGPoint(x: w * 0.30, y: h))
                    p.addLine(to: CGPoint(x: w * 0.38, y: h * 0.91))
                    p.addLine(to: CGPoint(x: w * 0.62, y: h * 0.91))
                    p.addLine(to: CGPoint(x: w * 0.70, y: h))
                    p.closeSubpath()
                }
                .fill(gray.opacity(0.8))
            }
        }
    }
}

// MARK: - 揺れ（元: ContentView の TimelineView ＋ sin(時刻 × 35) × 振れ幅）

/// active のときだけ左右に揺らす（30fps。止まっているときは TimelineView を一時停止する）
struct HarukaShake<Content: View>: View {
    let active: Bool
    let amplitude: CGFloat
    @ViewBuilder let content: () -> Content

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !active)) { timeline in
            content()
                .offset(x: active ? CGFloat(sin(timeline.date.timeIntervalSinceReferenceDate * 35)) * amplitude : 0)
        }
    }
}

// MARK: - 星空・隕石（元: StarfieldView）

struct HarukaStarfieldCanvas: View {
    let score: Double
    let confidence: Double
    let standby: Bool
    let reduceMotion: Bool

    private var intensity: Double { score / 100.0 }

    /// 元の式: 0.2 + intensity * 2.5。待機中・Reduce Motion では遅くする
    private var speed: Double {
        if standby { return 0.12 }
        let base = 0.2 + intensity * 2.5
        return reduceMotion ? base * 0.3 : base
    }

    /// 元の式: 33 未満 0 個・70 未満 20 個・それ以上 40 個（MindState の境界と同じ）
    private var meteorCount: Int {
        if standby { return 0 }
        if score < 33 { return 0 }
        if score < 70 { return 20 }
        return 40
    }

    /// 星の色（低い: 青白い → 中: 白 → 高い: 暖色）
    private var starColor: Color {
        if score < 33 { return Color(red: 0.78, green: 0.88, blue: 1.0) }
        if score < 70 { return .white }
        return Color(red: 1.0, green: 0.86, blue: 0.74)
    }

    /// 中心の光の色（既存グラフィックの緊張度の色の考え方: 青 → 水色・緑 → 黄 → 赤）
    private var coreColor: Color {
        let t = intensity
        if standby { return Color(red: 0.35, green: 0.45, blue: 0.75) }
        if t < 0.33 { return Color(hue: 0.62, saturation: 0.75, brightness: 0.95) }
        if t < 0.70 { return Color(hue: 0.62 - (t - 0.33) / 0.37 * 0.45, saturation: 0.75, brightness: 0.98) }
        return Color(hue: max(0, 0.13 - (t - 0.70) / 0.30 * 0.13), saturation: 0.9, brightness: 1.0)
    }

    private static let meteorImage = UIImage(named: "watermark") ?? UIImage(named: "inseki")

    private var starOpacity: Double {
        standby ? 0.5 : 0.75 + 0.25 * min(1, max(0, confidence))
    }

    var body: some View {
        TimelineView(.animation) { timeline in
            Canvas { context, size in
                let time = timeline.date.timeIntervalSinceReferenceDate
                let centerX = size.width / 2
                let centerY = size.height / 2

                // 中心の光
                let coreRadius = min(size.width, size.height) * (0.22 + intensity * 0.18)
                context.fill(
                    Path(ellipseIn: CGRect(x: centerX - coreRadius, y: centerY - coreRadius, width: coreRadius * 2, height: coreRadius * 2)),
                    with: .radialGradient(Gradient(colors: [coreColor.opacity(standby ? 0.18 : 0.38), coreColor.opacity(0)]),
                                          center: CGPoint(x: centerX, y: centerY), startRadius: 0, endRadius: coreRadius))

                // 通常の星（元: 800 個・奥から手前へ）
                for i in 0..<800 {
                    let seed = Double(i)
                    let x3d = CGFloat(sin(seed * 12.9898) * 300)
                    let y3d = CGFloat(cos(seed * 78.233) * 300)
                    var z = 1000 - (time * 200 * speed + seed * 17).truncatingRemainder(dividingBy: 1000)
                    if z < 1 { z = 1 }
                    let perspective = CGFloat(400 / z)
                    let x = centerX + x3d * perspective
                    let y = centerY + y3d * perspective
                    let starSize = min(max(1, perspective * 4), 4)
                    context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: starSize, height: starSize)),
                                 with: .color(starColor.opacity(starOpacity)))

                    // 星の軌跡（元: intensity > 0.3）
                    if !standby, intensity > 0.3 {
                        let trail = Double(starSize) * intensity * 10
                        var path = Path()
                        path.move(to: CGPoint(x: x, y: y))
                        path.addLine(to: CGPoint(x: centerX + x3d * CGFloat(400 / (z + trail)),
                                                 y: centerY + y3d * CGFloat(400 / (z + trail))))
                        context.stroke(path, with: .color(starColor.opacity(0.8 * starOpacity)), lineWidth: starSize * 0.5)
                    }
                }

                if !standby {
                    drawPlanet(in: context, size: size, time: time)
                }

                let meteor = Self.meteorImage.map { context.resolve(Image(uiImage: $0)) }
                for i in 0..<meteorCount {
                    let seed = Double(i * 137 + 1000)
                    let x3d = CGFloat(sin(seed * 15.23) * 350)
                    let y3d = CGFloat(cos(seed * 92.11) * 350)
                    let meteorSpeed = reduceMotion ? (250 + intensity * 400) * 0.3 : 250 + intensity * 400
                    var z = 1200 - (time * meteorSpeed + seed * 50).truncatingRemainder(dividingBy: 1200)
                    if z < 1 { z = 1 }
                    let perspective = CGFloat(500 / z)
                    let x = centerX + x3d * perspective
                    let y = centerY + y3d * perspective
                    let meteorSize = min(max(8, perspective * 80), 100)
                    let center = CGPoint(x: x + meteorSize / 2, y: y + meteorSize / 2)
                    if let meteor {
                        context.drawLayer { layer in
                            layer.translateBy(x: center.x, y: center.y)
                            if x > centerX { layer.scaleBy(x: -1, y: 1) }
                            layer.rotate(by: .radians(Double.pi / 6))
                            layer.draw(meteor, in: CGRect(x: -meteorSize / 2, y: -meteorSize / 2, width: meteorSize, height: meteorSize))
                        }
                    } else {
                        Self.drawMeteor(in: &context, center: center, size: meteorSize, seed: i,
                                        vanishing: CGPoint(x: centerX, y: centerY), heat: intensity, flip: x > centerX)
                    }
                }
            }
        }
        .ignoresSafeArea()
    }

    private func drawPlanet(in context: GraphicsContext, size: CGSize, time: Double) {
        // 現在何番目の惑星かを計算
        let planetNumber = Int(
            (time * 200 * speed / 1000).rounded(.down)
        )

        // 惑星ごとに異なる位置を設定
        let seed = Double(planetNumber * 137 + 5000)

        // 惑星が画面中央に出ないように位置を調整
        let x3d = CGFloat(sin(seed * 12.9898) * 500 + 250)
        let y3d = CGFloat(cos(seed * 78.233) * 400)

        // 奥から手前へ移動
        var z = 1000 - (
            time * 200 * speed
        ).truncatingRemainder(dividingBy: 1000)

        if z < 1 {
            z = 1
        }

        let perspective = CGFloat(400 / z)

        let planetX = size.width / 2 + x3d * perspective
        let planetY = size.height / 2 + y3d * perspective

        // 惑星の大きさ
        let planetSize = min(
            max(35, perspective * 220),
            240
        )

        let planetRect = CGRect(
            x: planetX - planetSize / 2,
            y: planetY - planetSize / 2,
            width: planetSize,
            height: planetSize
        )

        // 惑星の種類ごとに色を変更
        let colors: [Color]

        switch planetNumber % 5 {
        case 0:
            colors = [.cyan, .blue, .purple, .black]
        case 1:
            colors = [.orange, .red, .purple, .black]
        case 2:
            colors = [.green, .teal, .blue, .black]
        case 3:
            colors = [.pink, .purple, .indigo, .black]
        default:
            colors = [.yellow, .orange, .brown, .black]
        }

        // 輪のある惑星
        if planetNumber % 2 == 0 {
            var ring = Path()

            ring.addEllipse(
                in: CGRect(
                    x: planetX - planetSize * 0.85,
                    y: planetY - planetSize * 0.22,
                    width: planetSize * 1.7,
                    height: planetSize * 0.44
                )
            )

            context.stroke(
                ring,
                with: .color(colors[0].opacity(0.7)),
                lineWidth: max(2, planetSize * 0.035)
            )
        }

        // 惑星本体
        context.fill(
            Path(ellipseIn: planetRect),
            with: .radialGradient(
                Gradient(colors: colors),
                center: CGPoint(
                    x: planetX - planetSize * 0.2,
                    y: planetY - planetSize * 0.2
                ),
                startRadius: 1,
                endRadius: planetSize * 0.8
            )
        )
    }

    /// 隕石の図形: でこぼこの岩・クレーター・中心（奥）側へのびる尾。seed で形を固定する
    static func drawMeteor(in context: inout GraphicsContext, center: CGPoint, size: CGFloat, seed: Int,
                           vanishing: CGPoint, heat: Double, flip: Bool) {
        let r = size / 2
        // 尾（奥＝中心の方向へ。緊張が高いほど赤みが強い）
        let dx = vanishing.x - center.x, dy = vanishing.y - center.y
        let len = max(1, sqrt(dx * dx + dy * dy))
        let tailLength = min(len, size * (0.7 + 0.5 * CGFloat(heat)))
        let tailEnd = CGPoint(x: center.x + dx / len * tailLength, y: center.y + dy / len * tailLength)
        var tail = Path()
        tail.move(to: center)
        tail.addLine(to: tailEnd)
        let tailColor = Color(red: 1.0, green: 0.55 + 0.3 * (1 - heat), blue: 0.25)
        context.stroke(tail, with: .linearGradient(Gradient(colors: [tailColor.opacity(0.35), tailColor.opacity(0)]),
                                                   startPoint: center, endPoint: tailEnd),
                       style: StrokeStyle(lineWidth: size * 0.18, lineCap: .round))

        context.drawLayer { layer in
            layer.translateBy(x: center.x, y: center.y)
            if flip { layer.scaleBy(x: -1, y: 1) }
            layer.rotate(by: .radians(Double.pi / 6))   // 元の correctedAngle
            // 岩の輪郭（9 点。seed ごとに半径を変える）
            var rock = Path()
            let points = 9
            for k in 0..<points {
                let angle = Double(k) / Double(points) * 2 * Double.pi
                let jitter = 0.78 + 0.22 * abs(sin(Double(seed * 31 + k * 17) * 1.7))
                let p = CGPoint(x: CGFloat(cos(angle) * jitter) * r, y: CGFloat(sin(angle) * jitter) * r * 0.86)
                if k == 0 { rock.move(to: p) } else { rock.addLine(to: p) }
            }
            rock.closeSubpath()
            layer.fill(rock, with: .linearGradient(
                Gradient(colors: [Color(red: 0.62, green: 0.55, blue: 0.48), Color(red: 0.30, green: 0.25, blue: 0.22)]),
                startPoint: CGPoint(x: -r, y: -r), endPoint: CGPoint(x: r, y: r)))
            layer.stroke(rock, with: .color(Color(red: 0.18, green: 0.14, blue: 0.12).opacity(0.8)), lineWidth: max(0.5, r * 0.06))
            // クレーター
            for (cx, cy, cr) in [(-0.30, -0.15, 0.20), (0.25, 0.20, 0.15), (0.05, -0.38, 0.10)] {
                let rect = CGRect(x: CGFloat(cx) * r - CGFloat(cr) * r, y: CGFloat(cy) * r - CGFloat(cr) * r,
                                  width: CGFloat(cr) * r * 2, height: CGFloat(cr) * r * 2)
                layer.fill(Path(ellipseIn: rect), with: .color(Color(red: 0.22, green: 0.18, blue: 0.16).opacity(0.75)))
            }
            // 光の当たる縁
            layer.stroke(Path(ellipseIn: CGRect(x: -r * 0.7, y: -r * 0.75, width: r * 0.9, height: r * 0.6)),
                         with: .color(.white.opacity(0.12)), lineWidth: max(0.5, r * 0.08))
        }
    }
}

// MARK: - 雷（元: LightningView）

struct HarukaLightningCanvas: View {
    let score: Double
    let reduceMotion: Bool

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { timeline in
            Canvas { context, size in
                // 元: 70 以上で表示
                guard score >= 70 else { return }
                // Reduce Motion では点滅させず、時刻を固定して薄く描く
                let time = reduceMotion ? 0.05 : timeline.date.timeIntervalSinceReferenceDate

                let count: Int
                let interval: Double
                let duration: Double
                let lineWidth: CGFloat
                if score < 80 {
                    count = 32; interval = 1.2; duration = 0.28; lineWidth = 1.5
                } else if score < 90 {
                    count = 24; interval = 1.0; duration = 0.30; lineWidth = 2.5
                } else {
                    count = 20; interval = 0.75; duration = 0.35; lineWidth = 4.0
                }
                let lightningColor: Color = score < 80 ? .cyan : (score < 90 ? .purple : .white)
                let length: CGFloat = score < 80 ? size.height * 0.15 : (score < 90 ? size.height * 0.30 : size.height * 0.48)

                for i in 0..<count {
                    let seed = Double(i)
                    let phase = (time + seed * 0.173).truncatingRemainder(dividingBy: interval)
                    guard phase < duration else { continue }
                    let flash = sin(Double.pi * phase / duration)
                    let opacity = (0.35 + flash * 0.65) * (reduceMotion ? 0.45 : 1)

                    // 出る場所（左・右・中央）
                    let positionType = i % 3
                    let startX: CGFloat = positionType == 0 ? size.width * 0.03 : (positionType == 1 ? size.width * 0.97 : size.width * 0.5)
                    let startY = CGFloat((seed * 83.7).truncatingRemainder(dividingBy: 100)) / 100 * size.height
                    let endY = min(startY + length, size.height)
                    let direction: CGFloat = positionType == 0 ? 1 : (positionType == 1 ? -1 : (i % 2 == 0 ? 1 : -1))
                    let endX = startX + direction * (positionType == 2 ? size.width * 0.12 : size.width * 0.18)
                    let currentWidth: CGFloat = positionType == 2 ? lineWidth * 1.3 : lineWidth

                    var path = Path()
                    path.move(to: CGPoint(x: startX, y: startY))
                    if i % 4 == 0 {
                        // 真っ直ぐな雷
                        path.addLine(to: CGPoint(x: endX, y: endY))
                    } else {
                        // 枝分かれする雷
                        let p1 = CGPoint(x: startX + direction * 15, y: startY + length * 0.25)
                        let p2 = CGPoint(x: startX - direction * 5, y: startY + length * 0.50)
                        let p3 = CGPoint(x: startX + direction * 25, y: startY + length * 0.75)
                        path.addLine(to: p1)
                        path.addLine(to: p2)
                        path.addLine(to: p3)
                        path.addLine(to: CGPoint(x: endX, y: endY))
                        if score >= 80 {
                            var branch = Path()
                            branch.move(to: p2)
                            branch.addLine(to: CGPoint(x: p2.x + direction * 35, y: p2.y + length * 0.12))
                            context.stroke(branch, with: .color(lightningColor.opacity(opacity * 0.8)), lineWidth: currentWidth * 0.7)
                        }
                    }
                    context.stroke(path, with: .color(lightningColor.opacity(opacity * 0.25)), lineWidth: currentWidth * 5)
                    context.stroke(path, with: .color(lightningColor.opacity(opacity)), lineWidth: currentWidth)
                }

                // 90 以上の画面フラッシュ（約 1.1 回/秒・弱い白。Reduce Motion では出さない）
                if score >= 90, !reduceMotion {
                    let flashPhase = time.truncatingRemainder(dividingBy: 0.9)
                    if flashPhase < 0.12 {
                        context.fill(Path(CGRect(origin: .zero, size: size)),
                                     with: .color(.white.opacity((1 - flashPhase / 0.12) * 0.16)))
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .ignoresSafeArea()
    }
}

// MARK: - もこりんの座席（元: MocorinSeatView）

/// 元の座席の形・色はそのまま。友達制作のもこりん（MokorinAvatarView。原本は変更しない）を座らせる
struct HarukaMocorinSeatView: View {
    var pose: MokorinPose = MokorinPose(emotion: .happy)

    var body: some View {
        ZStack {
            // 背もたれ
            RoundedRectangle(cornerRadius: 22)
                .fill(Color(red: 0.85, green: 0.88, blue: 0.91))
                .frame(width: 90, height: 85)
                .offset(y: -15)
            // 背もたれの縁
            RoundedRectangle(cornerRadius: 22)
                .stroke(Color.cyan.opacity(0.5), lineWidth: 2)
                .frame(width: 90, height: 85)
                .offset(y: -15)
            // もこりん（背もたれの前・座面の上）
            MokorinAvatarView(size: 62, pose: pose)
                .frame(width: 62, height: 62)
                .offset(y: -6)
            // 左右の肘掛け
            HStack(spacing: 75) {
                Capsule().fill(Color.black.opacity(0.8)).frame(width: 13, height: 35)
                Capsule().fill(Color.black.opacity(0.8)).frame(width: 13, height: 35)
            }
            .offset(y: 15)
            // 座面
            RoundedRectangle(cornerRadius: 15)
                .fill(Color(red: 0.96, green: 0.82, blue: 0.79))
                .frame(width: 100, height: 25)
                .offset(y: 27)
        }
        .frame(width: 120, height: 120)
    }
}

// MARK: - プレビュー（スライダーはプレビュー専用。本番の入力には使わない）

#if DEBUG
private struct HarukaSpacePreviewHarness: View {
    @State private var score: Double = 50
    @State private var standby = false

    var body: some View {
        ZStack(alignment: .bottom) {
            HarukaSpaceGraphicView(input: GraphicInput(score: score, confidence: 0.85, state: MindState.from(score: score)))
                .environment(\.graphicDataStatus, standby ? .unmeasured : .demo)
                .ignoresSafeArea()
            VStack {
                Toggle("未計測", isOn: $standby)
                Text(String(format: "score %.0f", score))
                Slider(value: $score, in: 0...100, step: 1)
            }
            .padding()
            .background(.ultraThinMaterial)
        }
        .preferredColorScheme(.dark)
    }
}

#Preview {
    HarukaSpacePreviewHarness()
}
#endif
