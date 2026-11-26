import SubswapQuotaCore
import SwiftUI

public enum QuotaBoardInteraction: Sendable {
    case readOnly
    case interactive(switchingKey: String?, onSwap: @MainActor @Sendable (AccountSnapshot) -> Void)

    public var allowsSwap: Bool {
        switch self {
        case .readOnly:
            return false
        case .interactive:
            return true
        }
    }

    public var switchingKey: String? {
        switch self {
        case .readOnly:
            return nil
        case let .interactive(switchingKey, _):
            return switchingKey
        }
    }

    public var swapHandler: (@MainActor @Sendable (AccountSnapshot) -> Void)? {
        switch self {
        case .readOnly:
            return nil
        case let .interactive(_, onSwap):
            return onSwap
        }
    }
}

/// Responsive provider card grid/stack without its own `ScrollView`, allowing parents
/// to attach `.refreshable` or surrounding sections cleanly.
@MainActor
public struct SubswapQuotaGrid: View {
    public let snapshot: SubswapSnapshot
    public var ringSize: CGFloat = 64
    public var interaction: QuotaBoardInteraction = .readOnly

    public init(
        snapshot: SubswapSnapshot,
        ringSize: CGFloat = 64,
        interaction: QuotaBoardInteraction = .readOnly
    ) {
        self.snapshot = snapshot
        self.ringSize = ringSize
        self.interaction = interaction
    }

    public var body: some View {
        #if os(macOS)
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: RingRowMetrics.maxCardWidth), spacing: 14, alignment: .top)],
            alignment: .leading,
            spacing: 14
        ) {
            cards
        }
        #else
        LazyVStack(alignment: .leading, spacing: DashboardSpacing.page) {
            cards
        }
        #endif
    }

    @ViewBuilder
    private var cards: some View {
        ForEach(snapshot.visibleProviders, id: \.self) { provider in
            RingProviderCard(
                snapshot: snapshot,
                provider: provider,
                ringSize: ringSize,
                swapping: interaction.switchingKey,
                allowsSwap: interaction.allowsSwap,
                swap: interaction.swapHandler
            )
        }
    }
}

/// Full scrollable quota board shared between standalone Subswap and read-only hosts (e.g. Corral).
@MainActor
public struct SubswapQuotaBoardView: View {
    public let snapshot: SubswapSnapshot
    public var ringSize: CGFloat = 64
    public var interaction: QuotaBoardInteraction = .readOnly

    public init(
        snapshot: SubswapSnapshot,
        ringSize: CGFloat = 64,
        interaction: QuotaBoardInteraction = .readOnly
    ) {
        self.snapshot = snapshot
        self.ringSize = ringSize
        self.interaction = interaction
    }

    public var body: some View {
        ScrollView {
            SubswapQuotaGrid(snapshot: snapshot, ringSize: ringSize, interaction: interaction)
                .padding(DashboardSpacing.page)
        }
        .background(RingSurface.page)
    }
}

/// Cold-start placeholder skeleton matching the concentric ring card geometry without blocking spinners.
@MainActor
public struct SubswapQuotaPlaceholderView: View {
    public var ringSize: CGFloat = 64

    public init(ringSize: CGFloat = 64) {
        self.ringSize = ringSize
    }

    public var body: some View {
        SubswapQuotaBoardView(
            snapshot: Self.placeholderSnapshot,
            ringSize: ringSize,
            interaction: .readOnly
        )
        .redacted(reason: .placeholder)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    public static let placeholderSnapshot: SubswapSnapshot = {
        let now = Date(timeIntervalSinceReferenceDate: 750_000_000)
        return SubswapSnapshot(
            generatedAt: now,
            providerOrder: ["claude", "codex"],
            accounts: [
                AccountSnapshot(
                    id: "placeholder-claude-1",
                    provider: "claude",
                    providerDisplayName: "Claude",
                    displayLabel: "account@example.com",
                    active: true,
                    billing: "subscription",
                    manualOnly: false,
                    fetchState: "ready",
                    cachedAt: now,
                    quotas: [
                        QuotaSnapshot(
                            provider: "claude",
                            accountId: "placeholder-claude-1",
                            window: "five_hour",
                            used: 24,
                            limit: 100,
                            resetAt: now.addingTimeInterval(3600),
                            status: "ok"
                        ),
                        QuotaSnapshot(
                            provider: "claude",
                            accountId: "placeholder-claude-1",
                            window: "seven_day",
                            used: 38,
                            limit: 100,
                            resetAt: now.addingTimeInterval(86_400 * 4),
                            status: "ok"
                        ),
                    ]
                ),
                AccountSnapshot(
                    id: "placeholder-codex-1",
                    provider: "codex",
                    providerDisplayName: "Codex",
                    displayLabel: "workspace@example.com",
                    active: true,
                    billing: "subscription",
                    manualOnly: false,
                    fetchState: "ready",
                    cachedAt: now,
                    quotas: [
                        QuotaSnapshot(
                            provider: "codex",
                            accountId: "placeholder-codex-1",
                            window: "five_hour",
                            used: 15,
                            limit: 100,
                            resetAt: now.addingTimeInterval(7200),
                            status: "ok"
                        ),
                    ]
                ),
            ]
        )
    }()
}
