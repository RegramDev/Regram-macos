import XCTest
import ChatHistoryModel
import ChatModeTypes
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import TelegramCore
import TelegramTheme
import TelegramUtils
@testable import ChatUI

final class ChatCompactMarkupSupportTests: XCTestCase {
    private let botId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(7_857_803_525))

    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
        TelegramUtilsHooks.install(.init(animationsAreLite: { false }, isLite: { _ in false }, peerTitle: { $0.displayTitle }, peerLetters: { _ in [] }, peerIsForum: { _ in false }, peerCompactTitle: { _ in "" }, repliesPeerId: { .init(0) }))
    }

    private func entry(_ buttons: [ReplyMarkupButton]) -> (Message, ChatHistoryEntry) {
        let markup = ReplyMarkupMessageAttribute(rows: [ReplyMarkupRow(buttons: buttons)], flags: [.inline], placeholder: nil)
        let message = Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: botId, namespace: Namespaces.Message.Cloud, id: 3_877_785),
                              globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_700_000_000,
                              flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil,
                              author: nil, text: "A licensed casino is now on Telegram\n\nTry it", attributes: [markup], media: [], peers: SimpleDictionary(),
                              associatedMessages: .init(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        return (message, .MessageEntry(message, message.index, true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init()))
    }

    func testStyledButtonWithACustomEmojiIconStaysDrawable() throws {
        let styled = ReplyMarkupButton(title: "Tonplay", titleWhenForwarded: nil, action: .url("https://telegram.me/tonplay/dapp"),
                                       style: ReplyMarkupButton.Style(color: .primary, iconFileId: 5_368_324_170_671_202_286))
        let (message, entry) = entry([styled])
        XCTAssertTrue(ChatCompactChrome.markupSupported(message))
        let first = ChatCompactChrome.markupSource(message, entry: entry, presentation: theme, isIncoming: false)
        XCTAssertTrue(first.supported)
        XCTAssertEqual(first.source?.rows.first?.count, 1)
        let rebuilt = ChatCompactChrome.markupSource(message, entry: entry, presentation: theme, isIncoming: false)
        XCTAssertTrue(rebuilt.supported)
        XCTAssertEqual(rebuilt.source?.rows.first?.first?.title.string, clown_space + "Tonplay")
        let layout = try XCTUnwrap(rebuilt.source.flatMap { ChatCompactChrome.markup($0, width: 280, scale: 2) })
        XCTAssertEqual(layout.rows.first?.count, 1)
    }

    func testSuggestedPostCommandsStayOutsideTheDrawnKeyboard() {
        let command = ReplyMarkupButton(title: "Approve", titleWhenForwarded: nil, action: .url(SuggestedPostMessageAttribute.commandApprove), style: nil)
        let (message, _) = entry([command])
        XCTAssertFalse(ChatCompactChrome.markupSupported(message))
    }

    func testBlankWhitespaceAndEmptyInlineButtonsStayDrawable() throws {
        let row0 = ReplyMarkupRow(buttons: [
            ReplyMarkupButton(title: "⬅️ 后退 3 页", titleWhenForwarded: nil, action: .callback(requiresPassword: false, data: MemoryBuffer(data: Data([1]))), style: nil),
            ReplyMarkupButton(title: " ", titleWhenForwarded: nil, action: .callback(requiresPassword: false, data: MemoryBuffer(data: Data([2]))), style: nil),
            ReplyMarkupButton(title: "前进 3 页 ➡️", titleWhenForwarded: nil, action: .callback(requiresPassword: false, data: MemoryBuffer(data: Data([3]))), style: nil)
        ])
        let row1 = ReplyMarkupRow(buttons: [
            ReplyMarkupButton(title: "", titleWhenForwarded: nil, action: .callback(requiresPassword: false, data: MemoryBuffer(data: Data([4]))), style: nil),
            ReplyMarkupButton(title: "\u{200B}", titleWhenForwarded: nil, action: .callback(requiresPassword: false, data: MemoryBuffer(data: Data([5]))), style: nil),
            ReplyMarkupButton(title: "❌关闭页面", titleWhenForwarded: nil, action: .callback(requiresPassword: false, data: MemoryBuffer(data: Data([6]))), style: nil)
        ])
        let markup = ReplyMarkupMessageAttribute(rows: [row0, row1], flags: [.inline], placeholder: nil)
        let message = Message(stableId: 2, stableVersion: 0, id: MessageId(peerId: botId, namespace: Namespaces.Message.Cloud, id: 3_877_786),
                              globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_700_000_000,
                              flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil,
                              author: nil, text: "请选择测试后端:", attributes: [markup], media: [], peers: SimpleDictionary(),
                              associatedMessages: .init(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        let entry = ChatHistoryEntry.MessageEntry(message, message.index, true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
        let source = ChatCompactChrome.markupSource(message, entry: entry, presentation: theme, isIncoming: true)
        XCTAssertTrue(source.supported)
        let layout = try XCTUnwrap(source.source.flatMap { ChatCompactChrome.markup($0, width: 280, scale: 2) })
        XCTAssertEqual(layout.rows.count, 2)
        XCTAssertNotNil(layout.rows[0][0].text)
        XCTAssertNil(layout.rows[0][1].text)
        XCTAssertNotNil(layout.rows[0][2].text)
        XCTAssertNil(layout.rows[1][0].text)
        XCTAssertNil(layout.rows[1][1].text)
        XCTAssertNotNil(layout.rows[1][2].text)

        for pressable in [false, true] {
            var families: ChatLoomBubbleFamilies = []
            var extras = ChatLoomTextBubble.Extras()
            XCTAssertTrue(ChatCompactChrome.addMarkup(layout, origin: .zero, outer: 12, families: &families, extras: &extras, pressable: pressable))
            XCTAssertEqual(extras.rich.count, 6)
            XCTAssertEqual(extras.parts.count, 3)
            XCTAssertEqual(extras.anchors.map(\.id), ["markup:0:0", "markup:0:1", "markup:0:2", "markup:1:0", "markup:1:1", "markup:1:2"])
            if pressable {
                XCTAssertEqual(extras.rich[0].extra["textIndex"], .int(0))
                XCTAssertNil(extras.rich[1].extra["textIndex"])
                XCTAssertEqual(extras.rich[2].extra["textIndex"], .int(1))
                XCTAssertNil(extras.rich[3].extra["textIndex"])
                XCTAssertNil(extras.rich[4].extra["textIndex"])
                XCTAssertEqual(extras.rich[5].extra["textIndex"], .int(2))
            }
        }
    }
}

extension ChatHistoryMediaModeTests {
    func testChannelPostWithAnInvisibleSignatureKeepsItsBodyAndKeyboard() throws {
        try withContext { context in
            let channelId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(9_310_004))
            let channel = TelegramChannel(id: channelId, accessHash: nil, title: "Channel", username: nil, photo: [], creationDate: 0, version: 0,
                                          participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [], restrictionInfo: nil,
                                          adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil,
                                          backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil,
                                          subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
            let interaction = ChatInteraction(chatLocation: .peer(channelId), context: context, mode: .history)
            let button = ReplyMarkupButton(title: "TX Hash", titleWhenForwarded: nil, action: .url("https://example.com/transaction"), style: nil)
            let markup = ReplyMarkupMessageAttribute(rows: [.init(buttons: [button])], flags: [.inline], placeholder: nil)
            let message = cardMessage(chat: channel, media: []).withUpdatedAuthor(channel).withUpdatedFlags([.Incoming])
                .withUpdatedText("Deposit completed\nFunds credited")
            let invisibleSignature = "\u{206A}\u{206C}\u{206E}\u{206E}\u{206E}\u{206E}\u{206A}"
            let width: CGFloat = 460
            for renderType: ChatItemRenderType in [.bubble, .list] {
                for (signature, visible) in [(invisibleSignature, false), ("", false), ("Editor", true)] {
                    let post = message.withUpdatedAttributes([ViewCountMessageAttribute(count: 27), AuthorSignatureMessageAttribute(signature: signature), markup])
                    let entry = ChatHistoryEntry.MessageEntry(post, post.index, false, renderType, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
                    let row = try XCTUnwrap(prepareRows([entry], interaction: interaction, width: width).first as? ChatCompactTextItem, "\(renderType), visible signature: \(visible)")
                    XCTAssertEqual(row.chrome.channel?.views.attributedString.string, "27")
                    XCTAssertEqual(row.chrome.channel?.signature?.attributedString.string, visible ? signature : nil)
                    XCTAssertEqual(row.chrome.channel?.fullDatePrefix, visible ? "\(signature), " : "")
                    let layout = try XCTUnwrap(row.textRowLayout(width: width, textOffset: 0))
                    XCTAssertEqual(layout.body?.layout.attributedString.string, post.text)
                    XCTAssertTrue(layout.extras.anchors.contains { $0.id == "markup:0:0" })
                }
            }
        }
    }

    func testRichMessageCallbackWorksWithoutAReplyKeyboard() throws {
        try cardContext { _, peer, interaction in
            let payload = MemoryBuffer(data: Data("ping".utf8))
            let callback = InstantPageButton(text: .plain("Callback"), action: .callback(requiresPassword: false, data: payload), color: nil)
            let url = InstantPageButton(text: .plain("Open URL"), action: .url("https://telegram.org"), color: nil)
            let page = InstantPage(blocks: [.paragraph(.plain("Tap a button:")), .buttonRow(alignment: .left, buttons: [callback, url])],
                                   media: [:], isComplete: true, rtl: false, url: "", views: nil)
            let message = cardMessage(chat: peer, media: []).withUpdatedAuthor(peer).withUpdatedFlags([.Incoming])
                .withUpdatedAttributes([RichTextMessageAttribute(instantPage: page, fullInstantPage: nil)])
            let width: CGFloat = 460
            let item = try XCTUnwrap(prepareRows([cardEntry(message)], interaction: interaction, width: width).first as? ChatCompactTextItem)
            let bubble = try XCTUnwrap(item.textRowLayout(width: width, textOffset: 0))
            let anchor = try XCTUnwrap(bubble.extras.anchors.first { $0.id == "richtext:button:0" })
            let center = CGPoint(x: anchor.frame.midX, y: anchor.frame.midY)
            let frame = CGRect(x: 0, y: 0, width: width, height: item.height)
            let target = ChatLoomDrawnRowTarget(key: 1, item: item, actions: .compactMessage(item, message: message), row: frame, dx: 0,
                                               bubble: bubble.backdrop.frame, time: nil, texts: [], body: nil, selectables: [],
                                               regions: bubble.extras.regions, anchors: bubble.extras.anchors)
            var callbacks: [MemoryBuffer] = []
            interaction.requestMessageActionCallback = { id, isWebApp, callback in
                XCTAssertEqual(id, message.id)
                XCTAssertFalse(isWebApp)
                XCTAssertEqual(callback?.requiresPassword, false)
                if let callback { callbacks.append(callback.data) }
            }

            XCTAssertTrue(ChatLoomDrawnRegionActions.activateAnchor(target: target, local: center, pressed: center, clickCount: 1))
            XCTAssertEqual(callbacks, [payload])
        }
    }

    func testRichMessageButtonsShowArrowCursorWhileParagraphTextShowsIBeamAndLinksShowPointingHand() throws {
        try cardContext { _, peer, interaction in
            let payload = MemoryBuffer(data: Data("tap".utf8))
            func button(_ title: String) -> InstantPageButton {
                InstantPageButton(text: .plain(title), action: .callback(requiresPassword: false, data: payload), color: nil)
            }
            let width: CGFloat = 460

            let buttonsOnly = InstantPage(blocks: [
                .buttonRow(alignment: .justify, buttons: [button("Real Estate")]),
                .buttonRow(alignment: .justify, buttons: [button("Cars"), button("Tours")])
            ], media: [:], isComplete: true, rtl: false, url: "", views: nil)
            let buttonsMessage = cardMessage(id: 201, chat: peer, media: []).withUpdatedAuthor(peer).withUpdatedFlags([.Incoming])
                .withUpdatedAttributes([RichTextMessageAttribute(instantPage: buttonsOnly, fullInstantPage: nil)])
            let buttonsItem = try XCTUnwrap(prepareRows([cardEntry(buttonsMessage)], interaction: interaction, width: width).first as? ChatCompactTextItem)
            let buttonsBubble = try XCTUnwrap(ChatLoomTextBubble.make(buttonsItem, width: width, textOffset: 0))
            let buttonHovers = buttonsBubble.extras.texts.map { $0.hover(selecting: false) { _ in 0 } }
            XCTAssertTrue(buttonHovers.allSatisfy { !$0.selectable })
            let buttonAnchors = buttonsBubble.extras.anchors.filter { $0.id.hasPrefix("richtext:button:") }
            XCTAssertEqual(buttonAnchors.count, 3)
            for (_, rect) in buttonAnchors {
                XCTAssertEqual(ChatLoomDrawnRowInteraction.cursor(at: CGPoint(x: rect.midX, y: rect.midY), over: buttonHovers), .arrow)
            }

            let mixed = InstantPage(blocks: [
                .paragraph(.concat([
                    .plain("Select text here, tap "),
                    .textButton(button("Open")),
                    .plain(" or visit "),
                    .url(text: .plain("telegram.org"), url: "https://telegram.org", webpageId: nil)
                ])),
                .preformatted(text: .plain("let x = 1"), language: "swift"),
                .details(title: .concat([.plain("More "), .url(text: .plain("docs"), url: "https://telegram.org/docs", webpageId: nil)]),
                         blocks: [.paragraph(.plain("Inside"))], expanded: true)
            ], media: [:], isComplete: true, rtl: false, url: "", views: nil)
            let mixedMessage = cardMessage(id: 202, chat: peer, media: []).withUpdatedAuthor(peer).withUpdatedFlags([.Incoming])
                .withUpdatedAttributes([RichTextMessageAttribute(instantPage: mixed, fullInstantPage: nil)])
            let mixedItem = try XCTUnwrap(prepareRows([cardEntry(mixedMessage)], interaction: interaction, width: width).first as? ChatCompactTextItem)
            let mixedBubble = try XCTUnwrap(ChatLoomTextBubble.make(mixedItem, width: width, textOffset: 0))
            let mixedHovers = mixedBubble.extras.texts.map { $0.hover(selecting: false) { _ in 0 } }

            let inlineAnchor = try XCTUnwrap(mixedBubble.extras.anchors.first { $0.id == "richtext:button:0" })
            XCTAssertEqual(ChatLoomDrawnRowInteraction.cursor(at: CGPoint(x: inlineAnchor.frame.midX, y: inlineAnchor.frame.midY), over: mixedHovers), .arrow)

            let paragraph = try XCTUnwrap(mixedHovers.first { $0.selectable && $0.richText?.string.string.hasPrefix("Select text here") == true })
            XCTAssertEqual(ChatLoomDrawnRowInteraction.cursor(at: CGPoint(x: paragraph.frame.minX + 16, y: paragraph.frame.minY + 8), over: mixedHovers), .iBeam)
            let hasLinkPoint = stride(from: paragraph.frame.minX, to: paragraph.frame.maxX, by: 2).contains { x in
                ChatLoomDrawnRowInteraction.cursor(at: CGPoint(x: x, y: paragraph.frame.maxY - 8), over: mixedHovers) == .pointingHand
            }
            XCTAssertTrue(hasLinkPoint)

            let detailsAnchor = try XCTUnwrap(mixedBubble.extras.anchors.first { $0.id.hasPrefix("richtext:details:") })
            XCTAssertEqual(ChatLoomDrawnRowInteraction.cursor(at: CGPoint(x: detailsAnchor.frame.minX + 8, y: detailsAnchor.frame.midY), over: mixedHovers), .arrow)
            let detailsHasLink = stride(from: detailsAnchor.frame.minX, to: detailsAnchor.frame.maxX, by: 2).contains { x in
                ChatLoomDrawnRowInteraction.cursor(at: CGPoint(x: x, y: detailsAnchor.frame.midY), over: mixedHovers) == .pointingHand
            }
            XCTAssertTrue(detailsHasLink)
        }
    }

    func testReceiptAttachmentDrawsApproveAndRejectButtons() throws {
        try withContext { context in
            let groupId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(9_310_002))
            let group = TelegramGroup(id: groupId, title: "Receipt verification", photo: [], participantCount: 3, role: .member,
                                      membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
            let sender = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(9_310_003)), name: "Receipt bot")
            let interaction = ChatInteraction(chatLocation: .peer(groupId), context: context, mode: .history)
            let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 9_310_001), partialReference: nil,
                                         resource: LocalFileMediaResource(fileId: 9_310_001), previewRepresentations: [], videoThumbnails: [],
                                         immediateThumbnailData: nil, mimeType: "application/pdf", size: 2048,
                                         attributes: [.FileName(fileName: "Receipt.pdf")], alternativeRepresentations: [])
            let buttons = ["Approve", "Reject"].enumerated().map { index, title in
                ReplyMarkupButton(title: title, titleWhenForwarded: nil,
                                  action: .callback(requiresPassword: false, data: MemoryBuffer(data: Data([UInt8(index)]))), style: nil)
            }
            let markup = ReplyMarkupMessageAttribute(rows: [.init(buttons: buttons)], flags: [.inline], placeholder: nil)
            let plain = cardMessage(chat: group, media: [file], peers: [sender]).withUpdatedAuthor(sender).withUpdatedFlags([.Incoming])
            let message = plain.withUpdatedAttributes([markup])
            let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Sources/ChatUI/Loom/chat.history.list.drawn.loomb")
            let document = try Document(data: LoomScreenBuild.binary(at: source, profile: .telegram))
            for renderType in [ChatItemRenderType.bubble, .list] {
                let width: CGFloat = 460
                let entry = ChatHistoryEntry.MessageEntry(message, message.index, false, renderType, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
                let plainEntry = ChatHistoryEntry.MessageEntry(plain, plain.index, false, renderType, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
                let item = try XCTUnwrap(prepareRows([entry], interaction: interaction, width: width).first as? ChatCompactAttachmentItem)
                let plainItem = try XCTUnwrap(prepareRows([plainEntry], interaction: interaction, width: width).first as? ChatCompactAttachmentItem)
                let drawn = try XCTUnwrap(item.audioRow(width: width, live: nil))
                XCTAssertGreaterThan(item.height, plainItem.height, "\(renderType)")
                let scope = ChatLoomDrawnRows(textOffset: 0)
                let admission = drawn.admit(key: 1, prefix: "receipt", palette: LoomTheme.light.identity, registry: scope.registry, images: ChatLoomBubbleImages(limit: 64),
                                            shape: .masked, remainingEntries: 64, remainingCost: 1 << 20)
                guard case let .registered(row) = admission else { return XCTFail("Receipt row admission failed in \(renderType) mode") }
                XCTAssertEqual(row.anchors.map(\.id), ["markup:0:0", "markup:0:1"], "\(renderType)")
                let frame = CGRect(x: 0, y: 0, width: width, height: item.height)
                var ui = LoomUIContext(theme: .light, localize: { $0 })
                ui.libraries = ui.libraries.merged(with: scope.libraries())
                let view = LoomView(document: document, context: ui, frame: frame, trust: .app, rendersInitially: false, hostTextRegistry: scope.registry)
                scope.setVerification(key: 1, revision: 1, value: row.value)
                view.runtime.set("rows", .list([.record(LoomRecord(shape: ChatLoomHistoryList.drawnRowShape,
                                                                    values: [.double(item.height), .int(0), .int(1), .int(1), .null]))]))
                view.updateNow()
                XCTAssertNotNil(view.element(id: "mk0_0"))
                XCTAssertNotNil(view.element(id: "mk0_1"))

                let target = ChatLoomDrawnRowTarget(key: 1, item: item, actions: .compactMessage(item, message: message), row: frame, dx: 0,
                                                   bubble: item.chromeBubble, time: nil, texts: [], body: nil, selectables: [], regions: row.regions, anchors: row.anchors)
                var clicked: [MemoryBuffer] = []
                interaction.requestMessageActionCallback = { id, isWebApp, callback in
                    XCTAssertEqual(id, message.id)
                    XCTAssertFalse(isWebApp)
                    if let callback { clicked.append(callback.data) }
                }
                for (_, buttonFrame) in row.anchors {
                    XCTAssertTrue(frame.contains(buttonFrame))
                    let center = CGPoint(x: buttonFrame.midX, y: buttonFrame.midY)
                    XCTAssertTrue(ChatLoomDrawnRegionActions.activateAnchor(target: target, local: center, pressed: center, clickCount: 1))
                }
                XCTAssertEqual(clicked, [MemoryBuffer(data: Data([0])), MemoryBuffer(data: Data([1]))])
                interaction.requestMessageActionCallback = { _, _, _ in }
            }
        }
    }

    func testMessagesWithBlankSpacerInlineButtonsDrawAdmitAndRender() throws {
        try withContext { context in
            let groupId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(9_310_012))
            let group = TelegramGroup(id: groupId, title: "Speedtest", photo: [], participantCount: 3, role: .member,
                                      membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
            let bot = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(9_310_013)), name: "海豚测速")
            let interaction = ChatInteraction(chatLocation: .peer(groupId), context: context, mode: .history)
            let buttons = ["⬅️ 后退 3 页", " ", "前进 3 页 ➡️"].enumerated().map { index, title in
                ReplyMarkupButton(title: title, titleWhenForwarded: nil,
                                  action: .callback(requiresPassword: false, data: MemoryBuffer(data: Data([UInt8(index)]))), style: nil)
            }
            let markup = ReplyMarkupMessageAttribute(rows: [.init(buttons: buttons)], flags: [.inline], placeholder: nil)
            let textMessage = cardMessage(chat: group, media: [], peers: [bot]).withUpdatedAuthor(bot).withUpdatedFlags([.Incoming])
                .withUpdatedText("请选择测试后端:")
                .withUpdatedAttributes([markup])
            let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Sources/ChatUI/Loom/chat.history.list.drawn.loomb")
            let document = try Document(data: LoomScreenBuild.binary(at: source, profile: .telegram))
            for renderType in [ChatItemRenderType.bubble, .list] {
                let width: CGFloat = 460
                let entry = ChatHistoryEntry.MessageEntry(textMessage, textMessage.index, false, renderType, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
                let item = try XCTUnwrap(prepareRows([entry], interaction: interaction, width: width).first as? ChatCompactTextItem)
                let layout = try XCTUnwrap(item.textRowLayout(width: width, textOffset: 0))
                XCTAssertEqual(layout.extras.anchors.map(\.id), ["markup:0:0", "markup:0:1", "markup:0:2"])
                let scope = ChatLoomDrawnRows(textOffset: 0)
                let bubble = ChatLoomTextBubble.make(layout)
                let token = NSObject()
                scope.begin(token, key: 1, revision: 1, palette: LoomTheme.light.identity, candidate: .bubble(bubble))
                let row = try XCTUnwrap(scope.registration(for: 1), "Text message with blank spacer button failed admission in \(renderType) mode")
                XCTAssertEqual(row.anchors.map(\.id), ["markup:0:0", "markup:0:1", "markup:0:2"])
                scope.end(token)
            }

            let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 9_310_014), partialReference: nil,
                                         resource: LocalFileMediaResource(fileId: 9_310_014), previewRepresentations: [], videoThumbnails: [],
                                         immediateThumbnailData: nil, mimeType: "application/pdf", size: 2048,
                                         attributes: [.FileName(fileName: "Report.pdf")], alternativeRepresentations: [])
            let fileMessage = cardMessage(id: 2, chat: group, media: [file], peers: [bot]).withUpdatedAuthor(bot).withUpdatedFlags([.Incoming])
                .withUpdatedAttributes([markup])
            let width: CGFloat = 460
            let fileEntry = ChatHistoryEntry.MessageEntry(fileMessage, fileMessage.index, false, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
            let attachment = try XCTUnwrap(prepareRows([fileEntry], interaction: interaction, width: width).first as? ChatCompactAttachmentItem)
            let drawn = try XCTUnwrap(attachment.audioRow(width: width, live: nil))
            let scope = ChatLoomDrawnRows(textOffset: 0)
            guard case let .registered(row) = drawn.admit(key: 2, prefix: "spacerfile", palette: LoomTheme.light.identity, registry: scope.registry,
                                                          images: ChatLoomBubbleImages(limit: 64), shape: .masked, remainingEntries: 64,
                                                          remainingCost: 1 << 20) else {
                return XCTFail("Attachment with blank spacer button failed admission")
            }
            let frame = CGRect(x: 0, y: 0, width: width, height: attachment.height)
            var ui = LoomUIContext(theme: .light, localize: { $0 })
            ui.libraries = ui.libraries.merged(with: scope.libraries())
            let view = LoomView(document: document, context: ui, frame: frame, trust: .app, rendersInitially: false, hostTextRegistry: scope.registry)
            scope.setVerification(key: 2, revision: 1, value: row.value)
            view.runtime.set("rows", .list([.record(LoomRecord(shape: ChatLoomHistoryList.drawnRowShape,
                                                                values: [.double(attachment.height), .int(0), .int(2), .int(1), .null]))]))
            view.updateNow()
            XCTAssertNotNil(view.element(id: "mk0_0"))
            XCTAssertNotNil(view.element(id: "mk0_1"))
            XCTAssertNotNil(view.element(id: "mk0_2"))
        }
    }
}
