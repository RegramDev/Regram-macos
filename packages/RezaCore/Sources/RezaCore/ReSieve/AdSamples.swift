import CryptoKit
import Foundation

public enum RGAdLabel: String, Codable, CaseIterable {
    case normal, ad, uncertain
}

public enum RGAdCorrectionScope: String, Codable, CaseIterable {
    case message, chat, global
}

public struct RGAdSpan: Codable, Equatable {
    public let range: RGAdRange
    public let label: RGAdLabel
    public init(_ range: RGAdRange, _ label: RGAdLabel) {
        self.range = range
        self.label = label
    }
}

public struct RGAdDetection: Codable, Equatable {
    public let recordedAt: Double
    public let policyRevision: Int
    public let removedRanges: [RGAdRange]
    public let removedButtonIds: [String]
    public let hidMessage: Bool
}

public struct RGAdSample: Codable, Equatable {
    public let schemaVersion: Int
    public let offsetUnit: String
    public let id: String
    public let sourceGroup: String
    public let input: RGAdInput
    public let mediaKinds: [String]
    public var spans: [RGAdSpan]
    public var buttonLabels: [String: RGAdLabel]
    public var mediaLabel: RGAdLabel
    public var reviewedAt: Double?
    public var detection: RGAdDetection? = nil
    public var scope: RGAdCorrectionScope? = nil
    public var hitCount: Int? = nil

    public var recordedAt: Double { reviewedAt ?? detection?.recordedAt ?? 0 }
    public var isTrainingReady: Bool { reviewedAt != nil && !hasUncertainty }
    public var effectiveScope: RGAdCorrectionScope { scope ?? .chat }
    public var effectiveHitCount: Int { max(1, hitCount ?? 1) }

    public mutating func mark(_ range: NSRange, as label: RGAdLabel) throws {
        guard range.location >= 0, range.length > 0, range.location <= input.text.utf16.count,
            range.length <= input.text.utf16.count - range.location
        else { throw RGAdSampleError.invalid }
        let source = input.text as NSString
        let expanded = source.rangeOfComposedCharacterSequences(for: range)
        let boundaries = rgAdBoundaryList(input.text)
        let alignedLower = rgAdSearchBoundary(expanded.location, in: boundaries, floor: true)
        let alignedUpper = rgAdSearchBoundary(NSMaxRange(expanded), in: boundaries, floor: false)
        guard alignedUpper > alignedLower else { throw RGAdSampleError.invalid }
        var selected = RGAdRange(alignedLower, alignedUpper)
        var changed = true
        while changed {
            changed = false
            for entity in input.entities
            where [.link, .mention, .customEmoji].contains(entity.kind) && entity.range.intersects(selected)
                && !selected.contains(entity.range)
            {
                selected = RGAdRange(min(selected.lower, entity.range.lower), max(selected.upper, entity.range.upper))
                changed = true
            }
        }
        var result: [RGAdSpan] = []
        for span in spans {
            if !span.range.intersects(selected) {
                result.append(span)
                continue
            }
            if span.range.lower < selected.lower { result.append(RGAdSpan(RGAdRange(span.range.lower, selected.lower), span.label)) }
            if span.range.upper > selected.upper { result.append(RGAdSpan(RGAdRange(selected.upper, span.range.upper), span.label)) }
        }
        if label != .normal { result.append(RGAdSpan(selected, label)) }
        spans = []
        for span in result.sorted(by: { $0.range.lower < $1.range.lower }) {
            if let last = spans.last, last.label == span.label, last.range.upper == span.range.lower {
                spans[spans.count - 1] = RGAdSpan(RGAdRange(last.range.lower, span.range.upper), span.label)
            } else {
                spans.append(span)
            }
        }
    }

    public var previewText: String {
        (try? RGAdFilter.project(
            input, confirmedRanges: spans.filter { $0.label == .ad }.map(\.range),
            confirmedButtonIds: Set(buttonLabels.filter { $0.value == .ad }.keys), inferButtons: false
        ).text) ?? input.text
    }

    public var hasAds: Bool {
        spans.contains { $0.label == .ad } || buttonLabels.values.contains(.ad) || (!mediaKinds.isEmpty && mediaLabel == .ad)
    }
    public var hasUncertainty: Bool {
        spans.contains { $0.label == .uncertain } || buttonLabels.values.contains(.uncertain)
            || (!mediaKinds.isEmpty && mediaLabel == .uncertain)
    }

    public func validate() throws {
        let boundaries = rgAdBoundaries(input.text)
        let ids = input.buttons.flatMap { $0 }.map(\.id)
        guard schemaVersion == 1, offsetUnit == "utf16", id.count == 64, id.allSatisfy({ $0.isHexDigit }),
            sourceGroup.count == 64, input.peerId == nil, input.text.utf16.count <= 65_536,
            input.entities.count <= 2048, ids.count <= 128, Set(ids).count == ids.count,
            Set(buttonLabels.keys) == Set(ids), mediaKinds.count <= 32, spans.count <= 1024,
            input.entities.allSatisfy({ rgAdValid($0.range, boundaries: boundaries) }),
            input.buttons.flatMap({ $0 }).allSatisfy({ $0.title.utf16.count <= 1024 && ($0.target?.utf16.count ?? 0) <= 8192 })
        else { throw RGAdSampleError.invalid }
        var end = 0
        for span in spans {
            guard span.label != .normal, rgAdValid(span.range, boundaries: boundaries), span.range.lower >= end else {
                throw RGAdSampleError.invalid
            }
            end = span.range.upper
        }
        if let detection {
            guard detection.recordedAt.isFinite, detection.recordedAt > 0,
                detection.policyRevision > 0, detection.removedRanges.count <= 1024,
                detection.removedRanges.allSatisfy({ rgAdValid($0, boundaries: boundaries) }),
                Set(detection.removedButtonIds).isSubset(of: Set(ids))
            else { throw RGAdSampleError.invalid }
        }
        if let reviewedAt, !reviewedAt.isFinite || reviewedAt <= 0 { throw RGAdSampleError.invalid }
        if let hitCount, hitCount < 1 || hitCount > 1_000_000 { throw RGAdSampleError.invalid }
    }
}

public enum RGAdSampleError: Error, Equatable { case invalid, capacity, damaged, changed }

@available(macOS 10.15, *)
public final class RGAdSampleStore {
    public static let maximumSamples = 10_000
    public let maximumSamples: Int
    public let directory: URL
    public private(set) var recordingFailed = false
    private var storedIds: Set<String>?
    private var reviewedIds: Set<String>?
    private var indexedDirectoryModified: Double?
    private var cachedSalt: String?
    private var pendingContentIndex: [String: String]?
    private var pendingContentModified: Double?
    private var countedDuplicateIds = Set<String>()

    public init(accountDirectory: URL, maximumSamples: Int = RGAdSampleStore.maximumSamples) {
        self.maximumSamples = max(1, maximumSamples)
        directory = accountDirectory.appendingPathComponent("regram-ad-samples-v1", isDirectory: true)
    }

    private func prepare() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var url = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
        #if os(iOS)
            try FileManager.default.setAttributes(
                [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: directory.path)
        #endif
    }

    public func salt() throws -> String {
        if let cachedSalt { return cachedSalt }
        try prepare()
        let path = directory.appendingPathComponent("source-salt")
        if FileManager.default.fileExists(atPath: path.path) {
            let value = try String(contentsOf: path, encoding: .utf8)
            guard UUID(uuidString: value) != nil else { throw RGAdSampleError.damaged }
            cachedSalt = value
            return value
        }
        let value = UUID().uuidString
        try Data(value.utf8).write(to: path, options: .atomic)
        cachedSalt = value
        return value
    }

    public static func digest(_ text: String) -> String { SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined() }
    public static func sourceGroup(salt: String, peerId: Int64) -> String { digest(salt + ":source:" + String(peerId)) }

    public static func sampleId(input: RGAdInput, salt: String, messageKey: String, mediaIdentity: String) throws -> String {
        let sanitized = RGAdInput(
            text: input.text, entities: input.entities, buttons: input.buttons, hasMedia: input.hasMedia, previewTarget: input.previewTarget
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let content = try encoder.encode(sanitized)
        return digest(salt + ":message:" + messageKey + ":" + content.base64EncodedString() + ":" + mediaIdentity)
    }

    private static func contentDigest(input: RGAdInput, salt: String, sourceGroup: String) throws -> String {
        let sanitized = RGAdInput(
            text: input.text, entities: input.entities, buttons: input.buttons, hasMedia: input.hasMedia, previewTarget: input.previewTarget
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let content = try encoder.encode(sanitized)
        return digest(salt + ":content:" + sourceGroup + ":" + content.base64EncodedString())
    }

    private static func canDeduplicateContent(_ input: RGAdInput) -> Bool {
        !input.text.isEmpty || !input.buttons.isEmpty
    }

    public func draft(input: RGAdInput, messageKey: String, mediaKinds: [String], mediaIdentity: String) throws -> RGAdSample {
        let salt = try self.salt()
        let id = try Self.sampleId(input: input, salt: salt, messageKey: messageKey, mediaIdentity: mediaIdentity)
        return try draft(input: input, mediaKinds: mediaKinds, salt: salt, id: id)
    }

    private func draft(input: RGAdInput, mediaKinds: [String], salt: String, id: String) throws -> RGAdSample {
        let source = Self.sourceGroup(salt: salt, peerId: input.peerId ?? 0)
        let sanitized = RGAdInput(
            text: input.text, entities: input.entities, buttons: input.buttons, hasMedia: input.hasMedia, previewTarget: input.previewTarget
        )
        let file = directory.appendingPathComponent(id + ".json")
        if FileManager.default.fileExists(atPath: file.path) { return try read(file) }
        let sample = RGAdSample(
            schemaVersion: 1, offsetUnit: "utf16", id: id, sourceGroup: source, input: sanitized, mediaKinds: mediaKinds,
            spans: [], buttonLabels: Dictionary(uniqueKeysWithValues: input.buttons.flatMap { $0 }.map { ($0.id, .uncertain) }),
            mediaLabel: .uncertain, reviewedAt: nil)
        try sample.validate()
        return sample
    }

    private func read(_ file: URL) throws -> RGAdSample {
        guard (try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max) <= 1_048_576 else { throw RGAdSampleError.damaged }
        let sample = try JSONDecoder().decode(RGAdSample.self, from: Data(contentsOf: file))
        try sample.validate()
        guard sample.reviewedAt != nil || sample.detection != nil,
            file.lastPathComponent == sample.id + ".json"
        else { throw RGAdSampleError.damaged }
        return sample
    }

    private struct ReviewIndex: Codable {
        let version: Int
        let modified: Double
        let ids: [String]
        let checksum: String
    }

    private struct PendingContentIndex: Codable {
        let version: Int
        let modified: Double
        let entries: [String: String]
        let checksum: String
    }

    private var indexDirectory: URL { directory.appendingPathComponent("index", isDirectory: true) }
    private var indexFile: URL { indexDirectory.appendingPathComponent("reviewed-v1.json") }
    private var pendingContentFile: URL { indexDirectory.appendingPathComponent("pending-content-v1.json") }

    private func directoryModified() throws -> Double {
        guard let date = try FileManager.default.attributesOfItem(atPath: directory.path)[.modificationDate] as? Date else {
            throw RGAdSampleError.damaged
        }
        return date.timeIntervalSince1970
    }

    private func indexChecksum(_ modified: Double, _ ids: [String]) -> String {
        Self.digest("reviews-v1:\(modified):" + ids.joined(separator: ":"))
    }

    private func pendingContentChecksum(_ modified: Double, _ entries: [String: String]) -> String {
        let joined = entries.keys.sorted().map { "\($0)=\(entries[$0] ?? "")" }.joined(separator: ":")
        return Self.digest("pending-content-v1:\(modified):" + joined)
    }

    private func loadReviewIndex() -> [String]? {
        guard let size = try? indexFile.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 2_097_152,
            let data = try? Data(contentsOf: indexFile), let index = try? JSONDecoder().decode(ReviewIndex.self, from: data),
            index.version == 1, index.modified == (try? directoryModified()), index.ids.count <= maximumSamples,
            Set(index.ids).count == index.ids.count, index.ids.allSatisfy({ $0.count == 64 && $0.allSatisfy(\.isHexDigit) }),
            index.checksum == indexChecksum(index.modified, index.ids)
        else { return nil }
        return index.ids
    }

    private func saveReviewIndex() {
        guard let reviewedIds else { return }
        do {
            try FileManager.default.createDirectory(at: indexDirectory, withIntermediateDirectories: true)
            let modified = try directoryModified()
            let ids = reviewedIds.sorted()
            indexedDirectoryModified = modified
            let index = ReviewIndex(version: 1, modified: modified, ids: ids, checksum: indexChecksum(modified, ids))
            try JSONEncoder().encode(index).write(to: indexFile, options: .atomic)
            if let pendingContentIndex {
                pendingContentModified = modified
                let contentIndex = PendingContentIndex(
                    version: 1, modified: modified, entries: pendingContentIndex,
                    checksum: pendingContentChecksum(modified, pendingContentIndex))
                try JSONEncoder().encode(contentIndex).write(to: pendingContentFile, options: .atomic)
            }
        } catch {
        }
    }

    private func loadPendingContentIndexIfFresh() -> [String: String]? {
        let modified = try? directoryModified()
        if let pendingContentIndex, pendingContentModified == modified { return pendingContentIndex }
        guard let modified,
            let size = try? pendingContentFile.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 4_194_304,
            let data = try? Data(contentsOf: pendingContentFile),
            let index = try? JSONDecoder().decode(PendingContentIndex.self, from: data),
            index.version == 1, index.modified == modified,
            index.checksum == pendingContentChecksum(modified, index.entries)
        else { return nil }
        pendingContentIndex = index.entries
        pendingContentModified = modified
        return index.entries
    }

    private func sampleFiles() throws -> [URL] {
        let files = try FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]
        ).filter { $0.pathExtension == "json" }
        let readCeiling = max(maximumSamples * 2, 20_000)
        guard files.count <= readCeiling else { throw RGAdSampleError.capacity }
        return files
    }

    private func loadStoredIds() throws {
        if let indexedDirectoryModified, indexedDirectoryModified != (try directoryModified()) {
            storedIds = nil
            reviewedIds = nil
            self.indexedDirectoryModified = nil
            pendingContentIndex = nil
            pendingContentModified = nil
        }
        guard storedIds == nil else { return }
        let ids = try sampleFiles().map { $0.deletingPathExtension().lastPathComponent }
        guard ids.allSatisfy({ $0.count == 64 && $0.allSatisfy(\.isHexDigit) }) else { throw RGAdSampleError.damaged }
        storedIds = Set(ids)
    }

    private func prepareOptionalIndexForMutation() {
        let modified = try? directoryModified()
        if reviewedIds == nil || indexedDirectoryModified != modified {
            storedIds = nil
            reviewedIds = loadReviewIndex().map { Set($0) }
            indexedDirectoryModified = modified
            pendingContentIndex = nil
            pendingContentModified = nil
        }
    }

    private func evictPendingIfNeeded(forNewIds newIds: Set<String>) throws {
        guard let currentStored = storedIds else { return }
        let incomingCount = newIds.subtracting(currentStored).count
        let overflow = (currentStored.count + incomingCount) - maximumSamples
        guard overflow > 0 else { return }
        if reviewedIds == nil { _ = try load(reviewedOnly: true) }
        let protected = reviewedIds ?? []
        let candidates = currentStored.subtracting(protected).subtracting(newIds)
        guard candidates.count >= overflow else { throw RGAdSampleError.capacity }
        let dated: [(id: String, modified: Double)] = candidates.map { id in
            let url = directory.appendingPathComponent(id + ".json")
            let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate?.timeIntervalSince1970) ?? 0
            return (id, date)
        }.sorted { lhs, rhs in
            if lhs.modified != rhs.modified { return lhs.modified < rhs.modified }
            return lhs.id < rhs.id
        }
        var evicted = Set<String>()
        for entry in dated.prefix(overflow) {
            let file = directory.appendingPathComponent(entry.id + ".json")
            if FileManager.default.fileExists(atPath: file.path) {
                do {
                    try FileManager.default.removeItem(at: file)
                } catch {
                    continue
                }
            }
            storedIds?.remove(entry.id)
            evicted.insert(entry.id)
        }
        if !evicted.isEmpty, var contentMap = pendingContentIndex {
            contentMap = contentMap.filter { !evicted.contains($0.value) }
            pendingContentIndex = contentMap
        }
        guard (storedIds?.count ?? 0) + incomingCount <= maximumSamples else { throw RGAdSampleError.capacity }
    }

    public func load(reviewedOnly: Bool = false, peerId: Int64? = nil) throws -> [RGAdSample] {
        try prepare()
        let sourceGroup = try peerId.map { Self.sourceGroup(salt: try salt(), peerId: $0) }
        if reviewedOnly, sourceGroup == nil, let ids = loadReviewIndex() {
            if let samples = try? ids.map({ try read(directory.appendingPathComponent($0 + ".json")) }),
                samples.allSatisfy({ $0.reviewedAt != nil })
            {
                reviewedIds = Set(ids)
                indexedDirectoryModified = try directoryModified()
                return samples.sorted { $0.recordedAt > $1.recordedAt }
            }
        }
        let files = try sampleFiles()
        let currentSalt = try salt()
        var samples: [RGAdSample] = []
        var ids = Set<String>()
        var reviews = Set<String>()
        var contentMap: [String: String] = [:]
        var skippedDamaged = false
        for file in files {
            let sample: RGAdSample
            do {
                sample = try autoreleasepool { try read(file) }
            } catch {
                if reviewedOnly {
                    skippedDamaged = true
                    continue
                }
                throw error
            }
            ids.insert(sample.id)
            if sample.reviewedAt != nil {
                reviews.insert(sample.id)
            } else if Self.canDeduplicateContent(sample.input),
                let hash = try? Self.contentDigest(input: sample.input, salt: currentSalt, sourceGroup: sample.sourceGroup),
                contentMap[hash] == nil
            {
                contentMap[hash] = sample.id
            }
            if (!reviewedOnly || sample.reviewedAt != nil) && (sourceGroup == nil || sample.sourceGroup == sourceGroup) {
                samples.append(sample)
            }
        }
        if !skippedDamaged {
            storedIds = ids
            pendingContentIndex = contentMap
        }
        reviewedIds = reviews
        if files.isEmpty {
            indexedDirectoryModified = try directoryModified()
        } else {
            saveReviewIndex()
        }
        return samples.sorted { $0.recordedAt > $1.recordedAt }
    }

    @discardableResult
    public func save(_ value: RGAdSample) throws -> RGAdSample {
        try value.validate()
        let path = directory.appendingPathComponent(value.id + ".json")
        var sample = value
        if FileManager.default.fileExists(atPath: path.path) {
            let current = try read(path)
            guard current.reviewedAt == value.reviewedAt else { throw RGAdSampleError.changed }
            sample.detection = current.detection
        } else if value.reviewedAt != nil || value.detection != nil {
            throw RGAdSampleError.changed
        }
        sample.reviewedAt = Date().timeIntervalSince1970
        try write(sample)
        return sample
    }

    @discardableResult
    public func confirmPending(ids: [String]) throws -> [RGAdSample] {
        try prepare()
        try loadStoredIds()
        if reviewedIds == nil { _ = try load(reviewedOnly: true) }
        let now = Date().timeIntervalSince1970
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var updated: [RGAdSample] = []
        var confirmedIds = Set<String>()
        for id in Set(ids) where id.count == 64 && id.allSatisfy(\.isHexDigit) {
            let file = directory.appendingPathComponent(id + ".json")
            guard FileManager.default.fileExists(atPath: file.path),
                var sample = try? autoreleasepool(invoking: { try read(file) }),
                sample.reviewedAt == nil
            else { continue }
            for (buttonId, label) in sample.buttonLabels where label == .uncertain {
                sample.buttonLabels[buttonId] = (sample.detection?.removedButtonIds.contains(buttonId) == true) ? .ad : .normal
            }
            if sample.mediaLabel == .uncertain {
                sample.mediaLabel = (sample.detection?.hidMessage == true) ? .ad : .normal
            }
            sample.reviewedAt = now
            try sample.validate()
            let data = try encoder.encode(sample)
            guard data.count <= 1_048_576 else { continue }
            try data.write(to: file, options: .atomic)
            storedIds?.insert(sample.id)
            reviewedIds?.insert(sample.id)
            confirmedIds.insert(sample.id)
            updated.append(sample)
        }
        if !confirmedIds.isEmpty {
            if var contentMap = pendingContentIndex {
                contentMap = contentMap.filter { !confirmedIds.contains($0.value) }
                pendingContentIndex = contentMap
            }
            saveReviewIndex()
        }
        return updated
    }

    @discardableResult
    public func markNormal(ids: [String], scope: RGAdCorrectionScope = .chat) throws -> [RGAdSample] {
        try prepare()
        try loadStoredIds()
        if reviewedIds == nil { _ = try load(reviewedOnly: true) }
        let now = Date().timeIntervalSince1970
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var updated: [RGAdSample] = []
        var markedIds = Set<String>()
        for id in Set(ids) where id.count == 64 && id.allSatisfy(\.isHexDigit) {
            let file = directory.appendingPathComponent(id + ".json")
            guard FileManager.default.fileExists(atPath: file.path),
                var sample = try? autoreleasepool(invoking: { try read(file) })
            else { continue }
            sample.spans = []
            sample.buttonLabels = sample.buttonLabels.mapValues { _ in .normal }
            sample.mediaLabel = .normal
            sample.scope = scope
            sample.reviewedAt = now
            try sample.validate()
            let data = try encoder.encode(sample)
            guard data.count <= 1_048_576 else { continue }
            try data.write(to: file, options: .atomic)
            storedIds?.insert(sample.id)
            reviewedIds?.insert(sample.id)
            markedIds.insert(sample.id)
            updated.append(sample)
        }
        if !markedIds.isEmpty {
            if var contentMap = pendingContentIndex {
                contentMap = contentMap.filter { !markedIds.contains($0.value) }
                pendingContentIndex = contentMap
            }
            saveReviewIndex()
        }
        return updated
    }

    public func recordDetection(
        input: RGAdInput, messageKey: String, mediaKinds: [String], mediaIdentity: String, projection: RGAdProjection
    ) throws {
        guard projection.disposition != .keep else { return }
        do {
            let currentSalt = try salt()
            let id = try Self.sampleId(input: input, salt: currentSalt, messageKey: messageKey, mediaIdentity: mediaIdentity)
            try loadStoredIds()
            if storedIds?.contains(id) == true || countedDuplicateIds.contains(id) { return }
            let group = Self.sourceGroup(salt: currentSalt, peerId: input.peerId ?? 0)
            let sanitized = RGAdInput(
                text: input.text, entities: input.entities, buttons: input.buttons, hasMedia: input.hasMedia,
                previewTarget: input.previewTarget)
            var contentHash: String?
            if Self.canDeduplicateContent(input) {
                let hash = try Self.contentDigest(input: input, salt: currentSalt, sourceGroup: group)
                contentHash = hash
                let contentMap = loadPendingContentIndexIfFresh() ?? pendingContentIndex ?? [:]
                if let existingId = contentMap[hash], storedIds?.contains(existingId) == true, reviewedIds?.contains(existingId) != true {
                    let existingFile = directory.appendingPathComponent(existingId + ".json")
                    if var existing = try? read(existingFile), existing.reviewedAt == nil,
                        existing.sourceGroup == group, existing.input == sanitized
                    {
                        existing.hitCount = min(1_000_000, existing.effectiveHitCount + 1)
                        if let prior = existing.detection {
                            existing.detection = RGAdDetection(
                                recordedAt: Date().timeIntervalSince1970, policyRevision: prior.policyRevision,
                                removedRanges: prior.removedRanges, removedButtonIds: prior.removedButtonIds,
                                hidMessage: prior.hidMessage)
                        }
                        try write(existing, contentHash: hash)
                        if countedDuplicateIds.count >= 4096 { countedDuplicateIds.removeAll(keepingCapacity: true) }
                        countedDuplicateIds.insert(id)
                        recordingFailed = false
                        return
                    }
                }
            }
            var sample = try draft(input: input, mediaKinds: mediaKinds, salt: currentSalt, id: id)
            guard sample.reviewedAt == nil, sample.detection == nil else { return }
            sample.detection = RGAdDetection(
                recordedAt: Date().timeIntervalSince1970, policyRevision: RGAdPolicy.revision,
                removedRanges: projection.removedRanges, removedButtonIds: projection.removedButtonIds,
                hidMessage: projection.disposition == .hide)
            sample.spans = projection.removedRanges.map { RGAdSpan($0, .ad) }
            for id in projection.removedButtonIds { sample.buttonLabels[id] = .ad }
            if projection.disposition == .hide { sample.mediaLabel = .ad }
            try write(sample, contentHash: contentHash)
            recordingFailed = false
        } catch RGAdSampleError.invalid {
            throw RGAdSampleError.invalid
        } catch {
            recordingFailed = true
            throw error
        }
    }

    private func write(_ sample: RGAdSample, contentHash: String? = nil) throws {
        try sample.validate()
        try prepare()
        try loadStoredIds()
        if reviewedIds == nil { _ = try load(reviewedOnly: true) }
        if storedIds?.contains(sample.id) != true {
            try evictPendingIfNeeded(forNewIds: [sample.id])
        }
        let existingContentMap = loadPendingContentIndexIfFresh() ?? pendingContentIndex
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(sample)
        guard data.count <= 1_048_576 else { throw RGAdSampleError.capacity }
        try data.write(to: directory.appendingPathComponent(sample.id + ".json"), options: .atomic)
        storedIds?.insert(sample.id)
        if sample.reviewedAt != nil {
            reviewedIds?.insert(sample.id)
            if var contentMap = existingContentMap {
                contentMap = contentMap.filter { $0.value != sample.id }
                pendingContentIndex = contentMap
            }
        } else {
            reviewedIds?.remove(sample.id)
            if let contentHash {
                var contentMap = existingContentMap ?? [:]
                contentMap[contentHash] = sample.id
                pendingContentIndex = contentMap
            } else if let existingContentMap {
                pendingContentIndex = existingContentMap
            }
        }
        saveReviewIndex()
    }

    public func remove(_ sample: RGAdSample) throws {
        try sample.validate()
        try remove(ids: [sample.id])
    }

    public func remove(ids: [String]) throws {
        try prepare()
        prepareOptionalIndexForMutation()
        var firstError: Error?
        var removed = Set<String>()
        for id in Set(ids) where id.count == 64 && id.allSatisfy(\.isHexDigit) {
            let file = directory.appendingPathComponent(id + ".json")
            if FileManager.default.fileExists(atPath: file.path) {
                do {
                    try FileManager.default.removeItem(at: file)
                } catch {
                    if firstError == nil { firstError = error }
                    continue
                }
            }
            storedIds?.remove(id)
            reviewedIds?.remove(id)
            removed.insert(id)
        }
        if !removed.isEmpty {
            if var contentMap = pendingContentIndex {
                contentMap = contentMap.filter { !removed.contains($0.value) }
                pendingContentIndex = contentMap
            }
            countedDuplicateIds.removeAll()
        }
        saveReviewIndex()
        if let firstError { throw firstError }
    }

    @discardableResult
    public func removePending(peerId: Int64? = nil) throws -> [String] {
        try prepare()
        let files = try FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.fileSizeKey]
        ).filter { $0.pathExtension == "json" }
        let ids: [String]
        if let peerId {
            let group = Self.sourceGroup(salt: try salt(), peerId: peerId)
            ids = files.compactMap { file in
                guard let sample = try? autoreleasepool(invoking: { try read(file) }),
                    sample.reviewedAt == nil, sample.sourceGroup == group
                else { return nil }
                return sample.id
            }
        } else {
            if reviewedIds == nil { _ = try load(reviewedOnly: true) }
            let protected = reviewedIds ?? []
            ids = files.map { $0.deletingPathExtension().lastPathComponent }.filter { !protected.contains($0) }
        }
        if !ids.isEmpty {
            try remove(ids: ids)
            countedDuplicateIds.removeAll()
        }
        return ids
    }

    @discardableResult
    public func removeAll(peerId: Int64? = nil) throws -> Int {
        try prepare()
        let files = try FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.fileSizeKey]
        ).filter { $0.pathExtension == "json" }
        let ids: [String]
        if let peerId {
            let group = Self.sourceGroup(salt: try salt(), peerId: peerId)
            ids = files.compactMap { file in
                guard let sample = try? autoreleasepool(invoking: { try read(file) }), sample.sourceGroup == group else { return nil }
                return sample.id
            }
        } else {
            ids = files.map { $0.deletingPathExtension().lastPathComponent }
        }
        try remove(ids: ids)
        return ids.count
    }

    public func export(trainingOnly: Bool = false) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var data = Data()
        for sample in try load(reviewedOnly: trainingOnly) where !trainingOnly || sample.isTrainingReady {
            data.append(try encoder.encode(sample))
            data.append(0x0a)
            guard data.count <= 64 * 1024 * 1024 else { throw RGAdSampleError.capacity }
        }
        return data
    }

    public struct SanitizedDatasetExport: Equatable {
        public let data: Data
        public let count: Int
        public let preview: String
    }

    public func exportSanitizedDataset(trainingOnly: Bool = true) throws -> SanitizedDatasetExport {
        let samples = try load(reviewedOnly: trainingOnly).filter { !trainingOnly || $0.isTrainingReady }
        let exportNonce = UUID().uuidString
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var data = Data()
        var previewLines: [String] = []
        var exportedCount = 0
        for sample in samples {
            let sanitized = Self.sanitizeForDataset(sample, exportNonce: exportNonce)
            let lineData = try encoder.encode(sanitized)
            data.append(lineData)
            data.append(0x0a)
            guard data.count <= 64 * 1024 * 1024 else { throw RGAdSampleError.capacity }
            if previewLines.count < 2, let str = String(data: lineData, encoding: .utf8) {
                previewLines.append(str)
            }
            exportedCount += 1
        }
        return SanitizedDatasetExport(data: data, count: exportedCount, preview: previewLines.joined(separator: "\n"))
    }

    private struct SanitizedDatasetRecord: Codable {
        let schemaVersion: Int
        let sanitized: Bool
        let policyRevision: Int
        let offsetUnit: String
        let sampleHash: String
        let groupHash: String
        let input: RGAdInput
        let mediaKinds: [String]
        let spans: [RGAdSpan]
        let buttonLabels: [String: RGAdLabel]
        let mediaLabel: RGAdLabel
        let reviewedDay: Int64?
        let detection: RGAdDetection?
        let scope: RGAdCorrectionScope?
        let hitCount: Int?
    }

    private static let piiPatterns: [(NSRegularExpression, String)] = [
        (try! NSRegularExpression(pattern: "https?://[^\\s]+|(?:t\\.me|telegram\\.me)/[^\\s]+", options: .caseInsensitive), "[URL]"),
        (try! NSRegularExpression(pattern: "[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}"), "[EMAIL]"),
        (try! NSRegularExpression(pattern: "@[A-Za-z0-9_]{3,}"), "[USER]"),
        (try! NSRegularExpression(pattern: "(?:\\+?[0-9][0-9\\s-]{6,}[0-9]|[0-9]{5,})"), "[NUM]"),
    ]

    public static func redactPIIPreservingOffsets(_ text: String) -> (text: String, remap: (RGAdRange) -> RGAdRange?) {
        let ns = text as NSString
        let fullLen = ns.length
        struct Edit {
            let lower: Int
            let upper: Int
            let replacement: String
        }
        var candidates: [Edit] = []
        for (regex, token) in piiPatterns {
            for match in regex.matches(in: text, range: NSRange(location: 0, length: fullLen)) {
                let r = match.range
                guard r.length > 0 else { continue }
                candidates.append(Edit(lower: r.location, upper: NSMaxRange(r), replacement: token))
            }
        }
        candidates.sort { lhs, rhs in
            if lhs.lower != rhs.lower { return lhs.lower < rhs.lower }
            return lhs.upper > rhs.upper
        }
        var edits: [Edit] = []
        var lastEnd = 0
        for edit in candidates where edit.lower >= lastEnd {
            edits.append(edit)
            lastEnd = edit.upper
        }
        guard !edits.isEmpty else {
            return (text, { range in range.upper > range.lower ? range : nil })
        }
        let output = NSMutableString()
        var cursor = 0
        var offsetMap: [(origStart: Int, origEnd: Int, newStart: Int, newEnd: Int)] = []
        for edit in edits {
            if edit.lower > cursor {
                let plainLen = edit.lower - cursor
                let newStart = output.length
                output.append(ns.substring(with: NSRange(location: cursor, length: plainLen)))
                offsetMap.append((cursor, edit.lower, newStart, output.length))
            }
            let newStart = output.length
            output.append(edit.replacement)
            offsetMap.append((edit.lower, edit.upper, newStart, output.length))
            cursor = edit.upper
        }
        if cursor < fullLen {
            let newStart = output.length
            output.append(ns.substring(with: NSRange(location: cursor, length: fullLen - cursor)))
            offsetMap.append((cursor, fullLen, newStart, output.length))
        }
        let redactedText = output as String
        let redactedLen = output.length
        func mapPos(_ pos: Int, isUpper: Bool) -> Int {
            let clamped = max(0, min(fullLen, pos))
            for seg in offsetMap {
                if clamped >= seg.origStart && clamped <= seg.origEnd {
                    if seg.origEnd - seg.origStart == seg.newEnd - seg.newStart
                        && !edits.contains(where: { $0.lower == seg.origStart && $0.upper == seg.origEnd })
                    {
                        return seg.newStart + (clamped - seg.origStart)
                    }
                    if clamped == seg.origStart { return seg.newStart }
                    if clamped == seg.origEnd { return seg.newEnd }
                    return isUpper ? seg.newEnd : seg.newStart
                }
            }
            return redactedLen
        }
        let boundaries = rgAdBoundaryList(redactedText)
        return (
            redactedText,
            { range in
                let lo = rgAdSearchBoundary(mapPos(range.lower, isUpper: false), in: boundaries, floor: true)
                let hi = rgAdSearchBoundary(mapPos(range.upper, isUpper: true), in: boundaries, floor: false)
                guard hi > lo, lo >= 0, hi <= redactedLen else { return nil }
                return RGAdRange(lo, hi)
            }
        )
    }

    private static func sanitizeForDataset(_ sample: RGAdSample, exportNonce: String) -> SanitizedDatasetRecord {
        let (redactedText, remap) = redactPIIPreservingOffsets(sample.input.text)
        let redactedEntities: [RGAdEntity] = sample.input.entities.compactMap { entity in
            guard let mapped = remap(entity.range) else { return nil }
            return RGAdEntity(range: mapped, kind: entity.kind, value: nil)
        }
        let redactedButtons: [[RGAdButton]] = sample.input.buttons.map { row in
            row.map { button in
                let (title, _) = redactPIIPreservingOffsets(button.title)
                return RGAdButton(id: button.id, title: title, target: nil)
            }
        }
        let redactedInput = RGAdInput(
            text: redactedText, entities: redactedEntities, buttons: redactedButtons, hasMedia: sample.input.hasMedia, previewTarget: nil)
        var remappedSpans: [RGAdSpan] = []
        for span in sample.spans {
            guard let mapped = remap(span.range) else { continue }
            if let last = remappedSpans.last, last.label == span.label, mapped.lower <= last.range.upper {
                remappedSpans[remappedSpans.count - 1] = RGAdSpan(RGAdRange(last.range.lower, max(last.range.upper, mapped.upper)), span.label)
            } else if mapped.lower >= (remappedSpans.last?.range.upper ?? 0) {
                remappedSpans.append(RGAdSpan(mapped, span.label))
            }
        }
        let dayBucket: (Double) -> Double = { floor($0 / 86_400.0) * 86_400.0 }
        let sanitizedDetection = sample.detection.map { det in
            RGAdDetection(
                recordedAt: dayBucket(det.recordedAt),
                policyRevision: det.policyRevision,
                removedRanges: det.removedRanges.compactMap(remap),
                removedButtonIds: det.removedButtonIds,
                hidMessage: det.hidMessage
            )
        }
        return SanitizedDatasetRecord(
            schemaVersion: 2,
            sanitized: true,
            policyRevision: RGAdPolicy.revision,
            offsetUnit: sample.offsetUnit,
            sampleHash: digest(exportNonce + ":sample:" + sample.id),
            groupHash: digest(exportNonce + ":group:" + sample.sourceGroup),
            input: redactedInput,
            mediaKinds: sample.mediaKinds,
            spans: remappedSpans,
            buttonLabels: sample.buttonLabels,
            mediaLabel: sample.mediaLabel,
            reviewedDay: sample.reviewedAt.map { Int64(floor($0 / 86_400.0) * 86_400.0) },
            detection: sanitizedDetection,
            scope: sample.scope,
            hitCount: sample.hitCount
        )
    }

    public func isEnabled() throws -> Bool {
        let path = directory.appendingPathComponent("disabled")
        return !FileManager.default.fileExists(atPath: path.path)
    }

    public func setEnabled(_ enabled: Bool) throws {
        try prepare()
        prepareOptionalIndexForMutation()
        let path = directory.appendingPathComponent("disabled")
        if enabled {
            if FileManager.default.fileExists(atPath: path.path) { try FileManager.default.removeItem(at: path) }
        } else {
            try Data().write(to: path, options: .atomic)
        }
        saveReviewIndex()
    }
}
