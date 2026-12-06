//
//  WatchlistView.swift
//  Watchnow
//
//  Created by Konstantinos Christopoulos on 6/8/22.
//

import Foundation
import SwiftUI
import AlertToast

/// User's saved titles.
///
/// Two ways to look at one list. The poster wall (Grid) is the default: the
/// covers are the recognition cue, and three across shows a dozen at once.
/// Browse lays the same titles out as shelves — what's on your services,
/// what's coming, what was saved lately — for choosing rather than
/// managing. Either way a long-press on a cover marks it watched, files it
/// or removes it.
///
/// Steered the way the system apps are: the title is a menu of folders, as
/// in Notes and Files; one toolbar menu holds layout, order and filter, as
/// in Photos; and a row of service pills sits above the content. Services
/// and folders are kept apart on purpose — one is where a title streams,
/// the other is how the user chose to group it.
struct WatchlistView: View {

    @ObservedObject var watchlistViewModel: WatchlistViewModel
    /// Takes the user somewhere they can actually save something. Supplied
    /// by `ContentView`, which owns the tab selection — an empty state whose
    /// only advice is "go and find something" is where a first session ends.
    var onBrowse: (() -> Void)?
    /// Observed here so the folder menu and the filtered content refresh
    /// when folders are created/renamed/deleted or items move between them.
    @ObservedObject private var folderStore = FolderManager.shared
    @State private var moveTarget: Result?
    /// The folder being named, new or existing. Drives the name prompt.
    @State private var folderPrompt: FolderPrompt?
    /// Working copy of the name while it's being typed.
    @State private var draftName = ""
    @Namespace private var navigationNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Survives relaunch: someone who prefers rows shouldn't have to say
    /// so every time they open the tab.
    @AppStorage("watchlistLayout") private var layoutRaw = WatchlistModel.Layout.grid.rawValue
    /// Kept for the same reason. The filters themselves are not: a list
    /// still narrowed to yesterday's mood reads as titles gone missing,
    /// while an order is a standing preference.
    @AppStorage("watchlistSort") private var sortRaw = WatchlistSortOption.recentlyAdded.rawValue

    private var layout: WatchlistModel.Layout {
        WatchlistModel.Layout(rawValue: layoutRaw) ?? .grid
    }

    private var sort: WatchlistSortOption {
        WatchlistSortOption(rawValue: sortRaw) ?? .recentlyAdded
    }

    var body: some View {
        let content = watchlistViewModel.content(sort: sort, layout: layout)

        VStack(spacing: 0) {
            main(content)
            WatchlistSyncFooter()
        }
        .background(Color(.background))
        .navigationTitle(title(for: content.filter))
        .navigationBarTitleDisplayMode(.inline)
        .toolbarTitleMenu {
            WatchlistFolderMenu(folders: folderStore.folders,
                                selected: content.filter.folder,
                                actions: folderActions)
        }
        .toolbar {
            if !isGlobalEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    WatchlistOptionsMenu(layout: layoutSelection,
                                         sort: sortSelection,
                                         show: showSelection(content.filter.show))
                }
            }
        }
        // Nothing is redrawn here: `onAppear` fires as the swipe back from
        // a details screen begins, `onDisappear` once one has finished
        // covering the watchlist — see `WatchlistViewModel.isOnScreen`.
        .onAppear { watchlistViewModel.screenAppeared() }
        .onDisappear { watchlistViewModel.screenDisappeared() }
        .toast(isPresenting: $watchlistViewModel.showRemovedAlert) {
            AlertToast(displayMode: .alert,
                       type: .error(.red),
                       title: String(localized: "Removed from Watchlist"))
        }
        .confirmationDialog("Move to folder",
                            isPresented: Binding(
                                get: { moveTarget != nil },
                                set: { if !$0 { moveTarget = nil } }
                            ),
                            titleVisibility: .visible) {
            moveDialogButtons
        }
        .alert(folderPrompt?.title ?? "",
               isPresented: Binding(
                   get: { folderPrompt != nil },
                   set: { if !$0 { folderPrompt = nil } }
               ),
               presenting: folderPrompt) { prompt in
            TextField(String(localized: "Name"), text: $draftName)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
            Button(prompt.confirmTitle) { commit(prompt) }
            Button("Cancel", role: .cancel) { }
        }
    }

    // MARK: - Title and toolbar

    /// The folder on screen names the screen, as a folder does in Notes;
    /// with none picked it's the watchlist.
    private func title(for filter: WatchlistFilter) -> String {
        guard let id = filter.folder,
              let folder = folderStore.folders.first(where: { $0.id == id })
        else { return String(localized: "Watchlist") }
        return folder.name
    }

    /// Bridges the menu's layout palette to the persisted raw value,
    /// animating the swap so the cross-fade between layouts runs.
    private var layoutSelection: Binding<WatchlistModel.Layout> {
        Binding(
            get: { layout },
            set: { newValue in
                guard newValue != layout else { return }
                withAnimation(reduceMotion ? nil : .easeInOut(duration: AppMotion.standard)) {
                    layoutRaw = newValue.rawValue
                }
            }
        )
    }

    private var sortSelection: Binding<WatchlistSortOption> {
        Binding(
            get: { sort },
            set: { newValue in
                guard newValue != sort else { return }
                withAnimation(reduceMotion ? nil : AppMotion.springSoft) {
                    sortRaw = newValue.rawValue
                }
            }
        )
    }

    private func showSelection(_ current: WatchlistShowFilter) -> Binding<WatchlistShowFilter> {
        Binding(
            get: { current },
            set: { newValue in updateFilter { watchlistViewModel.setShow(newValue) } }
        )
    }

    // MARK: - Provider bar

    /// The service pills, riding along as the first thing inside whichever
    /// scroll view is on screen rather than pinned above it. A pinned header
    /// that collapsed on scroll relaid out the whole grid mid-gesture and fed
    /// back into the offset that triggered it; one that simply scrolls away
    /// has nothing to coordinate.
    @ViewBuilder
    private func providerBar(_ content: WatchlistContent) -> some View {
        if !content.providers.isEmpty {
            WatchlistProviderFilterBar(providers: content.providers,
                                       selected: content.filter.provider,
                                       onSelect: { id in
                                           updateFilter { watchlistViewModel.selectProvider(id) }
                                       })
                .padding(.bottom, 6)
                .background(Color(.background))
        }
    }

    /// Every filter change goes through here, so the wall re-sorts the same
    /// way whichever control caused it: covers shared between the before
    /// and after slide to their new places, the rest fade in and out.
    private func updateFilter(_ change: () -> Void) {
        withAnimation(reduceMotion ? nil : AppMotion.springSoft) {
            change()
        }
    }

    private var folderActions: WatchlistFolderMenu.Actions {
        WatchlistFolderMenu.Actions(
            select: { id in updateFilter { watchlistViewModel.selectFolder(id) } },
            create: { promptForNewFolder() },
            rename: { promptForRename($0) },
            setSymbol: { folder, symbol in folderStore.updateSymbol(id: folder.id, to: symbol) },
            delete: { deleteFolder($0) }
        )
    }

    // MARK: - Content dispatch

    @ViewBuilder
    private func main(_ content: WatchlistContent) -> some View {
        Group {
            if isGlobalEmpty {
                globalEmptyState
            } else {
                // One path whether the filter leaves anything or not, so
                // moving between an empty result and a full one never
                // relocates the header and makes the screen lurch.
                savedItems(content)
            }
        }
        // Cross-dissolve between the presentations. A
        // `matchedGeometryEffect` morph was tempting, but the lazy grid and
        // the shelves each virtualise their cells, so they never agree on
        // which views exist at the moment of the swap — the same reason
        // Files and Photos cross-fade this transition rather than morphing
        // it.
        .animation(reduceMotion ? nil : .easeInOut(duration: AppMotion.standard), value: layout)
    }

    @ViewBuilder
    private func savedItems(_ content: WatchlistContent) -> some View {
        switch layout {
        case .grid:
            WatchlistGridView(items: content.items,
                              folderProvider: folderBadgeProvider(content.filter),
                              streamingProvider: streamingBadgeProvider,
                              onMoveToFolder: { moveTarget = $0 },
                              onRemove: { removeFromGrid($0) },
                              watchedIDs: watchlistViewModel.watchedIDs,
                              onToggleWatched: { toggleWatched($0) },
                              namespace: navigationNamespace,
                              contentID: content.filter,
                              emptyState: AnyView(filteredEmptyState(content.emptyReason))) {
                providerBar(content)
            }
            .transition(layoutChange)
        case .browse:
            WatchlistBrowseView(sections: content.sections,
                                folderProvider: folderBadgeProvider(content.filter),
                                streamingProvider: streamingBadgeProvider,
                                watchedIDs: watchlistViewModel.watchedIDs,
                                onMoveToFolder: { moveTarget = $0 },
                                onRemove: { removeFromGrid($0) },
                                onToggleWatched: { toggleWatched($0) },
                                namespace: navigationNamespace,
                                contentID: content.filter,
                                emptyState: AnyView(filteredEmptyState(content.emptyReason))) {
                providerBar(content)
            }
            .transition(layoutChange)
        }
    }

    /// Removal from a cover's long-press menu: the title collapses out of
    /// the wall or shelf, and the phone confirms it.
    private func removeFromGrid(_ result: Result) {
        withAnimation(reduceMotion ? nil
                                   : .spring(response: 0.35, dampingFraction: 0.85)) {
            watchlistViewModel.remove(result)
        }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    private func toggleWatched(_ result: Result) {
        guard let id = result.id else { return }
        var nowWatched = false
        withAnimation(reduceMotion ? nil : AppMotion.crossfade) {
            nowWatched = WatchedStore.toggle(id)
            watchlistViewModel.setWatched(id, nowWatched)
        }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        if nowWatched { ReviewRequestManager.requestReview(for: .markedWatched) }
    }

    private var layoutChange: AnyTransition {
        reduceMotion
            ? .opacity
            : .opacity.combined(with: .offset(y: 10))
    }

    /// Returns a per-item folder lookup unless a folder is the filter —
    /// inside one folder every badge would be identical, which adds noise
    /// without conveying anything.
    private func folderBadgeProvider(_ filter: WatchlistFilter) -> ((Int) -> Folder?)? {
        guard filter.folder == nil else { return nil }
        let membership = folderStore.membership
        let folders = folderStore.folders
        return { resultID in
            guard let folderID = membership[String(resultID)] else { return nil }
            return folders.first(where: { $0.id == folderID })
        }
    }

    /// The service table as the view model last read it, closed over for
    /// every cover. `WatchlistManager.providers` is a `@UserDefault`, so
    /// reading it per cell would be a full `JSONDecoder` pass per cover.
    private var streamingBadgeProvider: (Int) -> SavedProvider? {
        let table = watchlistViewModel.providerTable
        return { table[String($0)] }
    }

    // MARK: - Move dialog

    @ViewBuilder
    private var moveDialogButtons: some View {
        if let target = moveTarget, let id = target.id {
            let currentFolderID = watchlistViewModel.folderStore.folderID(for: id)

            ForEach(watchlistViewModel.folderStore.folders) { folder in
                if folder.id != currentFolderID {
                    Button(folder.name) {
                        watchlistViewModel.folderStore.assign(resultID: id, to: folder.id)
                        moveTarget = nil
                    }
                }
            }

            if currentFolderID != nil {
                Button("Remove from folder") {
                    watchlistViewModel.folderStore.assign(resultID: id, to: nil)
                    moveTarget = nil
                }
            }

            Button("New folder…") {
                moveTarget = nil
                // Files the title into the folder it's about to create —
                // "move this somewhere new" is one intention, and dropping
                // the title on the way to the name prompt left the user with
                // an empty folder and their title still unfiled.
                promptForNewFolder(filing: id)
            }

            Button("Cancel", role: .cancel) {
                moveTarget = nil
            }
        }
    }

    // MARK: - Folder naming

    /// What the name prompt is for.
    private enum FolderPrompt {
        /// A new folder, optionally with a title to file straight into it —
        /// set when this is reached from a cover's "Move to Folder → New
        /// folder…", where creating the folder is only half of what the
        /// user asked for.
        case create(filing: Int?)
        case rename(Folder)

        var title: String {
            switch self {
            case .create: return String(localized: "New Folder", comment: "Default name for a folder the user just created")
            case .rename: return String(localized: "Rename Folder", comment: "Title of the prompt that renames a watchlist folder")
            }
        }

        var confirmTitle: String {
            switch self {
            case .create: return String(localized: "Create", comment: "Button: creates the watchlist folder being named")
            case .rename: return String(localized: "Save", comment: "Button: saves a watchlist folder's new name")
            }
        }
    }

    /// A new folder starts with an empty field, so the first keystroke is
    /// the name rather than an edit of a placeholder.
    private func promptForNewFolder(filing resultID: Int? = nil) {
        draftName = ""
        folderPrompt = .create(filing: resultID)
    }

    /// Renaming pre-fills, because there you're usually adjusting a name
    /// rather than replacing it.
    private func promptForRename(_ folder: Folder) {
        draftName = folder.name
        folderPrompt = .rename(folder)
    }

    /// An empty field never makes a nameless folder: a new one falls back to
    /// "New Folder", a rename leaves the old name standing.
    private func commit(_ prompt: FolderPrompt) {
        let trimmed = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
        switch prompt {
        case .create(let resultID):
            let created = folderStore.createFolder(
                name: trimmed.isEmpty
                    ? String(localized: "New Folder", comment: "Default name for a folder the user just created")
                    : trimmed,
                symbol: Folder.defaultSymbol)
            if let resultID {
                folderStore.assign(resultID: resultID, to: created.id)
            }
            // Shows the folder that was just made — with the title in it
            // when one was being filed, or the "how to add to it" hint when
            // it's new and empty.
            updateFilter { watchlistViewModel.selectFolder(created.id) }
        case .rename(let folder):
            if !trimmed.isEmpty {
                folderStore.renameFolder(id: folder.id, to: trimmed)
            }
        }
    }

    /// No confirmation: deleting a folder only unfiles its titles, it never
    /// removes anything from the watchlist.
    private func deleteFolder(_ folder: Folder) {
        updateFilter {
            folderStore.deleteFolder(id: folder.id)
            if watchlistViewModel.filter.folder == folder.id {
                watchlistViewModel.selectFolder(nil)
            }
        }
    }

    // MARK: - Empty states

    private var globalEmptyState: some View {
        ContentUnavailableView {
            themedLabel(title: String(localized: "Nothing saved yet"),
                        systemImage: "bookmark",
                        tint: .accentColor)
        } description: {
            Text("Save something from Trending and Watchnow will tell you when it airs or lands on a service you have.")
        } actions: {
            if let onBrowse {
                Button("Browse Trending", action: onBrowse)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)
                    .tint(.accentColor)
            }
        }
    }

    /// The list isn't empty; the choices just leave nothing. A folder with
    /// nothing in it says how to file something there; anything else offers
    /// the way back to everything.
    @ViewBuilder
    private func filteredEmptyState(_ reason: WatchlistContent.EmptyReason?) -> some View {
        switch reason {
        case .emptyFolder(let folder):
            folderEmptyState(folder)
        case .noMatches, .none:
            noMatchesState
        }
    }

    /// A folder with nothing filed in it at all.
    private func folderEmptyState(_ folder: Folder) -> some View {
        ContentUnavailableView {
            themedLabel(title: String(localized: "Folder is empty"),
                        systemImage: folder.symbol,
                        tint: .accentColor)
        } description: {
            Text(folderEmptyHint)
        } actions: {
            Button("Show all") {
                updateFilter { watchlistViewModel.selectFolder(nil) }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .tint(.accentColor)
        }
    }

    /// Names the gesture exactly, so the user isn't left looking for a way
    /// in that isn't there.
    private var folderEmptyHint: String {
        String(localized: "Press and hold any saved poster, then tap Move to Folder.", comment: "Empty folder hint. 'Move to Folder' is the menu action's label: use the same wording.")
    }

    private var noMatchesState: some View {
        ContentUnavailableView {
            themedLabel(title: String(localized: "No Matches", comment: "Watchlist empty state title: the filters leave no titles"),
                        systemImage: "line.3.horizontal.decrease.circle",
                        tint: .accentColor)
        } description: {
            Text("No titles match these filters.", comment: "Watchlist empty state: the filters leave no titles")
        } actions: {
            Button("Show All") {
                updateFilter { watchlistViewModel.clearFilters() }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .tint(.accentColor)
        }
    }

    private func themedLabel(title: String,
                             systemImage: String,
                             tint: Color) -> some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: systemImage)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(tint)
        }
    }

    // MARK: - Data shaping

    private var isGlobalEmpty: Bool {
        watchlistViewModel.savedAll.isEmpty
    }
}

// MARK: - Equatable

/// `ContentView` no longer observes the tabs' view models (see `TabModels`),
/// but it still re-renders for its own state — a deep link, a sheet, the
/// notification explainer that follows a first save on a details screen.
/// `onBrowse` — a closure, which SwiftUI can't compare — made each of those
/// renders look like a new watchlist and redraw every cover; mid-way through
/// the swipe back from a details screen, that cancels the zoom back into
/// them. The view model is the only input that can change what's shown;
/// `onBrowse` only ever switches tabs. Changes to anything this view
/// observes still update it as before.
extension WatchlistView: @MainActor Equatable {
    static func == (lhs: WatchlistView, rhs: WatchlistView) -> Bool {
        lhs.watchlistViewModel === rhs.watchlistViewModel
    }
}

// MARK: - iCloud sync footer

/// Quiet "Synced via iCloud" caption, pinned below the content. Shown only
/// when the device is actually signed into iCloud, so it never claims a
/// sync that isn't happening.
///
/// A view of its own, so a sync redraws the caption and nothing else —
/// observed by the watchlist itself, one landing during the swipe back from
/// a details screen redrew every cover and cancelled the zoom.
private struct WatchlistSyncFooter: View {
    @ObservedObject private var syncStatus = SyncStatus.shared

    var body: some View {
        if syncStatus.isAvailable {
            HStack(spacing: 5) {
                Image(systemName: "checkmark.icloud")
                    .appFont(11, weight: .medium, relativeTo: .caption2)
                Text(caption)
                    .appFont(12, relativeTo: .caption)
            }
            .foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
        }
    }

    private var caption: String {
        guard let date = syncStatus.lastSyncedAt else { return String(localized: "Synced via iCloud") }
        if Date().timeIntervalSince(date) < 5 {
            return String(localized: "Synced via iCloud · just now")
        }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        let ago = formatter.localizedString(for: date, relativeTo: Date())
        return String(localized: "Synced via iCloud · \(ago)", comment: "Watchlist footer; how long ago, e.g. 5 min. ago")
    }
}
