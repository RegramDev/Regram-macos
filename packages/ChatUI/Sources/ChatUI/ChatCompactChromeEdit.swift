import Cocoa
import TelegramUtils
import DateUtils
import Localization
import Postbox
import TelegramCore
import TelegramTheme
import TelegramContext
import TGUIKit
import RegramCore

extension ChatCompactChrome {
    private final class CachedThreadDateFormatter {
        let key: String
        let formatter: DateFormatter
        init(key: String, formatter: DateFormatter) {
            self.key = key
            self.formatter = formatter
        }
    }

    static func dateFormatter(showSeconds: Bool) -> DateFormatter {
        let locale = Locale.autoupdatingCurrent
        let timeZone = TimeZone.autoupdatingCurrent
        let calendar = Calendar.autoupdatingCurrent
        let cacheKey = showSeconds ? "regram.chatDateFormatter.sec" : "regram.chatDateFormatter"
        let configKey = "\(locale.identifier)|\(timeZone.identifier)|\(calendar.identifier)|\(showSeconds)"
        if let entry = Thread.current.threadDictionary[cacheKey] as? CachedThreadDateFormatter, entry.key == configKey {
            return entry.formatter
        }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.calendar = calendar
        formatter.timeStyle = showSeconds ? .medium : .short
        formatter.dateStyle = .none
        Thread.current.threadDictionary[cacheKey] = CachedThreadDateFormatter(key: configKey, formatter: formatter)
        return formatter
    }

    static func dateFormatter(accountId: Int64) -> DateFormatter {
        dateFormatter(showSeconds: RegramPreferences.shared.settings(accountId: accountId)["secondsInMessages"].bool)
    }

    struct Edit {
        let label: ChatHostSelectableText?
        let frame: CGRect?
        let lead: CGFloat
        let fullDateSuffix: String
    }

    static func supportsEdit(_ message: Message, interaction: ChatInteraction) -> Bool {
        true
    }

    static func edit(_ message: Message, interaction: ChatInteraction, presentation: TelegramPresentationTheme, isIncoming: Bool, lead: CGFloat, isList: Bool = false,
                     color: NSColor? = nil, group: [Message] = []) -> Edit?? {
        guard let attribute = group.compactMap(\.editedAttribute).min(by: { $0.date < $1.date }) ?? message.editedAttribute else { return .some(nil) }
        guard supportsEdit(message, interaction: interaction) else { return nil }
        let context = interaction.interactionContext
        let suffix = " (\(DateSelectorUtil.chatFullDateFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(attribute.date)))))"
        let visible = !attribute.isHidden && !interaction.isLogInteraction && !message.isScheduledMessage && message.id.peerId != context.peerId
        guard visible else { return Edit(label: nil, frame: nil, lead: lead, fullDateSuffix: suffix) }
        let string = NSAttributedString.initialize(string: primaryEdit(message, interaction: interaction, group: group)?.label ?? L.chat.messageEdited, color: color ?? (isList ? presentation.colors.grayText : presentation.chat.grayText(isIncoming, true)), font: isList ? .normal(.short) : .normal(.small))
        guard let label = line(string, interactions: TextViewInteractions()) else { return nil }
        var rect = NSMakeSize(.greatestFiniteMagnitude, ChatCompactRowGeometry.rightHeight).bounds.focus(label.layoutSize)
        rect.origin.x = lead + 2
        return Edit(label: label, frame: rect, lead: rect.maxX, fullDateSuffix: suffix)
    }

    static func primaryEdit(_ message: Message, interaction: ChatInteraction, group: [Message] = [], formatter: DateFormatter? = nil) -> (label: String, time: String)? {
        let context = interaction.interactionContext
        guard let attribute = group.compactMap(\.editedAttribute).min(by: { $0.date < $1.date }) ?? message.editedAttribute,
              !attribute.isHidden, !interaction.isLogInteraction, !message.isScheduledMessage, message.id.peerId != context.peerId,
              primaryEditedDate(context) else { return nil }
        let date = Date(timeIntervalSince1970: TimeInterval(attribute.date))
        let dateFormatter = formatter ?? self.dateFormatter(accountId: context.peerId.toInt64())
        if Calendar.current.isDateInToday(date) {
            return (L.chatRow.edited("\(L.time.today) \(L.time.at)"), dateFormatter.string(from: date))
        } else if Calendar.current.isDateInYesterday(date) {
            return (L.chatRow.edited("\(L.time.yesterday) \(L.time.at)"), dateFormatter.string(from: date))
        }
        return (L.chat.messageEdited, DateUtils.string(forLastSeen: attribute.date))
    }

    private static func primaryEditedDate(_ context: any AccountContextProtocol) -> Bool {
        #if LOOM_BENCH
        if ProcessInfo.processInfo.environment["SCREENLAB_PRIMARY_EDITED_DATE"] == "1" { return true }
        #endif
        return context.appConfiguration.getBoolValue("message_primary_edited_date", orElse: false)
    }

    static func stampTime(_ message: Message, group: [Message] = [], interaction: ChatInteraction, date: Date) -> String {
        if message.timestamp == scheduleWhenOnlineTimestamp { return L.chat.dateScheduledUntilOnline }
        let formatter = dateFormatter(accountId: interaction.interactionContext.peerId.toInt64())
        return primaryEdit(message, interaction: interaction, group: group, formatter: formatter)?.time
            ?? ChatCompactTextItem.repeatPrefix(message) + (interaction.mode == .scheduled ? botPrefix(message) : "") + formatter.string(from: date)
    }

    static func stampAttributedString(_ message: Message, group: [Message] = [], interaction: ChatInteraction, date: Date, color: NSColor, font: NSFont, includeBotPrefix: Bool = false, processing: Bool = false) -> NSAttributedString {
        let accountId = interaction.interactionContext.peerId.toInt64()
        let settings = RegramPreferences.shared.settings(accountId: accountId)
        let formatter = dateFormatter(showSeconds: settings["secondsInMessages"].bool)
        let base: String
        if processing {
            base = L.chat.videoProccessingMessageTime(formatter.string(from: date))
        } else if message.timestamp == scheduleWhenOnlineTimestamp {
            base = L.chat.dateScheduledUntilOnline
        } else if let edited = primaryEdit(message, interaction: interaction, group: group, formatter: formatter) {
            base = edited.time
        } else {
            base = ChatCompactTextItem.repeatPrefix(message) + (interaction.mode == .scheduled ? botPrefix(message) : "") + formatter.string(from: date)
        }
        let attr = NSMutableAttributedString(attributedString: .initialize(string: base, color: color, font: font))
        let showsRevoked = message.rgIsRevoked && settings.shouldRetainRevokedMessage(peerId: message.id.peerId.toInt64(), authorIsBot: (message.author as? TelegramUser)?.botInfo != nil)
        if showsRevoked {
            let marker = RegramRevokedMarker(settings: settings)
            if let label = marker.label(defaultText: regramLocalizedString("RevokedMarker.DefaultText", languageCode: appAppearance.languageCode)) {
                let markerColor = RegramRevokedMarker.rgb(marker.color).map {
                    NSColor(calibratedRed: CGFloat(($0 >> 16) & 255) / 255, green: CGFloat(($0 >> 8) & 255) / 255, blue: CGFloat($0 & 255) / 255, alpha: 1)
                } ?? color
                attr.insert(.initialize(string: label + " ", color: markerColor, font: font), at: 0)
            }
        }
        if settings["showMessageId"].bool, message.id.peerId.namespace == Namespaces.Peer.CloudChannel || message.id.peerId.namespace == Namespaces.Peer.CloudGroup {
            attr.insert(.initialize(string: "#\(message.id.id) ", color: color, font: font), at: 0)
        }
        if settings["showForwardedMessageDate"].bool, let forward = message.forwardInfo {
            let original = formatter.string(from: Date(timeIntervalSince1970: TimeInterval(forward.date)))
            attr.insert(.initialize(string: original + " → ", color: color, font: font), at: 0)
        }
        if includeBotPrefix, interaction.mode != .scheduled, let attribute = message.inlineBotAttribute, let peerId = attribute.peerId, let peer = message.peers[peerId] {
            attr.insert(.initialize(string: "\(attribute.title ?? peer.displayTitle), ", color: color, font: font), at: 0)
        }
        return attr
    }

    static func supportsEdit(_ messages: [Message], interaction: ChatInteraction) -> Bool {
        messages.allSatisfy { supportsEdit($0, interaction: interaction) }
    }

    static func addEdit(_ edit: Edit, stamp: CGRect) -> ChatLoomTextBubble.Text?? {
        guard let label = edit.label, let rect = edit.frame else { return .some(nil) }
        let origin = rect.offsetBy(dx: stamp.minX, dy: stamp.minY)
        guard ChatLoomTextBubble.valid(origin) else { return nil }
        return ChatLoomTextBubble.Text(label, drawingSize: label.host.size, origin: origin.origin)
    }
}
