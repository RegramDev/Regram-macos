import AppKit
import ChatHistoryModel
import InlineStickerLayer
import InputView
import LoomUI
import Postbox
import RezaCore
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    private func customEmojiCaptionMessage(peer: Peer, media: [Media], id: Int32, group: MessageGroupInfo? = nil, text: String, entities: [MessageTextEntity]) -> Message {
        var peers = SimpleDictionary<PeerId, Peer>()
        peers[peer.id] = peer
        return Message(stableId: UInt32(id), stableVersion: 0, id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: id),
                       globallyUniqueId: nil, groupingKey: group.map { Int64($0.stableId) }, groupInfo: group, threadId: nil, timestamp: 1_800_000_000,
                       flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: peer,
                       text: text, attributes: entities.isEmpty ? [] : [TextEntitiesMessageAttribute(entities: entities)], media: media, peers: peers,
                       associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    private func captionTestFile(id: Int64, music: Bool = false) -> TelegramMediaFile {
        var attributes: [TelegramMediaFileAttribute] = [.FileName(fileName: music ? "track.mp3" : "WCDuoGlass.deb")]
        if music {
            attributes.append(.Audio(isVoice: false, duration: 12, title: "Track", performer: "Artist", waveform: nil))
        }
        return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil,
                                 resource: LocalFileMediaResource(fileId: id), previewRepresentations: [], videoThumbnails: [],
                                 immediateThumbnailData: nil, mimeType: music ? "audio/mpeg" : "application/octet-stream", size: 686_490,
                                 attributes: attributes, alternativeRepresentations: [])
    }

    func testCustomEmojiInGroupedFileCaptionPreservesDistinctEmojiIds() throws {
        try cardContext { _, peer, interaction in
            let size = CGSize(width: 460, height: 0)
            let group = MessageGroupInfo(stableId: 42)
            let text = "📦 WCDuoGlass\n👤 By QQ18288\n🔗 https://github.com/example"
            let ns = text as NSString
            let entities: [MessageTextEntity] = [
                MessageTextEntity(range: ns.range(of: "📦").lowerBound ..< ns.range(of: "📦").upperBound, type: .CustomEmoji(stickerPack: nil, fileId: 1001)),
                MessageTextEntity(range: ns.range(of: "👤").lowerBound ..< ns.range(of: "👤").upperBound, type: .CustomEmoji(stickerPack: nil, fileId: 1002)),
                MessageTextEntity(range: ns.range(of: "🔗").lowerBound ..< ns.range(of: "🔗").upperBound, type: .CustomEmoji(stickerPack: nil, fileId: 1003)),
                MessageTextEntity(range: ns.range(of: "https://github.com/example").lowerBound ..< ns.range(of: "https://github.com/example").upperBound, type: .Url)
            ]
            let first = customEmojiCaptionMessage(peer: peer, media: [captionTestFile(id: 1)], id: 1, group: group, text: "", entities: [])
            let second = customEmojiCaptionMessage(peer: peer, media: [captionTestFile(id: 2)], id: 2, group: group, text: text, entities: entities)
            let entry = ChatHistoryEntry.groupedPhotos([
                .MessageEntry(first, first.index, false, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init()),
                .MessageEntry(second, second.index, false, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
            ], groupInfo: group)
            let item = try XCTUnwrap(ChatCompactGroupedAudioItem.make(size, entry: entry, interaction: interaction, presentation: theme))
            let host = try XCTUnwrap(item.caption?.host)
            XCTAssertEqual(host.emojis.count, 3)
            XCTAssertTrue(host.emojis.contains { $0.id.contains(":e:1001:") })
            XCTAssertTrue(host.emojis.contains { $0.id.contains(":e:1002:") })
            XCTAssertTrue(host.emojis.contains { $0.id.contains(":e:1003:") })
            let drawn = try XCTUnwrap(item.audioRow(width: size.width, live: nil))
            XCTAssertTrue(drawn.families.contains(.richText))
            XCTAssertTrue(drawn.families.contains(.links))
            let registry = LoomHostText()
            let images = ChatLoomBubbleImages()
            guard case let .registered(registered) = drawn.admit(key: 1, prefix: "g", palette: 0, registry: registry, images: images,
                                                                 shape: .direct, remainingEntries: 16, remainingCost: 1_000_000) else {
                XCTFail("grouped audio caption with custom emojis should admit")
                return
            }
            let admitted = try XCTUnwrap(registry.layout("g.t"))
            XCTAssertEqual(admitted.emojis.count, 3)
            XCTAssertEqual(admitted.links.count, 1)
            XCTAssertFalse(registered.links.isEmpty)
        }
    }

    func testCustomEmojiInMusicCaptionPreservesDistinctEmojiIds() throws {
        try cardContext { _, peer, interaction in
            let size = CGSize(width: 460, height: 0)
            let text = "🎵 Track One\n✨ Bonus"
            let ns = text as NSString
            let entities: [MessageTextEntity] = [
                MessageTextEntity(range: ns.range(of: "🎵").lowerBound ..< ns.range(of: "🎵").upperBound, type: .CustomEmoji(stickerPack: nil, fileId: 2001)),
                MessageTextEntity(range: ns.range(of: "✨").lowerBound ..< ns.range(of: "✨").upperBound, type: .CustomEmoji(stickerPack: nil, fileId: 2002))
            ]
            let message = customEmojiCaptionMessage(peer: peer, media: [captionTestFile(id: 3, music: true)], id: 3, text: text, entities: entities)
            let entry = ChatHistoryEntry.MessageEntry(message, message.index, false, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
            let item = try XCTUnwrap(ChatCompactMediaAudioItem.make(size, entry: entry, interaction: interaction, presentation: theme))
            let host = try XCTUnwrap(item.caption?.host)
            XCTAssertEqual(host.emojis.count, 2)
            XCTAssertTrue(host.emojis.contains { $0.id.contains(":e:2001:") })
            XCTAssertTrue(host.emojis.contains { $0.id.contains(":e:2002:") })
        }
    }

    func testCustomEmojiInSingleFileCaptionPreservesDistinctEmojiIdsAndLinks() throws {
        try cardContext { _, peer, interaction in
            let size = CGSize(width: 460, height: 0)
            let text = "📦 WCDuoGlass\n👤 By QQ18288\n🔗 https://github.com/example"
            let ns = text as NSString
            let entities: [MessageTextEntity] = [
                MessageTextEntity(range: ns.range(of: "📦").lowerBound ..< ns.range(of: "📦").upperBound, type: .CustomEmoji(stickerPack: nil, fileId: 4001)),
                MessageTextEntity(range: ns.range(of: "👤").lowerBound ..< ns.range(of: "👤").upperBound, type: .CustomEmoji(stickerPack: nil, fileId: 4002)),
                MessageTextEntity(range: ns.range(of: "🔗").lowerBound ..< ns.range(of: "🔗").upperBound, type: .CustomEmoji(stickerPack: nil, fileId: 4003)),
                MessageTextEntity(range: ns.range(of: "https://github.com/example").lowerBound ..< ns.range(of: "https://github.com/example").upperBound, type: .Url)
            ]
            let message = customEmojiCaptionMessage(peer: peer, media: [captionTestFile(id: 4)], id: 4, text: text, entities: entities)
            let entry = ChatHistoryEntry.MessageEntry(message, message.index, false, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
            let item = try XCTUnwrap(ChatCompactAttachmentItem.make(size, entry: entry, interaction: interaction, presentation: theme))
            let host = try XCTUnwrap(item.caption?.host)
            XCTAssertEqual(host.emojis.count, 3)
            XCTAssertTrue(host.emojis.contains { $0.id.contains(":e:4001:") })
            XCTAssertTrue(host.emojis.contains { $0.id.contains(":e:4002:") })
            XCTAssertTrue(host.emojis.contains { $0.id.contains(":e:4003:") })
            let drawn = try XCTUnwrap(item.audioRow(width: size.width, live: nil))
            let registry = LoomHostText()
            let images = ChatLoomBubbleImages()
            guard case .registered = drawn.admit(key: 2, prefix: "a", palette: 0, registry: registry, images: images,
                                                 shape: .direct, remainingEntries: 16, remainingCost: 1_000_000) else {
                XCTFail("single file caption with custom emojis should admit")
                return
            }
            let admitted = try XCTUnwrap(registry.layout("a.t"))
            XCTAssertEqual(admitted.emojis.count, 3)
            XCTAssertEqual(admitted.links.count, 1)
        }
    }
}

final class ChatCompactCaptionEmojiTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    func testPlainValuesAndPollStrippedRestoreFallbackEmojiInsteadOfClown() {
        let source = NSMutableAttributedString(string: "📦 WCDuoGlass\n👤 By QQ18288\n🔗 https://github.com",
                                               attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.white])
        let ns = source.string as NSString
        let entities: [MessageTextEntity] = [
            MessageTextEntity(range: ns.range(of: "📦").lowerBound ..< ns.range(of: "📦").upperBound, type: .CustomEmoji(stickerPack: nil, fileId: 3001)),
            MessageTextEntity(range: ns.range(of: "👤").lowerBound ..< ns.range(of: "👤").upperBound, type: .CustomEmoji(stickerPack: nil, fileId: 3002)),
            MessageTextEntity(range: ns.range(of: "🔗").lowerBound ..< ns.range(of: "🔗").upperBound, type: .CustomEmoji(stickerPack: nil, fileId: 3003))
        ]
        InlineStickerItem.apply(to: source, associatedMedia: [:], entities: entities, isPremium: true)
        XCTAssertTrue(source.string.contains(clown))

        let pangu = RGFeaturePangu.transform(source)
        let rich = ChatCompactRichBody(pangu, width: 320, selectText: .selectedTextBackgroundColor, strokeLinks: false, mayItems: true, spoilerColor: .gray, spoilerRevealed: true)
        XCTAssertEqual(rich?.host.emojis.count, 3)

        let plain = ChatCompactTextLayout.plainValues(source, keeping: ChatLoomTextBubble.AttributeKeys.vouched([.links, .entities]))
        XCTAssertEqual(plain.string, "📦 WCDuoGlass\n👤 By QQ18288\n🔗 https://github.com")
        XCTAssertFalse(plain.string.contains(clown))
        XCTAssertFalse(plain.containsAttribute(TextInputAttributes.embedded))

        let stripped = ChatCompactPollCard.stripped(source)
        XCTAssertEqual(stripped.string, "📦 WCDuoGlass\n👤 By QQ18288\n🔗 https://github.com")
        XCTAssertFalse(stripped.string.contains(clown))
        XCTAssertFalse(stripped.containsAttribute(TextInputAttributes.embedded))
    }
}
