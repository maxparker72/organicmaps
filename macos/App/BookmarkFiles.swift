import AppKit
import UniformTypeIdentifiers

/// Import/export of bookmark files (KML/KMZ/GPX/GeoJSON) using native panels.
enum BookmarkFiles {
  private static var manager: BookmarksManager { BookmarksManager.shared() }

  static let importContentTypes: [UTType] = {
    ["kml", "kmz", "gpx", "geojson", "json"].compactMap { UTType(filenameExtension: $0) }
  }()

  /// Prompt for files or folders to import. Multi-file / folder selections
  /// show the destination sheet from `ImportCoordinator`; a single-file
  /// selection loads immediately (zero-friction path preserved).
  @MainActor
  static func runImportPanel() {
    ImportCoordinator.shared.runOpenPanel()
  }

  /// Export a list: build the archive, then let the user choose where to save it.
  static func exportList(_ id: MWMMarkGroupID, fileType: FileType, suggestedName: String) {
    manager.shareCategory(id, fileType: fileType) { status, url in
      guard status == .success, let url else { return fail("Couldn't export the list", status) }
      save(temporaryURL: url, suggestedName: suggestedName, ext: url.pathExtension)
    }
  }

  static func exportTrack(_ id: MWMTrackID, fileType: FileType, suggestedName: String) {
    manager.shareTrack(id, fileType: fileType) { status, url in
      guard status == .success, let url else { return fail("Couldn't export the track", status) }
      save(temporaryURL: url, suggestedName: suggestedName, ext: url.pathExtension)
    }
  }

  /// Bundle every category into one KMZ archive (engine API used by iOS's
  /// "Share all") and save it to a user-chosen file. The resulting archive
  /// can be reimported via the same Import flow to restore.
  static func runBackupPanel() {
    let dateFormatter = DateFormatter()
    dateFormatter.dateFormat = "yyyy-MM-dd"
    let panel = NSSavePanel()
    panel.nameFieldStringValue = "mapo-Backup-\(dateFormatter.string(from: Date())).kmz"
    if let kmz = UTType(filenameExtension: "kmz") {
      panel.allowedContentTypes = [kmz]
    }
    guard panel.runModal() == .OK, let destination = panel.url else { return }
    manager.shareAllCategories { status, url in
      guard status == .success, let url else { return fail("Couldn't back up your bookmarks", status) }
      write(url, to: destination, failure: "Couldn't save the backup")
    }
  }

  private static func save(temporaryURL: URL, suggestedName: String, ext: String) {
    let panel = NSSavePanel()
    panel.nameFieldStringValue = "\(suggestedName).\(ext)"
    if let type = UTType(filenameExtension: ext) {
      panel.allowedContentTypes = [type]
    }
    guard panel.runModal() == .OK, let destination = panel.url else { return manager.finishSharing() }
    write(temporaryURL, to: destination, failure: "Couldn't save the file")
  }

  /// Copies the engine's temporary archive to `destination`, replacing an existing file only once the
  /// copy exists, so a failed save never deletes the previous file.
  private static func write(_ source: URL, to destination: URL, failure: String) {
    defer { manager.finishSharing() }
    let fm = FileManager.default
    do {
      let staged = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + destination.pathExtension)
      try fm.copyItem(at: source, to: staged)
      if fm.fileExists(atPath: destination.path) {
        _ = try fm.replaceItemAt(destination, withItemAt: staged)
      } else {
        try fm.moveItem(at: staged, to: destination)
      }
    } catch {
      alert(failure, detail: error.localizedDescription)
    }
  }

  private static func fail(_ message: String, _ status: BookmarksShareStatus) {
    manager.finishSharing()
    let detail: String
    switch status {
    case .emptyCategory: detail = "There is nothing to export."
    case .archiveError: detail = "The archive couldn't be created."
    case .fileError: detail = "The file couldn't be written."
    case .success: detail = "The file is missing."
    @unknown default: detail = ""
    }
    alert(message, detail: detail)
  }

  private static func alert(_ message: String, detail: String) {
    let alert = NSAlert()
    alert.alertStyle = .warning
    alert.messageText = message
    alert.informativeText = detail
    alert.runModal()
  }
}
