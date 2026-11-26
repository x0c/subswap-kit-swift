import Foundation

public struct SubswapSnapshot: Codable, Sendable, Equatable {
    public var schemaVersion: Int
    public var generatedAt: Date
    public var daemonRunning: Bool
    public var staleAfterMs: Int
    public var autoSwap: AutoSwapStatus
    public var warnPct: Double
    public var exhaustedPct: Double
    public var providerOrder: [String]
    public var accounts: [AccountSnapshot]
    /// Mac-owned source authority stamping. Optional so payloads produced before
    /// the source store (legacy CLI output, old fixtures, relay envelopes sealed
    /// earlier) still decode. The store is the only writer of these fields.
    public var sourceHostID: String? = nil
    public var sourceRevision: Int64? = nil

    public init(
        schemaVersion: Int = 1,
        generatedAt: Date,
        daemonRunning: Bool = false,
        staleAfterMs: Int = 300_000,
        autoSwap: AutoSwapStatus = AutoSwapStatus(enabled: false, threshold: 0.99),
        warnPct: Double = 90,
        exhaustedPct: Double = 100,
        providerOrder: [String] = [],
        accounts: [AccountSnapshot],
        sourceHostID: String? = nil,
        sourceRevision: Int64? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.generatedAt = generatedAt
        self.daemonRunning = daemonRunning
        self.staleAfterMs = staleAfterMs
        self.autoSwap = autoSwap
        self.warnPct = warnPct
        self.exhaustedPct = exhaustedPct
        self.providerOrder = providerOrder
        self.accounts = accounts
        self.sourceHostID = sourceHostID
        self.sourceRevision = sourceRevision
    }

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case generatedAt = "generated_at"
        case daemonRunning = "daemon_running"
        case staleAfterMs = "stale_after_ms"
        case autoSwap = "auto_swap"
        case warnPct = "warn_pct"
        case exhaustedPct = "exhausted_pct"
        case providerOrder = "provider_order"
        case accounts
        case sourceHostID = "source_host_id"
        case sourceRevision = "source_revision"
    }

    public static let empty = SubswapSnapshot(
        schemaVersion: 1,
        generatedAt: .distantPast,
        daemonRunning: false,
        staleAfterMs: 300_000,
        autoSwap: AutoSwapStatus(enabled: false, threshold: 0.99),
        warnPct: 90,
        exhaustedPct: 100,
        providerOrder: [],
        accounts: []
    )

    public var hasData: Bool { !accounts.isEmpty }

    public var staleAfter: TimeInterval { TimeInterval(staleAfterMs) / 1000 }

    public func isStale(now: Date = .now) -> Bool {
        now.timeIntervalSince(generatedAt) >= staleAfter
    }

    public var activeAccounts: [AccountSnapshot] {
        accounts.filter(\.active)
    }

    public var visibleProviders: [String] {
        var seen = Set<String>()
        var ordered: [String] = []
        for provider in providerOrder + accounts.map(\.provider) {
            guard seen.insert(provider).inserted else { continue }
            guard accounts.contains(where: { $0.provider == provider }) else { continue }
            ordered.append(provider)
        }
        return ordered
    }

    /// 展示副本统一窗口顺序；原始快照及额度值保持不变。
    public func accounts(for provider: String) -> [AccountSnapshot] {
        accounts
            .filter { $0.provider == provider }
            .sorted { lhs, rhs in
                if lhs.active != rhs.active { return lhs.active }
                return lhs.displayLabel.localizedStandardCompare(rhs.displayLabel) == .orderedAscending
            }
            .map { account in
                var ordered = account
                ordered.quotas = QuotaWindowOrder.sorted(account.quotas, window: \.window)
                return ordered
            }
    }

    public func activeAccount(for provider: String) -> AccountSnapshot? {
        accounts.first { $0.provider == provider && $0.active }
    }

    /// 界面只使用单个产品名；CLI 的 "Claude / Anthropic" 这类双名只作数据保留。
    public func displayName(for provider: String) -> String {
        ProviderStyle.fallbackName(for: provider)
    }

    public var mostConstrained: (account: AccountSnapshot, quota: QuotaSnapshot, percent: Int)? {
        var best: (AccountSnapshot, QuotaSnapshot, Int)?
        for account in accounts where account.active {
            for quota in account.quotas {
                guard quota.remainingFraction != nil, let percent = quota.usedPercent else { continue }
                if let previous = best, previous.2 >= percent { continue }
                best = (account, quota, percent)
            }
        }
        return best.map { (account: $0.0, quota: $0.1, percent: $0.2) }
    }

    /// Same-host recency: does `candidate` carry newer accepted content than
    /// `current`? Pure consumer ordering shared by every reader.
    public func superseded(by candidate: SubswapSnapshot) -> Bool {
        if let mine = sourceHostID, let theirs = candidate.sourceHostID,
           !mine.isEmpty, !theirs.isEmpty,
           mine.compare(theirs, options: .caseInsensitive) != .orderedSame {
            return false
        }
        switch (candidate.sourceRevision, sourceRevision) {
        case let (incoming?, existing?):
            return incoming > existing
        case (_?, nil):
            return true
        case (nil, _?):
            return false
        case (nil, nil):
            return candidate.generatedAt > generatedAt
        }
    }

    /// Per-account freshness keyed by `compositeID`. Duplicate rows keep the
    /// first state instead of trapping on duplicate dictionary keys.
    public func freshnessMap(at now: Date = .now) -> [String: AccountFreshness] {
        Dictionary(
            accounts.map { ($0.compositeID, $0.freshness(at: now, staleAfter: staleAfter)) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    /// Presentation copy for views: identical observation values, but windows
    /// whose reset already passed are suppressed, and accounts whose derived
    /// freshness is not ready are marked stale.
    public func presentation(at now: Date = .now) -> SubswapSnapshot {
        var copy = self
        copy.accounts = accounts.map { account in
            var mutated = account
            let freshness = account.freshness(at: now, staleAfter: staleAfter)
            mutated.quotas = account.quotas.filter { !$0.isResetDue(at: now) }
            if freshness != .ready, mutated.fetchState != "failed" {
                mutated.fetchState = "stale"
            }
            return mutated
        }
        return copy
    }
}

public struct AutoSwapStatus: Codable, Sendable, Equatable, Hashable {
    public var enabled: Bool
    public var threshold: Double

    public init(enabled: Bool, threshold: Double) {
        self.enabled = enabled
        self.threshold = threshold
    }
}

public struct AccountSnapshot: Codable, Identifiable, Sendable, Hashable {
    public var id: String
    public var provider: String
    public var providerDisplayName: String
    public var displayLabel: String
    public var active: Bool
    public var billing: String
    public var manualOnly: Bool
    public var channel: String? = nil
    public var endpoint: String? = nil
    public var model: String? = nil
    public var fetchState: String
    public var error: String?
    public var cachedAt: Date?
    public var quotas: [QuotaSnapshot]

    public init(
        id: String,
        provider: String,
        providerDisplayName: String,
        displayLabel: String,
        active: Bool,
        billing: String,
        manualOnly: Bool,
        channel: String? = nil,
        endpoint: String? = nil,
        model: String? = nil,
        fetchState: String,
        error: String? = nil,
        cachedAt: Date? = nil,
        quotas: [QuotaSnapshot]
    ) {
        self.id = id
        self.provider = provider
        self.providerDisplayName = providerDisplayName
        self.displayLabel = displayLabel
        self.active = active
        self.billing = billing
        self.manualOnly = manualOnly
        self.channel = channel
        self.endpoint = endpoint
        self.model = model
        self.fetchState = fetchState
        self.error = error
        self.cachedAt = cachedAt
        self.quotas = quotas
    }

    enum CodingKeys: String, CodingKey {
        case id
        case provider
        case providerDisplayName = "provider_display_name"
        case displayLabel = "display_label"
        case active
        case billing
        case manualOnly = "manual_only"
        case channel
        case endpoint
        case model
        case fetchState = "fetch_state"
        case error
        case cachedAt = "cached_at"
        case quotas
    }

    public var compositeID: String { "\(provider)/\(id)" }
    public var label: String { displayLabel.isEmpty ? id : displayLabel }

    public var billingLabel: String {
        switch billing {
        case "metered": return "Metered"
        case "unlimited": return "Unlimited"
        default: return "Subscription"
        }
    }

    public var needsAttention: Bool {
        fetchState == "failed" || error != nil
    }

    public var isStale: Bool { fetchState == "stale" }

    public var primaryQuota: QuotaSnapshot? {
        quotas.max { ($0.usedPercent ?? 0) < ($1.usedPercent ?? 0) }
    }
}

public struct QuotaSnapshot: Codable, Identifiable, Sendable, Hashable {
    public var provider: String
    public var accountId: String
    public var window: String
    public var used: Int64
    public var limit: Int64
    public var resetAt: Date?
    public var status: String
    public var note: String?

    public init(
        provider: String,
        accountId: String,
        window: String,
        used: Int64,
        limit: Int64,
        resetAt: Date? = nil,
        status: String,
        note: String? = nil
    ) {
        self.provider = provider
        self.accountId = accountId
        self.window = window
        self.used = used
        self.limit = limit
        self.resetAt = resetAt
        self.status = status
        self.note = note
    }

    enum CodingKeys: String, CodingKey {
        case provider
        case accountId = "account_id"
        case window
        case used
        case limit
        case resetAt = "reset_at"
        case status
        case note
    }

    public var id: String { "\(provider)/\(accountId)/\(window)" }

    public var usedFraction: Double? {
        guard limit > 0 else { return nil }
        return min(max(Double(used) / Double(limit), 0), 1)
    }

    public var usedPercent: Int? {
        usedFraction.map { Int(($0 * 100).rounded()) }
    }

    public var remainingPercent: Int? {
        remainingFraction.map { Int(($0 * 100).rounded()) }
    }

    public var shortWindow: String { Self.shortLabel(for: window) }

    /// 列头与额度单元共用同一份窗口缩写，避免同一窗口出现两种写法。
    /// 时长 token（如 `20d`）本身就是标签，未知名字退回可读化文本。
    public static func shortLabel(for window: String) -> String {
        switch window {
        case "five_hour": return "5h"
        case "seven_day": return "7d"
        case "month": return "30d"
        case "first_party_models": return "1st"
        case "api": return "API"
        case "credits": return "Credits"
        case "reset_credits": return "Resets"
        default:
            if QuotaWindowOrder.durationSeconds(for: window) != nil { return window }
            return window.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    public var isExhausted: Bool {
        status == "exhausted" || (usedPercent ?? 0) >= 100
    }

    public var isUnknown: Bool { status == "unknown" || usedPercent == nil }

    /// An expired window is due for re-observation, never replenished: the
    /// observation before the reset says nothing about the new window.
    public func isResetDue(at now: Date = .now) -> Bool {
        guard let resetAt else { return false }
        return now >= resetAt
    }
}

/// Per-account data freshness derived from the original observation times.
/// A passed reset only marks data reset-due; it never proves replenishment.
public enum AccountFreshness: String, Sendable, Equatable {
    case ready
    case stale
    case resetDue
}

public extension AccountSnapshot {
    /// Readiness from `cachedAt` and the original `resetAt` values.
    /// Precedence: any expired window beats age, and unknown age is stale.
    func freshness(at now: Date = .now, staleAfter: TimeInterval) -> AccountFreshness {
        if quotas.contains(where: { $0.isResetDue(at: now) }) { return .resetDue }
        guard let cachedAt else { return .stale }
        return now.timeIntervalSince(cachedAt) >= staleAfter ? .stale : .ready
    }
}
