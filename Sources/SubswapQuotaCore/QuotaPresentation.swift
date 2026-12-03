import Foundation

/// 已知时间窗口从短到长；非时间池与无法解析的名字保留各自的原始顺序。
///
/// 排序键是**真实时长**而不是窗口名单：CLI 用 `<n>d|h|m|s` 表达非标准窗口
/// （例如厂商新增 20 天 → `20d`），这里解析后插到 7d 与 30d 之间，不会掉到末尾。
public enum QuotaWindowOrder {
    public static func sorted<Element>(_ values: [Element], window: (Element) -> String) -> [Element] {
        values.enumerated().sorted { lhs, rhs in
            let left = key(window(lhs.element)), right = key(window(rhs.element))
            return left == right ? lhs.offset < rhs.offset : left < right
        }.map(\.element)
    }

    public static func unique(_ windows: [String]) -> [String] {
        var seen = Set<String>()
        return sorted(windows.filter { seen.insert($0).inserted }, window: { $0 })
    }

    /// 窗口时长（秒）。非时间池与无法解析的名字返回 `nil`，由调用方排到最后。
    public static func durationSeconds(for window: String) -> UInt64? {
        switch window {
        case "five_hour": return 18_000
        case "seven_day": return 604_800
        case "month": return 2_592_000
        default: return parseDurationToken(window)
        }
    }

    /// 拆分带子池前缀的窗口名（如 `gemini_5h`、`claude_7d`、`gemini_five_hour`）。
    /// 普通单池窗口（如 `five_hour`、`seven_day`、`20d`）和无时长后缀的池名返回 `nil`。
    public static func poolComponents(for window: String) -> (poolKey: String, windowToken: String)? {
        guard durationSeconds(for: window) == nil else { return nil }
        for knownSuffix in ["five_hour", "seven_day", "month"] {
            let suffix = "_\(knownSuffix)"
            if window.hasSuffix(suffix) {
                let prefix = String(window.dropLast(suffix.count))
                if !prefix.isEmpty { return (prefix.lowercased(), knownSuffix) }
            }
        }
        guard let separator = window.lastIndex(of: "_") else { return nil }
        let prefix = String(window[..<separator])
        let token = String(window[window.index(after: separator)...])
        guard !prefix.isEmpty, durationSeconds(for: token) != nil else { return nil }
        return (prefix.lowercased(), token)
    }

    /// 供同池内排序与色相判断使用的窗口时长（秒），同时兼容单池窗口与 `<pool>_<duration>`。
    public static func poolWindowDurationSeconds(for window: String) -> UInt64? {
        if let direct = durationSeconds(for: window) { return direct }
        guard let components = poolComponents(for: window) else { return nil }
        return durationSeconds(for: components.windowToken)
    }

    /// 解析 CLI 的时长 token：`20d` / `3h` / `90m` / `45s`。
    private static func parseDurationToken(_ token: String) -> UInt64? {
        guard let unit = token.last,
              let value = UInt64(token.dropLast()),
              value > 0
        else { return nil }
        let multiplier: UInt64
        switch unit {
        case "d": multiplier = 86_400
        case "h": multiplier = 3_600
        case "m": multiplier = 60
        case "s": multiplier = 1
        default: return nil
        }
        let (seconds, overflow) = value.multipliedReportingOverflow(by: multiplier)
        return overflow ? nil : seconds
    }

    /// 时间窗口（0，按时长升序）排在非时间池（1，保留源序）之前。
    private static func key(_ window: String) -> (UInt8, UInt64) {
        if let seconds = durationSeconds(for: window) { return (0, seconds) }
        return (1, 0)
    }
}

public extension SubswapSnapshot {
    /// Prioritize useful active balances on finite widget surfaces, retaining all accounts.
    var widgetAccounts: [AccountSnapshot] {
        let ordered = visibleProviders.flatMap { accounts(for: $0) }
        let primaryID = mostConstrained?.account.compositeID
        func priority(_ account: AccountSnapshot) -> Int {
            if account.compositeID == primaryID { return 0 }
            if account.active && !account.quotas.isEmpty { return 1 }
            if !account.quotas.isEmpty { return 2 }
            return 3
        }
        return ordered.enumerated().sorted { lhs, rhs in
            let left = priority(lhs.element), right = priority(rhs.element)
            return left == right ? lhs.offset < rhs.offset : left < right
        }.map(\.element)
    }

    var widgetDestination: URL? {
        guard let provider = widgetAccounts.first?.provider else { return URL(string: "subswap://dashboard") }
        return URL(string: "subswap://provider/\(provider)")
    }

    /// 圆环小组件只放每个 Provider 正在使用的账号：按 `widgetAccounts` 的紧张程度取前 `limit` 个，
    /// 再按 Provider 固定顺序排列，数值变化时格子位置不跳。
    func widgetActiveAccounts(limit: Int) -> [AccountSnapshot] {
        var seenProviders = Set<String>()
        let chosen = widgetAccounts
            .filter { $0.active && seenProviders.insert($0.provider).inserted }
            .prefix(max(0, limit))
            .map(\.compositeID)
        return visibleProviders
            .flatMap { accounts(for: $0) }
            .filter { chosen.contains($0.compositeID) }
    }

    /// 汇总并按窗口时长排列账本列，不让缺少短窗口的账号改变整组顺序。
    func ledgerWindows(for accounts: [AccountSnapshot]) -> [String] {
        QuotaWindowOrder.unique(accounts.flatMap(\.quotas).map(\.window))
    }

    /// 小组件里的紧凑账号标识：邮箱取 @ 前的本地部分，API 账号取域名。
    /// 完整标识仍保留在无障碍标签与账号详情里。
    func compactLabel(for account: AccountSnapshot) -> String {
        let label = account.label
        if let separator = label.range(of: " · ") {
            return String(label[separator.upperBound...])
        }
        if let at = label.firstIndex(of: "@") {
            return String(label[..<at])
        }
        return label
    }

    /// 账号标识里的域名部分，用于大号小组件第二行的完整身份。
    func accountDomain(for account: AccountSnapshot) -> String? {
        guard let at = account.label.firstIndex(of: "@") else { return nil }
        let domain = account.label[account.label.index(after: at)...]
        return domain.isEmpty ? nil : String(domain)
    }

    /// 同一 Provider 的所有账号共用从短到长的窗口列，包括未上报的占位列。
    func quotaWindows(for provider: String) -> [String] {
        ledgerWindows(for: accounts.filter { $0.provider == provider })
    }

    func quotaWindowLabel(_ window: String, provider: String) -> String {
        accounts.lazy.filter { $0.provider == provider }.flatMap(\.quotas)
            .first { $0.window == window }?.shortWindow ?? window
    }
}

public extension AccountSnapshot {
    private static func isExhaustedQuota(_ quota: QuotaSnapshot) -> Bool {
        quota.remainingFraction != nil && (quota.status == "exhausted" || quota.used >= quota.limit)
    }

    /// 单个命名子池是否耗尽：同一子池内窗口叠加，任一已知窗口耗尽即阻断该池。
    func isPoolQuotaUnavailable(for poolKey: String) -> Bool {
        let normalized = poolKey.lowercased()
        let gating = quotas.filter { $0.window != "reset_credits" && $0.poolKey == normalized }
        return gating.contains(where: Self.isExhaustedQuota)
    }

    /// 只按已知额度判定整号耗尽；同步失败与自动换号的提前阈值不代表不可用。
    /// - Cursor 的各额度池并行（全部已知耗尽才不可用）；
    /// - 多命名子池（如 Antigravity 的 Gemini 与 Claude/GPT）按池内叠加、池间并行判定；
    /// - 单池 Provider（Claude / Codex 等）窗口叠加，任一已知窗口耗尽即阻断。
    var isQuotaUnavailable: Bool {
        let gating = quotas.filter { $0.window != "reset_credits" }
        guard !gating.isEmpty else { return false }
        if provider == "cursor" {
            return gating.allSatisfy(Self.isExhaustedQuota)
        }
        let grouped = Dictionary(grouping: gating) { $0.poolKey ?? "" }
        let namedPools = grouped.keys.filter { !$0.isEmpty }
        if namedPools.count >= 2 {
            return grouped.values.allSatisfy { pool in
                pool.contains(where: Self.isExhaustedQuota)
            }
        }
        return gating.contains(where: Self.isExhaustedQuota)
    }
}

public extension QuotaSnapshot {
    /// 命名子池键（如 `"gemini"` / `"claude"`）；单池或无子池分组返回 `nil`。
    var poolKey: String? {
        if window == "reset_credits" { return nil }
        if let components = QuotaWindowOrder.poolComponents(for: window) {
            return components.poolKey
        }
        if let name = notePoolName {
            return name.lowercased()
        }
        return nil
    }

    /// 命名子池展示名（优先取 `note` 中 `"<池名> · <说明>"` 的池名，否则按前缀首字母大写）。
    var poolDisplayName: String? {
        if window == "reset_credits" { return nil }
        if let name = notePoolName { return name }
        guard let key = QuotaWindowOrder.poolComponents(for: window)?.poolKey else { return nil }
        return key.capitalized
    }

    /// 去掉子池前缀后的窗口 token（例如 `gemini_5h` → `5h`，普通 `five_hour` 保持不变）。
    var poolWindowToken: String {
        QuotaWindowOrder.poolComponents(for: window)?.windowToken ?? window
    }

    /// 在子池行内使用的无前缀窗口标签（例如 `5h` / `7d`）。
    var poolShortWindow: String {
        Self.shortLabel(for: poolWindowToken)
    }

    private var notePoolName: String? {
        guard let raw = note?.trimmingCharacters(in: .whitespacesAndNewlines),
              let separator = raw.range(of: " · ")
        else { return nil }
        let group = raw[..<separator.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        return group.isEmpty ? nil : group
    }
    /// Unknown data is deliberately distinct from an exhausted balance.
    var remainingFraction: Double? {
        guard status != "unknown", window != "reset_credits", let usedFraction else { return nil }
        return 1 - usedFraction
    }

    var remainingDescription: String {
        if window == "reset_credits" { return used.formatted() }
        guard let remainingFraction else { return "—" }
        return "\(Int((remainingFraction * 100).rounded()))%"
    }

    func resetDescription(now: Date = .now) -> String {
        guard let resetAt else { return String(localized: "quota.no_reset", bundle: .module) }
        let interval = resetAt.timeIntervalSince(now)
        guard interval > 0 else { return String(localized: "quota.reset_due", bundle: .module) }
        if interval < 60 { return String(localized: "quota.reset_soon", bundle: .module) }
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = interval >= 86_400 ? [.day, .hour] : [.hour, .minute]
        formatter.unitsStyle = .abbreviated
        formatter.maximumUnitCount = 2
        formatter.zeroFormattingBehavior = .dropAll
        guard let duration = formatter.string(from: interval) else { return "—" }
        return "↻ \(duration)"
    }
}
