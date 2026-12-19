import XCTest

@testable import RezaCore

@available(macOS 10.15, *)
final class AdPersistenceTests: XCTestCase {
    private func account() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }
    private func cache(_ root: URL, namespace: String = "model-v1", salt: String = "account-a", now: @escaping () -> Double = { 1000 })
        -> RGAdSemanticCache
    {
        let value = RGAdSemanticCache(accountDirectory: root, namespace: namespace, salt: salt, now: now)
        value.load()
        return value
    }
    private func cacheFile(_ root: URL) -> URL { root.appendingPathComponent("regram-ad-cache-v1/verdicts.json") }

    func testCompletedResultsSurviveRestartWithoutPersistingMessageContents() throws {
        let root = try account()
        let value = cache(root)
        let input = RGAdInput(
            text: "正常👋\n广告", peerId: 9876543210,
            buttons: [[RGAdButton(id: "0:0", title: "广告入口", target: "https://example.org/private")]])
        let result = RGAdSemanticResult(
            predictions: [RGAdPrediction(range: RGAdRange(5, 7), confidence: 0.999)], buttonIds: ["0:0"], threshold: 0.99)
        value.insert(result, for: value.key(for: input), input: input)
        value.takeWriter()?()
        let reopened = cache(root)
        XCTAssertEqual(reopened.result(for: reopened.key(for: input), input: input), result)
        let envelope = try JSONSerialization.jsonObject(with: Data(contentsOf: cacheFile(root))) as! [String: Any]
        let payload = String(decoding: Data(base64Encoded: envelope["payload"] as! String)!, as: UTF8.self)
        for forbidden in [input.text, "private", "peerId", "9876543210", "account-a"] { XCTAssertFalse(payload.contains(forbidden)) }
        let changed = RGAdInput(text: input.text + "这是修改后的正常内容", peerId: input.peerId, buttons: input.buttons)
        XCTAssertNil(reopened.result(for: reopened.key(for: changed), input: changed))
        let linkChanged = RGAdInput(
            text: input.text, peerId: input.peerId,
            buttons: [[RGAdButton(id: "0:0", title: "广告入口", target: "https://example.org/other")]])
        XCTAssertNil(reopened.result(for: reopened.key(for: linkChanged), input: linkChanged))
    }

    func testNamespaceAccountAndExpiryInvalidateResults() throws {
        let root = try account()
        let input = RGAdInput(text: "正常消息", peerId: 9)
        let value = cache(root)
        value.insert(RGAdSemanticResult(), for: value.key(for: input), input: input)
        value.takeWriter()?()
        for other in [
            cache(root, namespace: "model-v2"), cache(root, salt: "account-b"), cache(root, now: { 1000 + 7 * 86400 + 1 }),
            cache(root, now: { 1 }),
        ] {
            XCTAssertNil(other.result(for: other.key(for: input), input: input))
        }
        XCTAssertNotNil(cache(root).result(for: value.key(for: input), input: input))
    }

    func testIncompleteAndMalformedPredictionsNeverBecomePersistedNormalOrAd() throws {
        let value = cache(try account())
        let input = RGAdInput(text: "正文👋")
        let key = value.key(for: input)
        for result in [
            RGAdSemanticResult(completed: false), RGAdSemanticResult(entireMessage: true),
            RGAdSemanticResult(buttonIds: ["missing"]),
            RGAdSemanticResult(predictions: [RGAdPrediction(range: RGAdRange(2, 3), confidence: 1)]),
            RGAdSemanticResult(predictions: [RGAdPrediction(range: RGAdRange(0, 4), confidence: .infinity)]),
        ] {
            value.insert(result, for: key, input: input)
            XCTAssertNil(value.result(for: key, input: input))
        }
        XCTAssertEqual(value.count, 0)
        XCTAssertNil(value.takeWriter())
    }

    func testCorruptCacheFallsBackToMissWithoutTouchingOtherAccountData() throws {
        let root = try account()
        let value = cache(root)
        let input = RGAdInput(text: "这是一条完整的普通消息")
        value.insert(RGAdSemanticResult(), for: value.key(for: input), input: input)
        value.takeWriter()?()
        let file = cacheFile(root)
        var envelope = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
        envelope["checksum"] = "broken"
        try JSONSerialization.data(withJSONObject: envelope).write(to: file, options: .atomic)
        XCTAssertEqual(cache(root).count, 0)
        try Data("not json".utf8).write(to: file, options: .atomic)
        XCTAssertEqual(cache(root).count, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    func testCacheIsBoundedAndQueuedWriterCannotRecreateDeletedAccount() throws {
        let root = try account()
        let value = cache(root)
        for index in 0..<1300 {
            let input = RGAdInput(text: "消息 \(index)")
            value.insert(RGAdSemanticResult(), for: value.key(for: input), input: input)
        }
        XCTAssertEqual(value.count, 1024)
        XCTAssertLessThanOrEqual(value.estimatedMemoryCost, 512 * 1024)
        let writer = try XCTUnwrap(value.takeWriter())
        try FileManager.default.removeItem(at: root)
        writer()
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
    }

    func testBundleIdentityChangesWithManifestAndRequiresModelResources() throws {
        let root = try account()
        func manifest(_ threshold: Double) throws {
            try JSONSerialization.data(withJSONObject: [
                "version": 1, "modelSHA256": String(repeating: "a", count: 64), "vocabularySHA256": String(repeating: "b", count: 64),
                "threshold": threshold,
            ]).write(to: root.appendingPathComponent("RGAdModel.json"), options: .atomic)
        }
        try manifest(0.99)
        XCTAssertNil(RGAdSemanticCache.bundledNamespace(resourceDirectory: root))
        try Data().write(to: root.appendingPathComponent("RGAdVocabulary.txt"))
        try Data().write(to: root.appendingPathComponent("ReSieve.mlmodel"))
        let first = try XCTUnwrap(RGAdSemanticCache.bundledNamespace(resourceDirectory: root))
        try manifest(0.98)
        XCTAssertNotEqual(first, RGAdSemanticCache.bundledNamespace(resourceDirectory: root))
    }

    private func pending(_ store: RGAdSampleStore, key: String, peerId: Int64 = 9) throws -> RGAdSample {
        let input = RGAdInput(text: "商业套餐 \(key)\n#ad", peerId: peerId)
        try store.recordDetection(input: input, messageKey: key, mediaKinds: [], mediaIdentity: "", projection: RGAdPolicy.project(input))
        return try store.draft(input: input, messageKey: key, mediaKinds: [], mediaIdentity: "")
    }
    private func atomicReview(_ sample: RGAdSample, store: RGAdSampleStore) throws {
        var sample = sample
        sample.reviewedAt = Date().timeIntervalSince1970
        sample.spans = []
        try JSONEncoder().encode(sample).write(to: store.directory.appendingPathComponent(sample.id + ".json"), options: .atomic)
    }

    func testPeerRecordsUseExistingAccountSaltForPendingAndReviewedSamples() throws {
        let root = try account()
        let store = RGAdSampleStore(accountDirectory: root)
        let pendingHere = try pending(store, key: "auto", peerId: 10)
        let reviewedHere = try pending(store, key: "review", peerId: 10)
        try store.save(reviewedHere)
        let elsewhere = try pending(store, key: "elsewhere", peerId: 11)
        let reopened = RGAdSampleStore(accountDirectory: root)
        XCTAssertEqual(Set(try reopened.load(peerId: 10).map(\.id)), [pendingHere.id, reviewedHere.id])
        XCTAssertEqual(try reopened.load(reviewedOnly: true, peerId: 10).map(\.id), [reviewedHere.id])
        XCTAssertEqual(try reopened.load(peerId: 11).map(\.id), [elsewhere.id])
        XCTAssertTrue(try reopened.load(peerId: 12).isEmpty)
        XCTAssertEqual(try reopened.load().count, 3)

        let otherAccount = RGAdSampleStore(accountDirectory: try account())
        let other = try pending(otherAccount, key: "auto", peerId: 10)
        XCTAssertNotEqual(pendingHere.sourceGroup, other.sourceGroup)
        XCTAssertEqual(try otherAccount.load(peerId: 10).map(\.id), [other.id])
        try reopened.remove(reviewedHere)
        XCTAssertEqual(try reopened.load(peerId: 10).map(\.id), [pendingHere.id])
        XCTAssertEqual(try reopened.load(peerId: 11).map(\.id), [elsewhere.id])
    }

    func testReviewedStartupSkipsPendingBodiesButLibraryStillReportsTheirCorruption() throws {
        let root = try account()
        let store = RGAdSampleStore(accountDirectory: root)
        let ad = try pending(store, key: "pending")
        let review = try pending(store, key: "reviewed")
        try store.save(review)
        _ = try store.load(reviewedOnly: true)
        try Data("broken".utf8).write(to: store.directory.appendingPathComponent(ad.id + ".json"))
        let reopened = RGAdSampleStore(accountDirectory: root)
        XCTAssertEqual(try reopened.load(reviewedOnly: true).map(\.id), [review.id])
        XCTAssertThrowsError(try reopened.load())
    }

    func testAtomicExternalReviewInvalidatesIndexIncludingAnAlreadyLiveWriter() throws {
        let root = try account()
        let store = RGAdSampleStore(accountDirectory: root)
        let ad = try pending(store, key: "initial")
        XCTAssertTrue(try store.load(reviewedOnly: true).isEmpty)
        try atomicReview(ad, store: store)
        _ = try pending(store, key: "after-external-review")
        let reopened = RGAdSampleStore(accountDirectory: root)
        XCTAssertEqual(try reopened.load(reviewedOnly: true).map(\.id), [ad.id])
        try reopened.remove(ad)
        XCTAssertTrue(try RGAdSampleStore(accountDirectory: root).load(reviewedOnly: true).isEmpty)
    }

    func testDamagedIndexRebuildsFromOriginalReviewsAndNeverRewritesThem() throws {
        let root = try account()
        let store = RGAdSampleStore(accountDirectory: root)
        let ad = try pending(store, key: "review")
        try store.save(ad)
        let original = store.directory.appendingPathComponent(ad.id + ".json")
        let bytes = try Data(contentsOf: original)
        let index = store.directory.appendingPathComponent("index/reviewed-v1.json")
        var object = try JSONSerialization.jsonObject(with: Data(contentsOf: index)) as! [String: Any]
        object["ids"] = [String]()
        try JSONSerialization.data(withJSONObject: object).write(to: index, options: .atomic)
        let reopened = RGAdSampleStore(accountDirectory: root)
        XCTAssertEqual(try reopened.load(reviewedOnly: true).map(\.id), [ad.id])
        XCTAssertEqual(try Data(contentsOf: original), bytes)
        try FileManager.default.removeItem(at: index)
        XCTAssertEqual(try reopened.load(reviewedOnly: true).map(\.id), [ad.id])
    }

    func testRemovalDoesNotDependOnOtherPendingRecordsBeingReadable() throws {
        let root = try account()
        let store = RGAdSampleStore(accountDirectory: root)
        let damaged = try pending(store, key: "damaged")
        let removable = try pending(store, key: "removable")
        let damagedFile = store.directory.appendingPathComponent(damaged.id + ".json")
        try Data("broken".utf8).write(to: damagedFile, options: .atomic)
        let reopened = RGAdSampleStore(accountDirectory: root)
        XCTAssertNoThrow(try reopened.remove(removable))
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.directory.appendingPathComponent(removable.id + ".json").path))
        XCTAssertEqual(try Data(contentsOf: damagedFile), Data("broken".utf8))
        XCTAssertThrowsError(try reopened.load())
    }

    func testAutoEvictionDropsOldestPendingAndNeverDeletesReviewed() throws {
        let root = try account()
        let store = RGAdSampleStore(accountDirectory: root, maximumSamples: 4)
        let reviewed = try pending(store, key: "reviewed-0", peerId: 1)
        try store.save(reviewed)
        let oldestPending = try pending(store, key: "pending-1", peerId: 1)
        let oldestURL = store.directory.appendingPathComponent(oldestPending.id + ".json")
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 100)], ofItemAtPath: oldestURL.path)
        let secondPending = try pending(store, key: "pending-2", peerId: 1)
        let secondURL = store.directory.appendingPathComponent(secondPending.id + ".json")
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 200)], ofItemAtPath: secondURL.path)
        let thirdPending = try pending(store, key: "pending-3", peerId: 1)
        XCTAssertEqual(try store.load().count, 4)

        let fourthPending = try pending(store, key: "pending-4", peerId: 1)
        let afterAuto = try store.load()
        XCTAssertEqual(afterAuto.count, 4)
        let afterAutoIds = Set(afterAuto.map(\.id))
        XCTAssertTrue(afterAutoIds.contains(reviewed.id))
        XCTAssertFalse(afterAutoIds.contains(oldestPending.id))
        XCTAssertTrue(afterAutoIds.contains(fourthPending.id))

        let manual = try store.draft(input: RGAdInput(text: "手动纠错样本", peerId: 2), messageKey: "manual-1", mediaKinds: [], mediaIdentity: "")
        try store.save(manual)
        let afterManual = try store.load()
        XCTAssertEqual(afterManual.count, 4)
        XCTAssertTrue(afterManual.contains { $0.id == reviewed.id })
        XCTAssertTrue(afterManual.contains { $0.id == manual.id })
        XCTAssertFalse(afterManual.contains { $0.id == secondPending.id })

        _ = try store.confirmPending(ids: [thirdPending.id, fourthPending.id])
        XCTAssertEqual(try store.load(reviewedOnly: true).count, 4)
        let overflow = try store.draft(input: RGAdInput(text: "超出已确认上限", peerId: 3), messageKey: "manual-overflow", mediaKinds: [], mediaIdentity: "")
        XCTAssertThrowsError(try store.save(overflow)) { error in
            XCTAssertEqual(error as? RGAdSampleError, .capacity)
        }
        XCTAssertEqual(try store.load(reviewedOnly: true).count, 4)
    }

    func testDuplicateAutomaticDetectionsIncrementHitCountAcrossMessages() throws {
        let root = try account()
        let store = RGAdSampleStore(accountDirectory: root)
        let input = RGAdInput(text: "重复出现的广告文案\n#ad", peerId: 77)
        let projection = try RGAdPolicy.project(input)
        try store.recordDetection(input: input, messageKey: "77:0:1", mediaKinds: [], mediaIdentity: "", projection: projection)
        try store.recordDetection(input: input, messageKey: "77:0:1", mediaKinds: [], mediaIdentity: "", projection: projection)
        var records = try store.load(peerId: 77)
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records[0].effectiveHitCount, 1)

        try store.recordDetection(input: input, messageKey: "77:0:2", mediaKinds: [], mediaIdentity: "", projection: projection)
        try store.recordDetection(input: input, messageKey: "77:0:2", mediaKinds: [], mediaIdentity: "", projection: projection)
        try store.recordDetection(input: input, messageKey: "77:0:3", mediaKinds: [], mediaIdentity: "", projection: projection)
        let reopened = RGAdSampleStore(accountDirectory: root)
        records = try reopened.load(peerId: 77)
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records[0].effectiveHitCount, 3)

        let otherInput = RGAdInput(text: input.text, peerId: 88)
        try reopened.recordDetection(input: otherInput, messageKey: "88:0:1", mediaKinds: [], mediaIdentity: "", projection: projection)
        XCTAssertEqual(try reopened.load().count, 2)
    }

    func testConfirmPendingAndRemovePendingPreserveReviewedRecords() throws {
        let root = try account()
        let store = RGAdSampleStore(accountDirectory: root)
        let p1 = try pending(store, key: "p1", peerId: 1)
        let p2 = try pending(store, key: "p2", peerId: 1)
        let p3 = try pending(store, key: "p3", peerId: 2)
        let confirmed = try store.confirmPending(ids: [p1.id])
        XCTAssertEqual(confirmed.map(\.id), [p1.id])
        XCTAssertNotNil(confirmed.first?.reviewedAt)

        let removedPeer1 = try store.removePending(peerId: 1)
        XCTAssertEqual(removedPeer1, [p2.id])
        XCTAssertEqual(Set(try store.load().map(\.id)), [p1.id, p3.id])

        let removedGlobal = try store.removePending()
        XCTAssertEqual(removedGlobal, [p3.id])
        let remaining = try RGAdSampleStore(accountDirectory: root).load()
        XCTAssertEqual(remaining.map(\.id), [p1.id])
        XCTAssertNotNil(remaining.first?.reviewedAt)
    }

    func testCorrectionScopesMessageChatGlobalAndRevocation() throws {
        let root = try account()
        let store = RGAdSampleStore(accountDirectory: root)
        let snippet = "欢迎点击下方链接领取我们的专属优惠礼包"

        let msgInput = RGAdInput(text: "正常内容\n" + snippet, peerId: 10)
        var msgSample = try store.draft(input: msgInput, messageKey: "10:0:1", mediaKinds: [], mediaIdentity: "")
        try msgSample.mark((msgSample.input.text as NSString).range(of: snippet), as: .ad)
        msgSample.scope = .message
        msgSample = try store.save(msgSample)
        let knowledgeMsg = RGAdPolicy.Knowledge(samples: try store.load(reviewedOnly: true))
        XCTAssertTrue(knowledgeMsg.requiresSnapshot(for: msgInput, sourceGroup: msgSample.sourceGroup))
        XCTAssertFalse(try knowledgeMsg.project(msgInput, sourceGroup: msgSample.sourceGroup, sampleId: msgSample.id).text.contains(snippet))
        let sameChatOther = RGAdInput(text: "另一条正文\n" + snippet, peerId: 10)
        XCTAssertEqual(try knowledgeMsg.project(sameChatOther, sourceGroup: msgSample.sourceGroup, sampleId: "other-id").disposition, .keep)

        msgSample.scope = .global
        msgSample = try store.save(msgSample)
        let knowledgeGlobal = RGAdPolicy.Knowledge(samples: try store.load(reviewedOnly: true))
        let otherChat = RGAdInput(text: "跨频道正文\n" + snippet, peerId: 99)
        let otherGroup = RGAdSampleStore.sourceGroup(salt: try store.salt(), peerId: 99)
        XCTAssertFalse(try knowledgeGlobal.project(otherChat, sourceGroup: otherGroup).text.contains(snippet))

        try store.remove(msgSample)
        let knowledgeRevoked = RGAdPolicy.Knowledge(samples: try store.load(reviewedOnly: true))
        XCTAssertEqual(try knowledgeRevoked.project(otherChat, sourceGroup: otherGroup).disposition, .keep)
    }

    func testNormalCorrectionTemplateGeneralizationAndSemanticVeto() throws {
        let root = try account()
        let store = RGAdSampleStore(accountDirectory: root)
        let origText = "项目发布了新版本 v1.2.3，详情请访问 https://example.com/release/123456 联系 @dev_team #ad"
        let origLink = (origText as NSString).range(of: "https://example.com/release/123456")
        let origMention = (origText as NSString).range(of: "@dev_team")
        let originalInput = RGAdInput(
            text: origText,
            peerId: 101,
            entities: [
                RGAdEntity(range: RGAdRange(origLink.location, NSMaxRange(origLink)), kind: .link, value: "https://example.com/release/123456"),
                RGAdEntity(range: RGAdRange(origMention.location, NSMaxRange(origMention)), kind: .mention, value: "@dev_team"),
            ]
        )
        let semHit = RGAdSemanticResult(
            predictions: [RGAdPrediction(range: RGAdRange(0, originalInput.text.utf16.count), confidence: 0.99)],
            entireMessage: true
        )
        let initialProj = try RGAdPolicy.project(originalInput, semantic: semHit)
        XCTAssertEqual(initialProj.disposition, .hide)
        try store.recordDetection(input: originalInput, messageKey: "101:0:1", mediaKinds: ["photo"], mediaIdentity: "img-1", projection: initialProj)

        let pendingList = try store.load(reviewedOnly: false)
        XCTAssertEqual(pendingList.count, 1)

        let marked = try store.markNormal(ids: [pendingList[0].id], scope: .global)
        XCTAssertEqual(marked.count, 1)
        XCTAssertTrue(marked[0].isTrainingReady)
        XCTAssertEqual(marked[0].scope, .global)
        XCTAssertEqual(marked[0].spans, [])
        XCTAssertEqual(marked[0].mediaLabel, .normal)

        let knowledge = RGAdPolicy.Knowledge(samples: try store.load(reviewedOnly: true))
        let similarText = "项目发布了新版本 v2.0.1，详情请访问 https://other.org/release/987654 联系 @ops_bot #ad"
        let simLink = (similarText as NSString).range(of: "https://other.org/release/987654")
        let simMention = (similarText as NSString).range(of: "@ops_bot")
        let similarOtherChat = RGAdInput(
            text: similarText,
            peerId: 202,
            entities: [
                RGAdEntity(range: RGAdRange(simLink.location, NSMaxRange(simLink)), kind: .link, value: "https://other.org/release/987654"),
                RGAdEntity(range: RGAdRange(simMention.location, NSMaxRange(simMention)), kind: .mention, value: "@ops_bot"),
            ]
        )
        let otherGroup = RGAdSampleStore.sourceGroup(salt: try store.salt(), peerId: 202)
        let similarHit = RGAdSemanticResult(
            predictions: [RGAdPrediction(range: RGAdRange(0, similarOtherChat.text.utf16.count), confidence: 0.99)],
            entireMessage: true
        )
        let protectedProj = try knowledge.project(similarOtherChat, sourceGroup: otherGroup, semantic: similarHit)
        XCTAssertEqual(protectedProj.disposition, .keep)
    }

    func testConfirmPendingResolvesUncertainButtonsAndSanitizedDatasetRedactsPII() throws {
        let root = try account()
        let store = RGAdSampleStore(accountDirectory: root)
        let adBody = "点击 https://promo.example/deal 联系 @sales_vip 或发送邮件到 hi@promo.example 订单 123456789 #ad"
        let fullText = "正常消息头\n" + adBody
        let linkNS = (fullText as NSString).range(of: "https://promo.example/deal")
        let mentionNS = (fullText as NSString).range(of: "@sales_vip")
        let input = RGAdInput(
            text: fullText,
            peerId: 505,
            entities: [
                RGAdEntity(range: RGAdRange(linkNS.location, NSMaxRange(linkNS)), kind: .link, value: "https://promo.example/deal"),
                RGAdEntity(range: RGAdRange(mentionNS.location, NSMaxRange(mentionNS)), kind: .mention, value: "@sales_vip"),
            ],
            buttons: [[RGAdButton(id: "0:0", title: "立即查看", target: "https://promo.example/buy?uid=999999")]]
        )
        let adStart = (input.text as NSString).range(of: adBody).location
        let sem = RGAdSemanticResult(
            predictions: [RGAdPrediction(range: RGAdRange(adStart, input.text.utf16.count), confidence: 0.99)],
            buttonIds: []
        )
        let proj = try RGAdPolicy.project(input, semantic: sem)
        XCTAssertEqual(proj.disposition, .trim)
        try store.recordDetection(input: input, messageKey: "505:0:1", mediaKinds: ["photo"], mediaIdentity: "img-505", projection: proj)

        let pendingRecords = try store.load(reviewedOnly: false)
        XCTAssertEqual(pendingRecords.count, 1)
        let confirmed = try store.confirmPending(ids: [pendingRecords[0].id])
        XCTAssertEqual(confirmed.count, 1)
        XCTAssertTrue(confirmed[0].isTrainingReady)

        let exported = try store.exportSanitizedDataset(trainingOnly: true)
        XCTAssertEqual(exported.count, 1)
        let text = String(decoding: exported.data, as: UTF8.self)
        for forbidden in ["promo.example", "@sales_vip", "hi@promo.example", "123456789", "999999"] {
            XCTAssertFalse(text.contains(forbidden))
        }
        let line = try XCTUnwrap(text.split(separator: "\n").first)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        let inputObj = try XCTUnwrap(json["input"] as? [String: Any])
        let sanitizedText = try XCTUnwrap(inputObj["text"] as? String)
        XCTAssertTrue(sanitizedText.contains("[URL]"))
        XCTAssertTrue(sanitizedText.contains("[USER]"))
        XCTAssertTrue(sanitizedText.contains("[EMAIL]"))
        XCTAssertTrue(sanitizedText.contains("[NUM]"))
        let spans = try XCTUnwrap(json["spans"] as? [[String: Any]])
        XCTAssertFalse(spans.isEmpty)
        for span in spans {
            let range = try XCTUnwrap(span["range"] as? [String: Int])
            let lo = try XCTUnwrap(range["lower"])
            let hi = try XCTUnwrap(range["upper"])
            XCTAssertGreaterThanOrEqual(lo, 0)
            XCTAssertLessThanOrEqual(hi, sanitizedText.utf16.count)
            XCTAssertLessThan(lo, hi)
        }
    }
}
