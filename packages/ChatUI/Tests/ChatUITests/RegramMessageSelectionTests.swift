import XCTest
import ChatHistoryModel
import ChatModeTypes
import Postbox
import TelegramCore
@testable import ChatUI

final class RegramMessageSelectionTests: XCTestCase {
    private func makeUser(id: Int64) -> TelegramUser {
        TelegramUser(
            id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)),
            accessHash: nil,
            firstName: "User \(id)",
            lastName: nil,
            username: nil,
            phone: nil,
            photo: [],
            botInfo: nil,
            restrictionInfo: nil,
            flags: [],
            emojiStatus: nil,
            usernames: [],
            storiesHidden: nil,
            nameColor: nil,
            backgroundEmojiId: nil,
            profileColor: nil,
            profileBackgroundEmojiId: nil,
            subscriberCount: nil,
            verificationIconFileId: nil
        )
    }

    private func makeGroup(id: Int64 = 10) -> TelegramGroup {
        TelegramGroup(
            id: PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(id)),
            title: "Group",
            photo: [],
            participantCount: 5,
            role: .member,
            membership: .Member,
            flags: [],
            defaultBannedRights: nil,
            migrationReference: nil,
            creationDate: 0,
            version: 0
        )
    }

    private func makeChannel(id: Int64 = 20, broadcast: Bool = false, flags: TelegramChannelFlags = []) -> TelegramChannel {
        TelegramChannel(
            id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(id)),
            accessHash: nil,
            title: broadcast ? "Channel" : "Supergroup",
            username: nil,
            photo: [],
            creationDate: 0,
            version: 0,
            participationStatus: .member,
            info: broadcast ? .broadcast(.init(flags: [])) : .group(.init(flags: [])),
            flags: flags,
            restrictionInfo: nil,
            adminRights: nil,
            bannedRights: nil,
            defaultBannedRights: nil,
            usernames: [],
            storiesHidden: nil,
            nameColor: nil,
            backgroundEmojiId: nil,
            profileColor: nil,
            profileBackgroundEmojiId: nil,
            emojiStatus: nil,
            approximateBoostLevel: nil,
            subscriptionUntilDate: nil,
            verificationIconFileId: nil,
            sendPaidMessageStars: nil,
            linkedMonoforumId: nil
        )
    }

    private func makeMessage(
        peerId: PeerId,
        id: Int32,
        namespace: MessageId.Namespace = Namespaces.Message.Cloud,
        threadId: Int64? = nil,
        author: Peer?,
        media: [Media] = []
    ) -> Message {
        Message(
            stableId: UInt32(id),
            stableVersion: 1,
            id: MessageId(peerId: peerId, namespace: namespace, id: id),
            globallyUniqueId: nil,
            groupingKey: nil,
            groupInfo: nil,
            threadId: threadId,
            timestamp: 1_800_000_000 + id,
            flags: [.Incoming],
            tags: [],
            globalTags: [],
            localTags: [],
            customTags: [],
            forwardInfo: nil,
            author: author,
            text: "Message \(id)",
            attributes: [],
            media: media,
            peers: SimpleDictionary(),
            associatedMessages: SimpleDictionary(),
            associatedMessageIds: [],
            associatedMedia: [:],
            associatedThreadInfo: nil,
            associatedStories: [:]
        )
    }

    func testCanSelectMyMessagesOnlyInGroupsAndSupergroups() {
        let group = makeGroup()
        let supergroup = makeChannel(id: 21, broadcast: false)
        let broadcast = makeChannel(id: 22, broadcast: true)
        let monoforum = makeChannel(id: 23, broadcast: false, flags: [.isMonoforum])
        let user = makeUser(id: 99)

        XCTAssertTrue(RegramMessageSelectionPolicy.canSelectMyMessagesInGroup(peer: group, mode: .history, isLogInteraction: false, disableSelectAbility: false))
        XCTAssertTrue(RegramMessageSelectionPolicy.canSelectMyMessagesInGroup(peer: supergroup, mode: .history, isLogInteraction: false, disableSelectAbility: false))
        XCTAssertTrue(RegramMessageSelectionPolicy.canSelectMyMessagesInGroup(peer: supergroup, mode: .thread(mode: .topic(origin: MessageId(peerId: supergroup.id, namespace: Namespaces.Message.Cloud, id: 10))), isLogInteraction: false, disableSelectAbility: false))
        XCTAssertFalse(RegramMessageSelectionPolicy.canSelectMyMessagesInGroup(peer: broadcast, mode: .history, isLogInteraction: false, disableSelectAbility: false))
        XCTAssertFalse(RegramMessageSelectionPolicy.canSelectMyMessagesInGroup(peer: monoforum, mode: .history, isLogInteraction: false, disableSelectAbility: false))
        XCTAssertFalse(RegramMessageSelectionPolicy.canSelectMyMessagesInGroup(peer: user, mode: .history, isLogInteraction: false, disableSelectAbility: false))
        XCTAssertFalse(RegramMessageSelectionPolicy.canSelectMyMessagesInGroup(peer: group, mode: .history, isLogInteraction: true, disableSelectAbility: false))
        XCTAssertFalse(RegramMessageSelectionPolicy.canSelectMyMessagesInGroup(peer: group, mode: .history, isLogInteraction: false, disableSelectAbility: true))
        XCTAssertFalse(RegramMessageSelectionPolicy.canSelectMyMessagesInGroup(peer: group, mode: .scheduled, isLogInteraction: false, disableSelectAbility: false))
        XCTAssertFalse(RegramMessageSelectionPolicy.canSelectMyMessagesInGroup(peer: group, mode: .pinned, isLogInteraction: false, disableSelectAbility: false))
    }

    func testFilterSelectableMessagesExcludesMigratedPeerOtherAuthorsActionsAndThreadRoot() {
        let supergroup = makeChannel(id: 21, broadcast: false)
        let migratedGroup = makeGroup(id: 10)
        let selfUser = makeUser(id: 1)
        let otherUser = makeUser(id: 2)
        let rootId = MessageId(peerId: supergroup.id, namespace: Namespaces.Message.Cloud, id: 500)

        let messages: [Message] = [
            makeMessage(peerId: supergroup.id, id: 1, threadId: 500, author: selfUser),
            makeMessage(peerId: supergroup.id, id: 2, threadId: 500, author: selfUser),
            makeMessage(peerId: supergroup.id, id: 500, threadId: 500, author: selfUser),
            makeMessage(peerId: supergroup.id, id: 3, threadId: 600, author: selfUser),
            makeMessage(peerId: supergroup.id, id: 4, threadId: 500, author: otherUser),
            makeMessage(peerId: migratedGroup.id, id: 5, threadId: 500, author: selfUser),
            makeMessage(peerId: supergroup.id, id: 6, namespace: Namespaces.Message.Local, threadId: 500, author: selfUser),
            makeMessage(peerId: supergroup.id, id: 7, threadId: 500, author: selfUser, media: [TelegramMediaAction(action: .groupCreated(title: "G"))])
        ]

        let filtered = RegramMessageSelectionPolicy.filterSelectableMessages(
            messages,
            peerId: supergroup.id,
            authorId: selfUser.id,
            threadId: 500,
            excludedMessageId: rootId
        )

        XCTAssertEqual(filtered.map(\.id.id), [1, 2])
    }

    func testSearchFromPeerIdRespectsChatTypeAndAnonymousPosts() {
        let group = makeGroup(id: 10)
        let supergroup = makeChannel(id: 21, broadcast: false)
        let user = makeUser(id: 99)
        let selfUser = makeUser(id: 1)

        XCTAssertEqual(RegramMessageSelectionPolicy.searchFromPeerId(chatPeerId: group.id, authorId: selfUser.id), selfUser.id)
        XCTAssertEqual(RegramMessageSelectionPolicy.searchFromPeerId(chatPeerId: supergroup.id, authorId: selfUser.id), selfUser.id)
        XCTAssertNil(RegramMessageSelectionPolicy.searchFromPeerId(chatPeerId: supergroup.id, authorId: supergroup.id))
        XCTAssertNil(RegramMessageSelectionPolicy.searchFromPeerId(chatPeerId: user.id, authorId: selfUser.id))
    }
}
