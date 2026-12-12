import AlertsUI
import Cocoa
import InputDataUI
import Postbox
import RegramCore
import RegramServices
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramTheme

public enum RegramServicePurpose: Equatable {
    case translation, transcription

    var credentialPurpose: RegramCredentialPurpose {
        self == .translation ? .translation : .transcription
    }

    var configurationRevisionKey: String {
        self == .translation ? "translationConfigurationRevision" : "transcriptionConfigurationRevision"
    }
}

private struct ServiceDraft: Equatable {
    var fields: [String: String]
    var format: String
    var temperatureTenths: Int64
    var useContext: Bool
    var transcriptionBackend: String
    var models: [String] = []
    var request: String?
    var inputSync: Int = 0
}

private func regramServiceErrorDescription(_ error: Error) -> String {
    if let error = error as? RGSTTConfigurationError { return regramString(error.localizationKey) }
    if let error = error as? RegramKeychainError { return regramString("RG.STT.Error.Keychain") + " (\(error.status))" }
    if let error = error as? RGTranscriptionError {
        let key: String
        switch error {
        case .download: key = "Download"
        case .invalidAudio: key = "InvalidAudio"
        case .fileTooLarge: key = "FileTooLarge"
        case .cancelled: key = "Cancelled"
        case .timeout: key = "Timeout"
        case .invalidResponse: key = "InvalidResponse"
        case .noSpeech: key = "NoSpeech"
        case .configuration, .http, .network: return error.localizedDescription
        }
        return regramString("RG.STT.Error." + key)
    }
    return error.localizedDescription
}

public func RegramServiceController(context: any AccountContextProtocol, purpose: RegramServicePurpose, focusSetting: String? = nil) -> ViewController {
    let accountId = context.peerId.toInt64()
    let settings = RegramPreferences.shared.settings(accountId: accountId)
    let pagePrefix = purpose == .translation ? "llm" : "stt"
    let fieldNames = ["BaseURL": "baseURL", "APIKey": "apiKey", "Endpoint": "endpoint", "Model": "model", "Language": "language", "Prompt": "prompt"]
    func fieldId(_ field: String) -> String { pagePrefix + "." + (fieldNames[field] ?? field) }
    let prefix = purpose == .translation ? "translationLLM" : "stt"
    let suffixes = purpose == .transcription ? ["BaseURL", "Endpoint", "Model", "Language", "Prompt"] : ["BaseURL", "Model", "Prompt"]
    var fields = Dictionary(uniqueKeysWithValues: suffixes.map { ($0, settings[prefix + $0].string) })
    fields["APIKey"] = (try? RegramCredentials.shared.read(purpose: purpose.credentialPurpose)) ?? ""
    let initial = ServiceDraft(fields: fields, format: settings[prefix + "APIFormat"].string, temperatureTenths: settings[prefix + "TemperatureTenths"].integer, useContext: settings["translationLLMUseContext"].bool, transcriptionBackend: settings["transcriptionBackend"].string)
    let stateBox = Atomic(value: initial)
    let promise = ValuePromise(initial, ignoreRepeated: true)
    let request = MetaDisposable()
    var requestGeneration = UUID()
    let credentialQueue = Queue(name: "regram.credentials.save")
    let credentialSaveTimer = MetaDisposable()
    let pendingAPIKey = Atomic<String?>(value: nil)
    var credentialSaveFailed = false

    func flushAPIKey() {
        credentialSaveTimer.set(nil)
        guard let value = pendingAPIKey.swap(nil) else { return }
        credentialQueue.async {
            do {
                try RegramCredentials.shared.write(value, purpose: purpose.credentialPurpose)
                Queue.mainQueue().async { credentialSaveFailed = false }
            } catch {
                Queue.mainQueue().async {
                    if !credentialSaveFailed {
                        alert(for: context.window, header: regramString(purpose == .transcription ? "RG.STTSaveFailed" : "LLMTranslation.Title"), info: purpose == .transcription ? regramServiceErrorDescription(error) : regramString("LLMTranslation.KeySaveFailed"))
                    }
                    credentialSaveFailed = true
                }
            }
        }
    }

    func update(_ transform: (inout ServiceDraft) -> Void, persist: Bool = false) {
        let before = stateBox.with { $0 }
        var next = stateBox.modify { current in var value = current; transform(&value); return value }
        let connectionChanged = before.format != next.format || ["BaseURL", "APIKey"].contains { before.fields[$0] != next.fields[$0] }
        let configurationChanged = before.fields != next.fields || before.format != next.format || before.temperatureTenths != next.temperatureTenths || before.useContext != next.useContext || before.transcriptionBackend != next.transcriptionBackend
        if persist, configurationChanged {
            requestGeneration = UUID()
            request.set(nil)
            next = stateBox.modify { current in
                var copy = current
                copy.request = nil
                if connectionChanged { copy.models = [] }
                return copy
            }
        }
        if persist {
            if before.fields["APIKey"] != next.fields["APIKey"] {
                _ = pendingAPIKey.swap(next.fields["APIKey"] ?? "")
                credentialSaveTimer.set((Signal<Void, NoError>.single(()) |> delay(0.35, queue: Queue.mainQueue())).start(next: {
                    flushAPIKey()
                }))
            }
            RegramPreferences.shared.update(accountId: accountId) { value in
                var changed = false
                for key in suffixes where before.fields[key] != next.fields[key] {
                    value[prefix + key] = .string(next.fields[key] ?? "")
                    changed = true
                }
                if purpose != .transcription {
                    if before.format != next.format { value[prefix + "APIFormat"] = .string(next.format); changed = true }
                    if before.temperatureTenths != next.temperatureTenths { value[prefix + "TemperatureTenths"] = .integer(next.temperatureTenths); changed = true }
                }
                if purpose == .translation, before.useContext != next.useContext { value["translationLLMUseContext"] = .bool(next.useContext); changed = true }
                if purpose == .transcription, before.transcriptionBackend != next.transcriptionBackend { value["transcriptionBackend"] = .string(next.transcriptionBackend); changed = true }
                if changed || before.fields["APIKey"] != next.fields["APIKey"] {
                    value[purpose.configurationRevisionKey] = .integer(value[purpose.configurationRevisionKey].integer &+ 1)
                }
            }
        }
        promise.set(next)
    }

    func configuration(_ draft: ServiceDraft) -> RGLLMTranslationConfiguration {
        RGLLMTranslationConfiguration(format: RGLLMAPIFormat(rawValue: draft.format) ?? .openai, baseURL: draft.fields["BaseURL"] ?? "", endpoint: "", apiKey: draft.fields["APIKey"] ?? "", model: draft.fields["Model"] ?? "", prompt: draft.fields["Prompt"] ?? "", temperature: Double(draft.temperatureTenths) / 10.0)
    }

    func cancel() {
        requestGeneration = UUID()
        request.set(nil)
        update { $0.request = nil }
    }

    func saveCredential(_ draft: ServiceDraft) -> Bool {
        guard credentialSaveFailed else { return true }
        do {
            try RegramCredentials.shared.write(draft.fields["APIKey"] ?? "", purpose: purpose.credentialPurpose)
            credentialSaveFailed = false
            RegramPreferences.shared.update(accountId: accountId) { value in
                value[purpose.configurationRevisionKey] = .integer(value[purpose.configurationRevisionKey].integer &+ 1)
            }
            return true
        } catch {
            alert(for: context.window, header: regramString(purpose == .transcription ? "RG.STTSaveFailed" : "LLMTranslation.Title"), info: purpose == .transcription ? regramServiceErrorDescription(error) : regramString("LLMTranslation.KeySaveFailed"))
            return false
        }
    }

    func test(_ draft: ServiceDraft) {
        guard draft.request == nil, saveCredential(draft) else { return }
        let generation = UUID()
        requestGeneration = generation
        update { $0.request = "test" }
        let signal: Signal<(String, Bool), NoError>
        if purpose == .transcription {
            do {
                let cfg = try RGSTTConfiguration(baseURL: draft.fields["BaseURL"] ?? "", endpoint: draft.fields["Endpoint"] ?? "", model: draft.fields["Model"] ?? "", language: draft.fields["Language"] ?? "", prompt: draft.fields["Prompt"] ?? "", apiKey: draft.fields["APIKey"] ?? "")
                guard let url = Bundle.module.url(forResource: "RGSTTTest", withExtension: "m4a") else { throw RGTranscriptionError.invalidAudio }
                signal = RGOpenAITranscriptionProvider.transcribe(configuration: cfg, audioURL: url)
                    |> map { ($0, true) }
                    |> `catch` { error in .single((regramServiceErrorDescription(error), false)) }
            } catch {
                update { $0.request = nil }
                alert(for: context.window, header: regramString("RG.STTTestFailed"), info: regramServiceErrorDescription(error))
                return
            }
        } else {
            signal = llmTestModel(configuration: configuration(draft))
                |> map { (regramString("LLMTranslation.TestSucceeded"), true) }
                |> `catch` { error in .single((error.message, false)) }
        }
        request.set((signal |> deliverOnMainQueue).start(next: { message, succeeded in
            guard requestGeneration == generation else { return }
            update { $0.request = nil }
            showModalText(for: context.window, text: message, title: regramString(purpose == .transcription ? (succeeded ? "RG.STTTestSucceeded" : "RG.STTTestFailed") : "LLMTranslation.Title"))
        }, completed: {
            if requestGeneration == generation { update { $0.request = nil } }
        }))
    }

    func fetchModels(_ draft: ServiceDraft) {
        guard draft.request == nil, saveCredential(draft) else { return }
        let generation = UUID()
        requestGeneration = generation
        update { $0.request = "models" }
        request.set((llmFetchModels(configuration: configuration(draft)) |> deliverOnMainQueue).start(next: { models in
            guard requestGeneration == generation else { return }
            update {
                $0.request = nil
                $0.models = models
            }
        }, error: { error in
            guard requestGeneration == generation else { return }
            update { $0.request = nil }
            alert(for: context.window, info: error.message)
        }))
    }

    let host = RegramLoomPageControllerHost()
    let signal = combineLatest(promise.get(), appearanceSignal) |> map { draft, _ -> (page: RegramLoomDeclarativePage, form: RegramLoomFormState) in
        let page = RegramLoomDeclarativePage()
        func makeInput(_ key: String, labelKey: String?, placeholder: String = "") -> RegramLoomRow {
            page.inputRow(
                id: fieldId(key),
                text: draft.fields[key] ?? "",
                label: labelKey.map(regramString) ?? "",
                placeholder: placeholder,
                limit: key == "Prompt" ? 16000 : 2048,
                secure: key == "APIKey",
                onChange: { value in update({ $0.fields[key] = value }, persist: true) }
            )
        }

        if purpose == .transcription {
            let backends = ["default", "apple", "openAICompatible"].map { (value: $0, title: regramString("Settings.Transcription.Backend." + $0)) }
            page.section(id: "stt_backend", footer: regramString("Settings.Transcription.ConfigurationNotice")) { rows in
                rows.append(page.selectorRow(id: "stt.provider", title: regramString("Settings.Transcription.Backend"), current: draft.transcriptionBackend, options: backends, onSelect: { backend in
                    update({
                        $0.transcriptionBackend = backend
                        $0.inputSync += 1
                    }, persist: true)
                }))
            }
            if draft.transcriptionBackend == "openAICompatible" || ["baseURL", "endpoint", "apiKey", "model", "language", "prompt", "test"].contains(focusSetting ?? "") {
                page.section(id: "stt_config", header: regramString("Settings.Transcription.Backend.openAICompatible"), footer: regramString("RG.STTSettings.Footer")) { rows in
                    rows.append(makeInput("BaseURL", labelKey: "RG.STTBaseURL", placeholder: RGSTTConfiguration.defaultBaseURL))
                    rows.append(makeInput("Endpoint", labelKey: "RG.STTEndpoint", placeholder: RGSTTConfiguration.defaultEndpoint))
                    rows.append(makeInput("APIKey", labelKey: "RG.STTAPIKey", placeholder: regramString("RG.STTAPIKey.Placeholder")))
                    rows.append(makeInput("Model", labelKey: "RG.STTModel", placeholder: "gpt-4o-mini-transcribe"))
                    rows.append(makeInput("Language", labelKey: "RG.STTLanguage", placeholder: regramString("RG.STTLanguage.Placeholder")))
                }
                page.section(id: "stt_prompt", header: regramString("RG.STTPrompt"), footer: regramString("RG.STTPrompt.Footer")) { rows in
                    rows.append(makeInput("Prompt", labelKey: nil, placeholder: regramString("RG.STTPrompt.Placeholder")))
                }
                page.section(id: "stt_test", footer: regramString("RG.STTTest.Footer")) { rows in
                    rows.append(page.actionRow(id: "stt.test", title: regramString(draft.request == nil ? "RG.STTTest" : "RG.STT.Cancel"), loading: draft.request != nil, enabled: draft.transcriptionBackend == "openAICompatible", action: {
                        let current = stateBox.with { $0 }
                        guard current.transcriptionBackend == "openAICompatible" else { return }
                        if current.request == nil { test(current) } else { cancel() }
                    }))
                }
            }
        } else {
            let format = RGLLMAPIFormat(rawValue: draft.format) ?? .openai
            let formats = RGLLMAPIFormat.allCases.map { (value: $0, title: $0 == .openai ? "OpenAI" : "Anthropic") }
            page.section(id: "llm_connection", header: regramString("Diagnostics.Connection.Title"), footer: regramString("LLMTranslation.ConnectionNotice")) { rows in
                rows.append(page.selectorRow(id: "llm.format", title: regramString("LLMTranslation.Format"), current: format, options: formats, onSelect: { next in
                    cancel()
                    update({
                        $0.format = next.rawValue
                        $0.models = []
                    }, persist: true)
                }))
                rows.append(makeInput("BaseURL", labelKey: "LLMTranslation.BaseURL", placeholder: format.defaultBaseURL))
                rows.append(makeInput("APIKey", labelKey: "LLMTranslation.APIKey", placeholder: "sk-..."))
            }
            let fetchingModels = draft.request == "models"
            let testingModel = draft.request == "test"
            page.section(id: "llm_model", header: regramString("LLMTranslation.Model")) { rows in
                rows.append(makeInput("Model", labelKey: "LLMTranslation.Model", placeholder: format == .openai ? "gpt-4o-mini" : "claude-haiku-4-5"))
                if !draft.models.isEmpty {
                    var choices = draft.models
                    let current = draft.fields["Model"] ?? ""
                    if !choices.contains(current) { choices.insert(current, at: 0) }
                    let modelOptions = choices.map { (value: $0, title: $0.isEmpty ? regramString("LLMTranslation.SelectModel") : $0) }
                    rows.append(page.selectorRow(id: "llm.selectModel", title: regramString("LLMTranslation.SelectModel"), current: current, options: modelOptions, onSelect: { model in
                        update({
                            $0.fields["Model"] = model
                            $0.inputSync += 1
                        }, persist: true)
                    }))
                }
                rows.append(page.actionRow(id: "llm.fetchModels", title: regramString(fetchingModels ? "Common.Cancel" : "LLMTranslation.FetchModels"), loading: fetchingModels, enabled: draft.request == nil || fetchingModels, action: {
                    let current = stateBox.with { $0 }
                    if current.request == "models" { cancel() } else { fetchModels(current) }
                }))
                rows.append(page.actionRow(id: "llm.testModel", title: regramString(testingModel ? "Common.Cancel" : "LLMTranslation.TestModel"), loading: testingModel, enabled: testingModel || (draft.request == nil && !(draft.fields["Model"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty), action: {
                    let current = stateBox.with { $0 }
                    if current.request == "test" { cancel() } else { test(current) }
                }))
            }
            let tempNormalized = Double(max(0, min(10, draft.temperatureTenths))) / 10.0
            page.section(id: "llm_prompt", header: regramString("LLMTranslation.Prompt"), footer: regramString("LLMTranslation.PromptNotice")) { rows in
                rows.append(makeInput("Prompt", labelKey: nil, placeholder: "Translate to @toLang: @text"))
                rows.append(page.toggleRow(id: "llm.useContext", title: regramString("LLMTranslation.UseContext"), on: draft.useContext, action: {
                    update({ $0.useContext.toggle() }, persist: true)
                }))
                rows.append(page.sliderRow(id: "llm.temperature", title: regramString("LLMTranslation.Temperature"), value: tempNormalized, markers: ["0.0", "1.0"], displayValue: String(format: "%.1f", tempNormalized), onChange: { value in
                    let tenths = Int64((max(0.0, min(1.0, value)) * 10.0).rounded())
                    update({ $0.temperatureTenths = max(0, min(10, tenths)) }, persist: true)
                }))
            }
        }
        return (page, page.buildState(focusItem: focusSetting, inputSync: draft.inputSync))
    }

    let title = purpose == .translation ? "LLMTranslation.Title" : "Settings.Category.transcription"
    return host.makeController(
        context: context,
        title: regramString(title),
        identifier: "regram." + pagePrefix,
        state: signal,
        onDisappear: {
            flushAPIKey()
            cancel()
        },
        onDeinit: {
            flushAPIKey()
            credentialSaveTimer.dispose()
            request.dispose()
        }
    )
}
