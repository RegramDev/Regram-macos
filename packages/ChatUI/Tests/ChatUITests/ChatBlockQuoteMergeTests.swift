import AppKit
import ChatHistoryModel
import InputTextView
import InputView
import Postbox
import TelegramCore
import TelegramTheme
import TGUIKit
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    private func quoteTestMessage(peer: Peer, media: [Media], id: Int32, text: String, entities: [MessageTextEntity]) -> Message {
        var peers = SimpleDictionary<PeerId, Peer>()
        peers[peer.id] = peer
        return Message(stableId: UInt32(id), stableVersion: 0, id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: id),
                       globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_800_000_000,
                       flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: peer,
                       text: text, attributes: entities.isEmpty ? [] : [TextEntitiesMessageAttribute(entities: entities)], media: media, peers: peers,
                       associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    private func quoteTestFile(id: Int64) -> TelegramMediaFile {
        TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil,
                          resource: LocalFileMediaResource(fileId: id), previewRepresentations: [], videoThumbnails: [],
                          immediateThumbnailData: nil, mimeType: "application/octet-stream", size: 1_400_000,
                          attributes: [.FileName(fileName: "SafeErase.ipa")], alternativeRepresentations: [])
    }

    func testAdjacentCollapsedBlockQuotesSplitByBoldRenderAsOneCollapsibleBlockInFileCaption() throws {
        try cardContext { _, peer, interaction in
            let intro = "通过连接 Apple 的私有 SetupKit 框架，就地抹除 iPhone / iPad，且不升级 iOS。"
            let heading = "风险与限制"
            let parts = [
                "· ",
                "它会抹掉所有内容。",
                "请确保设备上没有任何需要保留的数据。\n· 仅在极少数设备和操作系统版本上观察到成功（上游：iPad mini A17 Pro）。",
                "不保证",
                "在其他设备上可用。\n· 目标设备必须处于“将另一台设备靠近”的动画屏幕。",
                "不会",
                "进行广播，因此在那里无法发现任何设备。\n· 设备会对认证进行限流。",
                "无法",
                "绕过激活锁，也不能替代 Apple 的官方恢复流程。"
            ]
            let boldParts: Set<Int> = [1, 3, 5, 7]
            let text = intro + "\n" + heading + "\n" + parts.joined()
            var entities: [MessageTextEntity] = [
                MessageTextEntity(range: 0 ..< intro.utf16.count, type: .BlockQuote(isCollapsed: false)),
                MessageTextEntity(range: 0 ..< intro.utf16.count, type: .Bold),
                MessageTextEntity(range: (intro.utf16.count + 1) ..< (intro.utf16.count + 1 + heading.utf16.count), type: .Bold)
            ]
            var cursor = intro.utf16.count + 1 + heading.utf16.count + 1
            for (index, part) in parts.enumerated() {
                let range = cursor ..< (cursor + part.utf16.count)
                entities.append(MessageTextEntity(range: range, type: .BlockQuote(isCollapsed: true)))
                if boldParts.contains(index) {
                    entities.append(MessageTextEntity(range: range, type: .Bold))
                }
                cursor = range.upperBound
            }

            let message = quoteTestMessage(peer: peer, media: [quoteTestFile(id: 501)], id: 501, text: text, entities: entities)
            let entry = ChatHistoryEntry.MessageEntry(message, message.index, false, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
            let caption = ChatCompactCaption.string(message, entry: entry, interaction: interaction, presentation: theme, incoming: true, bubbled: true)
            let ranges = FoldingTextLayout.breakString(caption)
            XCTAssertEqual(ranges.count, 3)

            let secondQuote = caption.attributedSubstring(from: ranges[2])
            XCTAssertTrue(secondQuote.string.hasPrefix("· 它会抹掉所有内容。"))
            XCTAssertTrue(secondQuote.string.contains("不保证"))
            XCTAssertTrue(secondQuote.string.contains("不会"))
            XCTAssertTrue(secondQuote.string.contains("无法"))

            var quoteRuns = 0
            secondQuote.enumerateAttribute(TextInputAttributes.quote, in: NSRange(location: 0, length: secondQuote.length), options: []) { value, _, _ in
                if let quote = value as? TextViewBlockQuoteData {
                    XCTAssertTrue(quote.collapsable)
                    quoteRuns += 1
                }
            }
            XCTAssertEqual(quoteRuns, 1)

            let nsQuote = secondQuote.string as NSString
            for boldText in ["它会抹掉所有内容。", "不保证", "不会", "无法绕过"] {
                let range = nsQuote.range(of: boldText)
                XCTAssertNotEqual(range.location, NSNotFound)
                let boldFlag = secondQuote.attribute(TextInputAttributes.bold, at: range.location, effectiveRange: nil) as? NSNumber
                XCTAssertEqual(boldFlag?.boolValue, true)
            }

            let item = try XCTUnwrap(ChatCompactAttachmentItem.make(CGSize(width: 460, height: 0), entry: entry, interaction: interaction, presentation: theme))
            let drawn = try XCTUnwrap(item.audioRow(width: 460, live: nil))
            let captionEntries = drawn.entries.filter { $0.suffix.hasPrefix("t") }
            XCTAssertEqual(captionEntries.count, 3)
            XCTAssertEqual(captionEntries.last?.text.fold?.canReveal, true)
        }
    }

    func testSeparateMixedAndUnsortedBlockQuotesPreserveExpectedBoundaries() throws {
        try cardContext { _, peer, interaction in
            let separatedText = "First quote\nSecond quote"
            let separatedEntities: [MessageTextEntity] = [
                MessageTextEntity(range: 0 ..< 11, type: .BlockQuote(isCollapsed: false)),
                MessageTextEntity(range: 12 ..< 24, type: .BlockQuote(isCollapsed: false))
            ]
            let separatedMessage = quoteTestMessage(peer: peer, media: [], id: 502, text: separatedText, entities: separatedEntities)
            let separatedEntry = ChatHistoryEntry.MessageEntry(separatedMessage, separatedMessage.index, false, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
            let separatedCaption = ChatCompactCaption.string(separatedMessage, entry: separatedEntry, interaction: interaction, presentation: theme, incoming: true, bubbled: true)
            XCTAssertEqual(FoldingTextLayout.breakString(separatedCaption).count, 2)

            let mixedText = "aaaabbbb"
            let mixedEntities: [MessageTextEntity] = [
                MessageTextEntity(range: 0 ..< 4, type: .BlockQuote(isCollapsed: false)),
                MessageTextEntity(range: 4 ..< 8, type: .BlockQuote(isCollapsed: true))
            ]
            let mixedMessage = quoteTestMessage(peer: peer, media: [], id: 503, text: mixedText, entities: mixedEntities)
            let mixedEntry = ChatHistoryEntry.MessageEntry(mixedMessage, mixedMessage.index, false, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
            let mixedCaption = ChatCompactCaption.string(mixedMessage, entry: mixedEntry, interaction: interaction, presentation: theme, incoming: true, bubbled: true)
            XCTAssertEqual(FoldingTextLayout.breakString(mixedCaption).count, 2)

            let unsortedText = "PartA PartB PartC"
            let unsortedEntities: [MessageTextEntity] = [
                MessageTextEntity(range: 12 ..< 17, type: .BlockQuote(isCollapsed: true)),
                MessageTextEntity(range: 0 ..< 6, type: .BlockQuote(isCollapsed: true)),
                MessageTextEntity(range: 6 ..< 12, type: .BlockQuote(isCollapsed: true)),
                MessageTextEntity(range: 6 ..< 11, type: .Bold)
            ]
            let unsortedMessage = quoteTestMessage(peer: peer, media: [], id: 504, text: unsortedText, entities: unsortedEntities)
            let unsortedEntry = ChatHistoryEntry.MessageEntry(unsortedMessage, unsortedMessage.index, false, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
            let unsortedCaption = ChatCompactCaption.string(unsortedMessage, entry: unsortedEntry, interaction: interaction, presentation: theme, incoming: true, bubbled: true)
            XCTAssertEqual(FoldingTextLayout.breakString(unsortedCaption).count, 1)
        }
    }
}
