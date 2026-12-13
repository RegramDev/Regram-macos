import Postbox
import TGUIKit
import TelegramContext

public func RegramChatSettingsController(context: any AccountContextProtocol, peerId: PeerId, focusSetting: String? = nil) -> ViewController {
    RegramChatPreferencesController(context: context, peerId: peerId, focusSetting: focusSetting)
}
