import Cocoa
import TGUIKit
import Postbox
import TelegramContext
import InputDataUI
import LoomCore

public func AltTabSwitcherController(context: any AccountContextProtocol, data: AltTabSwitcherData) -> (controller: ModalViewController, switcher: AltTabSwitcher)? {
    guard !data.isEmpty, let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let switcher = AltTabSwitcher()
    guard let controller = makeAltTabSwitcherScreen(context: context, environment: environment, entries: data.entries, switcher: switcher) else { return nil }
    return (controller, switcher)
}

func makeAltTabSwitcherScreen(context: any AccountContextProtocol, environment: LoomUIEnvironment, entries: [AltTabSwitcherEntry], switcher: AltTabSwitcher) -> ModalViewController? {
    let session = AltTabSwitcherLoomLibrary.make(context: context, entries: entries, switcher: switcher)
    let size = AltTabSwitcherLoomLibrary.size(entries.count)
    let controller = LoomScreens.make(
        .bundled(id: "chat.switcher", bundle: .module),
        environment: environment,
        account: context,
        libraries: session.libraries,
        images: session.images,
        meta: ["width": .double(Double(size.width)), "height": .double(Double(size.height))]
    ) as? ModalViewController
    switcher.controller = controller
    return controller
}
