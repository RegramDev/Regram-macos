import XCTest
import Postbox
import TelegramCore
@testable import ChatUI

final class RegramForceForwardTests: XCTestCase {
    private func makeMessage(
        id: Int32,
        peerNamespace: PeerId.Namespace = Namespaces.Peer.CloudChannel,
        text: String = "hello",
        groupingKey: Int64? = nil,
        flags: MessageFlags = [],
        attributes: [MessageAttribute] = [],
        media: [Media] = []
    ) -> Message {
        let peerId = PeerId(namespace: peerNamespace, id: ._internalFromInt64Value(100))
        return Message(
            stableId: UInt32(id),
            stableVersion: 1,
            id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id),
            globallyUniqueId: nil,
            groupingKey: groupingKey,
            groupInfo: nil,
            threadId: nil,
            timestamp: 1000 + id,
            flags: flags,
            tags: [],
            globalTags: [],
            localTags: [],
            customTags: [],
            forwardInfo: nil,
            author: nil,
            text: text,
            attributes: attributes,
            media: media,
            peers: SimpleDictionary(),
            associatedMessages: SimpleDictionary(),
            associatedMessageIds: [],
            associatedMedia: [:],
            associatedThreadInfo: nil,
            associatedStories: [:]
        )
    }

    func testFilterExcludesSecretSelfDestructingFailedAndSecretChatMessages() {
        let normal = makeMessage(id: 1, text: "Protected post")
        let autoremove = makeMessage(id: 2, text: "Ephemeral", attributes: [AutoremoveTimeoutMessageAttribute(timeout: 60, countdownBeginTime: nil)])
        let autoclear = makeMessage(id: 3, text: "View once", attributes: [AutoclearTimeoutMessageAttribute(timeout: 10, countdownBeginTime: nil)])
        let failed = makeMessage(id: 4, text: "Failed", flags: [.Failed])
        let secretChat = makeMessage(id: 5, peerNamespace: Namespaces.Peer.SecretChat, text: "Secret")
        let empty = makeMessage(id: 6, text: "")

        let filtered = regramFilterForceForwardableMessages([normal, autoremove, autoclear, failed, secretChat, empty])
        XCTAssertEqual(filtered.map(\.message.id.id), [1])
    }

    func testBuildEnqueuePreservesEntitiesSpoilersAndAlbumGrouping() {
        let entities = TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 0..<4, type: .Bold)])
        let media = TelegramMediaContact(firstName: "A", lastName: "B", phoneNumber: "+1", peerId: nil, vCardData: nil)
        let first = makeMessage(id: 1, text: "Bold caption", groupingKey: 777, attributes: [entities, MediaSpoilerMessageAttribute()], media: [media])
        let second = makeMessage(id: 2, text: "", groupingKey: 777, media: [media])
        let items = regramFilterForceForwardableMessages([first, second])
        let materialized: [(RegramForceForwardItem, AnyMediaReference?)] = items.map { ($0, .standalone(media: media)) }
        let built = regramBuildForceForwardEnqueueMessages(materialized: materialized, comment: nil, threadId: 42)
        XCTAssertEqual(built.skippedMediaCount, 0)
        XCTAssertEqual(built.messages.count, 2)
        guard case let .message(text1, attrs1, _, _, thread1, _, _, group1, _, _) = built.messages[0],
              case let .message(_, _, _, _, thread2, _, _, group2, _, _) = built.messages[1] else {
            return XCTFail("Expected enqueued messages")
        }
        XCTAssertEqual(text1, "Bold caption")
        XCTAssertEqual(thread1, 42)
        XCTAssertEqual(thread2, 42)
        XCTAssertNotNil(group1)
        XCTAssertEqual(group1, group2)
        XCTAssertTrue(attrs1.contains(where: { $0 is TextEntitiesMessageAttribute }))
        XCTAssertTrue(attrs1.contains(where: { $0 is MediaSpoilerMessageAttribute }))
    }
}
