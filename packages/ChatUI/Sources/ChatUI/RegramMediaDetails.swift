import Cocoa
import AVFoundation
import ImageIO
import ImageDecodeXPC
import FoundationUtils
import Postbox
import TelegramCore
import TelegramContext
import TelegramTheme
import TelegramMedia
import TelegramMediaUtils
import TelegramUtils
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import TGUIKit
import FilePanelHooks
import Localization
import RezaCore
import SwiftSignalKit

private func mediaDetailsTitle(_ key: String) -> String {
    regramLocalizedString(key, languageCode: appCurrentLanguage.primaryLanguage.languageCode)
}

private struct RegramMediaDetail: Codable, Equatable {
    let field: String
    let value: String
    let source: String
}

func regramMessageInspectableMedia(_ message: Message) -> [Media] {
    var result = message.media
    if let rich = message.attributes.first(where: { $0 is RichTextMessageAttribute }) as? RichTextMessageAttribute {
        let page = rich.fullInstantPage ?? rich.instantPage
        let richMedia = page.media.sorted { lhs, rhs in
            if lhs.key.namespace != rhs.key.namespace { return lhs.key.namespace < rhs.key.namespace }
            return lhs.key.id < rhs.key.id
        }.map { $0.value._asMedia() }
        result.append(contentsOf: richMedia)
    }
    return result
}

private struct RegramMediaDetailsRequest {
    var values: [RegramMediaDetail] = []
    var path: String?
    var isImage = false
    var pathExtension = ""
    var mimeType: String?

    init(message: Message, context: any AccountContextProtocol) {
        let allMedia = regramMessageInspectableMedia(message)
        if let image = allMedia.compactMap({ $0 as? TelegramMediaImage }).first,
           let representation = image.representations.max(by: { Int64($0.dimensions.width) * Int64($0.dimensions.height) < Int64($1.dimensions.width) * Int64($1.dimensions.height) }) {
            values.append(.init(field: "resolution", value: "\(representation.dimensions.width) × \(representation.dimensions.height)", source: "declared"))
            if let size = representation.resource.size { values.append(.init(field: "size", value: "\(size)", source: "declared")) }
            path = context.account.postbox.mediaBox.completedResourcePath(representation.resource)
            isImage = true
            pathExtension = "jpg"
            mimeType = "image/jpeg"
        } else if let file = allMedia.compactMap({ $0 as? TelegramMediaFile }).first {
            values.append(.init(field: "format", value: file.mimeType, source: "declared"))
            if let size = file.size { values.append(.init(field: "size", value: "\(size)", source: "declared")) }
            if let dimensions = file.dimensions { values.append(.init(field: "resolution", value: "\(dimensions.width) × \(dimensions.height)", source: "declared")) }
            for attribute in file.attributes {
                switch attribute {
                case let .Video(duration, _, _, _, _, codec):
                    values.append(.init(field: "duration", value: String(format: "%.3f", duration), source: "declared"))
                    if let codec { values.append(.init(field: "codec", value: codec, source: "declared")) }
                case let .Audio(_, duration, _, _, _):
                    values.append(.init(field: "duration", value: String(duration), source: "declared"))
                default:
                    break
                }
            }
            path = context.account.postbox.mediaBox.completedResourcePath(file.resource)
            isImage = file.mimeType.hasPrefix("image/")
            pathExtension = file.fileName?.nsstring.pathExtension ?? ""
            mimeType = file.mimeType
        }
    }

    func read() -> [RegramMediaDetail] {
        var result = values
        guard let path else {
            result.append(.init(field: "cache", value: "notDownloaded", source: "status"))
            for field in ["resolution", "format", "codec", "bitRate", "frameRate", "duration", "size"] where !result.contains(where: { $0.field == field }) {
                result.append(.init(field: field, value: "unknown", source: "status"))
            }
            return result
        }
        result.append(.init(field: "cache", value: "downloaded", source: "status"))
        if let size = MediaBoxContent.contentSize(path: path) ?? ((try? FileManager.default.attributesOfItem(atPath: path)[.size]) as? NSNumber)?.int64Value {
            result.append(.init(field: "size", value: String(size), source: "local"))
        }
        var inspectedImage = false
        if isImage, let data = MediaBoxContent.read(path: path),
           let source = remoteImageSourceCreateWithData(data as CFData, nil),
           let properties = remoteImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
            inspectedImage = true
            if let width = properties[kCGImagePropertyPixelWidth] as? NSNumber, let height = properties[kCGImagePropertyPixelHeight] as? NSNumber {
                result.append(.init(field: "resolution", value: "\(width) × \(height)", source: "local"))
            }
            if let type = remoteImageSourceGetType(source) { result.append(.init(field: "format", value: type as String, source: "local")) }
        }
        if !inspectedImage {
            let ext: String
            if !pathExtension.isEmpty {
                ext = pathExtension
            } else if let mimeType, let value = mimeType.split(separator: "/").last.map(String.init), !value.isEmpty {
                ext = value
            } else {
                ext = "mp4"
            }
            let asset = mediaBoxAsset(path: path, pathExtension: ext, mimeType: mimeType)
            let duration = CMTimeGetSeconds(asset.duration)
            if duration.isFinite, duration > 0 { result.append(.init(field: "duration", value: String(format: "%.3f", duration), source: "local")) }
            for track in asset.tracks {
                if track.mediaType == .video {
                    let dimensions = track.naturalSize.applying(track.preferredTransform)
                    if abs(dimensions.width) > 0, abs(dimensions.height) > 0 {
                        result.append(.init(field: "resolution", value: "\(Int(abs(dimensions.width))) × \(Int(abs(dimensions.height)))", source: "local"))
                    }
                    if track.nominalFrameRate > 0 { result.append(.init(field: "frameRate", value: String(format: "%.3f", track.nominalFrameRate), source: "local")) }
                }
                if track.estimatedDataRate > 0 { result.append(.init(field: "bitRate", value: String(format: "%.0f", track.estimatedDataRate), source: "local")) }
                for description in track.formatDescriptions {
                    let rawDescription = description as AnyObject
                    guard CFGetTypeID(rawDescription) == CMFormatDescriptionGetTypeID() else { continue }
                    let formatDescription = rawDescription as! CMFormatDescription
                    let value = CMFormatDescriptionGetMediaSubType(formatDescription)
                    let bytes = [UInt8((value >> 24) & 255), UInt8((value >> 16) & 255), UInt8((value >> 8) & 255), UInt8(value & 255)]
                    if let code = String(bytes: bytes, encoding: .ascii), !code.trimmingCharacters(in: .whitespaces).isEmpty {
                        result.append(.init(field: "codec", value: code, source: "local"))
                    }
                }
            }
        }
        for field in ["resolution", "format", "codec", "bitRate", "frameRate", "duration", "size"] where !result.contains(where: { $0.field == field }) {
            result.append(.init(field: field, value: "unknown", source: "status"))
        }
        return result
    }
}

private func mediaDetailsValue(_ detail: RegramMediaDetail) -> String {
    if detail.source == "status" { return mediaDetailsTitle("mediaDetails." + detail.value) }
    return detail.value + " · " + mediaDetailsTitle("mediaDetails.source." + detail.source)
}

func RegramMediaDetailsController(context: any AccountContextProtocol, message: Message) -> ViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let request = RegramMediaDetailsRequest(message: message, context: context)
    let jsonBox = Atomic<String>(value: "[]")
    let libraries = LoomLibraries([LoomTelegramLibraries.rezaChatForms])
    libraries.implementSource("rezaChatForms.mediaDetails") { _, _, update in
        let read: Signal<[RegramMediaDetail], NoError> = Signal { subscriber in
            subscriber.putNext(request.read())
            subscriber.putCompletion()
            return EmptyDisposable
        } |> runOn(Queue.concurrentDefaultQueue())
        let disposable = (combineLatest(read, appearanceSignal) |> deliverOnMainQueue).startStrict(next: { values, _ in
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let json = (try? encoder.encode(values)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
            _ = jsonBox.swap(json)
            let details: [Value] = values.enumerated().map { index, detail in
                .record([
                    "id": .string("media_detail_\(index)"),
                    "label": .string(mediaDetailsTitle("mediaDetails.field." + detail.field)),
                    "value": .string(mediaDetailsValue(detail))
                ])
            }
            update(.record([
                "ready": .bool(true),
                "details": .list(details),
                "notice": .string(mediaDetailsTitle("mediaDetails.notice")),
                "copyTitle": .string(mediaDetailsTitle("mediaDetails.copy")),
                "exportTitle": .string(mediaDetailsTitle("mediaDetails.export")),
                "copied": .string(L.share.linkCopied)
            ]))
        })
        return { disposable.dispose() }
    }
    libraries.implementAction("rezaChatForms.copyDetail") { args, _ in
        guard let value = args.first?.asString, !value.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
    }
    libraries.implementAction("rezaChatForms.copyMediaJson") { _, _ in
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(jsonBox.with { $0 }, forType: .string)
    }
    libraries.implementAction("rezaChatForms.exportMediaJson") { _, _ in
        let json = jsonBox.with { $0 }
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("Regram-Media-\(UUID().uuidString).json")
        do {
            try Data(json.utf8).write(to: url, options: .atomic)
            FeatureFilePanelsHooks.savePanel(file: url.path, ext: "json", for: context.window, defaultName: "Regram-Media-Details.json", completion: { _ in try? FileManager.default.removeItem(at: url) })
        } catch {
            NSSound.beep()
        }
    }
    return LoomScreens.make(
        .bundled(id: "reza.mediadetails", bundle: .module),
        environment: environment,
        account: context,
        title: mediaDetailsTitle("mediaDetails.title"),
        libraries: libraries
    )
}

func regramMessageWebURL(_ message: Message) -> URL? {
    func valid(_ value: String) -> URL? {
        guard let url = URL(string: value), ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil, url.user == nil, url.password == nil else { return nil }
        return url
    }
    func fromAction(_ action: ReplyMarkupButtonAction) -> URL? {
        switch action {
        case let .url(value), let .urlAuth(value, _), let .openWebView(value, _): return valid(value)
        default: return nil
        }
    }
    func fromRichText(_ rich: RichText, depth: Int = 0) -> URL? {
        guard depth <= 32 else { return nil }
        switch rich {
        case let .url(inner, url, _): return valid(url) ?? fromRichText(inner, depth: depth + 1)
        case let .textAutoUrl(inner): return valid(inner.plainText) ?? fromRichText(inner, depth: depth + 1)
        case let .textButton(button): return fromAction(button.action) ?? fromRichText(button.text, depth: depth + 1)
        case let .concat(values):
            for value in values { if let url = fromRichText(value, depth: depth + 1) { return url } }
            return nil
        case let .bold(v), let .italic(v), let .underline(v), let .strikethrough(v), let .fixed(v),
             let .subscript(v), let .superscript(v), let .marked(v), let .textSpoiler(v),
             let .anchor(v, _), let .email(v, _), let .phone(v, _), let .textDate(v, _, _):
            return fromRichText(v, depth: depth + 1)
        default: return nil
        }
    }
    func fromBlocks(_ blocks: [InstantPageBlock], depth: Int = 0) -> URL? {
        guard depth <= 32 else { return nil }
        for block in blocks {
            switch block {
            case let .title(t), let .subtitle(t), let .header(t), let .subheader(t), let .paragraph(t),
                 let .footer(t), let .kicker(t), let .thinking(t), let .heading(t, _), let .authorDate(t, _):
                if let url = fromRichText(t) { return url }
            case let .blockQuote(inner, caption, _):
                if let url = fromBlocks(inner, depth: depth + 1) ?? fromRichText(caption) { return url }
            case let .pullQuote(t, caption):
                if let url = fromRichText(t) ?? fromRichText(caption) { return url }
            case let .cover(inner):
                if let url = fromBlocks([inner], depth: depth + 1) { return url }
            case let .details(title, inner, _):
                if let url = fromRichText(title) ?? fromBlocks(inner, depth: depth + 1) { return url }
            case let .list(items, _):
                for item in items {
                    switch item {
                    case let .text(t, _, _): if let url = fromRichText(t) { return url }
                    case let .blocks(inner, _, _): if let url = fromBlocks(inner, depth: depth + 1) { return url }
                    case .unknown: break
                    }
                }
            case let .table(title, rows, _, _, _):
                if let url = fromRichText(title) { return url }
                for row in rows {
                    for cell in row.cells {
                        if let t = cell.text, let url = fromRichText(t) { return url }
                    }
                }
            case let .image(_, caption, url, _, _):
                if let value = url, let found = valid(value) { return found }
                if let found = fromRichText(caption.text) ?? fromRichText(caption.credit) { return found }
            case let .webEmbed(url, _, _, caption, _, _, _):
                if let value = url, let found = valid(value) { return found }
                if let found = fromRichText(caption.text) ?? fromRichText(caption.credit) { return found }
            case let .postEmbed(url, _, _, _, _, inner, caption):
                if let found = valid(url) ?? fromBlocks(inner, depth: depth + 1) ?? fromRichText(caption.text) ?? fromRichText(caption.credit) { return found }
            case let .collage(inner, caption), let .slideshow(inner, caption):
                if let found = fromBlocks(inner, depth: depth + 1) ?? fromRichText(caption.text) ?? fromRichText(caption.credit) { return found }
            case let .video(_, caption, _, _, _), let .audio(_, caption), let .document(_, caption), let .map(_, _, _, _, caption):
                if let found = fromRichText(caption.text) ?? fromRichText(caption.credit) { return found }
            case let .buttonRow(_, buttons):
                for button in buttons {
                    if let found = fromAction(button.action) ?? fromRichText(button.text) { return found }
                }
            case let .relatedArticles(title, articles):
                if let found = fromRichText(title) { return found }
                for article in articles {
                    if let found = valid(article.url) { return found }
                }
            default:
                break
            }
        }
        return nil
    }
    for media in message.media {
        if let webpage = media as? TelegramMediaWebpage, case let .Loaded(content) = webpage.content, let url = valid(content.url) { return url }
    }
    for attribute in message.attributes {
        if let entities = attribute as? TextEntitiesMessageAttribute {
            for entity in entities.entities {
                if case let .TextUrl(value) = entity.type, let url = valid(value) { return url }
            }
        } else if let rich = attribute as? RichTextMessageAttribute {
            let page = rich.fullInstantPage ?? rich.instantPage
            if let url = valid(page.url) ?? fromBlocks(page.blocks) { return url }
        }
    }
    let range = NSRange(message.text.startIndex..., in: message.text)
    if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) {
        return detector.matches(in: message.text, range: range).compactMap { $0.url.flatMap { valid($0.absoluteString) } }.first
    }
    return nil
}
