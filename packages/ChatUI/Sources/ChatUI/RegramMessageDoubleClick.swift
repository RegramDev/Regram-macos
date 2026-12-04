import Cocoa
import Postbox
import TelegramCore
import TelegramUtils
import MessageUtils
import RegramCore
import TGUIKit

func regramHandleMessageDoubleClick(_ item: any ChatHistoryMessageRow, showContextMenu: () -> Void) -> Bool {
    guard let message = item.message else { return false }
    let interaction = item.chatInteraction
    let settings = RegramPreferences.shared.settings(accountId: item.context.peerId.toInt64())
    let action = RGMessageDoubleClickAction.resolved(settings: settings, canEdit: canEditMessage(message, chatInteraction: interaction, context: item.context))
    let actions = item.historyRowActions
    switch action {
    case .disabled:
        return true
    case .sendReaction:
        _ = actions.react()
    case .showReactions:
        if item.canReact { showContextMenu() }
    case .reply:
        if interaction.presentation.canReplyInRestrictedMode, canReplyMessage(message, peerId: interaction.peerId, chatLocation: interaction.chatLocation, mode: interaction.mode) {
            _ = actions.reply()
        }
    case .edit:
        _ = actions.edit()
    case .translate:
        regramToggleQuickTranslation(item)
    case .repeatMessage, .repeatWithoutQuote:
        let messages = item.entry.messages
        if action == .repeatMessage { regramRepeatForward(messages, interaction: interaction) }
        else { regramRepeatCopy(messages, interaction: interaction) }
    }
    return true
}
