import SwiftUI

struct ContentView: View {
    // MARK: - 赤色の演出の強さ

    private var redOverlayOpacity: Double {
        if score <= 60 {
            return 0
        } else {
            return min((score - 60) / 40 * 0.3, 0.3)
        }
    }
    
    private var backgroundColor: Color {
        if score <= 30 {
            return Color(red: 0.02, green: 0.10, blue: 0.30)
        } else if score <= 60 {
            return Color.black
        } else {
            return Color.red
        }
    }

    @State private var score: Double = 0

    var body: some View {

        GeometryReader { geometry in

            ZStack {

                // MARK: - 背景
                backgroundColor
                    .ignoresSafeArea()
                    .animation(.easeInOut(duration: 1.0), value: score)
                // MARK: - 星空・隕石
                StarfieldView(score: score)

                // MARK: - 雷
                LightningView(score: score)

                TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: score < 80)) { timeline in
                    
                    let shakeX: CGFloat = score >= 80
                    ? CGFloat(sin(timeline.date.timeIntervalSinceReferenceDate * 35) * 8)
                    : 0
                    CockpitView(score: score)
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .scaleEffect(x: 1.05, y: 1.15)
                        .offset(x: shakeX,y:40)
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                }
                
                // MARK: - もこりん用の椅子
                TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: score < 80)) { timeline in

                    let shakeX: CGFloat = score >= 80
                        ? CGFloat(sin(timeline.date.timeIntervalSinceReferenceDate * 35) * 4)
                        : 0

                    MocorinSeatView()
                        .offset(x: shakeX)
                }
                    .position(
                        x: geometry.size.width * 0.8,
                        y: geometry.size.height * 0.89
                    )

                // MARK: - ステータス表示
                Text(score < 50
                     ? "STATUS : NORMAL"
                     : "STATUS : TENSION")
                    .font(.system(
                        size: 14,
                        weight: .medium,
                        design: .monospaced
                    ))
                    .tracking(2)
                    .foregroundColor(.white.opacity(0.85))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 8)
                            .fill(Color.black.opacity(0.4))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(
                                Color.white.opacity(0.5),
                                lineWidth: 1
                            )
                    )
                    .offset(y: 200)

                // MARK: - スコア操作
                VStack {

                    Spacer()

                    Text(String(format: "Stress %.0f", score))
                        .foregroundColor(.white)
                        .font(.title)

                    Slider(
                        value: $score,
                        in: 0...100,
                        step: 1
                    )
                    .frame(width: 300)
                    .padding(.horizontal)

                    Spacer()
                        .frame(height: 50)
                }
            // ★ここに追加する！
                Color.red
                    .opacity(redOverlayOpacity)
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                        .animation(.easeInOut(duration: 1.0), value: score)
            }
        }
    }
}

struct CockpitView: View {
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
                    .rotationEffect(.degrees(0))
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

// MARK: - もこりん用の椅子

struct MocorinSeatView: View {

    var body: some View {

        ZStack {

            // 背もたれ
            RoundedRectangle(cornerRadius: 22)
                .fill(
                    Color(
                        red: 0.85,
                        green: 0.88,
                        blue: 0.91
                    )
                )
                .frame(width: 90, height: 85)
                .offset(y: -15)

            // 背もたれの縁
            RoundedRectangle(cornerRadius: 22)
                .stroke(
                    Color.cyan.opacity(0.5),
                    lineWidth: 2
                )
                .frame(width: 90, height: 85)
                .offset(y: -15)

            // 左右の肘掛け
            HStack(spacing: 75) {

                Capsule()
                    .fill(Color.black.opacity(0.8))
                    .frame(width: 13, height: 35)

                Capsule()
                    .fill(Color.black.opacity(0.8))
                    .frame(width: 13, height: 35)
            }
            .offset(y: 15)

            // 座面
            RoundedRectangle(cornerRadius: 15)
                .fill(
                    Color(
                        red: 0.96,
                        green: 0.82,
                        blue: 0.79
                    )
                )
                .frame(width: 100, height: 25)
                .offset(y: 27)
        }
        .frame(width: 120, height: 120)
    }
}


// MARK: - Starfield

struct StarfieldView: View {

    let score: Double

    private var intensity: Double {
        score / 100.0
    }

    private var speed: Double {
        0.2 + intensity * 2.5
    }

    private var bigStarCount: Int {

        if score < 33 {
            return 0
        } else if score < 70 {
            return 20
        } else {
            return 40
        }
    }

    var body: some View {

        TimelineView(.animation) { timeline in

            Canvas { context, size in

                let inseki = context.resolve(Image("watermark"))

                let time = timeline.date.timeIntervalSinceReferenceDate

                let centerX = size.width / 2
                let centerY = size.height / 2

                // MARK: - 通常の星
                for i in 0..<800 {

                    let seed = Double(i)

                    let x3d = CGFloat(
                        sin(seed * 12.9898) * 300
                    )

                    let y3d = CGFloat(
                        cos(seed * 78.233) * 300
                    )

                    var z = 1000 - (
                        time * 200 * speed + seed * 17
                    ).truncatingRemainder(dividingBy: 1000)

                    if z < 1 {
                        z = 1
                    }

                    let perspective = CGFloat(400 / z)

                    let x = centerX + x3d * perspective
                    let y = centerY + y3d * perspective

                    let starSize = min(
                        max(1, perspective * 4),
                        4
                    )

                    let rect = CGRect(
                        x: x,
                        y: y,
                        width: starSize,
                        height: starSize
                    )

                    context.fill(
                        Path(ellipseIn: rect),
                        with: .color(.white)
                    )

                    // MARK: - 星の軌跡
                    if intensity > 0.3 {

                        let trail = starSize * CGFloat(intensity) * 10

                        var path = Path()

                        path.move(
                            to: CGPoint(x: x, y: y)
                        )

                        path.addLine(
                            to: CGPoint(
                                x: centerX + x3d * CGFloat(
                                    400 / (z + Double(trail))
                                ),
                                y: centerY + y3d * CGFloat(
                                    400 / (z + Double(trail))
                                )
                            )
                        )

                        context.stroke(
                            path,
                            with: .color(.white.opacity(0.8)),
                            lineWidth: starSize * 0.5
                        )
                    }
                }
                
                // MARK: - 惑星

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

                let planetX = centerX + x3d * perspective
                let planetY = centerY + y3d * perspective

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

                // MARK: - 隕石
                for i in 0..<bigStarCount {

                    let seed = Double(i * 137 + 1000)

                    let x3d = CGFloat(
                        sin(seed * 15.23) * 350
                    )

                    let y3d = CGFloat(
                        cos(seed * 92.11) * 350
                    )

                    var z = 1200 - (
                        time * (250 + intensity * 400)
                        + seed * 50
                    ).truncatingRemainder(dividingBy: 1200)

                    if z < 1 {
                        z = 1
                    }

                    let perspective = CGFloat(500 / z)

                    let x = centerX + x3d * perspective
                    let y = centerY + y3d * perspective

                    let meteorSize = min(
                        max(8, perspective * 80),
                        100
                    )

                    let correctedAngle = Double.pi / 6

                    context.drawLayer { layer in

                        layer.translateBy(
                            x: x + meteorSize / 2,
                            y: y + meteorSize / 2
                        )

                        if x > centerX {
                            layer.scaleBy(x: -1, y: 1)
                        }

                        layer.rotate(
                            by: .radians(correctedAngle)
                        )

                        layer.draw(
                            inseki,
                            in: CGRect(
                                x: -meteorSize / 2,
                                y: -meteorSize / 2,
                                width: meteorSize,
                                height: meteorSize
                            )
                        )
                    }
                }
            }
        }
    }
}



// MARK: - Lightning

struct LightningView: View {

    let score: Double

    var body: some View {

        TimelineView(.animation) { timeline in

            Canvas { context, size in

                guard score >= 70 else {
                    return
                }

                let time = timeline.date.timeIntervalSinceReferenceDate

                // MARK: - スコアによる設定

                let count: Int
                let interval: Double
                let duration: Double
                let lineWidth: CGFloat

                if score < 80 {
                    count = 32
                    interval = 1.2
                    duration = 0.28
                    lineWidth = 1.5

                } else if score < 90 {
                    count = 24
                    interval = 1.0
                    duration = 0.30
                    lineWidth = 2.5

                } else {
                    count = 20
                    interval = 0.75
                    duration = 0.35
                    lineWidth = 4.0
                }

                let lightningColor: Color

                if score < 80 {
                    lightningColor = .cyan
                } else if score < 90 {
                    lightningColor = .purple
                } else {
                    lightningColor = .white
                }

                // MARK: - 左右と中央の雷

                for i in 0..<count {

                    let seed = Double(i)

                    let phase = (time + seed * 0.173)
                        .truncatingRemainder(dividingBy: interval)

                    guard phase < duration else {
                        continue
                    }

                    let flash = sin(
                        Double.pi * phase / duration
                    )

                    let opacity = 0.35 + flash * 0.65

                    // 雷の出現場所を決める
                    let positionType = i % 3

                    let startX: CGFloat

                    if positionType == 0 {
                        // 左側
                        startX = size.width * 0.03

                    } else if positionType == 1 {
                        // 右側
                        startX = size.width * 0.97

                    } else {
                        // 中央
                        startX = size.width * 0.5
                    }

                    let startY = CGFloat(
                        (seed * 83.7).truncatingRemainder(dividingBy: 100)
                    ) / 100 * size.height

                    // 雷の長さ
                    let length: CGFloat

                    if score < 80 {
                        length = size.height * 0.15
                    } else if score < 90 {
                        length = size.height * 0.30
                    } else {
                        length = size.height * 0.48
                    }

                    let endY = min(
                        startY + length,
                        size.height
                    )

                    // 左右と中央で進む方向を変更
                    let direction: CGFloat

                    if positionType == 0 {
                        direction = 1
                    } else if positionType == 1 {
                        direction = -1
                    } else {
                        direction = i % 2 == 0 ? 1 : -1
                    }

                    let endX = startX + direction * (
                        positionType == 2
                        ? size.width * 0.12
                        : size.width * 0.18
                    )

                    // 中央の雷は少し太くする
                    let currentWidth: CGFloat =
                        positionType == 2
                        ? lineWidth * 1.3
                        : lineWidth

                    // 4本に1本は真っ直ぐな雷
                    let isStraight = i % 4 == 0

                    var path = Path()

                    path.move(
                        to: CGPoint(x: startX, y: startY)
                    )

                    if isStraight {

                        // 真っ直ぐな雷
                        path.addLine(
                            to: CGPoint(x: endX, y: endY)
                        )

                    } else {

                        // 枝分かれする雷
                        let p1 = CGPoint(
                            x: startX + direction * 15,
                            y: startY + length * 0.25
                        )

                        let p2 = CGPoint(
                            x: startX - direction * 5,
                            y: startY + length * 0.50
                        )

                        let p3 = CGPoint(
                            x: startX + direction * 25,
                            y: startY + length * 0.75
                        )

                        let p4 = CGPoint(
                            x: endX,
                            y: endY
                        )

                        path.addLine(to: p1)
                        path.addLine(to: p2)
                        path.addLine(to: p3)
                        path.addLine(to: p4)

                        // 80以上は枝分かれを追加
                        if score >= 80 {

                            var branch = Path()

                            branch.move(to: p2)

                            branch.addLine(
                                to: CGPoint(
                                    x: p2.x + direction * 35,
                                    y: p2.y + length * 0.12
                                )
                            )

                            context.stroke(
                                branch,
                                with: .color(
                                    lightningColor.opacity(opacity * 0.8)
                                ),
                                lineWidth: currentWidth * 0.7
                            )
                        }
                    }

                    // 雷のぼんやりした光
                    context.stroke(
                        path,
                        with: .color(
                            lightningColor.opacity(opacity * 0.25)
                        ),
                        lineWidth: currentWidth * 5
                    )

                    // 雷本体
                    context.stroke(
                        path,
                        with: .color(
                            lightningColor.opacity(opacity)
                        ),
                        lineWidth: currentWidth
                    )
                }

                // MARK: - 90以上の画面フラッシュ

                if score >= 90 {

                    let flashPhase = time
                        .truncatingRemainder(dividingBy: 0.9)

                    if flashPhase < 0.12 {

                        let flashOpacity = (
                            1 - flashPhase / 0.12
                        ) * 0.16

                        context.fill(
                            Path(
                                CGRect(
                                    origin: .zero,
                                    size: size
                                )
                            ),
                            with: .color(
                                .white.opacity(flashOpacity)
                            )
                        )
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .ignoresSafeArea()
    }
}


// MARK: - Preview

#Preview {
    ContentView()
}

