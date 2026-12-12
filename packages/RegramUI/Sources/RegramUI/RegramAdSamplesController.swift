import AlertsUI
import AppKit
import ChatHistoryModel
import InputDataUI
import Localization
import LoomCore
import LoomUI
import Postbox
import RegramCore
import RegramSignals
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramTheme

private struct RegramAdSamplesState: Equatable {
    var modelReady: Bool?
    var samples: [RGAdSample]?
    var error: String?
    var recordingFailed = false
    var limit = 100
}

private func regramAdSampleError(_ error: Error) -> String {
    switch error as? RGAdSampleError {
    case .capacity: return regramString("ReSieve.Capacity")
    case .damaged: return regramString("ReSieve.Damaged")
    case .changed: return regramString("ReSieve.SampleChanged")
    default: return regramString("ReSieve.StorageError")
    }
}

@available(macOS 12, *)
public func RegramAdSamplesController(context: any AccountContextProtocol, peerId: PeerId? = nil) -> ViewController {
    let chatPeerId = peerId?.toInt64()
    let session = RegramAdFilterSession.get(context.account)
    let accountId = context.peerId.toInt64()
    let stateBox = Atomic(value: RegramAdSamplesState())
    let promise = ValuePromise(RegramAdSamplesState(), ignoreRepeated: true)
    let generation = Atomic(value: UUID())

    func update(_ change: (inout RegramAdSamplesState) -> Void) {
        promise.set(stateBox.modify { previous in var copy = previous; change(&copy); return copy })
    }

    func reload() {
        let revision = UUID()
        _ = generation.swap(revision)
        session.perform({ store in
            let samples = Result { try store.load(peerId: chatPeerId) }
            return (samples, store.recordingFailed, chatPeerId == nil ? RGAdSemanticClassifier.shared.prepareModel() : true)
        }, completion: { result in
            guard generation.with({ $0 }) == revision, !context.isFrozen else { return }
            guard case let .success((samples, recordingFailed, ready)) = result else { return }
            update {
                $0.modelReady = ready
                $0.recordingFailed = recordingFailed
                switch samples {
                case let .success(samples):
                    $0.samples = samples
                    $0.error = nil
                case let .failure(error):
                    $0.error = regramAdSampleError(error)
                }
            }
        })
    }

    func export(trainingOnly: Bool) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = trainingOnly ? "resieve-reviewed.jsonl" : "resieve-samples.jsonl"
        panel.message = regramString("ReSieve.ExportNotice")
        panel.beginSheetModal(for: context.window) { response in
            guard response == .OK, let url = panel.url, !context.isFrozen else { return }
            session.perform({ store in
                try store.export(trainingOnly: trainingOnly).write(to: url, options: .atomic)
            }, completion: { result in
                if case let .failure(error) = result, !context.isFrozen {
                    alert(for: context.window, info: regramAdSampleError(error))
                }
            })
        }
    }

    let host = RegramLoomPageControllerHost()
    let signal = combineLatest(promise.get(), regramPreferenceChanges(accountId: accountId, keys: ["reSieveEnabled"]), appearanceSignal) |> map { state, settings, _ -> (page: RegramLoomDeclarativePage, form: RegramLoomFormState) in
        let page = RegramLoomDeclarativePage()
        if chatPeerId == nil {
            let modelStatus = state.modelReady.map { $0 ? "ReSieve.Ready" : "ReSieve.Unavailable" } ?? "ReSieve.Checking"
            page.section(id: "reSieve_settings", footer: regramString("ReSieve.Notice")) { rows in
                rows.append(page.toggleRow(id: "reSieve.enabled", title: regramString("ReSieve.Enable"), on: settings["reSieveEnabled"].bool, action: {
                    RegramPreferences.shared.update(accountId: accountId) { $0["reSieveEnabled"] = .bool(!$0["reSieveEnabled"].bool) }
                }))
                rows.append(page.valueRow(id: "reSieve.model", title: regramString("ReSieve.Model"), value: regramString(modelStatus)))
            }
        }
        let samplesHeader = chatPeerId == nil ? regramString("ReSieve.Samples") : ""
        if let error = state.error {
            page.section(id: "reSieve_error", header: samplesHeader, footer: error, footerRed: true) { _ in }
        } else if let samples = state.samples {
            let ready = samples.filter(\.isTrainingReady).count
            var notes: [String] = []
            if !samples.isEmpty {
                notes.append(String(format: regramString("ReSieve.SampleCount"), samples.count, ready))
            }
            if chatPeerId == nil, samples.count >= RGAdSampleStore.maximumSamples {
                notes.append(regramString("ReSieve.Capacity"))
            } else if chatPeerId == nil, state.recordingFailed {
                notes.append(regramString("ReSieve.StorageError"))
            }
            if samples.isEmpty {
                page.section(id: "reSieve_empty", header: samplesHeader, footer: notes.joined(separator: "\n")) { rows in
                    rows.append(page.emptyRow(id: "reSieve.empty", title: regramString(chatPeerId == nil ? "ReSieve.EmptySamples" : "AdSamples.PerChat.Empty")))
                }
            } else {
                if chatPeerId == nil {
                    page.section(id: "reSieve_export", header: samplesHeader, footer: notes.joined(separator: "\n")) { rows in
                        rows.append(page.actionRow(id: "reSieve.export", title: regramString("ReSieve.ExportAll"), action: { export(trainingOnly: false) }))
                        rows.append(page.actionRow(id: "reSieve.exportReviewed", title: regramString("ReSieve.ExportReviewed"), enabled: ready > 0, action: { export(trainingOnly: true) }))
                    }
                }
                page.section(id: "reSieve_list", header: chatPeerId == nil ? "" : samplesHeader, footer: chatPeerId == nil ? "" : notes.joined(separator: "\n")) { rows in
                    for sample in samples.prefix(state.limit) {
                        let firstLine = sample.input.text.split(whereSeparator: \.isNewline).first.map { String($0.prefix(120)) }
                        let title = firstLine ?? sample.input.buttons.first?.first?.title ?? regramString("ReSieve.Media")
                        var status = regramString(sample.reviewedAt == nil ? "ReSieve.Pending" : "ReSieve.Reviewed")
                        if let detection = sample.detection {
                            let outcome: String
                            if detection.hidMessage {
                                outcome = "ReSieve.HiddenMessage"
                            } else if !detection.removedRanges.isEmpty {
                                outcome = "ReSieve.TrimmedText"
                            } else {
                                outcome = "ReSieve.HiddenButtons"
                            }
                            status = regramString(outcome) + " · " + status
                        }
                        rows.append(page.linkRow(id: "sample." + sample.id, title: title, desc: status, action: {
                            context.bindings.rootNavigation().push(regramAdSampleEditor(context: context, original: nil, sample: sample))
                        }))
                    }
                    if samples.count > state.limit {
                        rows.append(page.actionRow(id: "reSieve.more", title: regramString("ReSieve.More"), action: {
                            update { $0.limit += 100 }
                        }))
                    }
                }
            }
        } else {
            page.section(id: "reSieve_loading", header: samplesHeader) { rows in
                rows.append(page.emptyRow(id: "reSieve.loading", title: regramString("ReSieve.Loading"), loading: true))
            }
        }
        return (page, page.buildState())
    }
    return host.makeController(
        context: context,
        title: regramString(chatPeerId == nil ? "ReSieve.Title" : "AdSamples.PerChat.Records"),
        identifier: chatPeerId == nil ? "regram.reSieve" : "regram.reSieve.chat",
        state: signal,
        onAppear: reload,
        onDisappear: { _ = generation.swap(UUID()) }
    )
}

@available(macOS 12, *)
public func RegramAdSampleController(context: any AccountContextProtocol, message: Message) -> ViewController? {
    let original = rgAdOriginalMessage(message)
    guard rgCanCorrectAds(original) else { return nil }
    return regramAdSampleEditor(context: context, original: original, sample: nil)
}

private struct RegramAdSampleDraft: Equatable {
    var sample: RGAdSample?
    var error: String?
    var saving = false
}

@available(macOS 12, *)
private func regramAdSampleEditor(context: any AccountContextProtocol, original: Message?, sample: RGAdSample?) -> ViewController {
    let session = RegramAdFilterSession.get(context.account)
    let initial = RegramAdSampleDraft(sample: sample)
    let draft = Atomic(value: initial)
    let promise = ValuePromise(initial, ignoreRepeated: true)
    let selection = Atomic(value: NSRange(location: 0, length: 0))
    let visible = Atomic(value: false)
    let loadGeneration = Atomic(value: UUID())
    let activeControl = Atomic<RegramAdSampleTextControl?>(value: nil)

    func update(_ change: (inout RegramAdSampleDraft) -> Void) {
        let next = draft.modify { previous in var copy = previous; change(&copy); return copy }
        if let sample = next.sample {
            DispatchQueue.main.async {
                activeControl.with { $0 }?.apply(sample: sample)
            }
        }
        promise.set(next)
    }

    func edit(_ change: (inout RGAdSample) -> Void) {
        update {
            guard !$0.saving, var sample = $0.sample else { return }
            change(&sample)
            $0.sample = sample
        }
    }

    func mark(_ label: RGAdLabel) {
        let range = selection.with { $0 }
        guard range.length > 0 else {
            alert(for: context.window, info: regramString("ReSieve.SelectText"))
            return
        }
        edit { try? $0.mark(range, as: label) }
    }

    func markAll(_ label: RGAdLabel) {
        edit { sample in
            let length = sample.input.text.utf16.count
            if length > 0 { try? sample.mark(NSRange(location: 0, length: length), as: label) }
            for id in Array(sample.buttonLabels.keys) { sample.buttonLabels[id] = label }
            sample.mediaLabel = label
        }
    }

    func preview() {
        guard let sample = draft.with({ $0.sample }) else { return }
        session.perform({ _ in sample.previewText }, completion: { result in
            guard visible.with({ $0 }), !context.isFrozen, case let .success(text) = result else { return }
            showModalText(for: context.window, text: text.isEmpty ? regramString("ReSieve.EmptyPreview") : text, title: regramString("ReSieve.Preview"))
        })
    }

    func persist(_ sample: RGAdSample, remove: Bool) {
        guard !context.isFrozen, !draft.with({ $0.saving }) else { return }
        update { $0.saving = true }
        session.perform(changes: true, { store in
            if remove { try store.remove(sample) } else { try store.save(sample) }
        }, completion: { result in
            update { $0.saving = false }
            guard visible.with({ $0 }), !context.isFrozen else { return }
            switch result {
            case .success:
                context.bindings.rootNavigation().back()
            case let .failure(error):
                alert(for: context.window, info: regramAdSampleError(error))
            }
        })
    }

    func labelTitle(_ label: RGAdLabel) -> String {
        switch label {
        case .normal: return regramString("ReSieve.Normal")
        case .ad: return regramString("ReSieve.Ad")
        case .uncertain: return regramString("ReSieve.Uncertain")
        }
    }

    let labelOptions: [(value: RGAdLabel, title: String)] = RGAdLabel.allCases.map { ($0, labelTitle($0)) }

    let media: LoomNativeControlFactory = { element, _ in
        guard element.style.image == "regram:adSampleText" else { return nil }
        let control = RegramAdSampleTextControl(selection: selection)
        if let current = draft.with({ $0.sample }) {
            control.apply(sample: current)
        }
        _ = activeControl.swap(control)
        return control
    }

    let host = RegramLoomPageControllerHost()
    let signal = combineLatest(promise.get(), appearanceSignal) |> map { state, _ -> (page: RegramLoomDeclarativePage, form: RegramLoomFormState) in
        let page = RegramLoomDeclarativePage()
        guard let sample = state.sample else {
            page.section(id: "loading") { rows in
                if let error = state.error {
                    rows.append(page.emptyRow(id: "sample_error", title: error))
                } else {
                    rows.append(page.emptyRow(id: "sample_loading", title: regramString("ReSieve.Loading"), loading: true))
                }
            }
            return (page, page.buildState())
        }
        if !sample.input.text.isEmpty {
            page.section(id: "text", header: regramString("ReSieve.MarkText")) { rows in
                rows.append(.native(id: "reSieve.sample.original", mediaName: "regram:adSampleText", height: 224))
                rows.append(page.actionRow(id: "reSieve.sample.normal", title: regramString("ReSieve.MarkNormal"), enabled: !state.saving, action: { mark(.normal) }))
                rows.append(page.actionRow(id: "reSieve.sample.ad", title: regramString("ReSieve.MarkAd"), enabled: !state.saving, action: { mark(.ad) }))
                rows.append(page.actionRow(id: "reSieve.sample.uncertain", title: regramString("ReSieve.MarkUncertain"), enabled: !state.saving, action: { mark(.uncertain) }))
            }
        }
        if !sample.buttonLabels.isEmpty || !sample.mediaKinds.isEmpty {
            page.section(id: "attachments", header: regramString("ReSieve.Attachments")) { rows in
                for button in sample.input.buttons.flatMap({ $0 }) {
                    let current = sample.buttonLabels[button.id] ?? .uncertain
                    rows.append(page.selectorRow(id: "reSieve.sample.button." + button.id, title: button.title, current: current, options: labelOptions, enabled: !state.saving, onSelect: { label in
                        edit { $0.buttonLabels[button.id] = label }
                    }))
                }
                if !sample.mediaKinds.isEmpty {
                    rows.append(page.selectorRow(id: "reSieve.sample.media", title: regramString("ReSieve.Media"), current: sample.mediaLabel, options: labelOptions, enabled: !state.saving, onSelect: { label in
                        edit { $0.mediaLabel = label }
                    }))
                }
            }
        }
        page.section(id: "actions") { rows in
            rows.append(page.actionRow(id: "reSieve.sample.allNormal", title: regramString("ReSieve.AllNormal"), enabled: !state.saving, action: { markAll(.normal) }))
            rows.append(page.actionRow(id: "reSieve.sample.allAd", title: regramString("ReSieve.AllAd"), enabled: !state.saving, action: { markAll(.ad) }))
            rows.append(page.actionRow(id: "reSieve.sample.preview", title: regramString("ReSieve.Preview"), enabled: !state.saving, action: preview))
            rows.append(page.actionRow(id: "reSieve.sample.save", title: regramString("ReSieve.Save"), loading: state.saving, enabled: !state.saving, action: {
                if let current = draft.with({ $0.sample }) { persist(current, remove: false) }
            }))
        }
        if sample.reviewedAt != nil || sample.detection != nil {
            page.section(id: "delete") { rows in
                rows.append(page.actionRow(id: "reSieve.sample.delete", title: regramString("ReSieve.Delete"), color: "red", enabled: !state.saving, action: {
                    verifyAlert(for: context.window, header: regramString("ReSieve.Delete"), information: regramString("ReSieve.DeleteNotice"), successHandler: { _ in
                        persist(sample, remove: true)
                    })
                }))
            }
        }
        return (page, page.buildState())
    }
    return host.makeController(
        context: context,
        title: regramString("ReSieve.Correct"),
        identifier: "regram.reSieve.sample",
        state: signal,
        media: media,
        onAppear: {
            _ = visible.swap(true)
            guard let original, draft.with({ $0.sample == nil }) else { return }
            let revision = UUID()
            _ = loadGeneration.swap(revision)
            session.perform({ try rgAdSampleDraft(original, store: $0) }, completion: { result in
                guard visible.with({ $0 }), loadGeneration.with({ $0 }) == revision else { return }
                update {
                    switch result {
                    case let .success(sample): $0.sample = sample
                    case let .failure(error): $0.error = regramAdSampleError(error)
                    }
                }
            })
        },
        onDisappear: { _ = visible.swap(false) },
        onDeinit: { _ = activeControl.swap(nil) }
    )
}

@available(macOS 12, *)
private final class RegramAdSampleTextControl: NSObject, LoomNativeControl, NSTextViewDelegate {
    private let scroll = NSScrollView()
    private let textView = NSTextView()
    private let selection: Atomic<NSRange>
    private var sample: RGAdSample?
    private var binding = false

    var view: NSView { scroll }

    init(selection: Atomic<NSRange>) {
        self.selection = selection
        super.init()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        textView.drawsBackground = false
        textView.isEditable = false
        textView.isSelectable = true
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainerInset = NSSize(width: 10, height: 8)
        textView.delegate = self
        textView.setAccessibilityLabel(regramString("ReSieve.Original"))
        scroll.documentView = textView
    }

    func apply(sample: RGAdSample) {
        self.sample = sample
        binding = true
        defer { binding = false }
        let body = NSMutableAttributedString(
            string: sample.input.text,
            attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: theme.colors.text]
        )
        for span in sample.spans where NSMaxRange(span.range.nsRange) <= body.length {
            let color = span.label == .ad ? NSColor.systemRed : NSColor.systemOrange
            body.addAttribute(.backgroundColor, value: color.withAlphaComponent(0.24), range: span.range.nsRange)
        }
        textView.textStorage?.setAttributedString(body)
        let range = selection.with { $0 }
        if NSMaxRange(range) <= (textView.string as NSString).length {
            textView.setSelectedRange(range)
        }
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        if let sample {
            apply(sample: sample)
        }
        textView.minSize = scroll.contentSize
        textView.setFrameSize(NSSize(width: scroll.contentSize.width, height: max(textView.frame.height, scroll.contentSize.height)))
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        guard !binding else { return }
        _ = selection.swap(textView.selectedRange())
    }
}
