import ChatUI
import Cocoa
import Localization
import NotificationsCore
import Postbox
import RezaCore
import TGUIKit
import TelegramCore

func installNotificationListenerHooks() {
    let deliverNotification: (NSUserNotification) -> Void = { notification in
        _ = UNUserNotifications.authorizationStatus.start(next: { status in
            switch status {
            case .authorized:
                UNUserNotifications.current?.add(notification)
            case .notDetermined:
                UNUserNotifications.current?.authorize { manager in
                    manager.add(notification)
                }
            default:
                break
            }
        })
    }

    NotificationListenerHooks.install(.init(
        isKeyWindow: { appDelegate?.accountContext(for: $0)?.window.isKeyWindow },
        deliver: deliverNotification
    ))

    RegramKeywordMonitorHooks.shared = RegramKeywordMonitorHooks(
        isKeyWindow: { appDelegate?.accountContext(for: $0)?.window.isKeyWindow },
        currentFocusedPeer: { accountId in
            guard let context = appDelegate?.accountContext(for: accountId) else { return nil }
            return (context.bindings.rootNavigation().controller as? ChatController)?.chatInteraction.peerId
        },
        deliver: deliverNotification,
        presentBanner: { accountId, title, body, messageId, threadId in
            guard NSApp.isActive else { return }
            guard let targetWindow = appDelegate?.accountContext(for: accountId)?.window
                ?? appDelegate?.focusedAccountContext?.window
                ?? appDelegate?.window else { return }
            let buttonTitle = regramLocalizedString("KeywordMonitor.Banner.Jump", languageCode: appCurrentLanguage.primaryLanguage.languageCode)
            showModalText(for: targetWindow, text: body, title: title, button: buttonTitle, callback: { _ in
                appDelegate?.navigateToKeywordMonitorMessage(accountId: accountId, messageId: messageId, threadId: threadId)
            })
        }
    )
}
