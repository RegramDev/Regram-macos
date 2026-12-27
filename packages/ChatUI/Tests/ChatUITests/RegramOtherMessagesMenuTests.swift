import XCTest
import ChatHistoryModel
import ChatModeTypes
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
@testable import ChatUI

final class RegramOtherMessagesMenuTests: XCTestCase {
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
            participantCount: 4,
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
        id: Int32 = 100,
        namespace: MessageId.Namespace = Namespaces.Message.Cloud,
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
            threadId: nil,
            timestamp: 1_800_000_000,
            flags: [.Incoming],
            tags: [],
            globalTags: [],
            localTags: [],
            customTags: [],
            forwardInfo: nil,
            author: author,
            text: "Hello",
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

    func testOtherMessagesAuthorEligibilityAcrossChatAndMessageTypes() {
        let author = makeUser(id: 42)
        let placeholderAuthor = makeUser(id: 0)
        let group = makeGroup()
        let supergroup = makeChannel(id: 21, broadcast: false)
        let broadcast = makeChannel(id: 22, broadcast: true)
        let monoforum = makeChannel(id: 23, broadcast: false, flags: [.isMonoforum])
        let privateUser = makeUser(id: 99)

        let groupMessage = makeMessage(peerId: group.id, author: author)
        XCTAssertEqual(
            regramOtherMessagesAuthor(message: groupMessage, peer: group, mode: .history, chatLocation: .peer(group.id), isLogInteraction: false)?.id,
            author.id
        )

        let supergroupMessage = makeMessage(peerId: supergroup.id, author: author)
        XCTAssertEqual(
            regramOtherMessagesAuthor(message: supergroupMessage, peer: supergroup, mode: .history, chatLocation: .peer(supergroup.id), isLogInteraction: false)?.id,
            author.id
        )

        let threadLocation = ChatLocation.thread(ChatReplyThreadMessage(
            peerId: supergroup.id,
            threadId: 500,
            channelMessageId: nil,
            isChannelPost: false,
            isForumPost: true,
            isMonoforumPost: false,
            maxMessage: nil,
            maxReadIncomingMessageId: nil,
            maxReadOutgoingMessageId: nil,
            unreadCount: 0,
            initialFilledHoles: IndexSet(),
            initialAnchor: .automatic,
            isNotAvailable: false
        ))
        XCTAssertEqual(
            regramOtherMessagesAuthor(message: supergroupMessage, peer: supergroup, mode: .thread(mode: .topic(origin: MessageId(peerId: supergroup.id, namespace: Namespaces.Message.Cloud, id: 500))), chatLocation: threadLocation, isLogInteraction: false)?.id,
            author.id
        )

        let rootPost = makeMessage(peerId: supergroup.id, id: 500, author: author)
        XCTAssertNil(
            regramOtherMessagesAuthor(message: rootPost, peer: supergroup, mode: .thread(mode: .comments(origin: rootPost.id)), chatLocation: threadLocation, isLogInteraction: false)
        )

        XCTAssertNil(regramOtherMessagesAuthor(message: makeMessage(peerId: broadcast.id, author: author), peer: broadcast, mode: .history, chatLocation: .peer(broadcast.id), isLogInteraction: false))
        XCTAssertNil(regramOtherMessagesAuthor(message: makeMessage(peerId: privateUser.id, author: author), peer: privateUser, mode: .history, chatLocation: .peer(privateUser.id), isLogInteraction: false))
        XCTAssertNil(regramOtherMessagesAuthor(message: makeMessage(peerId: monoforum.id, author: author), peer: monoforum, mode: .history, chatLocation: .peer(monoforum.id), isLogInteraction: false))
        XCTAssertNil(regramOtherMessagesAuthor(message: groupMessage, peer: group, mode: .history, chatLocation: .peer(group.id), isLogInteraction: true))
        XCTAssertNil(regramOtherMessagesAuthor(message: groupMessage, peer: group, mode: .scheduled, chatLocation: .peer(group.id), isLogInteraction: false))
        XCTAssertNil(regramOtherMessagesAuthor(message: groupMessage, peer: group, mode: .pinned, chatLocation: .peer(group.id), isLogInteraction: false))
        XCTAssertNil(regramOtherMessagesAuthor(message: groupMessage, peer: group, mode: .preview, chatLocation: .peer(group.id), isLogInteraction: false))
        XCTAssertNil(regramOtherMessagesAuthor(message: makeMessage(peerId: group.id, author: nil), peer: group, mode: .history, chatLocation: .peer(group.id), isLogInteraction: false))
        XCTAssertNil(regramOtherMessagesAuthor(message: makeMessage(peerId: group.id, author: placeholderAuthor), peer: group, mode: .history, chatLocation: .peer(group.id), isLogInteraction: false))
        XCTAssertNil(regramOtherMessagesAuthor(message: makeMessage(peerId: group.id, author: author, media: [TelegramMediaAction(action: .groupCreated(title: "Group"))]), peer: group, mode: .history, chatLocation: .peer(group.id), isLogInteraction: false))
        XCTAssertNil(regramOtherMessagesAuthor(message: makeMessage(peerId: group.id, namespace: Namespaces.Message.EphemeralLocal, author: author), peer: group, mode: .history, chatLocation: .peer(group.id), isLogInteraction: false))
    }

    func testChatHeaderSearchStateEqualityDistinguishesTargetPeer() {
        let userA = makeUser(id: 1)
        let userB = makeUser(id: 2)
        let location = ChatLocation.peer(makeGroup().id)
        let interactions = ChatSearchInteractions(jump: { _ in }, results: { _ in }, calendarAction: { _ in }, cancel: {}, searchRequest: { _, _, _, _ in .single(([], nil, 0)) })

        let searchA = ChatHeaderState.Value.search(interactions, userA, nil, nil, nil, location)
        let searchASame = ChatHeaderState.Value.search(interactions, userA, nil, nil, nil, location)
        let searchB = ChatHeaderState.Value.search(interactions, userB, nil, nil, nil, location)
        let searchNone = ChatHeaderState.Value.search(interactions, nil, nil, nil, nil, location)

        XCTAssertEqual(searchA, searchASame)
        XCTAssertNotEqual(searchA, searchB)
        XCTAssertNotEqual(searchA, searchNone)
    }
}
