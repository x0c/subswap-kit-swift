import SubswapQuotaCore
import SwiftUI

/// Shared spacing keeps the account, its meters and its reset times together.
public enum DashboardSpacing {
    public static let tight: CGFloat = 4
    public static let item: CGFloat = 8
    public static let row: CGFloat = 12
    public static let page: CGFloat = 16
}

@MainActor
public struct AccountIdentity: View {
    public let account: AccountSnapshot

    public init(account: AccountSnapshot) {
        self.account = account
    }

    public var body: some View {
        HStack(spacing: DashboardSpacing.tight) {
            Text(account.label)
                .font(.subheadline.weight(account.active ? .semibold : .regular))
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .accessibilityElement(children: .combine)
        #if os(macOS)
        .help(account.label)
        #endif
    }
}

/// 计费账号保留计费说明；额度暂不可用只留中性占位，诊断不进入状态面。
@MainActor
public struct AccountQuotaStatus: View {
    public let account: AccountSnapshot

    public init(account: AccountSnapshot) {
        self.account = account
    }

    public var body: some View {
        Text(Self.label(for: account))
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    public nonisolated static func label(for account: AccountSnapshot) -> String {
        account.manualOnly ? String(localized: "quota.metered", bundle: .module) : "—"
    }
}

@MainActor
public struct ProviderHeading: View {
    public let snapshot: SubswapSnapshot
    public let provider: String

    public init(snapshot: SubswapSnapshot, provider: String) {
        self.snapshot = snapshot
        self.provider = provider
    }

    public var body: some View {
        HStack(spacing: DashboardSpacing.item) {
            Text(snapshot.displayName(for: provider))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .textCase(nil)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}
