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

    /// 单个同心圆环组件的可读性上限：超过 3 个窗口时拆分为多个子池行，避免内环塌缩。
    public static let maxConcentricRings = 3

    /// `poolIndex` 是该窗口在非时间池中的序号，只在无法解析时长时使用。
    public static func hue(for window: String, poolIndex: Int) -> RingHue {
        guard let seconds = QuotaWindowOrder.poolWindowDurationSeconds(for: window) else {
            return pools[poolIndex % pools.count]
        }
        if seconds <= 12 * 3_600 { return .short }
        if seconds <= 10 * 86_400 { return .week }
        return .month
    }
}

/// 一组渲染在同一个同心圆环里的额度窗口（最多 3 环）。
public struct RingPool: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String?
    public let rings: [RingValue]
    public let isUnavailable: Bool

    public init(id: String, title: String?, rings: [RingValue], isUnavailable: Bool) {
        self.id = id
        self.title = title
        self.rings = rings
        self.isUnavailable = isUnavailable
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

    /// 按子池拆分的圆环分组：多子池账号（如 Antigravity）每个子池独立成行且不超过 3 环；
    /// 单池账号若超过 3 环则按 3 环切片，保证每个同心圆都清晰可读。
    func ringPools(for account: AccountSnapshot) -> [RingPool] {
        let providerAccounts = accounts(for: account.provider)
        let windows = quotaWindows(for: account.provider).filter { $0 != "reset_credits" }
        guard !windows.isEmpty else {
            return [RingPool(id: "default", title: nil, rings: [], isUnavailable: account.isQuotaUnavailable)]
        }

        func poolKey(for window: String) -> String? {
            if let key = QuotaWindowOrder.poolComponents(for: window)?.poolKey { return key }
            return providerAccounts.lazy.flatMap(\.quotas).first { $0.window == window }?.poolKey
        }

        var orderedPoolKeys: [String] = []
        var groupedWindows: [String: [String]] = [:]
        for window in windows {
            let key = poolKey(for: window) ?? ""
            if groupedWindows[key] == nil { orderedPoolKeys.append(key) }
            groupedWindows[key, default: []].append(window)
        }

        let namedKeys = orderedPoolKeys.filter { !$0.isEmpty }
        if namedKeys.count >= 2 {
            var pools: [RingPool] = []
            for key in orderedPoolKeys {
                let rawWindows = groupedWindows[key] ?? []
                let sortedWindows = rawWindows.enumerated().sorted { lhs, rhs in
                    let left = QuotaWindowOrder.poolWindowDurationSeconds(for: lhs.element)
                    let right = QuotaWindowOrder.poolWindowDurationSeconds(for: rhs.element)
                    switch (left, right) {
                    case let (l?, r?): return l == r ? lhs.offset < rhs.offset : l < r
                    case (_?, nil): return true
                    case (nil, _?): return false
                    case (nil, nil): return lhs.offset < rhs.offset
                    }
                }.map(\.element)

                let title: String? = key.isEmpty ? nil : (
                    providerAccounts.lazy.flatMap(\.quotas)
                        .first { $0.poolKey == key && $0.poolDisplayName != nil }?.poolDisplayName
                        ?? key.capitalized
                )
                let unavailable = account.isQuotaUnavailable
                    || (!key.isEmpty && account.isPoolQuotaUnavailable(for: key))
                let values = sortedWindows.map { window -> RingValue in
                    let quota = account.quotas.first { $0.window == window }
                    let label = quota?.shortWindow ?? quotaWindowLabel(window, provider: account.provider)
                    return RingValue(
                        window: window,
                        label: label,
                        fraction: quota?.remainingFraction,
                        valueText: quota?.remainingDescription ?? "—",
                        resetText: quota.flatMap { $0.resetAt == nil ? nil : $0.resetDescription() }
                    )
                }
                for (chunkIndex, chunk) in stride(from: 0, to: values.count, by: RingHue.maxConcentricRings).enumerated() {
                    let slice = Array(values[chunk..<min(chunk + RingHue.maxConcentricRings, values.count)])
                    let poolID = chunkIndex == 0 ? (key.isEmpty ? "other" : key) : "\(key)-\(chunkIndex)"
                    pools.append(RingPool(
                        id: poolID,
                        title: chunkIndex == 0 ? title : nil,
                        rings: slice,
                        isUnavailable: unavailable
                    ))
                }
            }
            return pools
        }

        let flat = ringValues(for: account)
        if flat.count <= RingHue.maxConcentricRings {
            return [RingPool(id: "default", title: nil, rings: flat, isUnavailable: account.isQuotaUnavailable)]
        }
        return stride(from: 0, to: flat.count, by: RingHue.maxConcentricRings).enumerated().map { index, start in
            let slice = Array(flat[start..<min(start + RingHue.maxConcentricRings, flat.count)])
            return RingPool(id: "group-\(index)", title: nil, rings: slice, isUnavailable: account.isQuotaUnavailable)
        }
    }

    /// 供单圆环小组件格子选取主子池（不超过 3 环）：优先展示仍可用且最紧张的池，全耗尽时取首个池。
    func widgetRingPool(for account: AccountSnapshot) -> RingPool {
        let pools = ringPools(for: account)
        guard pools.count > 1 else {
            return pools.first ?? RingPool(id: "empty", title: nil, rings: [], isUnavailable: account.isQuotaUnavailable)
        }
        let available = pools.filter { !$0.isUnavailable }
        let candidates = available.isEmpty ? pools : available
        return candidates.min { lhs, rhs in
            let leftMin = lhs.rings.compactMap(\.fraction).min() ?? 1.0
            let rightMin = rhs.rings.compactMap(\.fraction).min() ?? 1.0
            return leftMin < rightMin
        } ?? pools[0]
    }

    /// 为单个圆环子池配色：该池耗尽时置灰，否则按窗口时长取色。
    func ringHues(for pool: RingPool) -> [String: RingHue] {
        var poolIndex = 0
        var result: [String: RingHue] = [:]
        for ring in pool.rings {
            let isNonTime = QuotaWindowOrder.poolWindowDurationSeconds(for: ring.window) == nil
            result[ring.window] = pool.isUnavailable
                ? .unavailable : RingHue.hue(for: ring.window, poolIndex: poolIndex)
            if isNonTime { poolIndex += 1 }
        }
        return result
    }

    /// 可用账号按窗口固定色相；整号耗尽时全灰，多子池账号仅将已耗尽子池置灰。
    func ringHues(for rings: [RingValue], account: AccountSnapshot) -> [String: RingHue] {
        var poolIndex = 0
        var result: [String: RingHue] = [:]
        for ring in rings {
            let isNonTime = QuotaWindowOrder.poolWindowDurationSeconds(for: ring.window) == nil
            let poolKey = QuotaWindowOrder.poolComponents(for: ring.window)?.poolKey
                ?? account.quotas.first(where: { $0.window == ring.window })?.poolKey
            let poolBlocked = account.isQuotaUnavailable
                || (poolKey.map { account.isPoolQuotaUnavailable(for: $0) } ?? false)
            result[ring.window] = poolBlocked
                ? .unavailable : RingHue.hue(for: ring.window, poolIndex: poolIndex)
            if isNonTime { poolIndex += 1 }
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
                            ZStack(alignment: .leading) {
                                ForEach(Self.labelSamples(for: ring, in: columnSamples), id: \.self) { sample in
                                    Text(sample.uppercased())
                                        .font(.caption2.weight(.semibold))
                                }
                            }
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

    public static func labelSamples(for ring: RingValue, in samples: [RingValue]) -> [String] {
        let targetToken = QuotaWindowOrder.poolComponents(for: ring.window)?.windowToken ?? ring.window
        return Array(Set(
            (samples.filter {
                (QuotaWindowOrder.poolComponents(for: $0.window)?.windowToken ?? $0.window) == targetToken
            } + [ring]).map(\.label)
        )).sorted()
    }

    public static func resetSamples(for ring: RingValue, in samples: [RingValue]) -> [String] {
        let targetToken = QuotaWindowOrder.poolComponents(for: ring.window)?.windowToken ?? ring.window
        return Array(Set(
            (samples.filter {
                (QuotaWindowOrder.poolComponents(for: $0.window)?.windowToken ?? $0.window) == targetToken
            } + [ring]).compactMap(\.resetText)
        )).sorted()
    }
}
