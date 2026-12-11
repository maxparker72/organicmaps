import Foundation

/// Switches for features that are built but not offered yet.
enum FeatureFlags {
  /// Projects and filters are tabled while the core is hardened (D-13). Their code stays; this hides
  /// every way to reach them, so nothing can isolate or filter the library.
  static let projectsAndFilters = false
}
