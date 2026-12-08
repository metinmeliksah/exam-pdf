import Foundation
import PDFKit
import Combine
import AppKit
import IOKit.hid

// MARK: - Güvenli Kalem & Grafik Tablet NSEvent Uzantıları
extension NSEvent {
    /// Olayın harici kalem (stylus) veya grafik tabletten gelip gelmediğini güvenle kontrol eder.
    /// NSEvent.subtype veya pointingDeviceType desteklemeyen olay tiplerinde doğrudan çağrıldığında
    /// fırlatılan NSInvalidArgumentException (AppKit SIGABRT crash) hatasını kesin olarak önler.
    var isStylusOrTabletEvent: Bool {
        switch self.type {
        case .tabletPoint, .tabletProximity:
            return true
        case .leftMouseDown, .leftMouseUp, .leftMouseDragged,
             .rightMouseDown, .rightMouseUp, .rightMouseDragged,
             .otherMouseDown, .otherMouseUp, .otherMouseDragged,
             .mouseMoved:
            if self.subtype == .tabletPoint || self.subtype == .tabletProximity {
                return true
            }
            let dev = self.pointingDeviceType
            if dev == .pen || dev == .eraser {
                return true
            }
            if Thread.isMainThread {
                let isActiveHIDStylus = MainActor.assumeIsolated {
                    StylusManager.shared.isStylusInProximity || StylusManager.shared.isTipTouching
                }
                if isActiveHIDStylus {
                    return true
                }
            }
            return false
        default:
            return false
        }
    }

    /// Olayın türüne bakarak güvenli biçimde pointingDeviceType döndürür (çökme korumalı).
    var safePointingDeviceType: NSEvent.PointingDeviceType {
        switch self.type {
        case .tabletPoint, .tabletProximity,
             .leftMouseDown, .leftMouseUp, .leftMouseDragged,
             .rightMouseDown, .rightMouseUp, .rightMouseDragged,
             .otherMouseDown, .otherMouseUp, .otherMouseDragged,
             .mouseMoved:
            let dev = self.pointingDeviceType
            if dev != .unknown {
                return dev
            }
            if Thread.isMainThread {
                return MainActor.assumeIsolated {
                    let hidDev = StylusManager.shared.currentDeviceType
                    return hidDev != .unknown ? hidDev : .pen
                }
            }
            return .unknown
        default:
            return .unknown
        }
    }
}

// MARK: - Viewport State (Sayfa, Yakınlaştırma ve Odak Noktası)
struct ViewportState: Codable, Equatable {
    var pageIndex: Int
    var scaleFactor: CGFloat
    var pointX: CGFloat
    var pointY: CGFloat

    var point: CGPoint {
        CGPoint(x: pointX, y: pointY)
    }

    init(pageIndex: Int, scaleFactor: CGFloat, point: CGPoint) {
        self.pageIndex = pageIndex
        self.scaleFactor = scaleFactor
        self.pointX = point.x
        self.pointY = point.y
    }
}

// MARK: - Recent File Item
struct RecentFileItem: Identifiable, Codable, Equatable {
    var id: String { path }
    let path: String
    let fileName: String
    var lastPageIndex: Int      // 0-based page index
    var pageCount: Int
    var lastOpened: Date

    var url: URL {
        URL(fileURLWithPath: path)
    }

    var fileExists: Bool {
        FileManager.default.fileExists(atPath: path)
    }
}

// MARK: - Display Mode
enum AppDisplayMode: Int, CaseIterable, Identifiable {
    case continuous = 0
    case single = 1
    case twoPages = 2

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .continuous: return "Sürekli Kaydırma"
        case .single: return "Tek Sayfa"
        case .twoPages: return "Çift Sayfa Sürekli"
        }
    }

    var pdfDisplayMode: PDFDisplayMode {
        switch self {
        case .continuous: return .singlePageContinuous
        case .single: return .singlePage
        case .twoPages: return .twoUpContinuous
        }
    }
}

// MARK: - Eraser Size Preset
enum EraserSizePreset: Double, CaseIterable, Identifiable {
    case small = 14
    case medium = 20
    case large = 32

    var id: Double { rawValue }

    var title: String {
        switch self {
        case .small: return "Küçük (14 pt)"
        case .medium: return "Normal (20 pt)"
        case .large: return "Büyük (32 pt)"
        }
    }
}

// MARK: - Pressure Sensitivity Preset (Basınç Tepki Eğrisi)
enum PressureSensitivityPreset: Int, CaseIterable, Identifiable {
    case soft = 0
    case natural = 1
    case firm = 2

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .soft: return "Yumuşak (Hassas)"
        case .natural: return "Doğal (Dengeli)"
        case .firm: return "Sert (Kontrollü)"
        }
    }

    var subtitle: String {
        switch self {
        case .soft: return "Hafif dokunuşlarda bile dolgun hatlar verir"
        case .natural: return "Standart dengeli orantılı basınç tepkisi"
        case .firm: return "Kalın çizgiler için daha fazla baskı gerektirir"
        }
    }

    var exponent: CGFloat {
        switch self {
        case .soft: return 0.65
        case .natural: return 1.0
        case .firm: return 1.45
        }
    }
}

// MARK: - Tablet ve Kalem Kısayol Tuşu Yuvaları (8 ExpressKey + 2 Kalem Gövde Tuşu)
enum TabletShortcutSlot: Int, CaseIterable, Identifiable, Codable {
    case k1 = 1
    case k2 = 2
    case k3 = 3
    case k4 = 4
    case k5 = 5
    case k6 = 6
    case k7 = 7
    case k8 = 8
    case penButton1 = 9
    case penButton2 = 10

    var id: Int { rawValue }

    static var expressKeySlots: [TabletShortcutSlot] {
        [.k1, .k2, .k3, .k4, .k5, .k6, .k7, .k8]
    }

    static var upperGroupSlots: [TabletShortcutSlot] {
        [.k1, .k2, .k3, .k4]
    }

    static var lowerGroupSlots: [TabletShortcutSlot] {
        [.k5, .k6, .k7, .k8]
    }

    static var penButtonSlots: [TabletShortcutSlot] {
        [.penButton1, .penButton2]
    }

    var shortBadge: String {
        switch self {
        case .k1: return "K1"
        case .k2: return "K2"
        case .k3: return "K3"
        case .k4: return "K4"
        case .k5: return "K5"
        case .k6: return "K6"
        case .k7: return "K7"
        case .k8: return "K8"
        case .penButton1: return "P1"
        case .penButton2: return "P2"
        }
    }

    var title: String {
        switch self {
        case .k1: return "1. Kısayol Tuşu (K1)"
        case .k2: return "2. Kısayol Tuşu (K2)"
        case .k3: return "3. Kısayol Tuşu (K3)"
        case .k4: return "4. Kısayol Tuşu (K4)"
        case .k5: return "5. Kısayol Tuşu (K5)"
        case .k6: return "6. Kısayol Tuşu (K6)"
        case .k7: return "7. Kısayol Tuşu (K7)"
        case .k8: return "8. Kısayol Tuşu (K8)"
        case .penButton1: return "Kalem Alt Tuşu (Uca Yakın)"
        case .penButton2: return "Kalem Üst Tuşu"
        }
    }

    var subtitle: String {
        switch self {
        case .k1: return "Üst Grup • 1. Tuş (En Üst)"
        case .k2: return "Üst Grup • 2. Tuş"
        case .k3: return "Üst Grup • 3. Tuş"
        case .k4: return "Üst Grup • 4. Tuş"
        case .k5: return "Alt Grup • 5. Tuş"
        case .k6: return "Alt Grup • 6. Tuş"
        case .k7: return "Alt Grup • 7. Tuş"
        case .k8: return "Alt Grup • 8. Tuş (En Alt)"
        case .penButton1: return "Kalem Gövdesi • 1. Tuş"
        case .penButton2: return "Kalem Gövdesi • 2. Tuş"
        }
    }

    var defaultAction: TabletShortcutAction {
        switch self {
        case .k1: return .pen
        case .k2: return .highlighter
        case .k3: return .eraser
        case .k4: return .cursorTool
        case .k5: return .nextPenColor
        case .k6: return .undo
        case .k7: return .zoomIn
        case .k8: return .zoomOut
        case .penButton1: return .togglePenEraser
        case .penButton2: return .eraser
        }
    }
}

// MARK: - Tablet Kısayol Tuşuna Atanabilir İşlevler
enum TabletShortcutAction: String, CaseIterable, Identifiable, Codable {
    // Araç Geçişleri
    case pen = "pen"
    case highlighter = "highlighter"
    case eraser = "eraser"
    case togglePenEraser = "togglePenEraser"
    case togglePenHighlighter = "togglePenHighlighter"
    case cycleTools = "cycleTools"
    case textTool = "textTool"
    case cursorTool = "cursorTool"

    // Renk & Boyut
    case nextPenColor = "nextPenColor"
    case increaseBrushSize = "increaseBrushSize"
    case decreaseBrushSize = "decreaseBrushSize"

    // Düzenleme & Kayıt
    case undo = "undo"
    case redo = "redo"
    case clearPageAnnotations = "clearPageAnnotations"
    case saveDocument = "saveDocument"

    // Gezinme & Görünüm
    case quickJumpAnswerKey = "quickJumpAnswerKey"
    case nextPage = "nextPage"
    case previousPage = "previousPage"
    case zoomIn = "zoomIn"
    case zoomOut = "zoomOut"
    case zoomFit = "zoomFit"

    // Devre Dışı
    case disabled = "disabled"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .pen: return "Kalem Aracı"
        case .highlighter: return "Fosforlu Kalem"
        case .eraser: return "Silgi Aracı"
        case .togglePenEraser: return "Kalem ↔ Silgi Değiştir"
        case .togglePenHighlighter: return "Kalem ↔ Fosforlu Değiştir"
        case .cycleTools: return "Araçlar Arasında Sırayla Geç"
        case .textTool: return "Metin Ekleme Aracı"
        case .cursorTool: return "El Aracı (Sayfayı Kaydır / Gezin)"
        case .nextPenColor: return "Sonraki Kalem Rengi"
        case .increaseBrushSize: return "Çizgi / Silgi Boyutunu Büyüt"
        case .decreaseBrushSize: return "Çizgi / Silgi Boyutunu Küçült"
        case .undo: return "Geri Al (⌘Z)"
        case .redo: return "Yinele (⇧⌘Z)"
        case .clearPageAnnotations: return "Sayfadaki Çizimleri Temizle"
        case .saveDocument: return "Belgeyi Kaydet (⌘S)"
        case .quickJumpAnswerKey: return "Cevap Anahtarına Git / Dön (⌘J)"
        case .nextPage: return "Sonraki Sayfaya Geç"
        case .previousPage: return "Önceki Sayfaya Geç"
        case .zoomIn: return "Yakınlaştır (Zoom +)"
        case .zoomOut: return "Uzaklaştır (Zoom -)"
        case .zoomFit: return "Sayfayı Ekrana Sığdır"
        case .disabled: return "İşlev Yok (Devre Dışı)"
        }
    }

    var iconName: String {
        switch self {
        case .pen: return "pencil.tip"
        case .highlighter: return "highlighter"
        case .eraser: return "eraser.fill"
        case .togglePenEraser: return "arrow.left.arrow.right"
        case .togglePenHighlighter: return "scribble.variable"
        case .cycleTools: return "square.stack.3d.up.fill"
        case .textTool: return "character.textbox"
        case .cursorTool: return "hand.raised.fill"
        case .nextPenColor: return "paintpalette.fill"
        case .increaseBrushSize: return "plus.circle.fill"
        case .decreaseBrushSize: return "minus.circle.fill"
        case .undo: return "arrow.uturn.backward"
        case .redo: return "arrow.uturn.forward"
        case .clearPageAnnotations: return "trash.fill"
        case .saveDocument: return "square.and.arrow.down.fill"
        case .quickJumpAnswerKey: return "key.horizontal.fill"
        case .nextPage: return "arrow.down.doc.fill"
        case .previousPage: return "arrow.up.doc.fill"
        case .zoomIn: return "plus.magnifyingglass"
        case .zoomOut: return "minus.magnifyingglass"
        case .zoomFit: return "arrow.up.left.and.down.right.magnifyingglass"
        case .disabled: return "nosign"
        }
    }
}

// MARK: - AppSettings
@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let resumeLastPageEnabled = "resumeLastPageEnabled"
        static let savedPagePositions    = "savedPagePositions"      // [String: Int] (canonical path -> 0-based index)
        static let recentFiles           = "recentFiles"            // JSON encoded [RecentFileItem]
        static let displayMode           = "appDisplayMode"         // Int
        static let autoSaveEnabled       = "autoSaveEnabled"        // Bool
        static let embedChangesIntoPDFEnabled = "embedChangesIntoPDFEnabled" // Bool
        static let pageVaultQuotaMB      = "pageVaultQuotaMB"       // Int (MB)
        static let eraserRadius          = "appEraserRadius"        // Double
        static let pinnedPages           = "PDFReader_PinnedPages"  // [String: Int] (canonical path -> 0-based page index)
        static let pinnedViewportStates  = "PDFReader_PinnedViewportStates" // [String: Data] (canonical path -> ViewportState)
        static let scrollWheelZoomsDirectly = "scrollWheelZoomsDirectly" // Bool
        static let showQuickJumpFloatingWidget = "showQuickJumpFloatingWidget" // Bool
        static let stylusEnabled           = "stylusEnabled"           // Bool
        static let stylusPressureEnabled   = "stylusPressureEnabled"   // Bool
        static let stylusPressurePreset    = "stylusPressurePreset"    // Int (PressureSensitivityPreset)
        static let stylusAutoSwitch        = "stylusAutoSwitch"        // Bool
        static let stylusEraserTipEnabled  = "stylusEraserTipEnabled"  // Bool
        static let stylusPalmRejection     = "stylusPalmRejection"     // Bool
        static let tabletShortcutsEnabled  = "tabletShortcutsEnabled"  // Bool
        static let tabletShortcutMappings  = "tabletShortcutMappings"  // [String: String]
        static let customLearnedKeyCodes   = "customLearnedKeyCodes"   // [String: Int]
    }

    // MARK: - 1. Kaldığı Sayfadan Devam Etme (Varsayılan: Açık/Aktif)
    @Published var resumeLastPageEnabled: Bool {
        didSet {
            defaults.set(resumeLastPageEnabled, forKey: Keys.resumeLastPageEnabled)
        }
    }

    // MARK: - 2. Sayfa Görünüm Modu
    @Published var displayMode: AppDisplayMode {
        didSet {
            defaults.set(displayMode.rawValue, forKey: Keys.displayMode)
        }
    }

    // MARK: - 3. Otomatik Kaydetme
    @Published var autoSaveEnabled: Bool {
        didSet {
            defaults.set(autoSaveEnabled, forKey: Keys.autoSaveEnabled)
        }
    }

    // MARK: - 3a. Değişiklikleri PDF İçine Vektörel Olarak İşleme (Evrensel Uyumluluk)
    @Published var embedChangesIntoPDFEnabled: Bool {
        didSet {
            defaults.set(embedChangesIntoPDFEnabled, forKey: Keys.embedChangesIntoPDFEnabled)
        }
    }

    // MARK: - 3b. Silinen Sayfalar Kasası Kotası (MB)
    @Published var pageVaultQuotaMB: Int {
        didSet {
            defaults.set(pageVaultQuotaMB, forKey: Keys.pageVaultQuotaMB)
            DeletedPageVault.shared.updateMaxQuotaMB(pageVaultQuotaMB)
        }
    }

    // MARK: - 4. Silgi Boyutu
    @Published var eraserRadius: CGFloat {
        didSet {
            defaults.set(Double(eraserRadius), forKey: Keys.eraserRadius)
        }
    }

    // MARK: - 5. Fare Tekerleği ile Doğrudan Yakınlaştırma (Tuşsuz)
    @Published var scrollWheelZoomsDirectly: Bool {
        didSet {
            defaults.set(scrollWheelZoomsDirectly, forKey: Keys.scrollWheelZoomsDirectly)
        }
    }

    // MARK: - 6. Sağ Kenar Cevap Anahtarı Yüzen Butonu
    @Published var showQuickJumpFloatingWidget: Bool {
        didSet {
            defaults.set(showQuickJumpFloatingWidget, forKey: Keys.showQuickJumpFloatingWidget)
        }
    }

    // MARK: - 7. Harici Kalem / Grafik Tablet Desteği
    @Published var stylusEnabled: Bool {
        didSet {
            defaults.set(stylusEnabled, forKey: Keys.stylusEnabled)
        }
    }

    @Published var stylusPressureEnabled: Bool {
        didSet {
            defaults.set(stylusPressureEnabled, forKey: Keys.stylusPressureEnabled)
        }
    }

    @Published var stylusPressurePreset: PressureSensitivityPreset {
        didSet {
            defaults.set(stylusPressurePreset.rawValue, forKey: Keys.stylusPressurePreset)
        }
    }

    @Published var stylusAutoSwitch: Bool {
        didSet {
            defaults.set(stylusAutoSwitch, forKey: Keys.stylusAutoSwitch)
        }
    }

    @Published var stylusEraserTipEnabled: Bool {
        didSet {
            defaults.set(stylusEraserTipEnabled, forKey: Keys.stylusEraserTipEnabled)
        }
    }

    @Published var stylusPalmRejection: Bool {
        didSet {
            defaults.set(stylusPalmRejection, forKey: Keys.stylusPalmRejection)
        }
    }

    @Published var tabletShortcutsEnabled: Bool {
        didSet {
            defaults.set(tabletShortcutsEnabled, forKey: Keys.tabletShortcutsEnabled)
        }
    }

    @Published var tabletShortcutMappings: [String: String] {
        didSet {
            defaults.set(tabletShortcutMappings, forKey: Keys.tabletShortcutMappings)
        }
    }

    @Published var customLearnedKeyCodes: [String: Int] {
        didSet {
            defaults.set(customLearnedKeyCodes, forKey: Keys.customLearnedKeyCodes)
        }
    }

    func shortcutAction(for slot: TabletShortcutSlot) -> TabletShortcutAction {
        let key = String(slot.rawValue)
        if let raw = tabletShortcutMappings[key], let action = TabletShortcutAction(rawValue: raw) {
            return action
        }
        return slot.defaultAction
    }

    func setShortcutAction(_ action: TabletShortcutAction, for slot: TabletShortcutSlot) {
        let key = String(slot.rawValue)
        var copy = tabletShortcutMappings
        copy[key] = action.rawValue
        tabletShortcutMappings = copy
    }

    func learnedKeyCode(for slot: TabletShortcutSlot) -> Int? {
        customLearnedKeyCodes[String(slot.rawValue)]
    }

    func setLearnedKeyCode(_ keyCode: Int?, for slot: TabletShortcutSlot) {
        let key = String(slot.rawValue)
        var copy = customLearnedKeyCodes
        if let code = keyCode {
            // Aynı tuş başka yuvada varsa temizle
            for (k, v) in copy where v == code {
                copy.removeValue(forKey: k)
            }
            copy[key] = code
        } else {
            copy.removeValue(forKey: key)
        }
        customLearnedKeyCodes = copy
    }

    func resetTabletShortcutsToDefault() {
        var defaultMap: [String: String] = [:]
        for slot in TabletShortcutSlot.allCases {
            defaultMap[String(slot.rawValue)] = slot.defaultAction.rawValue
        }
        tabletShortcutMappings = defaultMap
        customLearnedKeyCodes = [:]
    }

    // MARK: - 8. Son Açılan Dosyalar Listesi
    @Published var recentFiles: [RecentFileItem] = []

    private static func migrateLegacyDefaultsIfNeeded() {
        let didMigrateKey = "DidMigrateToMetinMeliksahExamPDF"
        let currentDefaults = UserDefaults.standard
        if !currentDefaults.bool(forKey: didMigrateKey) {
            let legacySuites = ["com.local.ExamPDF", "com.local.PDFReader"]
            for suite in legacySuites {
                let legacyPlistPath = ("~/Library/Preferences/\(suite).plist" as NSString).expandingTildeInPath
                if let dict = NSDictionary(contentsOfFile: legacyPlistPath) as? [String: Any] {
                    for (key, value) in dict {
                        if currentDefaults.object(forKey: key) == nil {
                            currentDefaults.set(value, forKey: key)
                        }
                    }
                } else if let legacy = UserDefaults(suiteName: suite) {
                    let dict = legacy.dictionaryRepresentation()
                    for (key, value) in dict {
                        if currentDefaults.object(forKey: key) == nil {
                            currentDefaults.set(value, forKey: key)
                        }
                    }
                }
            }
            currentDefaults.set(true, forKey: didMigrateKey)
        }
    }

    private init() {
        Self.migrateLegacyDefaultsIfNeeded()
        // Kaldığı sayfadan devam etme seçeneği varsayılan olarak AKTİF
        if defaults.object(forKey: Keys.resumeLastPageEnabled) == nil {
            self.resumeLastPageEnabled = true
        } else {
            self.resumeLastPageEnabled = defaults.bool(forKey: Keys.resumeLastPageEnabled)
        }

        let savedMode = defaults.integer(forKey: Keys.displayMode)
        self.displayMode = AppDisplayMode(rawValue: savedMode) ?? .continuous

        if defaults.object(forKey: Keys.autoSaveEnabled) == nil {
            self.autoSaveEnabled = true
        } else {
            self.autoSaveEnabled = defaults.bool(forKey: Keys.autoSaveEnabled)
        }

        if defaults.object(forKey: Keys.embedChangesIntoPDFEnabled) == nil {
            self.embedChangesIntoPDFEnabled = true
        } else {
            self.embedChangesIntoPDFEnabled = defaults.bool(forKey: Keys.embedChangesIntoPDFEnabled)
        }

        let savedQuota = defaults.integer(forKey: Keys.pageVaultQuotaMB)
        self.pageVaultQuotaMB = savedQuota > 0 ? savedQuota : 100

        let savedEraser = defaults.double(forKey: Keys.eraserRadius)
        self.eraserRadius = savedEraser > 0 ? CGFloat(savedEraser) : 20

        self.scrollWheelZoomsDirectly = defaults.bool(forKey: Keys.scrollWheelZoomsDirectly)

        if defaults.object(forKey: Keys.showQuickJumpFloatingWidget) == nil {
            self.showQuickJumpFloatingWidget = true
        } else {
            self.showQuickJumpFloatingWidget = defaults.bool(forKey: Keys.showQuickJumpFloatingWidget)
        }

        // Harici Kalem / Grafik Tablet Tercihleri
        if defaults.object(forKey: Keys.stylusEnabled) == nil {
            self.stylusEnabled = true
        } else {
            self.stylusEnabled = defaults.bool(forKey: Keys.stylusEnabled)
        }

        if defaults.object(forKey: Keys.stylusPressureEnabled) == nil {
            self.stylusPressureEnabled = true
        } else {
            self.stylusPressureEnabled = defaults.bool(forKey: Keys.stylusPressureEnabled)
        }

        let savedPreset = defaults.integer(forKey: Keys.stylusPressurePreset)
        self.stylusPressurePreset = PressureSensitivityPreset(rawValue: savedPreset) ?? .natural

        if defaults.object(forKey: Keys.stylusAutoSwitch) == nil {
            self.stylusAutoSwitch = true
        } else {
            self.stylusAutoSwitch = defaults.bool(forKey: Keys.stylusAutoSwitch)
        }

        if defaults.object(forKey: Keys.stylusEraserTipEnabled) == nil {
            self.stylusEraserTipEnabled = true
        } else {
            self.stylusEraserTipEnabled = defaults.bool(forKey: Keys.stylusEraserTipEnabled)
        }

        self.stylusPalmRejection = defaults.bool(forKey: Keys.stylusPalmRejection)

        if defaults.object(forKey: Keys.tabletShortcutsEnabled) == nil {
            self.tabletShortcutsEnabled = true
        } else {
            self.tabletShortcutsEnabled = defaults.bool(forKey: Keys.tabletShortcutsEnabled)
        }

        if let savedMap = defaults.dictionary(forKey: Keys.tabletShortcutMappings) as? [String: String] {
            var merged: [String: String] = [:]
            for slot in TabletShortcutSlot.allCases {
                let k = String(slot.rawValue)
                merged[k] = savedMap[k] ?? slot.defaultAction.rawValue
            }
            self.tabletShortcutMappings = merged
        } else {
            var defaultMap: [String: String] = [:]
            for slot in TabletShortcutSlot.allCases {
                defaultMap[String(slot.rawValue)] = slot.defaultAction.rawValue
            }
            self.tabletShortcutMappings = defaultMap
        }

        if let savedLearned = defaults.dictionary(forKey: Keys.customLearnedKeyCodes) as? [String: Int] {
            self.customLearnedKeyCodes = savedLearned
        } else {
            self.customLearnedKeyCodes = [:]
        }

        loadRecentFiles()
    }

    // MARK: - Sayfa Konumu Kayıt ve Okuma
    /// Belirtilen dosya için en son kalınan 0-tabanlı sayfa indeksini döner.
    /// Eğer özellik kapalıysa nil döner.
    func lastPage(for url: URL) -> Int? {
        guard resumeLastPageEnabled else { return nil }
        let dict = defaults.dictionary(forKey: Keys.savedPagePositions) as? [String: Int] ?? [:]
        let path = url.standardizedFileURL.path
        return dict[path]
    }

    /// Belirtilen dosya için sayfa indeksini kaydeder ve son dosyalar listesini günceller.
    func saveLastPage(_ pageIndex: Int, for url: URL, pageCount: Int? = nil) {
        let path = url.standardizedFileURL.path
        var dict = defaults.dictionary(forKey: Keys.savedPagePositions) as? [String: Int] ?? [:]
        if dict[path] == pageIndex &&
           recentFiles.first?.path == path &&
           recentFiles.first?.lastPageIndex == pageIndex &&
           (pageCount == nil || recentFiles.first?.pageCount == pageCount) {
            return
        }
        dict[path] = pageIndex
        defaults.set(dict, forKey: Keys.savedPagePositions)

        updateRecentFile(url: url, pageIndex: pageIndex, pageCount: pageCount)
    }

    /// Tüm kayıtlı sayfa konumlarını sıfırlar.
    func clearSavedPages() {
        defaults.removeObject(forKey: Keys.savedPagePositions)
        for i in recentFiles.indices {
            recentFiles[i].lastPageIndex = 0
        }
        persistRecentFiles()
    }

    // MARK: - Cevap Anahtarı / Pinned Page Yönetimi
    /// Belirtilen dosya için sabitlenen (cevap anahtarı) 0-tabanlı sayfa indeksini döner.
    func pinnedPage(for url: URL) -> Int? {
        let dict = defaults.dictionary(forKey: Keys.pinnedPages) as? [String: Int] ?? [:]
        let path = url.standardizedFileURL.path
        return dict[path]
    }

    /// Belirtilen dosya için sabitlenen sayfa indeksini kaydeder veya nil verilirse kaldırır.
    func savePinnedPage(_ pageIndex: Int?, for url: URL) {
        let path = url.standardizedFileURL.path
        var dict = defaults.dictionary(forKey: Keys.pinnedPages) as? [String: Int] ?? [:]
        if let idx = pageIndex {
            dict[path] = idx
        } else {
            dict.removeValue(forKey: path)
        }
        defaults.set(dict, forKey: Keys.pinnedPages)
    }

    /// Belirtilen dosya için sabitlenen cevap anahtarının kaydedilmiş yakınlaştırma ve konum durumunu döner.
    func pinnedViewportState(for url: URL) -> ViewportState? {
        let path = url.standardizedFileURL.path
        guard let dict = defaults.dictionary(forKey: Keys.pinnedViewportStates) as? [String: Data],
              let data = dict[path],
              let state = try? JSONDecoder().decode(ViewportState.self, from: data) else {
            return nil
        }
        return state
    }

    /// Belirtilen dosya için sabitlenen cevap anahtarının yakınlaştırma ve konum durumunu kaydeder veya nil ile kaldırır.
    func savePinnedViewportState(_ state: ViewportState?, for url: URL) {
        let path = url.standardizedFileURL.path
        var dict = defaults.dictionary(forKey: Keys.pinnedViewportStates) as? [String: Data] ?? [:]
        if let s = state, let data = try? JSONEncoder().encode(s) {
            dict[path] = data
        } else {
            dict.removeValue(forKey: path)
        }
        defaults.set(dict, forKey: Keys.pinnedViewportStates)
    }

    // MARK: - Son Dosyalar Yönetimi
    private func loadRecentFiles() {
        guard let data = defaults.data(forKey: Keys.recentFiles),
              let decoded = try? JSONDecoder().decode([RecentFileItem].self, from: data) else {
            self.recentFiles = []
            return
        }
        self.recentFiles = decoded.filter { $0.fileExists }
    }

    private func persistRecentFiles() {
        if let data = try? JSONEncoder().encode(recentFiles) {
            defaults.set(data, forKey: Keys.recentFiles)
        }
    }

    func updateRecentFile(url: URL, pageIndex: Int, pageCount: Int? = nil) {
        let path = url.standardizedFileURL.path
        let fileName = url.lastPathComponent
        let count = pageCount ?? (recentFiles.first(where: { $0.path == path })?.pageCount ?? 1)

        var list = recentFiles.filter { $0.path != path }
        let newItem = RecentFileItem(
            path: path,
            fileName: fileName,
            lastPageIndex: pageIndex,
            pageCount: max(count, 1),
            lastOpened: Date()
        )
        list.insert(newItem, at: 0)

        if list.count > 30 {
            list = Array(list.prefix(30))
        }

        self.recentFiles = list
        persistRecentFiles()
    }

    func renameRecentFile(from oldURL: URL, to newURL: URL) {
        let oldPath = oldURL.standardizedFileURL.path
        let newPath = newURL.standardizedFileURL.path
        let newFileName = newURL.lastPathComponent

        if let index = recentFiles.firstIndex(where: { $0.path == oldPath }) {
            let item = recentFiles[index]
            recentFiles[index] = RecentFileItem(
                path: newPath,
                fileName: newFileName,
                lastPageIndex: item.lastPageIndex,
                pageCount: item.pageCount,
                lastOpened: item.lastOpened
            )
            persistRecentFiles()
        }

        var dict = defaults.dictionary(forKey: Keys.savedPagePositions) as? [String: Int] ?? [:]
        if let savedIndex = dict[oldPath] {
            dict.removeValue(forKey: oldPath)
            dict[newPath] = savedIndex
            defaults.set(dict, forKey: Keys.savedPagePositions)
        }

        var pinDict = defaults.dictionary(forKey: Keys.pinnedPages) as? [String: Int] ?? [:]
        if let savedPin = pinDict[oldPath] {
            pinDict.removeValue(forKey: oldPath)
            pinDict[newPath] = savedPin
            defaults.set(pinDict, forKey: Keys.pinnedPages)
        }

        var viewDict = defaults.dictionary(forKey: Keys.pinnedViewportStates) as? [String: Data] ?? [:]
        if let savedView = viewDict[oldPath] {
            viewDict.removeValue(forKey: oldPath)
            viewDict[newPath] = savedView
            defaults.set(viewDict, forKey: Keys.pinnedViewportStates)
        }
    }

    func removeRecentFile(path: String) {
        recentFiles.removeAll { $0.path == path }
        persistRecentFiles()

        var dict = defaults.dictionary(forKey: Keys.savedPagePositions) as? [String: Int] ?? [:]
        dict.removeValue(forKey: path)
        defaults.set(dict, forKey: Keys.savedPagePositions)

        var pinDict = defaults.dictionary(forKey: Keys.pinnedPages) as? [String: Int] ?? [:]
        pinDict.removeValue(forKey: path)
        defaults.set(pinDict, forKey: Keys.pinnedPages)

        var viewDict = defaults.dictionary(forKey: Keys.pinnedViewportStates) as? [String: Data] ?? [:]
        viewDict.removeValue(forKey: path)
        defaults.set(viewDict, forKey: Keys.pinnedViewportStates)
    }

    /// Kayıtlı sayfa konumu bulunan belge sayısı
    var savedPositionsCount: Int {
        (defaults.dictionary(forKey: Keys.savedPagePositions) as? [String: Int])?.count ?? 0
    }

    func clearRecentFiles() {
        recentFiles.removeAll()
        persistRecentFiles()
    }
}

// MARK: - Harici Kalem / Grafik Tablet Donanım Takipçisi (TabletHardwareDetector)
@MainActor
final class TabletHardwareDetector {
    private var hidManager: IOHIDManager?
    private var connectedDevices: Set<IOHIDDevice> = []
    weak var delegate: StylusManager?

    // Canlı HID rapor durumu (ReportID = 7 / Digitizer Page 0x0D)
    private var rawInRange: Bool = false
    private var rawTipSwitch: Bool = false
    private var rawBarrelSwitch: Bool = false
    private var rawEraser: Bool = false
    private var rawPressure: CGFloat = 0.0
    private var isFlushPending: Bool = false

    // Pad ExpressKey durum takibi (ReportID = 6 & ReportID = 2)
    private var previousPadButtonMask: UInt8 = 0
    private var previousVendorButtonMask: UInt8 = 0
    private var rawK3AltPressed: Bool = false

    init(delegate: StylusManager) {
        self.delegate = delegate
        setupHIDManager()
    }

    deinit {
        if let mgr = hidManager {
            IOHIDManagerUnscheduleFromRunLoop(mgr, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            IOHIDManagerClose(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        }
    }

    private func setupHIDManager() {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        self.hidManager = manager

        // Hem Digitizer (0x0D) arayüzünü hem de XP-Pen / Wacom / Huion tabletlerin
        // ExpressKey kısayol tuşu arayüzlerini (Pad ReportID=6 ve Vendor ReportID=2) eşleştir
        let matchingList: [[String: Any]] = [
            [kIOHIDDeviceUsagePageKey as String: 0x0D],   // Tüm Digitizer kalem arayüzleri
            [kIOHIDVendorIDKey as String: 0x28BD],        // XP-Pen / Ugee (Deco 01 V3 Pad + Pen + Vendor)
            [kIOHIDVendorIDKey as String: 0x056A],        // Wacom
            [kIOHIDVendorIDKey as String: 0x256C]         // Huion / Gaomon
        ]
        IOHIDManagerSetDeviceMatchingMultiple(manager, matchingList as CFArray)

        let context = Unmanaged.passUnretained(self).toOpaque()

        IOHIDManagerRegisterDeviceMatchingCallback(manager, { context, _, _, device in
            guard let context = context else { return }
            let detector = Unmanaged<TabletHardwareDetector>.fromOpaque(context).takeUnretainedValue()
            DispatchQueue.main.async {
                detector.handleDeviceConnected(device)
            }
        }, context)

        IOHIDManagerRegisterDeviceRemovalCallback(manager, { context, _, _, device in
            guard let context = context else { return }
            let detector = Unmanaged<TabletHardwareDetector>.fromOpaque(context).takeUnretainedValue()
            DispatchQueue.main.async {
                detector.handleDeviceRemoved(device)
            }
        }, context)

        // Doğrudan USB HID kalem basınç, dokunma ve tuş verilerini gerçek zamanlı dinle
        IOHIDManagerRegisterInputValueCallback(manager, { context, _, _, value in
            guard let context = context else { return }
            let detector = Unmanaged<TabletHardwareDetector>.fromOpaque(context).takeUnretainedValue()
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    detector.handleInputValue(value)
                }
            } else {
                DispatchQueue.main.async {
                    detector.handleInputValue(value)
                }
            }
        }, context)

        // Ham USB HID raporlarını (XPPen Deco 01 V3 ExpressKey ReportID=6 ve Vendor ReportID=2) dinle
        IOHIDManagerRegisterInputReportCallback(manager, { context, _, _, _, reportID, report, reportLength in
            guard let context = context, reportLength > 0 else { return }
            let bytes = Array(UnsafeBufferPointer(start: report, count: reportLength))
            let detector = Unmanaged<TabletHardwareDetector>.fromOpaque(context).takeUnretainedValue()
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    detector.handleInputReport(reportID: reportID, bytes: bytes)
                }
            } else {
                DispatchQueue.main.async {
                    detector.handleInputReport(reportID: reportID, bytes: bytes)
                }
            }
        }, context)

        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))

        scanInitialDevices()
        applyLowTipThresholdToSystemDriver()
    }

    /// macOS AppleUserHIDEventService varsayılan %75 kalem ucu basınç eşiğini (DigitizerTipThreshold=75)
    /// %1'e indirerek kalemin tablete en ufak dokunuşunda tıklama/çizim algılanmasını sağlar.
    func applyLowTipThresholdToSystemDriver() {
        let serviceNames = ["AppleUserHIDEventService", "AppleUserHIDEventDriver", "IOHIDEventService"]
        for serviceName in serviceNames {
            let matching = IOServiceMatching(serviceName)
            var iter: io_iterator_t = 0
            guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iter) == KERN_SUCCESS else { continue }
            var service = IOIteratorNext(iter)
            while service != 0 {
                let primaryPage = (IORegistryEntryCreateCFProperty(service, "PrimaryUsagePage" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Int) ?? 0
                let prod = (IORegistryEntryCreateCFProperty(service, "Product" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String)?.lowercased() ?? ""
                let mfg = (IORegistryEntryCreateCFProperty(service, "Manufacturer" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String)?.lowercased() ?? ""
                let combined = "\(mfg) \(prod)"
                if primaryPage == 13 || combined.contains("deco") || combined.contains("xppen") || combined.contains("xp-pen") || combined.contains("wacom") || combined.contains("huion") || combined.contains("gaomon") {
                    _ = IORegistryEntrySetCFProperty(service, "DigitizerTipThreshold" as CFString, 1 as CFNumber)
                    _ = IORegistryEntrySetCFProperties(service, ["DigitizerTipThreshold": 1] as CFDictionary)
                }
                IOObjectRelease(service)
                service = IOIteratorNext(iter)
            }
            IOObjectRelease(iter)
        }
    }

    /// XPPen Deco 01 V3 ve uyumlu tabletlerin ham ExpressKey raporlarını (ReportID=6 ve ReportID=2) çözümler
    private func handleInputReport(reportID: UInt32, bytes: [UInt8]) {
        if reportID == 6 || (bytes.first == 6 && bytes.count >= 8) {
            let offset = (bytes.first == 6 && bytes.count >= 8) ? 1 : 0
            guard bytes.count >= offset + 2 else { return }

            let mod = bytes[offset]
            var buttonMask: UInt8 = 0

            // K3 (3. Tuş): Left Alt biti (bit 2 -> 0x04)
            if (mod & 0x04) != 0 {
                buttonMask |= (1 << 2)
            }

            let endIdx = min(bytes.count, offset + 7)
            if endIdx > offset + 1 {
                for i in (offset + 1)..<endIdx {
                    let key = bytes[i]
                    guard key != 0 else { continue }
                    switch key {
                    case 0x05: buttonMask |= (1 << 0) // K1 (b)
                    case 0x08: buttonMask |= (1 << 1) // K2 (e)
                    case 0x2C: buttonMask |= (1 << 3) // K4 (Space)
                    case 0x16: buttonMask |= (1 << 4) // K5 (Ctrl + s)
                    case 0x1D, 0x1A: buttonMask |= (1 << 5) // K6 (Ctrl + z / w)
                    case 0x57, 0x2E: buttonMask |= (1 << 6) // K7 (Ctrl + Plus)
                    case 0x56, 0x2D: buttonMask |= (1 << 7) // K8 (Ctrl + Minus)
                    default: break
                    }
                }
            }

            let newlyPressed = buttonMask & ~previousPadButtonMask
            previousPadButtonMask = buttonMask

            if newlyPressed != 0 {
                for bit in 0..<8 {
                    if (newlyPressed & (1 << bit)) != 0,
                       let slot = TabletShortcutSlot(rawValue: bit + 1) {
                        delegate?.triggerShortcutSlot(slot, fromHID: true)
                    }
                }
            }
        } else if reportID == 2 || (bytes.first == 2 && bytes.count >= 3) {
            // Vendor-specific ExpressKey raporu (02 F0 <bitmask> ...)
            let offset = (bytes.first == 2) ? 1 : 0
            guard bytes.count >= offset + 2 else { return }
            if bytes[offset] == 0xF0 {
                let mask = bytes[offset + 1]
                let newlyPressed = mask & ~previousVendorButtonMask
                previousVendorButtonMask = mask
                if newlyPressed != 0 {
                    for bit in 0..<8 {
                        if (newlyPressed & (1 << bit)) != 0,
                           let slot = TabletShortcutSlot(rawValue: bit + 1) {
                            delegate?.triggerShortcutSlot(slot, fromHID: true)
                        }
                    }
                }
            }
        }
    }

    private func handleInputValue(_ value: IOHIDValue) {
        let element = IOHIDValueGetElement(value)
        let device = IOHIDElementGetDevice(element)
        guard connectedDevices.contains(device) else { return }

        let usagePage = IOHIDElementGetUsagePage(element)
        let usage = IOHIDElementGetUsage(element)
        let intVal = IOHIDValueGetIntegerValue(value)

        var didUpdate = false

        if usagePage == 0x0D { // Digitizer (Kalem Yüzeyi ve Kalem Gövde Tuşları)
            switch usage {
            case 0x32: // InRange
                rawInRange = (intVal != 0)
                if !rawInRange {
                    rawTipSwitch = false
                    rawBarrelSwitch = false
                    rawPressure = 0.0
                }
                didUpdate = true
            case 0x42: // TipSwitch
                rawTipSwitch = (intVal != 0)
                didUpdate = true
            case 0x44: // BarrelSwitch (Kalem Alt Tuşu - P1)
                let pressed = (intVal != 0)
                if pressed && !rawBarrelSwitch {
                    rawBarrelSwitch = true
                    delegate?.triggerShortcutSlot(.penButton1, fromHID: true)
                } else if !pressed {
                    rawBarrelSwitch = false
                }
            case 0x45, 0x3C: // Eraser / Invert (Kalem Üst Tuşu - P2 veya Silgi Ucu)
                let pressed = (intVal != 0)
                if pressed && !rawEraser {
                    rawEraser = true
                    delegate?.triggerShortcutSlot(.penButton2, fromHID: true)
                } else if !pressed {
                    rawEraser = false
                }
                didUpdate = true
            case 0x30: // TipPressure (0 .. 16383)
                let maxP = max(1, IOHIDElementGetLogicalMax(element))
                if intVal > 0 && intVal <= maxP {
                    rawPressure = CGFloat(intVal) / CGFloat(maxP)
                } else {
                    rawPressure = 0.0
                }
                didUpdate = true
            default:
                break
            }
        } else if usagePage == 0x01 { // Generic Desktop (X / Y)
            if usage == 0x30 || usage == 0x31 {
                rawInRange = true
                didUpdate = true
            }
        } else if usagePage == 0x07 { // Tablet Pad ExpressKey Klavye Raporu (ReportID = 6)
            if usage == 0xE2 { // Left Alt -> K3
                let pressed = (intVal != 0)
                if pressed && !rawK3AltPressed {
                    rawK3AltPressed = true
                    delegate?.triggerShortcutSlot(.k3, fromHID: true)
                } else if !pressed {
                    rawK3AltPressed = false
                }
            } else {
                let activeKey: UInt32
                if usage == 0xFFFFFFFF || usage == 0 {
                    activeKey = intVal > 0 ? UInt32(intVal) : 0
                } else {
                    activeKey = intVal != 0 ? usage : 0
                }
                switch activeKey {
                case 0x05: delegate?.triggerShortcutSlot(.k1, fromHID: true)
                case 0x08: delegate?.triggerShortcutSlot(.k2, fromHID: true)
                case 0x2C: delegate?.triggerShortcutSlot(.k4, fromHID: true)
                case 0x16: delegate?.triggerShortcutSlot(.k5, fromHID: true)
                case 0x1D, 0x1A: delegate?.triggerShortcutSlot(.k6, fromHID: true)
                case 0x57, 0x2E: delegate?.triggerShortcutSlot(.k7, fromHID: true)
                case 0x56, 0x2D: delegate?.triggerShortcutSlot(.k8, fromHID: true)
                default: break
                }
            }
        }

        if didUpdate && !isFlushPending {
            isFlushPending = true
            CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self = self else { return }
                    self.isFlushPending = false
                    self.flushHIDState()
                }
            }
            CFRunLoopWakeUp(CFRunLoopGetMain())
        }
    }

    private func flushHIDState() {
        // Kalem ucu tablete dokunduğu an (TipSwitch == 1 veya basınç >= %0.03, yani ~5/16383) çizimi tetikle
        let isTouching = rawTipSwitch || (rawPressure >= 0.0003)
        let inProximity = rawInRange || isTouching

        let settings = AppSettings.shared
        let useEraserMode = rawEraser && settings.stylusEraserTipEnabled && (settings.shortcutAction(for: .penButton2) == .eraser)
        let devType: NSEvent.PointingDeviceType = useEraserMode ? .eraser : .pen

        let effectivePressure: CGFloat
        if isTouching {
            if rawPressure >= 0.0003 {
                // Çok hafif dokunuşlarda bile (%0.03+) net ve dolgun çizgi vermesi için güçlendirilmiş eğri
                effectivePressure = min(1.0, max(0.38, pow(rawPressure, 0.32)))
            } else {
                effectivePressure = 0.55
            }
        } else {
            effectivePressure = 0.0
        }

        delegate?.handleDirectHIDReport(
            inProximity: inProximity,
            isTouching: isTouching,
            pressure: effectivePressure,
            deviceType: devType
        )
    }

    func scanInitialDevices() {
        guard let manager = hidManager else { return }
        if let set = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> {
            for device in set {
                handleDeviceConnected(device)
            }
        }
    }

    private func isTabletDevice(_ device: IOHIDDevice) -> (isTablet: Bool, name: String) {
        let prod = (IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let mfg = (IOHIDDeviceGetProperty(device, kIOHIDManufacturerKey as CFString) as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let primaryPage = (IOHIDDeviceGetProperty(device, "PrimaryUsagePage" as CFString) as? Int) ?? 0
        let vendorID = (IOHIDDeviceGetProperty(device, kIOHIDVendorIDKey as CFString) as? Int) ?? 0

        let combined = "\(mfg) \(prod)".lowercased()
        if combined.contains("internal") && combined.contains("keyboard") {
            return (false, "")
        }

        let tabletKeywords = [
            "wacom", "xppen", "xp-pen", "huion", "gaomon", "ugee",
            "veikk", "parblo", "artisul", "bosto", "genius", "tablet",
            "digitizer", "stylus", "deco", "kamvas", "intuos", "cintiq", "one by wacom"
        ]

        let isBrandMatch = tabletKeywords.contains { combined.contains($0) } || [0x28BD, 0x056A, 0x256C].contains(vendorID)
        let isDigitizerPage = (primaryPage == 13) // 0x0D = Digitizer

        if isBrandMatch || (isDigitizerPage && !combined.isEmpty) {
            let fullName: String
            if !mfg.isEmpty && !prod.isEmpty && !prod.lowercased().contains(mfg.lowercased()) {
                fullName = "\(mfg) \(prod)"
            } else if !prod.isEmpty {
                fullName = prod
            } else if !mfg.isEmpty {
                fullName = mfg
            } else {
                fullName = "Grafik Tablet"
            }
            return (true, fullName)
        }

        return (false, "")
    }

    private func handleDeviceConnected(_ device: IOHIDDevice) {
        let (isTablet, name) = isTabletDevice(device)
        guard isTablet else { return }
        connectedDevices.insert(device)
        applyLowTipThresholdToSystemDriver()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.applyLowTipThresholdToSystemDriver()
        }
        delegate?.onHardwareTabletConnected(name: name)
    }

    private func handleDeviceRemoved(_ device: IOHIDDevice) {
        connectedDevices.remove(device)
        if connectedDevices.isEmpty {
            rawInRange = false
            rawTipSwitch = false
            rawBarrelSwitch = false
            rawEraser = false
            rawPressure = 0.0
            previousPadButtonMask = 0
            previousVendorButtonMask = 0
            delegate?.onHardwareTabletDisconnected()
        } else if let remaining = connectedDevices.first {
            let (_, name) = isTabletDevice(remaining)
            delegate?.onHardwareTabletConnected(name: name)
        }
    }
}

// MARK: - Harici Kalem / Grafik Tablet Yöneticisi (StylusManager)
@MainActor
final class StylusManager: ObservableObject {
    static let shared = StylusManager()

    @Published var isStylusDetected: Bool = false
    @Published var isStylusInProximity: Bool = false
    @Published var isTipTouching: Bool = false
    @Published var currentPressure: CGFloat = 0.0
    @Published var currentDeviceType: NSEvent.PointingDeviceType = .unknown
    @Published var lastEventDate: Date? = nil
    @Published var connectedDeviceName: String? = nil
    @Published var isHardwareConnected: Bool = false

    // Kısayol Tuşu Durumu (Ayarlar ekranında canlı vurgulama ve tuş tanıtma için)
    @Published var lastPressedSlot: TabletShortcutSlot? = nil
    @Published var lastPressedActionTitle: String? = nil
    @Published var learningSlot: TabletShortcutSlot? = nil

    private var hardwareDetector: TabletHardwareDetector?
    private var globalLocalEventMonitor: Any?
    private var resetProximityTask: Task<Void, Never>?
    private var clearLastPressedTask: Task<Void, Never>?
    private var directTouchObservers: [UUID: (Bool, CGFloat, NSEvent.PointingDeviceType) -> Void] = [:]
    private var shortcutObservers: [UUID: (TabletShortcutSlot, TabletShortcutAction) -> Void] = [:]
    private var lastSlotTriggerTime: [TabletShortcutSlot: CFAbsoluteTime] = [:]
    private var lastHIDShortcutTime: CFAbsoluteTime = 0

    private init() {
        self.hardwareDetector = TabletHardwareDetector(delegate: self)
        setupGlobalEventMonitor()
    }

    func addDirectTouchObserver(_ handler: @escaping (Bool, CGFloat, NSEvent.PointingDeviceType) -> Void) -> UUID {
        let id = UUID()
        directTouchObservers[id] = handler
        return id
    }

    func removeDirectTouchObserver(_ id: UUID) {
        directTouchObservers.removeValue(forKey: id)
    }

    func addShortcutObserver(_ handler: @escaping (TabletShortcutSlot, TabletShortcutAction) -> Void) -> UUID {
        let id = UUID()
        shortcutObservers[id] = handler
        return id
    }

    func removeShortcutObserver(_ id: UUID) {
        shortcutObservers.removeValue(forKey: id)
    }

    func triggerShortcutSlot(_ slot: TabletShortcutSlot, fromHID: Bool = false) {
        let settings = AppSettings.shared
        guard settings.stylusEnabled && settings.tabletShortcutsEnabled else { return }

        if fromHID {
            lastHIDShortcutTime = CFAbsoluteTimeGetCurrent()
        }

        // Eğer kullanıcı Ayarlar'da "Tuş Tanıt" modundaysa ve tabletteki bir tuşa bastıysa
        if let targetLearn = learningSlot {
            learningSlot = nil
            lastPressedSlot = targetLearn
            lastPressedActionTitle = settings.shortcutAction(for: targetLearn).title
            scheduleClearLastPressed()
            return
        }

        let now = CFAbsoluteTimeGetCurrent()
        if let prev = lastSlotTriggerTime[slot], (now - prev) < 0.18 {
            return
        }
        lastSlotTriggerTime[slot] = now

        let action = settings.shortcutAction(for: slot)
        lastPressedSlot = slot
        lastPressedActionTitle = action.title
        scheduleClearLastPressed()

        guard action != .disabled else { return }

        for observer in shortcutObservers.values {
            observer(slot, action)
        }
    }

    private func scheduleClearLastPressed() {
        clearLastPressedTask?.cancel()
        clearLastPressedTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            self.lastPressedSlot = nil
        }
    }

    func onHardwareTabletConnected(name: String) {
        self.isHardwareConnected = true
        self.isStylusDetected = true
        if self.connectedDeviceName == nil || self.connectedDeviceName?.isEmpty == true {
            self.connectedDeviceName = name
        }
    }

    func onHardwareTabletDisconnected() {
        self.isHardwareConnected = false
        self.isTipTouching = false
        if !isStylusInProximity {
            self.isStylusDetected = false
            self.connectedDeviceName = nil
        }
    }

    func handleDirectHIDReport(
        inProximity: Bool,
        isTouching: Bool,
        pressure: CGFloat,
        deviceType: NSEvent.PointingDeviceType
    ) {
        if !isStylusDetected {
            isStylusDetected = true
        }
        if isStylusInProximity != inProximity {
            isStylusInProximity = inProximity
        }
        let wasTouching = self.isTipTouching
        if isTipTouching != isTouching {
            isTipTouching = isTouching
        }
        if currentDeviceType != deviceType {
            currentDeviceType = deviceType
        }
        if abs(currentPressure - pressure) > 0.005 || (pressure == 0 && currentPressure != 0) {
            currentPressure = pressure
        }
        self.lastEventDate = Date()

        resetProximityTask?.cancel()
        if inProximity {
            resetProximityTask = Task { @MainActor in
                try? await Task.sleep(for: .seconds(3.0))
                guard !Task.isCancelled else { return }
                self.isStylusInProximity = false
                self.isTipTouching = false
                self.currentPressure = 0.0
            }
        }

        if isTouching || wasTouching {
            for observer in directTouchObservers.values {
                observer(isTouching, pressure, deviceType)
            }
        }
    }

    private static func isEditingTextInput() -> Bool {
        guard let window = NSApp.keyWindow, let responder = window.firstResponder else {
            return false
        }
        if responder is NSText || responder is NSTextView || responder is NSTextField {
            return true
        }
        let className = NSStringFromClass(type(of: responder)).lowercased()
        return className.contains("textview") || className.contains("textfield")
    }

    private func setupGlobalEventMonitor() {
        guard globalLocalEventMonitor == nil else { return }
        globalLocalEventMonitor = NSEvent.addLocalMonitorForEvents(matching: [
            .tabletPoint,
            .tabletProximity,
            .leftMouseDown,
            .leftMouseDragged,
            .rightMouseDown,
            .otherMouseDown,
            .mouseMoved,
            .keyDown,
            .flagsChanged
        ]) { [weak self] event in
            guard let self = self else { return event }

            if event.type == .tabletPoint {
                let p = CGFloat(event.pressure)
                self.registerStylusEvent(type: event.safePointingDeviceType, pressure: max(self.currentPressure, p), inProximity: true)
            } else if event.type == .tabletProximity {
                self.registerStylusEvent(type: event.safePointingDeviceType, pressure: 0, inProximity: event.isEnteringProximity)
            } else if event.type == .rightMouseDown || event.type == .otherMouseDown {
                if event.isStylusOrTabletEvent || self.isStylusInProximity {
                    let slot: TabletShortcutSlot = (event.type == .otherMouseDown) ? .penButton1 : .penButton2
                    if AppSettings.shared.stylusEnabled && AppSettings.shared.tabletShortcutsEnabled {
                        self.triggerShortcutSlot(slot, fromHID: false)
                        return nil
                    }
                }
            } else if event.type == .keyDown {
                let settings = AppSettings.shared
                guard settings.stylusEnabled && settings.tabletShortcutsEnabled else { return event }

                // 1. Eğer "Tuş Tanıt" modu açıksa basılan tuşu kaydet ve yut
                if let targetSlot = self.learningSlot {
                    settings.setLearnedKeyCode(Int(event.keyCode), for: targetSlot)
                    self.learningSlot = nil
                    self.lastPressedSlot = targetSlot
                    self.lastPressedActionTitle = settings.shortcutAction(for: targetSlot).title
                    self.scheduleClearLastPressed()
                    return nil
                }

                // Metin kutusunda yazı yazılıyorsa klavye tuşlarına dokunma
                guard !Self.isEditingTextInput() else { return event }

                // 2. Kullanıcı tarafından özel tanıtılmış bir tuş kodu var mı?
                let code = Int(event.keyCode)
                for slot in TabletShortcutSlot.allCases {
                    if settings.learnedKeyCode(for: slot) == code {
                        self.triggerShortcutSlot(slot, fromHID: false)
                        return nil
                    }
                }

                // 3. Tablet bağlıysa XPPen Deco 01 V3 ExpressKey tuşlarını yakala ve macOS "bip" sesini engelle
                if self.isHardwareConnected || self.isStylusDetected {
                    let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                    let hasCtrl = flags.contains(.control)
                    let hasCmd = flags.contains(.command)

                    if !hasCmd {
                        var matchedSlot: TabletShortcutSlot? = nil
                        switch event.keyCode {
                        case 11 where !hasCtrl: // 'b' -> K1
                            matchedSlot = .k1
                        case 14 where !hasCtrl: // 'e' -> K2
                            matchedSlot = .k2
                        case 49 where !hasCtrl: // Space -> K4
                            matchedSlot = .k4
                        case 1 where hasCtrl:   // Ctrl + s -> K5
                            matchedSlot = .k5
                        case 6 where hasCtrl, 13 where hasCtrl: // Ctrl + z / w -> K6
                            matchedSlot = .k6
                        case 69 where hasCtrl, 24 where hasCtrl, 30 where hasCtrl: // Ctrl + Plus -> K7
                            matchedSlot = .k7
                        case 78 where hasCtrl, 27 where hasCtrl, 44 where hasCtrl: // Ctrl + Minus -> K8
                            matchedSlot = .k8
                        default:
                            break
                        }

                        if let slot = matchedSlot {
                            self.triggerShortcutSlot(slot, fromHID: false)
                            return nil
                        }
                    }

                    // Eğer son 250ms içinde doğrudan HID ExpressKey tetiklendiyse onun ürettiği keyDown olayını sessizce yut
                    if (CFAbsoluteTimeGetCurrent() - self.lastHIDShortcutTime) < 0.25 {
                        return nil
                    }
                }
            } else if event.type == .flagsChanged {
                let settings = AppSettings.shared
                if settings.stylusEnabled && settings.tabletShortcutsEnabled && !Self.isEditingTextInput() {
                    // XPPen Deco 01 V3 K3 tuşu: Left Option / Alt (keyCode == 58)
                    if event.keyCode == 58 && event.modifierFlags.contains(.option) {
                        if let targetSlot = self.learningSlot {
                            settings.setLearnedKeyCode(58, for: targetSlot)
                            self.learningSlot = nil
                            self.lastPressedSlot = targetSlot
                            self.lastPressedActionTitle = settings.shortcutAction(for: targetSlot).title
                            self.scheduleClearLastPressed()
                            return nil
                        }
                        if self.isHardwareConnected || self.isStylusDetected {
                            self.triggerShortcutSlot(.k3, fromHID: false)
                        }
                    }
                }
            } else if event.isStylusOrTabletEvent && !self.isTipTouching {
                let p = CGFloat(event.pressure)
                if event.type == .leftMouseDown || event.type == .leftMouseDragged {
                    self.registerStylusEvent(type: event.safePointingDeviceType, pressure: p > 0 ? p : 0.5, inProximity: true)
                }
            }

            return event
        }
    }

    func registerStylusEvent(type: NSEvent.PointingDeviceType, pressure: CGFloat, inProximity: Bool = true) {
        if !isStylusDetected {
            isStylusDetected = true
        }
        if isStylusInProximity != inProximity {
            self.isStylusInProximity = inProximity
        }
        if type != .unknown && currentDeviceType != type {
            self.currentDeviceType = type
        }
        // Eğer doğrudan HID üzerinden aktif bir basınç okunuyorsa onu ezme
        if !isTipTouching || pressure > currentPressure {
            self.currentPressure = pressure
        }
        self.lastEventDate = Date()

        resetProximityTask?.cancel()
        resetProximityTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled else { return }
            self.isStylusInProximity = false
            self.isTipTouching = false
            self.currentPressure = 0.0
        }
    }

    var statusHeadline: String {
        if isStylusInProximity || isTipTouching {
            return "Kalem Algılandı (Aktif Çizim)"
        } else if isStylusDetected || isHardwareConnected {
            if let name = connectedDeviceName, !name.isEmpty {
                return "Tablet Bağlı: \(name)"
            }
            return "Kalem Bağlı (Hazır)"
        } else {
            return "Kalem Bekleniyor"
        }
    }

    var statusSubtitle: String {
        if isStylusInProximity || isTipTouching {
            return "Kalem tablet yüzeyine yakın veya dokunuyor"
        } else if isStylusDetected || isHardwareConnected {
            return "8 Kısayol Tuşu (K1–K8) + 2 Kalem Gövde Tuşu aktif ve kullanıma hazır"
        } else {
            return "Tabletinizi USB/Bluetooth ile takın veya kalem ile dokunun"
        }
    }

    var deviceTypeName: String {
        switch currentDeviceType {
        case .pen: return "Kalem Ucu"
        case .eraser: return "Silgi Ucu"
        case .cursor: return "İmleç / Tablet Faresi"
        default:
            if let name = connectedDeviceName, !name.isEmpty {
                return name
            }
            return isStylusDetected ? "Grafik Tablet Kalemi" : "Kalem Bekleniyor"
        }
    }
}
