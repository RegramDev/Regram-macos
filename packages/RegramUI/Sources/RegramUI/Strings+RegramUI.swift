import Foundation
import Localization

enum L {
    enum chat {
        static var sendAsHeader: String { Localization.translate(key: "Chat.SendAs.Header", hash: 0xd935198fa34dcbc8) }
    }

    enum chatList {
        static var filterAddToFolder: String { Localization.translate(key: "ChatList.Filter.AddToFolder", hash: 0xdf843eda176a8262) }
    }

    enum generalSettings {
        static var showCallsTab: String { Localization.translate(key: "GeneralSettings.ShowCallsTab", hash: 0x1bed0875cdb0837d) }
    }

    enum language {
        static var translateMessagesChannel: String { Localization.translate(key: "Language.TranslateMessages.Channel", hash: 0xe6ffcddb17466708) }
        static var translateMessagesHeader: String { Localization.translate(key: "Language.TranslateMessages.Header", hash: 0x60cda7cab7f6817c) }
    }

    enum message {
        static func actionsPanelSelectedCount(_ p1: Int) -> String { Localization.translate(key: "Message.ActionsPanel.SelectedCount_other", pluralHashes: .init(zeroHolder: 0xcc4b5c0fca5ef775, zero: 0xe581e6545d4c8589, one: 0x3bcf7508e7739480, two: 0xf49a419ddc87550a, few: 0xea1f24a0ad81c973, many: 0x17c85c6345709881, other: 0xa4314a763c8e796e), [p1]) }
        static var contextGoto: String { Localization.translate(key: "Message.Context.Goto", hash: 0xd4b5e288c6ced27d) }
        static var contextSelect: String { Localization.translate(key: "Message.Context.Select", hash: 0xb5ea8fb04be1be8d) }
    }

    enum modal {
        static var save: String { Localization.translate(key: "Modal.Save", hash: 0xa32c29c95383babb) }
    }

    enum navigation {
        static var done: String { Localization.translate(key: "Navigation.Done", hash: 0x229df821c93d785c) }
        static var edit: String { Localization.translate(key: "Navigation.Edit", hash: 0xef7c7d2439fca390) }
    }

    enum voiceOver {
        static var commonSearch: String { Localization.translate(key: "VoiceOver.Common.Search", hash: 0x84f706b2a146648e) }
        static var editingClearText: String { Localization.translate(key: "VoiceOver.Editing.ClearText", hash: 0xf50c483d3b57bb51) }
    }
}
