import Cocoa
import XCTest
import Postbox
import TelegramCore
import TGUIKit
@testable import GalleryUI

final class GalleryShareAndStabilityTests: XCTestCase {
    private func makeMessage(
        id: Int32 = 1,
        flags: MessageFlags = [],
        attributes: [MessageAttribute] = [],
        media: [Media] = []
    ) -> Message {
        let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(42))
        return Message(
            stableId: UInt32(id),
            stableVersion: 0,
            id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id),
            globallyUniqueId: nil,
            groupingKey: nil,
            groupInfo: nil,
            threadId: nil,
            timestamp: 1_700_000_000,
            flags: flags,
            tags: [],
            globalTags: [],
            localTags: [],
            customTags: [],
            forwardInfo: nil,
            author: nil,
            text: "",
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

    func testGalleryEntryRegramCanShareReflectsProtectionAndScheduling() {
        let rep = TelegramMediaImageRepresentation(
            dimensions: PixelDimensions(width: 800, height: 600),
            resource: LocalFileMediaResource(fileId: 10),
            progressiveSizes: [],
            immediateThumbnailData: nil,
            hasVideo: false,
            isPersonal: false
        )
        let image = TelegramMediaImage(
            imageId: MediaId(namespace: 0, id: 10),
            representations: [rep],
            immediateThumbnailData: nil,
            reference: nil,
            partialReference: nil,
            flags: []
        )

        let normalMessage = makeMessage(id: 1, media: [image])
        let normalEntry = GalleryEntry.media(image, 0, normalMessage)
        XCTAssertTrue(normalEntry.regramCanShare(accountId: 0))

        let protectedMessage = makeMessage(id: 2, attributes: [RestrictedContentMessageAttribute(rules: [])], media: [image])
        let protectedEntry = GalleryEntry.media(image, 0, protectedMessage)
        XCTAssertEqual(protectedEntry.regramCanShare(accountId: 0), !protectedMessage.isCopyProtected())

        let adMessage = makeMessage(
            id: 3,
            attributes: [AdMessageAttribute(opaqueId: Data(), messageType: .sponsored, url: "https://example.com", buttonText: "Open", sponsorInfo: nil, additionalInfo: nil, canReport: false, hasContentMedia: false, minDisplayDuration: 0, maxDisplayDuration: 0)],
            media: [image]
        )
        let adEntry = GalleryEntry.media(image, 0, adMessage)
        XCTAssertFalse(adEntry.regramCanShare(accountId: 0))
    }

    func testGalleryHooksExposesForceForwardHandler() {
        var called = false
        var hooks = GalleryHooks.placeholder
        hooks.forceForwardMessages = { _, _, _ in
            called = true
        }
        GalleryHooks.install(hooks)
        XCTAssertNotNil(GalleryHooks.shared.forceForwardMessages)
        XCTAssertFalse(called)
    }

    func testGalleryPageControllerSelectedItemHandlesEmptyObjectsSafely() {
        let window = Window(contentRect: NSMakeRect(0, 0, 400, 300), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let controller = GalleryPageController(frame: NSMakeRect(0, 0, 400, 300), contentInset: NSEdgeInsets(), interactions: GalleryInteractions(), window: window, reversed: false)
        XCTAssertNil(controller.selectedItem)
        let missing = controller.pageController(NSPageController(), viewControllerForIdentifier: "nonexistent")
        XCTAssertNotNil(missing.view)
    }
}
