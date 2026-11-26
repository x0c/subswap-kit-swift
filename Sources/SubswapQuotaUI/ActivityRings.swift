import SubswapQuotaCore
import SwiftUI

/// 一个额度窗口在圆环里的取值：`fraction` 是**剩余**比例，`nil` 表示未上报（只画底轨，不当作 0）。
public struct RingValue: Identifiable, Hashable, Sendable {
    public let window: String
    public let label: String
    public let fraction: Double?
    public let valueText: String
    public let resetText: String?

    public init(window: String, label: String, fraction: Double?, valueText: String, resetText: String?) {
        self.window = window
        self.label = label
        self.fraction = fraction
        self.valueText = valueText
        self.resetText = resetText
    }

    public var id: String { window }

    /// 极窄格子里只显示数字；圆环本身已经表达比例。
    public var withoutPercentSign: RingValue {
        RingValue(
            window: window,
            label: label,
            fraction: fraction,
            valueText: valueText.replacingOccurrences(of: "%", with: ""),
            resetText: resetText
        )
    }
}

/// 圆环配色：按窗口时长取色，同一窗口在所有账号与界面上颜色一致。
public struct RingHue: Sendable, Equatable {
    public let start: Color
    public let end: Color
    /// 浅色模式下文字用的加深色，避免青柠这类亮色在白底上看不清。
    public let darkText: Color

    public init(start: Color, end: Color, darkText: Color) {
        self.start = start
        self.end = end
        self.darkText = darkText
    }

    public func text(_ scheme: ColorScheme) -> Color { scheme == .dark ? end : darkText }
    public func track(_ scheme: ColorScheme) -> Color { scheme == .dark ? end.opacity(0.2) : darkText.opacity(0.13) }

    /// 整号额度耗尽时统一去色，保留环长和浅深色模式下的文字对比。
    public static let unavailable = RingHue(start: .secondary, end: .secondary, darkText: .secondary)

    public static let short = RingHue(
        start: Color(red: 0.92, green: 0.04, blue: 0.29),
        end: Color(red: 1.0, green: 0.33, blue: 0.56),
        darkText: Color(red: 0.80, green: 0.04, blue: 0.27)
    )
    public static let week = RingHue(
        start: Color(red: 0.45, green: 0.86, blue: 0.0),
        end: Color(red: 0.80, green: 1.0, blue: 0.22),
        darkText: Color(red: 0.25, green: 0.52, blue: 0.0)
    )
    public static let month = RingHue(
        start: Color(red: 0.0, green: 0.72, blue: 0.92),
        end: Color(red: 0.36, green: 0.95, blue: 1.0),
        darkText: Color(red: 0.0, green: 0.46, blue: 0.62)
    )
    public static let pools: [RingHue] = [
        RingHue(
            start: Color(red: 0.55, green: 0.30, blue: 1.0),
            end: Color(red: 0.80, green: 0.62, blue: 1.0),
            darkText: Color(red: 0.45, green: 0.22, blue: 0.85)
        ),
        RingHue(
            start: Color(red: 1.0, green: 0.55, blue: 0.0),
            end: Color(red: 1.0, green: 0.80, blue: 0.30),
            darkText: Color(red: 0.66, green: 0.38, blue: 0.0)
        ),
        RingHue(
            start: Color(red: 0.10, green: 0.42, blue: 1.0),
            end: Color(red: 0.42, green: 0.70, blue: 1.0),
            darkText: Color(red: 0.08, green: 0.36, blue: 0.85)
        ),
    ]

    /// `poolIndex` 是该窗口在非时间池中的序号，只在无法解析时长时使用。
    public static func hue(for window: String, poolIndex: Int) -> RingHue {
        guard let seconds = QuotaWindowOrder.durationSeconds(for: window) else {
            return pools[poolIndex % pools.count]
        }
        if seconds <= 12 * 3_600 { return .short }
        if seconds <= 10 * 86_400 { return .week }
        return .month
    }
}

public extension SubswapSnapshot {
    /// 同一 Provider 的所有账号共用相同圆环槽位（从内到外：短 → 长 → 非时间池）。
    func ringValues(for account: AccountSnapshot) -> [RingValue] {
        quotaWindows(for: account.provider)
            .filter { $0 != "reset_credits" }
            .map { window in
                let quota = account.quotas.first { $0.window == window }
                return RingValue(
                    window: window,
                    label: quota?.shortWindow ?? quotaWindowLabel(window, provider: account.provider),
                    fraction: quota?.remainingFraction,
                    valueText: quota?.remainingDescription ?? "—",
                    resetText: quota.flatMap { $0.resetAt == nil ? nil : $0.resetDescription() }
                )
            }
    }

    /// 可用账号按窗口固定色相；整号耗尽时所有窗口共用中性灰。
    func ringHues(for rings: [RingValue], account: AccountSnapshot) -> [String: RingHue] {
        var poolIndex = 0
        var result: [String: RingHue] = [:]
        for ring in rings {
            let isPool = QuotaWindowOrder.durationSeconds(for: ring.window) == nil
            result[ring.window] = account.isQuotaUnavailable
                ? .unavailable : RingHue.hue(for: ring.window, poolIndex: poolIndex)
            if isPool { poolIndex += 1 }
        }
        return result
    }
}

@MainActor
public struct QuotaRingsView: View {
    public let rings: [RingValue]
    public let hues: [String: RingHue]
    /// 线宽占直径的比例；三环时约等于健身圆环的比例。
    public var lineWidthRatio: CGFloat = 0.115
    public var monochrome = false
    public var animated = true

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    public init(
        rings: [RingValue],
        hues: [String: RingHue],
        lineWidthRatio: CGFloat = 0.115,
        monochrome: Bool = false,
        animated: Bool = true
    ) {
        self.rings = rings
        self.hues = hues
        self.lineWidthRatio = lineWidthRatio
        self.monochrome = monochrome
        self.animated = animated
    }

    public var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            let lineWidth = max(2.5, side * lineWidthRatio)
            let gap = lineWidth * 0.14
            ZStack {
                ForEach(Array(rings.enumerated()), id: \.element.id) { index, ring in
                    let hue = hues[ring.window] ?? .short
                    RingStroke(
                        fraction: (ring.fraction ?? 0) * (appeared ? 1 : 0),
                        isKnown: ring.fraction != nil,
                        start: monochrome ? .primary : hue.start,
                        end: monochrome ? .primary : hue.end,
                        track: monochrome ? Color.primary.opacity(0.28) : hue.track(colorScheme),
                        lineWidth: lineWidth,
                        solid: monochrome
                    )
                    .padding(CGFloat(rings.count - 1 - index) * (lineWidth + gap))
                }
            }
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(animated && !reduceMotion ? .smooth : nil, value: rings.map(\.fraction))
        }
        .aspectRatio(1, contentMode: .fit)
        .onAppear {
            guard animated, !reduceMotion else { appeared = true; return }
            withAnimation(.spring(duration: 1.1, bounce: 0.12).delay(0.05)) { appeared = true }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(rings.map { "\($0.label) \($0.valueText)" }.joined(separator: ", ")))
    }
}

@MainActor
private struct RingStroke: View, Animatable {
    var fraction: Double
    let isKnown: Bool
    let start: Color
    let end: Color
    let track: Color
    let lineWidth: CGFloat
    var solid = false

    nonisolated var animatableData: Double {
        get { fraction }
        set { fraction = newValue }
    }

    var body: some View {
        GeometryReader { geometry in
            let radius = min(geometry.size.width, geometry.size.height) / 2 - lineWidth / 2
            let clamped = min(max(fraction, 0), 1)
            ZStack {
                Circle()
                    .inset(by: lineWidth / 2)
                    .stroke(track, lineWidth: lineWidth)
                if isKnown && solid {
                    Circle()
                        .inset(by: lineWidth / 2)
                        .trim(from: 0, to: max(clamped, 0.0001))
                        .stroke(start, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                } else if isKnown {
                    if clamped > 0.001 {
                        Circle()
                            .inset(by: lineWidth / 2)
                            .trim(from: 0, to: clamped)
                            .stroke(
                                AngularGradient(colors: [start, end], center: .center,
                                                startAngle: .zero, endAngle: .degrees(360 * clamped)),
                                style: StrokeStyle(lineWidth: lineWidth, lineCap: .butt)
                            )
                            .rotationEffect(.degrees(-90))
                    }
                    Circle()
                        .fill(start)
                        .frame(width: lineWidth, height: lineWidth)
                        .offset(y: -radius)
                    if clamped > 0.001 {
                        Circle()
                            .fill(end)
                            .frame(width: lineWidth, height: lineWidth)
                            .shadow(color: .black.opacity(clamped > 0.92 ? 0.35 : 0),
                                    radius: lineWidth * 0.18, x: lineWidth * 0.12)
                            .offset(y: -radius)
                            .rotationEffect(.degrees(360 * clamped))
                    }
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
    }
}

@MainActor
public struct RingWindowColumns: View {
    public let rings: [RingValue]
    public let hues: [String: RingHue]
    public var valueFont: Font = .system(.title3, design: .rounded).weight(.semibold)
    public var resetFont: Font = .caption
    public var showReset = true
    public var spacing: CGFloat = 12
    public var minColumnWidth: CGFloat = 0
    public var columnSamples: [RingValue]? = nil
    @Environment(\.colorScheme) private var colorScheme

    public init(
        rings: [RingValue],
        hues: [String: RingHue],
        valueFont: Font = .system(.title3, design: .rounded).weight(.semibold),
        resetFont: Font = .caption,
        showReset: Bool = true,
        spacing: CGFloat = 12,
        minColumnWidth: CGFloat = 0,
        columnSamples: [RingValue]? = nil
    ) {
        self.rings = rings
        self.hues = hues
        self.valueFont = valueFont
        self.resetFont = resetFont
        self.showReset = showReset
        self.spacing = spacing
        self.minColumnWidth = minColumnWidth
        self.columnSamples = columnSamples
    }

    public var body: some View {
        HStack(alignment: .top, spacing: spacing) {
            ForEach(rings) { ring in
                ZStack(alignment: .topLeading) {
                    if let columnSamples {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(ring.label.uppercased())
                                .font(.caption2.weight(.semibold))
                            Text("100%")
                                .font(valueFont)
                                .monospacedDigit()
                            if showReset {
                                ZStack(alignment: .leading) {
                                    ForEach(Self.resetSamples(for: ring, in: columnSamples), id: \.self) { sample in
                                        Text(sample).font(resetFont)
                                    }
                                }
                            }
                        }
                        .hidden()
                        .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(ring.label.uppercased())
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text(ring.valueText)
                            .font(valueFont)
                            .monospacedDigit()
                            .foregroundStyle(ring.fraction == nil ? Color.secondary : (hues[ring.window] ?? .short).text(colorScheme))
                        if showReset {
                            Text(ring.resetText ?? " ")
                                .font(resetFont)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(minWidth: minColumnWidth, maxWidth: columnSamples == nil ? .infinity : nil, alignment: .leading)
            }
        }
    }

    public static func resetSamples(for ring: RingValue, in samples: [RingValue]) -> [String] {
        Array(Set((samples.filter { $0.window == ring.window } + [ring]).compactMap(\.resetText))).sorted()
    }
}
