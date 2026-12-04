import Cocoa
import InputDataUI
import LoomCore
import TelegramContext
import TGUIKit

public func ChatListFiltersListController(context: any AccountContextProtocol, environment: SidebarUIEnvironment, focusOnTags: Bool = false) -> ViewController {
    guard let loom = (context as? LoomUIContextProviding)?.loomUI else { return ViewController() }
    let images = ChatListFiltersImages(environment: environment, fallback: (context as? LoomUIContextProviding)?.loomImages)
    let state: [String: Value] = focusOnTags ? ["focus": .string("tags")] : [:]
    let screen = LoomScreens.make(.bundled(id: "settings.folders", bundle: .module), environment: ChatListFiltersLoomLibrary.controlEnvironment(loom), account: context, state: state, libraries: ChatListFiltersLoomLibrary.make(context: context, environment: environment, images: images), images: images)
    return screen ?? ViewController()
}
