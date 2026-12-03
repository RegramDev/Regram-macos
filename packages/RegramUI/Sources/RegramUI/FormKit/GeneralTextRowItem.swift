import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import TelegramContext
import TelegramUtils
import ColorPalette
import InputDataUI
import Strings

public struct InputDataGeneralTextRightData: Equatable {
    public static func ==(lhs: InputDataGeneralTextRightData, rhs: InputDataGeneralTextRightData) -> Bool {
        return lhs.text == rhs.text && lhs.isLoading == rhs.isLoading && lhs.update == rhs.update && lhs.cornerRadius == rhs.cornerRadius
    }

    public let isLoading: Bool
    public let text: NSAttributedString?
    public let action: (() -> Void)?
    public let alignToText: Bool
    public let wrap: NSColor?
    private let update: UInt32?
    public let contextMenu: (() -> [ContextMenuItem])?
    public let afterImage: CGImage?
    public let cornerRadius: CGFloat

    public init(isLoading: Bool, text: NSAttributedString?, action: (() -> Void)? = nil, update: UInt32? = nil, alignToText: Bool = false, wrap: NSColor? = nil, contextMenu: (() -> [ContextMenuItem])? = nil, afterImage: CGImage? = nil, cornerRadius: CGFloat = .cornerRadius) {
        self.isLoading = isLoading
        self.text = text
        self.alignToText = alignToText
        self.wrap = wrap
        self.action = action
        self.update = update
        self.contextMenu = contextMenu
        self.afterImage = afterImage
        self.cornerRadius = cornerRadius
    }
}

public enum GeneralRowTextType: Equatable {
    case plain(String)
    case attributed(NSAttributedString)
    case markdown(String, linkHandler: (String) -> Void)
    case customMarkdown(String, linkColor: NSColor, linkFont: NSFont, linkHandler: (String) -> Void)

    public static func ==(lhs: GeneralRowTextType, rhs: GeneralRowTextType) -> Bool {
        switch lhs {
        case let .plain(text):
            if case .plain(text) = rhs { return true }
            return false
        case let .attributed(text):
            if case .attributed(text) = rhs { return true }
            return false
        case let .markdown(text, _):
            if case .markdown(text, _) = rhs { return true }
            return false
        case let .customMarkdown(text, color, font, _):
            if case .customMarkdown(text, color, font, _) = rhs { return true }
            return false
        }
    }
}

private final class RegramMarkdownCallbackLink {
    let url: String
    let handler: (String) -> Void
    init(_ url: String, _ handler: @escaping (String) -> Void) {
        self.url = url
        self.handler = handler
    }
}

private func regramDefaultLinkExecutor() -> TextViewInteractions {
    return TextViewInteractions(processURL: { link in
        if let callback = link as? RegramMarkdownCallbackLink {
            callback.handler(callback.url)
        }
    })
}

open class GeneralTextRowItem: GeneralRowItem {
    fileprivate let textColor: NSColor
    fileprivate var layout: TextViewLayout
    private let text: NSAttributedString
    private let alignment: NSTextAlignment
    fileprivate let centerViewAlignment: Bool
    fileprivate let additionLoading: Bool
    fileprivate let isTextSelectable: Bool
    fileprivate let rightItem: InputDataGeneralTextRightData
    fileprivate let contextMenu: (() -> [ContextMenuItem])?
    fileprivate let clickable: Bool
    fileprivate let clickableCornerRadius: CGFloat
    fileprivate let context: (any AccountContextProtocol)?

    public init(_ initialSize: NSSize, stableId: AnyHashable = arc4random(), height: CGFloat = 0, text: GeneralRowTextType, detectBold: Bool = true, textColor: NSColor = theme.colors.listGrayText, linkColor: NSColor = theme.colors.link, alignment: NSTextAlignment = .left, drawCustomSeparator: Bool = false, border: BorderType = [], inset: NSEdgeInsets = NSEdgeInsets(left: 20, right: 20, top: 4, bottom: 2), action: @escaping () -> Void = {}, centerViewAlignment: Bool = false, additionLoading: Bool = false, isTextSelectable: Bool = false, viewType: GeneralViewType = .legacy, rightItem: InputDataGeneralTextRightData = InputDataGeneralTextRightData(isLoading: false, text: nil), fontSize: CGFloat? = nil, contextMenu: (() -> [ContextMenuItem])? = nil, clickable: Bool = false, clickableCornerRadius: CGFloat = .cornerRadius, context: (any AccountContextProtocol)? = nil, linkExecutor: TextViewInteractions? = nil) {
        let attributedText: NSMutableAttributedString
        self.textColor = textColor
        self.contextMenu = contextMenu
        self.clickable = clickable
        self.clickableCornerRadius = clickableCornerRadius
        self.context = context
        switch text {
        case let .attributed(attr):
            attributedText = attr.mutableCopy() as! NSMutableAttributedString
        case let .plain(value):
            attributedText = NSAttributedString.initialize(string: value, color: textColor, font: .normal(fontSize ?? 11.5)).mutableCopy() as! NSMutableAttributedString
        case let .markdown(value, handler):
            attributedText = parseMarkdownIntoAttributedString(value, attributes: MarkdownAttributes(body: MarkdownAttributeSet(font: .normal(fontSize ?? 11.5), textColor: textColor), bold: MarkdownAttributeSet(font: .bold(fontSize ?? 11.5), textColor: textColor), link: MarkdownAttributeSet(font: .normal(fontSize ?? 11.5), textColor: linkColor), linkAttribute: { contents in
                return (NSAttributedString.Key.link.rawValue, RegramMarkdownCallbackLink(contents, handler))
            })).mutableCopy() as! NSMutableAttributedString
        case let .customMarkdown(value, linkColor, linkFont, handler):
            attributedText = parseMarkdownIntoAttributedString(value, attributes: MarkdownAttributes(body: MarkdownAttributeSet(font: .normal(fontSize ?? 11.5), textColor: textColor), bold: MarkdownAttributeSet(font: .bold(fontSize ?? 11.5), textColor: textColor), link: MarkdownAttributeSet(font: linkFont, textColor: linkColor), linkAttribute: { contents in
                return (NSAttributedString.Key.link.rawValue, RegramMarkdownCallbackLink(contents, handler))
            })).mutableCopy() as! NSMutableAttributedString
        }
        if detectBold {
            attributedText.detectBoldColorInString(with: .bold(fontSize ?? 11.5))
        }
        self.rightItem = rightItem
        self.text = attributedText
        self.alignment = alignment
        self.isTextSelectable = isTextSelectable
        self.additionLoading = additionLoading
        self.centerViewAlignment = centerViewAlignment
        layout = TextViewLayout(attributedText, truncationType: .end, alignment: alignment)
        layout.interactions = linkExecutor ?? regramDefaultLinkExecutor()
        super.init(initialSize, height: height, stableId: stableId, type: .none, viewType: viewType, action: action, drawCustomSeparator: drawCustomSeparator, border: border, inset: inset)
    }

    open override func menuItems(in location: NSPoint) -> Signal<[ContextMenuItem], NoError> {
        if let contextMenu = contextMenu {
            return .single(contextMenu())
        } else {
            return super.menuItems(in: location)
        }
    }

    open override var height: CGFloat {
        if _height > 0 {
            return _height
        }
        switch viewType {
        case .legacy:
            return layout.layoutSize.height + inset.top + inset.bottom + (additionLoading ? 30 : 0)
        case let .modern(_, insets):
            return layout.layoutSize.height + inset.top + inset.bottom + insets.top + insets.bottom + (additionLoading ? 30 : 0)
        }
    }

    open override func makeSize(_ width: CGFloat, oldWidth: CGFloat) -> Bool {
        let success = super.makeSize(width, oldWidth: oldWidth)
        switch viewType {
        case .legacy:
            layout.measure(width: width - inset.left - inset.right)
        case let .modern(_, insets):
            var addition: CGFloat = 0
            if let text = rightItem.text {
                let rightLayout = TextViewLayout(text)
                rightLayout.measure(width: .greatestFiniteMagnitude)
                addition += rightLayout.layoutSize.width + 20
            }
            layout.measure(width: self.blockWidth - insets.left - insets.right - addition)
        }
        return success
    }

    open override func viewClass() -> AnyClass {
        return GeneralTextRowView.self
    }

    open override var accessibilityLabel: String? {
        let string = layout.attributedString.string
        return string.isEmpty ? nil : string
    }

    open override var accessibilityValue: String? {
        guard let right = rightItem.text?.string, !right.isEmpty else {
            return nil
        }
        return right
    }

    open override var accessibilityRole: NSAccessibility.Role? {
        return accessibilityIncludesChildren ? nil : .staticText
    }

    open override var accessibilityIncludesChildren: Bool {
        if clickable || rightItem.action != nil || rightItem.contextMenu != nil {
            return true
        }
        var hasLink = false
        let attributed = layout.attributedString
        attributed.enumerateAttribute(.link, in: attributed.range, options: [.longestEffectiveRangeNotRequired]) { value, _, stop in
            if value != nil {
                hasLink = true
                stop.pointee = true
            }
        }
        return hasLink
    }
}

open class GeneralTextRowView: GeneralRowView {
    public let textView: TextView = TextView()
    private var progressView: ProgressIndicator?
    private var rightControl: Control?
    private var rightTextView: TextView?
    private var afterRightIcon: ImageView?
    private var clickable: Control?

    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(textView)
        textView.userInteractionEnabled = true
    }

    open override var firstResponder: NSResponder? {
        return nil
    }

    open override func draw(_ layer: CALayer, in ctx: CGContext) {
        super.draw(layer, in: ctx)
        if let item = item as? GeneralTextRowItem {
            switch item.viewType {
            case .legacy:
                if item.drawCustomSeparator {
                    ctx.setFillColor(theme.colors.border.cgColor)
                    ctx.fill(NSMakeRect(item.inset.left, frame.height - .borderSize, frame.width - item.inset.left - item.inset.right, .borderSize))
                }
            case .modern:
                break
            }
        }
    }

    open override var backdorColor: NSColor {
        if let item = item as? GeneralTextRowItem {
            return item.viewType.rowBackground
        }
        return theme.colors.background
    }

    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    open override func set(item: TableRowItem, animated: Bool) {
        super.set(item: item, animated: animated)
        textView.backgroundColor = self.backdorColor
        guard let item = item as? GeneralTextRowItem else { return }
        textView.isSelectable = item.isTextSelectable
        textView.userInteractionEnabled = !item.clickable
        textView.update(item.layout)

        if item.additionLoading || item.rightItem.isLoading {
            let size = item.rightItem.isLoading ? NSMakeSize(15, 15) : NSMakeSize(20, 20)
            if progressView == nil {
                progressView = ProgressIndicator(frame: NSMakeRect(0, 0, size.width, size.height))
            }
            if progressView!.superview == nil {
                addSubview(progressView!)
            }
        } else {
            progressView?.removeFromSuperview()
            progressView = nil
        }

        if let text = item.rightItem.text {
            let control: Control
            let label: TextView
            if let existing = self.rightControl, let existingText = self.rightTextView {
                control = existing
                label = existingText
            } else {
                control = Control()
                label = TextView()
                label.userInteractionEnabled = false
                label.isSelectable = false
                control.addSubview(label)
                addSubview(control)
                self.rightControl = control
                self.rightTextView = label
            }
            control.layer?.cornerRadius = item.rightItem.cornerRadius
            control.backgroundColor = item.rightItem.wrap ?? self.backdorColor
            label.backgroundColor = item.rightItem.wrap ?? self.backdorColor

            if let iconAfter = item.rightItem.afterImage {
                if afterRightIcon == nil {
                    afterRightIcon = ImageView()
                    afterRightIcon?.isAccessibilityDecorative = true
                    addSubview(afterRightIcon!)
                }
                afterRightIcon?.image = iconAfter
                afterRightIcon?.sizeToFit()
            } else {
                afterRightIcon?.removeFromSuperview()
                afterRightIcon = nil
            }

            let textLayout = TextViewLayout(text, alignment: .center)
            textLayout.measure(width: .greatestFiniteMagnitude)
            label.update(textLayout)
            let padX: CGFloat = item.rightItem.alignToText ? 6 : 0
            let padY: CGFloat = item.rightItem.alignToText ? 4 : 0
            control.setFrameSize(textLayout.layoutSize.width + padX, textLayout.layoutSize.height + padY)
            label.center()
            control.removeAllHandlers()
            control.userInteractionEnabled = item.rightItem.action != nil || item.rightItem.contextMenu?() != nil
            if let action = item.rightItem.action {
                control.setSingle(handler: { _ in action() }, for: .Click)
            } else if let contextMenuItems = item.rightItem.contextMenu?() {
                control.setSingle(handler: { view in
                    if let event = NSApp.currentEvent {
                        let menu = ContextMenu()
                        menu.items = contextMenuItems
                        AppMenu.show(menu: menu, event: event, for: view)
                    }
                }, for: .Click)
            }
        } else {
            self.rightControl?.removeFromSuperview()
            self.rightControl = nil
            self.rightTextView = nil
            self.afterRightIcon?.removeFromSuperview()
            self.afterRightIcon = nil
        }

        if item.clickable {
            let current: Control
            if let view = self.clickable {
                current = view
            } else {
                current = Control()
                self.clickable = current
                addSubview(current, positioned: .below, relativeTo: self.textView)
            }
            current.set(background: item.customTheme?.backgroundColor ?? theme.colors.background, for: .Normal)
            current.layer?.cornerRadius = item.clickableCornerRadius
            current.setAccessibilityLabel(item.layout.attributedString.string)
            current.contextMenu = { [weak item] in
                if let items = item?.contextMenu?() {
                    let menu = ContextMenu()
                    for entry in items { menu.addItem(entry) }
                    return menu
                }
                return nil
            }
        } else {
            clickable?.removeFromSuperview()
            clickable = nil
        }

        needsDisplay = true
        needsLayout = true
    }

    open override func mouseUp(with event: NSEvent) {
        if let item = item as? GeneralTextRowItem, mouseInside() {
            item.action()
        } else {
            super.mouseUp(with: event)
        }
    }

    open override func shakeView() {
        textView.shake()
    }

    open override func layout() {
        super.layout()
        if let item = item as? GeneralTextRowItem {
            if item.additionLoading, let progressView = progressView {
                progressView.centerX(y: 0)
                textView.centerX(y: progressView.frame.maxY + 10)
            } else {
                switch item.viewType {
                case .legacy:
                    textView.setFrameOrigin(NSMakePoint(item.inset.left, item.inset.top))
                case let .modern(_, insets):
                    let mid = max(0, floorToScreenPixels(backingScaleFactor, (frame.width - item.blockWidth) / 2))
                    textView.setFrameOrigin(NSMakePoint(mid + insets.left, item.inset.top + insets.top))
                    if item.rightItem.isLoading, let progressView = self.progressView {
                        if item.rightItem.text == nil {
                            progressView.setFrameOrigin(NSMakePoint(mid + insets.left, item.inset.top + insets.top))
                            textView.setFrameOrigin(NSMakePoint(mid + insets.left + progressView.frame.width + 5, item.inset.top + insets.top))
                        } else {
                            progressView.setFrameOrigin(NSMakePoint(frame.width - progressView.frame.width - mid - insets.left - insets.right, item.inset.top + insets.top))
                        }
                        progressView.progressColor = item.textColor
                    }
                    if let rightControl = self.rightControl {
                        var inset: CGFloat = 0
                        if let afterRightIcon {
                            inset += afterRightIcon.frame.width - 2
                        }
                        if item.rightItem.alignToText {
                            rightControl.setFrameOrigin(NSMakePoint(textView.frame.maxX + 3, textView.frame.minY - 1))
                        } else {
                            rightControl.setFrameOrigin(NSMakePoint(frame.width - rightControl.frame.width - mid - insets.left - insets.right - inset, frame.height - insets.bottom - rightControl.frame.height))
                        }
                        if let afterRightIcon {
                            afterRightIcon.setFrameOrigin(NSMakePoint(rightControl.frame.maxX + 2, rightControl.frame.minY))
                        }
                    }
                    if let current = clickable {
                        current.frame = textView.frame.insetBy(dx: -3, dy: -2)
                        if let rightControl = self.rightControl, item.rightItem.alignToText {
                            rightControl.setFrameOrigin(NSMakePoint(current.frame.maxX + 6, current.frame.minY))
                        }
                    }
                }
            }
            if item.centerViewAlignment {
                textView.center()
            }
        }
    }
}
