import CloudKit
import Foundation
#if os(macOS)
import Security
#endif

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
    public var personalVocabulary: [String]
    public var vocabularyTombstones: [String: Date]
    /// Lowercased word -> when it was (last) added. A word survives a tombstone only if added after it.
    public var vocabularyAddedAt: [String: Date]
    public var updatedAt: Date

    public init(
        entries: [HistoryEntry] = [],
        entryTombstones: [SyncTombstone] = [],
        rules: [ReplacementRule] = [],
        ruleTombstones: [SyncTombstone] = [],
        personalVocabulary: [String] = [],
        vocabularyTombstones: [String: Date] = [:],
        vocabularyAddedAt: [String: Date] = [:],
        updatedAt: Date = Date()
    ) {
        self.entries = entries
        self.entryTombstones = entryTombstones
        self.rules = rules
        self.ruleTombstones = ruleTombstones
        self.personalVocabulary = personalVocabulary
        self.vocabularyTombstones = vocabularyTombstones
        self.vocabularyAddedAt = vocabularyAddedAt
        self.updatedAt = updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        entries = try c.decodeIfPresent([HistoryEntry].self, forKey: .entries) ?? []
        entryTombstones = try c.decodeIfPresent([SyncTombstone].self, forKey: .entryTombstones) ?? []
        rules = try c.decodeIfPresent([ReplacementRule].self, forKey: .rules) ?? []
        ruleTombstones = try c.decodeIfPresent([SyncTombstone].self, forKey: .ruleTombstones) ?? []
        personalVocabulary = try c.decodeIfPresent([String].self, forKey: .personalVocabulary) ?? []
        vocabularyTombstones = try c.decodeIfPresent([String: Date].self, forKey: .vocabularyTombstones) ?? [:]
        vocabularyAddedAt = try c.decodeIfPresent([String: Date].self, forKey: .vocabularyAddedAt) ?? [:]
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
    }
}

extension SyncSnapshot {
    /// The single codec for the CloudKit `payload` field. Writer and reader must share the date strategy:
    /// a mismatch makes every remote snapshot undecodable, so each sync would overwrite it with local state.
    public static func encodeCloudPayload(_ snapshot: SyncSnapshot) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(snapshot)
    }

    public static func decodeCloudPayload(_ data: Data) throws -> SyncSnapshot {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(SyncSnapshot.self, from: data)
    }
}

/// Deterministic conflict-free LWW + tombstone merge engine for `HistoryEntry` metadata/transcripts
/// and `ReplacementRule` records across Mac, iPhone, and iPadOS.
public enum CloudSyncMerger {
    /// Only the snapshot clock advances on an unchanged sync. Compare at the precision
    /// CloudKit readers see, including older payloads with a different JSON key order.
    static func plan(local: SyncSnapshot, remotePayload: Data?) throws -> (merged: SyncSnapshot, upload: Data?) {
        let remote = try remotePayload.map(SyncSnapshot.decodeCloudPayload)
        let merged = remote.map { merge(local: local, remote: $0) } ?? local
        var compact = merged
        compact.entries = merged.entries.map { $0.strippingInlineWords() }
        if let remote {
            compact.updatedAt = remote.updatedAt
            if compact == remote { return (merged, nil) }
            let candidate = try SyncSnapshot.encodeCloudPayload(compact)
            if candidate == remotePayload { return (merged, nil) }
            if candidate == (try SyncSnapshot.encodeCloudPayload(remote)) { return (merged, nil) }
            compact.updatedAt = merged.updatedAt
        }
        return (merged, try SyncSnapshot.encodeCloudPayload(compact))
    }

    /// Applies a finished sync to the state as it is *now*. The sync worked on a snapshot taken before its `await`; a
    /// dictation, rule or word saved meanwhile is kept, while deletions the sync learned still apply via tombstones.
    public static func reconcile(current: SyncSnapshot, syncResult: SyncSnapshot, maxEntries: Int = 200) -> SyncSnapshot {
        merge(local: current, remote: syncResult, maxEntries: maxEntries)
    }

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
            .sorted {
                if $0.createdAt != $1.createdAt { return $0.createdAt > $1.createdAt }
                return $0.id.uuidString < $1.id.uuidString
            }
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

        var mergedVocabTombs: [String: Date] = [:]
        for (rawKey, deletedAt) in local.vocabularyTombstones {
            let k = rawKey.lowercased()
            if let existing = mergedVocabTombs[k], existing >= deletedAt { continue }
            mergedVocabTombs[k] = deletedAt
        }
        for (rawKey, deletedAt) in remote.vocabularyTombstones {
            let k = rawKey.lowercased()
            if let existing = mergedVocabTombs[k], existing >= deletedAt { continue }
            mergedVocabTombs[k] = deletedAt
        }

        // Per-word add times decide against tombstones. A snapshot's own `updatedAt` cannot: a device that still
        // holds a deleted word would always look newer than the deletion and resurrect it everywhere.
        var addedAt: [String: Date] = [:]
        for (rawKey, date) in local.vocabularyAddedAt.merging(remote.vocabularyAddedAt, uniquingKeysWith: max) {
            let k = rawKey.lowercased()
            addedAt[k] = max(addedAt[k] ?? date, date)
        }
        var seenVocabKeys = Set<String>()
        var mergedVocab: [String] = []
        var mergedAddedAt: [String: Date] = [:]
        for rawWord in local.personalVocabulary + remote.personalVocabulary {
            let trimmed = rawWord.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let key = trimmed.lowercased()
            if let deletedAt = mergedVocabTombs[key], (addedAt[key] ?? .distantPast) <= deletedAt {
                continue
            }
            if seenVocabKeys.insert(key).inserted {
                mergedVocab.append(trimmed)
                if let date = addedAt[key] { mergedAddedAt[key] = date }
            }
        }

        return SyncSnapshot(
            entries: Array(mergedEntries),
            entryTombstones: tombstoneByID.map { SyncTombstone(id: $0.key, deletedAt: $0.value) }.sorted { $0.id.uuidString < $1.id.uuidString },
            rules: mergedRules,
            ruleTombstones: ruleTombs.map { SyncTombstone(id: $0.key, deletedAt: $0.value) }.sorted { $0.id.uuidString < $1.id.uuidString },
            personalVocabulary: mergedVocab,
            vocabularyTombstones: mergedVocabTombs,
            vocabularyAddedAt: mergedAddedAt,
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

    public static func hasICloudContainerEntitlement() -> Bool {
        #if os(macOS)
        guard let task = SecTaskCreateFromSelf(nil),
              let raw = SecTaskCopyValueForEntitlement(
                  task,
                  "com.apple.developer.icloud-container-identifiers" as CFString,
                  nil
              ),
              let containers = raw as? [String] else {
            return false
        }
        return !containers.isEmpty
        #else
        return FileManager.default.ubiquityIdentityToken != nil
        #endif
    }

    public func sync(local: SyncSnapshot, enabled: Bool) async -> SyncSnapshot {
        guard enabled else {
            lastStatus = .disabled
            return local
        }
        guard Self.hasICloudContainerEntitlement() else {
            lastStatus = .unavailable("iCloud capability not configured")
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
            let existingRecord: CKRecord?
            do {
                existingRecord = try await db.record(for: Self.snapshotRecordID)
            } catch let error as CKError where error.code == .zoneNotFound {
                _ = try await db.save(CKRecordZone(zoneID: Self.zoneID))
                existingRecord = nil
            } catch let error as CKError where error.code == .unknownItem {
                existingRecord = nil
            }
            let payload = existingRecord?["payload"] as? Data
            guard existingRecord == nil || payload != nil else { throw CocoaError(.coderReadCorrupt) }
            let (merged, upload) = try CloudSyncMerger.plan(local: local, remotePayload: payload)
            if let upload {
                let record = existingRecord ?? CKRecord(recordType: Self.recordType, recordID: Self.snapshotRecordID)
                record["payload"] = upload as CKRecordValue
                record["updatedAt"] = merged.updatedAt as CKRecordValue
                _ = try await db.save(record)
            }

            lastStatus = .synced(Date(), entryCount: merged.entries.count)
            return merged
        } catch {
            lastStatus = .failed(error.localizedDescription)
            return local
        }
    }
}
