import SwiftUI

extension BookmarkColor {
  /// Selectable colors offered in the editor (matches the iOS palette order).
  static let palette: [BookmarkColor] = [
    .red, .pink, .purple, .deepPurple, .blue, .lightBlue, .cyan, .teal,
    .green, .lime, .yellow, .orange, .deepOrange, .brown, .gray, .blueGray,
  ]

  // The engine's preset colors (kml::ColorFromPredefinedColor in libs/kml/types.hpp), so a swatch, the
  // color it writes and the name shown for a stored color all agree. Explicit sRGB components, because
  // dynamic system colors live in a catalogue colorspace the engine can't read.
  var rgbComponents: (CGFloat, CGFloat, CGFloat) {
    let (r, g, b): (CGFloat, CGFloat, CGFloat)
    switch self {
    case .red: (r, g, b) = (229, 27, 35)
    case .pink: (r, g, b) = (255, 65, 130)
    case .purple: (r, g, b) = (155, 36, 178)
    case .deepPurple: (r, g, b) = (102, 57, 191)
    case .blue: (r, g, b) = (0, 102, 204)
    case .lightBlue: (r, g, b) = (36, 156, 242)
    case .cyan: (r, g, b) = (20, 190, 205)
    case .teal: (r, g, b) = (0, 165, 140)
    case .green: (r, g, b) = (60, 140, 60)
    case .lime: (r, g, b) = (147, 191, 57)
    case .yellow: (r, g, b) = (255, 200, 0)
    case .orange: (r, g, b) = (255, 150, 0)
    case .deepOrange: (r, g, b) = (240, 100, 50)
    case .brown: (r, g, b) = (128, 70, 51)
    case .gray: (r, g, b) = (115, 115, 115)
    case .blueGray: (r, g, b) = (89, 115, 128)
    default: (r, g, b) = (128, 128, 128)
    }
    return (r / 255, g / 255, b / 255)
  }

  var nsColor: NSColor {
    let (r, g, b) = rgbComponents
    return NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
  }

  /// Maps an arbitrary NSColor (e.g. a track's stored colour) to the nearest
  /// palette entry by RGB distance, so the editor reflects the current colour.
  static func closest(to color: NSColor) -> BookmarkColor {
    let target = color.usingColorSpace(.sRGB) ?? color
    let r = target.redComponent, g = target.greenComponent, b = target.blueComponent
    return BookmarkColor.palette.min(by: { lhs, rhs in
      let (lr, lg, lb) = lhs.rgbComponents
      let (rr, rg, rb) = rhs.rgbComponents
      return (lr-r)*(lr-r) + (lg-g)*(lg-g) + (lb-b)*(lb-b)
           < (rr-r)*(rr-r) + (rg-g)*(rg-g) + (rb-b)*(rb-b)
    }) ?? .red
  }

  var displayName: String {
    switch self {
    case .red: return "Red"
    case .pink: return "Pink"
    case .purple: return "Purple"
    case .deepPurple: return "Deep Purple"
    case .blue: return "Blue"
    case .lightBlue: return "Light Blue"
    case .cyan: return "Cyan"
    case .teal: return "Teal"
    case .green: return "Green"
    case .lime: return "Lime"
    case .yellow: return "Yellow"
    case .orange: return "Orange"
    case .deepOrange: return "Deep Orange"
    case .brown: return "Brown"
    case .gray: return "Gray"
    case .blueGray: return "Blue Gray"
    default: return "None"
    }
  }
}
