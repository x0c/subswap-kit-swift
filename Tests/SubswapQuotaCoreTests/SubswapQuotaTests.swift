import Foundation
import Testing
@testable import SubswapQuotaCore
@testable import SubswapQuotaUI

@Suite("SubswapQuotaCore & SubswapQuotaUI")
struct SubswapQuotaTests {
    @Test("Decodes Antigravity multi-pool, reset_credits, manual_only, and Pi channel/endpoint/model")
    func decodesRichSnapshotJSON() throws {
        let json = """
        {
          "schema_version": 1,
          "generated_at": "2026-11-26T09:10:00Z",
          "daemon_running": true,
          "stale_after_ms": 300000,
          "auto_swap": { "enabled": true, "threshold": 0.99 },
          "warn_pct": 90.0,
          "exhausted_pct": 100.0,
          "provider_order": ["antigravity", "pi", "claude"],
          "accounts": [
            {
              "id": "agy-1",
              "provider": "antigravity",
              "provider_display_name": "Antigravity",
              "display_label": "user@example.com",
              "active": true,
              "billing": "subscription",
              "manual_only": false,
              "fetch_state": "ready",
              "cached_at": "2026-11-26T09:09:50Z",
              "quotas": [
                {
                  "provider": "antigravity",
                  "account_id": "agy-1",
                  "window": "gemini_5h",
                  "used": 20,
                  "limit": 100,
                  "reset_at": "2026-11-26T12:00:00Z",
                  "status": "ok"
                },
                {
                  "provider": "antigravity",
                  "account_id": "agy-1",
                  "window": "claude_7d",
                  "used": 100,
                  "limit": 100,
                  "reset_at": "2026-12-01T00:00:00Z",
                  "status": "exhausted"
                },
                {
                  "provider": "antigravity",
                  "account_id": "agy-1",
                  "window": "reset_credits",
                  "used": 3,
                  "limit": 0,
                  "status": "ok"
                }
              ],
              "future_field_ignored": true
            },
            {
              "id": "pi-123",
              "provider": "pi",
              "provider_display_name": "Pi",
              "display_label": "deepseek · custom",
              "active": true,
              "billing": "metered",
              "manual_only": true,
              "channel": "deepseek",
              "endpoint": "https://api.deepseek.com",
              "model": "deepseek-chat",
              "fetch_state": "ready",
              "cached_at": "2026-11-26T09:09:50Z",
              "quotas": []
            }
          ]
        }
        """

        let snapshot = try SnapshotCodec.decode(SubswapSnapshot.self, from: Data(json.utf8))
        #expect(snapshot.schemaVersion == 1)
        #expect(snapshot.daemonRunning)
        #expect(snapshot.visibleProviders == ["antigravity", "pi"])

        let agy = try #require(snapshot.accounts(for: "antigravity").first)
        let rings = snapshot.ringValues(for: agy)
        // `reset_credits` must not enter concentric rings.
        #expect(rings.map(\.window) == ["gemini_5h", "claude_7d"])
        // Gemini still has capacity while Claude is exhausted, so only the Claude pool is blocked.
        #expect(!agy.isQuotaUnavailable)
        #expect(!agy.isPoolQuotaUnavailable(for: "gemini"))
        #expect(agy.isPoolQuotaUnavailable(for: "claude"))
        #expect(agy.quotas.first(where: { $0.window == "reset_credits" })?.remainingDescription == "3")

        let pi = try #require(snapshot.accounts(for: "pi").first)
        #expect(pi.manualOnly)
        #expect(pi.channel == "deepseek")
        #expect(pi.endpoint == "https://api.deepseek.com")
        #expect(pi.model == "deepseek-chat")
    }

    @Test("Window ordering sorts durations ascending before non-time pools")
    func windowOrderingAndFreshness() {
        let windows = QuotaWindowOrder.unique(["claude_7d", "20d", "seven_day", "five_hour", "gemini_5h"])
        #expect(windows == ["five_hour", "seven_day", "20d", "claude_7d", "gemini_5h"])

        let now = Date(timeIntervalSinceReferenceDate: 750_000_000)
        let expiredQuota = QuotaSnapshot(
            provider: "claude",
            accountId: "a",
            window: "five_hour",
            used: 90,
            limit: 100,
            resetAt: now.addingTimeInterval(-5),
            status: "ok"
        )
        let account = AccountSnapshot(
            id: "a",
            provider: "claude",
            providerDisplayName: "Claude",
            displayLabel: "a@example.com",
            active: true,
            billing: "subscription",
            manualOnly: false,
            fetchState: "ready",
            cachedAt: now,
            quotas: [expiredQuota]
        )
        #expect(account.freshness(at: now, staleAfter: 300) == .resetDue)

        let snap = SubswapSnapshot(generatedAt: now, accounts: [account])
        let presented = snap.presentation(at: now)
        #expect(presented.accounts[0].quotas.isEmpty)
        #expect(presented.accounts[0].fetchState == "stale")
    }

    @Test("QuotaBoardInteraction cleanly distinguishes read-only from interactive")
    @MainActor
    func quotaBoardInteractionModes() {
        let readOnly = QuotaBoardInteraction.readOnly
        #expect(!readOnly.allowsSwap)
        #expect(readOnly.switchingKey == nil)
        #expect(readOnly.swapHandler == nil)

        let interactive = QuotaBoardInteraction.interactive(switchingKey: "claude/1") { _ in }
        #expect(interactive.allowsSwap)
        #expect(interactive.switchingKey == "claude/1")
        #expect(interactive.swapHandler != nil)

        let _ = SubswapQuotaPlaceholderView()
        #expect(SubswapQuotaPlaceholderView.placeholderSnapshot.hasData)
    }

    @Test("Multi-pool accounts split into <=3-ring pools with per-pool exhaustion and hues")
    func multiPoolSplittingAndPerPoolAvailability() throws {
        let now = Date(timeIntervalSinceReferenceDate: 750_000_000)
        var account = AccountSnapshot(
            id: "zxooxv@gmail.com",
            provider: "antigravity",
            providerDisplayName: "Antigravity / Gemini",
            displayLabel: "zxooxv@gmail.com",
            active: true,
            billing: "flat",
            manualOnly: false,
            fetchState: "ready",
            cachedAt: now,
            quotas: [
                QuotaSnapshot(provider: "antigravity", accountId: "zxooxv@gmail.com",
                              window: "gemini_5h", used: 15, limit: 100,
                              resetAt: now.addingTimeInterval(3_000), status: "ok",
                              note: "Gemini · Five Hour Limit Remaining"),
                QuotaSnapshot(provider: "antigravity", accountId: "zxooxv@gmail.com",
                              window: "gemini_7d", used: 87, limit: 100,
                              resetAt: now.addingTimeInterval(400_000), status: "ok",
                              note: "Gemini · Weekly Limit Remaining"),
                QuotaSnapshot(provider: "antigravity", accountId: "zxooxv@gmail.com",
                              window: "claude_5h", used: 100, limit: 100,
                              resetAt: now.addingTimeInterval(7_200), status: "exhausted",
                              note: "Claude/GPT · Five Hour Limit Remaining"),
                QuotaSnapshot(provider: "antigravity", accountId: "zxooxv@gmail.com",
                              window: "claude_7d", used: 50, limit: 100,
                              resetAt: now.addingTimeInterval(500_000), status: "ok",
                              note: "Claude/GPT · Weekly Limit Remaining"),
            ]
        )
        let snapshot = SubswapSnapshot(generatedAt: now, accounts: [account])
        #expect(!account.isQuotaUnavailable)
        #expect(!account.isPoolQuotaUnavailable(for: "gemini"))
        #expect(account.isPoolQuotaUnavailable(for: "claude"))

        let pools = snapshot.ringPools(for: account)
        #expect(pools.count == 2)
        #expect(pools[0].title == "Gemini")
        #expect(pools[0].rings.map(\.label) == ["Gemini 5H", "Gemini 7D"])
        #expect(!pools[0].isUnavailable)
        #expect(pools[1].title == "Claude/GPT")
        #expect(pools[1].rings.map(\.label) == ["Claude 5H", "Claude 7D"])
        #expect(pools[1].isUnavailable)

        let geminiHues = snapshot.ringHues(for: pools[0])
        #expect(geminiHues["gemini_5h"] == .short)
        #expect(geminiHues["gemini_7d"] == .week)

        let claudeHues = snapshot.ringHues(for: pools[1])
        #expect(claudeHues["claude_5h"] == .unavailable)
        #expect(claudeHues["claude_7d"] == .unavailable)

        let widgetPool = snapshot.widgetRingPool(for: account)
        #expect(widgetPool.id == "gemini")
        #expect(widgetPool.rings.count == 2)

        // When Gemini is also exhausted, the whole account becomes unavailable.
        account.quotas[0].used = 100
        account.quotas[0].status = "exhausted"
        #expect(account.isQuotaUnavailable)
        let allExhaustedSnapshot = SubswapSnapshot(generatedAt: now, accounts: [account])
        for pool in allExhaustedSnapshot.ringPools(for: account) {
            #expect(pool.isUnavailable)
        }
    }
}
