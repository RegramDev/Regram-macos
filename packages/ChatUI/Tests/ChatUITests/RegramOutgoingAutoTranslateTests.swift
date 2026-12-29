import XCTest
import Postbox
import TelegramCore
import RezaCore
@testable import ChatUI

final class RegramOutgoingAutoTranslateTests: XCTestCase {
    private let accountId: Int64 = 100
    private let userPeerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(42))
    private let otherPeerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(43))
    private let secretPeerId = PeerId(namespace: Namespaces.Peer.SecretChat, id: ._internalFromInt64Value(7))

    private func configuredSettings(peerId: PeerId, language: String?, enabled: Bool) -> RegramAccountSettings {
        var settings = RegramAccountSettings()
        let key = RegramPeerPreferenceKey.outgoingTranslation(accountId: accountId, peerId: peerId.toInt64())
        if let language {
            settings["outgoingLanguageTranslation"] = .dictionary([key: language])
        }
        if enabled {
            settings["outgoingAutoTranslateOnEnter"] = .dictionary([key: "on"])
        }
        return settings
    }

    func testAutoTranslateOnEnterRequiresEnabledToggleTargetLanguageAndEnterTrigger() {
        let enabled = configuredSettings(peerId: userPeerId, language: "ja", enabled: true)
        XCTAssertEqual(
            regramShouldAutoTranslateOnEnter(
                triggeredByEnter: true,
                settings: enabled,
                accountId: accountId,
                peerId: userPeerId,
                state: .normal,
                hasEditState: false,
                abilityToSend: true,
                hasRichDraft: false,
                hasCustomChatContents: false,
                hasSuggestPost: false,
                hasAppliedAIEditorDraft: false,
                inputText: "Hello world"
            ),
            "ja"
        )

        XCTAssertNil(
            regramShouldAutoTranslateOnEnter(
                triggeredByEnter: false,
                settings: enabled,
                accountId: accountId,
                peerId: userPeerId,
                state: .normal,
                hasEditState: false,
                abilityToSend: true,
                hasRichDraft: false,
                hasCustomChatContents: false,
                hasSuggestPost: false,
                hasAppliedAIEditorDraft: false,
                inputText: "Hello world"
            )
        )

        XCTAssertNil(
            regramShouldAutoTranslateOnEnter(
                triggeredByEnter: true,
                settings: enabled,
                accountId: accountId,
                peerId: otherPeerId,
                state: .normal,
                hasEditState: false,
                abilityToSend: true,
                hasRichDraft: false,
                hasCustomChatContents: false,
                hasSuggestPost: false,
                hasAppliedAIEditorDraft: false,
                inputText: "Hello world"
            )
        )

        let disabled = configuredSettings(peerId: userPeerId, language: "ja", enabled: false)
        XCTAssertNil(
            regramShouldAutoTranslateOnEnter(
                triggeredByEnter: true,
                settings: disabled,
                accountId: accountId,
                peerId: userPeerId,
                state: .normal,
                hasEditState: false,
                abilityToSend: true,
                hasRichDraft: false,
                hasCustomChatContents: false,
                hasSuggestPost: false,
                hasAppliedAIEditorDraft: false,
                inputText: "Hello world"
            )
        )

        let missingLanguage = configuredSettings(peerId: userPeerId, language: nil, enabled: true)
        XCTAssertNil(
            regramShouldAutoTranslateOnEnter(
                triggeredByEnter: true,
                settings: missingLanguage,
                accountId: accountId,
                peerId: userPeerId,
                state: .normal,
                hasEditState: false,
                abilityToSend: true,
                hasRichDraft: false,
                hasCustomChatContents: false,
                hasSuggestPost: false,
                hasAppliedAIEditorDraft: false,
                inputText: "Hello world"
            )
        )
    }

    func testAutoTranslateOnEnterSkipsEditingCommandsEmptySecretAndSpecialDrafts() {
        let enabled = configuredSettings(peerId: userPeerId, language: "en", enabled: true)
        let secretEnabled = configuredSettings(peerId: secretPeerId, language: "en", enabled: true)

        XCTAssertNil(regramShouldAutoTranslateOnEnter(triggeredByEnter: true, settings: enabled, accountId: accountId, peerId: userPeerId, state: .editing, hasEditState: false, abilityToSend: true, hasRichDraft: false, hasCustomChatContents: false, hasSuggestPost: false, hasAppliedAIEditorDraft: false, inputText: "edit text"))
        XCTAssertNil(regramShouldAutoTranslateOnEnter(triggeredByEnter: true, settings: enabled, accountId: accountId, peerId: userPeerId, state: .normal, hasEditState: true, abilityToSend: true, hasRichDraft: false, hasCustomChatContents: false, hasSuggestPost: false, hasAppliedAIEditorDraft: false, inputText: "edit text"))
        XCTAssertNil(regramShouldAutoTranslateOnEnter(triggeredByEnter: true, settings: enabled, accountId: accountId, peerId: userPeerId, state: .normal, hasEditState: false, abilityToSend: false, hasRichDraft: false, hasCustomChatContents: false, hasSuggestPost: false, hasAppliedAIEditorDraft: false, inputText: "hello"))
        XCTAssertNil(regramShouldAutoTranslateOnEnter(triggeredByEnter: true, settings: enabled, accountId: accountId, peerId: userPeerId, state: .normal, hasEditState: false, abilityToSend: true, hasRichDraft: true, hasCustomChatContents: false, hasSuggestPost: false, hasAppliedAIEditorDraft: false, inputText: "hello"))
        XCTAssertNil(regramShouldAutoTranslateOnEnter(triggeredByEnter: true, settings: enabled, accountId: accountId, peerId: userPeerId, state: .normal, hasEditState: false, abilityToSend: true, hasRichDraft: false, hasCustomChatContents: true, hasSuggestPost: false, hasAppliedAIEditorDraft: false, inputText: "hello"))
        XCTAssertNil(regramShouldAutoTranslateOnEnter(triggeredByEnter: true, settings: enabled, accountId: accountId, peerId: userPeerId, state: .normal, hasEditState: false, abilityToSend: true, hasRichDraft: false, hasCustomChatContents: false, hasSuggestPost: true, hasAppliedAIEditorDraft: false, inputText: "hello"))
        XCTAssertNil(regramShouldAutoTranslateOnEnter(triggeredByEnter: true, settings: enabled, accountId: accountId, peerId: userPeerId, state: .normal, hasEditState: false, abilityToSend: true, hasRichDraft: false, hasCustomChatContents: false, hasSuggestPost: false, hasAppliedAIEditorDraft: true, inputText: "hello"))
        XCTAssertNil(regramShouldAutoTranslateOnEnter(triggeredByEnter: true, settings: enabled, accountId: accountId, peerId: userPeerId, state: .normal, hasEditState: false, abilityToSend: true, hasRichDraft: false, hasCustomChatContents: false, hasSuggestPost: false, hasAppliedAIEditorDraft: false, inputText: "   \n  "))
        XCTAssertNil(regramShouldAutoTranslateOnEnter(triggeredByEnter: true, settings: enabled, accountId: accountId, peerId: userPeerId, state: .normal, hasEditState: false, abilityToSend: true, hasRichDraft: false, hasCustomChatContents: false, hasSuggestPost: false, hasAppliedAIEditorDraft: false, inputText: "/start"))
        XCTAssertNil(regramShouldAutoTranslateOnEnter(triggeredByEnter: true, settings: secretEnabled, accountId: accountId, peerId: secretPeerId, state: .normal, hasEditState: false, abilityToSend: true, hasRichDraft: false, hasCustomChatContents: false, hasSuggestPost: false, hasAppliedAIEditorDraft: false, inputText: "secret text"))
    }
}
