import AppKit
import Postbox
import RezaCore
import SwiftSignalKit
import TelegramCore

struct RGAdRichLayout {
    let text: String
    let entities: [RGAdEntity]
    let blocks: [RGAdRange]
    let blockTexts: [String]
}

private func rgAdRichTexts(_ block: InstantPageBlock, depth: Int = 0) -> [(RichText, RGAdEntity.Kind?)] {
    guard depth <= 32 else { return [] }
    func nested(_ blocks: [InstantPageBlock]) -> [(RichText, RGAdEntity.Kind?)] { blocks.flatMap { rgAdRichTexts($0, depth: depth + 1) } }
    func caption(_ value: InstantPageCaption) -> [(RichText, RGAdEntity.Kind?)] { [(value.text, nil), (value.credit, nil)] }
    switch block {
    case let .title(text), let .subtitle(text), let .header(text), let .subheader(text), let .paragraph(text), let .footer(text), let .kicker(text), let .thinking(text):
        return [(text, nil)]
    case let .heading(text, _), let .authorDate(text, _):
        return [(text, nil)]
    case let .preformatted(text, _):
        return [(text, .code)]
    case let .list(items, _):
        return items.flatMap { item -> [(RichText, RGAdEntity.Kind?)] in
            switch item {
            case let .text(text, _, _): return [(text, nil)]
            case let .blocks(blocks, _, _): return nested(blocks)
            case .unknown: return []
            }
        }
    case let .blockQuote(blocks, text, _):
        let quoted: [(RichText, RGAdEntity.Kind?)] = nested(blocks).map { ($0.0, $0.1 ?? .quote) }
        return quoted + [(text, .quote)]
    case let .details(title, blocks, _):
        return [(title, nil)] + nested(blocks)
    case let .pullQuote(text, textCaption):
        return [(text, .quote), (textCaption, .quote)]
    case let .cover(value):
        return rgAdRichTexts(value, depth: depth + 1)
    case let .table(title, rows, _, _, _):
        let cells: [(RichText, RGAdEntity.Kind?)] = rows.flatMap { row in row.cells.compactMap { cell -> (RichText, RGAdEntity.Kind?)? in cell.text.map { ($0, nil) } } }
        return [(title, nil)] + cells
    case let .postEmbed(_, _, _, _, _, blocks, value), let .collage(blocks, value), let .slideshow(blocks, value):
        return nested(blocks) + caption(value)
    case let .image(_, value, url, _, _):
        let text: RichText = (url.map { !$0.isEmpty } ?? false) ? .url(text: value.text, url: url!, webpageId: nil) : value.text
        return [(text, nil), (value.credit, nil)]
    case let .video(_, value, _, _, _), let .audio(_, value), let .document(_, value), let .webEmbed(_, _, _, value, _, _, _), let .map(_, _, _, _, value):
        return caption(value)
    case let .buttonRow(_, buttons):
        return buttons.map { button -> (RichText, RGAdEntity.Kind?) in (RichText.url(text: button.text, url: rgAdButtonTarget(button.action) ?? "", webpageId: nil), nil) }
    case let .relatedArticles(title, articles):
        let items: [(RichText, RGAdEntity.Kind?)] = articles.flatMap { article -> [(RichText, RGAdEntity.Kind?)] in
            var result: [(RichText, RGAdEntity.Kind?)] = []
            if let articleTitle = article.title, !articleTitle.isEmpty {
                result.append((article.url.isEmpty ? .plain(articleTitle) : .url(text: .plain(articleTitle), url: article.url, webpageId: nil), nil))
            }
            if let description = article.description, !description.isEmpty {
                result.append((.plain(description), nil))
            }
            return result
        }
        return [(title, nil)] + items
    default:
        return []
    }
}

private func rgAdButtonTarget(_ action: ReplyMarkupButtonAction) -> String? {
    switch action {
    case .url(let url), .urlAuth(let url, _), .openWebView(let url, _): return url
    default: return nil
    }
}

private func rgAdAppend(_ rich: RichText, kind: RGAdEntity.Kind?, text: NSMutableString, entities: inout [RGAdEntity], depth: Int = 0) {
    guard depth <= 64 else { return }
    let start = text.length
    func walk(_ value: RichText) { rgAdAppend(value, kind: nil, text: text, entities: &entities, depth: depth + 1) }
    func mark(_ kind: RGAdEntity.Kind, _ value: String?) {
        if text.length > start { entities.append(RGAdEntity(range: RGAdRange(start, text.length), kind: kind, value: value)) }
    }
    switch rich {
    case .empty, .image: break
    case let .plain(string): text.append(string)
    case let .formula(latex): text.append(latex)
    case let .textCustomEmoji(fileId, alt):
        text.append(alt)
        mark(.customEmoji, String(fileId))
    case let .url(value, url, _):
        walk(value)
        if !url.isEmpty { mark(.link, url) }
    case let .textAutoUrl(value):
        walk(value)
        mark(.link, text.substring(from: start))
    case let .textMention(value):
        walk(value)
        mark(.mention, text.substring(from: start))
    case let .textMentionName(value, _):
        walk(value)
        mark(.mention, nil)
    case let .fixed(value):
        walk(value)
        mark(.code, nil)
    case let .concat(values):
        values.forEach(walk)
    case let .bold(value), let .italic(value), let .underline(value), let .strikethrough(value), let .subscript(value), let .superscript(value), let .marked(value), let .textSpoiler(value), let .textAutoEmail(value), let .textAutoPhone(value), let .textBankCard(value), let .textTonAddress(value), let .textBotCommand(value), let .textCashtag(value), let .textHashtag(value):
        walk(value)
    case let .email(value, _), let .phone(value, _), let .anchor(value, _), let .textDate(value, _, _):
        walk(value)
    case let .textButton(button):
        walk(button.text)
        if let target = rgAdButtonTarget(button.action) { mark(.link, target) }
    }
    if let kind { mark(kind, nil) }
}

func rgAdRichLayout(_ page: InstantPage) -> RGAdRichLayout {
    let text = NSMutableString()
    var entities: [RGAdEntity] = []
    var blocks: [RGAdRange] = []
    var blockTexts: [String] = []
    for block in page.blocks {
        let blockText = NSMutableString()
        var blockEntities: [RGAdEntity] = []
        for part in rgAdRichTexts(block) {
            let partText = NSMutableString()
            var partEntities: [RGAdEntity] = []
            rgAdAppend(part.0, kind: part.1, text: partText, entities: &partEntities)
            guard partText.length > 0 else { continue }
            if blockText.length > 0, !blockText.hasSuffix("\n") { blockText.append("\n") }
            let partBase = blockText.length
            blockText.append(partText as String)
            for entity in partEntities {
                blockEntities.append(RGAdEntity(range: RGAdRange(entity.range.lower + partBase, entity.range.upper + partBase), kind: entity.kind, value: entity.value))
            }
        }
        guard blockText.length > 0 else {
            blocks.append(RGAdRange(text.length, text.length))
            blockTexts.append("")
            continue
        }
        if text.length > 0 { text.append("\n") }
        let start = text.length
        text.append(blockText as String)
        for entity in blockEntities {
            entities.append(RGAdEntity(range: RGAdRange(entity.range.lower + start, entity.range.upper + start), kind: entity.kind, value: entity.value))
        }
        blocks.append(RGAdRange(start, text.length))
        blockTexts.append(blockText as String)
    }
    let resultText = text as String
    return RGAdRichLayout(text: resultText, entities: rgAdSanitizeEntities(entities, in: resultText), blocks: blocks, blockTexts: blockTexts)
}

func rgAdRichPage(_ message: Message) -> InstantPage? {
    guard let rich = message.attributes.first(where: { $0 is RichTextMessageAttribute }) as? RichTextMessageAttribute else { return nil }
    return rich.fullInstantPage ?? rich.instantPage
}

private func rgAdRichTextUTF16Length(_ rich: RichText, depth: Int = 0) -> Int {
    guard depth <= 64 else { return 0 }
    func walk(_ value: RichText) -> Int { rgAdRichTextUTF16Length(value, depth: depth + 1) }
    switch rich {
    case .empty, .image: return 0
    case let .plain(string): return (string as NSString).length
    case let .formula(latex): return (latex as NSString).length
    case let .textCustomEmoji(_, alt): return (alt as NSString).length
    case let .concat(values): return values.reduce(0) { $0 + walk($1) }
    case let .url(value, _, _), let .textAutoUrl(value), let .textMention(value), let .textMentionName(value, _),
         let .fixed(value), let .bold(value), let .italic(value), let .underline(value), let .strikethrough(value),
         let .subscript(value), let .superscript(value), let .marked(value), let .textSpoiler(value),
         let .textAutoEmail(value), let .textAutoPhone(value), let .textBankCard(value), let .textTonAddress(value),
         let .textBotCommand(value), let .textCashtag(value), let .textHashtag(value),
         let .email(value, _), let .phone(value, _), let .anchor(value, _), let .textDate(value, _, _):
        return walk(value)
    case let .textButton(button):
        return walk(button.text)
    }
}

private func rgAdRangeIsFullyRemoved(_ range: RGAdRange, source: NSString, removed: [RGAdRange]) -> Bool {
    var lower = range.lower
    var upper = range.upper
    while lower < upper, let scalar = UnicodeScalar(source.character(at: lower)), CharacterSet.whitespacesAndNewlines.contains(scalar) { lower += 1 }
    while upper > lower, let scalar = UnicodeScalar(source.character(at: upper - 1)), CharacterSet.whitespacesAndNewlines.contains(scalar) { upper -= 1 }
    guard upper > lower else { return false }
    var cursor = lower
    for cut in removed where cut.upper > cursor && cut.lower <= cursor {
        cursor = max(cursor, cut.upper)
        if cursor >= upper { return true }
    }
    return cursor >= upper
}

private func rgAdStripString(_ string: String, base: Int, removed: [RGAdRange]) -> String {
    let ns = string as NSString
    let length = ns.length
    guard length > 0 else { return string }
    let range = RGAdRange(base, base + length)
    guard removed.contains(where: { $0.intersects(range) }) else { return string }
    let out = NSMutableString()
    var local = 0
    for cut in removed {
        let cutStart = max(0, min(length, cut.lower - base))
        let cutEnd = max(0, min(length, cut.upper - base))
        if cutStart > local {
            out.append(ns.substring(with: NSRange(location: local, length: cutStart - local)))
        }
        local = max(local, cutEnd)
        if local >= length { break }
    }
    if local < length {
        out.append(ns.substring(with: NSRange(location: local, length: length - local)))
    }
    return out as String
}

private func rgAdTrimRichText(_ rich: RichText, cursor: inout Int, removed: [RGAdRange], depth: Int = 0) -> RichText {
    guard depth <= 64 else { return rich }
    func trim(_ value: RichText) -> RichText { rgAdTrimRichText(value, cursor: &cursor, removed: removed, depth: depth + 1) }
    switch rich {
    case .empty, .image:
        return rich
    case let .plain(string):
        let length = (string as NSString).length
        let base = cursor
        cursor += length
        return .plain(rgAdStripString(string, base: base, removed: removed))
    case let .formula(latex):
        let length = (latex as NSString).length
        let range = RGAdRange(cursor, cursor + length)
        cursor += length
        return removed.contains(where: { $0.intersects(range) }) ? .empty : rich
    case let .textCustomEmoji(_, alt):
        let length = (alt as NSString).length
        let range = RGAdRange(cursor, cursor + length)
        cursor += length
        return removed.contains(where: { $0.intersects(range) }) ? .empty : rich
    case let .concat(values):
        let mapped = values.map(trim).filter { !$0.plainText.isEmpty || rgAdRichTextHasNonTextAtom($0) }
        return mapped.isEmpty ? .empty : (mapped.count == 1 ? mapped[0] : .concat(mapped))
    case let .bold(value): return .bold(trim(value))
    case let .italic(value): return .italic(trim(value))
    case let .underline(value): return .underline(trim(value))
    case let .strikethrough(value): return .strikethrough(trim(value))
    case let .fixed(value): return .fixed(trim(value))
    case let .subscript(value): return .subscript(trim(value))
    case let .superscript(value): return .superscript(trim(value))
    case let .marked(value): return .marked(trim(value))
    case let .textSpoiler(value): return .textSpoiler(text: trim(value))
    case let .url(value, url, webpageId):
        let inner = trim(value)
        return inner.plainText.isEmpty && !rgAdRichTextHasNonTextAtom(inner) ? .empty : .url(text: inner, url: url, webpageId: webpageId)
    case let .email(value, email):
        let inner = trim(value)
        return inner.plainText.isEmpty ? .empty : .email(text: inner, email: email)
    case let .phone(value, phone):
        let inner = trim(value)
        return inner.plainText.isEmpty ? .empty : .phone(text: inner, phone: phone)
    case let .anchor(value, name):
        return .anchor(text: trim(value), name: name)
    case let .textAutoEmail(value): return .textAutoEmail(text: trim(value))
    case let .textAutoPhone(value): return .textAutoPhone(text: trim(value))
    case let .textAutoUrl(value): return .textAutoUrl(text: trim(value))
    case let .textBankCard(value): return .textBankCard(text: trim(value))
    case let .textTonAddress(value): return .textTonAddress(text: trim(value))
    case let .textBotCommand(value): return .textBotCommand(text: trim(value))
    case let .textCashtag(value): return .textCashtag(text: trim(value))
    case let .textHashtag(value): return .textHashtag(text: trim(value))
    case let .textMention(value): return .textMention(text: trim(value))
    case let .textMentionName(value, peerId): return .textMentionName(text: trim(value), peerId: peerId)
    case let .textDate(value, date, format): return .textDate(text: trim(value), date: date, format: format)
    case let .textButton(button):
        let inner = trim(button.text)
        return inner.plainText.isEmpty && !rgAdRichTextHasNonTextAtom(inner) ? .empty : .textButton(InstantPageButton(text: inner, action: button.action, color: button.color, isLink: button.isLink))
    }
}

private func rgAdRichTextHasNonTextAtom(_ rich: RichText, depth: Int = 0) -> Bool {
    guard depth <= 64 else { return false }
    switch rich {
    case .image, .formula, .textCustomEmoji: return true
    case let .concat(values): return values.contains { rgAdRichTextHasNonTextAtom($0, depth: depth + 1) }
    case let .bold(v), let .italic(v), let .underline(v), let .strikethrough(v), let .fixed(v),
         let .subscript(v), let .superscript(v), let .marked(v), let .textSpoiler(v),
         let .url(v, _, _), let .email(v, _), let .phone(v, _), let .anchor(v, _),
         let .textAutoEmail(v), let .textAutoPhone(v), let .textAutoUrl(v), let .textBankCard(v),
         let .textTonAddress(v), let .textBotCommand(v), let .textCashtag(v), let .textHashtag(v),
         let .textMention(v), let .textMentionName(v, _), let .textDate(v, _, _):
        return rgAdRichTextHasNonTextAtom(v, depth: depth + 1)
    case let .textButton(button):
        return rgAdRichTextHasNonTextAtom(button.text, depth: depth + 1)
    case .empty, .plain:
        return false
    }
}

private func rgAdRichTextHasVisibleContent(_ rich: RichText) -> Bool {
    !rich.plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || rgAdRichTextHasNonTextAtom(rich)
}

private func rgAdTrimBlock(_ block: InstantPageBlock, cursor: inout Int, emittedPart: inout Bool, endedWithNewline: inout Bool, source: NSString, removed: [RGAdRange], depth: Int = 0) -> InstantPageBlock? {
    guard depth <= 32 else { return block }
    func advanceAndTrim(_ rich: RichText) -> RichText {
        let length = rgAdRichTextUTF16Length(rich)
        guard length > 0 else { return rich }
        if emittedPart, !endedWithNewline, cursor < source.length, source.character(at: cursor) == 10 {
            cursor += 1
        }
        emittedPart = true
        let end = cursor + length
        endedWithNewline = end > 0 && end <= source.length && source.character(at: end - 1) == 10
        return rgAdTrimRichText(rich, cursor: &cursor, removed: removed)
    }
    func trimCaption(_ caption: InstantPageCaption) -> InstantPageCaption {
        InstantPageCaption(text: advanceAndTrim(caption.text), credit: advanceAndTrim(caption.credit))
    }
    switch block {
    case let .title(text):
        let trimmed = advanceAndTrim(text)
        return rgAdRichTextHasVisibleContent(trimmed) ? .title(trimmed) : nil
    case let .subtitle(text):
        let trimmed = advanceAndTrim(text)
        return rgAdRichTextHasVisibleContent(trimmed) ? .subtitle(trimmed) : nil
    case let .header(text):
        let trimmed = advanceAndTrim(text)
        return rgAdRichTextHasVisibleContent(trimmed) ? .header(trimmed) : nil
    case let .subheader(text):
        let trimmed = advanceAndTrim(text)
        return rgAdRichTextHasVisibleContent(trimmed) ? .subheader(trimmed) : nil
    case let .heading(text, level):
        let trimmed = advanceAndTrim(text)
        return rgAdRichTextHasVisibleContent(trimmed) ? .heading(text: trimmed, level: level) : nil
    case let .paragraph(text):
        let trimmed = advanceAndTrim(text)
        return rgAdRichTextHasVisibleContent(trimmed) ? .paragraph(trimmed) : nil
    case let .footer(text):
        let trimmed = advanceAndTrim(text)
        return rgAdRichTextHasVisibleContent(trimmed) ? .footer(trimmed) : nil
    case let .kicker(text):
        let trimmed = advanceAndTrim(text)
        return rgAdRichTextHasVisibleContent(trimmed) ? .kicker(trimmed) : nil
    case let .thinking(text):
        let trimmed = advanceAndTrim(text)
        return rgAdRichTextHasVisibleContent(trimmed) ? .thinking(trimmed) : nil
    case let .authorDate(text, date):
        let trimmed = advanceAndTrim(text)
        return rgAdRichTextHasVisibleContent(trimmed) ? .authorDate(author: trimmed, date: date) : nil
    case let .preformatted(text, language):
        let trimmed = advanceAndTrim(text)
        return rgAdRichTextHasVisibleContent(trimmed) ? .preformatted(text: trimmed, language: language) : nil
    case let .list(items, ordered):
        let filteredItems = items.compactMap { item -> InstantPageListItem? in
            switch item {
            case .unknown: return .unknown
            case let .text(text, number, checked):
                let trimmed = advanceAndTrim(text)
                return rgAdRichTextHasVisibleContent(trimmed) ? .text(trimmed, number, checked) : nil
            case let .blocks(blocks, number, checked):
                let inner = blocks.compactMap { rgAdTrimBlock($0, cursor: &cursor, emittedPart: &emittedPart, endedWithNewline: &endedWithNewline, source: source, removed: removed, depth: depth + 1) }
                return inner.isEmpty ? nil : .blocks(inner, number, checked)
            }
        }
        return filteredItems.isEmpty ? nil : .list(items: filteredItems, ordered: ordered)
    case let .blockQuote(blocks, caption, collapsed):
        let inner = blocks.compactMap { rgAdTrimBlock($0, cursor: &cursor, emittedPart: &emittedPart, endedWithNewline: &endedWithNewline, source: source, removed: removed, depth: depth + 1) }
        let trimmedCaption = advanceAndTrim(caption)
        guard !inner.isEmpty || rgAdRichTextHasVisibleContent(trimmedCaption) else { return nil }
        return .blockQuote(blocks: inner, caption: trimmedCaption, collapsed: collapsed)
    case let .details(title, blocks, expanded):
        let trimmedTitle = advanceAndTrim(title)
        let inner = blocks.compactMap { rgAdTrimBlock($0, cursor: &cursor, emittedPart: &emittedPart, endedWithNewline: &endedWithNewline, source: source, removed: removed, depth: depth + 1) }
        guard rgAdRichTextHasVisibleContent(trimmedTitle) || !inner.isEmpty else { return nil }
        return .details(title: trimmedTitle, blocks: inner, expanded: expanded)
    case let .pullQuote(text, caption):
        let trimmedText = advanceAndTrim(text)
        let trimmedCaption = advanceAndTrim(caption)
        guard rgAdRichTextHasVisibleContent(trimmedText) || rgAdRichTextHasVisibleContent(trimmedCaption) else { return nil }
        return .pullQuote(text: trimmedText, caption: trimmedCaption)
    case let .cover(inner):
        return rgAdTrimBlock(inner, cursor: &cursor, emittedPart: &emittedPart, endedWithNewline: &endedWithNewline, source: source, removed: removed, depth: depth + 1).map { .cover($0) }
    case let .table(title, rows, bordered, striped, compact):
        let trimmedTitle = advanceAndTrim(title)
        let filteredRows = rows.compactMap { row -> InstantPageTableRow? in
            let cells = row.cells.map { cell -> InstantPageTableCell in
                InstantPageTableCell(text: cell.text.map(advanceAndTrim), header: cell.header, alignment: cell.alignment, verticalAlignment: cell.verticalAlignment, colspan: cell.colspan, rowspan: cell.rowspan)
            }
            return cells.contains(where: { $0.text.map(rgAdRichTextHasVisibleContent) ?? false }) ? InstantPageTableRow(cells: cells) : nil
        }
        guard rgAdRichTextHasVisibleContent(trimmedTitle) || !filteredRows.isEmpty else { return nil }
        return .table(title: trimmedTitle, rows: filteredRows, bordered: bordered, striped: striped, compact: compact)
    case let .postEmbed(url, webpageId, avatarId, author, date, blocks, caption):
        let inner = blocks.compactMap { rgAdTrimBlock($0, cursor: &cursor, emittedPart: &emittedPart, endedWithNewline: &endedWithNewline, source: source, removed: removed, depth: depth + 1) }
        let trimmedCaption = trimCaption(caption)
        guard !inner.isEmpty || rgAdRichTextHasVisibleContent(trimmedCaption.text) || rgAdRichTextHasVisibleContent(trimmedCaption.credit) else { return nil }
        return .postEmbed(url: url, webpageId: webpageId, avatarId: avatarId, author: author, date: date, blocks: inner, caption: trimmedCaption)
    case let .collage(blocks, caption):
        let inner = blocks.compactMap { rgAdTrimBlock($0, cursor: &cursor, emittedPart: &emittedPart, endedWithNewline: &endedWithNewline, source: source, removed: removed, depth: depth + 1) }
        let trimmedCaption = trimCaption(caption)
        return inner.isEmpty ? nil : .collage(items: inner, caption: trimmedCaption)
    case let .slideshow(blocks, caption):
        let inner = blocks.compactMap { rgAdTrimBlock($0, cursor: &cursor, emittedPart: &emittedPart, endedWithNewline: &endedWithNewline, source: source, removed: removed, depth: depth + 1) }
        let trimmedCaption = trimCaption(caption)
        return inner.isEmpty ? nil : .slideshow(items: inner, caption: trimmedCaption)
    case let .image(id, caption, url, webpageId, spoiler):
        return .image(id: id, caption: trimCaption(caption), url: url, webpageId: webpageId, spoiler: spoiler)
    case let .video(id, caption, autoplay, loop, spoiler):
        return .video(id: id, caption: trimCaption(caption), autoplay: autoplay, loop: loop, spoiler: spoiler)
    case let .audio(id, caption):
        return .audio(id: id, caption: trimCaption(caption))
    case let .document(id, caption):
        return .document(id: id, caption: trimCaption(caption))
    case let .webEmbed(url, html, dimensions, caption, stretchToWidth, allowScrolling, coverId):
        return .webEmbed(url: url, html: html, dimensions: dimensions, caption: trimCaption(caption), stretchToWidth: stretchToWidth, allowScrolling: allowScrolling, coverId: coverId)
    case let .map(latitude, longitude, zoom, dimensions, caption):
        return .map(latitude: latitude, longitude: longitude, zoom: zoom, dimensions: dimensions, caption: trimCaption(caption))
    case let .buttonRow(alignment, buttons):
        let filteredButtons = buttons.compactMap { button -> InstantPageButton? in
            let trimmed = advanceAndTrim(button.text)
            return rgAdRichTextHasVisibleContent(trimmed) ? InstantPageButton(text: trimmed, action: button.action, color: button.color, isLink: button.isLink) : nil
        }
        return filteredButtons.isEmpty ? nil : .buttonRow(alignment: alignment, buttons: filteredButtons)
    case let .relatedArticles(title, articles):
        let trimmedTitle = advanceAndTrim(title)
        let filteredArticles = articles.compactMap { article -> InstantPageRelatedArticle? in
            let nextTitle: String? = article.title.flatMap { value in
                guard !value.isEmpty else { return nil }
                let trimmed = advanceAndTrim(.plain(value)).plainText
                return trimmed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : trimmed
            }
            let nextDescription: String? = article.description.flatMap { value in
                guard !value.isEmpty else { return nil }
                let trimmed = advanceAndTrim(.plain(value)).plainText
                return trimmed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : trimmed
            }
            guard nextTitle != nil || nextDescription != nil else { return nil }
            return InstantPageRelatedArticle(url: article.url, webpageId: article.webpageId, title: nextTitle, description: nextDescription, photoId: article.photoId, author: article.author, date: article.date)
        }
        guard rgAdRichTextHasVisibleContent(trimmedTitle) || !filteredArticles.isEmpty else { return nil }
        return .relatedArticles(title: trimmedTitle, articles: filteredArticles)
    case .unsupported, .formula, .divider, .anchor, .channelBanner:
        return block
    }
}

private func rgAdBlockHasMedia(_ block: InstantPageBlock) -> Bool {
    switch block {
    case .image, .video, .audio, .document, .webEmbed, .map, .collage, .slideshow, .cover: return true
    default: return false
    }
}

func rgAdFilterPage(_ page: InstantPage, removedRanges: [RGAdRange]) -> InstantPage {
    let sorted = removedRanges.sorted { $0.lower < $1.lower }
    guard !sorted.isEmpty else { return page }
    let layout = rgAdRichLayout(page)
    let source = layout.text as NSString
    var blocks: [InstantPageBlock] = []
    for (index, block) in page.blocks.enumerated() {
        let range = layout.blocks[index]
        guard range.upper > range.lower, sorted.contains(where: { $0.intersects(range) }) else {
            blocks.append(block)
            continue
        }
        if rgAdRangeIsFullyRemoved(range, source: source, removed: sorted), !rgAdBlockHasMedia(block) {
            continue
        }
        var cursor = range.lower
        var emittedPart = false
        var endedWithNewline = false
        if let trimmed = rgAdTrimBlock(block, cursor: &cursor, emittedPart: &emittedPart, endedWithNewline: &endedWithNewline, source: source, removed: sorted) {
            blocks.append(trimmed)
        }
    }
    return InstantPage(blocks: blocks, media: page.media, isComplete: page.isComplete, rtl: page.rtl, url: page.url, views: page.views)
}

private func rgAdFilteredRichAttribute(_ message: Message, removedRanges: [RGAdRange]) -> (attribute: RichTextMessageAttribute?, removedAllBlocks: Bool) {
    guard let rich = message.attributes.first(where: { $0 is RichTextMessageAttribute }) as? RichTextMessageAttribute else { return (nil, false) }
    guard !removedRanges.isEmpty else { return (rich, false) }
    if let fullPage = rich.fullInstantPage {
        let filteredFull = rgAdFilterPage(fullPage, removedRanges: removedRanges)
        let filteredInstant: InstantPage
        if fullPage.blocks.starts(with: rich.instantPage.blocks) {
            let instantLength = rgAdRichLayout(rich.instantPage).text.utf16.count
            let prefixRemoved = removedRanges.compactMap { range -> RGAdRange? in
                let lower = max(0, min(range.lower, instantLength))
                let upper = max(0, min(range.upper, instantLength))
                return upper > lower ? RGAdRange(lower, upper) : nil
            }
            filteredInstant = rgAdFilterPage(rich.instantPage, removedRanges: prefixRemoved)
        } else {
            filteredInstant = filteredFull
        }
        if filteredFull.blocks.isEmpty { return (nil, true) }
        return (RichTextMessageAttribute(instantPage: filteredInstant.blocks.isEmpty ? filteredFull : filteredInstant, fullInstantPage: filteredFull), false)
    }
    let filteredInstant = rgAdFilterPage(rich.instantPage, removedRanges: removedRanges)
    if filteredInstant.blocks.isEmpty { return (nil, true) }
    return (RichTextMessageAttribute(instantPage: filteredInstant, fullInstantPage: nil), false)
}

private func rgAdAllMedia(_ message: Message) -> [Media] {
    var result = message.media
    if let page = rgAdRichPage(message), !page.media.isEmpty {
        let richMedia = page.media.sorted { lhs, rhs in
            if lhs.key.namespace != rhs.key.namespace { return lhs.key.namespace < rhs.key.namespace }
            return lhs.key.id < rhs.key.id
        }.map { $0.value._asMedia() }
        result.append(contentsOf: richMedia)
    }
    return result
}

public func rgAdInput(_ message: Message) -> RGAdInput {
    let hasMedia = rgAdAllMedia(message).contains { !($0 is TelegramMediaWebpage) }
    if let page = rgAdRichPage(message) {
        let layout = rgAdRichLayout(page)
        return RGAdInput(
            text: layout.text, peerId: message.id.peerId.toInt64(), entities: layout.entities, buttons: rgAdButtons(message),
            hasMedia: hasMedia, previewTarget: nil)
    }
    let source = message.text as NSString
    let entities = (message.textEntitiesAttribute?.entities ?? []).compactMap { entity -> RGAdEntity? in
        let range = RGAdRange(entity.range.lowerBound, entity.range.upperBound)
        guard range.lower >= 0, range.upper <= source.length, range.upper > range.lower else { return nil }
        let kind: RGAdEntity.Kind
        let value: String?
        switch entity.type {
        case .TextUrl(let url):
            kind = .link
            value = url
        case .Url:
            kind = .link
            value = source.substring(with: range.nsRange)
        case .Mention:
            kind = .mention
            value = source.substring(with: range.nsRange)
        case .TextMention:
            kind = .mention
            value = nil
        case .Code, .Pre:
            kind = .code
            value = nil
        case .BlockQuote:
            kind = .quote
            value = nil
        case .CustomEmoji(_, let fileId):
            kind = .customEmoji
            value = String(fileId)
        default:
            kind = .format
            value = nil
        }
        return RGAdEntity(range: range, kind: kind, value: value)
    }
    let buttons = rgAdButtons(message)
    let preview = message.media.compactMap { media -> String? in
        if let web = media as? TelegramMediaWebpage, case .Loaded(let content) = web.content { return content.url }
        return nil
    }.first
    return RGAdInput(
        text: message.text, peerId: message.id.peerId.toInt64(), entities: rgAdSanitizeEntities(entities, in: message.text), buttons: buttons,
        hasMedia: hasMedia, previewTarget: preview)
}

private func rgAdButtons(_ message: Message) -> [[RGAdButton]] {
    let markup = message.attributes.first { $0 is ReplyMarkupMessageAttribute } as? ReplyMarkupMessageAttribute
    return (markup?.flags.contains(.inline) == true ? markup?.rows ?? [] : []).enumerated().map { row, value in
        value.buttons.enumerated().map { column, button -> RGAdButton in
            let target: String?
            switch button.action {
            case .url(let url), .urlAuth(let url, _), .openWebView(let url, _): target = url
            default: target = nil
            }
            return RGAdButton(id: "\(row):\(column)", title: button.title, target: target)
        }
    }
}

public func rgCanCorrectAds(_ message: Message) -> Bool {
    message.id.namespace == Namespaces.Message.Cloud && message.id.peerId.namespace != Namespaces.Peer.SecretChat
        && !message.isCopyProtected() && !message.containsSecretMedia
        && (!message.text.isEmpty || rgAdRichPage(message) != nil || !message.media.isEmpty || message.attributes.contains { $0 is ReplyMarkupMessageAttribute })
}

private func rgIsAdFilteringPeer(_ message: Message) -> Bool {
    let peer = message.peers[message.id.peerId]
    return peer is TelegramChannel || peer is TelegramGroup
}

@available(macOS 10.15, *)
public func rgAdSampleDraft(_ message: Message, store: RGAdSampleStore) throws -> RGAdSample {
    try store.draft(
        input: rgAdInput(message), messageKey: rgAdSampleKey(message), mediaKinds: rgAdMediaKinds(message),
        mediaIdentity: rgAdMediaIdentity(message))
}
private func rgAdSampleKey(_ message: Message) -> String { "\(message.id.peerId.toInt64()):\(message.id.namespace):\(message.id.id)" }
private func rgAdMediaIdentity(_ message: Message) -> String { rgAdAllMedia(message).map { String(describing: $0.id) }.joined(separator: ":") }
private func rgAdMediaKinds(_ message: Message) -> [String] {
    Array(rgAdAllMedia(message).filter { !($0 is TelegramMediaWebpage) }.prefix(32).map { media in
        if media is TelegramMediaImage { return "image" }
        if let file = media as? TelegramMediaFile { return file.isVideo ? "video" : file.isVoice ? "voice" : "file" }
        return "other"
    })
}

private final class RGAdOriginalAttribute: MessageAttribute {
    let source: Message?
    let removedRanges: [RGAdRange]
    let bodyLength: Int
    init(_ source: Message, projection: RGAdProjection? = nil) {
        self.source = source
        removedRanges = projection?.removedRanges ?? []
        if let projection {
            bodyLength = projection.text.utf16.count
        } else if let page = rgAdRichPage(source) {
            bodyLength = rgAdRichLayout(page).text.utf16.count
        } else {
            bodyLength = source.text.utf16.count
        }
    }
    required init(decoder: PostboxDecoder) {
        source = nil
        removedRanges = []
        bodyLength = 0
    }
    func encode(_ encoder: PostboxEncoder) {}
}

public func rgAdOriginalMessage(_ message: Message) -> Message {
    (message.attributes.first { $0 is RGAdOriginalAttribute } as? RGAdOriginalAttribute)?.source ?? message
}

public func rgAdMessageWasFiltered(_ message: Message) -> Bool { message.attributes.contains { $0 is RGAdOriginalAttribute } }

public func rgAdTextWasFiltered(_ message: Message) -> Bool {
    message.attributes.contains { ($0 as? RGAdOriginalAttribute)?.removedRanges.isEmpty == false }
}

public func rgAdQuoteIsVisible(_ quote: EngineMessageReplyQuote, in message: Message) -> Bool {
    guard let attribute = message.attributes.first(where: { $0 is RGAdOriginalAttribute }) as? RGAdOriginalAttribute else { return true }
    guard attribute.bodyLength > 0, let original = attribute.source else { return false }
    if attribute.removedRanges.isEmpty { return true }
    if let page = rgAdRichPage(original) {
        let source = rgAdRichLayout(page).text as NSString
        guard !quote.text.isEmpty, quote.text.utf16.count <= source.length else { return false }
        if let offset = quote.offset, offset >= 0, offset <= source.length - quote.text.utf16.count {
            let range = RGAdRange(offset, offset + quote.text.utf16.count)
            return source.substring(with: range.nsRange) == quote.text && !attribute.removedRanges.contains(where: { $0.intersects(range) })
        }
        var searchLocation = 0
        while searchLocation <= source.length - quote.text.utf16.count {
            let found = source.range(of: quote.text, options: [], range: NSRange(location: searchLocation, length: source.length - searchLocation))
            guard found.location != NSNotFound else { break }
            let range = RGAdRange(found.location, found.location + found.length)
            if !attribute.removedRanges.contains(where: { $0.intersects(range) }) { return true }
            searchLocation = found.location + 1
        }
        return false
    }
    guard let offset = quote.offset else { return false }
    let source = original.text as NSString
    guard offset >= 0, quote.text.utf16.count <= source.length, offset <= source.length - quote.text.utf16.count else { return false }
    let range = RGAdRange(offset, offset + quote.text.utf16.count)
    return source.substring(with: range.nsRange) == quote.text && !attribute.removedRanges.contains(where: { $0.intersects(range) })
}

public func rgAdOriginalRange(_ message: Message, range: NSRange) -> NSRange? {
    guard let attribute = message.attributes.first(where: { $0 is RGAdOriginalAttribute }) as? RGAdOriginalAttribute else { return range }
    guard let source = attribute.source, range.location >= 0, range.length > 0, range.location <= attribute.bodyLength,
        range.length <= attribute.bodyLength - range.location
    else { return nil }
    let sourceLength = rgAdRichPage(source).map { rgAdRichLayout($0).text.utf16.count } ?? source.text.utf16.count
    var originalStart = 0
    var displayStart = 0
    for cut in attribute.removedRanges + [RGAdRange(sourceLength, sourceLength)] {
        let length = cut.lower - originalStart
        if range.location >= displayStart, NSMaxRange(range) <= displayStart + length {
            return NSRange(location: originalStart + range.location - displayStart, length: range.length)
        }
        originalStart = cut.upper
        displayStart += length
    }
    return nil
}

@available(macOS 12, *)
public final class RegramAdFilterSession {
    public enum Scope: Hashable {
        case history(UUID)
        case pinned(UUID)
        case chatList(UUID)
        case chatListFallback(UUID)
    }

    private static let didChange = Notification.Name("Regram.ReSieve.DidChange")

    public func changes(for scope: Scope) -> Signal<Void, NoError> {
        Signal { [self] subscriber in
            let observer = NotificationCenter.default.addObserver(forName: Self.didChange, object: nil, queue: nil) {
                [weak self] notification in
                guard let self, notification.object as? RegramAdFilterSession === self else { return }
                if let scopes = notification.userInfo?["scopes"] as? Set<Scope>, !scopes.contains(scope) { return }
                subscriber.putNext(())
            }
            subscriber.putNext(())
            return ActionDisposable { NotificationCenter.default.removeObserver(observer) }
        }
    }

    public var preparationRevision: UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return workRevision
    }
    private static let registryLock = NSLock()
    private final class WeakSession {
        weak var value: RegramAdFilterSession?
        init(_ value: RegramAdFilterSession) { self.value = value }
    }
    private static var sessions: [String: WeakSession] = [:]
    public static func get(_ account: Account) -> RegramAdFilterSession {
        registryLock.lock()
        defer { registryLock.unlock() }
        let path = account.basePath
        if let session = sessions[path]?.value { return session }
        sessions = sessions.filter { $0.value.value != nil }
        let session = RegramAdFilterSession(path: path)
        sessions[path] = WeakSession(session)
        return session
    }

    private let queue = DispatchQueue(label: "regram.ad-filter", qos: .utility)
    private let inferenceQueue = DispatchQueue(label: "regram.ad-filter.inference", qos: .utility)
    private static let cacheIOQueue = DispatchQueue(label: "regram.ad-filter.cache-io", qos: .utility)
    private let lock = NSLock()
    private let store: RGAdSampleStore
    private var knowledge = RGAdPolicy.Knowledge()
    private var lastBatches: [Scope: [MessageId: RGAdInput]] = [:]
    private var lastMedia: [Scope: [MessageId: String]] = [:]
    private var requestedVersions: [Scope: [MessageId: UInt32]] = [:]
    private var requestGenerations: [Scope: UInt64] = [:]
    private var salt = ""
    private var workRevision: UInt64 = 0
    private var loadedSamples = false
    private final class Cached {
        let input: RGAdInput
        let mediaIdentity: String
        let projection: RGAdProjection?
        let revision: UInt32
        let preservesMedia: Bool
        let completed: Bool
        weak var validatedSource: Message?
        init(
            input: RGAdInput, mediaIdentity: String, projection: RGAdProjection?, revision: UInt32, preservesMedia: Bool, source: Message,
            completed: Bool
        ) {
            self.input = input
            self.mediaIdentity = mediaIdentity
            self.projection = projection
            self.revision = revision
            self.preservesMedia = preservesMedia
            self.validatedSource = source
            self.completed = completed
        }
        var estimatedMemoryCost: Int {
            input.estimatedMemoryCost
                + (projection.map { 256 + $0.text.utf8.count * 2 + $0.entities.count * 96 + $0.buttons.flatMap { $0 }.count * 128 } ?? 0)
        }
    }
    private final class Batch {
        let scope: Scope
        let generation: UInt64
        let epoch: UInt64
        let messages: [Message]
        let account: PeerId
        let inputs: [MessageId: RGAdInput]
        let identities: [MessageId: String]
        let previousHidden: Set<MessageId>
        var cursor = 0
        var semantic: [SemanticWork] = []
        var semanticCursor = 0
        var finished = false
        var incomplete = false
        var requests: [(RGAdWorkRequest, (() -> Void)?, ((MessageId) -> Void)?)] = []
        init(
            scope: Scope, generation: UInt64, epoch: UInt64, messages: [Message], account: PeerId, inputs: [MessageId: RGAdInput],
            identities: [MessageId: String], previousHidden: Set<MessageId>
        ) {
            self.scope = scope
            self.generation = generation
            self.epoch = epoch
            self.messages = messages
            self.account = account
            self.inputs = inputs
            self.identities = identities
            self.previousHidden = previousHidden
        }
    }
    private struct SemanticWork {
        let message: Message
        let group: String
        let sampleId: String?
        let preservesMedia: Bool
        let cacheKey: String?
    }
    private lazy var scheduler = RGAdWorkScheduler(queue: queue)
    private var pending: [Scope: Batch] = [:]
    private var sourceGroups: [PeerId: String] = [:]
    private var sharedCache = RGAdBoundedCache<MessageId, Cached>(countLimit: 2048, costLimit: 7 * 1024 * 1024)
    private var semanticCache: RGAdSemanticCache?
    private var cacheWriteScheduled = false
    private var cacheEpoch: UInt64 = 0
    private var refreshWork: DispatchWorkItem?
    private var refreshDeadline: TimeInterval = 0
    private var lastRefresh: TimeInterval = 0
    private var refreshScopes = Set<Scope>()
    private var refreshAllScopes = false
    private var retryNeeded = false
    private var retryScheduled = false
    private var retryAttempts = 0
    private var foreground = true
    private var workConditions = RGAdWorkConditions()
    private var observers: [NSObjectProtocol] = []
    private var revision: UInt32 = 0
    private var cached: [Scope: [MessageId: Cached]] = [:]
    private var order: [Scope: [MessageId]] = [:]
    private init(path: String) {
        store = RGAdSampleStore(accountDirectory: URL(fileURLWithPath: path))
        queue.async { [weak self] in
            guard let self else { return }
            self.updateWorkConditions()
        }
        for name in [Notification.Name.NSProcessInfoPowerStateDidChange, ProcessInfo.thermalStateDidChangeNotification] {
            observers.append(
                NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                    self?.queue.async { [weak self] in self?.updateWorkConditions() }
                })
        }
        for (name, active) in [(NSApplication.didHideNotification, false), (NSApplication.didUnhideNotification, true)] {
            observers.append(
                NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                    self?.queue.async { [weak self] in
                        self?.foreground = active
                        self?.updateWorkConditions()
                    }
                })
        }
        DispatchQueue.main.async { [weak self] in
            let visible = NSApp?.isHidden != true
            self?.queue.async { [weak self] in
                self?.foreground = visible
                self?.updateWorkConditions()
            }
        }
    }

    deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        refreshWork?.cancel()
    }

    private func updateWorkConditions() {
        let conditions = RGAdWorkConditions(
            foreground: foreground, lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled,
            thermal: ProcessInfo.processInfo.thermalState.rawValue)
        workConditions = conditions
        scheduler.updateConditions(conditions)
        if !foreground { flushSemanticCache() }
        if !conditions.paused { scheduleRetry() }
    }

    private func scheduleRetry() {
        guard retryNeeded, !retryScheduled else { return }
        retryScheduled = true
        let delay = min(60, 2 * pow(2, Double(min(retryAttempts, 5))))
        retryAttempts += 1
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            self.retryScheduled = false
            guard self.retryNeeded, self.foreground, ProcessInfo.processInfo.thermalState.rawValue < 3 else { return }
            self.retryNeeded = false
            self.lock.lock()
            self.workRevision &+= 1
            self.lock.unlock()
            self.changed()
        }
    }

    private func reload() throws {
        let samples = try store.load(reviewedOnly: true)
        let salt = try store.salt()
        knowledge = RGAdPolicy.Knowledge(samples: samples)
        self.salt = salt
        loadedSamples = true
        lastBatches.removeAll()
        lastMedia.removeAll()
        sourceGroups.removeAll()
        if semanticCache == nil {
            let cache = RGAdSemanticCache(
                accountDirectory: store.directory.deletingLastPathComponent(), namespace: RGAdSemanticCache.bundledNamespace(), salt: salt)
            cache.load()
            semanticCache = cache
        }
        pending.removeAll()
        retryNeeded = false
        retryAttempts = 0
        lock.lock()
        cacheEpoch &+= 1
        workRevision &+= 1
        cached.removeAll()
        order.removeAll()
        sharedCache.removeAll()
        lock.unlock()
        scheduler.discardCancelled()
    }

    private func scheduleCacheWrite() {
        guard !cacheWriteScheduled else { return }
        cacheWriteScheduled = true
        queue.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self else { return }
            self.cacheWriteScheduled = false
            self.flushSemanticCache()
        }
    }

    private func flushSemanticCache() {
        if let writer = semanticCache?.takeWriter() { Self.cacheIOQueue.async { writer() } }
    }

    private func changed(_ scope: Scope? = nil, urgent: Bool = false) {
        lock.lock()
        defer { lock.unlock() }
        let now = ProcessInfo.processInfo.systemUptime
        let delay = max(0.008, lastRefresh + 0.016 - now)
        let deadline = now + delay
        if let scope {
            refreshScopes.insert(scope)
        } else {
            refreshAllScopes = true
        }
        if refreshWork != nil && refreshDeadline <= deadline { return }
        refreshWork?.cancel()
        refreshDeadline = deadline
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.lock.lock()
            guard self.refreshDeadline == deadline else {
                self.lock.unlock()
                return
            }
            self.refreshWork = nil
            self.lastRefresh = ProcessInfo.processInfo.systemUptime
            let userInfo: [AnyHashable: Any]? = self.refreshAllScopes ? nil : ["scopes": self.refreshScopes]
            self.refreshScopes.removeAll()
            self.refreshAllScopes = false
            self.lock.unlock()
            NotificationCenter.default.post(name: Self.didChange, object: self, userInfo: userInfo)
        }
        refreshWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    public func perform<T>(
        changes: Bool = false, _ work: @escaping (RGAdSampleStore) throws -> T, completion: @escaping (Result<T, Error>) -> Void
    ) {
        queue.async {
            let result: Result<T, Error>
            do {
                let value = try work(self.store)
                if changes {
                    try self.reload()
                    self.changed()
                }
                result = .success(value)
            } catch { result = .failure(error) }
            DispatchQueue.main.async { completion(result) }
        }
    }

    private func isCurrent(_ scope: Scope, generation: UInt64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return requestGenerations[scope] == generation
    }

    @discardableResult
    public func prepare(_ messages: [Message], accountPeerId: PeerId, scope: Scope, completion: (() -> Void)? = nil) -> RGAdWorkRequest {
        prepareMessages(messages, accountPeerId: accountPeerId, scope: scope, progress: nil, completion: completion)
    }

    @discardableResult
    public func prepareProgressively(
        _ messages: [Message], accountPeerId: PeerId, scope: Scope, progress: @escaping (MessageId) -> Void,
        completion: @escaping () -> Void
    ) -> RGAdWorkRequest {
        prepareMessages(messages, accountPeerId: accountPeerId, scope: scope, progress: progress, completion: completion)
    }

    private func prepareMessages(
        _ messages: [Message], accountPeerId: PeerId, scope: Scope, progress: ((MessageId) -> Void)?, completion: (() -> Void)?
    ) -> RGAdWorkRequest {
        let token = RGAdWorkRequest()
        let roots: [Message]
        let includeReplies: Bool
        switch scope {
        case .chatList, .chatListFallback:
            roots = Array(messages.prefix(capacity(scope)))
            includeReplies = false
        default:
            roots = Array(messages.suffix(capacity(scope)).reversed())
            includeReplies = true
        }
        var sources: [Message] = []
        var seen = Set<MessageId>()
        var replyCount = 0
        for message in roots {
            if seen.insert(message.id).inserted { sources.append(message) }
            if includeReplies, replyCount < 128, canProjectReply(in: message, accountPeerId: accountPeerId),
                let reply = message.attributes.first(where: { $0 is ReplyMessageAttribute }) as? ReplyMessageAttribute,
                let target = message.associatedMessages[reply.messageId], seen.insert(target.id).inserted
            {
                sources.append(rgAdOriginalMessage(target))
                replyCount += 1
            }
        }
        var versions: [MessageId: UInt32] = [:]
        for message in sources { versions[message.id] = message.stableVersion }
        lock.lock()
        if requestedVersions[scope] != versions {
            requestedVersions[scope] = versions
            requestGenerations[scope] = (requestGenerations[scope] ?? 0) &+ 1
        }
        let generation = requestGenerations[scope] ?? 0
        lock.unlock()
        queue.async {
            guard !token.isCancelled else { return }
            guard self.isCurrent(scope, generation: generation) else {
                completion?()
                return
            }
            let eligible = sources.filter { self.canProject($0, accountPeerId: accountPeerId) }
            if !eligible.isEmpty, !self.loadedSamples {
                try? self.reload()
            }
            var inputs: [MessageId: RGAdInput] = [:]
            var identities: [MessageId: String] = [:]
            for message in eligible {
                inputs[message.id] = rgAdInput(message)
                identities[message.id] = rgAdMediaIdentity(message)
            }
            if let batch = self.pending[scope], batch.generation == generation, batch.inputs == inputs, batch.identities == identities {
                batch.requests.removeAll { $0.0.isCancelled }
                batch.requests.append((token, completion, progress))
                return
            }
            guard inputs != self.lastBatches[scope] || identities != self.lastMedia[scope] else {
                completion?()
                return
            }
            let batch = Batch(
                scope: scope, generation: generation, epoch: self.cacheEpoch, messages: eligible, account: accountPeerId, inputs: inputs,
                identities: identities,
                previousHidden: self.hiddenMessageIds(in: eligible, accountPeerId: accountPeerId, scope: scope))
            batch.requests.append((token, completion, progress))
            self.pending[scope] = batch
            self.prepareFastResults(batch)
        }
        return token
    }

    private func capacity(_ scope: Scope) -> Int {
        switch scope {
        case .history: return 1024
        case .pinned: return 128
        case .chatList: return 8192
        case .chatListFallback: return 128
        }
    }

    private func priority(_ scope: Scope) -> Int {
        switch scope {
        case .pinned: return 2
        case .history: return 1
        case .chatList, .chatListFallback: return 0
        }
    }

    private func isLive(_ batch: Batch) -> Bool {
        !batch.finished && pending[batch.scope] === batch && cacheEpoch == batch.epoch
            && isCurrent(batch.scope, generation: batch.generation) && batch.requests.contains { !$0.0.isCancelled }
    }

    private func prepareFastResults(_ batch: Batch) {
        guard isLive(batch) else {
            finish(batch, completed: false)
            return
        }
        let deadline = ProcessInfo.processInfo.systemUptime + 0.004
        var count = 0
        repeat {
            if batch.cursor == batch.messages.count { break }
            let message = batch.messages[batch.cursor]
            autoreleasepool { prepareFastResult(message, batch: batch) }
            batch.cursor += 1
            count += 1
        } while count < 16 && ProcessInfo.processInfo.systemUptime < deadline && isLive(batch)
        if batch.cursor < batch.messages.count {
            queue.async { self.prepareFastResults(batch) }
        } else if batch.semantic.isEmpty {
            finish(batch, completed: true)
        } else {
            scheduler.enqueueAsync(
                priority: priority(batch.scope), cancelled: { !self.isLive(batch) },
                step: { done in
                    self.processSemantic(batch) {
                        if !self.isLive(batch) {
                            self.finish(batch, completed: false)
                            done(true)
                            return
                        }
                        batch.semanticCursor += 1
                        if batch.semanticCursor == batch.semantic.count {
                            self.finish(batch, completed: true)
                            done(true)
                        } else {
                            done(false)
                        }
                    }
                }, onCancel: { self.finish(batch, completed: false) })
        }
    }

    private func reusable(_ message: Message, batch: Batch) -> Cached? {
        guard let input = batch.inputs[message.id] else { return nil }
        let mediaIdentity = batch.identities[message.id] ?? ""
        lock.lock()
        let old = cached[batch.scope]?[message.id]
        let reuse = [old, sharedCache[message.id]].compactMap { $0 }.first {
            $0.completed && $0.input == input && $0.mediaIdentity == mediaIdentity
        }
        lock.unlock()
        return reuse
    }

    private func prepareFastResult(_ message: Message, batch: Batch) {
        guard isLive(batch), let input = batch.inputs[message.id] else { return }
        if let reuse = reusable(message, batch: batch) {
            publish(reuse, message: message, batch: batch)
            return
        }
        let group: String
        if let existing = sourceGroups[message.id.peerId] {
            group = existing
        } else {
            if sourceGroups.count >= 1024 { sourceGroups.removeAll() }
            group = RGAdSampleStore.sourceGroup(salt: salt, peerId: message.id.peerId.toInt64())
            sourceGroups[message.id.peerId] = group
        }
        let sampleId =
            knowledge.requiresSnapshot(for: input, sourceGroup: group)
            ? try? RGAdSampleStore.sampleId(
                input: input, salt: salt, messageKey: rgAdSampleKey(message), mediaIdentity: batch.identities[message.id] ?? "")
            : nil
        let preservesMedia = knowledge.preservesMedia(input, sourceGroup: group, sampleId: sampleId)
        do {
            let initial = try knowledge.prepare(input, sourceGroup: group, sampleId: sampleId)
            let cacheKey = initial.isFinal ? nil : semanticCache?.key(for: input)
            if !initial.isFinal, let semantic = semanticCache?.result(for: cacheKey, input: input) {
                let result = try knowledge.project(input, sourceGroup: group, semantic: semantic, sampleId: sampleId)
                accept(result, message: message, batch: batch, completed: true, preservesMedia: preservesMedia)
                return
            }
            accept(
                initial.projection, message: message, batch: batch, completed: initial.isFinal, preservesMedia: preservesMedia,
                record: initial.isFinal)
            if !initial.isFinal {
                batch.semantic.append(
                    SemanticWork(
                        message: message, group: group, sampleId: sampleId, preservesMedia: preservesMedia, cacheKey: cacheKey))
            }
        } catch RGAdFilterError.budgetExceeded {
            batch.incomplete = true
            retryNeeded = true
            scheduleRetry()
        } catch {
            accept(nil, message: message, batch: batch, completed: true, preservesMedia: preservesMedia)
        }
    }

    private func processSemantic(_ batch: Batch, completion: @escaping () -> Void) {
        guard isLive(batch), batch.semanticCursor < batch.semantic.count else {
            completion()
            return
        }
        let work = batch.semantic[batch.semanticCursor]
        let message = work.message
        if let reuse = reusable(message, batch: batch) {
            publish(reuse, message: message, batch: batch)
            completion()
            return
        }
        guard let input = batch.inputs[message.id] else {
            completion()
            return
        }
        if let semantic = semanticCache?.result(for: work.cacheKey, input: input) {
            do {
                let result = try knowledge.project(input, sourceGroup: work.group, semantic: semantic, sampleId: work.sampleId)
                accept(result, message: message, batch: batch, completed: true, preservesMedia: work.preservesMedia)
            } catch RGAdFilterError.budgetExceeded {
                batch.incomplete = true
                retryNeeded = true
                scheduleRetry()
            } catch {
                accept(nil, message: message, batch: batch, completed: true, preservesMedia: work.preservesMedia)
            }
            completion()
            return
        }
        let knowledge = self.knowledge
        let interactive = workConditions.interactive
        inferenceQueue.async(
            execute: DispatchWorkItem(qos: interactive ? .userInitiated : .utility, flags: .enforceQoS) {
                let result: (RGAdProjection?, RGAdSemanticResult) = autoreleasepool {
                    let semantic = RGAdSemanticClassifier.shared.predict(input)
                    do {
                        return (
                            try knowledge.project(input, sourceGroup: work.group, semantic: semantic, sampleId: work.sampleId), semantic
                        )
                    } catch RGAdFilterError.budgetExceeded {
                        return (nil, RGAdSemanticResult(completed: false))
                    } catch {
                        return (nil, RGAdSemanticResult(completed: semantic.completed))
                    }
                }
                self.queue.async {
                    if self.cacheEpoch == batch.epoch, result.0 != nil, result.1.completed {
                        self.semanticCache?.insert(result.1, for: work.cacheKey, input: input)
                        self.scheduleCacheWrite()
                    }
                    guard self.isLive(batch), self.canProject(message, accountPeerId: batch.account) else {
                        completion()
                        return
                    }
                    if !result.1.completed {
                        batch.incomplete = true
                        self.retryNeeded = true
                        self.scheduleRetry()
                    }
                    self.accept(
                        result.0, message: message, batch: batch, completed: result.1.completed, preservesMedia: work.preservesMedia,
                        record: result.1.completed)
                    completion()
                }
            })
    }

    private func accept(
        _ result: RGAdProjection?, message: Message, batch: Batch, completed: Bool, preservesMedia: Bool, record: Bool = true
    ) {
        guard isLive(batch), let input = batch.inputs[message.id] else { return }
        let projected = result?.disposition == .keep ? nil : result
        guard completed || projected != nil else { return }
        let mediaIdentity = batch.identities[message.id] ?? ""
        lock.lock()
        let old = cached[batch.scope]?[message.id]
        lock.unlock()
        var published = true
        if old?.input != input || old?.mediaIdentity != mediaIdentity || old?.projection != projected
            || old?.completed != completed || old?.preservesMedia != preservesMedia
        {
            revision &+= 1
            let value = Cached(
                input: input, mediaIdentity: mediaIdentity, projection: projected, revision: revision,
                preservesMedia: preservesMedia, source: message, completed: completed)
            published = publish(value, message: message, batch: batch)
        }
        if record, published, let projected, !salt.isEmpty {
            let epoch = batch.epoch
            let account = batch.account
            queue.async {
                guard self.cacheEpoch == epoch, self.canProject(message, accountPeerId: account),
                    self.allowsRecording(peerId: message.id.peerId, accountPeerId: account)
                else { return }
                try? self.store.recordDetection(
                    input: input, messageKey: rgAdSampleKey(message), mediaKinds: rgAdMediaKinds(message),
                    mediaIdentity: mediaIdentity, projection: projected)
            }
        }
    }

    @discardableResult
    private func publish(_ value: Cached, message: Message, batch: Batch) -> Bool {
        guard isLive(batch) else { return false }
        let scope = batch.scope
        lock.lock()
        guard cacheEpoch == batch.epoch, requestGenerations[scope] == batch.generation else {
            lock.unlock()
            return false
        }
        let old = cached[scope]?[message.id]
        if cached[scope]?[message.id] == nil {
            if order[scope, default: []].count >= capacity(scope) + 128, let evicted = order[scope]?.removeFirst() {
                cached[scope]?.removeValue(forKey: evicted)
            }
            order[scope, default: []].append(message.id)
        }
        cached[scope, default: [:]][message.id] = value
        sharedCache.insert(value, for: message.id, cost: value.estimatedMemoryCost)
        lock.unlock()
        if old !== value && (old?.projection != nil || value.projection != nil) {
            changed(scope, urgent: priority(scope) == 2 || batch.cursor <= 1)
        }
        if old !== value {
            for (token, _, progress) in batch.requests where !token.isCancelled { progress?(message.id) }
        }
        return true
    }

    private func finish(_ batch: Batch, completed: Bool) {
        guard !batch.finished else { return }
        let completed = completed && isLive(batch)
        batch.finished = true
        if pending[batch.scope] === batch { pending.removeValue(forKey: batch.scope) }
        if completed {
            if !batch.incomplete {
                lastBatches[batch.scope] = batch.inputs
                lastMedia[batch.scope] = batch.identities
            }
            lock.lock()
            cached[batch.scope] = cached[batch.scope]?.filter { batch.inputs[$0.key] != nil }
            order[batch.scope] = order[batch.scope]?.filter { batch.inputs[$0] != nil }
            lock.unlock()
            let hidden = hiddenMessageIds(in: batch.messages, accountPeerId: batch.account, scope: batch.scope)
            if hidden != batch.previousHidden { changed(batch.scope, urgent: priority(batch.scope) > 0) }
            for message in batch.messages
            where hidden.contains(message.id) && !shouldHide(message, accountPeerId: batch.account, scope: batch.scope) {
                if !salt.isEmpty, let input = batch.inputs[message.id],
                    allowsRecording(peerId: message.id.peerId, accountPeerId: batch.account)
                {
                    let projection = RGAdProjection(
                        disposition: .hide, text: "", entities: [], buttons: [], removedRanges: [], removedButtonIds: [],
                        hideLinkPreview: true)
                    try? store.recordDetection(
                        input: input, messageKey: rgAdSampleKey(message), mediaKinds: rgAdMediaKinds(message),
                        mediaIdentity: batch.identities[message.id] ?? "", projection: projection)
                }
            }
        }
        for (token, completion, _) in batch.requests where !token.isCancelled { completion?() }
    }

    public func release(scope: Scope) {
        lock.lock()
        requestedVersions.removeValue(forKey: scope)
        requestGenerations.removeValue(forKey: scope)
        lock.unlock()
        queue.async {
            self.lastBatches.removeValue(forKey: scope)
            self.lastMedia.removeValue(forKey: scope)
            self.pending.removeValue(forKey: scope)
            self.lock.lock()
            self.cached.removeValue(forKey: scope)
            self.order.removeValue(forKey: scope)
            self.lock.unlock()
            self.scheduler.discardCancelled()
        }
    }

    private func prepared(_ message: Message, scope: Scope?) -> Cached? {
        lock.lock()
        let epoch = cacheEpoch
        var candidates = [scope.flatMap { cached[$0]?[message.id] }, sharedCache[message.id]].compactMap { $0 }
        if candidates.isEmpty && scope == nil { candidates = cached.values.compactMap { $0[message.id] } }
        if let value = candidates.first(where: { $0.completed && $0.validatedSource === message }) {
            lock.unlock()
            return value
        }
        let validated = candidates.first(where: { $0.validatedSource === message })
        if let value = validated, !candidates.contains(where: { $0.completed }) {
            lock.unlock()
            return value
        }
        lock.unlock()
        guard !candidates.isEmpty else { return nil }
        let input = validated?.input ?? rgAdInput(message)
        let mediaIdentity = validated?.mediaIdentity ?? rgAdMediaIdentity(message)
        guard let value = candidates.first(where: { $0.completed && $0.input == input && $0.mediaIdentity == mediaIdentity })
            ?? candidates.first(where: { $0.input == input && $0.mediaIdentity == mediaIdentity })
        else { return nil }
        lock.lock()
        guard cacheEpoch == epoch else {
            lock.unlock()
            return nil
        }
        value.validatedSource = message
        lock.unlock()
        return value
    }

    private func canProject(_ message: Message, accountPeerId: PeerId, settings: RegramAccountSettings, revealedPeerIds: Set<Int64>) -> Bool {
        guard rgCanCorrectAds(message), message.effectivelyIncoming(accountPeerId), rgIsAdFilteringPeer(message),
            message.adAttribute == nil, message.activeEphemeralReplacementMessage == nil
        else { return false }
        let peerId = message.id.peerId.toInt64()
        return settings.reSieveEnabled(for: peerId) && !revealedPeerIds.contains(peerId)
    }

    private func canProject(_ message: Message, accountPeerId: PeerId) -> Bool {
        guard rgCanCorrectAds(message), message.effectivelyIncoming(accountPeerId), rgIsAdFilteringPeer(message),
            message.adAttribute == nil, message.activeEphemeralReplacementMessage == nil
        else { return false }
        return allowsFiltering(peerId: message.id.peerId, accountPeerId: accountPeerId)
    }

    private func allowsFiltering(peerId: PeerId, accountPeerId: PeerId) -> Bool {
        let accountId = accountPeerId.toInt64()
        let peerId = peerId.toInt64()
        return RegramPreferences.shared.settings(accountId: accountId).reSieveEnabled(for: peerId)
            && !RegramTemporaryReveal.shared.isRevealed(accountId: accountId, peerId: peerId)
    }

    private func allowsRecording(peerId: PeerId, accountPeerId: PeerId) -> Bool {
        let accountId = accountPeerId.toInt64()
        return RegramPreferences.shared.settings(accountId: accountId).reSieveRecordingEnabled(
            accountId: accountId, peerId: peerId.toInt64())
    }

    private func canProjectReply(in message: Message, accountPeerId: PeerId) -> Bool {
        rgCanCorrectAds(message) && rgIsAdFilteringPeer(message) && message.adAttribute == nil
            && message.activeEphemeralReplacementMessage == nil && allowsFiltering(peerId: message.id.peerId, accountPeerId: accountPeerId)
    }

    private func projection(_ message: Message, accountPeerId: PeerId, scope: Scope?) -> Cached? {
        guard canProject(message, accountPeerId: accountPeerId) else { return nil }
        return prepared(message, scope: scope)
    }

    public func shouldHide(_ message: Message, accountPeerId: PeerId, scope: Scope? = nil) -> Bool {
        projection(message, accountPeerId: accountPeerId, scope: scope)?.projection?.disposition == .hide
    }

    public func isPrepared(_ message: Message, accountPeerId: PeerId, scope: Scope? = nil) -> Bool {
        !canProject(message, accountPeerId: accountPeerId) || prepared(message, scope: scope)?.completed == true
    }

    public func evaluateChatList(messages: [Message], accountPeerId: PeerId, scope: Scope?, settings: RegramAccountSettings, revealedPeerIds: Set<Int64>) -> (unprepared: Bool, hidden: Set<MessageId>, displayed: [Message]) {
        guard settings["reSieveEnabled"].bool else {
            return (false, [], messages)
        }
        struct Album: Hashable {
            let peerId: PeerId
            let namespace: Int32
            let key: Int64
        }
        var unprepared = false
        var values: [MessageId: Cached] = [:]
        var hidden = Set<MessageId>()
        for message in messages {
            guard canProject(message, accountPeerId: accountPeerId, settings: settings, revealedPeerIds: revealedPeerIds) else { continue }
            if let value = prepared(message, scope: scope) {
                if !value.completed { unprepared = true }
                values[message.id] = value
                if value.projection?.disposition == .hide { hidden.insert(message.id) }
            } else {
                unprepared = true
            }
        }
        var albums: [Album: [Message]] = [:]
        for message in messages {
            if let key = message.groupingKey {
                albums[Album(peerId: message.id.peerId, namespace: message.id.namespace, key: key), default: []].append(message)
            }
        }
        for members in albums.values {
            let captions = members.filter {
                !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || $0.attributes.contains { $0 is ReplyMarkupMessageAttribute }
            }
            guard !captions.isEmpty, captions.allSatisfy({ hidden.contains($0.id) }),
                members.allSatisfy({ values[$0.id]?.preservesMedia == false })
            else { continue }
            for message in members where values[message.id]?.input.hasMedia == true { hidden.insert(message.id) }
        }
        var displayed: [Message] = []
        displayed.reserveCapacity(messages.count)
        for message in messages where !hidden.contains(message.id) {
            let original = rgAdOriginalMessage(message)
            if let value = values[original.id], let projection = value.projection, projection.disposition == .trim {
                displayed.append(displayBody(original, value: value, projection: projection))
            } else {
                displayed.append(original)
            }
        }
        return (unprepared, hidden, displayed)
    }

    public func hiddenMessageIds(in messages: [Message], accountPeerId: PeerId, scope: Scope? = nil) -> Set<MessageId> {
        struct Album: Hashable {
            let peerId: PeerId
            let namespace: Int32
            let key: Int64
        }
        var values: [MessageId: Cached] = [:]
        var hidden = Set<MessageId>()
        for message in messages {
            if let value = projection(message, accountPeerId: accountPeerId, scope: scope) {
                values[message.id] = value
                if value.projection?.disposition == .hide { hidden.insert(message.id) }
            }
        }
        var albums: [Album: [Message]] = [:]
        for message in messages {
            if let key = message.groupingKey {
                albums[Album(peerId: message.id.peerId, namespace: message.id.namespace, key: key), default: []].append(message)
            }
        }
        for members in albums.values {
            let captions = members.filter {
                !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || $0.attributes.contains { $0 is ReplyMarkupMessageAttribute }
            }
            guard !captions.isEmpty, captions.allSatisfy({ hidden.contains($0.id) }),
                members.allSatisfy({ values[$0.id]?.preservesMedia == false })
            else { continue }
            for message in members where values[message.id]?.input.hasMedia == true { hidden.insert(message.id) }
        }
        return hidden
    }

    public func display(_ message: Message, accountPeerId: PeerId, scope: Scope? = nil, includeReply: Bool = true) -> Message {
        let original = rgAdOriginalMessage(message)
        let body = displayBody(original, accountPeerId: accountPeerId, scope: scope)
        guard includeReply, canProjectReply(in: original, accountPeerId: accountPeerId),
            let reply = original.attributes.first(where: { $0 is ReplyMessageAttribute }) as? ReplyMessageAttribute,
            let target = original.associatedMessages[reply.messageId], target.id != original.id,
            let value = projection(rgAdOriginalMessage(target), accountPeerId: accountPeerId, scope: scope),
            let projected = value.projection
        else { return body }
        var attributes = body.attributes
        var associated = body.associatedMessages
        if projected.disposition == .hide {
            attributes.removeAll { $0 is ReplyMessageAttribute || $0 is QuotedReplyMessageAttribute }
        } else {
            let preview = displayBody(rgAdOriginalMessage(target), accountPeerId: accountPeerId, scope: scope)
            associated[reply.messageId] = preview
            let keepQuote = reply.quote.map { rgAdQuoteIsVisible($0, in: preview) } ?? false
            attributes = attributes.compactMap { attribute in
                if attribute is QuotedReplyMessageAttribute { return nil }
                if attribute is ReplyMessageAttribute, reply.quote != nil, !keepQuote {
                    return ReplyMessageAttribute(
                        messageId: reply.messageId, threadMessageId: reply.threadMessageId, quote: nil, isQuote: false,
                        innerSubject: reply.innerSubject)
                }
                return attribute
            }
        }
        if !attributes.contains(where: { $0 is RGAdOriginalAttribute }) { attributes.append(RGAdOriginalAttribute(original)) }
        return Message(
            stableId: body.stableId, stableVersion: body.stableVersion &+ 0x4000_0000 &+ value.revision,
            id: body.id, globallyUniqueId: body.globallyUniqueId, groupingKey: body.groupingKey,
            groupInfo: body.groupInfo, threadId: body.threadId, timestamp: body.timestamp, flags: body.flags,
            tags: body.tags, globalTags: body.globalTags, localTags: body.localTags, customTags: body.customTags,
            forwardInfo: body.forwardInfo, author: body.author, text: body.text, attributes: attributes,
            media: body.media, peers: body.peers, associatedMessages: associated, associatedMessageIds: body.associatedMessageIds,
            associatedMedia: body.associatedMedia, associatedThreadInfo: body.associatedThreadInfo,
            associatedStories: body.associatedStories
        )
    }

    func replyPreview(_ message: Message, accountPeerId: PeerId, scope: Scope) -> Message {
        displayBody(rgAdOriginalMessage(message), accountPeerId: accountPeerId, scope: scope, clearHiddenBody: true)
    }

    private func displayBody(_ message: Message, accountPeerId: PeerId, scope: Scope?, clearHiddenBody: Bool = false) -> Message {
        guard let value = projection(message, accountPeerId: accountPeerId, scope: scope), let projection = value.projection,
            projection.disposition == .trim || clearHiddenBody
        else { return message }
        return displayBody(message, value: value, projection: projection)
    }

    private func displayBody(_ message: Message, value: Cached, projection: RGAdProjection) -> Message {
        let removed = projection.removedRanges
        let stripTranslation = projection.disposition == .hide || !removed.isEmpty
        if rgAdRichPage(message) != nil {
            if projection.disposition == .hide {
                let attributes = message.attributes.filter {
                    !($0 is RichTextMessageAttribute || $0 is ReplyMarkupMessageAttribute || $0 is TranslationMessageAttribute || $0 is RegramTranslationMessageAttribute)
                } + [RGAdOriginalAttribute(message, projection: projection)]
                return message.withUpdatedText("").withUpdatedAttributes(attributes).withUpdatedMedia([]).withUpdatedStableVersion(
                    stableVersion: message.stableVersion &+ 0x8000_0000 &+ value.revision)
            }
            let filteredRich = rgAdFilteredRichAttribute(message, removedRanges: removed)
            var attributes: [MessageAttribute] = []
            for attribute in message.attributes {
                if attribute is RichTextMessageAttribute {
                    if let nextRich = filteredRich.attribute {
                        attributes.append(nextRich)
                    }
                } else if let markup = attribute as? ReplyMarkupMessageAttribute, markup.flags.contains(.inline) {
                    let ids = Set(projection.removedButtonIds)
                    let rows = markup.rows.enumerated().compactMap { row, item -> ReplyMarkupRow? in
                        let buttons = item.buttons.enumerated().compactMap { column, button in ids.contains("\(row):\(column)") ? nil : button }
                        return buttons.isEmpty ? nil : ReplyMarkupRow(buttons: buttons)
                    }
                    if !rows.isEmpty {
                        attributes.append(ReplyMarkupMessageAttribute(rows: rows, flags: markup.flags, placeholder: markup.placeholder))
                    }
                } else if stripTranslation && (attribute is TranslationMessageAttribute || attribute is RegramTranslationMessageAttribute) {
                    continue
                } else {
                    attributes.append(attribute)
                }
            }
            attributes.append(RGAdOriginalAttribute(message, projection: projection))
            var result = message.withUpdatedAttributes(attributes).withUpdatedStableVersion(
                stableVersion: message.stableVersion &+ 0x8000_0000 &+ value.revision)
            if projection.hideLinkPreview {
                result = result.withUpdatedMedia(message.media.filter { !($0 is TelegramMediaWebpage) })
            }
            return result
        }
        func mapped(_ range: Range<Int>) -> [Range<Int>] {
            var result: [Range<Int>] = []
            var offset = 0
            var start = 0
            for cut in removed + [RGAdRange(message.text.utf16.count, message.text.utf16.count)] {
                let lower = max(start, range.lowerBound)
                let upper = min(cut.lower, range.upperBound)
                if lower < upper { result.append((lower - offset)..<(upper - offset)) }
                offset += cut.upper - cut.lower
                start = cut.upper
            }
            return result
        }
        var attributes: [MessageAttribute] = []
        for attribute in message.attributes {
            if let entities = attribute as? TextEntitiesMessageAttribute {
                attributes.append(
                    TextEntitiesMessageAttribute(
                        entities: entities.entities.flatMap { entity in
                            mapped(entity.range).map { MessageTextEntity(range: $0, type: entity.type) }
                        }))
            } else if let markup = attribute as? ReplyMarkupMessageAttribute, markup.flags.contains(.inline) {
                let ids = Set(projection.removedButtonIds)
                let rows = markup.rows.enumerated().compactMap { row, item -> ReplyMarkupRow? in
                    let buttons = item.buttons.enumerated().compactMap { column, button in ids.contains("\(row):\(column)") ? nil : button }
                    return buttons.isEmpty ? nil : ReplyMarkupRow(buttons: buttons)
                }
                if !rows.isEmpty {
                    attributes.append(ReplyMarkupMessageAttribute(rows: rows, flags: markup.flags, placeholder: markup.placeholder))
                }
            } else if stripTranslation && (attribute is TranslationMessageAttribute || attribute is RegramTranslationMessageAttribute) {
                continue
            } else {
                attributes.append(attribute)
            }
        }
        attributes.append(RGAdOriginalAttribute(message, projection: projection))
        var result = message.withUpdatedText(projection.text).withUpdatedAttributes(attributes).withUpdatedStableVersion(
            stableVersion: message.stableVersion &+ 0x8000_0000 &+ value.revision)
        if projection.disposition == .hide {
            result = result.withUpdatedMedia([])
        } else if projection.hideLinkPreview {
            result = result.withUpdatedMedia(message.media.filter { !($0 is TelegramMediaWebpage) })
        }
        return result
    }
}

@available(macOS 12, *)
public final class RegramAdFilterWorkScope {
    public let scope: RegramAdFilterSession.Scope
    private let session: RegramAdFilterSession
    private let lock = NSLock()
    private var request: RGAdWorkRequest?
    private var sources: [Message] = []
    private var preferencesRevision: Int64?
    private var preparationRevision: UInt64?

    public init(session: RegramAdFilterSession, scope: RegramAdFilterSession.Scope) {
        self.session = session
        self.scope = scope
    }

    public func prepare(_ messages: [Message], accountPeerId: PeerId) {
        let accountId = accountPeerId.toInt64()
        let settings = RegramPreferences.shared.settings(accountId: accountId)
        let peers = Set(messages.map { $0.id.peerId })
        let allowedPeers = Set(
            peers.filter {
                settings.reSieveEnabled(for: $0.toInt64())
                    && !RegramTemporaryReveal.shared.isRevealed(accountId: accountId, peerId: $0.toInt64())
            })
        let messages = messages.filter { allowedPeers.contains($0.id.peerId) }
        let preferencesRevision = RegramPreferences.shared.revision(accountId: accountId)
        let preparationRevision = session.preparationRevision
        lock.lock()
        defer { lock.unlock() }
        guard
            self.preferencesRevision != preferencesRevision || self.preparationRevision != preparationRevision
                || sources.count != messages.count || !zip(sources, messages).allSatisfy({ $0.0 === $0.1 })
        else { return }
        self.preferencesRevision = preferencesRevision
        self.preparationRevision = preparationRevision
        sources = messages
        request?.cancel()
        request = session.prepare(messages, accountPeerId: accountPeerId, scope: scope)
    }

    deinit {
        request?.cancel()
        session.release(scope: scope)
    }
}
