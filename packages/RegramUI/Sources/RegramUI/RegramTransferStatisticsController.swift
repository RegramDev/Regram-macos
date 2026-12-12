import TGUIKit
import TelegramContext

public func RegramTransferStatisticsController(context: any AccountContextProtocol) -> ViewController {
    RegramDiagnosticsController(context: context, focusSetting: "transfer")
}
