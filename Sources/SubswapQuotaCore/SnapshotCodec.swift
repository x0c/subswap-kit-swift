import Foundation

public enum SnapshotCodec {
    public static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        try decoder().decode(type, from: data)
    }

    public static func encode<T: Encodable>(_ value: T) throws -> Data {
        try encoder().encode(value)
    }

    public static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            let optionSets: [ISO8601DateFormatter.Options] = [
                [.withInternetDateTime, .withFractionalSeconds],
                [.withInternetDateTime],
            ]
            for options in optionSets {
                let formatter = ISO8601DateFormatter()
                formatter.formatOptions = options
                if let date = formatter.date(from: text) { return date }
            }
            throw DecodingError.dataCorruptedError(
                in: try decoder.singleValueContainer(),
                debugDescription: "Invalid ISO-8601 date: \(text)"
            )
        }
        return decoder
    }

    public static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }
}

/// Additive source identity for an accepted snapshot.
public struct SnapshotSourceVersion: Sendable, Equatable, Hashable {
    public var hostID: String?
    public var revision: Int64?

    public static let unversioned = SnapshotSourceVersion(hostID: nil, revision: nil)

    public var isVersioned: Bool {
        if let revision { return revision > 0 }
        return false
    }

    public init(hostID: String?, revision: Int64?) {
        if let hostID {
            let trimmed = hostID.trimmingCharacters(in: .whitespacesAndNewlines)
            self.hostID = trimmed.isEmpty ? nil : trimmed
        } else {
            self.hostID = nil
        }
        self.revision = revision
    }

    public init(snapshot: SubswapSnapshot, fallback: SnapshotSourceVersion = .unversioned) {
        self.hostID = snapshot.sourceHostID ?? fallback.hostID
        if let trimmed = self.hostID?.trimmingCharacters(in: .whitespacesAndNewlines),
           trimmed.isEmpty {
            self.hostID = nil
        }
        self.revision = snapshot.sourceRevision ?? fallback.revision
    }

    public func matchesHost(_ other: SnapshotSourceVersion) -> Bool {
        guard let lhs = hostID?.trimmingCharacters(in: .whitespacesAndNewlines),
              !lhs.isEmpty,
              let rhs = other.hostID?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rhs.isEmpty
        else { return true }
        return lhs.caseInsensitiveCompare(rhs) == .orderedSame
    }
}

public enum SnapshotSourceValidationError: Error, Equatable, Sendable {
    case invalidRevision
    case conflictingEnvelope
    case conflictingSnapshot
}

public enum SnapshotSourceCodec {
    private struct Wire: Decodable {
        var sourceHostID: String?
        var sourceRevision: Int64?

        enum CodingKeys: String, CodingKey {
            case sourceHostID = "source_host_id"
            case sourceRevision = "source_revision"
        }
    }

    public static func decode(from data: Data) -> SnapshotSourceVersion {
        guard let wire = try? SnapshotCodec.decode(Wire.self, from: data) else {
            return .unversioned
        }
        let host = wire.sourceHostID.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
        let revision = wire.sourceRevision.flatMap { $0 > 0 ? $0 : nil }
        return SnapshotSourceVersion(hostID: host, revision: revision)
    }

    public static func rawRevision(from data: Data) -> Int64? {
        guard let wire = try? SnapshotCodec.decode(Wire.self, from: data) else {
            return nil
        }
        return wire.sourceRevision
    }

    public static func validatedRevision(_ revision: Int64?) throws -> Int64? {
        guard let revision else { return nil }
        guard revision > 0 else { throw SnapshotSourceValidationError.invalidRevision }
        return revision
    }

    public static func relaySource(snapshotWire: SnapshotSourceVersion, envelopeHostID: String?, envelopeRevision: Int64?) throws -> SnapshotSourceVersion {
        if let envelopeRevision {
            guard envelopeRevision > 0 else { throw SnapshotSourceValidationError.invalidRevision }
        }
        if let wireRevision = snapshotWire.revision {
            guard wireRevision > 0 else { throw SnapshotSourceValidationError.invalidRevision }
            if let envelopeRevision, wireRevision != envelopeRevision {
                throw SnapshotSourceValidationError.conflictingEnvelope
            }
            if let wireHost = snapshotWire.hostID?.trimmingCharacters(in: .whitespacesAndNewlines),
               !wireHost.isEmpty,
               let envelopeHost = envelopeHostID?.trimmingCharacters(in: .whitespacesAndNewlines),
               !envelopeHost.isEmpty,
               wireHost.caseInsensitiveCompare(envelopeHost) != .orderedSame {
                throw SnapshotSourceValidationError.conflictingEnvelope
            }
            return SnapshotSourceVersion(
                hostID: snapshotWire.hostID ?? envelopeHostID,
                revision: wireRevision
            )
        }
        return SnapshotSourceVersion(hostID: envelopeHostID, revision: envelopeRevision)
    }

    public static func validateDirect(stored: SnapshotSourceVersion, wire: SnapshotSourceVersion, advertisedHost: String?) throws -> SnapshotSourceVersion {
        for revision in [stored.revision, wire.revision] {
            if let revision, revision <= 0 { throw SnapshotSourceValidationError.invalidRevision }
        }
        if let storedRevision = stored.revision,
           let wireRevision = wire.revision,
           storedRevision != wireRevision {
            throw SnapshotSourceValidationError.conflictingSnapshot
        }
        let hosts = [stored.hostID, wire.hostID, advertisedHost].compactMap {
            $0?.trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter { !$0.isEmpty }
        let distinct = Set(hosts.map { $0.lowercased() })
        if distinct.count > 1 { throw SnapshotSourceValidationError.conflictingSnapshot }
        let revision = stored.revision ?? wire.revision
        let host = stored.hostID ?? wire.hostID ?? advertisedHost
        if let revision {
            guard revision > 0 else { throw SnapshotSourceValidationError.invalidRevision }
        }
        return SnapshotSourceVersion(hostID: host, revision: revision)
    }
}

public enum SourceOrdering {
    public static func isNewer(
        candidate: (snapshot: SubswapSnapshot, source: SnapshotSourceVersion),
        than current: (snapshot: SubswapSnapshot, source: SnapshotSourceVersion)
    ) -> Bool {
        guard candidate.source.matchesHost(current.source) else { return false }
        let newRevision = candidate.source.revision.flatMap { $0 > 0 ? $0 : nil }
        let oldRevision = current.source.revision.flatMap { $0 > 0 ? $0 : nil }
        switch (newRevision, oldRevision) {
        case let (newRevision?, oldRevision?):
            if newRevision != oldRevision { return newRevision > oldRevision }
            return false
        case (_?, nil):
            return true
        case (nil, _?):
            return false
        case (nil, nil):
            if candidate.snapshot.generatedAt != current.snapshot.generatedAt {
                return candidate.snapshot.generatedAt > current.snapshot.generatedAt
            }
            return hasMeaningfulChange(candidate.snapshot, vs: current.snapshot)
        }
    }

    public static func best<C: Collection>(
        _ candidates: C
    ) -> C.Element? where C.Element == (snapshot: SubswapSnapshot, source: SnapshotSourceVersion) {
        var best: C.Element?
        for candidate in candidates {
            guard let current = best else { best = candidate; continue }
            if isNewer(candidate: candidate, than: current) { best = candidate }
        }
        return best
    }

    public static func hasMeaningfulChange(_ lhs: SubswapSnapshot, vs rhs: SubswapSnapshot) -> Bool {
        if lhs.schemaVersion != rhs.schemaVersion { return true }
        if lhs.daemonRunning != rhs.daemonRunning { return true }
        if lhs.staleAfterMs != rhs.staleAfterMs { return true }
        if lhs.autoSwap.enabled != rhs.autoSwap.enabled || lhs.autoSwap.threshold != rhs.autoSwap.threshold { return true }
        if lhs.warnPct != rhs.warnPct || lhs.exhaustedPct != rhs.exhaustedPct { return true }
        if lhs.providerOrder != rhs.providerOrder { return true }
        if lhs.accounts != rhs.accounts { return true }
        return false
    }
}

public enum ClientFreshness {
    public static func timelineDates(for snapshot: SubswapSnapshot?, now: Date) -> [Date] {
        guard let snapshot else { return [now] }
        var upcoming = Set<TimeInterval>()
        let staleAt = snapshot.generatedAt.addingTimeInterval(snapshot.staleAfter)
        if staleAt > now { upcoming.insert(staleAt.timeIntervalSince1970) }
        for account in snapshot.accounts {
            if let cachedAt = account.cachedAt {
                let stale = cachedAt.addingTimeInterval(snapshot.staleAfter)
                if stale > now { upcoming.insert(stale.timeIntervalSince1970) }
            }
            for quota in account.quotas {
                if let resetAt = quota.resetAt, resetAt > now {
                    upcoming.insert(resetAt.timeIntervalSince1970)
                }
            }
        }
        let sorted = upcoming.sorted().map { Date(timeIntervalSince1970: $0) }
        if sorted.isEmpty { return [now] }
        return [now] + sorted
    }
}
