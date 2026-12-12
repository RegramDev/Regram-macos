import ChatHistoryModel
import Cocoa
import Foundation
import InputDataUI
import Postbox
import RegramCore
import RegramSignals
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

private struct AuthorMessagesState: Equatable {
    var authorTitle = ""
    var author: PeerEquatable?
    var query = ""
    var groupTitle = ""
    var rows: [RegramSearchMessageRow] = []
    var loading = true
    var available = true
    var failed = false
    var paused = false
    var hasMore = true
}

private final class AuthorMessagesSearch {
    let context: any AccountContextProtocol
    let chatPeerId: PeerId
    let authorPeerId: PeerId
    let threadId: Int64?
    let state = ValuePromise(AuthorMessagesState(), ignoreRepeated: true)
    private let subscriptions = DisposableSet()
    private let request = MetaDisposable()
    private var generation = 0
    private var visible = false
    private var paused = false
    private var loading = false
    private var failed = false
    private var peersResolved = false
    private var allowed = false
    private var authorTitle = ""
    private var author: Peer?
    private var group: Peer?
    private var query = ""
    private var inputQuery = ""
    private var cursor: SearchMessagesState?
    private var messages: [MessageId: Message] = [:]
    private var loaded = false
    private var hasMore = true
    private var visibleLimit = RegramMessageSearchPolicy.displayPageSize

    init(context: any AccountContextProtocol, chatPeerId: PeerId, authorPeerId: PeerId, threadId: Int64?) {
        self.context = context
        self.chatPeerId = chatPeerId
        self.authorPeerId = authorPeerId
        self.threadId = threadId
        subscriptions.add((combineLatest(context.account.postbox.peerView(id: chatPeerId), context.account.postbox.peerView(id: authorPeerId)) |> deliverOnMainQueue).start(next: { [weak self] groupView, authorView in
            guard let self else { return }
            self.peersResolved = true
            self.group = peerViewMainPeer(groupView)
            let author = peerViewMainPeer(authorView)
            self.author = author
            self.authorTitle = author?.displayTitle ?? ""
            self.allowed = self.group.map(regramSearchIsGroup) == true && author?.id == authorPeerId
            if !self.allowed { self.cancelRequest() }
            self.publish()
            self.schedule()
        }))
        subscriptions.add((regramMessageFilterChanges(accountId: context.peerId.toInt64()) |> deliverOnMainQueue).start(next: { [weak self] in
            self?.publish()
            self?.schedule()
        }))
        subscriptions.add((regramRemarkChanges(accountId: context.peerId.toInt64()) |> deliverOnMainQueue).start(next: { [weak self] in self?.publish() }))
    }

    private func filteredMessages() -> [Message] {
        guard allowed else { return [] }
        return regramVisibleMessages(Array(messages.values), accountId: context.peerId.toInt64()).sorted { regramSearchMessageOrder($0) > regramSearchMessageOrder($1) }
    }

    private func publish() {
        let accountId = context.peerId.toInt64()
        let formatter = regramSearchDateFormatter()
        var value = AuthorMessagesState()
        value.authorTitle = authorTitle
        value.author = author.map { PeerEquatable(peer: $0) }
        value.query = inputQuery
        value.groupTitle = regramSearchGroupTitle(group, peerId: chatPeerId, accountId: accountId)
        value.available = !peersResolved || allowed
        value.loading = loading || (!peersResolved && visible)
        value.failed = failed
        value.paused = paused
        let filtered = filteredMessages()
        value.rows = filtered.prefix(visibleLimit).map { regramSearchMessageRow($0, group: group, groupPeerId: chatPeerId, accountId: accountId, dateFormatter: formatter, threadId: threadId) }
        value.hasMore = hasMore || filtered.count > visibleLimit
        state.set(value)
    }

    func resume() {
        visible = true
        publish()
        schedule()
    }

    private func cancelRequest() {
        generation &+= 1
        request.set(nil)
        loading = false
    }

    func pause() {
        visible = false
        cancelRequest()
        publish()
    }

    func primaryAction() {
        if loading {
            paused = true
            cancelRequest()
            publish()
        } else if paused || failed {
            paused = false
            failed = false
            schedule(force: true)
        } else {
            reset(debounce: false)
        }
    }

    func updateQuery(_ value: String) {
        guard inputQuery != value else { return }
        inputQuery = value
        let query = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query != self.query else { publish(); return }
        self.query = query
        reset(debounce: !query.isEmpty)
    }

    private func reset(debounce: Bool) {
        cancelRequest()
        cursor = nil
        messages.removeAll()
        loaded = false
        hasMore = true
        failed = false
        paused = false
        visibleLimit = RegramMessageSearchPolicy.displayPageSize
        publish()
        load(debounce: debounce)
    }

    func loadMore() {
        guard visible, allowed, !loading, !paused, !failed, hasMore || filteredMessages().count > visibleLimit else { return }
        visibleLimit += RegramMessageSearchPolicy.displayPageSize
        publish()
        schedule()
    }

    private func schedule(force: Bool = false) {
        guard visible, allowed, !loading, !paused, !failed, hasMore else { return }
        guard force || !loaded || filteredMessages().count < visibleLimit else { return }
        load(debounce: false)
    }

    private func load(debounce: Bool) {
        guard visible, allowed, !loading, !paused, !failed, hasMore else { return }
        loading = true
        publish()
        let token = generation
        let oldCursor = cursor
        let location = SearchMessagesLocation.peer(peerId: chatPeerId, fromId: authorPeerId, tags: nil, reactions: nil, threadId: threadId, minDate: nil, maxDate: nil)
        let signal = Signal<String, NoError>.single(query)
            |> delay(debounce ? 0.3 : 0.0, queue: .mainQueue())
            |> mapToSignal { [context] query in context.engine.messages.searchMessages(location: location, query: query, state: oldCursor, limit: 50) }
            |> map { result, cursor -> (SearchMessagesResult, SearchMessagesState)? in (result, cursor) }
            |> take(1)
            |> timeout(25, queue: .mainQueue(), alternate: .single(nil))
            |> deliverOnMainQueue
        request.set(signal.start(next: { [weak self] response in
            guard let self, self.visible, self.generation == token else { return }
            self.loading = false
            guard let (result, nextCursor) = response, !result.rgRequestFailed, result.completed || nextCursor != oldCursor else {
                self.failed = true
                self.publish()
                return
            }
            self.cursor = nextCursor
            self.loaded = true
            self.hasMore = !result.completed
            for message in result.messages where message.author?.id == self.authorPeerId {
                self.messages[message.id] = message
            }
            self.publish()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == token else { return }
                self.schedule()
            }
        }))
    }

    func dispose() {
        cancelRequest()
        subscriptions.dispose()
    }

    deinit {
        request.dispose()
        subscriptions.dispose()
    }
}

public func RegramAuthorMessagesController(context: any AccountContextProtocol, chatPeerId: PeerId, authorPeerId: PeerId, threadId: Int64? = nil, focusSetting: String? = nil) -> ViewController {
    let search = AuthorMessagesSearch(context: context, chatPeerId: chatPeerId, authorPeerId: authorPeerId, threadId: threadId)
    let host = RegramLoomPageControllerHost()
    let signal = combineLatest(search.state.get(), appearanceSignal) |> map { state, _ -> (page: RegramLoomDeclarativePage, form: RegramLoomFormState) in
        let page = RegramLoomDeclarativePage()
        if let author = state.author?.peer {
            page.section(id: "author", footer: regramString("AuthorMessages.Scope")) { rows in
                rows.append(page.linkRow(id: "authorMessages.author", title: author.displayTitle, desc: state.groupTitle, action: {
                    RegramUIHooks.shared.openPeerInfo(context, authorPeerId)
                }))
            }
        } else {
            page.section(id: "scope", footer: regramString("AuthorMessages.Scope")) { _ in }
        }
        if state.rows.isEmpty {
            let key = !state.available ? "AuthorMessages.Unavailable" : state.loading ? "AuthorMessages.Loading" : state.failed ? "AuthorMessages.LoadFailed" : state.paused ? "AuthorMessages.Paused" : state.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "AuthorMessages.Empty" : "AuthorMessages.NoResults"
            let showAction = state.available && !state.loading && (state.failed || state.paused)
            let buttonTitle = showAction ? regramString(state.failed ? "AuthorMessages.Retry" : "CommonGroups.Continue") : ""
            page.section(id: "empty") { rows in
                rows.append(page.emptyRow(id: "authorMessages.empty", title: regramString(key), buttonTitle: buttonTitle, loading: state.available && state.loading, action: showAction ? search.primaryAction : nil))
            }
        } else {
            let statusFooter = state.failed || state.paused ? regramString(state.failed ? "AuthorMessages.LoadFailed" : "AuthorMessages.Paused") : ""
            page.section(id: "messages", header: String(format: regramString("AuthorMessages.Loaded"), state.rows.count), footer: statusFooter) { rows in
                rows.append(contentsOf: regramSearchMessageRows(state.rows, page: page, context: context, author: state.author?.peer, query: state.query))
            }
        }
        if state.available && (!state.rows.isEmpty || state.loading || (!state.failed && !state.paused)) {
            let key = state.loading ? "CommonGroups.Cancel" : state.paused ? "CommonGroups.Continue" : state.failed ? "AuthorMessages.Retry" : "CommonGroups.Refresh"
            let showMore = state.hasMore && !state.loading && !state.paused && !state.failed && !state.rows.isEmpty
            let allLoadedFooter = !showMore && !state.hasMore && !state.loading && !state.rows.isEmpty ? regramString("CommonGroups.AllLoaded") : ""
            page.section(id: "controls", footer: allLoadedFooter) { rows in
                rows.append(page.actionRow(id: "authorMessages.primary", title: regramString(key), loading: state.loading && !state.rows.isEmpty, action: search.primaryAction))
                if showMore {
                    rows.append(page.actionRow(id: "authorMessages.more", title: regramString("CommonGroups.LoadMore"), action: search.loadMore))
                }
            }
        }
        return (page, page.buildState(showSearch: true, searchPlaceholder: regramString("Settings.Search.Placeholder"), focusItem: focusSetting))
    }
    return host.makeController(
        context: context,
        title: regramString("AuthorMessages.PageTitle"),
        identifier: "regram.authorMessages",
        state: signal,
        onAppear: { search.resume() },
        onDisappear: { search.pause() },
        onSearch: { search.updateQuery($0) },
        onDeinit: { search.dispose() }
    )
}
