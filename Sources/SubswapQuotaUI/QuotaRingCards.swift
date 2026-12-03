import SubswapQuotaCore
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// 圆环版 Provider 卡片：独立 Mac/iOS 应用与只读宿主界面共用。
@MainActor
public struct RingProviderCard: View {
    public let snapshot: SubswapSnapshot
    public let provider: String
    public var ringSize: CGFloat = 64
    public var valueFont: Font = .system(.title3, design: .rounded).weight(.semibold)
    /// 正在切换的账号 `compositeID`；切换期间其他行禁用。
    public var swapping: String? = nil
    /// 为 `nil` 或 `allowsSwap == false` 时整卡只读。
    public var allowsSwap = true
    public var swap: (@MainActor @Sendable (AccountSnapshot) -> Void)? = nil

    @Namespace private var selection

    public init(
        snapshot: SubswapSnapshot,
        provider: String,
        ringSize: CGFloat = 64,
        valueFont: Font = .system(.title3, design: .rounded).weight(.semibold),
        swapping: String? = nil,
        allowsSwap: Bool = true,
        swap: (@MainActor @Sendable (AccountSnapshot) -> Void)? = nil
    ) {
        self.snapshot = snapshot
        self.provider = provider
        self.ringSize = ringSize
        self.valueFont = valueFont
        self.swapping = swapping
        self.allowsSwap = allowsSwap
        self.swap = swap
    }

    public var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            let presented = snapshot.presentation(at: timeline.date)
            let accounts = Self.stableOrder(presented.accounts(for: provider))
            let isMultiPool = accounts.contains { presented.ringPools(for: $0).count > 1 }
            VStack(alignment: .leading, spacing: RingRowMetrics.headingGap) {
                ProviderHeading(snapshot: snapshot, provider: provider)
                    .padding(.leading, RingRowMetrics.groupInset + RingRowMetrics.padding)
                VStack(alignment: .leading, spacing: RingRowMetrics.rowGap) {
                    ForEach(accounts, id: \.compositeID) { account in
                        RingAccountRow(
                            snapshot: presented,
                            account: account,
                            ringSize: ringSize,
                            valueFont: valueFont,
                            selection: selection,
                            isSwapping: swapping == account.compositeID,
                            swap: rowSwap(for: account)
                        )
                        .disabled(swapping != nil && swapping != account.compositeID)
                    }
                }
                .animation(.snappy, value: accounts.first(where: \.active)?.compositeID)
                .padding(RingRowMetrics.groupInset)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .background(
                    RingRowMetrics.groupShape(ringSize: ringSize, multiPool: isMultiPool).fill(RingSurface.card)
                )
            }
        }
        #if os(macOS)
        .frame(minWidth: RingRowMetrics.maxCardWidth, maxWidth: RingRowMetrics.maxCardWidth, alignment: .leading)
        #endif
    }

    /// 按名称固定顺序：切换只移动选中底色，行本身不跳位。
    public nonisolated static func stableOrder(_ accounts: [AccountSnapshot]) -> [AccountSnapshot] {
        accounts.sorted { lhs, rhs in
            let order = lhs.label.localizedStandardCompare(rhs.label)
            return order == .orderedSame ? lhs.compositeID < rhs.compositeID : order == .orderedAscending
        }
    }

    private func rowSwap(for account: AccountSnapshot) -> (@MainActor () -> Void)? {
        guard let swap, allowsSwap, !account.active else { return nil }
        return { swap(account) }
    }
}

public enum RingRowMetrics {
    public static let padding: CGFloat = 8
    public static let rowGap: CGFloat = 4
    public static let groupInset: CGFloat = 6
    public static let headingGap: CGFloat = 6
    public static let maxCardWidth: CGFloat = 400
    public static let identityWidth: CGFloat = 200
    public static let wideColumnWidth: CGFloat = 84

    public static let multiPoolCornerRadius: CGFloat = 22

    public static func rowShape(ringSize: CGFloat, multiPool: Bool = false) -> RoundedRectangle {
        RoundedRectangle(
            cornerRadius: multiPool ? multiPoolCornerRadius : ringSize / 2 + padding,
            style: .continuous
        )
    }

    public static func groupShape(ringSize: CGFloat, multiPool: Bool = false) -> RoundedRectangle {
        RoundedRectangle(
            cornerRadius: (multiPool ? multiPoolCornerRadius : ringSize / 2 + padding) + groupInset,
            style: .continuous
        )
    }
}

public enum RingSurface {
    #if os(macOS)
    public static let page = Color(nsColor: NSColor(name: nil) { appearance in
        isDark(appearance)
            ? .windowBackgroundColor
            : NSColor.windowBackgroundColor.blended(withFraction: 0.055, of: .black) ?? .windowBackgroundColor
    })
    public static let card = Color(nsColor: NSColor(name: nil) { appearance in
        isDark(appearance)
            ? NSColor.windowBackgroundColor.blended(withFraction: 0.08, of: .white) ?? .controlBackgroundColor
            : .controlBackgroundColor
    })
    public static let selection = Color(nsColor: .unemphasizedSelectedContentBackgroundColor).opacity(0.8)
    public static let hover = Color(nsColor: .unemphasizedSelectedContentBackgroundColor).opacity(0.35)

    private static func isDark(_ appearance: NSAppearance) -> Bool {
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }
    #else
    public static let page = Color(uiColor: .systemGroupedBackground)
    public static let card = Color(uiColor: .secondarySystemGroupedBackground)
    public static let selection = Color(uiColor: .systemGray5)
    public static let hover = Color(uiColor: .systemGray6)
    #endif
}

@MainActor
public struct RingAccountRow: View {
    public let snapshot: SubswapSnapshot
    public let account: AccountSnapshot
    public let ringSize: CGFloat
    public var valueFont: Font = .system(.title3, design: .rounded).weight(.semibold)
    public let selection: Namespace.ID
    public var isSwapping = false
    /// 非 `nil` 时整行是切换按钮；只读模式传 `nil`。
    public let swap: (@MainActor () -> Void)?

    @State private var hovering = false

    public init(
        snapshot: SubswapSnapshot,
        account: AccountSnapshot,
        ringSize: CGFloat,
        valueFont: Font = .system(.title3, design: .rounded).weight(.semibold),
        selection: Namespace.ID,
        isSwapping: Bool = false,
        swap: (@MainActor () -> Void)?
    ) {
        self.snapshot = snapshot
        self.account = account
        self.ringSize = ringSize
        self.valueFont = valueFont
        self.selection = selection
        self.isSwapping = isSwapping
        self.swap = swap
    }

    public var body: some View {
        let pools = snapshot.ringPools(for: account)
        let isMultiPool = pools.count > 1 && !Self.shouldShowQuotaStatus(for: account)
        let shape = RingRowMetrics.rowShape(ringSize: ringSize, multiPool: isMultiPool)
        Group {
            if let swap {
                Button(action: swap) { content(shape, pools: pools, isMultiPool: isMultiPool) }
                    .buttonStyle(.plain)
                    .accessibilityHint(Text("provider.switch", bundle: .module))
                    .contextMenu {
                        Button {
                            swap()
                        } label: {
                            Text("provider.switch", bundle: .module)
                        }
                    }
            } else {
                content(shape, pools: pools, isMultiPool: isMultiPool)
            }
        }
        .focusEffectDisabled()
        #if os(macOS)
        .onHover { hovering = $0 }
        #endif
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(account.active ? .isSelected : [])
    }

    private var identity: some View {
        AccountIdentity(account: account)
    }

    /// Manual-only limits switching eligibility; it does not erase reported quota values.
    public nonisolated static func shouldShowQuotaStatus(for account: AccountSnapshot) -> Bool {
        account.quotas.isEmpty
    }

    @ViewBuilder
    private func quota(_ rings: [RingValue], _ hues: [String: RingHue], minColumnWidth: CGFloat) -> some View {
        if Self.shouldShowQuotaStatus(for: account) {
            ZStack(alignment: .topLeading) {
                #if os(macOS)
                compactQuota(rings, hues)
                    .hidden()
                    .accessibilityHidden(true)
                #endif
                AccountQuotaStatus(account: account)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            #if os(macOS)
            compactQuota(rings, hues)
            #else
            RingWindowColumns(rings: rings, hues: hues, valueFont: valueFont, minColumnWidth: minColumnWidth)
            #endif
        }
    }

    #if os(macOS)
    private func compactQuota(_ rings: [RingValue], _ hues: [String: RingHue]) -> some View {
        let samples = snapshot.accounts(for: account.provider).flatMap { snapshot.ringValues(for: $0) }
        return RingWindowColumns(rings: rings, hues: hues, valueFont: valueFont, columnSamples: samples)
            .fixedSize(horizontal: true, vertical: false)
    }
    #endif

    private func content(_ shape: RoundedRectangle, pools: [RingPool], isMultiPool: Bool) -> some View {
        Group {
            if isMultiPool {
                multiPoolContent(pools)
            } else {
                singlePoolContent()
            }
        }
        .contentShape(shape)
        .background {
            if account.active {
                shape.fill(RingSurface.selection)
                    .matchedGeometryEffect(id: "selection", in: selection)
            } else if hovering && swap != nil {
                shape.fill(RingSurface.hover)
            }
        }
    }

    private func singlePoolContent() -> some View {
        let rings = snapshot.ringValues(for: account)
        let hues = snapshot.ringHues(for: rings, account: account)
        return HStack(alignment: .center, spacing: 14) {
            QuotaRingsView(rings: rings, hues: hues)
                .frame(width: ringSize, height: ringSize)
            #if os(macOS)
            VStack(alignment: .leading, spacing: 6) {
                identity
                quota(rings, hues, minColumnWidth: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            #else
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 16) {
                    identity
                        .frame(width: RingRowMetrics.identityWidth, alignment: .leading)
                    quota(rings, hues, minColumnWidth: RingRowMetrics.wideColumnWidth)
                }
                VStack(alignment: .leading, spacing: 6) {
                    identity
                    quota(rings, hues, minColumnWidth: 0)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            #endif
            if isSwapping {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel(Text("provider.switching", bundle: .module))
            }
        }
        .padding(RingRowMetrics.padding)
        .frame(minHeight: ringSize + RingRowMetrics.padding * 2)
    }

    private func multiPoolContent(_ pools: [RingPool]) -> some View {
        let poolRingSize: CGFloat = ringSize <= 48 ? 38 : 44
        let poolTitles = pools.compactMap(\.title)
        let samples = snapshot.accounts(for: account.provider)
            .flatMap { snapshot.ringPools(for: $0) }
            .flatMap(\.rings)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                identity
                Spacer(minLength: 0)
                if isSwapping {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel(Text("provider.switching", bundle: .module))
                }
            }
            .padding(.horizontal, 2)

            VStack(alignment: .leading, spacing: 10) {
                ForEach(pools) { pool in
                    let poolHues = snapshot.ringHues(for: pool)
                    HStack(alignment: .center, spacing: 12) {
                        QuotaRingsView(rings: pool.rings, hues: poolHues, lineWidthRatio: 0.14)
                            .frame(width: poolRingSize, height: poolRingSize)
                        if let title = pool.title {
                            ZStack(alignment: .leading) {
                                ForEach(poolTitles, id: \.self) { sample in
                                    Text(sample)
                                        .font(.caption.weight(.semibold))
                                        .hidden()
                                        .accessibilityHidden(true)
                                }
                                Text(title)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(pool.isUnavailable ? .tertiary : .secondary)
                            }
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                        }
                        #if os(macOS)
                        RingWindowColumns(rings: pool.rings, hues: poolHues, valueFont: valueFont, columnSamples: samples)
                            .fixedSize(horizontal: true, vertical: false)
                        #else
                        RingWindowColumns(rings: pool.rings, hues: poolHues, valueFont: valueFont, columnSamples: samples)
                        #endif
                        Spacer(minLength: 0)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
