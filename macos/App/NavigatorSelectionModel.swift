import Foundation

/// One selectable item in the navigator. Bookmark and track IDs are globally
/// unique within `kml`, so cross-list multi-selection is well-defined.
enum NavSelection: Hashable, Identifiable {
  case bookmark(MWMMarkID)
  case track(MWMTrackID)

  /// Identifiable conformance — used by SwiftUI's `.sheet(item:)` for the
  /// Quick Look sheet (a NavSelection uniquely identifies itself).
  var id: NavSelection { self }
}

/// Selection state for the bookmarks navigator. Lives alongside the engine's
/// own place-page selection: a single-row click still routes through the
/// engine (so the map highlights the item), but Cmd/Shift-click builds a
/// parallel set used by the bulk-action context menu and the multi-selection
/// inspector. When 2+ items are selected, ContentView swaps the right pane
/// to MultiSelectionInspectorView and tells the engine to deactivate its
/// own selection so the two don't fight for the pane.
final class NavigatorSelectionModel: NSObject, ObservableObject, BookmarksObserver {
  @Published private(set) var selection: Set<NavSelection> = []

  override init() {
    super.init()
    (BookmarksManager.shared() as any BookmarksObservable).add(self)
  }

  deinit {
    (BookmarksManager.shared() as any BookmarksObservable).remove(self)
  }

  /// Flipped to true by any bulk-delete trigger (inspector button, tree
  /// context menu, table context menu). ContentView observes and shows the
  /// confirmation dialog, so every entry point lands on the same prompt
  /// and there's no path that silently destroys data.
  @Published var pendingBulkDelete: Bool = false

  /// The previous single-click target. Shift-click range-selects from this
  /// anchor to the new item. Reset on plain click.
  private(set) var anchor: NavSelection? = nil

  // MARK: - Mutations

  /// Plain click: selection becomes exactly this one item.
  func replace(with item: NavSelection) {
    selection = [item]
    anchor = item
  }

  /// Cmd-click: toggle membership without affecting the rest.
  func toggle(_ item: NavSelection) {
    if selection.contains(item) {
      selection.remove(item)
      if anchor == item { anchor = selection.first }
    } else {
      selection.insert(item)
      anchor = item
    }
  }

  /// Shift-click: select every item between the anchor and `item` in
  /// `ordered`. If the anchor isn't in `ordered` (different list section),
  /// fall back to Cmd-click semantics — matches Finder behaviour.
  func rangeSelect(to item: NavSelection, in ordered: [NavSelection]) {
    guard let anchor, let lo = ordered.firstIndex(of: anchor), let hi = ordered.firstIndex(of: item) else {
      toggle(item)
      return
    }
    let span = lo <= hi ? ordered[lo...hi] : ordered[hi...lo]
    // Union with existing so Shift-click after a prior Cmd-click extends
    // rather than blowing the prior selection away.
    selection.formUnion(span)
  }

  func clear() {
    selection.removeAll()
    anchor = nil
  }

  /// Drops items that no longer exist, so no action runs on a deleted id.
  func prune() {
    let manager = BookmarksManager.shared()
    let kept = selection.filter {
      switch $0 {
      case .bookmark(let id): return manager.hasBookmark(id)
      case .track(let id): return manager.hasTrack(id)
      }
    }
    guard kept != selection else { return }
    selection = kept
    if let anchor, !kept.contains(anchor) { self.anchor = kept.first }
  }

  /// Bulk replace the entire set — used by SwiftUI Table's selection binding,
  /// which exposes its own Set<RowID> and expects a setter on the source of
  /// truth.
  func set(_ newValue: Set<NavSelection>) {
    selection = newValue
    if let anchor, !selection.contains(anchor) { self.anchor = selection.first }
    if anchor == nil, let first = selection.first { anchor = first }
  }

  // MARK: - Convenience

  var isEmpty: Bool { selection.isEmpty }
  var count: Int { selection.count }
  func contains(_ item: NavSelection) -> Bool { selection.contains(item) }

  var bookmarkIds: [MWMMarkID] {
    selection.compactMap { if case let .bookmark(id) = $0 { return id } else { return nil } }
  }
  var trackIds: [MWMTrackID] {
    selection.compactMap { if case let .track(id) = $0 { return id } else { return nil } }
  }
  var bookmarkNSNumbers: [NSNumber] { bookmarkIds.map { NSNumber(value: $0) } }
  var trackNSNumbers: [NSNumber] { trackIds.map { NSNumber(value: $0) } }

  // MARK: - BookmarksObserver

  func onBookmarksLoadFinished() { prune() }
  func onBookmarksCategoryDeleted(_ groupId: MWMMarkGroupID) { prune() }
  func onBookmarksDeleted(_ bookmarkIds: [NSNumber]) { prune() }
  func onTracksDeleted(_ trackIds: [NSNumber]) { prune() }
}
