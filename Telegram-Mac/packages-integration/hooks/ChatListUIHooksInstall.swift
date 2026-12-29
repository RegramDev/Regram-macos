import TelegramMediaUtils
import Cocoa
import Localization
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import ChatListUI
import ForumSettingsUI
import SidebarUI
import CrashReports
import ApiCredentials
import ChatUI
import GalleryUI
import PreviewSenderUI
import TelegramContext
import RezaCore
import AlertsUI

extension FWDNavigationAction: @retroactive ChatListForwardAction {

}

extension PeerInfoController: @retroactive ChatListPeerInfoController {

}

extension ChatController: @retroactive ChatListChatController {

}

private let crashReportStore = CrashReportStore(handledKey: "crashReports.handledUntil." + ApiEnvironment.prefix)

private let harnessBundleIdentifier = "org.telegram.agent-harness"
private let harnessCrashReportStore = CrashReportStore(handledKey: "crashReports.teleharness.handledUntil." + ApiEnvironment.prefix, processName: "Dictator", formerNames: ["Teleharness"], bundleIdentifier: harnessBundleIdentifier)

private var crashReportSource: String {
    #if APP_STORE
    return "appstore"
    #elseif STABLE
    return "stable"
    #elseif BETA
    return "beta"
    #elseif ALPHA
    return "alpha"
    #elseif GITHUB
    return "github"
    #else
    return "debug"
    #endif
}

private func rezaFeedbackLocalized(_ key: String, fallback: String) -> String {
    let value = regramLocalizedString(key, languageCode: appCurrentLanguage.primaryLanguage.languageCode)
    return value == key ? fallback : value
}

private func crashReportIcon(bundleIdentifier: String? = nil) -> CGImage? {
    var rect = NSMakeRect(0, 0, 60, 60)
    let image = bundleIdentifier.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }.map { NSWorkspace.shared.icon(forFile: $0.path) } ?? NSApp.applicationIconImage
    return image?.cgImage(forProposedRect: &rect, context: nil, hints: nil)
}

private func submitRezaCrashFeedback(_ reports: [CrashReport], appName: String, store: CrashReportStore, context: AccountContext) {
    let newest = reports.first
    let bundleVersion = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? ""
    let bundleBuild = (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? ""
    let appVersion = (newest?.appVersion.isEmpty == false ? newest?.appVersion : nil) ?? bundleVersion
    let buildVersion = (newest?.buildVersion.isEmpty == false ? newest?.buildVersion : nil) ?? bundleBuild
    let channel = crashReportSource

    let prepareSignal = Signal<CrashFeedbackPayload, NoError> { subscriber in
        Queue.concurrentDefaultQueue().async {
            let payload = CrashReportStore.buildFeedbackPayload(
                reports: reports,
                appName: appName,
                appVersion: appVersion,
                buildVersion: buildVersion,
                channel: channel
            )
            subscriber.putNext(payload)
            subscriber.putCompletion()
        }
        return EmptyDisposable
    }

    _ = (showModalProgress(signal: prepareSignal, for: context.window) |> deliverOnMainQueue).start(next: { payload in
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        let copied = pasteboard.setString(payload.summary, forType: .string)

        if !payload.reportURLs.isEmpty {
            NSWorkspace.shared.activateFileViewerSelecting(payload.reportURLs)
        }

        let opened = NSWorkspace.shared.open(payload.issueURL)
        store.markHandledIfSucceeded(reports, succeeded: opened)

        if opened {
            let header = rezaFeedbackLocalized("Feedback.SuccessTitle", fallback: "Feedback Page Opened")
            let info: String
            if !payload.reportURLs.isEmpty {
                info = rezaFeedbackLocalized(
                    "Feedback.SuccessWithLogs",
                    fallback: "The diagnostic summary has been copied to your clipboard, the GitHub feedback page has opened in your browser, and the crash log files have been revealed in Finder so you can attach them."
                )
            } else {
                info = rezaFeedbackLocalized(
                    "Feedback.SuccessNoLogs",
                    fallback: "The diagnostic summary has been copied to your clipboard and the GitHub feedback page has opened in your browser."
                )
            }
            alert(for: context.window, header: header, info: info)
        } else {
            let header = rezaFeedbackLocalized("Feedback.FailedTitle", fallback: "Could Not Open Feedback Page")
            let info = copied
                ? rezaFeedbackLocalized(
                    "Feedback.FailedCopied",
                    fallback: "Could not open your browser automatically. The diagnostic summary has been copied to your clipboard—please submit it at https://github.com/RegramDev/Regram-macos/issues/new."
                )
                : rezaFeedbackLocalized(
                    "Feedback.FailedInfo",
                    fallback: "Could not open the feedback page or copy diagnostic details. Please try again or visit https://github.com/RegramDev/Regram-macos/issues/new."
                )
            alert(for: context.window, header: header, info: info)
        }
    })
}

func mapChatListInAppLink(_ link: inAppLink) -> ChatListInAppLink {
    switch link {
    case let .followResolvedName(link, username, postId, forceProfile, context, action, callback):
        return .followResolvedName(link: link, username: username, postId: postId, forceProfile: forceProfile, context: context, action: action, callback: callback)
    default:
        return .other
    }
}

func makeChatListCrashReportCard(_ context: any AccountContextProtocol) -> Signal<ChatListCrashReportCard?, NoError> {
    return combineLatest(crashReportStore.reports, harnessCrashReportStore.reports) |> deliverOnMainQueue |> map { reports, harnessReports -> ChatListCrashReportCard? in
        if let newest = reports.first {
            let title: String
            if reports.count == 1 {
                title = rezaFeedbackLocalized("Feedback.CrashCardTitle", fallback: "Reza quit unexpectedly")
            } else {
                let template = rezaFeedbackLocalized("Feedback.CrashCardTitleTimes", fallback: "Reza quit unexpectedly (%d times)")
                title = String(format: template, reports.count)
            }
            let info = rezaFeedbackLocalized("Feedback.CrashCardInfo", fallback: "Click to open a pre-filled feedback report and reveal crash logs")
            return ChatListCrashReportCard(id: newest.incidentId, title: title, info: info, icon: crashReportIcon(), action: {
                submitRezaCrashFeedback(reports, appName: "Reza", store: crashReportStore, context: context.concrete)
            }, dismiss: {
                crashReportStore.markHandled(reports)
            })
        }
        guard let newest = harnessReports.first else {
            return nil
        }
        let title = L.chatListUI.hooksInstallDictatorQuitUnexpectedly(harnessReports.count)
        let info = rezaFeedbackLocalized("Feedback.CrashCardInfo", fallback: "Click to open a pre-filled feedback report and reveal crash logs")
        return ChatListCrashReportCard(id: newest.incidentId, title: title, info: info, icon: crashReportIcon(bundleIdentifier: harnessBundleIdentifier), action: {
            submitRezaCrashFeedback(harnessReports, appName: "Dictator", store: harnessCrashReportStore, context: context.concrete)
        }, dismiss: {
            harnessCrashReportStore.markHandled(harnessReports)
        })
    }
}

func installChatListUIHooks() {
    var hooks = ChatListUIHooks(appPasslock: {
        return (NSApp.delegate as? AppDelegate)?.passlock
    }, externalContext: { peerId, accountId in
        return appDelegate?.supportAccountContextValue?.getExternalContext(peerId: peerId, accountId: accountId)
    }, chatListFilterId: { filter in
        return filter.id
    })
    hooks.showRecentDownloadedGallery = { context, message, interaction in
        showChatGallery(context: context, message: message, interaction, nil, type: .recentDownloaded, chatMode: nil, chatLocation: nil)
    }
    hooks.showQuickLookPreview = { context, media, stableId, interaction in
        QuickLookPreview.current.show(context: context, with: media, stableId: stableId, interaction)
    }
    ChatListUIHooks.install(hooks)
    AppActions.register(.forumRandomTopicColor) { _, _ in
        return ForumUI.randomTopicColor()
    }
    AppActions.register(.forumMakeIconFile) { _, input in
        return ForumUI.makeIconFile(title: input.0, iconColor: input.1, isGeneral: input.2)
    }
    AppActions.register(.forumOpenTopic) { context, input in
        return ForumUI.openTopic(input.0, peerId: input.1, context: context)
    }
}
