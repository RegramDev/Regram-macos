import Foundation

public enum RGAdPolicy {
    public static let revision = 8
    private static let warning = try! NSRegularExpression(pattern: "警惕|谨防|诈骗|騙|骗局|报道|報道|曝光|反诈|不要|切勿|案例|举报|舉報|新闻|新聞")
    private static let promotion = try! NSRegularExpression(
        pattern: "0\\s*充值.{0,24}(免费体验|免費體驗).{0,24}(中奖可提现|中獎可提現)|实力飞投.{0,24}超高限红.{0,24}大额无忧|實力飛投.{0,24}超高限紅.{0,24}大額無憂")
    private static let signup = try! NSRegularExpression(pattern: "新人注册送\\s*[0-9]+\\s*[uU]|新人註冊送\\s*[0-9]+\\s*[uU]")
    private static let gambling = try! NSRegularExpression(pattern: "8g\\.com|博彩|盘口|盤口", options: .caseInsensitive)
    private static let brandedPromotion = try! NSRegularExpression(pattern: "(?:白马庄园|白馬莊園).{0,8}(?:大额无忧|大額無憂)")
    private static let gamblingHosts = ["8g.com", "8gtg.vip"]
    private static let cooperation = Set(["广告合作招商", "廣告合作招商"])

    private static func matches(_ regex: NSRegularExpression, _ text: String) -> Bool {
        regex.firstMatch(in: text, range: NSRange(location: 0, length: text.utf16.count)) != nil
    }

    private static func matchText(_ text: String) -> String {
        String(
            String.UnicodeScalarView(
                text.precomposedStringWithCompatibilityMapping.unicodeScalars.filter {
                    !CharacterSet.whitespacesAndNewlines.contains($0) && ![0x200b, 0x200c, 0x200d, 0x2060, 0xfeff].contains($0.value)
                }))
    }

    private static func gamblingDestination(_ entity: RGAdEntity, source: NSString) -> Bool {
        guard entity.kind == .link,
            let target = RGAdFilter.normalizedTarget(entity.value ?? source.substring(with: entity.range.nsRange)),
            let host = URLComponents(string: target)?.host?.lowercased()
        else { return false }
        return gamblingHosts.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    private struct ButtonKey: Hashable {
        let title: String
        let target: String
        init?(_ button: RGAdButton) {
            guard let target = RGAdFilter.normalizedTarget(button.target) else { return nil }
            self.title = button.title
            self.target = target
        }
    }

    private struct NormalizedTemplate {
        private static let urlRegex = try! NSRegularExpression(pattern: "https?://[^\\s]+|(?:t\\.me|telegram\\.me)/[^\\s]+", options: .caseInsensitive)
        private static let mentionRegex = try! NSRegularExpression(pattern: "@[A-Za-z0-9_]{3,}")
        private static let numberRegex = try! NSRegularExpression(pattern: "[0-9]+(?:[.,:/-][0-9]+)*")
        private static let separatorRegex = try! NSRegularExpression(pattern: "[^\\p{L}\\p{N}<>]+")

        let normalized: String
        let shingles: Set<UInt64>
        let reviewedAt: Double

        static func normalize(_ raw: String) -> String {
            var s = raw.precomposedStringWithCompatibilityMapping.lowercased()
            s = String(
                String.UnicodeScalarView(
                    s.unicodeScalars.filter {
                        ![0x200b, 0x200c, 0x200d, 0x2060, 0xfeff].contains($0.value)
                    }))
            let fullRange = { (str: String) in NSRange(location: 0, length: (str as NSString).length) }
            s = urlRegex.stringByReplacingMatches(in: s, range: fullRange(s), withTemplate: " <u> ")
            s = mentionRegex.stringByReplacingMatches(in: s, range: fullRange(s), withTemplate: " <m> ")
            s = numberRegex.stringByReplacingMatches(in: s, range: fullRange(s), withTemplate: " <n> ")
            s = separatorRegex.stringByReplacingMatches(in: s, range: fullRange(s), withTemplate: " ")
            return s.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        static func buildShingles(_ normalized: String) -> Set<UInt64> {
            let scalars = Array(normalized.unicodeScalars)
            guard scalars.count >= 3 else { return [] }
            var set = Set<UInt64>()
            let limit = min(scalars.count - 2, 256)
            for i in 0 ..< limit {
                let h = (UInt64(scalars[i].value) &* 0x1_0000_0001_b3)
                    ^ (UInt64(scalars[i + 1].value) &* 0x9e37_79b9_7f4a_7c15)
                    ^ (UInt64(scalars[i + 2].value) &* 0xbf58_476d_1ce4_e5b9)
                set.insert(h)
            }
            return set
        }

        init?(_ raw: String, reviewedAt: Double = 0, minLength: Int = 8) {
            let norm = Self.normalize(raw)
            guard norm.count >= minLength else { return nil }
            self.normalized = norm
            self.shingles = Self.buildShingles(norm)
            self.reviewedAt = reviewedAt
        }

        func matches(_ other: NormalizedTemplate) -> Bool {
            if normalized == other.normalized { return true }
            let minLen = min(normalized.count, other.normalized.count)
            let maxLen = max(normalized.count, other.normalized.count)
            guard minLen >= 10, Double(minLen) / Double(max(1, maxLen)) >= 0.65 else { return false }
            guard shingles.count >= 6, other.shingles.count >= 6 else { return false }
            let smaller = shingles.count <= other.shingles.count ? shingles : other.shingles
            let larger = shingles.count <= other.shingles.count ? other.shingles : shingles
            var intersection = 0
            for item in smaller where larger.contains(item) { intersection += 1 }
            let union = smaller.count + larger.count - intersection
            guard union > 0 else { return false }
            return Double(intersection) / Double(union) >= 0.72
        }
    }

    public struct Knowledge {
        private var exact: [String: [RGAdInput: RGAdSample]] = [:]
        private var globalExact: [RGAdInput: RGAdSample] = [:]
        private var reviewedSnapshots: [String: RGAdSample] = [:]
        private var reviewedSnapshotGroups: Set<String> = []
        private var snippets: [String: [String]] = [:]
        private var globalSnippets: [String] = []
        private var buttons: [String: [ButtonKey: RGAdLabel]] = [:]
        private var globalButtons: [ButtonKey: RGAdLabel] = [:]
        private var chatAllowTemplates: [String: [NormalizedTemplate]] = [:]
        private var globalAllowTemplates: [NormalizedTemplate] = []
        private var chatAllowSnippets: [String: [NormalizedTemplate]] = [:]
        private var globalAllowSnippets: [NormalizedTemplate] = []
        private var chatAdTemplates: [String: [NormalizedTemplate]] = [:]
        private var globalAdTemplates: [NormalizedTemplate] = []

        private static func hasNonEmptyText(_ input: RGAdInput) -> Bool {
            !input.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }

        public init(samples: [RGAdSample] = []) {
            let valid = samples.filter { $0.reviewedAt != nil && (try? $0.validate()) != nil }.sorted {
                ($0.reviewedAt ?? 0) > ($1.reviewedAt ?? 0)
            }
            var globalTargets: [ButtonKey: RGAdLabel] = [:]
            var globalCandidates: [(snippet: String, template: NormalizedTemplate?)] = []
            var globalSeen = Set<String>()
            var globalAllowSeen = Set<String>()
            var globalAllowSnippetSeen = Set<String>()
            var localSamplesByGroup: [String: [RGAdSample]] = [:]
            var localCandidates: [String: [(snippet: String, template: NormalizedTemplate?)]] = [:]
            var localSeen: [String: Set<String>] = [:]
            var localAllowSeen: [String: Set<String>] = [:]
            var localAllowSnippetSeen: [String: Set<String>] = [:]

            for sample in valid {
                let group = sample.sourceGroup
                localSamplesByGroup[group, default: []].append(sample)
                let scope = sample.effectiveScope
                let reviewedAt = sample.reviewedAt ?? 0
                let hasText = Self.hasNonEmptyText(sample.input)
                if sample.input.hasMedia || scope == .message {
                    reviewedSnapshots[sample.id] = sample
                    reviewedSnapshotGroups.insert(group)
                }
                guard scope != .message else { continue }
                let canPropagateContent = !sample.input.hasMedia || (hasText && !sample.hasUncertainty && (sample.scope == .chat || sample.scope == .global))
                if canPropagateContent {
                    if exact[group, default: [:]][sample.input] == nil {
                        exact[group, default: [:]][sample.input] = sample
                    }
                    if scope == .global, globalExact[sample.input] == nil {
                        globalExact[sample.input] = sample
                    }
                }
                for button in sample.input.buttons.flatMap({ $0 }) {
                    guard let key = ButtonKey(button), let label = sample.buttonLabels[button.id] else { continue }
                    if buttons[group, default: [:]][key] == nil || label != .ad { buttons[group, default: [:]][key] = label }
                    if scope == .global, globalTargets[key] == nil || label != .ad { globalTargets[key] = label }
                }
                for span in sample.spans where span.label == .ad {
                    let snippet = (sample.input.text as NSString).substring(with: span.range.nsRange)
                    if snippet.trimmingCharacters(in: .whitespacesAndNewlines).count >= 12, snippet.utf16.count <= 4096 {
                        let lower = snippet.lowercased()
                        let tmpl = NormalizedTemplate(snippet, reviewedAt: reviewedAt, minLength: 12)
                        if localCandidates[group, default: []].count < 128, localSeen[group, default: []].insert(lower).inserted {
                            localCandidates[group, default: []].append((snippet, tmpl))
                        }
                        if scope == .global, globalCandidates.count < 128, globalSeen.insert(lower).inserted {
                            globalCandidates.append((snippet, tmpl))
                        }
                    }
                }
                if canPropagateContent, hasText, !sample.hasUncertainty {
                    if !sample.hasAds {
                        if let fullTemplate = NormalizedTemplate(sample.input.text, reviewedAt: reviewedAt, minLength: 8) {
                            if chatAllowTemplates[group, default: []].count < 256, localAllowSeen[group, default: []].insert(fullTemplate.normalized).inserted {
                                chatAllowTemplates[group, default: []].append(fullTemplate)
                            }
                            if scope == .global, globalAllowTemplates.count < 256, globalAllowSeen.insert(fullTemplate.normalized).inserted {
                                globalAllowTemplates.append(fullTemplate)
                            }
                        }
                    }
                    if let removedRanges = sample.detection?.removedRanges, !removedRanges.isEmpty {
                        let ns = sample.input.text as NSString
                        for range in removedRanges where range.lower >= 0 && range.upper <= ns.length && range.upper > range.lower {
                            let stillAd = sample.spans.contains { $0.label == .ad && $0.range.intersects(range) }
                            guard !stillAd else { continue }
                            let restored = ns.substring(with: range.nsRange)
                            if let snippetTmpl = NormalizedTemplate(restored, reviewedAt: reviewedAt, minLength: 10) {
                                if chatAllowSnippets[group, default: []].count < 128, localAllowSnippetSeen[group, default: []].insert(snippetTmpl.normalized).inserted {
                                    chatAllowSnippets[group, default: []].append(snippetTmpl)
                                }
                                if scope == .global, globalAllowSnippets.count < 128, globalAllowSnippetSeen.insert(snippetTmpl.normalized).inserted {
                                    globalAllowSnippets.append(snippetTmpl)
                                }
                            }
                        }
                    }
                }
            }

            for (group, candidates) in localCandidates {
                let local = localSamplesByGroup[group] ?? []
                let allowedEntries = candidates.filter { !Self.snippetVetoed($0.snippet, by: local) }
                snippets[group] = allowedEntries.map(\.snippet)
                let allowList = (chatAllowTemplates[group] ?? []) + (chatAllowSnippets[group] ?? [])
                var seenNorm = Set<String>()
                chatAdTemplates[group] = allowedEntries.compactMap(\.template).filter { adTmpl in
                    seenNorm.insert(adTmpl.normalized).inserted && !allowList.contains { $0.reviewedAt >= adTmpl.reviewedAt && $0.matches(adTmpl) }
                }
            }
            for sample in valid {
                for button in sample.input.buttons.flatMap({ $0 }) {
                    guard let key = ButtonKey(button), let label = sample.buttonLabels[button.id], label != .ad,
                        globalTargets[key] == .ad
                    else { continue }
                    globalTargets[key] = label
                }
            }
            globalButtons = globalTargets
            let allowedGlobalEntries = globalCandidates.filter { !Self.snippetVetoed($0.snippet, by: valid) }
            globalSnippets = allowedGlobalEntries.map(\.snippet)
            let allGlobalAllows = globalAllowTemplates + globalAllowSnippets
            var seenGlobalNorm = Set<String>()
            globalAdTemplates = allowedGlobalEntries.compactMap(\.template).filter { adTmpl in
                seenGlobalNorm.insert(adTmpl.normalized).inserted && !allGlobalAllows.contains { $0.reviewedAt >= adTmpl.reviewedAt && $0.matches(adTmpl) }
            }
        }

        private static func snippetVetoed(_ snippet: String, by samples: [RGAdSample]) -> Bool {
            samples.contains { sample in
                let text = sample.input.text as NSString
                var start = 0
                while start < text.length {
                    let match = text.range(
                        of: snippet, options: .caseInsensitive, range: NSRange(location: start, length: text.length - start))
                    if match.location == NSNotFound { break }
                    let range = RGAdRange(match.location, NSMaxRange(match))
                    if !sample.spans.contains(where: { $0.label == .ad && $0.range.contains(range) }) { return true }
                    start = NSMaxRange(match)
                }
                return false
            }
        }

        private func matchesNormalTemplate(_ input: RGAdInput, sourceGroup: String) -> Bool {
            guard Self.hasNonEmptyText(input),
                let candidate = NormalizedTemplate(input.text, minLength: 8)
            else { return false }
            let chatAllows = chatAllowTemplates[sourceGroup] ?? []
            var matchedAllowTime: Double?
            if let hit = chatAllows.first(where: { $0.matches(candidate) }) {
                matchedAllowTime = hit.reviewedAt
            }
            if let hit = globalAllowTemplates.first(where: { $0.matches(candidate) }) {
                matchedAllowTime = max(matchedAllowTime ?? 0, hit.reviewedAt)
            }
            guard let allowTime = matchedAllowTime else { return false }
            if (chatAdTemplates[sourceGroup] ?? []).contains(where: { $0.reviewedAt > allowTime && $0.matches(candidate) }) {
                return false
            }
            if globalAdTemplates.contains(where: { $0.reviewedAt > allowTime && $0.matches(candidate) }) {
                return false
            }
            return true
        }

        private func matchesAllowSnippet(_ text: String, sourceGroup: String) -> Bool {
            guard let candidate = NormalizedTemplate(text, minLength: 10) else { return false }
            if (chatAllowSnippets[sourceGroup] ?? []).contains(where: { $0.matches(candidate) }) { return true }
            if globalAllowSnippets.contains(where: { $0.matches(candidate) }) { return true }
            return false
        }

        private func matchesAdTemplate(_ text: String, sourceGroup: String) -> Bool {
            guard let candidate = NormalizedTemplate(text, minLength: 12) else { return false }
            if (chatAdTemplates[sourceGroup] ?? []).contains(where: { $0.matches(candidate) }) { return true }
            if globalAdTemplates.contains(where: { $0.matches(candidate) }) { return true }
            return false
        }

        private func review(_ input: RGAdInput, sourceGroup: String, sampleId: String?) -> RGAdSample? {
            let sanitized = RGAdInput(
                text: input.text, entities: input.entities, buttons: input.buttons, hasMedia: input.hasMedia,
                previewTarget: input.previewTarget)
            if let sampleId, let sample = reviewedSnapshots[sampleId], sample.sourceGroup == sourceGroup, sample.input == sanitized {
                return sample
            }
            if input.hasMedia && !Self.hasNonEmptyText(input) { return nil }
            return exact[sourceGroup]?[sanitized] ?? globalExact[sanitized]
        }

        public func preservesMedia(_ input: RGAdInput, sourceGroup: String, sampleId: String? = nil) -> Bool {
            if let sample = review(input, sourceGroup: sourceGroup, sampleId: sampleId) {
                return sample.mediaLabel != .ad || sample.hasUncertainty
            }
            return matchesNormalTemplate(input, sourceGroup: sourceGroup)
        }

        public func requiresSnapshot(for input: RGAdInput, sourceGroup: String? = nil) -> Bool {
            if let sourceGroup { return reviewedSnapshotGroups.contains(sourceGroup) }
            return !reviewedSnapshots.isEmpty
        }

        public func prepare(_ input: RGAdInput, sourceGroup: String = "", sampleId: String? = nil) throws -> (
            projection: RGAdProjection, isFinal: Bool
        ) {
            let projection = try project(input, sourceGroup: sourceGroup, sampleId: sampleId)
            return (
                projection,
                projection.disposition == .hide
                    || review(input, sourceGroup: sourceGroup, sampleId: sampleId) != nil
                    || matchesNormalTemplate(input, sourceGroup: sourceGroup)
                    || (input.text.isEmpty && input.buttons.isEmpty)
            )
        }

        public func resolve(
            _ input: RGAdInput, sourceGroup: String = "", sampleId: String? = nil,
            classify: (RGAdInput) -> RGAdSemanticResult
        ) throws -> RGAdProjection {
            let initial = try prepare(input, sourceGroup: sourceGroup, sampleId: sampleId)
            if initial.isFinal { return initial.projection }
            let semantic = classify(input)
            if semantic.predictions.isEmpty, semantic.buttonIds.isEmpty, !semantic.entireMessage, semantic.promotionalQuotes.isEmpty,
                (0...1).contains(semantic.threshold)
            {
                return initial.projection
            }
            return try project(input, sourceGroup: sourceGroup, semantic: semantic, sampleId: sampleId)
        }

        public func project(
            _ input: RGAdInput, sourceGroup: String = "", semantic: RGAdSemanticResult = RGAdSemanticResult(), sampleId: String? = nil
        ) throws -> RGAdProjection {
            guard input.text.utf16.count <= 65_536 else { throw RGAdFilterError.inputTooLong }
            guard input.entities.count <= 2048, input.buttons.count <= 128, input.buttons.flatMap({ $0 }).count <= 128 else {
                throw RGAdFilterError.invalidInput
            }
            if let sample = review(input, sourceGroup: sourceGroup, sampleId: sampleId) {
                let wholeAd =
                    sample.mediaLabel == .ad && sample.buttonLabels.values.allSatisfy { $0 == .ad }
                    && sample.previewText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !sample.hasUncertainty
                return try RGAdFilter.project(
                    input, confirmedRanges: sample.spans.filter { $0.label == .ad }.map(\.range),
                    confirmedButtonIds: Set(sample.buttonLabels.filter { $0.value == .ad }.keys), inferButtons: false,
                    entireMessageIsAd: wholeAd)
            }
            if matchesNormalTemplate(input, sourceGroup: sourceGroup) {
                return try RGAdFilter.project(input, confirmedRanges: [], confirmedButtonIds: [], inferButtons: false, entireMessageIsAd: false)
            }
            let source = input.text as NSString
            let lines = RGAdFilter.paragraphRanges(input.text)
            let matchingDeadline = ProcessInfo.processInfo.systemUptime + 0.25
            let rawDisclosed = RGAdDisclosure.ranges(input)
            var protected: [RGAdRange] = []
            var userAllowed: [RGAdRange] = []
            var ranges: [RGAdRange] = []
            var precedingPromotion = false
            for line in lines {
                guard ProcessInfo.processInfo.systemUptime < matchingDeadline else { throw RGAdFilterError.budgetExceeded }
                let rawLineText = source.substring(with: line.nsRange)
                let text = RGAdPolicy.matchText(rawLineText)
                if text.isEmpty { continue }
                let adjacentPromotion = precedingPromotion
                precedingPromotion = false
                if matchesAllowSnippet(rawLineText, sourceGroup: sourceGroup) {
                    protected.append(line)
                    userAllowed.append(line)
                    continue
                }
                if RGAdPolicy.matches(RGAdPolicy.warning, text) {
                    protected.append(line)
                    continue
                }
                let entities = input.entities.filter {
                    $0.range.upper > $0.range.lower && $0.range.lower >= 0 && $0.range.upper <= source.length && line.contains($0.range)
                }
                let destination = entities.contains {
                    [.link, .mention].contains($0.kind)
                        && RGAdFilter.normalizedTarget($0.value ?? source.substring(with: $0.range.nsRange)) != nil
                }
                let quoted = input.entities.contains { [.code, .quote].contains($0.kind) && $0.range.intersects(line) }
                let crossesLink = input.entities.contains {
                    [.link, .mention, .customEmoji].contains($0.kind) && $0.range.intersects(line) && !line.contains($0.range)
                }
                let casino =
                    RGAdPolicy.matches(RGAdPolicy.gambling, text)
                    || entities.contains { RGAdPolicy.gamblingDestination($0, source: source) }
                let banner = adjacentPromotion && entities.filter { $0.kind == .customEmoji }.count >= 3 && text.count <= 160
                if destination, !quoted, !crossesLink, text.count >= 12,
                    RGAdPolicy.matches(RGAdPolicy.promotion, text) || (RGAdPolicy.matches(RGAdPolicy.signup, text) && (casino || banner))
                {
                    ranges.append(line)
                    precedingPromotion = true
                } else if !quoted, !crossesLink, matchesAdTemplate(rawLineText, sourceGroup: sourceGroup) {
                    ranges.append(line)
                }
            }
            let disclosed = userAllowed.isEmpty ? rawDisclosed : rawDisclosed.filter { range in
                !userAllowed.contains { $0.intersects(range) }
            }
            ranges.insert(contentsOf: disclosed, at: 0)
            let disclosedWhole = disclosed.contains { $0 == RGAdRange(0, source.length) }
            let deadline = ProcessInfo.processInfo.systemUptime + 0.1
            var activeSnippets = snippets[sourceGroup] ?? []
            if !globalSnippets.isEmpty {
                var seenSnippets = Set(activeSnippets.map { $0.lowercased() })
                for snippet in globalSnippets where seenSnippets.insert(snippet.lowercased()).inserted {
                    activeSnippets.append(snippet)
                }
            }
            for snippet in activeSnippets {
                var start = 0
                while start < source.length {
                    guard ProcessInfo.processInfo.systemUptime < deadline, ranges.count < 1024 else { throw RGAdFilterError.budgetExceeded }
                    let match = source.range(
                        of: snippet, options: .caseInsensitive, range: NSRange(location: start, length: source.length - start))
                    if match.location == NSNotFound { break }
                    let range = RGAdRange(match.location, NSMaxRange(match))
                    if !protected.contains(where: { $0.intersects(range) }) { ranges.append(range) }
                    start = NSMaxRange(match)
                }
            }
            var removedButtons = semantic.buttonIds
            var preservedButtons = Set<String>()
            if disclosedWhole { removedButtons.formUnion(input.buttons.flatMap { $0 }.map(\.id)) }
            for button in input.buttons.flatMap({ $0 }) {
                guard let key = ButtonKey(button) else { continue }
                if let label = buttons[sourceGroup]?[key] ?? globalButtons[key] {
                    if label == .ad { removedButtons.insert(button.id) } else { preservedButtons.insert(button.id) }
                } else {
                    let title = RGAdPolicy.matchText(button.title)
                    if !RGAdPolicy.matches(RGAdPolicy.warning, title),
                        RGAdPolicy.cooperation.contains(title) || RGAdPolicy.matches(RGAdPolicy.promotion, title)
                            || RGAdPolicy.matches(RGAdPolicy.brandedPromotion, title)
                            || (RGAdPolicy.matches(RGAdPolicy.signup, title) && RGAdPolicy.matches(RGAdPolicy.gambling, title))
                    {
                        removedButtons.insert(button.id)
                    }
                }
            }
            let effectivePredictions = userAllowed.isEmpty ? semantic.predictions : semantic.predictions.filter { pred in
                !userAllowed.contains { $0.intersects(pred.range) }
            }
            let effectiveEntireAd = (semantic.entireMessage && userAllowed.isEmpty) || disclosedWhole
            let result = try RGAdFilter.project(
                input, predictions: effectivePredictions, threshold: semantic.threshold, suggestedRanges: ranges,
                confirmedButtonIds: removedButtons, preservedButtonIds: preservedButtons,
                entireMessageIsAd: effectiveEntireAd, disclosedRanges: disclosed,
                promotionalQuoteRanges: semantic.promotionalQuotes)
            if input.hasMedia, result.disposition == .trim, !input.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                result.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, result.buttons.isEmpty
            {
                return RGAdProjection(
                    disposition: .hide, text: result.text, entities: result.entities, buttons: result.buttons,
                    removedRanges: result.removedRanges, removedButtonIds: result.removedButtonIds, hideLinkPreview: result.hideLinkPreview)
            }
            return result
        }
    }

    public static func project(
        _ input: RGAdInput, samples: [RGAdSample] = [], sourceGroup: String = "", semantic: RGAdSemanticResult = RGAdSemanticResult(),
        sampleId: String? = nil
    ) throws -> RGAdProjection {
        try Knowledge(samples: samples).project(input, sourceGroup: sourceGroup, semantic: semantic, sampleId: sampleId)
    }
}
