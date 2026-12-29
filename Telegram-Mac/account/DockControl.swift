import Foundation
import TelegramCore
import Postbox
import SwiftSignalKit
import ApiCredentials
import InAppSettings
import TelegramContext
import TelegramTheme
import RezaServices

extension TelegramApplicationIcons.Icon {
    var path: String {
        return iconsFolder + "/" + self.file.fileName!
    }

    func resourcePath(_ context: any AccountContextProtocol) -> String? {
        if self.file.fileName == TelegramApplicationIcons.Icon.defaultIconName {
            return nil
        } else {
            return context.account.postbox.mediaBox.resourceStoragePath(self.file.resource)
        }
    }

    var isPremium: Bool {
        if let fileName = file.fileName, fileName.contains("Premium") {
            return true
        }
        return false
    }

    static let defaultIconName = "Default.icns"
}

private var iconsFolder: String {
    return ApiEnvironment.containerURL!.appendingPathComponent("icons").path
}

final class DockControl {
    private let promise: ValuePromise<TelegramApplicationIcons> = .init()

    var icons: Signal<TelegramApplicationIcons, NoError> {
        return promise.get()
    }

    private let disposable = MetaDisposable()
    private let fetch = DisposableSet()
    private let engine: TelegramEngine
    private let accountManager: AccountManager<TelegramAccountManagerTypes>
    private let update = MetaDisposable()
    private let applyResource = MetaDisposable()

    init(_ engine: TelegramEngine, accountManager: AccountManager<TelegramAccountManagerTypes>, isPrimary: Bool = true) {
        self.engine = engine
        self.accountManager = accountManager
        loadResources()
        if isPrimary {
            observeSelection()
        }
    }

    private func loadResources() {
        disposable.set((engine.resources.applicationIcons() |> deliverOnMainQueue).start(next: { [weak self] icons in
            self?.update(icons)
        }))
    }

    private func update(_ icons: TelegramApplicationIcons) {
        for icon in icons.icons {
            let fetchDispsable = fetchedMediaResource(mediaBox: engine.account.postbox.mediaBox, userLocation: .other, userContentType: .other, reference: .media(media: AnyMediaReference.message(message: icon.reference, media: icon.file), resource: icon.file.resource)).start()
            fetch.add(fetchDispsable)
        }
        self.promise.set(icons)
    }

    private func observeSelection() {
        let signal = combineLatest(RegramBranding.selection, appearanceSignal |> map { $0.presentation.colors.isDark } |> distinctUntilChanged)
        |> deliverOnMainQueue
        update.set(signal.start(next: { _, isDark in
            RegramBranding.applyCurrentIcon(dark: isDark)
        }))
    }

    func clear() {
        update.dispose()
        fetch.dispose()
        disposable.dispose()
        applyResource.dispose()
    }

    deinit {
        clear()
    }
}
