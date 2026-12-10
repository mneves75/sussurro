import CloudKit
import Foundation

public struct SyncTombstone: Codable, Hashable, Sendable {
    public let id: UUID
    public let deletedAt: Date

    public init(id: UUID, deletedAt: Date = Date()) {
        self.id = id
        self.deletedAt = deletedAt
    }
}

public struct SyncSnapshot: Codable, Equatable, Sendable {
    public var entries: [HistoryEntry]
    public var entryTombstones: [SyncTombstone]
    public var rules: [ReplacementRule]
    public var ruleTombstones: [SyncTombstone]
    public var updatedAt: Date

    public init(
        entries: [HistoryEntry] = [],
        entryTombstones: [SyncTombstone] = [],
        rules: [ReplacementRule] = [],
        ruleTombstones: [SyncTombstone] = [],
        updatedAt: Date = Date()
    ) {
        self.entries = entries
        self.entryTombstones = entryTombstones
        self.rules = rules
        self.ruleTombstones = ruleTombstones
        self.updatedAt = updatedAt
    }
}

/// Deterministic conflict-free LWW + tombstone merge engine for `HistoryEntry` metadata/transcripts
/// and `ReplacementRule` records across Mac, iPhone, and iPadOS.
public enum CloudSyncMerger {
    public static func merge(local: SyncSnapshot, remote: SyncSnapshot, maxEntries: Int = 200) -> SyncSnapshot {
        // 1. Merge entry tombstones (keep latest deletion timestamp per ID)
        var tombstoneByID: [UUID: Date] = [:]
        for t in local.entryTombstones + remote.entryTombstones {
            if let existing = tombstoneByID[t.id], existing >= t.deletedAt { continue }
            tombstoneByID[t.id] = t.deletedAt
        }

        // 2. Merge history entries (latest entry by createdAt / local audioFileName preference, minus active tombstones)
        var entryByID: [UUID: HistoryEntry] = [:]
        for entry in local.entries + remote.entries {
            if let deletedAt = tombstoneByID[entry.id], deletedAt >= entry.createdAt {
                continue
            }
            if let existing = entryByID[entry.id] {
                // Preserve local audioFileName & words if remote copy stripped them.
                let audio = existing.audioFileName ?? entry.audioFileName
                let words = !existing.words.isEmpty ? existing.words : entry.words
                let chosen = entry.createdAt >= existing.createdAt ? entry : existing
                entryByID[entry.id] = HistoryEntry(
                    id: chosen.id,
                    createdAt: chosen.createdAt,
                    rawText: chosen.rawText,
                    finalText: chosen.finalText,
                    language: chosen.language,
                    mode: chosen.mode,
                    polishMode: chosen.polishMode,
                    quantization: chosen.quantization,
                    sourceName: chosen.sourceName,
                    audioFileName: audio,
                    words: words,
                    wordCount: max(chosen.wordCount, words.count),
                    timing: chosen.timing
                )
            } else {
                entryByID[entry.id] = entry
            }
        }

        let mergedEntries = entryByID.values
            .sorted { $0.createdAt > $1.createdAt }
            .prefix(max(1, maxEntries))

        // 3. Merge rule tombstones & replacement rules (preserving local order, appending new remote rules)
        var ruleTombs: [UUID: Date] = [:]
        for t in local.ruleTombstones + remote.ruleTombstones {
            if let existing = ruleTombs[t.id], existing >= t.deletedAt { continue }
            ruleTombs[t.id] = t.deletedAt
        }
        var seenRuleIDs = Set<UUID>()
        var mergedRules: [ReplacementRule] = []
        for rule in local.rules + remote.rules {
            guard ruleTombs[rule.id] == nil else { continue }
            if seenRuleIDs.insert(rule.id).inserted {
                mergedRules.append(rule)
            }
        }

        return SyncSnapshot(
            entries: Array(mergedEntries),
            entryTombstones: tombstoneByID.map { SyncTombstone(id: $0.key, deletedAt: $0.value) }.sorted { $0.id.uuidString < $1.id.uuidString },
            rules: mergedRules,
            ruleTombstones: ruleTombs.map { SyncTombstone(id: $0.key, deletedAt: $0.value) }.sorted { $0.id.uuidString < $1.id.uuidString },
            updatedAt: max(local.updatedAt, remote.updatedAt)
        )
    }
}

public enum CloudSyncStatus: Equatable, Sendable {
    case disabled
    case unavailable(String)
    case synced(Date, entryCount: Int)
    case failed(String)

    public var label: String {
        switch self {
        case .disabled: "iCloud Sync Off"
        case let .unavailable(reason): "iCloud Unavailable: \(reason)"
        case let .synced(_, count): "Synced (\(count) entries)"
        case let .failed(msg): "Sync Error: \(msg)"
        }
    }
}

/// Opt-in CloudKit private database sync actor (`SussurroSyncZone`).
/// Syncs transcripts/metadata and replacement rules cleanly; degrades gracefully when signed out of iCloud.
public actor SussurroCloudSyncActor {
    public static let zoneID = CKRecordZone.ID(zoneName: "SussurroSyncZone", ownerName: CKCurrentUserDefaultName)
    public static let recordType = "SussurroSnapshot"
    public static let snapshotRecordID = CKRecord.ID(recordName: "primary-snapshot", zoneID: zoneID)

    private let containerIdentifier: String?
    private var lastStatus: CloudSyncStatus = .disabled

    public init(containerIdentifier: String? = nil) {
        self.containerIdentifier = containerIdentifier
    }

    public func status() -> CloudSyncStatus {
        lastStatus
    }

    public func sync(local: SyncSnapshot, enabled: Bool) async -> SyncSnapshot {
        guard enabled else {
            lastStatus = .disabled
            return local
        }

        let container = containerIdentifier.map(CKContainer.init(identifier:)) ?? CKContainer.default()
        do {
            let accountStatus = try await container.accountStatus()
            guard accountStatus == .available else {
                lastStatus = .unavailable("Account status \(accountStatus.rawValue)")
                return local
            }
            let db = container.privateCloudDatabase
            _ = try? await db.save(CKRecordZone(zoneID: Self.zoneID))

            var merged = local
            let existingRecord: CKRecord?
            do {
                existingRecord = try await db.record(for: Self.snapshotRecordID)
                if let payloadData = existingRecord?["payload"] as? Data,
                   let remote = try? JSONDecoder().decode(SyncSnapshot.self, from: payloadData) {
                    merged = CloudSyncMerger.merge(local: local, remote: remote)
                }
            } catch let ckError as CKError where ckError.code == .unknownItem {
                existingRecord = nil
            }

            let record = existingRecord ?? CKRecord(recordType: Self.recordType, recordID: Self.snapshotRecordID)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let compactMerged = SyncSnapshot(
                entries: merged.entries.map { $0.strippingInlineWords() },
                entryTombstones: merged.entryTombstones,
                rules: merged.rules,
                ruleTombstones: merged.ruleTombstones,
                updatedAt: merged.updatedAt
            )
            record["payload"] = try encoder.encode(compactMerged) as CKRecordValue
            record["updatedAt"] = merged.updatedAt as CKRecordValue
            _ = try await db.save(record)

            lastStatus = .synced(Date(), entryCount: merged.entries.count)
            return merged
        } catch {
            lastStatus = .failed(error.localizedDescription)
            return local
        }
    }
}
