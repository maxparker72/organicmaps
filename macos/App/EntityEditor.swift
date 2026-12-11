import AppKit

/// Thin wrapper over BookmarksManager for editing/deleting bookmarks, tracks and
/// lists from the info pane. Keeps the SwiftUI views free of CoreApi specifics.
enum EntityEditor {
  private static var manager: BookmarksManager { BookmarksManager.shared() }

  static func lists() -> [BookmarkGroup] { manager.sortedUserCategories() }

  @discardableResult
  static func createList(_ name: String) -> MWMMarkGroupID {
    let id = manager.createCategory(withName: name)
    // An import running now must not mistake this list for one of its files.
    MainActor.assumeIsolated { ImportCoordinator.shared.noteUserCreatedList(id) }  // engine calls are main-thread
    return id
  }

  // MARK: - Bookmarks

  static func bookmarkName(_ id: MWMMarkID) -> String { manager.bookmark(withId: id).bookmarkName }
  static func bookmarkColor(_ id: MWMMarkID) -> NSColor { manager.bookmark(withId: id).bookmarkColor }
  static func bookmarkDescription(_ id: MWMMarkID) -> String { manager.description(forBookmarkId: id) }
  static func bookmarkGroup(_ id: MWMMarkID) -> MWMMarkGroupID { manager.category(forBookmarkId: id).categoryId }

  /// `color` nil keeps the stored color exactly (a preset stays a preset).
  static func saveBookmark(_ id: MWMMarkID, group: MWMMarkGroupID, title: String,
                           color: BookmarkColor?, description: String) {
    OMBookmarksHelper.updateBookmark(id, list: group, title: title, description: description,
                                     color: color ?? BookmarkColor(rawValue: 0)!)
  }

  static func deleteBookmark(_ id: MWMMarkID) { manager.delete(bookmarks: [NSNumber(value: id)], tracks: []) }

  // MARK: - Tracks

  static func trackName(_ id: MWMTrackID) -> String { manager.track(withId: id).trackName }
  static func trackColor(_ id: MWMTrackID) -> NSColor { manager.track(withId: id).trackColor }
  static func trackDescription(_ id: MWMTrackID) -> String { manager.description(forTrackId: id) }
  static func trackGroup(_ id: MWMTrackID) -> MWMMarkGroupID { manager.category(forTrackId: id).categoryId }

  /// `color` nil keeps the stored color exactly (including its transparency).
  static func saveTrack(_ id: MWMTrackID, group: MWMMarkGroupID, title: String,
                        color: BookmarkColor?, description: String) {
    OMBookmarksHelper.updateTrack(id, list: group, title: title, description: description,
                                  color: color ?? BookmarkColor(rawValue: 0)!)
  }

  static func deleteTrack(_ id: MWMTrackID) { manager.delete(bookmarks: [], tracks: [NSNumber(value: id)]) }

  // MARK: - Lists

  static func listName(_ id: MWMMarkGroupID) -> String { manager.getCategoryName(id) }
  static func listDescription(_ id: MWMMarkGroupID) -> String { manager.getCategoryDescription(id) }

  static func saveList(_ id: MWMMarkGroupID, name: String, description: String) {
    manager.setCategory(id, name: name)
    manager.setCategory(id, description: description)
  }

  static func deleteList(_ id: MWMMarkGroupID) {
    // The place page may show an item from this list; close it so nothing edits a deleted item.
    FrameworkHelper.deactivateMapSelection()
    manager.deleteCategory(id)
  }
}
