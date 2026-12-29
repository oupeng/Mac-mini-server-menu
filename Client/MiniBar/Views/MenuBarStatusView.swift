import SwiftUI

struct MenuBarStatusView: View {
    @ObservedObject var vm: MonitorViewModel

    static let onlineWidth: CGFloat = 319.0
    static let offlineWidth: CGFloat = 28.0
    static let barHeight: CGFloat = 22.0

    var body: some View {
        if vm.isOnline, let d = vm.data {
            let kernelLevel = d.kernelHealth?.healthLevel(processCount: d.processCount ?? 0) ?? 1
            let ledColor: Color = kernelLevel >= 3 ? .red : (kernelLevel == 2 ? .yellow : .white)

            HStack(spacing: 0) {
                HStack(spacing: 5) {
                    // 1. 温控与功耗
                    HStack(spacing: 3) {
                        Text("\(Int(d.cpuTemp))°")
                            .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                            .foregroundColor(.white)
                        Text("\(Int(d.powerWatts))W")
                            .font(.system(size: 10.5, weight: .medium, design: .rounded))
                            .foregroundColor(.white.opacity(0.65))
                    }
                    .monospacedDigit()
                    .frame(width: 52, alignment: .center)

                    WhiteDivider()

                    // 2. 实时网络吞吐
                    VStack(alignment: .trailing, spacing: 0) {
                        HStack(spacing: 1) {
                            Text("↓")
                                .font(.system(size: 7.5, weight: .bold))
                                .foregroundColor(.white.opacity(0.6))
                            Text(formatSpeedNoDecimal(d.netRxBytesPerSec))
                                .foregroundColor(.white)
                        }
                        HStack(spacing: 1) {
                            Text("↑")
                                .font(.system(size: 7.5, weight: .bold))
                                .foregroundColor(.white.opacity(0.6))
                            Text(formatSpeedNoDecimal(d.netTxBytesPerSec))
                                .foregroundColor(.white.opacity(0.85))
                        }
                    }
                    .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .frame(width: 44, alignment: .trailing)

                    WhiteDivider()

                    // 3. 内存压力面积图
                    let pressure = d.memPressureLevel ?? 1
                    let memColor: Color = pressure >= 4 ? .red : (pressure >= 2 ? .yellow : .white)

                    HStack(spacing: 3) {
                        Text("M")
                            .font(.system(size: 8, weight: .heavy))
                            .foregroundColor(memColor == .white ? .white.opacity(0.6) : memColor)

                        WideAreaSparkline(data: vm.memPressureHistory, tint: memColor)
                            .frame(width: 30, height: 15)
                    }
                    .frame(width: 44, alignment: .center)

                    WhiteDivider()

                    // 4. CPU 实时曲线
                    HStack(spacing: 3) {
                        Text("C")
                            .font(.system(size: 8, weight: .heavy))
                            .foregroundColor(.white.opacity(0.6))
                        WideAreaSparkline(data: vm.cpuHistory, tint: .white)
                            .frame(width: 30, height: 15)
                    }
                    .frame(width: 44, alignment: .center)

                    WhiteDivider()

                    // 5. 磁盘活动
                    HStack(spacing: 3) {
                        Image(systemName: "internaldrive")
                            .font(.system(size: 9.5))
                            .foregroundColor(.white.opacity(0.6))

                        WideDualSparkline(
                            topData: vm.diskReadHistory,
                            bottomData: vm.diskWriteHistory
                        )
                        .frame(width: 30, height: 15)
                    }
                    .frame(width: 44, alignment: .center)
                }

                // 左侧分隔线，并与 Mac mini 图标拉开与右侧一致的间距
                WhiteDivider()
                    .padding(.leading, 6)
                    .padding(.trailing, 14)

                // 6. Mac mini 硬件健康指示灯图标（对齐右侧系统图标纯白风格）
                MacMiniStatusIcon(ledColor: ledColor, ledOpacity: 1.0)
            }
            .padding(.horizontal, 4)
            .frame(width: Self.onlineWidth, height: Self.barHeight)
        } else {
            MacMiniStatusIcon(
                ledColor: .white,
                ledOpacity: vm.offlineLedOn ? 1.0 : 0.12
            )
            .frame(width: Self.offlineWidth, height: Self.barHeight, alignment: .center)
        }
    }

    private func formatSpeedNoDecimal(_ bytes: UInt64) -> String {
        let kb = Double(bytes) / 1024.0
        if kb < 1000 {
            return String(format: "%.0fK", kb)
        } else {
            return String(format: "%.0fM", kb / 1024.0)
        }
    }
}

struct MacMiniStatusIcon: View {
    let ledColor: Color
    let ledOpacity: Double

    private let bodyWidth: CGFloat = 18.0
    private let bodyHeight: CGFloat = 8.0
    private let baseHeight: CGFloat = 1.8

    var body: some View {
        Canvas { context, size in
            let totalHeight = bodyHeight + baseHeight
            let originX = (size.width - bodyWidth) / 2.0
            let originY = (size.height - totalHeight) / 2.0

            // 1. 底部内缩斜角底座（镂空纯白细线，与右侧图标同质感）
            var basePath = Path()
            let baseTopY = originY + bodyHeight
            let baseBottomY = baseTopY + baseHeight
            basePath.move(to: CGPoint(x: originX + 2.4, y: baseTopY))
            basePath.addLine(to: CGPoint(x: originX + bodyWidth - 2.4, y: baseTopY))
            basePath.addLine(to: CGPoint(x: originX + bodyWidth - 3.4, y: baseBottomY))
            basePath.addLine(to: CGPoint(x: originX + 3.4, y: baseBottomY))
            basePath.closeSubpath()
            context.stroke(
                basePath,
                with: .color(Color.white),
                style: StrokeStyle(lineWidth: 1.05, lineCap: .round, lineJoin: .round)
            )

            // 2. Mac mini 机身正面轮廓（镂空纯白描边，对齐右侧图标亮度）
            let bodyRect = CGRect(x: originX, y: originY, width: bodyWidth, height: bodyHeight)
            let bodyPath = Path(roundedRect: bodyRect, cornerRadius: 1.5)
            context.stroke(bodyPath, with: .color(Color.white), lineWidth: 1.2)

            // 3. 右侧状态指示灯（正常纯白 / 预警黄 / 危险红 / 断连闪烁）
            let ledDiameter: CGFloat = 2.4
            let ledCenterX = originX + bodyWidth * 0.74
            let ledCenterY = originY + bodyHeight * 0.54
            let ledRect = CGRect(
                x: ledCenterX - ledDiameter / 2.0,
                y: ledCenterY - ledDiameter / 2.0,
                width: ledDiameter,
                height: ledDiameter
            )
            context.fill(Path(ellipseIn: ledRect), with: .color(ledColor.opacity(ledOpacity)))
        }
        .frame(width: 20, height: 15)
    }
}

struct WhiteDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color.white.opacity(0.2))
            .frame(width: 0.5, height: 11)
    }
}

struct WideAreaSparkline: View {
    let data: [Double]
    var tint: Color = .white
    private let width: CGFloat = 30.0
    private let height: CGFloat = 15.0

    var body: some View {
        let count = data.count
        let step = count > 1 ? width / CGFloat(count - 1) : width

        ZStack(alignment: .bottom) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(Color.white.opacity(0.12))

            Path { p in
                p.move(to: CGPoint(x: 0, y: height))
                for (i, val) in data.enumerated() {
                    let y = height - (CGFloat(val) * (height - 2)) - 1
                    p.addLine(to: CGPoint(x: CGFloat(i) * step, y: max(0, min(height, y))))
                }
                p.addLine(to: CGPoint(x: width, y: height))
                p.closeSubpath()
            }
            .fill(LinearGradient(colors: [tint.opacity(0.45), tint.opacity(0.1)], startPoint: .top, endPoint: .bottom))

            Path { p in
                for (i, val) in data.enumerated() {
                    let x = CGFloat(i) * step
                    let y = height - (CGFloat(val) * (height - 2)) - 1
                    if i == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
                }
            }
            .stroke(tint, lineWidth: 1.0)
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 1.5))
    }
}

struct WideDualSparkline: View {
    let topData: [Double]
    let bottomData: [Double]
    private let width: CGFloat = 30.0
    private let height: CGFloat = 15.0

    var body: some View {
        let midY: CGFloat = height / 2.0

        Canvas { context, _ in
            let step = topData.count > 1 ? width / CGFloat(topData.count - 1) : width

            context.fill(Path(roundedRect: CGRect(x: 0, y: 0, width: width, height: height), cornerRadius: 1.5), with: .color(Color.white.opacity(0.12)))

            var midLine = Path()
            midLine.move(to: CGPoint(x: 0, y: midY))
            midLine.addLine(to: CGPoint(x: width, y: midY))
            context.stroke(midLine, with: .color(Color.white.opacity(0.25)), lineWidth: 0.5)

            var topPath = Path()
            for (i, val) in topData.enumerated() {
                let x = CGFloat(i) * step
                let y = midY - (CGFloat(val) * (midY - 1))
                if i == 0 { topPath.move(to: CGPoint(x: x, y: y)) } else { topPath.addLine(to: CGPoint(x: x, y: y)) }
            }
            context.stroke(topPath, with: .color(Color.white), lineWidth: 1.0)

            var bottomPath = Path()
            for (i, val) in bottomData.enumerated() {
                let x = CGFloat(i) * step
                let y = midY + (CGFloat(val) * (midY - 1))
                if i == 0 { bottomPath.move(to: CGPoint(x: x, y: y)) } else { bottomPath.addLine(to: CGPoint(x: x, y: y)) }
            }
            context.stroke(bottomPath, with: .color(Color.white.opacity(0.7)), lineWidth: 1.0)
        }
        .frame(width: width, height: height)
    }
}
