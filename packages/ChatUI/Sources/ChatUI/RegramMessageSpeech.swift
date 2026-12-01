import Cocoa
import Postbox

final class RegramMessageSpeech {
    static let shared = RegramMessageSpeech()
    private let synthesizer = NSSpeechSynthesizer()
    private var messageId: MessageId?
    private var accountId: Int64?
    private var observer: NSObjectProtocol?

    private init() {
        observer = NotificationCenter.default.addObserver(forName: Notification.Name("regram.accountRemoved"), object: nil, queue: .main) { [weak self] notification in
            guard let id = notification.object as? Int64 else { return }
            self?.stop(accountId: id)
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    func stop(accountId: Int64) {
        guard self.accountId == accountId else { return }
        synthesizer.stopSpeaking()
        self.messageId = nil
        self.accountId = nil
    }

    func isSpeaking(accountId: Int64, messageId: MessageId) -> Bool {
        self.accountId == accountId && self.messageId == messageId && synthesizer.isSpeaking
    }

    func toggle(text: String, accountId: Int64, messageId: MessageId) {
        let stop = isSpeaking(accountId: accountId, messageId: messageId)
        synthesizer.stopSpeaking()
        self.messageId = nil
        self.accountId = nil
        guard !stop else { return }
        if synthesizer.startSpeaking(text) {
            self.messageId = messageId
            self.accountId = accountId
        }
    }
}
