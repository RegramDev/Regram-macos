import AlertsUI
import AppKit
import ChatHistoryModel
import InputDataUI
import Localization
import LoomCore
import LoomUI
import Postbox
import RezaCore
import RezaSignals
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramTheme

private enum RegramAdSampleFilter: String, CaseIterable {
    case all, pending, reviewed
}

private struct RegramAdSamplesState: Equatable {
    var modelReady: Bool?
    var samples: [RGAdSample]?
    var error: String?
    var recordingFailed = false
    var limit = 100
    var filter: RegramAdSampleFilter = .all
    var selecting = false
    var selectedIds = Set<String>()
    var normalScope: RGAdCorrectionScope = .chat
    var busy = false
}

private func regramAdSampleError(_ error: Error) -> String {
    switch error as? RGAdSampleError {
    case .capacity: return regramString("ReSieve.Capacity")
    case .damaged: return regramString("ReSieve.Damaged")
    case .changed: return regramString("ReSieve.SampleChanged")
    default: return regramString("ReSieve.StorageError")
    }
}

private func regramAdScopeTitle(_ scope: RGAdCorrectionScope) -> String {
    switch scope {
    case .message: return regramString("AdSamples.Scope.Message")
    case .chat: return regramString("AdSamples.Scope.Chat")
    case .global: return regramString("AdSamples.Scope.Global")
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

    func filteredSamples(in state: RegramAdSamplesState) -> [RGAdSample] {
        let all = state.samples ?? []
        switch state.filter {
        case .all: return all
        case .pending: return all.filter { $0.reviewedAt == nil }
        case .reviewed: return all.filter { $0.reviewedAt != nil }
        }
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
                    let validIds = Set(samples.map(\.id))
                    $0.selectedIds = $0.selectedIds.intersection(validIds)
                case let .failure(error):
                    $0.error = regramAdSampleError(error)
                }
            }
        })
    }

    func applyUpdatedSamples(_ updated: [RGAdSample]) {
        guard !updated.isEmpty else { return }
        let byId = Dictionary(uniqueKeysWithValues: updated.map { ($0.id, $0) })
        update {
            if let existing = $0.samples {
                $0.samples = existing.map { byId[$0.id] ?? $0 }.sorted { $0.recordedAt > $1.recordedAt }
            }
            for id in byId.keys { $0.selectedIds.remove(id) }
            if $0.selectedIds.isEmpty { $0.selecting = false }
        }
    }

    func applyRemovedIds(_ ids: Set<String>) {
        guard !ids.isEmpty else { return }
        update {
            if let existing = $0.samples {
                $0.samples = existing.filter { !ids.contains($0.id) }
            }
            $0.selectedIds.subtract(ids)
            if $0.selectedIds.isEmpty { $0.selecting = false }
        }
    }

    func confirm(ids: [String]) {
        guard !ids.isEmpty, !stateBox.with({ $0.busy }) else { return }
        update { $0.busy = true }
        session.perform(changes: true, { store in
            try store.confirmPending(ids: ids)
        }, completion: { result in
            update { $0.busy = false }
            guard !context.isFrozen else { return }
            switch result {
            case let .success(updated):
                applyUpdatedSamples(updated)
            case let .failure(error):
                alert(for: context.window, info: regramAdSampleError(error))
            }
        })
    }

    func markNormal(ids: [String], scope: RGAdCorrectionScope) {
        guard !ids.isEmpty, !stateBox.with({ $0.busy }) else { return }
        update { $0.busy = true }
        session.perform(changes: true, { store in
            try store.markNormal(ids: ids, scope: scope)
        }, completion: { result in
            update { $0.busy = false }
            guard !context.isFrozen else { return }
            switch result {
            case let .success(updated):
                applyUpdatedSamples(updated)
            case let .failure(error):
                alert(for: context.window, info: regramAdSampleError(error))
            }
        })
    }

    func delete(ids: [String]) {
        guard !ids.isEmpty, !stateBox.with({ $0.busy }) else { return }
        update { $0.busy = true }
        session.perform(changes: true, { store in
            try store.remove(ids: ids)
            return Set(ids)
        }, completion: { result in
            update { $0.busy = false }
            guard !context.isFrozen else { return }
            switch result {
            case let .success(removed):
                applyRemovedIds(removed)
            case let .failure(error):
                alert(for: context.window, info: regramAdSampleError(error))
            }
        })
    }

    func clearPending() {
        let pendingCount = stateBox.with { ($0.samples ?? []).filter { $0.reviewedAt == nil }.count }
        guard pendingCount > 0, !stateBox.with({ $0.busy }) else { return }
        let key = chatPeerId == nil ? "AdSamples.DeleteAllPendingConfirm" : "AdSamples.PerChat.DeleteAllPendingConfirm"
        let message = regramString(key).replacingOccurrences(of: "%@", with: String(pendingCount))
        verifyAlert(for: context.window, header: regramString("ReSieve.Delete"), information: message, ok: regramString("ReSieve.Delete"), successHandler: { _ in
            update { $0.busy = true }
            session.perform(changes: true, { store in
                Set(try store.removePending(peerId: chatPeerId))
            }, completion: { result in
                update { $0.busy = false }
                guard !context.isFrozen else { return }
                switch result {
                case let .success(removed):
                    applyRemovedIds(removed)
                case let .failure(error):
                    alert(for: context.window, info: regramAdSampleError(error))
                }
            })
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

    func exportSanitizedDataset() {
        guard !stateBox.with({ $0.busy }) else { return }
        update { $0.busy = true }
        session.perform({ store in
            try store.exportSanitizedDataset(trainingOnly: true)
        }, completion: { result in
            update { $0.busy = false }
            guard !context.isFrozen else { return }
            switch result {
            case let .success(export):
                guard export.count > 0 else { return }
                let previewSnippet = export.preview.count > 600 ? String(export.preview.prefix(600)) + "…" : export.preview
                let notice = regramString("AdSamples.ExportSanitizedDatasetNotice").replacingOccurrences(of: "%@", with: String(export.count))
                let info = previewSnippet.isEmpty ? notice : notice + "\n\n" + previewSnippet
                verifyAlert(for: context.window, header: regramString("AdSamples.ExportSanitizedDataset"), information: info, ok: regramString("ReSieve.ExportReviewed"), successHandler: { _ in
                    let panel = NSSavePanel()
                    panel.nameFieldStringValue = "resieve-sanitized-dataset.jsonl"
                    panel.beginSheetModal(for: context.window) { response in
                        guard response == .OK, let url = panel.url, !context.isFrozen else { return }
                        do {
                            try export.data.write(to: url, options: .atomic)
                        } catch {
                            alert(for: context.window, info: regramAdSampleError(error))
                        }
                    }
                })
            case let .failure(error):
                alert(for: context.window, info: regramAdSampleError(error))
            }
        })
    }

    func exemptThisChat() {
        guard let chatPeerId else { return }
        RegramPreferences.shared.update(accountId: accountId) { settings in
            let id = String(chatPeerId)
            var reSieveDisabled = settings["reSieveDisabledPeerIds"].strings
            if !reSieveDisabled.contains(id) {
                reSieveDisabled.append(id)
                settings["reSieveDisabledPeerIds"] = .strings(reSieveDisabled)
            }
            var filterDisabled = settings["messageFilterDisabledPeerIds"].strings
            if !filterDisabled.contains(id) {
                filterDisabled.append(id)
                settings["messageFilterDisabledPeerIds"] = .strings(filterDisabled)
            }
            settings.updateChatPreferences(accountId: accountId, peerId: chatPeerId) { $0.adRecording = false }
        }
        showModalText(for: context.window, text: regramString("Profile.RezaPro.ExemptChat"))
    }

    let scopeOptions: [(value: RGAdCorrectionScope, title: String)] = RGAdCorrectionScope.allCases.map { ($0, regramAdScopeTitle($0)) }

    let host = RegramLoomPageControllerHost()
    let signal = combineLatest(promise.get(), regramPreferenceChanges(accountId: accountId, keys: ["reSieveEnabled", "reSieveDisabledPeerIds", "messageFilterDisabledPeerIds", "chatPreferences"]), appearanceSignal) |> map { state, settings, _ -> (page: RegramLoomDeclarativePage, form: RegramLoomFormState) in
        let page = RegramLoomDeclarativePage()
        if chatPeerId == nil {
            let modelStatus = state.modelReady.map { $0 ? "ReSieve.Ready" : "ReSieve.Unavailable" } ?? "ReSieve.Checking"
            page.section(id: "reSieve_settings", footer: regramString("ReSieve.Notice")) { rows in
                rows.append(page.toggleRow(id: "reSieve.enabled", title: regramString("ReSieve.Enable"), on: settings["reSieveEnabled"].bool, action: {
                    RegramPreferences.shared.update(accountId: accountId) { $0["reSieveEnabled"] = .bool(!$0["reSieveEnabled"].bool) }
                }))
                rows.append(page.valueRow(id: "reSieve.model", title: regramString("ReSieve.Model"), value: regramString(modelStatus)))
            }
        } else if let chatPeerId {
            let recording = settings.reSieveRecordingEnabled(accountId: accountId, peerId: chatPeerId)
            page.section(id: "reSieve_chat", footer: regramString("AdSamples.PerChat.RecordingNotice")) { rows in
                rows.append(page.toggleRow(id: "reSieve.chat.recording", title: regramString("AdSamples.PerChat.Recording"), on: recording, action: {
                    RegramPreferences.shared.update(accountId: accountId) {
                        $0.updateChatPreferences(accountId: accountId, peerId: chatPeerId) {
                            $0.adRecording = $0.adRecording == false ? nil : false
                        }
                    }
                }))
                rows.append(page.actionRow(id: "reSieve.chat.exempt", title: regramString("Profile.RezaPro.ExemptChat"), color: "red", action: exemptThisChat))
            }
        }

        let allSamples = state.samples ?? []
        let pendingSamples = allSamples.filter { $0.reviewedAt == nil }
        let reviewedSamples = allSamples.filter { $0.reviewedAt != nil }
        let visibleSamples = filteredSamples(in: state)
        let samplesHeader = chatPeerId == nil ? regramString("ReSieve.Samples") : regramString("AdSamples.ManageSection")

        var tabs: [RegramLoomTab] = []
        if !allSamples.isEmpty {
            tabs = [
                RegramLoomTab(id: RegramAdSampleFilter.all.rawValue, title: "\(regramString("AdSamples.Filter.All")) (\(allSamples.count))"),
                RegramLoomTab(id: RegramAdSampleFilter.pending.rawValue, title: "\(regramString("ReSieve.Pending")) (\(pendingSamples.count))"),
                RegramLoomTab(id: RegramAdSampleFilter.reviewed.rawValue, title: "\(regramString("ReSieve.Reviewed")) (\(reviewedSamples.count))")
            ]
        }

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
                        rows.append(page.actionRow(id: "reSieve.exportSanitized", title: regramString("AdSamples.ExportSanitizedDataset"), enabled: ready > 0 && !state.busy, action: exportSanitizedDataset))
                        rows.append(page.actionRow(id: "reSieve.exportReviewed", title: regramString("ReSieve.ExportReviewed"), enabled: ready > 0 && !state.busy, action: { export(trainingOnly: true) }))
                        rows.append(page.actionRow(id: "reSieve.export", title: regramString("ReSieve.ExportAll"), enabled: !state.busy, action: { export(trainingOnly: false) }))
                    }
                }
                if state.selecting || !pendingSamples.isEmpty {
                    let selectedVisibleIds = visibleSamples.map(\.id).filter { state.selectedIds.contains($0) }
                    let selectedPendingIds = visibleSamples.filter { $0.reviewedAt == nil && state.selectedIds.contains($0.id) }.map(\.id)
                    let allVisibleSelected = !visibleSamples.isEmpty && selectedVisibleIds.count == visibleSamples.count
                    page.section(id: "reSieve_manage", header: regramString("AdSamples.ManageSection")) { rows in
                        if state.selecting {
                            rows.append(page.actionRow(
                                id: "reSieve.selectAll",
                                title: regramString(allVisibleSelected ? "AdSamples.DeselectAll" : "AdSamples.SelectAll"),
                                enabled: !visibleSamples.isEmpty && !state.busy,
                                action: {
                                    update {
                                        if allVisibleSelected {
                                            $0.selectedIds.subtract(visibleSamples.map(\.id))
                                        } else {
                                            $0.selectedIds.formUnion(visibleSamples.map(\.id))
                                        }
                                    }
                                }
                            ))
                            rows.append(page.selectorRow(
                                id: "reSieve.normalScope",
                                title: regramString("AdSamples.Scope"),
                                current: state.normalScope,
                                options: scopeOptions,
                                enabled: !state.busy,
                                onSelect: { scope in update { $0.normalScope = scope } }
                            ))
                            let normalTitle = regramString("AdSamples.MarkNormalSelected").replacingOccurrences(of: "%@", with: String(selectedVisibleIds.count))
                            rows.append(page.actionRow(
                                id: "reSieve.markNormalSelected",
                                title: normalTitle,
                                enabled: !selectedVisibleIds.isEmpty && !state.busy,
                                action: { markNormal(ids: selectedVisibleIds, scope: state.normalScope) }
                            ))
                            let confirmTitle = regramString("AdSamples.ConfirmSelected").replacingOccurrences(of: "%@", with: String(selectedPendingIds.count))
                            rows.append(page.actionRow(
                                id: "reSieve.confirmSelected",
                                title: confirmTitle,
                                enabled: !selectedPendingIds.isEmpty && !state.busy,
                                action: { confirm(ids: selectedPendingIds) }
                            ))
                            rows.append(page.actionRow(
                                id: "reSieve.deleteSelected",
                                title: "\(regramString("ReSieve.Delete")) (\(selectedVisibleIds.count))",
                                color: "red",
                                enabled: !selectedVisibleIds.isEmpty && !state.busy,
                                action: {
                                    verifyAlert(for: context.window, header: regramString("ReSieve.Delete"), information: regramString("ReSieve.DeleteNotice"), ok: regramString("ReSieve.Delete"), successHandler: { _ in
                                        delete(ids: selectedVisibleIds)
                                    })
                                }
                            ))
                        }
                        if !pendingSamples.isEmpty {
                            let clearKey = chatPeerId == nil ? "AdSamples.DeleteAllPending" : "AdSamples.PerChat.DeleteAllPending"
                            let clearTitle = regramString(clearKey).replacingOccurrences(of: "%@", with: String(pendingSamples.count))
                            rows.append(page.actionRow(id: "reSieve.clearPending", title: clearTitle, color: "red", enabled: !state.busy, action: clearPending))
                        }
                    }
                }
                page.section(id: "reSieve_list", footer: chatPeerId == nil ? "" : notes.joined(separator: "\n")) { rows in
                    if visibleSamples.isEmpty {
                        rows.append(page.emptyRow(id: "reSieve.filterEmpty", title: regramString("AdSamples.Filter.Empty")))
                    } else {
                        for sample in visibleSamples.prefix(state.limit) {
                            let firstLine = sample.input.text.split(whereSeparator: \.isNewline).first.map { String($0.prefix(120)) }
                            let title = firstLine ?? sample.input.buttons.first?.first?.title ?? regramString("ReSieve.Media")
                            var parts: [String] = []
                            if let detection = sample.detection {
                                let outcome: String
                                if detection.hidMessage {
                                    outcome = "ReSieve.HiddenMessage"
                                } else if !detection.removedRanges.isEmpty {
                                    outcome = "ReSieve.TrimmedText"
                                } else {
                                    outcome = "ReSieve.HiddenButtons"
                                }
                                parts.append(regramString(outcome))
                            }
                            parts.append(regramString(sample.reviewedAt == nil ? "ReSieve.Pending" : "ReSieve.Reviewed"))
                            if sample.reviewedAt != nil {
                                parts.append(regramAdScopeTitle(sample.effectiveScope))
                            }
                            if sample.effectiveHitCount > 1 {
                                parts.append("×\(sample.effectiveHitCount)")
                            }
                            var menu: [(id: String, title: String, destructive: Bool, handler: () -> Void)] = []
                            if sample.reviewedAt == nil {
                                menu.append(("confirm", regramString("AdSamples.ConfirmAction"), false, { confirm(ids: [sample.id]) }))
                            }
                            menu.append(("normalChat", "\(regramString("AdSamples.MarkNormalAction")) (\(regramAdScopeTitle(.chat)))", false, { markNormal(ids: [sample.id], scope: .chat) }))
                            menu.append(("normalGlobal", "\(regramString("AdSamples.MarkNormalAction")) (\(regramAdScopeTitle(.global)))", false, { markNormal(ids: [sample.id], scope: .global) }))
                            menu.append(("edit", regramString("ReSieve.Correct"), false, {
                                context.bindings.rootNavigation().push(regramAdSampleEditor(context: context, original: nil, sample: sample))
                            }))
                            menu.append(("delete", regramString("ReSieve.Delete"), true, { delete(ids: [sample.id]) }))
                            rows.append(page.messageRow(
                                id: "sample." + sample.id,
                                title: title,
                                desc: parts.joined(separator: " · "),
                                selecting: state.selecting,
                                selected: state.selectedIds.contains(sample.id),
                                menu: menu,
                                action: {
                                    if stateBox.with({ $0.selecting }) {
                                        update {
                                            if $0.selectedIds.contains(sample.id) {
                                                $0.selectedIds.remove(sample.id)
                                            } else {
                                                $0.selectedIds.insert(sample.id)
                                            }
                                        }
                                    } else {
                                        context.bindings.rootNavigation().push(regramAdSampleEditor(context: context, original: nil, sample: sample))
                                    }
                                }
                            ))
                        }
                        if visibleSamples.count > state.limit {
                            rows.append(page.actionRow(id: "reSieve.more", title: regramString("ReSieve.More"), action: {
                                update { $0.limit += 100 }
                            }))
                        }
                    }
                }
            }
        } else {
            page.section(id: "reSieve_loading", header: samplesHeader) { rows in
                rows.append(page.emptyRow(id: "reSieve.loading", title: regramString("ReSieve.Loading"), loading: true))
            }
        }
        let selectedTabIndex = RegramAdSampleFilter.allCases.firstIndex(of: state.filter) ?? 0
        let doneBar = RegramLoomDoneBar(
            title: state.selecting ? L.navigation.done : L.navigation.edit,
            enabled: !state.busy,
            loading: state.busy,
            hidden: allSamples.isEmpty
        )
        return (page, page.buildState(tabs: tabs, selectedTab: selectedTabIndex, doneBar: doneBar))
    }
    return host.makeController(
        context: context,
        title: regramString(chatPeerId == nil ? "ReSieve.Title" : "AdSamples.PerChat.Records"),
        identifier: chatPeerId == nil ? "regram.reSieve" : "regram.reSieve.chat",
        state: signal,
        onAppear: reload,
        onDisappear: { _ = generation.swap(UUID()) },
        onTab: { tabId in
            if let next = RegramAdSampleFilter(rawValue: tabId) {
                update {
                    $0.filter = next
                    $0.limit = 100
                }
            }
        },
        onDone: {
            update {
                $0.selecting.toggle()
                if !$0.selecting { $0.selectedIds.removeAll() }
            }
        }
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
            if remove { try store.remove(sample) } else { _ = try store.save(sample) }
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
    let scopeOptions: [(value: RGAdCorrectionScope, title: String)] = RGAdCorrectionScope.allCases.map { ($0, regramAdScopeTitle($0)) }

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
        page.section(id: "scope", footer: regramString("AdSamples.ScopeNotice")) { rows in
            rows.append(page.selectorRow(
                id: "reSieve.sample.scope",
                title: regramString("AdSamples.Scope"),
                current: sample.effectiveScope,
                options: scopeOptions,
                enabled: !state.saving,
                onSelect: { next in edit { $0.scope = next } }
            ))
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
