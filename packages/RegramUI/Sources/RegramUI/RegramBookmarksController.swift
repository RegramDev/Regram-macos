import AlertsUI
import ChatHistoryModel
import Cocoa
import InputDataUI
import Localization
import LoomCore
import Postbox
import RegramCore
import RegramSignals
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

private enum BookmarkAvailability: Equatable {
    case cached
    case notCached
    case loading
    case failed
    case unavailable

    var key: String {
        switch self {
        case .cached: return "cached"
        case .notCached: return "notCached"
        case .loading: return "loading"
        case .failed: return "failed"
        case .unavailable: return "unavailable"
        }
    }
}

private struct BookmarkRow: Equatable {
    let bookmark: RGMessageBookmark
    let title: String
    let preview: String?
    let peer: PeerEquatable?
    let date: String
}

private struct BookmarkSnapshot {
    let bookmark: RGMessageBookmark
    let message: Message?
    let peer: Peer?
}

private struct BookmarkRequest: Equatable {
    var tag: String?
    var limit = 100
    var revision = 0
    var query = ""
}

private struct BookmarkState: Equatable {
    var rows: [BookmarkRow] = []
    var tags: [String] = []
    var tag: String?
    var total = 0
    var loading = true
    var selecting = false
    var selected = Set<RGBookmarkMessageId>()
    var availability: [RGBookmarkMessageId: BookmarkAvailability] = [:]
    var query = ""
    var searchClearRevision = 0
}

public func RegramBookmarksController(context: any AccountContextProtocol) -> ViewController {
    let accountId = context.peerId.toInt64()
    let disposables = DisposableSet()
    var fetches: [RGBookmarkMessageId: MetaDisposable] = [:]
    let initial = BookmarkState()
    let state = ValuePromise(initial, ignoreRepeated: true)
    let stateValue = Atomic(value: initial)
    let updateState: ((BookmarkState) -> BookmarkState) -> Void = { change in state.set(stateValue.modify(change)) }
    let request = ValuePromise(BookmarkRequest(), ignoreRepeated: true)
    let requestValue = Atomic(value: BookmarkRequest())
    let updateRequest: ((BookmarkRequest) -> BookmarkRequest) -> Void = { change in request.set(requestValue.modify(change)) }
    let visible = ValuePromise(false, ignoreRepeated: true)
    let visibleValue = Atomic(value: false)
    let loadingQueue = Queue(name: "regram.bookmarks.loading", qos: .userInitiated)
    let changes: Signal<Void, NoError> = Signal { subscriber in
        let token = NotificationCenter.default.addObserver(forName: RGMessageBookmarks.didChange, object: nil, queue: nil) { notification in
            if notification.object as? Int64 == accountId { subscriber.putNext(()) }
        }
        subscriber.putNext(())
        return ActionDisposable { NotificationCenter.default.removeObserver(token) }
    }
    disposables.add((combineLatest(changes, request.get(), regramRemarkChanges(accountId: accountId), visible.get()) |> deliverOn(loadingQueue) |> mapToSignal { _, request, _, isVisible -> Signal<([BookmarkRow], [String], Int, BookmarkRequest), NoError> in
        guard isVisible, visibleValue.with({ $0 }), requestValue.with({ $0 == request }) else { return .complete() }
        let all = RGMessageBookmarks.shared.bookmarks(accountId: accountId)
        let filtered = all.filter { bookmark in
            guard let tag = request.tag else { return true }
            return tag.isEmpty ? bookmark.tags.isEmpty : bookmark.tags.contains { $0.compare(tag, options: [.caseInsensitive, .widthInsensitive]) == .orderedSame }
        }
        let query = request.query.trimmingCharacters(in: .whitespacesAndNewlines)
        let bookmarks = query.isEmpty ? Array(filtered.prefix(request.limit)) : filtered
        let tags = RGMessageBookmarks.shared.tags(accountId: accountId)
        return context.account.postbox.transaction { transaction -> [BookmarkSnapshot] in
            guard visibleValue.with({ $0 }), requestValue.with({ $0 == request }) else { return [] }
            var snapshots: [BookmarkSnapshot] = []
            snapshots.reserveCapacity(bookmarks.count)
            for (index, bookmark) in bookmarks.enumerated() {
                if index % 64 == 0, !visibleValue.with({ $0 }) || !requestValue.with({ $0 == request }) { return [] }
                let id = MessageId(peerId: PeerId(bookmark.messageId.peerId), namespace: bookmark.messageId.namespace, id: bookmark.messageId.id)
                snapshots.append(BookmarkSnapshot(bookmark: bookmark, message: transaction.getMessage(id), peer: transaction.getPeer(id.peerId)))
            }
            return snapshots
        } |> deliverOn(loadingQueue) |> map { snapshots -> ([BookmarkRow], [String], Int, BookmarkRequest) in
            guard visibleValue.with({ $0 }), requestValue.with({ $0 == request }) else { return ([], tags, 0, request) }
            let dateFormatter = regramSearchDateFormatter()
            let rows = snapshots.map { snapshot -> BookmarkRow in
                let bookmark = snapshot.bookmark
                let id = MessageId(peerId: PeerId(bookmark.messageId.peerId), namespace: bookmark.messageId.namespace, id: bookmark.messageId.id)
                let message = snapshot.message
                let peer = snapshot.peer
                let title = RGGroupRemarks.shared.name(accountId: accountId, peerId: bookmark.messageId.peerId) ?? peer?.displayTitle ?? regramString("bookmarks.unknownChat")
                let preview = message.map { message -> String in
                    let body = regramSearchMessageRow(message, group: peer, groupPeerId: id.peerId, accountId: accountId, dateFormatter: dateFormatter).preview
                    if let peer, regramSearchIsGroup(peer), let author = message.author, author.id != id.peerId {
                        return author.displayTitle + ": " + body
                    }
                    return body
                }
                return BookmarkRow(bookmark: bookmark, title: title, preview: preview, peer: peer.map { PeerEquatable(peer: $0) }, date: dateFormatter.string(from: Date(timeIntervalSince1970: message.map { TimeInterval($0.timestamp) } ?? bookmark.addedAt)))
            }
            let matches = rows.filter { row in
                query.isEmpty || ([row.title, row.preview ?? ""] + row.bookmark.tags).contains { $0.range(of: query, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]) != nil }
            }
            return (Array(matches.prefix(request.limit)), tags, query.isEmpty ? filtered.count : matches.count, request)
        }
    } |> deliverOnMainQueue).start(next: { rows, tags, total, request in
        guard visibleValue.with({ $0 }), requestValue.with({ $0 == request }) else { return }
        updateState { current in
            var copy = current
            copy.rows = rows
            copy.tags = tags
            copy.total = total
            copy.tag = request.tag
            copy.query = request.query
            copy.loading = false
            copy.selected.formIntersection(Set(rows.map { $0.bookmark.messageId }))
            return copy
        }
    }))

    let reload: () -> Void = { updateRequest { current in var copy = current; copy.revision &+= 1; return copy } }
    enum FetchError: Error, Equatable { case inaccessible; case failed }
    let fetch: (BookmarkRow, Bool) -> Void = { row, openAfter in
        let id = row.bookmark.messageId
        guard visibleValue.with({ $0 }), !context.isFrozen, fetches[id] == nil else { return }
        let messageId = MessageId(peerId: PeerId(id.peerId), namespace: id.namespace, id: id.id)
        updateState { current in var copy = current; copy.availability[id] = .loading; return copy }
        let pending = MetaDisposable()
        fetches[id] = pending
        let canFetchFromCloud = regramBookmarkCanFetchFromCloud(messageId)
        let signal = context.engine.messages.getMessagesLoadIfNecessary([messageId], strategy: canFetchFromCloud ? .cloud(skipLocal: false) : .local)
            |> mapError { _ in FetchError.inaccessible }
            |> filter { if case .result = $0 { return true }; return false }
            |> take(1)
            |> timeout(15, queue: .mainQueue(), alternate: .fail(.failed))
            |> deliverOnMainQueue
        pending.set(signal.start(next: { result in
            guard visibleValue.with({ $0 }), !context.isFrozen, fetches[id] === pending else { return }
            fetches.removeValue(forKey: id)
            guard RGMessageBookmarks.shared.bookmark(accountId: accountId, messageId: id) != nil else { return }
            if case let .result(messages) = result {
                let loaded = messages.contains { $0.id == messageId }
                updateState { current in var copy = current; copy.availability[id] = loaded ? .cached : canFetchFromCloud ? .failed : .unavailable; return copy }
                reload()
                if loaded, openAfter { RegramUIHooks.shared.openMessage(context, messageId, row.bookmark.threadId) }
            }
        }, error: { error in
            guard visibleValue.with({ $0 }), fetches[id] === pending else { return }
            fetches.removeValue(forKey: id)
            updateState { current in var copy = current; copy.availability[id] = error == .inaccessible ? .unavailable : .failed; return copy }
        }))
    }

    func setTag(_ tag: String?) {
        guard requestValue.with({ $0.tag }) != tag else { return }
        updateState { current in var copy = current; copy.selected.removeAll(); copy.loading = true; return copy }
        updateRequest { current in var copy = current; copy.tag = tag; copy.limit = 100; return copy }
    }
    func setQuery(_ query: String) {
        guard requestValue.with({ $0.query }) != query else { return }
        updateState { current in var copy = current; copy.query = query; copy.selected.removeAll(); copy.loading = true; return copy }
        updateRequest { current in var copy = current; copy.query = query; copy.limit = 100; return copy }
    }
    func resetFilters() {
        updateState { current in
            var copy = current
            copy.query = ""
            copy.tag = nil
            copy.selected.removeAll()
            copy.loading = true
            copy.searchClearRevision += 1
            return copy
        }
        updateRequest { current in var copy = current; copy.query = ""; copy.tag = nil; copy.limit = 100; return copy }
    }
    func toggleSelecting() {
        updateState { current in var copy = current; copy.selecting.toggle(); copy.selected.removeAll(); return copy }
    }
    func toggleItem(_ id: RGBookmarkMessageId) {
        updateState { current in
            var copy = current
            if !copy.selected.insert(id).inserted { copy.selected.remove(id) }
            return copy
        }
    }
    func selectAll() {
        updateState { current in
            var copy = current
            let allVisible = Set(copy.rows.map { $0.bookmark.messageId })
            copy.selected = copy.selected == allVisible ? [] : allVisible
            return copy
        }
    }
    func openRow(_ row: BookmarkRow) {
        guard visibleValue.with({ $0 }), !context.isFrozen else { return }
        if row.preview != nil {
            let id = row.bookmark.messageId
            RegramUIHooks.shared.openMessage(context, MessageId(peerId: PeerId(id.peerId), namespace: id.namespace, id: id.id), row.bookmark.threadId)
        } else {
            fetch(row, true)
        }
    }
    func removeItems(_ ids: Set<RGBookmarkMessageId>) {
        guard !ids.isEmpty else { return }
        verifyAlert(for: context.window, header: regramString("bookmarks.removeSelected"), information: String(format: regramString("bookmarks.removeConfirm"), ids.count), successHandler: { _ in
            RGMessageBookmarks.shared.remove(accountId: accountId, messageIds: ids)
        })
    }

    let host = RegramLoomPageControllerHost()
    let signal = combineLatest(state.get(), appearanceSignal) |> map { state, _ -> (page: RegramLoomDeclarativePage, form: RegramLoomFormState) in
        let page = RegramLoomDeclarativePage()
        let language = appCurrentLanguage.primaryLanguage.languageCode
        let trimmedQuery = state.query.trimmingCharacters(in: .whitespacesAndNewlines)
        let filterOptions: [(value: String?, title: String)] = [(nil, regramString("bookmarks.all")), ("", regramString("bookmarks.untagged"))] + state.tags.map { (Optional($0), $0) }
        page.section(id: "filter") { rows in
            rows.append(page.selectorRow(id: "bookmarks_filter", title: regramString("bookmarks.filter"), current: state.tag, options: filterOptions, onSelect: setTag))
        }
        if state.selecting {
            page.section(id: "selection", header: L.message.actionsPanelSelectedCount(state.selected.count)) { rows in
                rows.append(page.checkRow(id: "bookmarks_select_all", title: regramString("bookmarks.selectVisible"), on: !state.rows.isEmpty && state.selected.count == state.rows.count, enabled: !state.rows.isEmpty, action: selectAll))
                rows.append(page.linkRow(id: "bookmarks_add_tag", title: regramString("bookmarks.addTag"), enabled: !state.selected.isEmpty, action: {
                    let ids = stateValue.with { $0.selected }
                    guard !ids.isEmpty else { return }
                    context.bindings.rootNavigation().push(RegramBookmarkBulkTagsController(context: context, ids: ids, removing: false))
                }))
                rows.append(page.linkRow(id: "bookmarks_remove_tag", title: regramString("bookmarks.removeTag"), enabled: !state.selected.isEmpty, action: {
                    let ids = stateValue.with { $0.selected }
                    guard !ids.isEmpty else { return }
                    context.bindings.rootNavigation().push(RegramBookmarkBulkTagsController(context: context, ids: ids, removing: true))
                }))
            }
            page.section(id: "selection_delete") { rows in
                rows.append(page.actionRow(id: "bookmarks_remove_selected", title: regramString("bookmarks.removeSelected"), color: "red", enabled: !state.selected.isEmpty, action: {
                    removeItems(stateValue.with { $0.selected })
                }))
            }
        }

        let hasMore = state.rows.count < state.total
        page.section(id: "items", footer: hasMore ? "" : regramString("Bookmarks.LocalNotice")) { rows in
            if state.rows.isEmpty {
                let filtered = !trimmedQuery.isEmpty || state.tag != nil
                let emptyText = regramString(filtered ? "Bookmarks.NoResults" : "emptyBookmarks")
                rows.append(page.emptyRow(id: "bookmarks_empty", title: emptyText, buttonTitle: filtered && !state.loading ? regramString("bookmarks.all") : "", loading: state.loading, action: filtered && !state.loading ? resetFilters : nil))
            } else {
                for row in state.rows {
                    let bookmark = row.bookmark
                    let id = bookmark.messageId
                    let key = "\(id.peerId)_\(id.namespace)_\(id.id)"
                    let messageId = MessageId(peerId: PeerId(id.peerId), namespace: id.namespace, id: id.id)
                    let canFetchFromCloud = regramBookmarkCanFetchFromCloud(messageId)
                    let availability: BookmarkAvailability = row.preview != nil ? .cached : state.availability[id] ?? (canFetchFromCloud ? .notCached : .unavailable)
                    let preview = row.preview ?? regramString("bookmarks.state." + availability.key)
                    let spans = trimmedQuery.isEmpty ? Value.null : regramLoomHighlightSpans(preview, query: trimmedQuery, language: language, baseColor: "secondary")
                    var menu: [(id: String, title: String, destructive: Bool, handler: () -> Void)] = []
                    if availability != .loading {
                        menu.append(("goto", L.message.contextGoto, false, { openRow(row) }))
                    }
                    if availability != .cached, canFetchFromCloud, availability != .loading {
                        menu.append(("fetch", regramString(availability == .notCached ? "bookmarks.fetch" : "bookmarks.retry"), false, { fetch(row, false) }))
                    }
                    menu.append(("editTags", regramString("Bookmarks.EditTags"), false, {
                        context.bindings.rootNavigation().push(RegramBookmarkTagsController(context: context, bookmark: bookmark))
                    }))
                    menu.append(("remove", regramString("Bookmarks.Remove"), true, { removeItems([id]) }))
                    rows.append(page.messageRow(
                        id: "bookmark_" + key,
                        title: row.title,
                        date: row.date,
                        desc: preview,
                        spans: spans,
                        footer: bookmark.tags.map { "#" + $0 }.joined(separator: "  "),
                        selecting: state.selecting,
                        selected: state.selected.contains(id),
                        menu: menu,
                        action: {
                            if state.selecting { toggleItem(id) } else { openRow(row) }
                        }
                    ))
                }
            }
        }
        if hasMore {
            page.section(id: "more", footer: regramString("Bookmarks.LocalNotice")) { rows in
                rows.append(page.actionRow(id: "bookmarks_more", title: regramString("bookmarks.loadMore"), action: {
                    updateRequest { current in var copy = current; copy.limit += 100; return copy }
                }))
            }
        }
        let doneBar = RegramLoomDoneBar(
            title: state.selecting ? L.navigation.done : L.message.contextSelect,
            enabled: state.selecting || !state.rows.isEmpty,
            loading: false,
            hidden: false
        )
        return (page, page.buildState(showSearch: true, searchPlaceholder: regramString("Settings.Search.Placeholder"), doneBar: doneBar, searchClearRevision: state.searchClearRevision))
    }

    return host.makeController(
        context: context,
        title: regramString("bookmarks"),
        identifier: "regram.bookmarks",
        state: signal,
        onAppear: {
            _ = visibleValue.swap(true)
            reload()
            visible.set(true)
        },
        onDisappear: {
            _ = visibleValue.swap(false)
            visible.set(false)
            let pending = Array(fetches.values)
            fetches.removeAll()
            pending.forEach { $0.dispose() }
            updateState { current in
                var copy = current
                copy.availability = copy.availability.filter { $0.value != .loading }
                return copy
            }
        },
        onSearch: setQuery,
        onDone: toggleSelecting,
        onDeinit: {
            disposables.dispose()
            fetches.values.forEach { $0.dispose() }
            fetches.removeAll()
        }
    )
}

private func RegramBookmarkTagsController(context: any AccountContextProtocol, bookmark: RGMessageBookmark) -> ViewController {
    RegramBookmarkTagEditorController(context: context, title: regramString("Bookmarks.EditTags"), tags: bookmark.tags, requireTags: false, save: { tags in
        RGMessageBookmarks.shared.save(accountId: context.peerId.toInt64(), messageId: bookmark.messageId, threadId: bookmark.threadId, tags: tags)
    })
}

private func RegramBookmarkBulkTagsController(context: any AccountContextProtocol, ids: Set<RGBookmarkMessageId>, removing: Bool) -> ViewController {
    RegramBookmarkTagEditorController(context: context, title: regramString(removing ? "bookmarks.removeTag" : "bookmarks.addTag"), tags: [], requireTags: true, save: { tags in
        RGMessageBookmarks.shared.updateTags(accountId: context.peerId.toInt64(), messageIds: ids, adding: removing ? [] : tags, removing: removing ? tags : [])
    })
}

private struct BookmarkTagsEditorState: Equatable {
    var text: String
    var inputSync = 0
    var shakeRevision = 0
}

private func RegramBookmarkTagEditorController(context: any AccountContextProtocol, title: String, tags: [String], requireTags: Bool, save: @escaping ([String]) -> Void) -> ViewController {
    let initial = BookmarkTagsEditorState(text: tags.joined(separator: ", "))
    let stateBox = Atomic(value: initial)
    let promise = ValuePromise(initial, ignoreRepeated: true)
    let available = RGMessageBookmarks.shared.tags(accountId: context.peerId.toInt64())
    func update(_ transform: (inout BookmarkTagsEditorState) -> Void) {
        promise.set(stateBox.modify { current in var copy = current; transform(&copy); return copy })
    }
    func normalized(_ value: String) -> [String] {
        RGMessageBookmarks.normalizedTags(value.components(separatedBy: ","))
    }
    func commit() {
        let parsed = normalized(stateBox.with { $0.text })
        guard !requireTags || !parsed.isEmpty else {
            update { $0.shakeRevision += 1 }
            return
        }
        save(parsed)
        context.bindings.rootNavigation().back()
    }

    let host = RegramLoomPageControllerHost()
    let signal = combineLatest(promise.get(), appearanceSignal) |> map { state, _ -> (page: RegramLoomDeclarativePage, form: RegramLoomFormState) in
        let selected = normalized(state.text)
        let page = RegramLoomDeclarativePage()
        page.section(id: "input", footer: regramString("Bookmarks.TagsNotice")) { rows in
            rows.append(page.inputRow(
                id: "regram_tags",
                text: state.text,
                label: regramString("Bookmarks.Tags"),
                placeholder: regramString("tags"),
                limit: 512,
                onChange: { value in update { $0.text = value } },
                onSubmit: commit
            ))
        }
        if !available.isEmpty {
            page.section(id: "existing") { rows in
                for tag in available {
                    let contains = selected.contains { $0.compare(tag, options: [.caseInsensitive, .widthInsensitive]) == .orderedSame }
                    rows.append(page.checkRow(id: "regram_existing_tag_" + tag, title: tag, on: contains, enabled: contains || selected.count < RGMessageBookmarks.maximumTags, action: {
                        var current = normalized(stateBox.with { $0.text })
                        if current.contains(where: { $0.compare(tag, options: [.caseInsensitive, .widthInsensitive]) == .orderedSame }) {
                            current.removeAll { $0.compare(tag, options: [.caseInsensitive, .widthInsensitive]) == .orderedSame }
                        } else {
                            guard current.count < RGMessageBookmarks.maximumTags else { return }
                            current.append(tag)
                        }
                        let joined = RGMessageBookmarks.normalizedTags(current).joined(separator: ", ")
                        update {
                            $0.text = joined
                            $0.inputSync += 1
                        }
                    }))
                }
            }
        }
        let doneBar = RegramLoomDoneBar(title: L.navigation.done, enabled: !requireTags || !selected.isEmpty, loading: false, hidden: false)
        return (page, page.buildState(doneBar: doneBar, inputSync: state.inputSync, shakeId: "regram_tags", shakeRevision: state.shakeRevision))
    }
    return host.makeController(
        context: context,
        title: title,
        identifier: "regram.bookmarkTags",
        state: signal,
        onDone: commit
    )
}
