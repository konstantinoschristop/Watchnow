//
//  WatchlistViewModel.swift
//  Watchnow
//
//  Created by Konstantinos Christopoulos on 6/8/22.
//

import Foundation

@MainActor
class WatchlistViewModel: ObservableObject {

    @Published private var model:       WatchlistModel
    @Published var showRemovedAlert = false
    /// Ids marked watched, for the covers' badges. Held here, not asked of
    /// `WatchedStore` per cover — that's a `@UserDefault`, a full decode a
    /// time — and refreshed with the list, under the same rules.
    @Published private(set) var watchedIDs: Set<Int> = [] {
        didSet { contentVersion += 1 }
    }
    /// Title id (as String) → the service it streams on, for the cover badges
    /// and the provider bar. Held for the same reason as `watchedIDs`:
    /// `WatchlistManager.providers` decodes the whole table on every read.
    @Published private(set) var providerTable: [String: SavedProvider] = [:] {
        didSet { contentVersion += 1 }
    }
    /// The services the user has said they pay for. Puts theirs first in the
    /// provider bar and decides what Browse calls "your services".
    @Published private(set) var subscribedProviderIDs: Set<Int> = [] {
        didSet { contentVersion += 1 }
    }

    /// Plain reference to the folder singleton. The view observes
    /// `FolderManager.shared` itself via `@ObservedObject` to react to
    /// folder / membership changes; this property is just a convenience
    /// so VM methods don't have to repeat `FolderManager.shared` each time.
    var folderStore: FolderManager { FolderManager.shared }

    init(model: WatchlistModel) {
        self.model = model
        self.fetchResultsFromWatchList()

        // Refresh when the watchlist (or its folders) sync in from another
        // device, so the list updates live without needing a tab switch.
        NotificationCenter.default.addObserver(
            forName: CloudSync.didMergeRemoteChanges,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshDataIfNeeded() }
        }
        // And when it changes on this device — a details screen refreshing
        // its entry, a save from another tab — once it's out of sight.
        NotificationCenter.default.addObserver(
            forName: WatchlistManager.didChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.storageChanged() }
        }
        // Settings is a sheet over the tabs and fires no appear event here,
        // so a change of services has to be told rather than noticed.
        NotificationCenter.default.addObserver(
            forName: StreamingPreferences.didChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshSubscriptions() }
        }
    }

    // MARK: - Refreshing

    /// The stored list and its services as last read, so a refresh that
    /// finds them unchanged publishes nothing.
    private var loadedStorage: [Data?] = []

    /// The watchlist is on screen — or on its way on or off it: from its
    /// `onAppear`, which fires as a swipe back to it begins, to its
    /// `onDisappear`, which fires once a pushed details screen has finished
    /// covering it. Redrawing the covers anywhere in there breaks the zoom
    /// between them and the details screen — mid-push it flashed the screen
    /// black, mid-swipe-back it cancelled the swipe. Plain properties, not
    /// published: setting them must not redraw anything either.
    private var isOnScreen = false
    /// A change landed while the watchlist was on screen; applied once it
    /// isn't, or once `transitionAllowance` has passed.
    private var refreshPending = false
    private var pendingFlush: Task<Void, Never>?

    /// How long a change that lands on screen is held back: longer than a
    /// push or a swipe back takes. A push that finishes sooner applies it
    /// sooner, from `onDisappear`. Still on screen once it's passed, there's
    /// no transition left to protect — the user is looking at the list, or
    /// at a sheet over it, which fires no disappear — so it's applied then.
    /// Held until the next disappear instead, a write landing just after a
    /// swipe back (a details fetch finishing late) stayed hidden for as long
    /// as the user stayed on the tab.
    private let transitionAllowance: Duration = .seconds(1)

    func screenAppeared() {
        isOnScreen = true
    }

    func screenDisappeared() {
        isOnScreen = false
        applyPendingRefresh()
    }

    /// Changes made while the watchlist is on screen are mostly its own — a
    /// removal, a watched mark — and those refresh it themselves, straight away;
    /// for them this finds nothing new. What arrives from elsewhere waits
    /// out `transitionAllowance`, or until the list is covered or away.
    private func storageChanged() {
        guard isOnScreen else {
            refreshDataIfNeeded()
            return
        }
        refreshPending = true
        guard pendingFlush == nil else { return }
        let allowance = transitionAllowance
        pendingFlush = Task { [weak self] in
            try? await Task.sleep(for: allowance)
            guard !Task.isCancelled else { return }
            self?.applyPendingRefresh()
        }
    }

    private func applyPendingRefresh() {
        pendingFlush?.cancel()
        pendingFlush = nil
        guard refreshPending else { return }
        refreshPending = false
        refreshDataIfNeeded()
    }

    private func fetchResultsFromWatchList() {
        let storage = ["watchlist", "watchlistProviders"].map { UserDefaults.standard.data(forKey: $0) }
        if results == nil || storage != loadedStorage {
            loadedStorage = storage
            self.results = WatchlistManager.watchlist
            let providers = WatchlistManager.providers
            if providers != providerTable { providerTable = providers }
        }
        let watched = WatchedStore.watchedIDs
        if watched != watchedIDs { watchedIDs = watched }
        refreshSubscriptions()
    }

    private func refreshSubscriptions() {
        let subscribed = Set(StreamingPreferences.providerIDs)
        if subscribed != subscribedProviderIDs { subscribedProviderIDs = subscribed }
    }

    func refreshDataIfNeeded() {
        fetchResultsFromWatchList()
    }

    /// The watchlist marked one itself — its own change, shown at once.
    func setWatched(_ id: Int, _ watched: Bool) {
        if watched { watchedIDs.insert(id) } else { watchedIDs.remove(id) }
    }

    // MARK: - Data derivation

    /// Full watchlist in display order — newest-added first. Storage is
    /// oldest → newest (append-on-add), so we reverse for display. Type
    /// is just metadata on each row; organisation is driven by folders.
    ///
    /// Reads the published copy rather than `WatchlistManager.watchlist`.
    /// That property is a `@UserDefault`, so every single access runs a
    /// full `JSONDecoder` pass over the entire saved list — and one render
    /// of the watchlist screen touches this for the content, the filter
    /// counts and the empty check. When the folder row read storage directly
    /// that was the "changing folder is laggy": half a dozen complete
    /// decodes per frame. `results` is refreshed by
    /// `fetchResultsFromWatchList()` on init, after a removal, on
    /// an iCloud merge, and on any other change on this device once the
    /// watchlist is out of sight or past any transition (`storageChanged()`)
    /// — every path that can change it.
    var savedAll: [Result] {
        Array((results ?? []).reversed())
    }

    func isWatchListEmpty() -> Bool {
        (results ?? []).isEmpty
    }

    // MARK: - Filtering

    /// The provider bar: one service, or `nil` for all of them.
    func selectProvider(_ id: Int?) {
        model.filter.selectProvider(id)
    }

    /// The title menu: one folder, or `nil` for every title.
    func selectFolder(_ id: UUID?) {
        model.filter.folder = id
    }

    /// The view-options menu's filter.
    func setShow(_ show: WatchlistShowFilter) {
        model.filter.show = show
    }

    func clearFilters() {
        model.filter = WatchlistFilter()
    }

    /// The facts a filter pass reads, from the copies held here.
    private var filterContext: WatchlistFilterContext {
        WatchlistFilterContext(providers: providerTable,
                               watchedIDs: watchedIDs,
                               membership: folderStore.membership)
    }

    /// `filter` without a folder that no longer exists — one deleted on
    /// another device leaves its id behind, and a folder nobody can see
    /// shouldn't be emptying the screen.
    private func live(_ filter: WatchlistFilter) -> WatchlistFilter {
        var live = filter
        if let folder = live.folder, !folderStore.folders.contains(where: { $0.id == folder }) {
            live.folder = nil
        }
        return live
    }

    // MARK: - Derived content

    /// Bumped whenever the list, its services or its watched marks change,
    /// so `content(sort:layout:)` knows its cached answer is stale without
    /// comparing the list itself.
    private var contentVersion = 0
    private var contentCache: (key: ContentKey, value: WatchlistContent)?

    private struct ContentKey: Equatable {
        let version: Int
        let filter: WatchlistFilter
        let sort: WatchlistSortOption
        let includesShelves: Bool
        let membership: [String: UUID]
        let today: String
    }

    /// Everything the screen draws from the list: the titles left after
    /// filtering, in order; the services the provider bar offers; the Browse
    /// shelves; and why it's empty, when it is.
    ///
    /// Worked out once per change of its inputs rather than once per render.
    /// The screen re-renders for plenty that changes none of this — a
    /// toast, a dialog, a menu opening.
    func content(sort: WatchlistSortOption, layout: WatchlistModel.Layout) -> WatchlistContent {
        let filter = live(model.filter)
        let key = ContentKey(version: contentVersion,
                             filter: filter,
                             sort: layout.isSortable ? sort : .recentlyAdded,
                             includesShelves: layout == .browse,
                             membership: folderStore.membership,
                             today: ReleaseDay.key(for: Date(), calendar: .current))
        if let contentCache, contentCache.key == key { return contentCache.value }

        let context = filterContext
        let all = savedAll
        let filtered = WatchlistFiltering.apply(filter, to: all, in: context)
        let content = WatchlistContent(
            filter: filter,
            items: WatchlistFiltering.sorted(filtered, by: key.sort),
            providers: WatchlistFiltering.providerOptions(in: all,
                                                          filter: filter,
                                                          context: context,
                                                          subscribed: subscribedProviderIDs),
            sections: key.includesShelves
                ? WatchlistFiltering.browseSections(from: filtered,
                                                    context: context,
                                                    subscribed: subscribedProviderIDs)
                : [],
            emptyReason: filtered.isEmpty ? emptyReason(for: filter, in: all, context: context) : nil)

        contentCache = (key, content)
        return content
    }

    /// Why nothing's showing: a folder with nothing filed in it at all, or a
    /// combination of choices that leaves nothing.
    private func emptyReason(for filter: WatchlistFilter,
                             in all: [Result],
                             context: WatchlistFilterContext) -> WatchlistContent.EmptyReason {
        if let id = filter.folder,
           let folder = folderStore.folders.first(where: { $0.id == id }),
           !all.contains(where: { $0.id.flatMap(context.folderID(forID:)) == id }) {
            return .emptyFolder(folder)
        }
        return .noMatches
    }

    // MARK: - Item removal

    /// Removes a title from the watchlist and fires the confirmation toast.
    ///
    /// Ends at the same `WatchlistManager` call every other removal does, so
    /// folder membership and the saved-date record are cleaned up with it.
    /// Re-publishes straight away: `savedAll` reads the cached `results` copy
    /// rather than `WatchlistManager.watchlist`, so without this the cover
    /// would stay on screen until the tab was left and re-entered.
    func remove(_ result: Result) {
        WatchlistManager.removeFromWatchList(result: result)
        refreshDataIfNeeded()
        showRemovedAlert = true
    }
}

// MARK: - Model bridges

extension WatchlistViewModel {

    var results: [Result]? {
        get { model.results }
        set {
            model.results = newValue
            contentVersion += 1
        }
    }

    var filter: WatchlistFilter {
        model.filter
    }
}

// MARK: - Derived types

/// One pass of the watchlist through its filters — see
/// `WatchlistViewModel.content(sort:layout:)`.
struct WatchlistContent {

    enum EmptyReason: Equatable {
        /// The selected folder has nothing filed in it.
        case emptyFolder(Folder)
        /// Titles exist; these choices just exclude all of them.
        case noMatches
    }

    /// The selection actually applied — the stored one, minus a folder that
    /// has since been deleted.
    let filter: WatchlistFilter
    /// After every filter, in the chosen order.
    let items: [Result]
    /// The provider bar's pills.
    let providers: [WatchlistProviderOption]
    /// Browse's shelves. Empty in the other layouts, which don't draw them.
    let sections: [WatchlistBrowseSection]
    /// Set exactly when nothing passes the filter.
    let emptyReason: EmptyReason?
}
