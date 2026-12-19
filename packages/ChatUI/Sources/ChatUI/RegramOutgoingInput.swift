import Foundation
import Postbox
import TelegramCore
import TelegramContext
import InputView
import RezaCore

private func regramPanguInput(_ input: ChatTextInputState) -> ChatTextInputState {
    let protected = input.messageTextEntities([.Links, .Mentions, .Hashtags, .Commands]).compactMap { entity -> Range<Int>? in
        switch entity.type {
        case .Code, .Pre, .Url, .Email, .TextUrl, .TextMention, .Mention, .Hashtag, .BotCommand, .CustomEmoji, .BlockQuote, .FormattedDate: return entity.range
        default: return nil
        }
    }
    let transformed = RGFeaturePangu.transform(input.inputText, protectedUtf16Ranges: protected)
    let attributes = input.attributes.map { $0.updateRange(RGFeaturePangu.transformRange($0.range, insertedUtf16Offsets: transformed.insertedUtf16Offsets)) }
    let length = transformed.text.utf16.count
    return ChatTextInputState(inputText: transformed.text, selectionRange: length..<length, attributes: attributes)
}

public func regramEditingInput(_ input: ChatTextInputState, context: any AccountContextProtocol, peerId: PeerId? = nil) -> ChatTextInputState {
    let accountId = context.peerId.toInt64()
    let settings = RegramPreferences.shared.settings(accountId: accountId)
    guard settings["features.enablePanguOnEditing"].bool else { return input }
    if let peerId, settings.chatPreferences(accountId: accountId, peerId: peerId.toInt64()).panguSpacing == false {
        return input
    }
    return regramPanguInput(input)
}

public func regramReceivingText(_ text: NSAttributedString, accountId: Int64) -> NSAttributedString {
    guard RegramPreferences.shared.settings(accountId: accountId)["features.enablePanguOnReceiving"].bool else { return text }
    return RGFeaturePangu.transform(text)
}

public func regramOutgoingInput(_ input: ChatTextInputState, context: any AccountContextProtocol, peerId: PeerId) -> ChatTextInputState {
    let accountId = context.peerId.toInt64()
    let settings = RegramPreferences.shared.settings(accountId: accountId)
    let preferences = settings.chatPreferences(accountId: accountId, peerId: peerId.toInt64())
    var result = input
    if preferences.panguSpacing ?? settings["panguSpacing"].bool {
        result = regramPanguInput(input)
    }
    let format = preferences.formatting ?? settings["defaultOutgoingFormatting"].string
    guard format != "none", !result.inputText.isEmpty, !result.inputText.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("/") else { return result }
    let length = result.inputText.utf16.count
    let protected = result.messageTextEntities([.Links, .Mentions, .Hashtags, .Commands]).map(\.range).sorted { $0.lowerBound < $1.lowerBound }
    var ranges: [Range<Int>] = []
    var offset = 0
    for range in protected {
        if range.lowerBound > offset { ranges.append(offset..<min(length, range.lowerBound)) }
        offset = max(offset, range.upperBound)
    }
    if offset < length { ranges.append(offset..<length) }
    var attributes = result.attributes
    for range in ranges where !range.isEmpty {
        switch format {
        case "bold": attributes.append(.bold(range))
        case "italic": attributes.append(.italic(range))
        case "underline": attributes.append(.underline(range))
        case "strikethrough": attributes.append(.strikethrough(range))
        case "spoiler": attributes.append(.spoiler(range))
        default: break
        }
    }
    return ChatTextInputState(inputText: result.inputText, selectionRange: result.selectionRange, attributes: attributes)
}
