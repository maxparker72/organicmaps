import AppKit
import Foundation

/// Chooses the engine's folders and exports them as `MWM_RESOURCES_DIR` and
/// `MWM_WRITABLE_DIR`, which `libs/platform/platform_mac.mm` reads once (both
/// must be set). The writable folder holds bookmarks, downloaded maps and
/// settings. It is fixed: moving it while the engine writes to it could strand
/// edits, so there is no setting for it (D-14).
enum DataDirectoryManager {
  /// Fixed folder name, independent of the app's display name, so renaming the
  /// app never strands the user's data.
  private static let folderName = "com.maxparker72.mapo"

  /// Called from `MapoApp.init()` *before* any C++ code touches `Platform`.
  /// Variables already in the launch environment win, for debugging.
  static func configureEnvironment() {
    if getenv("MWM_RESOURCES_DIR") == nil {
      setenv("MWM_RESOURCES_DIR", resourcesDirectory().path + "/", 1)
    }
    if getenv("MWM_WRITABLE_DIR") == nil {
      let writable = defaultDirectory()
      try? FileManager.default.createDirectory(at: writable, withIntermediateDirectories: true)
      setenv("MWM_WRITABLE_DIR", writable.path + "/", 1)
    }
  }

  /// Debug builds read the repo's `data/` (found from this source file's path),
  /// so style and data edits show up without a Release build. Release builds use
  /// the copy bundled into Resources.
  private static func resourcesDirectory() -> URL {
    #if DEBUG
    let repo = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()  // App
      .deletingLastPathComponent()  // macos
      .deletingLastPathComponent()
    let data = repo.appendingPathComponent("data", isDirectory: true)
    if FileManager.default.fileExists(atPath: data.path) { return data }
    #endif
    return URL(fileURLWithPath: Bundle.main.resourcePath!, isDirectory: true)
  }

  /// The directory the engine is actually using, as set by configureEnvironment().
  static func currentDirectory() -> URL {
    if let env = getenv("MWM_WRITABLE_DIR") { return URL(fileURLWithPath: String(cString: env), isDirectory: true) }
    return defaultDirectory()
  }

  static func defaultDirectory() -> URL {
    let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
    return support.appendingPathComponent(folderName, isDirectory: true)
  }

  static func revealInFinder() {
    NSWorkspace.shared.activateFileViewerSelecting([currentDirectory()])
  }
}
