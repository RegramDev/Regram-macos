import Cocoa
import ColorPalette
import TelegramContext
import TelegramTheme
import TelegramUtils
import Localization
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import InputDataUI

public protocol InputDataRowDataValue {
    var value: InputDataValue { get }
}

public enum InputDataRightItemAction: Equatable {
    public static func ==(lhs: InputDataRightItemAction, rhs: InputDataRightItemAction) -> Bool {
        switch (lhs, rhs) {
        case (.clearText, .clearText), (.resort, .resort), (.none, .none), (.custom, .custom):
            return true
        default:
            return false
        }
    }

    case clearText
    case resort
    case custom((TableRowItem, Control) -> Void)
    case none
}

public enum InputDataRightItem: Equatable {
    case action(CGImage, InputDataRightItemAction)
    case loading
    case actionWithLoading(CGImage, InputDataRightItemAction)
    case media(Media, any AccountContextProtocol, Bool, Float, InputDataRightItemAction)

    public static func ==(lhs: InputDataRightItem, rhs: InputDataRightItem) -> Bool {
        switch (lhs, rhs) {
        case let (.action(l, la), .action(r, ra)):
            return l === r && la == ra
        case (.loading, .loading):
            return true
        case let (.actionWithLoading(l, la), .actionWithLoading(r, ra)):
            return l === r && la == ra
        case let (.media(lm, _, l2, l3, la), .media(rm, _, r2, r3, ra)):
            return lm.isEqual(to: rm) && l2 == r2 && l3 == r3 && la == ra
        default:
            return false
        }
    }
}

public enum InputDataEntryId: Hashable {
    case desc(Int32)
    case input(InputDataIdentifier)
    case general(InputDataIdentifier)
    case custom(InputDataIdentifier)
    case search(InputDataIdentifier)
    case loading
    case sectionId(Int32)

    public var identifier: InputDataIdentifier? {
        switch self {
        case let .input(identifier), let .general(identifier), let .custom(identifier), let .search(identifier):
            return identifier
        default:
            return nil
        }
    }
}

public enum InputDataInputMode: Equatable {
    case plain
    case secure
}

public typealias InputDataEquatable = UIEquatable

public struct InputDataComparableIndex: Comparable {
    public let data: Any
    public let compare: (Any, Any) -> Bool
    public let equatable: (Any, Any) -> Bool

    public init(data: Any, compare: @escaping (Any, Any) -> Bool, equatable: @escaping (Any, Any) -> Bool) {
        self.data = data
        self.compare = compare
        self.equatable = equatable
    }

    public static func <(lhs: InputDataComparableIndex, rhs: InputDataComparableIndex) -> Bool {
        return lhs.compare(lhs.data, rhs.data)
    }

    public static func ==(lhs: InputDataComparableIndex, rhs: InputDataComparableIndex) -> Bool {
        return lhs.equatable(lhs.data, rhs.data)
    }
}

public struct InputDataInputPlaceholder: Equatable {
    public let placeholder: String?
    public let drawBorderAfterPlaceholder: Bool
    public let icon: CGImage?
    public let action: (() -> Void)?
    public let hasLimitationText: Bool
    public let insets: NSEdgeInsets
    public let centersIconVertically: Bool

    public init(_ placeholder: String? = nil, icon: CGImage? = nil, drawBorderAfterPlaceholder: Bool = false, hasLimitationText: Bool = false, insets: NSEdgeInsets = NSEdgeInsets(), centersIconVertically: Bool = false, action: (() -> Void)? = nil) {
        self.drawBorderAfterPlaceholder = drawBorderAfterPlaceholder
        self.hasLimitationText = hasLimitationText
        self.placeholder = placeholder
        self.icon = icon
        self.action = action
        self.insets = insets
        self.centersIconVertically = centersIconVertically
    }

    public static func ==(lhs: InputDataInputPlaceholder, rhs: InputDataInputPlaceholder) -> Bool {
        return lhs.placeholder == rhs.placeholder && lhs.icon === rhs.icon && lhs.drawBorderAfterPlaceholder == rhs.drawBorderAfterPlaceholder && lhs.insets == rhs.insets && lhs.centersIconVertically == rhs.centersIconVertically
    }
}

public final class InputDataGeneralData: Equatable {
    public let name: String
    public let nameAttributed: NSAttributedString?
    public let color: NSColor
    public let icon: CGImage?
    public let type: GeneralInteractedType
    public let viewType: GeneralViewType
    public let description: String?
    public let action: (() -> Void)?
    public let disabledAction: (() -> Void)?
    public let switchAction: (() -> Void)?
    public let descClick: (() -> Void)?
    public let enabled: Bool
    public let justUpdate: Int64?
    public let menuItems: (() -> [ContextMenuItem])?
    public let theme: GeneralRowItem.Theme?
    public let disableBorder: Bool
    public let descTextColor: NSColor?
    public let afterNameImage: CGImage?
    public let autoswitch: Bool
    public let iconTextInset: CGFloat?
    public let iconInset: CGFloat?
    public let leftInset: CGFloat?

    public init(name: String, color: NSColor, icon: CGImage? = nil, type: GeneralInteractedType = .none, viewType: GeneralViewType = .legacy, enabled: Bool = true, description: String? = nil, descTextColor: NSColor? = nil, justUpdate: Int64? = nil, action: (() -> Void)? = nil, switchAction: (() -> Void)? = nil, disabledAction: (() -> Void)? = nil, menuItems: (() -> [ContextMenuItem])? = nil, descClick: (() -> Void)? = nil, theme: GeneralRowItem.Theme? = nil, disableBorder: Bool = false, nameAttributed: NSAttributedString? = nil, afterNameImage: CGImage? = nil, autoswitch: Bool = true, iconTextInset: CGFloat? = nil, iconInset: CGFloat? = nil, leftInset: CGFloat? = nil) {
        self.name = name
        self.color = color
        self.icon = icon
        self.type = type
        self.viewType = viewType
        self.enabled = enabled
        self.action = action
        self.switchAction = switchAction
        self.description = description
        self.justUpdate = justUpdate
        self.disabledAction = disabledAction
        self.menuItems = menuItems
        self.theme = theme
        self.disableBorder = disableBorder
        self.descTextColor = descTextColor
        self.nameAttributed = nameAttributed
        self.descClick = descClick
        self.afterNameImage = afterNameImage
        self.autoswitch = autoswitch
        self.iconTextInset = iconTextInset
        self.iconInset = iconInset
        self.leftInset = leftInset
    }

    public static func ==(lhs: InputDataGeneralData, rhs: InputDataGeneralData) -> Bool {
        return lhs.name == rhs.name && lhs.nameAttributed == rhs.nameAttributed && lhs.color == rhs.color && lhs.icon === rhs.icon && lhs.type == rhs.type && lhs.viewType == rhs.viewType && lhs.enabled == rhs.enabled && lhs.description == rhs.description && lhs.justUpdate == rhs.justUpdate && lhs.theme == rhs.theme && lhs.disableBorder == rhs.disableBorder && lhs.descTextColor == rhs.descTextColor && lhs.afterNameImage === rhs.afterNameImage && lhs.autoswitch == rhs.autoswitch && lhs.iconTextInset == rhs.iconTextInset && lhs.iconInset == rhs.iconInset && lhs.leftInset == rhs.leftInset
    }
}

public final class InputDataGeneralTextData: Equatable {
    public let color: NSColor
    public let detectBold: Bool
    public let viewType: GeneralViewType
    public let rightItem: InputDataGeneralTextRightData
    public let fontSize: CGFloat?
    public let contextMenu: (() -> [ContextMenuItem])?
    public let clickable: Bool
    public let clickableCornerRadius: CGFloat
    public let inset: NSEdgeInsets
    public let centerViewAlignment: Bool
    public let alignment: NSTextAlignment
    public let linkColor: NSColor
    public let context: (any AccountContextProtocol)?
    public let linkExecutor: TextViewInteractions?
    public let isTextSelectable: Bool

    public init(color: NSColor = theme.colors.listGrayText, detectBold: Bool = true, viewType: GeneralViewType = .legacy, rightItem: InputDataGeneralTextRightData = InputDataGeneralTextRightData(isLoading: false, text: nil), fontSize: CGFloat? = nil, contextMenu: (() -> [ContextMenuItem])? = nil, clickable: Bool = false, clickableCornerRadius: CGFloat = .cornerRadius, inset: NSEdgeInsets = NSEdgeInsets(left: 20, right: 20, top: 4, bottom: 2), centerViewAlignment: Bool = false, alignment: NSTextAlignment = .left, linkColor: NSColor = theme.colors.link, context: (any AccountContextProtocol)? = nil, linkExecutor: TextViewInteractions? = nil, isTextSelectable: Bool = false) {
        self.color = color
        self.detectBold = detectBold
        self.viewType = viewType
        self.rightItem = rightItem
        self.fontSize = fontSize
        self.contextMenu = contextMenu
        self.clickable = clickable
        self.clickableCornerRadius = clickableCornerRadius
        self.inset = inset
        self.centerViewAlignment = centerViewAlignment
        self.alignment = alignment
        self.linkColor = linkColor
        self.context = context
        self.linkExecutor = linkExecutor
        self.isTextSelectable = isTextSelectable
    }

    public static func ==(lhs: InputDataGeneralTextData, rhs: InputDataGeneralTextData) -> Bool {
        return lhs.color == rhs.color && lhs.detectBold == rhs.detectBold && lhs.viewType == rhs.viewType && lhs.rightItem == rhs.rightItem && lhs.fontSize == rhs.fontSize && lhs.clickable == rhs.clickable && lhs.clickableCornerRadius == rhs.clickableCornerRadius && lhs.inset == rhs.inset && lhs.centerViewAlignment == rhs.centerViewAlignment && lhs.alignment == rhs.alignment && lhs.linkColor == rhs.linkColor && lhs.isTextSelectable == rhs.isTextSelectable
    }
}

public final class InputDataRowData: Equatable {
    public let viewType: GeneralViewType
    public let rightItem: InputDataRightItem?
    public let defaultText: String?
    public let pasteFilter: ((String) -> (Bool, String))?
    public let maxBlockWidth: CGFloat?
    public let canMakeTransformations: Bool
    public let allowsReplacementText: ((String) -> Bool)?
    public let shouldShakeOnFilterCorrection: ((String) -> Bool)?
    public let customTheme: GeneralRowItem.Theme?

    public init(viewType: GeneralViewType = .legacy, rightItem: InputDataRightItem? = nil, defaultText: String? = nil, maxBlockWidth: CGFloat? = nil, canMakeTransformations: Bool = false, pasteFilter: ((String) -> (Bool, String))? = nil, allowsReplacementText: ((String) -> Bool)? = nil, shouldShakeOnFilterCorrection: ((String) -> Bool)? = nil, customTheme: GeneralRowItem.Theme? = nil) {
        self.viewType = viewType
        self.rightItem = rightItem
        self.defaultText = defaultText
        self.pasteFilter = pasteFilter
        self.maxBlockWidth = maxBlockWidth
        self.canMakeTransformations = canMakeTransformations
        self.allowsReplacementText = allowsReplacementText
        self.shouldShakeOnFilterCorrection = shouldShakeOnFilterCorrection
        self.customTheme = customTheme
    }

    public static func ==(lhs: InputDataRowData, rhs: InputDataRowData) -> Bool {
        return lhs.viewType == rhs.viewType && lhs.rightItem == rhs.rightItem && lhs.defaultText == rhs.defaultText && lhs.maxBlockWidth == rhs.maxBlockWidth && lhs.canMakeTransformations == rhs.canMakeTransformations && (lhs.allowsReplacementText == nil) == (rhs.allowsReplacementText == nil) && (lhs.shouldShakeOnFilterCorrection == nil) == (rhs.shouldShakeOnFilterCorrection == nil) && lhs.customTheme == rhs.customTheme
    }
}

public enum InputDataSectionType: Equatable {
    case normal
    case legacy
    case custom(CGFloat)
    case customModern(CGFloat)

    public var height: CGFloat {
        switch self {
        case .normal, .legacy:
            return 20
        case let .custom(height), let .customModern(height):
            return height
        }
    }
}

public enum InputDataEntry: Identifiable, Comparable {
    case desc(sectionId: Int32, index: Int32, text: GeneralRowTextType, data: InputDataGeneralTextData)
    case input(sectionId: Int32, index: Int32, value: InputDataValue, error: InputDataValueError?, identifier: InputDataIdentifier, mode: InputDataInputMode, data: InputDataRowData, placeholder: InputDataInputPlaceholder?, inputPlaceholder: String, filter: (String) -> String, limit: Int32)
    case general(sectionId: Int32, index: Int32, value: InputDataValue, error: InputDataValueError?, identifier: InputDataIdentifier, data: InputDataGeneralData)
    case custom(sectionId: Int32, index: Int32, value: InputDataValue, identifier: InputDataIdentifier, equatable: InputDataEquatable?, comparable: InputDataComparableIndex?, item: (NSSize, InputDataEntryId) -> TableRowItem)
    case search(sectionId: Int32, index: Int32, value: InputDataValue, identifier: InputDataIdentifier, update: (SearchState) -> Void)
    case loading
    case sectionId(Int32, type: InputDataSectionType)

    public var comparable: InputDataComparableIndex? {
        switch self {
        case let .custom(_, _, _, _, _, comparable, _):
            return comparable
        default:
            return nil
        }
    }

    public var stableId: InputDataEntryId {
        switch self {
        case let .desc(_, index, _, _):
            return .desc(index)
        case let .input(_, _, _, _, identifier, _, _, _, _, _, _):
            return .input(identifier)
        case let .general(_, _, _, _, identifier, _):
            return .general(identifier)
        case let .custom(_, _, _, identifier, _, _, _):
            return .custom(identifier)
        case let .search(_, _, _, identifier, _):
            return .custom(identifier)
        case let .sectionId(index, _):
            return .sectionId(index)
        case .loading:
            return .loading
        }
    }

    public var stableIndex: Int32 {
        switch self {
        case let .desc(_, index, _, _):
            return index
        case let .input(_, index, _, _, _, _, _, _, _, _, _):
            return index
        case let .general(_, index, _, _, _, _):
            return index
        case let .custom(_, index, _, _, _, _, _):
            return index
        case let .search(_, index, _, _, _):
            return index
        case .loading:
            return 0
        case .sectionId:
            fatalError()
        }
    }

    public var sectionIndex: Int32 {
        switch self {
        case let .desc(index, _, _, _):
            return index
        case let .input(index, _, _, _, _, _, _, _, _, _, _):
            return index
        case let .general(index, _, _, _, _, _):
            return index
        case let .custom(index, _, _, _, _, _, _):
            return index
        case let .search(index, _, _, _, _):
            return index
        case .loading:
            return 0
        case .sectionId:
            fatalError()
        }
    }

    public var index: Int32 {
        switch self {
        case let .sectionId(sectionId, _):
            return (sectionId + 1) * 100000 - sectionId
        default:
            return (sectionIndex * 100000) + stableIndex
        }
    }

    public func item(arguments: InputDataArguments, initialSize: NSSize) -> TableRowItem {
        switch self {
        case let .sectionId(_, type):
            let viewType: GeneralViewType
            switch type {
            case .legacy, .custom:
                viewType = .legacy
            default:
                viewType = .separator
            }
            return GeneralRowItem(initialSize, height: type.height, stableId: stableId, viewType: viewType)
        case let .desc(_, _, text, data):
            return GeneralTextRowItem(initialSize, stableId: stableId, text: text, detectBold: data.detectBold, textColor: data.color, linkColor: data.linkColor, alignment: data.alignment, inset: data.inset, centerViewAlignment: data.centerViewAlignment, isTextSelectable: data.isTextSelectable, viewType: data.viewType, rightItem: data.rightItem, fontSize: data.fontSize, contextMenu: data.contextMenu, clickable: data.clickable, clickableCornerRadius: data.clickableCornerRadius, context: data.context, linkExecutor: data.linkExecutor)
        case let .custom(_, _, _, _, _, _, item):
            return item(initialSize, stableId)
        case let .general(_, _, value, error, identifier, data):
            return RegramNativeRowItem(initialSize, stableId: stableId, data: data, error: error, fallbackAction: {
                arguments.select((identifier, value))
            })
        case let .input(_, _, value, error, _, mode, data, placeholder, inputPlaceholder, filter, limit):
            return RegramNativeInputItem(initialSize, stableId: stableId, text: value.stringValue ?? "", mode: mode, data: data, label: placeholder?.placeholder ?? "", placeholder: inputPlaceholder, error: error, limit: limit, filter: filter, updated: arguments.dataUpdated)
        case let .search(_, _, _, _, update):
            return SearchRowItem(initialSize, stableId: stableId, searchInteractions: SearchInteractions({ state, _ in
                update(state)
            }, { state in
                update(state)
            }), viewType: .singleItem)
        case .loading:
            return GeneralRowItem(initialSize, height: 60, stableId: stableId, viewType: .separator)
        }
    }
}

public func <(lhs: InputDataEntry, rhs: InputDataEntry) -> Bool {
    if let lhsComparable = lhs.comparable, let rhsComparable = rhs.comparable {
        return lhsComparable < rhsComparable
    }
    return lhs.index < rhs.index
}

public func ==(lhs: InputDataEntry, rhs: InputDataEntry) -> Bool {
    switch lhs {
    case let .desc(lhsSection, lhsIndex, lhsText, lhsData):
        if case let .desc(rhsSection, rhsIndex, rhsText, rhsData) = rhs {
            return lhsSection == rhsSection && lhsIndex == rhsIndex && lhsText == rhsText && lhsData == rhsData
        }
        return false
    case let .input(lhsSection, lhsIndex, lhsValue, lhsError, lhsId, lhsMode, lhsData, lhsPlaceholder, lhsInputPlaceholder, _, lhsLimit):
        if case let .input(rhsSection, rhsIndex, rhsValue, rhsError, rhsId, rhsMode, rhsData, rhsPlaceholder, rhsInputPlaceholder, _, rhsLimit) = rhs {
            return lhsSection == rhsSection && lhsIndex == rhsIndex && lhsValue == rhsValue && lhsError == rhsError && lhsId == rhsId && lhsMode == rhsMode && lhsData == rhsData && lhsPlaceholder == rhsPlaceholder && lhsInputPlaceholder == rhsInputPlaceholder && lhsLimit == rhsLimit
        }
        return false
    case let .general(lhsSection, lhsIndex, lhsValue, lhsError, lhsId, lhsData):
        if case let .general(rhsSection, rhsIndex, rhsValue, rhsError, rhsId, rhsData) = rhs {
            return lhsSection == rhsSection && lhsIndex == rhsIndex && lhsValue == rhsValue && lhsError == rhsError && lhsId == rhsId && lhsData == rhsData
        }
        return false
    case let .custom(lhsSection, lhsIndex, lhsValue, lhsId, lhsEq, lhsComp, _):
        if case let .custom(rhsSection, rhsIndex, rhsValue, rhsId, rhsEq, rhsComp, _) = rhs {
            return lhsSection == rhsSection && lhsIndex == rhsIndex && lhsValue == rhsValue && lhsId == rhsId && lhsEq == rhsEq && lhsComp == rhsComp
        }
        return false
    case let .search(lhsSection, lhsIndex, lhsValue, lhsId, _):
        if case let .search(rhsSection, rhsIndex, rhsValue, rhsId, _) = rhs {
            return lhsSection == rhsSection && lhsIndex == rhsIndex && lhsValue == rhsValue && lhsId == rhsId
        }
        return false
    case let .sectionId(lhsSection, lhsType):
        if case let .sectionId(rhsSection, rhsType) = rhs {
            return lhsSection == rhsSection && lhsType == rhsType
        }
        return false
    case .loading:
        if case .loading = rhs {
            return true
        }
        return false
    }
}

public let InputDataEmptyIdentifier = InputDataIdentifier("")

open class InputDataIdentifier: Hashable {
    public let identifier: String

    public init(_ identifier: String) {
        self.identifier = identifier
    }

    open func hash(into hasher: inout Hasher) {
        hasher.combine(identifier)
    }

    open func isEqual(to: InputDataIdentifier) -> Bool {
        return self.identifier == to.identifier
    }
}

public func ==(lhs: InputDataIdentifier, rhs: InputDataIdentifier) -> Bool {
    return lhs.isEqual(to: rhs)
}

public enum InputDataValue: Equatable {
    case string(String?)
    case attributedString(NSAttributedString?)
    case date(Int32?, Int32?, Int32?)
    case none

    public var stringValue: String? {
        switch self {
        case let .string(value):
            return value
        case let .attributedString(value):
            return value?.string
        default:
            return nil
        }
    }

    public var attributedString: NSAttributedString? {
        switch self {
        case let .attributedString(value):
            return value
        default:
            return nil
        }
    }
}

public enum InputDataValidationFailAction {
    case shake
    case shakeWithData(Any)
}

public enum InputDataValidationBehaviour {
    case navigationBack
    case navigationBackWithPushAnimation
    case custom(() -> Void)
}

public enum InputDataFailResult {
    case alert(String)
    case doSomething(next: (@escaping (InputDataValidation) -> Void) -> Void)
    case textAfter(String, InputDataIdentifier)
    case fields([InputDataIdentifier: InputDataValidationFailAction])
    case none
}

public enum InputDataValidation {
    case success(InputDataValidationBehaviour)
    case fail(InputDataFailResult)
    case none

    public var isSuccess: Bool {
        switch self {
        case .success:
            return true
        case .fail, .none:
            return false
        }
    }
}

public enum InputDoneValue: Equatable {
    case enabled(String)
    case disabled(String)
    case invisible
    case loading
}
