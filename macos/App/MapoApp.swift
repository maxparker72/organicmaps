import SwiftUI

extension Notification.Name {
  /// Posted by the "Find in Library" command. ContentView listens, opens the
  /// navigator if hidden, and focuses its search field.
  static let omFindInLibrary = Notification.Name("omFindInLibrary")
  /// Posted by Cmd-Y and the navigator's Space key. ContentView toggles the
  /// Quick Look sheet, resolving the target item from the selection.
  static let omToggleQuickLook = Notification.Name("omToggleQuickLook")
  /// Posted by FilterView's "Select Matching" button with userInfo
  /// {"bookmarks": [UInt64], "tracks": [UInt64]}. ContentView replaces the
  /// navigator selection with those ids so the user can run bulk ops
  /// against the filter result.
  static let omSelectMatchingFilter = Notification.Name("omSelectMatchingFilter")
  /// Posted by the View menu's Search and Info Pane commands; ContentView toggles them, so the
  /// shortcuts work even when the toolbar is hidden.
  static let omToggleSearch = Notification.Name("omToggleSearch")
  static let omToggleInfoPane = Notification.Name("omToggleInfoPane")
}

@main
struct MapoApp: App {
  @Environment(\.openWindow) private var openWindow
  @StateObject private var layers = LayersModel()

  init() {
    // Touching CoreApi's Logger installs its hooks, so engine logs reach the
    // unified log (subsystem com.maxparker72.mapo) instead of a lost stderr.
    _ = Logger.canLog(.info)
    // Before anything constructs the C++ Platform singleton, which reads the
    // data folders once and caches them.
    DataDirectoryManager.configureEnvironment()
  }

  var body: some Scene {
    // A single main window: the map engine exists once per process (D-08).
    Window("mapo", id: "main") {
      ContentView()
    }
    .windowStyle(.titleBar)
    .windowToolbarStyle(.unified)
    .commands {
      CommandGroup(after: .newItem) {
        Button("Download Maps…") {
          openWindow(id: "maps-manager")
        }
        .keyboardShortcut("d", modifiers: [.command, .shift])
        Button("Import Bookmarks…") {
          BookmarkFiles.runImportPanel()
        }
        .keyboardShortcut("i", modifiers: [.command, .shift])
        Button("Normalize Bookmarks & Tracks…") { Self.confirmNormalize() }
        Button("Back Up Bookmarks…") {
          BookmarkFiles.runBackupPanel()
        }
      }
      if FeatureFlags.projectsAndFilters {
        CommandMenu("Filter") {
          Button("Filter Bookmarks…") { openWindow(id: "filter-builder") }
            .keyboardShortcut("f", modifiers: [.command, .shift])
          SavedFiltersMenu()
          Button("Clear Filter") {
            BookmarksManager.shared().setUserCategoriesVisible(true)
            OMBookmarksHelper.showAllItems()
            NotificationCenter.default.post(name: .omItemVisibilityChanged, object: nil)
            SavedFiltersStore.shared.setActive(nil)
          }
        }
      }
      CommandGroup(after: .textEditing) {
        Button("Find in Library") {
          NotificationCenter.default.post(name: .omFindInLibrary, object: nil)
        }
        .keyboardShortcut("l", modifiers: [.command, .shift])
      }
      // Map controls live in the menu bar / shortcuts to keep the map clean.
      CommandGroup(after: .sidebar) {
        Button("Search") { NotificationCenter.default.post(name: .omToggleSearch, object: nil) }
          .keyboardShortcut("f", modifiers: .command)
        Button("Info Pane") { NotificationCenter.default.post(name: .omToggleInfoPane, object: nil) }
          .keyboardShortcut("i", modifiers: .command)
        Divider()
        // "=" so Cmd-= works on keyboards where + needs Shift; the menu shows it as Cmd-=.
        Button("Zoom In") { OMMapControls.zoomIn() }
          .keyboardShortcut("=", modifiers: .command)
        Button("Zoom Out") { OMMapControls.zoomOut() }
          .keyboardShortcut("-", modifiers: .command)
        Button("My Location") { OMLocationController.followMyPosition() }
          .keyboardShortcut("l", modifiers: .command)
        Button("Orient North") { OMMapControls.rotateToNorth() }
          .keyboardShortcut("n", modifiers: [.command, .shift])
        Menu("Map Layers") {
          Toggle("Subway", isOn: Binding(get: { layers.subway }, set: layers.setSubway))
            .keyboardShortcut("1", modifiers: [.command, .option])
          Toggle("Contour Lines", isOn: Binding(get: { layers.isolines }, set: layers.setIsolines))
            .keyboardShortcut("2", modifiers: [.command, .option])
          Toggle("Outdoor", isOn: Binding(get: { layers.outdoor }, set: layers.setOutdoor))
            .keyboardShortcut("3", modifiers: [.command, .option])
          Toggle("Hiking", isOn: Binding(get: { layers.hiking }, set: layers.setHiking))
            .keyboardShortcut("4", modifiers: [.command, .option])
          Toggle("Cycling", isOn: Binding(get: { layers.cycling }, set: layers.setCycling))
            .keyboardShortcut("5", modifiers: [.command, .option])
        }
        Divider()
        Button("Quick Look") {
          NotificationCenter.default.post(name: .omToggleQuickLook, object: nil)
        }
        .keyboardShortcut("y", modifiers: .command)
      }
    }

    Window("Download Maps", id: "maps-manager") {
      MapsManagerView()
    }

    Window("Filter Bookmarks", id: "filter-builder") {
      FilterView()
    }

    Settings {
      PreferencesView()
    }
  }
}


extension MapoApp {
  /// Normalize rewrites styling across the whole library and can't be undone (D-09), so it asks first
  /// and says what it did.
  static func confirmNormalize() {
    let alert = NSAlert()
    alert.messageText = "Normalize all bookmarks and tracks?"
    alert.informativeText = "Every track gets the standard line width, and custom colors change to the nearest of the 16 palette colors, in every list. This can't be undone; back up your bookmarks first if you may want the old styling."
    alert.addButton(withTitle: "Normalize")
    alert.addButton(withTitle: "Cancel")
    guard alert.runModal() == .alertFirstButtonReturn else { return }
    let changed = OMBookmarksHelper.normalizeAllItems()
    NotificationCenter.default.post(name: .omBookmarkItemsChanged, object: nil)
    let done = NSAlert()
    done.messageText = changed == 0 ? "Everything was already normalized." : "Normalized \(changed) item\(changed == 1 ? "" : "s")."
    done.runModal()
  }
}
/// Renders the saved-filter list inside the Filter menu. Pulled out so it can
/// observe `SavedFiltersStore.shared` and refresh as filters are added or
/// renamed without rebuilding the menu structure manually.
private struct SavedFiltersMenu: View {
  @ObservedObject private var saved = SavedFiltersStore.shared

  var body: some View {
    Menu("Apply Saved Filter") {
      if saved.filters.isEmpty {
        Text("No saved filters yet").foregroundStyle(.secondary)
      } else {
        ForEach(saved.filters) { filter in
          Button(filter.name) {
            FilterModel.applyOneShot(filter)
            saved.setActive(filter.id)
          }
        }
      }
    }
    .disabled(saved.filters.isEmpty)
  }
}
