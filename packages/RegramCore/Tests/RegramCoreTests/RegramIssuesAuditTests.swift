import XCTest
@testable import RegramCore

final class RegramIssuesAuditTests: XCTestCase {
    func testPeerIdChannelAndGroupParsingAndFormatting() {
        let channelRaw: Int64 = 1234567890
        let encodedChannel = RegramPeerId.encode(namespace: .cloudChannel, rawId: channelRaw)
        XCTAssertNotNil(encodedChannel)
        XCTAssertEqual(RegramPeerId.parseInput("-1001234567890", kind: .auto), encodedChannel.map(RegramParsedPeerId.exact))
        XCTAssertEqual(RegramPeerId.parseInput("1234567890", kind: .channel), encodedChannel.map(RegramParsedPeerId.exact))
        XCTAssertEqual(RegramPeerId.parseInput("1234567890", kind: .auto), .rawPositive(channelRaw))
        XCTAssertEqual(RegramPeerId.parseStoredBlockedId("-1001234567890"), encodedChannel)
        XCTAssertEqual(RegramPeerId.formattedDisplayId(for: encodedChannel!), "-1001234567890")

        let groupRaw: Int64 = 987654
        let encodedGroup = RegramPeerId.encode(namespace: .cloudGroup, rawId: groupRaw)
        XCTAssertNotNil(encodedGroup)
        XCTAssertEqual(RegramPeerId.parseInput("-987654", kind: .auto), encodedGroup.map(RegramParsedPeerId.exact))
        XCTAssertEqual(RegramPeerId.parseStoredBlockedId("-987654"), encodedGroup)
        XCTAssertEqual(RegramPeerId.formattedDisplayId(for: encodedGroup!), "-987654")

        let userRaw: Int64 = 424242
        let encodedUser = RegramPeerId.encode(namespace: .cloudUser, rawId: userRaw)
        XCTAssertEqual(RegramPeerId.parseInput("424242", kind: .user), encodedUser.map(RegramParsedPeerId.exact))
        XCTAssertEqual(RegramPeerId.formattedDisplayId(for: encodedUser!), "424242")

        XCTAssertNil(RegramPeerId.parseInput("not-a-number", kind: .auto))
        XCTAssertNil(RegramPeerId.parseInput("0", kind: .auto))
        XCTAssertNil(RegramPeerId.parseInput("-0", kind: .auto))
        XCTAssertNil(RegramPeerId.parseInput("-", kind: .auto))
    }

    func testForwardedMessageFromBlockedChannelIsHidden() {
        let channelA = RegramPeerId.encode(namespace: .cloudChannel, rawId: 1111111111)!
        let channelB = RegramPeerId.encode(namespace: .cloudChannel, rawId: 2222222222)!
        var settings = RegramAccountSettings()
        settings["blockedPeerIds"] = .strings([String(channelB)])
        let snapshot = RegramFilterSnapshot(settings: settings)

        XCTAssertFalse(snapshot.shouldHide(text: "hello", peerId: channelA, authorId: channelA, forwardedAuthorIds: [], incoming: true))
        XCTAssertTrue(snapshot.shouldHide(text: "reposted from B", peerId: channelA, authorId: channelA, forwardedAuthorIds: [channelB], incoming: true))
        XCTAssertFalse(snapshot.shouldHide(text: "outgoing repost from B", peerId: channelA, authorId: channelA, forwardedAuthorIds: [channelB], incoming: false))
    }

    func testMaxAccountsLimitPolicyAndBackupPortability() {
        var settings = RegramAccountSettings()
        XCTAssertEqual(RegramAccountLimitPolicy.effectiveLimit(settings: settings), 10)

        settings["maxAccountsLimit"] = .integer(20)
        XCTAssertEqual(RegramAccountLimitPolicy.effectiveLimit(settings: settings), 20)

        settings.values["maxAccountsLimit"] = .integer(99)
        XCTAssertEqual(RegramAccountLimitPolicy.effectiveLimit(settings: settings), 20)

        settings.values["maxAccountsLimit"] = .integer(2)
        XCTAssertEqual(RegramAccountLimitPolicy.effectiveLimit(settings: settings), 4)

        settings["maxAccountsLimit"] = .integer(16)
        let backup = RegramSettingsBackup(settings: settings, categories: Set(RegramBackupCategory.available))
        let restored = backup.applying(to: RegramAccountSettings(), categories: Set(RegramBackupCategory.available))
        XCTAssertEqual(restored["maxAccountsLimit"].integer, 16)
    }

    func testTemporaryRevealActivePeerSetAndNotificationKey() {
        let accountId: Int64 = 999888777
        let peerId: Int64 = 123456
        var receivedKeys: Set<String> = []
        let observer = NotificationCenter.default.addObserver(forName: RegramPreferences.didChange, object: nil, queue: nil) { notification in
            if let keys = notification.userInfo?[RegramPreferences.changedKeysUserInfoKey] as? Set<String> {
                receivedKeys.formUnion(keys)
            }
        }
        defer {
            RegramTemporaryReveal.shared.setRevealed(false, accountId: accountId, peerId: peerId)
            NotificationCenter.default.removeObserver(observer)
        }
        RegramTemporaryReveal.shared.setRevealed(true, accountId: accountId, peerId: peerId)
        XCTAssertTrue(RegramTemporaryReveal.shared.activeRevealedPeerIds(accountId: accountId).contains(peerId))
        XCTAssertTrue(receivedKeys.contains(RegramTemporaryReveal.preferenceKey))
        RegramTemporaryReveal.shared.setRevealed(false, accountId: accountId, peerId: peerId)
        XCTAssertFalse(RegramTemporaryReveal.shared.activeRevealedPeerIds(accountId: accountId).contains(peerId))
    }

    func testContextMenuSupportsRestrictAction() {
        XCTAssertTrue(RegramContextMenuConfiguration.supportedItems.contains(.restrict))
    }
}
