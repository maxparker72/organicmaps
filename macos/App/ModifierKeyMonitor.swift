import AppKit
import Combine

/// Publishes the current Option modifier state so SwiftUI views can re-render
/// labels (e.g. "From here" → "Insert at front") while the key is held.
final class ModifierKeyMonitor: ObservableObject {
  @Published var isOptionPressed = false

  private var monitor: Any?
  private var activation: NSObjectProtocol?

  init() {
    monitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
      self?.isOptionPressed = event.modifierFlags.contains(.option)
      return event
    }
    // A local monitor misses a release while another app is active; re-read on coming back.
    activation = NotificationCenter.default.addObserver(
      forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
      self?.isOptionPressed = NSEvent.modifierFlags.contains(.option)
    }
  }

  deinit {
    if let monitor { NSEvent.removeMonitor(monitor) }
    if let activation { NotificationCenter.default.removeObserver(activation) }
  }
}
