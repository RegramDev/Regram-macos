import Postbox
import RezaCore
import TelegramCore
import XCTest
@testable import NotificationsCore

final class RegramKeywordMonitorListenerTests: XCTestCase {
    func testKeywordMonitorPayloadRoundTripPreservesMessageAndThreadIds() {
        let peerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(1_234_567_890))
        let messageId = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 42)
        let accountId = AccountRecordId(rawValue: 99)

        let info = keywordMonitorUserInfo(accountId: accountId, messageId: messageId, threadId: 777, timestamp: 1_700_000_000)

        XCTAssertTrue(isKeywordMonitorNotification(info))
        XCTAssertEqual(info["accountId"] as? Int64, 99)
        XCTAssertEqual(getNotificationMessageId(userInfo: info, for: "reply"), messageId)
        XCTAssertEqual(notificationPeerId(info), peerId)
        XCTAssertEqual(keywordMonitorThreadId(info), 777)

        let withoutThread = keywordMonitorUserInfo(accountId: accountId, messageId: messageId, threadId: nil, timestamp: 1_700_000_000)
        XCTAssertTrue(isKeywordMonitorNotification(withoutThread))
        XCTAssertNil(keywordMonitorThreadId(withoutThread))
        XCTAssertFalse(isKeywordMonitorNotification(["accountId": Int64(1)]))
    }

    func testDeduplicatorEvictsOldestEntryAtCapacity() {
        var dedup = KeywordMonitorDeduplicator(maximumEntries: 3)
        XCTAssertTrue(dedup.record("a"))
        XCTAssertFalse(dedup.record("a"))
        XCTAssertTrue(dedup.record("b"))
        XCTAssertTrue(dedup.record("c"))
        XCTAssertTrue(dedup.record("d"))

        XCTAssertFalse(dedup.contains("a"))
        XCTAssertTrue(dedup.contains("b"))
        XCTAssertTrue(dedup.contains("c"))
        XCTAssertTrue(dedup.contains("d"))
    }

    func testEvaluationPolicyMonitorsMutedGroupsByDefaultAndRespectsFilters() {
        let rule = RGKeywordMonitorRule(keyword: "deal")
        let defaultConfig = RGKeywordMonitorConfig(enabled: true, rules: [rule])

        XCTAssertTrue(keywordMonitorShouldEvaluate(
            isIncoming: true,
            isOwnAuthor: false,
            isImported: false,
            wasScheduled: false,
            isMuted: true,
            peerKind: .supergroup,
            config: defaultConfig
        ))
        XCTAssertTrue(keywordMonitorShouldEvaluate(
            isIncoming: true,
            isOwnAuthor: false,
            isImported: false,
            wasScheduled: false,
            isMuted: false,
            peerKind: .group,
            config: defaultConfig
        ))
        XCTAssertFalse(keywordMonitorShouldEvaluate(
            isIncoming: true,
            isOwnAuthor: false,
            isImported: false,
            wasScheduled: false,
            isMuted: false,
            peerKind: .channel,
            config: defaultConfig
        ))
        XCTAssertFalse(keywordMonitorShouldEvaluate(
            isIncoming: true,
            isOwnAuthor: false,
            isImported: false,
            wasScheduled: false,
            isMuted: false,
            peerKind: .privateChat,
            config: defaultConfig
        ))
        XCTAssertFalse(keywordMonitorShouldEvaluate(
            isIncoming: false,
            isOwnAuthor: true,
            isImported: false,
            wasScheduled: false,
            isMuted: false,
            peerKind: .supergroup,
            config: defaultConfig
        ))
        XCTAssertFalse(keywordMonitorShouldEvaluate(
            isIncoming: true,
            isOwnAuthor: true,
            isImported: false,
            wasScheduled: false,
            isMuted: false,
            peerKind: .supergroup,
            config: defaultConfig
        ))
        XCTAssertFalse(keywordMonitorShouldEvaluate(
            isIncoming: true,
            isOwnAuthor: false,
            isImported: true,
            wasScheduled: false,
            isMuted: false,
            peerKind: .supergroup,
            config: defaultConfig
        ))

        var ignoreMutedConfig = defaultConfig
        ignoreMutedConfig.ignoreMutedChats = true
        XCTAssertFalse(keywordMonitorShouldEvaluate(
            isIncoming: true,
            isOwnAuthor: false,
            isImported: false,
            wasScheduled: false,
            isMuted: true,
            peerKind: .supergroup,
            config: ignoreMutedConfig
        ))

        var channelsConfig = defaultConfig
        channelsConfig.chatScope = .groupsAndChannels
        XCTAssertTrue(keywordMonitorShouldEvaluate(
            isIncoming: true,
            isOwnAuthor: false,
            isImported: false,
            wasScheduled: false,
            isMuted: true,
            peerKind: .channel,
            config: channelsConfig
        ))
        XCTAssertFalse(keywordMonitorShouldEvaluate(
            isIncoming: true,
            isOwnAuthor: false,
            isImported: false,
            wasScheduled: false,
            isMuted: false,
            peerKind: .privateChat,
            config: channelsConfig
        ))

        var allChatsConfig = defaultConfig
        allChatsConfig.chatScope = .allChats
        allChatsConfig.ignoreOwnMessages = false
        XCTAssertTrue(keywordMonitorShouldEvaluate(
            isIncoming: false,
            isOwnAuthor: true,
            isImported: false,
            wasScheduled: false,
            isMuted: false,
            peerKind: .privateChat,
            config: allChatsConfig
        ))
    }

    func testAlertDecisionSilencesActiveChatAndMasksLockedScreen() {
        let config = RGKeywordMonitorConfig(
            enabled: true,
            rules: [RGKeywordMonitorRule(keyword: "urgent")],
            ignoreActiveChat: true,
            systemNotification: true,
            inAppBanner: true,
            sound: true
        )

        let normal = keywordMonitorAlertDecision(isActiveChatFocused: false, screenIsLocked: false, config: config)
        XCTAssertEqual(normal, KeywordMonitorAlertDecision(systemNotification: true, inAppBanner: true, playSound: true))

        let focused = keywordMonitorAlertDecision(isActiveChatFocused: true, screenIsLocked: false, config: config)
        XCTAssertEqual(focused, KeywordMonitorAlertDecision(systemNotification: false, inAppBanner: false, playSound: false))

        let locked = keywordMonitorAlertDecision(isActiveChatFocused: true, screenIsLocked: true, config: config)
        XCTAssertEqual(locked, KeywordMonitorAlertDecision(systemNotification: true, inAppBanner: false, playSound: false))

        var alwaysNotify = config
        alwaysNotify.ignoreActiveChat = false
        alwaysNotify.sound = false
        let focusedAllowed = keywordMonitorAlertDecision(isActiveChatFocused: true, screenIsLocked: false, config: alwaysNotify)
        XCTAssertEqual(focusedAllowed, KeywordMonitorAlertDecision(systemNotification: true, inAppBanner: true, playSound: false))
    }
}
