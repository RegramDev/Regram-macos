import Cocoa
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import SwiftSignalKit
import TGUIKit

public struct RegramAppUpdateSnapshot: Equatable {
    public let status: String
    public let actionTitle: String
    public let actionColor: String
    public let actionLoading: Bool
    public let actionEnabled: Bool
    public let statusFooter: String
    public let statusFooterRed: Bool
    public let version: String
    public let newestHeader: String
    public let changelog: String
    public let automaticCheck: Bool
    public let automaticCheckTitle: String
    public let automaticDownload: Bool
    public let automaticDownloadTitle: String
    public let installOnQuit: Bool
    public let installOnQuitTitle: String
    public let automaticNotice: String
    public let currentVersionLabel: String
    public let currentVersion: String
    public let githubTitle: String
    public let sourceTitle: String

    public init(
        status: String,
        actionTitle: String,
        actionColor: String,
        actionLoading: Bool,
        actionEnabled: Bool,
        statusFooter: String,
        statusFooterRed: Bool,
        version: String,
        newestHeader: String,
        changelog: String,
        automaticCheck: Bool,
        automaticCheckTitle: String,
        automaticDownload: Bool,
        automaticDownloadTitle: String,
        installOnQuit: Bool,
        installOnQuitTitle: String,
        automaticNotice: String,
        currentVersionLabel: String,
        currentVersion: String,
        githubTitle: String,
        sourceTitle: String
    ) {
        self.status = status
        self.actionTitle = actionTitle
        self.actionColor = actionColor
        self.actionLoading = actionLoading
        self.actionEnabled = actionEnabled
        self.statusFooter = statusFooter
        self.statusFooterRed = statusFooterRed
        self.version = version
        self.newestHeader = newestHeader
        self.changelog = changelog
        self.automaticCheck = automaticCheck
        self.automaticCheckTitle = automaticCheckTitle
        self.automaticDownload = automaticDownload
        self.automaticDownloadTitle = automaticDownloadTitle
        self.installOnQuit = installOnQuit
        self.installOnQuitTitle = installOnQuitTitle
        self.automaticNotice = automaticNotice
        self.currentVersionLabel = currentVersionLabel
        self.currentVersion = currentVersion
        self.githubTitle = githubTitle
        self.sourceTitle = sourceTitle
    }

    var loomValue: Value {
        .record([
            "status": .string(status),
            "actionTitle": .string(actionTitle),
            "actionColor": .string(actionColor),
            "actionLoading": .bool(actionLoading),
            "actionEnabled": .bool(actionEnabled),
            "statusFooter": .string(statusFooter),
            "statusFooterRed": .bool(statusFooterRed),
            "version": .string(version),
            "newestHeader": .string(newestHeader),
            "changelog": .string(changelog),
            "automaticCheck": .bool(automaticCheck),
            "automaticCheckTitle": .string(automaticCheckTitle),
            "automaticDownload": .bool(automaticDownload),
            "automaticDownloadTitle": .string(automaticDownloadTitle),
            "installOnQuit": .bool(installOnQuit),
            "installOnQuitTitle": .string(installOnQuitTitle),
            "automaticNotice": .string(automaticNotice),
            "currentVersionLabel": .string(currentVersionLabel),
            "currentVersion": .string(currentVersion),
            "githubTitle": .string(githubTitle),
            "sourceTitle": .string(sourceTitle)
        ])
    }
}

public struct RegramAppUpdateActions {
    public let check: () -> Void
    public let download: () -> Void
    public let install: () -> Void
    public let toggleAutomaticCheck: () -> Void
    public let toggleAutomaticDownload: () -> Void
    public let toggleInstallOnQuit: () -> Void
    public let openGitHub: () -> Void
    public let openSource: () -> Void

    public init(
        check: @escaping () -> Void,
        download: @escaping () -> Void,
        install: @escaping () -> Void,
        toggleAutomaticCheck: @escaping () -> Void,
        toggleAutomaticDownload: @escaping () -> Void,
        toggleInstallOnQuit: @escaping () -> Void,
        openGitHub: @escaping () -> Void,
        openSource: @escaping () -> Void
    ) {
        self.check = check
        self.download = download
        self.install = install
        self.toggleAutomaticCheck = toggleAutomaticCheck
        self.toggleAutomaticDownload = toggleAutomaticDownload
        self.toggleInstallOnQuit = toggleInstallOnQuit
        self.openGitHub = openGitHub
        self.openSource = openSource
    }
}

public func RegramAppUpdateLoomController(
    environment: LoomUIEnvironment,
    account: AnyObject?,
    title: String,
    state: Signal<RegramAppUpdateSnapshot, NoError>,
    actions: RegramAppUpdateActions
) -> ViewController? {
    let libraries = LoomLibraries([LoomTelegramLibraries.rezaAppUpdate])
    libraries.implementSource("rezaAppUpdate.state") { _, _, update in
        let disposable = (state |> deliverOnMainQueue).startStrict(next: { snapshot in
            update(snapshot.loomValue)
        })
        return { disposable.dispose() }
    }
    libraries.implementAction("rezaAppUpdate.check") { _, _ in actions.check() }
    libraries.implementAction("rezaAppUpdate.download") { _, _ in actions.download() }
    libraries.implementAction("rezaAppUpdate.install") { _, _ in actions.install() }
    libraries.implementAction("rezaAppUpdate.toggleAutomaticCheck") { _, _ in actions.toggleAutomaticCheck() }
    libraries.implementAction("rezaAppUpdate.toggleAutomaticDownload") { _, _ in actions.toggleAutomaticDownload() }
    libraries.implementAction("rezaAppUpdate.toggleInstallOnQuit") { _, _ in actions.toggleInstallOnQuit() }
    libraries.implementAction("rezaAppUpdate.openGitHub") { _, _ in actions.openGitHub() }
    libraries.implementAction("rezaAppUpdate.openSource") { _, _ in actions.openSource() }
    guard let controller = LoomScreens.make(
        .bundled(id: "reza.appupdate", bundle: .module),
        environment: environment,
        account: account,
        title: title,
        libraries: libraries
    ) else { return nil }
    tagRegramLoomScreen(controller, identifier: "regram.appupdate")
    return controller
}
