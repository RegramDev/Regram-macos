import Cocoa
import Postbox
import TelegramCore
import ChatHistoryModel

func regramLoadedMessages(message: Message, interaction: ChatInteraction) -> [Message] {
    func findControllerView(_ view: NSView) -> ChatControllerView? {
        if let controllerView = view as? ChatControllerView, controllerView.chatInteraction === interaction {
            return controllerView
        }
        for child in view.subviews {
            if let found = findControllerView(child) { return found }
        }
        return nil
    }
    guard Thread.isMainThread, let contentView = interaction.interactionContext.window.contentView,
          let history = findControllerView(contentView)?.history else { return [] }
    var result: [Message] = []
    var ids = Set<MessageId>()
    history.enumerateItems { item in
        if let item = item as? ChatHistoryMessageRow, item.chatInteraction === interaction {
            for message in item.entry.messages where ids.insert(message.id).inserted { result.append(message) }
        }
        return true
    }
    return result.sorted { $0.index < $1.index }
}

func regramSelectMessagesFromSender(_ message: Message, interaction: ChatInteraction) -> [MessageId] {
    guard !interaction.disableSelectAbility, !interaction.isLogInteraction, let authorId = message.author?.id else { return [] }
    let threadId = interaction.chatLocation.threadId
    return Array(regramLoadedMessages(message: message, interaction: interaction).reversed().filter {
        $0.author?.id == authorId && $0.id.peerId == interaction.peerId && $0.id.namespace == Namespaces.Message.Cloud
            && (threadId == nil || $0.threadId == threadId) && !$0.media.contains(where: { $0 is TelegramMediaAction })
    }.prefix(100).map(\.id))
}

