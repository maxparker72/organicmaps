import AppKit
import Foundation

extension Notification.Name {
  /// Posted after a setting that other views mirror (map style, 3D, default router) changes.
  static let omPreferencesChanged = Notification.Name("omPreferencesChanged")
}

/// Two-way binding to OMPreferences, shared by the Settings window and the toolbar so they
/// never disagree. Re-reads the engine when map overlays change (the Outdoor layer switches style).
final class PreferencesModel: NSObject, ObservableObject, MapOverlayManagerObserver {
  static let shared = PreferencesModel()

  /// True while values are re-read from the engine, so didSet doesn't write them back.
  private var reloading = false

  /// Light or dark map. System follows macOS, live, like iOS's Auto theme.
  enum MapAppearance: Int, CaseIterable, Identifiable {
    case system, light, dark
    var id: Int { rawValue }
    var title: String { ["System", "Light", "Dark"][rawValue] }
  }
  /// Map style family; light or dark comes from the appearance.
  enum StyleFamily: Int, CaseIterable, Identifiable {
    case `default`, vehicle, outdoors
    var id: Int { rawValue }
    var title: String { ["Default", "Vehicle", "Outdoors"][rawValue] }
  }

  private static let appearanceKey = "OMMapAppearance"
  @Published var appearance: MapAppearance = MapAppearance(
    rawValue: UserDefaults.standard.integer(forKey: PreferencesModel.appearanceKey)) ?? .system {
    didSet {
      UserDefaults.standard.set(appearance.rawValue, forKey: Self.appearanceKey)
      applyAppearance()
    }
  }
  private var appearanceObservation: NSKeyValueObservation?

  var styleFamily: StyleFamily {
    get {
      switch mapStyle {
      case .vehicleLight, .vehicleDark: return .vehicle
      case .outdoorsLight, .outdoorsDark: return .outdoors
      default: return .default
      }
    }
    set { mapStyle = Self.style(newValue, dark: isDark) }
  }

  private var isDark: Bool {
    switch appearance {
    case .light: return false
    case .dark: return true
    case .system: return NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }
  }

  private static func style(_ family: StyleFamily, dark: Bool) -> OMMapStyleKind {
    switch family {
    case .default: return dark ? .defaultDark : .defaultLight
    case .vehicle: return dark ? .vehicleDark : .vehicleLight
    case .outdoors: return dark ? .outdoorsDark : .outdoorsLight
    }
  }

  /// Puts the map in the light or dark variant of its current style.
  func applyAppearance() {
    let target = Self.style(styleFamily, dark: isDark)
    if target != mapStyle { mapStyle = target }
  }

  struct MapLanguage: Identifiable, Hashable {
    let code: String
    let name: String
    var id: String { code }
  }

  let availableMapLanguages: [MapLanguage] = {
    OMPreferences.supportedMapLanguages().compactMap {
      guard let code = $0["code"], let name = $0["name"] else { return nil }
      return MapLanguage(code: code, name: name)
    }
  }()

  @Published var units: OMUnits {
    didSet { if !reloading, oldValue != units { OMPreferences.setUnits(units) } }
  }
  @Published var mapLanguage: String {
    didSet { if !reloading, oldValue != mapLanguage { OMPreferences.setMapLanguageCode(mapLanguage) } }
  }
  @Published var transliteration: Bool {
    didSet { if !reloading, oldValue != transliteration { OMPreferences.setTransliteration(transliteration) } }
  }
  @Published var largeFonts: Bool {
    didSet { if !reloading, oldValue != largeFonts { OMPreferences.setLargeFonts(largeFonts) } }
  }

  @Published var mapStyle: OMMapStyleKind {
    didSet { if !reloading, oldValue != mapStyle { OMPreferences.setMapStyle(mapStyle); changed() } }
  }
  @Published var buildings3D: Bool {
    didSet { if !reloading, oldValue != buildings3D { OMPreferences.setBuildings3D(buildings3D); changed() } }
  }
  @Published var bookmarkPlacement: OMBookmarkTextPlacement {
    didSet { if !reloading, oldValue != bookmarkPlacement { OMPreferences.setBookmarkTextPlacement(bookmarkPlacement) } }
  }

  @Published var showDownloadedRegions: Bool {
    didSet { if !reloading, oldValue != showDownloadedRegions { OMPreferences.setShowDownloadedRegions(showDownloadedRegions) } }
  }

  @Published var defaultRouter: Int {
    didSet { if !reloading, oldValue != defaultRouter { OMPreferences.setDefaultRouterType(defaultRouter); changed() } }
  }
  @Published var avoidTolls: Bool {
    didSet { if !reloading, oldValue != avoidTolls { OMPreferences.setAvoidTolls(avoidTolls) } }
  }
  @Published var avoidMotorways: Bool {
    didSet { if !reloading, oldValue != avoidMotorways { OMPreferences.setAvoidMotorways(avoidMotorways) } }
  }
  @Published var avoidFerries: Bool {
    didSet { if !reloading, oldValue != avoidFerries { OMPreferences.setAvoidFerries(avoidFerries) } }
  }
  @Published var avoidDirty: Bool {
    didSet { if !reloading, oldValue != avoidDirty { OMPreferences.setAvoidDirty(avoidDirty) } }
  }

  private override init() {
    units = OMPreferences.units()
    let storedLang = OMPreferences.mapLanguageCode()
    let knownCodes = Set(availableMapLanguages.map { $0.code })
    if knownCodes.contains(storedLang) {
      mapLanguage = storedLang
    } else {
      mapLanguage = "en"
      OMPreferences.setMapLanguageCode("en")  // persist fallback so the rest of the app agrees
    }
    transliteration = OMPreferences.transliteration()
    largeFonts = OMPreferences.largeFonts()
    mapStyle = OMPreferences.mapStyle()
    buildings3D = OMPreferences.buildings3D()
    bookmarkPlacement = OMPreferences.bookmarkTextPlacement()
    showDownloadedRegions = OMPreferences.showDownloadedRegions()
    defaultRouter = OMPreferences.defaultRouterType()
    avoidTolls = OMPreferences.avoidTolls()
    avoidMotorways = OMPreferences.avoidMotorways()
    avoidFerries = OMPreferences.avoidFerries()
    avoidDirty = OMPreferences.avoidDirty()
    super.init()
    MapOverlayManager.add(self)
    appearanceObservation = NSApp?.observe(\.effectiveAppearance) { [weak self] _, _ in
      DispatchQueue.main.async { self?.applyAppearance() }
    }
    applyAppearance()
  }

  /// Re-reads the values other parts of the app can change: the map style (Outdoor layer),
  /// 3D buildings (toolbar), the router (route planner) and its avoid options.
  func reload() {
    reloading = true
    defer { reloading = false }
    mapStyle = OMPreferences.mapStyle()
    buildings3D = OMPreferences.buildings3D()
    defaultRouter = OMPreferences.defaultRouterType()
    avoidTolls = OMPreferences.avoidTolls()
    avoidMotorways = OMPreferences.avoidMotorways()
    avoidFerries = OMPreferences.avoidFerries()
    avoidDirty = OMPreferences.avoidDirty()
  }

  private func changed() {
    NotificationCenter.default.post(name: .omPreferencesChanged, object: nil)
  }

  // MARK: - MapOverlayManagerObserver

  func onMapOverlayUpdated() { reload() }
}
