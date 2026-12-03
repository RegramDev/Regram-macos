import Cocoa
import TGUIKit
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramContext
import TelegramTheme
import AvatarUI

final class RegramPeerRowItem: GeneralRowItem {
    let peer: Peer
    let account: Account
    let photoSize: NSSize
    let status: String?
    let onRemove: ((PeerId) -> Void)?
    let menuItemsProvider: (() -> [ContextMenuItem])?

    init(_ initialSize: NSSize, peer: Peer, account: Account, stableId: AnyHashable, height: CGFloat = 52, photoSize: NSSize = NSSize(width: 34, height: 34), status: String? = nil, viewType: GeneralViewType, onRemove: ((PeerId) -> Void)? = nil, action: @escaping () -> Void = {}, menuItems: (() -> [ContextMenuItem])? = nil) {
        self.peer = peer
        self.account = account
        self.photoSize = photoSize
        self.status = status
        self.onRemove = onRemove
        self.menuItemsProvider = menuItems
        super.init(initialSize, height: height, stableId: stableId, type: onRemove == nil ? .next : .none, viewType: viewType, action: action)
    }

    override func menuItems(in location: NSPoint) -> Signal<[ContextMenuItem], NoError> {
        if let menuItemsProvider { return .single(menuItemsProvider()) }
        return super.menuItems(in: location)
    }

    override func viewClass() -> AnyClass { RegramPeerRowView.self }
}

private final class RegramPeerRowView: RegramNativeRowView {
    private let avatar = AvatarControl(font: .avatar(14))
    private let titleLabel = NSTextField(labelWithString: "")
    private let statusLabel = NSTextField(labelWithString: "")
    private let removeButton = NSButton()
    private let chevron = NSImageView()

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        avatar.userInteractionEnabled = false
        titleLabel.font = .systemFont(ofSize: 13, weight: .medium)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        statusLabel.font = .systemFont(ofSize: 11.5)
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.maximumNumberOfLines = 1
        removeButton.isBordered = false
        removeButton.bezelStyle = .inline
        removeButton.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: nil)
        removeButton.imagePosition = .imageOnly
        removeButton.target = self
        removeButton.action = #selector(removeClicked)
        chevron.image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 11, weight: .semibold))
        for view in [avatar, titleLabel, statusLabel, removeButton, chevron] { addSubview(view) }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func removeClicked() {
        guard let item = item as? RegramPeerRowItem else { return }
        item.onRemove?(item.peer.id)
    }

    override func updateColors() {
        super.updateColors()
        titleLabel.textColor = theme.colors.text
        statusLabel.textColor = theme.colors.grayText
        removeButton.contentTintColor = theme.colors.grayText
        chevron.contentTintColor = theme.colors.grayText
    }

    override func set(item: TableRowItem, animated: Bool = false) {
        super.set(item: item, animated: animated)
        guard let item = item as? RegramPeerRowItem else { return }
        avatar.setFrameSize(item.photoSize)
        avatar.setPeer(account: item.account, peer: item.peer)
        titleLabel.stringValue = item.peer.displayTitle
        statusLabel.stringValue = item.status ?? ""
        statusLabel.isHidden = (item.status ?? "").isEmpty
        removeButton.isHidden = item.onRemove == nil
        chevron.isHidden = item.onRemove != nil
        updateColors()
        needsLayout = true
    }

    override func mouseUp(with event: NSEvent) {
        guard let item = item as? RegramPeerRowItem else { super.mouseUp(with: event); return }
        let location = containerView.convert(event.locationInWindow, from: nil)
        if !removeButton.isHidden && removeButton.frame.insetBy(dx: -4, dy: -4).contains(location) { return }
        if containerView.bounds.contains(location) { item.action() }
    }

    override func layout() {
        super.layout()
        guard let item = item as? RegramPeerRowItem else { return }
        let height = containerView.bounds.height
        let width = containerView.bounds.width
        avatar.frame = NSRect(x: 16, y: floor((height - item.photoSize.height) / 2), width: item.photoSize.width, height: item.photoSize.height)
        let trailingWidth: CGFloat = item.onRemove != nil ? 28 : 20
        let textX = avatar.frame.maxX + 12
        let textWidth = max(1, width - textX - trailingWidth - 16)
        if statusLabel.isHidden {
            let th = titleLabel.fittingSize.height
            titleLabel.frame = NSRect(x: textX, y: floor((height - th) / 2), width: textWidth, height: th)
        } else {
            let th = titleLabel.fittingSize.height
            let sh = statusLabel.fittingSize.height
            let total = th + sh + 2
            let top = floor((height - total) / 2)
            titleLabel.frame = NSRect(x: textX, y: top, width: textWidth, height: th)
            statusLabel.frame = NSRect(x: textX, y: titleLabel.frame.maxY + 2, width: textWidth, height: sh)
        }
        removeButton.frame = NSRect(x: width - 16 - 20, y: floor((height - 20) / 2), width: 20, height: 20)
        chevron.frame = NSRect(x: width - 16 - 10, y: floor((height - 14) / 2), width: 10, height: 14)
    }
}
