import SwiftUI

public struct ProviderStyle: Sendable, Equatable {
    public let symbol: String
    public let tint: Color

    public init(symbol: String, tint: Color) {
        self.symbol = symbol
        self.tint = tint
    }

    public static func style(for provider: String) -> ProviderStyle {
        switch provider {
        case "claude": return ProviderStyle(symbol: "sparkles", tint: .orange)
        case "codex": return ProviderStyle(symbol: "chevron.left.forwardslash.chevron.right", tint: .teal)
        case "cursor": return ProviderStyle(symbol: "cursorarrow.rays", tint: .blue)
        case "kimi": return ProviderStyle(symbol: "moon.stars.fill", tint: .purple)
        case "opencode": return ProviderStyle(symbol: "terminal.fill", tint: .green)
        case "opencode-api-key": return ProviderStyle(symbol: "key.horizontal.fill", tint: .mint)
        case "commandcode": return ProviderStyle(symbol: "command", tint: .indigo)
        default: return ProviderStyle(symbol: "bolt.horizontal.fill", tint: .secondary)
        }
    }

    public static func fallbackName(for provider: String) -> String {
        switch provider {
        case "claude": return "Claude"
        case "codex": return "Codex"
        case "cursor": return "Cursor"
        case "kimi": return "Kimi"
        case "opencode": return "OpenCode"
        case "opencode-api-key": return "OpenCode API"
        case "commandcode": return "Command Code"
        default: return provider.replacingOccurrences(of: "-", with: " ").capitalized
        }
    }
}

public enum QuotaPalette {
    public static func capacityColor(quota: QuotaSnapshot, snapshot: SubswapSnapshot, scheme: ColorScheme) -> Color {
        guard let used = quota.usedPercent, !quota.isUnknown else { return .secondary }
        if Double(used) >= snapshot.exhaustedPct {
            return scheme == .dark ? .red : Color(red: 0.73, green: 0.16, blue: 0.17)
        }
        if Double(used) >= snapshot.warnPct {
            return scheme == .dark ? .orange : Color(red: 0.66, green: 0.32, blue: 0.04)
        }
        return scheme == .dark
            ? Color(red: 0.36, green: 0.82, blue: 0.64)
            : Color(red: 0.06, green: 0.48, blue: 0.34)
    }

    public static func color(percent: Int?, warn: Double, exhausted: Double) -> Color {
        guard let percent else { return .secondary }
        if Double(percent) >= exhausted { return .red }
        if Double(percent) >= warn { return .orange }
        return .green
    }
}
