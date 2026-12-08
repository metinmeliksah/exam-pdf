import SwiftUI
import PDFKit
import AppKit
import UniformTypeIdentifiers

// MARK: - Tool Enum
enum DrawingTool: String, CaseIterable {
    case none = "cursor.arrow"
    case pen = "pencil"
    case highlighter = "highlighter"
    case text = "character.textbox"
    case eraser = "eraser"
}

// MARK: - Preset Colors & Sizes
struct PenPreset {
    static let colors: [Color] = [
        .red, .orange, Color(hue: 0.08, saturation: 0.9, brightness: 0.9), // turuncu-sarı
        Color(hue: 0.13, saturation: 1, brightness: 0.95),                  // sarı
        .green, Color(hue: 0.55, saturation: 1, brightness: 0.9),          // mavi
        .purple, .black, Color(white: 0.4)
    ]
    static let highlightColors: [Color] = [
        Color(hue: 0.13, saturation: 1, brightness: 1),    // sarı
        Color(hue: 0.33, saturation: 0.7, brightness: 1),  // yeşil
        Color(hue: 0.55, saturation: 0.7, brightness: 1),  // mavi
        Color(hue: 0.87, saturation: 0.6, brightness: 1),  // pembe
        Color(hue: 0.0,  saturation: 0.6, brightness: 1),  // kırmızı
    ]
    static let penSizes: [(String, CGFloat)]  = [("İnce", 2), ("Normal", 3.5), ("Kalın", 6), ("Ekstra", 9)]
    static let hlSizes:  [(String, CGFloat)]  = [("İnce", 14), ("Normal", 22), ("Geniş", 30)]
}

struct TextPreset {
    static let colors: [Color] = [
        .black,
        Color(white: 0.3),
        .red,
        .blue,
        Color(hue: 0.33, saturation: 0.8, brightness: 0.7),
        .purple,
        .orange
    ]
    static let sizes: [(String, CGFloat)] = [
        ("Küçük", 12),
        ("Normal", 16),
        ("Büyük", 22),
        ("Başlık", 30)
    ]
}

// MARK: - ContentView
struct ContentView: View {
    let fileURL: URL

    @StateObject private var viewModel = PDFEditorViewModel()
    @ObservedObject private var appState = AppState.shared
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var stylusManager = StylusManager.shared
    @State private var selectedTool: DrawingTool = .none

    // Pen state
    @State private var penColor: Color    = PenPreset.colors[0]
    @State private var penSize: CGFloat   = PenPreset.penSizes[1].1
    @State private var customPenColor: Color = .red

    // Highlighter state
    @State private var hlColor: Color     = PenPreset.highlightColors[0]
    @State private var hlSize: CGFloat    = PenPreset.hlSizes[1].1

    // Text state
    @State private var textColor: Color = TextPreset.colors[0]
    @State private var textSize: CGFloat = TextPreset.sizes[1].1
    @State private var customTextColor: Color = .black
    @State private var textIsBold: Bool = false
    @State private var textIsItalic: Bool = false
    @State private var textBgMode: TextBackgroundMode = .clear

    // Popovers
    @State private var showPenPanel       = false
    @State private var showHlPanel        = false
    @State private var showTextPanel      = false
    @State private var showThumbnailPanel = false

    // Tablet Kısayol Tuşu Bildirimi & Gözlemcisi
    @State private var shortcutObserverID: UUID? = nil
    @State private var tabletShortcutToast: (badge: String, title: String, icon: String)? = nil
    @State private var tabletShortcutToastTask: Task<Void, Never>? = nil

    // Active drawing params (computed)
    private var activePenColor: Color  { selectedTool == .highlighter ? hlColor : penColor }
    private var activePenWidth: CGFloat { selectedTool == .highlighter ? hlSize  : penSize  }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
                .background(.ultraThinMaterial)

            Divider()

            HStack(spacing: 0) {
                ZStack(alignment: .top) {
                    PDFViewWrapper(
                        fileURL: fileURL,
                        tool: $selectedTool,
                        penColor: activePenColor,
                        penWidth: activePenWidth,
                        textColor: $textColor,
                        textSize: $textSize,
                        isBold: $textIsBold,
                        isItalic: $textIsItalic,
                        textBgMode: textBgMode,
                        viewModel: viewModel
                    )

                    // Kaldığı sayfadan devam etme bildirim hapı
                    if let resumed = viewModel.resumedPage {
                        HStack(spacing: 8) {
                            Image(systemName: "bookmark.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(Color.accentColor)

                            Text("Kaldığınız sayfadan devam ediliyor: Sayfa \(resumed)")
                                .font(.system(size: 12.5, weight: .medium))

                            Button("Başa Dön") {
                                viewModel.goToFirstPage()
                                withAnimation { viewModel.resumedPage = nil }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            Button {
                                withAnimation { viewModel.resumedPage = nil }
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(.regularMaterial, in: Capsule())
                        .shadow(color: .black.opacity(0.12), radius: 6, y: 3)
                        .padding(.top, 14)
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .task(id: viewModel.resumedPage) {
                            try? await Task.sleep(for: .seconds(4))
                            withAnimation { viewModel.resumedPage = nil }
                        }
                    }

                    // Cevap Anahtarı Hızlı Geçiş Bildirimi
                    if let toast = viewModel.quickJumpToastMessage {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(Color.accentColor)

                            Text(toast)
                                .font(.system(size: 12.5, weight: .medium))

                            Button {
                                withAnimation { viewModel.quickJumpToastMessage = nil }
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(.regularMaterial, in: Capsule())
                        .overlay(Capsule().stroke(Color.primary.opacity(0.1), lineWidth: 0.8))
                        .shadow(color: .black.opacity(0.12), radius: 6, y: 3)
                        .padding(.top, 14)
                        .transition(.move(edge: .top).combined(with: .opacity))
                    }

                    // Tablet Kısayol Tuşu Bildirim Hapı (HUD)
                    if let shortcutHUD = tabletShortcutToast {
                        HStack(spacing: 8) {
                            Text(shortcutHUD.badge)
                                .font(.system(size: 10.5, weight: .bold, design: .rounded))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.indigo, in: Capsule())
                                .foregroundStyle(.white)

                            Image(systemName: shortcutHUD.icon)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Color.indigo)

                            Text(shortcutHUD.title)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(.primary)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(.regularMaterial, in: Capsule())
                        .overlay(Capsule().stroke(Color.indigo.opacity(0.25), lineWidth: 1))
                        .shadow(color: .black.opacity(0.14), radius: 6, y: 3)
                        .padding(.top, 14)
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .allowsHitTesting(false)
                    }

                    // ── Arama Çubuğu Overlay ────────────────────
                    if viewModel.isSearchVisible {
                        VStack(spacing: 0) {
                            PDFSearchBar(
                                query: $viewModel.searchQuery,
                                resultLabel: viewModel.searchResultLabel,
                                hasResults: viewModel.searchHasResults,
                                onSearch: { viewModel.performSearch() },
                                onNext: { viewModel.nextSearchResult() },
                                onPrevious: { viewModel.previousSearchResult() },
                                onClose: {
                                    withAnimation(.easeInOut(duration: 0.2)) {
                                        viewModel.closeSearch()
                                    }
                                }
                            )
                            Spacer()
                        }
                        .transition(.move(edge: .top).combined(with: .opacity))
                    }

                    // ── Sağ Kenar: Cevap Anahtarı / Hızlı Sayfa Butonu ──
                    if viewModel.pageCount > 0 && settings.showQuickJumpFloatingWidget {
                        HStack {
                            Spacer()
                            QuickJumpRightWidget(viewModel: viewModel)
                                .padding(.trailing, 16)
                        }
                        .frame(maxHeight: .infinity, alignment: .center)
                        .transition(.asymmetric(
                            insertion: .move(edge: .trailing).combined(with: .opacity),
                            removal: .move(edge: .trailing).combined(with: .opacity)
                        ))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if showThumbnailPanel {
                    Divider()
                    ThumbnailSidebarView(
                        viewModel: viewModel,
                        isPresented: $showThumbnailPanel
                    )
                    .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
        }
        .onAppear {
            AppState.shared.saveCurrentHandler = { [weak viewModel] in
                viewModel?.saveNow()
            }
            AppState.shared.saveCurrentSyncHandler = { [weak viewModel] in
                viewModel?.flushSaveSync()
            }
            AppState.shared.flattenAndSaveHandler = { [weak viewModel] in
                viewModel?.flattenAndSaveNow()
            }
            AppState.shared.printCurrentHandler = { [weak viewModel] range in
                viewModel?.printDocument(pageRange: range)
            }
            AppState.shared.printCurrentPageHandler = { [weak viewModel] in
                guard let vm = viewModel else { return }
                vm.printDocument(pageRange: vm.currentPage...vm.currentPage)
            }
            AppState.shared.toggleQuickJumpHandler = { [weak viewModel] in
                viewModel?.toggleQuickJump()
            }
            if let oldID = shortcutObserverID {
                StylusManager.shared.removeShortcutObserver(oldID)
            }
            shortcutObserverID = StylusManager.shared.addShortcutObserver { slot, action in
                handleTabletShortcut(slot: slot, action: action)
            }
        }
        .onDisappear {
            if let id = shortcutObserverID {
                StylusManager.shared.removeShortcutObserver(id)
                shortcutObserverID = nil
            }
            viewModel.flushSaveOnExit()
            AppState.shared.saveCurrentHandler = nil
            AppState.shared.saveCurrentSyncHandler = nil
            AppState.shared.flattenAndSaveHandler = nil
            AppState.shared.printCurrentHandler = nil
            AppState.shared.printCurrentPageHandler = nil
            AppState.shared.toggleQuickJumpHandler = nil
        }
        .frame(minWidth: 760, minHeight: 750)
        .navigationTitle(fileURL.lastPathComponent)
    }

    // MARK: - Tablet Kısayol Tuşu İşleyici
    private func handleTabletShortcut(slot: TabletShortcutSlot, action: TabletShortcutAction) {
        var hudTitle = action.title

        switch action {
        case .pen:
            selectedTool = .pen
        case .highlighter:
            selectedTool = .highlighter
        case .eraser:
            selectedTool = .eraser
        case .togglePenEraser:
            if selectedTool == .eraser {
                selectedTool = .pen
                hudTitle = "Kalem Aracına Geçildi"
            } else {
                selectedTool = .eraser
                hudTitle = "Silgi Aracına Geçildi"
            }
        case .togglePenHighlighter:
            if selectedTool == .highlighter {
                selectedTool = .pen
                hudTitle = "Kalem Aracına Geçildi"
            } else {
                selectedTool = .highlighter
                hudTitle = "Fosforlu Kaleme Geçildi"
            }
        case .cycleTools:
            switch selectedTool {
            case .none:
                selectedTool = .pen
                hudTitle = "Kalem Aracı"
            case .pen:
                selectedTool = .highlighter
                hudTitle = "Fosforlu Kalem"
            case .highlighter:
                selectedTool = .eraser
                hudTitle = "Silgi Aracı"
            case .eraser, .text:
                selectedTool = .none
                hudTitle = "El Aracı (Sayfayı Kaydır / Gezin)"
            }
        case .textTool:
            selectedTool = .text
        case .cursorTool:
            selectedTool = .none
        case .nextPenColor:
            if selectedTool == .highlighter {
                let colors = PenPreset.highlightColors
                if let idx = colors.firstIndex(of: hlColor) {
                    hlColor = colors[(idx + 1) % colors.count]
                } else {
                    hlColor = colors[0]
                }
                hudTitle = "Fosforlu Kalem Rengi Değiştirildi"
            } else {
                if selectedTool != .pen {
                    selectedTool = .pen
                }
                let colors = PenPreset.colors
                if let idx = colors.firstIndex(of: penColor) {
                    penColor = colors[(idx + 1) % colors.count]
                } else {
                    penColor = colors[0]
                }
                hudTitle = "Kalem Rengi Değiştirildi"
            }
        case .increaseBrushSize:
            if selectedTool == .eraser {
                settings.eraserRadius = min(40, settings.eraserRadius + 4)
                hudTitle = "Silgi Boyutu: \(Int(settings.eraserRadius)) pt"
            } else if selectedTool == .highlighter {
                let sizes = PenPreset.hlSizes.map(\.1)
                if let next = sizes.first(where: { $0 > hlSize }) {
                    hlSize = next
                } else if let last = sizes.last {
                    hlSize = last
                }
                hudTitle = "Fosforlu Kalınlığı Artırıldı"
            } else {
                if selectedTool != .pen { selectedTool = .pen }
                let sizes = PenPreset.penSizes.map(\.1)
                if let next = sizes.first(where: { $0 > penSize }) {
                    penSize = next
                } else if let last = sizes.last {
                    penSize = last
                }
                hudTitle = "Kalem Kalınlığı Artırıldı"
            }
        case .decreaseBrushSize:
            if selectedTool == .eraser {
                settings.eraserRadius = max(10, settings.eraserRadius - 4)
                hudTitle = "Silgi Boyutu: \(Int(settings.eraserRadius)) pt"
            } else if selectedTool == .highlighter {
                let sizes = PenPreset.hlSizes.map(\.1)
                if let prev = sizes.last(where: { $0 < hlSize }) {
                    hlSize = prev
                } else if let first = sizes.first {
                    hlSize = first
                }
                hudTitle = "Fosforlu Kalınlığı Azaltıldı"
            } else {
                if selectedTool != .pen { selectedTool = .pen }
                let sizes = PenPreset.penSizes.map(\.1)
                if let prev = sizes.last(where: { $0 < penSize }) {
                    penSize = prev
                } else if let first = sizes.first {
                    penSize = first
                }
                hudTitle = "Kalem Kalınlığı Azaltıldı"
            }
        case .undo:
            viewModel.undo()
            hudTitle = "Geri Alındı"
        case .redo:
            viewModel.redo()
            hudTitle = "Yinelendi"
        case .clearPageAnnotations:
            viewModel.clearCurrentPageInkAnnotations()
            return
        case .saveDocument:
            viewModel.saveNow()
            hudTitle = "Belge Kaydedildi"
        case .quickJumpAnswerKey:
            viewModel.toggleQuickJump()
            return
        case .nextPage:
            let nextIdx = min(max(0, viewModel.pageCount - 1), viewModel.currentPage)
            viewModel.goToPage(nextIdx)
            hudTitle = "Sayfa \(nextIdx + 1)"
        case .previousPage:
            let prevIdx = max(0, viewModel.currentPage - 2)
            viewModel.goToPage(prevIdx)
            hudTitle = "Sayfa \(prevIdx + 1)"
        case .zoomIn:
            viewModel.zoomIn()
            hudTitle = "Yakınlaştırıldı (%\(viewModel.zoomScalePercent))"
        case .zoomOut:
            viewModel.zoomOut()
            hudTitle = "Uzaklaştırıldı (%\(viewModel.zoomScalePercent))"
        case .zoomFit:
            viewModel.zoomToFit()
            hudTitle = "Sayfaya Sığdırıldı"
        case .disabled:
            return
        }

        withAnimation(.easeInOut(duration: 0.18)) {
            tabletShortcutToast = (badge: slot.shortBadge, title: hudTitle, icon: action.iconName)
        }
        tabletShortcutToastTask?.cancel()
        tabletShortcutToastTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1300))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.2)) {
                tabletShortcutToast = nil
            }
        }
    }

    // MARK: - Toolbar
    private var toolbar: some View {
        HStack(spacing: 5) {
            // MARK: - Uygulama Logosu
            Button {
                viewModel.flushSaveOnExit()
                AppState.shared.closeDocument()
            } label: {
                Image("AppLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Ana Sayfaya Dön (Belgeyi Kapat)")
            .onHover { inside in
                if inside {
                    NSCursor.pointingHand.push()
                } else {
                    NSCursor.pop()
                }
            }
            .padding(.trailing, 1)

            divider

            // Ana Sayfaya Dön / Kapat
            Button {
                viewModel.flushSaveOnExit()
                AppState.shared.closeDocument()
            } label: {
                Image(systemName: "chevron.backward")
                    .font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(TBStyle(active: false))
            .help("Belgeyi Kapat (⌘W)")

            // Open file
            Button { AppState.shared.openFilePicker() } label: {
                Image(systemName: "folder")
                    .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(TBStyle(active: false))
            .help("PDF Aç (⌘O)")
            .keyboardShortcut("o", modifiers: .command)

            divider

            // ── El Aracı / Gezin (Sayfayı Kaydır) ────
            Button {
                selectedTool = .none
                showPenPanel = false
                showHlPanel = false
                showTextPanel = false
            } label: {
                Image(systemName: "hand.raised.fill")
                    .font(.system(size: 12.5, weight: .medium))
            }
            .buttonStyle(TBStyle(active: selectedTool == .none))
            .help("El Aracı (Sayfayı Kalem veya Fareyle Tutup Kaydır)")

            // ── Pen ──────────────────────────────────
            Button {
                if selectedTool == .pen { showPenPanel.toggle() }
                else { selectedTool = .pen; showHlPanel = false; showTextPanel = false }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "pencil").font(.system(size: 12.5, weight: .medium))
                    // Color swatch
                    if selectedTool == .pen {
                        Circle().fill(penColor).frame(width: 7, height: 7)
                            .overlay(Circle().stroke(Color.primary.opacity(0.25), lineWidth: 0.5))
                    }
                }
            }
            .buttonStyle(TBStyle(active: selectedTool == .pen))
            .help("Kalem")
            .popover(isPresented: $showPenPanel, arrowEdge: .bottom) {
                PenPanel(
                    selectedColor: $penColor,
                    selectedSize: $penSize,
                    customColor: $customPenColor,
                    presetColors: PenPreset.colors,
                    sizes: PenPreset.penSizes
                )
            }

            // ── Highlighter ───────────────────────────
            Button {
                if selectedTool == .highlighter { showHlPanel.toggle() }
                else { selectedTool = .highlighter; showPenPanel = false; showTextPanel = false }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "highlighter").font(.system(size: 12.5, weight: .medium))
                    if selectedTool == .highlighter {
                        Circle().fill(hlColor).frame(width: 7, height: 7)
                            .overlay(Circle().stroke(Color.primary.opacity(0.25), lineWidth: 0.5))
                    }
                }
            }
            .buttonStyle(TBStyle(active: selectedTool == .highlighter))
            .help("Fosforlu Kalem")
            .popover(isPresented: $showHlPanel, arrowEdge: .bottom) {
                HighlighterPanel(selectedColor: $hlColor, selectedSize: $hlSize)
            }

            // ── Metin (Yazı Ekle & Düzenle) ───────────
            Button {
                if selectedTool == .text { showTextPanel.toggle() }
                else {
                    selectedTool = .text
                    showPenPanel = false
                    showHlPanel = false
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "character.textbox").font(.system(size: 12.5, weight: .medium))
                    if selectedTool == .text {
                        Circle().fill(textColor).frame(width: 7, height: 7)
                            .overlay(Circle().stroke(Color.primary.opacity(0.25), lineWidth: 0.5))
                    }
                }
            }
            .buttonStyle(TBStyle(active: selectedTool == .text))
            .help("Metin Ekle & Yazı Düzenle")
            .popover(isPresented: $showTextPanel, arrowEdge: .bottom) {
                TextPanel(
                    selectedColor: $textColor,
                    selectedSize: $textSize,
                    customColor: $customTextColor,
                    isBold: $textIsBold,
                    isItalic: $textIsItalic,
                    bgMode: $textBgMode,
                    presetColors: TextPreset.colors,
                    sizes: TextPreset.sizes
                )
            }

            // ── Eraser ────────────────────────────────
            Button {
                selectedTool = (selectedTool == .eraser) ? .none : .eraser
                showPenPanel = false; showHlPanel = false; showTextPanel = false
            } label: {
                Image(systemName: "eraser").font(.system(size: 12.5, weight: .medium))
            }
            .buttonStyle(TBStyle(active: selectedTool == .eraser))
            .help("Silgi")

            divider

            // Undo / Redo
            HStack(spacing: 2) {
                Button { viewModel.undo() } label: {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(TBStyle(active: false))
                .disabled(!viewModel.canUndo)
                .help("Geri Al (⌘Z)")
                .keyboardShortcut("z", modifiers: .command)

                Button { viewModel.redo() } label: {
                    Image(systemName: "arrow.uturn.forward")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(TBStyle(active: false))
                .disabled(!viewModel.canRedo)
                .help("Yeniden Yap (⌘⇧Z)")
                .keyboardShortcut("z", modifiers: [.command, .shift])
            }

            divider

            // ── Zoom Kontrolleri ──────────────────────────
            HStack(spacing: 2) {
                Button { viewModel.zoomOut() } label: {
                    Image(systemName: "minus.magnifyingglass")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(TBStyle(active: false))
                .help("Uzaklaştır (⌘- veya ⌘ + Fare Tekerleği)")
                .keyboardShortcut("-", modifiers: .command)

                // Tam Ekran Genişliğine Oturt / Sayfaya Sığdır
                Button { viewModel.zoomToFit() } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 10.5, weight: .medium))
                }
                .buttonStyle(TBStyle(active: viewModel.isAutoScaled))
                .help("Tam Ekran Genişliğine Sığdır (⌘0 / İki Parmakla Çift Dokun)")
                .keyboardShortcut("0", modifiers: .command)

                Button { viewModel.zoomIn() } label: {
                    Image(systemName: "plus.magnifyingglass")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(TBStyle(active: false))
                .help("Yakınlaştır (⌘= veya ⌘ + Fare Tekerleği)")
                .keyboardShortcut("=", modifiers: .command)

                // Canlı Yüzde Rozeti
                Button {
                    viewModel.zoomToFit()
                } label: {
                    Text(viewModel.isAutoScaled ? "Genişlik" : "%\(viewModel.zoomScalePercent)")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(viewModel.isAutoScaled ? Color.accentColor : Color.secondary)
                        .padding(.horizontal, 4)
                        .lineLimit(1)
                        .fixedSize()
                }
                .buttonStyle(TBStyle(active: false))
                .help("Yakınlaştırma Oranı (Tam ekran genişliğine sığdırmak için tıklayın)")
            }
            .fixedSize()
            .layoutPriority(2)

            // Harici Kalem / Grafik Tablet Durum Göstergesi
            if settings.stylusEnabled && (stylusManager.isStylusDetected || stylusManager.isStylusInProximity) {
                HStack(spacing: 4) {
                    Circle()
                        .fill(stylusManager.isStylusInProximity ? Color.green : Color.secondary.opacity(0.6))
                        .frame(width: 5.5, height: 5.5)

                    Image(systemName: "pencil.tip")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(stylusManager.isStylusInProximity ? Color.green : Color.secondary)

                    if settings.stylusPressureEnabled && stylusManager.currentPressure > 0.02 {
                        Text("%\(Int(round(stylusManager.currentPressure * 100)))")
                            .font(.system(size: 9, weight: .bold, design: .rounded))
                            .foregroundStyle(Color.green)
                            .monospacedDigit()
                    }
                }
                .padding(.horizontal, 5)
                .padding(.vertical, 2.5)
                .background(Color.primary.opacity(0.04), in: Capsule())
                .overlay(Capsule().stroke(Color.primary.opacity(0.08), lineWidth: 0.5))
                .help(stylusManager.isStylusInProximity ? "Harici Kalem Aktif • Basınç Algılanıyor" : "Harici Grafik Tablet Kalemi Bağlı")
            }

            Spacer(minLength: 6)

            // Page info & thumbnail quick-scroll button
            if viewModel.pageCount > 0 {
                // Kaydediliyor Yazısı (Sayfa sayısının hemen solunda)
                if viewModel.isSaving || viewModel.savedRecently {
                    Text("Kaydediliyor")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize()
                        .transition(.opacity)
                }

                Button {
                    withAnimation(.easeInOut(duration: 0.22)) {
                        showThumbnailPanel.toggle()
                        if !showThumbnailPanel {
                            PDFThumbnailCache.shared.clear()
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "square.grid.2x2")
                            .font(.system(size: 11, weight: .semibold))

                        Text("\(viewModel.currentPage) / \(viewModel.pageCount)")
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .monospacedDigit()
                            .lineLimit(1)
                            .fixedSize()

                        Image(systemName: showThumbnailPanel ? "chevron.right" : "chevron.down")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 4)
                }
                .buttonStyle(TBStyle(active: showThumbnailPanel))
                .help("Sayfa Önizlemeleri ve Hızlı Kaydırma (⌘⇧P)")
                .keyboardShortcut("p", modifiers: [.command, .shift])

                QuickJumpToolbarButton(viewModel: viewModel)
            }

            // ── Arama ve Yazdırma ──────────────────────────
            HStack(spacing: 2) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        viewModel.isSearchVisible.toggle()
                        if !viewModel.isSearchVisible { viewModel.closeSearch() }
                    }
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12.5, weight: .medium))
                }
                .buttonStyle(TBStyle(active: viewModel.isSearchVisible))
                .help("Belgede Ara (⌘F)")
                .keyboardShortcut("f", modifiers: .command)

                Menu {
                    Button {
                        viewModel.printDocument()
                    } label: {
                        Label("Tüm Sayfaları Yazdır… (1 - \(viewModel.pageCount))", systemImage: "printer.fill")
                    }

                    Button {
                        viewModel.printDocument(pageRange: viewModel.currentPage...viewModel.currentPage)
                    } label: {
                        Label("Mevcut Sayfayı Yazdır (Sayfa \(viewModel.currentPage))…", systemImage: "doc.text")
                    }
                } label: {
                    Image(systemName: "printer")
                        .font(.system(size: 12.5, weight: .medium))
                } primaryAction: {
                    viewModel.printDocument()
                }
                .buttonStyle(TBStyle(active: false))
                .help("Yazdır (⌘P)")

                Button {
                    viewModel.flattenAndSaveNow()
                } label: {
                    Image(systemName: "square.and.arrow.down.on.square")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(TBStyle(active: false))
                .help("Değişiklikleri PDF'e İşle ve Üstüne Kaydet (⌘⇧S)")
            }

            divider

            // Favorilere Ekle / Kaldır
            Button {
                appState.toggleFavoriteURL(fileURL)
                viewModel.showQuickJumpToast(
                    appState.isFavorite(fileURL)
                        ? "⭐️ Favorilere eklendi"
                        : "Favorilerden kaldırıldı"
                )
            } label: {
                Image(systemName: appState.isFavorite(fileURL) ? "star.fill" : "star")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(appState.isFavorite(fileURL) ? Color.orange : Color.primary)
            }
            .buttonStyle(TBStyle(active: false))
            .help(appState.isFavorite(fileURL) ? "Favorilerden Kaldır" : "Favorilere Ekle")

            divider

            // Yeniden Adlandır & Ayarlar
            HStack(spacing: 2) {
                Button {
                    AppState.shared.showRenameCurrentDocument = true
                } label: {
                    Image(systemName: "pencil.and.outline")
                        .font(.system(size: 12.5, weight: .medium))
                }
                .buttonStyle(TBStyle(active: false))
                .help("Belgeyi Yeniden Adlandır (⌘⇧R)")

                Button {
                    AppState.shared.showSettings = true
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 12.5, weight: .medium))
                }
                .buttonStyle(TBStyle(active: false))
                .help("Ayarlar (⌘,)")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 38)
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.12))
            .frame(width: 1, height: 18)
            .padding(.horizontal, 1)
    }
}

// MARK: - Pen Panel Popover
struct PenPanel: View {
    @Binding var selectedColor: Color
    @Binding var selectedSize: CGFloat
    @Binding var customColor: Color
    let presetColors: [Color]
    let sizes: [(String, CGFloat)]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Kalem").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)

            // Color row
            VStack(alignment: .leading, spacing: 6) {
                Text("Renk").font(.caption).foregroundStyle(.tertiary)
                HStack(spacing: 7) {
                    ForEach(presetColors.indices, id: \.self) { i in
                        ColorSwatch(color: presetColors[i], selected: selectedColor == presetColors[i]) {
                            selectedColor = presetColors[i]
                        }
                    }
                    // Custom color
                    ColorPicker("", selection: $customColor, supportsOpacity: false)
                        .labelsHidden()
                        .frame(width: 24, height: 24)
                        .onChange(of: customColor) { c in selectedColor = c }
                        .help("Özel renk")
                }
            }

            // Size row
            VStack(alignment: .leading, spacing: 6) {
                Text("Kalınlık").font(.caption).foregroundStyle(.tertiary)
                HStack(spacing: 8) {
                    ForEach(sizes, id: \.0) { label, val in
                        SizeChip(label: label, value: val, selected: selectedSize == val) {
                            selectedSize = val
                        }
                    }
                }
                // Preview stroke
                Canvas { ctx, size in
                    var path = Path()
                    let y = size.height / 2
                    path.move(to: CGPoint(x: 8, y: y))
                    path.addLine(to: CGPoint(x: size.width - 8, y: y))
                    ctx.stroke(path, with: .color(selectedColor),
                               style: StrokeStyle(lineWidth: min(selectedSize, 12), lineCap: .round))
                }
                .frame(height: 28)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
            }

            // Harici Kalem & Basınç Ayarı Hızlı Geçişi
            Divider()

            if AppSettings.shared.stylusEnabled {
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "waveform.path.ecg")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(AppSettings.shared.stylusPressureEnabled ? Color.indigo : Color.secondary)

                        VStack(alignment: .leading, spacing: 1) {
                            Text("Dinamik Basınç Hassasiyeti")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.primary)

                            Text(AppSettings.shared.stylusPressureEnabled
                                 ? "Açık • Bastırma kuvvetine göre kalınlaşır"
                                 : "Kapalı • Sabit kalınlıkta çizer")
                                .font(.system(size: 9))
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        Toggle("", isOn: Binding<Bool>(
                            get: { AppSettings.shared.stylusPressureEnabled },
                            set: { AppSettings.shared.stylusPressureEnabled = $0 }
                        ))
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .labelsHidden()
                    }

                    HStack {
                        Spacer()
                        Button {
                            AppState.shared.openSettings(tab: .stylus)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "applepencil.and.scribble")
                                    .font(.system(size: 9.5))
                                Text("Tüm Kalem & Tablet Ayarları…")
                                    .font(.system(size: 10))
                            }
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.indigo)
                    }
                }
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "applepencil.and.scribble")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.indigo)

                    VStack(alignment: .leading, spacing: 1) {
                        Text("Harici Kalem / Tablet")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.primary)

                        Text("Wacom, Huion, Apple Pencil (Sidecar)")
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Button("Etkinleştir…") {
                        AppState.shared.openSettings(tab: .stylus)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }
        }
        .padding(16)
        .frame(width: 300)
    }
}

// MARK: - Highlighter Panel Popover
struct HighlighterPanel: View {
    @Binding var selectedColor: Color
    @Binding var selectedSize: CGFloat
    let colors = PenPreset.highlightColors
    let sizes  = PenPreset.hlSizes

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Fosforlu Kalem").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)

            // Color row
            VStack(alignment: .leading, spacing: 6) {
                Text("Renk").font(.caption).foregroundStyle(.tertiary)
                HStack(spacing: 8) {
                    ForEach(colors.indices, id: \.self) { i in
                        ColorSwatch(color: colors[i], selected: selectedColor == colors[i]) {
                            selectedColor = colors[i]
                        }
                    }
                }
            }

            // Size
            VStack(alignment: .leading, spacing: 6) {
                Text("Genişlik").font(.caption).foregroundStyle(.tertiary)
                HStack(spacing: 8) {
                    ForEach(sizes, id: \.0) { label, val in
                        SizeChip(label: label, value: val, selected: selectedSize == val) {
                            selectedSize = val
                        }
                    }
                }
                // Preview
                Canvas { ctx, size in
                    var path = Path()
                    let y = size.height / 2
                    path.move(to: CGPoint(x: 8, y: y))
                    path.addLine(to: CGPoint(x: size.width - 8, y: y))
                    ctx.stroke(path, with: .color(selectedColor.opacity(0.4)),
                               style: StrokeStyle(lineWidth: min(selectedSize, 30), lineCap: .round))
                }
                .frame(height: 34)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
            }
        }
        .padding(16)
        .frame(width: 270)
    }
}

// MARK: - Color Swatch
struct ColorSwatch: View {
    let color: Color
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(color)
                .frame(width: 22, height: 22)
                .overlay(
                    Circle()
                        .stroke(selected ? Color.white : Color.clear, lineWidth: 2)
                )
                .overlay(
                    Circle()
                        .stroke(selected ? Color.accentColor : Color.primary.opacity(0.15), lineWidth: selected ? 2.5 : 0.5)
                        .padding(selected ? -1 : 0)
                )
                .shadow(color: .black.opacity(0.18), radius: 1.5, y: 1)
        }
        .buttonStyle(.plain)
        .animation(.easeInOut(duration: 0.1), value: selected)
    }
}

// MARK: - Size Chip
struct SizeChip: View {
    let label: String
    let value: CGFloat
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 11, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? Color.accentColor : Color.primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(selected ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.06))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(selected ? Color.accentColor : Color.clear, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .animation(.easeInOut(duration: 0.1), value: selected)
    }
}

// MARK: - Toolbar Button Style
struct TBStyle: ButtonStyle {
    let active: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(minWidth: 26, minHeight: 26)
            .padding(.horizontal, 3)
            .background(
                RoundedRectangle(cornerRadius: 5)
                    .fill(active
                          ? Color.accentColor.opacity(0.16)
                          : configuration.isPressed ? Color.primary.opacity(0.08) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5)
                    .stroke(active ? Color.accentColor.opacity(0.5) : Color.clear, lineWidth: 1)
            )
            .foregroundStyle(active ? Color.accentColor : Color.primary)
            .contentShape(Rectangle())
    }
}

// MARK: - PDF Thumbnail Cache (Memory-Bounded Sliding Window)
final class PDFThumbnailCache {
    static let shared = PDFThumbnailCache()
    private let cache = NSCache<NSString, NSImage>()
    private let lock = NSLock()
    private var cachedKeys = Set<String>()

    init() {
        // En fazla 30 önizleme görseli ve maksimum 25 MB RAM sınırı
        cache.countLimit = 30
        cache.totalCostLimit = 25 * 1024 * 1024
    }

    private func cacheKey(url: URL?, pageIndex: Int, revision: Int = 0) -> String {
        let path = url?.standardizedFileURL.path ?? "unnamed"
        return "\(path)_\(revision)_\(pageIndex)"
    }

    func get(url: URL?, pageIndex: Int, revision: Int = 0) -> NSImage? {
        let key = cacheKey(url: url, pageIndex: pageIndex, revision: revision)
        return cache.object(forKey: key as NSString)
    }

    func set(url: URL?, pageIndex: Int, revision: Int = 0, image: NSImage) {
        let key = cacheKey(url: url, pageIndex: pageIndex, revision: revision)
        let cost = max(Int(image.size.width * image.size.height * 4), 1024)
        cache.setObject(image, forKey: key as NSString, cost: cost)
        lock.lock()
        cachedKeys.insert(key)
        lock.unlock()
    }

    /// Aktif sayfanın uzağındaki (pencere dışındaki) tüm küçük resimleri RAM'den siler
    func trim(activePage: Int, window: Int = 10, for url: URL?) {
        guard let url = url else { return }
        let path = url.standardizedFileURL.path
        let minKeep = max(0, activePage - window)
        let maxKeep = activePage + window

        lock.lock()
        let keysToCheck = cachedKeys
        lock.unlock()

        for key in keysToCheck {
            if key.hasPrefix(path) {
                if let lastUnderscore = key.lastIndex(of: "_"),
                   let pIdx = Int(key[key.index(after: lastUnderscore)...]) {
                    if pIdx < minKeep || pIdx > maxKeep {
                        cache.removeObject(forKey: key as NSString)
                        lock.lock()
                        cachedKeys.remove(key)
                        lock.unlock()
                    }
                }
            }
        }
    }

    func clear() {
        cache.removeAllObjects()
        lock.lock()
        cachedKeys.removeAll()
        lock.unlock()
    }
}

// MARK: - Page Drop Edge
enum PageDropHighlightEdge {
    case none
    case top
    case bottom
}

// MARK: - Page Thumbnail Card (On-Demand & RAM-Optimized)
struct PageThumbnailCard: View {
    weak var document: PDFDocument?
    let pageIndex: Int
    let revision: Int
    let documentURL: URL?
    let isSelected: Bool
    let isSelectionMode: Bool
    let isMarkedForDeletion: Bool
    let canDelete: Bool
    let isBeingDragged: Bool
    let dropHighlightEdge: PageDropHighlightEdge
    let onClick: () -> Void
    let onRequestDelete: () -> Void

    @State private var thumbnailImage: NSImage?
    @State private var isHovered = false

    private var strokeColor: Color {
        if isSelectionMode && isMarkedForDeletion {
            return Color.red
        }
        if isSelected {
            return Color.accentColor
        }
        return isHovered ? Color.primary.opacity(0.32) : Color.primary.opacity(0.12)
    }

    private var strokeWidth: CGFloat {
        if (isSelectionMode && isMarkedForDeletion) || isSelected {
            return 2.5
        }
        return 1
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Button(action: onClick) {
                VStack(spacing: 6) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 6)
                            .fill(Color.primary.opacity(0.04))
                            .frame(width: 140, height: 180)

                        if let img = thumbnailImage {
                            Image(nsImage: img)
                                .resizable()
                                .scaledToFit()
                                .frame(maxWidth: 136, maxHeight: 176)
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                                .shadow(color: .black.opacity(isSelected ? 0.35 : 0.16), radius: isSelected ? 5 : 2, y: 1.5)
                        } else {
                            ProgressView()
                                .scaleEffect(0.65)
                        }

                        if isSelectionMode && isMarkedForDeletion {
                            RoundedRectangle(cornerRadius: 6)
                                .fill(Color.red.opacity(0.12))
                                .frame(width: 140, height: 180)
                        }
                    }
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(strokeColor, lineWidth: strokeWidth)
                    )
                    .scaleEffect(isHovered && !isBeingDragged ? 1.02 : 1.0)
                    .animation(.spring(response: 0.22, dampingFraction: 0.7), value: isHovered)

                    HStack(spacing: 4) {
                        if isSelected {
                            Circle()
                                .fill(Color.accentColor)
                                .frame(width: 5, height: 5)
                        }
                        Text("\(pageIndex + 1)")
                            .font(.system(size: 11, weight: isSelected ? .bold : .medium, design: .rounded))
                            .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                            .monospacedDigit()
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(
                        Capsule()
                            .fill(isSelected ? Color.accentColor.opacity(0.15) : Color.clear)
                    )
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // Üst-sağ aksiyon katmanı (iç içe Button oluşturmamak için kardeş görünüm)
            if isSelectionMode {
                Image(systemName: isMarkedForDeletion ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(isMarkedForDeletion ? Color.red : Color.secondary.opacity(0.85))
                    .background(
                        Circle()
                            .fill(Color(NSColor.windowBackgroundColor).opacity(0.9))
                            .padding(1)
                    )
                    .padding(6)
                    .allowsHitTesting(false)
            } else if isHovered && canDelete && !isBeingDragged {
                Button(action: onRequestDelete) {
                    Image(systemName: "trash.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Color.red.opacity(0.92)))
                        .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                }
                .buttonStyle(.plain)
                .padding(6)
                .help("Sayfa \(pageIndex + 1)'i Sil")
            }
        }
        .padding(.vertical, 3)
        .overlay(alignment: .top) {
            if dropHighlightEdge == .top {
                PageDropInsertionLine()
                    .offset(y: -3.5)
            }
        }
        .overlay(alignment: .bottom) {
            if dropHighlightEdge == .bottom {
                PageDropInsertionLine()
                    .offset(y: 3.5)
            }
        }
        .opacity(isBeingDragged ? 0.42 : 1.0)
        .onHover { hovering in
            isHovered = hovering
        }
        .task(id: "\(pageIndex)_\(revision)") {
            await loadThumbnail()
        }
        .onDisappear {
            thumbnailImage = nil
        }
    }

    @MainActor
    private func loadThumbnail() async {
        if let cached = PDFThumbnailCache.shared.get(url: documentURL, pageIndex: pageIndex, revision: revision) {
            self.thumbnailImage = cached
            return
        }

        self.thumbnailImage = nil
        guard let pageRef = document?.page(at: pageIndex) else { return }

        let targetURL = documentURL
        let idx = pageIndex
        let rev = revision

        let worker = Task.detached(priority: .utility) { () -> ThumbnailResultBox in
            guard !Task.isCancelled else { return ThumbnailResultBox(image: nil) }
            let rendered = autoreleasepool {
                pageRef.thumbnail(of: CGSize(width: 140, height: 180), for: .cropBox)
            }
            return ThumbnailResultBox(image: rendered)
        }

        let result = await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }

        guard !Task.isCancelled, let finalImg = result.image else { return }
        PDFThumbnailCache.shared.set(url: targetURL, pageIndex: idx, revision: rev, image: finalImg)
        self.thumbnailImage = finalImg
    }
}

private struct ThumbnailResultBox: @unchecked Sendable {
    let image: NSImage?
}

private struct PageDropInsertionLine: View {
    var body: some View {
        HStack(spacing: 0) {
            Circle()
                .fill(Color.accentColor)
                .frame(width: 7, height: 7)
            Rectangle()
                .fill(Color.accentColor)
                .frame(height: 2.5)
            Circle()
                .fill(Color.accentColor)
                .frame(width: 7, height: 7)
        }
        .padding(.horizontal, 4)
        .allowsHitTesting(false)
    }
}

private struct PageDragReorderModifier: ViewModifier {
    let enabled: Bool
    let pageIndex: Int
    @Binding var draggingPageIndex: Int?
    @Binding var dropTargetPageIndex: Int?
    let onMove: (Int, Int) -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content
                .onHover { _ in
                    if NSEvent.pressedMouseButtons == 0 && (draggingPageIndex != nil || dropTargetPageIndex != nil) {
                        draggingPageIndex = nil
                        dropTargetPageIndex = nil
                    }
                }
                .onDrag {
                    draggingPageIndex = pageIndex
                    return NSItemProvider(object: "exampdf-page:\(pageIndex)" as NSString)
                }
                .onDrop(
                    of: [.text],
                    delegate: PageThumbnailDropDelegate(
                        targetPageIndex: pageIndex,
                        draggingPageIndex: $draggingPageIndex,
                        dropTargetPageIndex: $dropTargetPageIndex,
                        onMove: onMove
                    )
                )
        } else {
            content
        }
    }
}

private struct PageThumbnailDropDelegate: DropDelegate {
    let targetPageIndex: Int
    @Binding var draggingPageIndex: Int?
    @Binding var dropTargetPageIndex: Int?
    let onMove: (Int, Int) -> Void

    func validateDrop(info: DropInfo) -> Bool {
        draggingPageIndex != nil
    }

    func dropEntered(info: DropInfo) {
        if let from = draggingPageIndex, from != targetPageIndex {
            dropTargetPageIndex = targetPageIndex
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: draggingPageIndex != nil ? .move : .forbidden)
    }

    func dropExited(info: DropInfo) {
        if dropTargetPageIndex == targetPageIndex {
            dropTargetPageIndex = nil
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        let source = draggingPageIndex
        draggingPageIndex = nil
        dropTargetPageIndex = nil
        guard let sourceIndex = source, sourceIndex != targetPageIndex else {
            return false
        }
        onMove(sourceIndex, targetPageIndex)
        return true
    }
}

// MARK: - Thumbnail Sidebar View (Hızlı Önizleme ve Kaydırma Bölümü)
struct ThumbnailSidebarView: View {
    @ObservedObject var viewModel: PDFEditorViewModel
    @Binding var isPresented: Bool

    @State private var isSelectionMode: Bool = false
    @State private var selectedPageIndices: Set<Int> = []
    @State private var lastSelectedPageIndex: Int? = nil
    @State private var pagesPendingDeletion: Set<Int> = []
    @State private var showDeleteConfirmation: Bool = false
    @State private var draggingPageIndex: Int? = nil
    @State private var dropTargetPageIndex: Int? = nil
    @State private var showVaultSheet: Bool = false

    private var deleteAlertTitle: String {
        if pagesPendingDeletion.count == 1, let single = pagesPendingDeletion.first {
            return "Sayfa \(single + 1) Silinsin mi?"
        }
        return "\(pagesPendingDeletion.count) Sayfa Silinsin mi?"
    }

    private var deleteAlertMessage: String {
        if pagesPendingDeletion.count == 1, let single = pagesPendingDeletion.first {
            return "Sayfa \(single + 1) PDF belgesinden silinecektir. Gerekirse ⌘Z veya Silinen Sayfalar Kasası ile geri yükleyebilirsiniz."
        }
        return "Seçilen \(pagesPendingDeletion.count) sayfa PDF belgesinden silinecektir. Gerekirse ⌘Z veya Silinen Sayfalar Kasası ile geri yükleyebilirsiniz."
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 8) {
                Image(systemName: "square.grid.2x2.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.accentColor)

                Text("Sayfalar")
                    .font(.system(size: 12, weight: .semibold))

                Text("\(viewModel.pageCount)")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(Color.primary.opacity(0.08)))

                Spacer()

                if viewModel.pageCount > 1 {
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            isSelectionMode.toggle()
                            if !isSelectionMode {
                                selectedPageIndices.removeAll()
                                lastSelectedPageIndex = nil
                            }
                            draggingPageIndex = nil
                            dropTargetPageIndex = nil
                        }
                    } label: {
                        Text(isSelectionMode ? "Bitti" : "Seç")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .help(isSelectionMode ? "Çoklu seçim modundan çık" : "Silmek için birden fazla sayfa seç")
                }

                // Kapatma Seçeneği (Close button)
                Button {
                    withAnimation(.easeInOut(duration: 0.22)) {
                        isPresented = false
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.secondary)
                        .padding(5)
                        .background(Circle().fill(Color.primary.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .help("Önizlemeleri Kapat (Esc)")
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)
            .padding(.bottom, 8)

            // Üst Kontrol Alanı: Çoklu Seçim Çubuğu veya Hızlı Kaydırma
            if isSelectionMode {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(selectedPageIndices.isEmpty
                             ? "Silinecek sayfaları seçin"
                             : "\(selectedPageIndices.count) sayfa seçildi")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(selectedPageIndices.isEmpty ? Color.secondary : Color.primary)

                        Spacer()

                        if !selectedPageIndices.isEmpty {
                            Button("Temizle") {
                                selectedPageIndices.removeAll()
                                lastSelectedPageIndex = nil
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(Color.accentColor)
                        }
                    }

                    Button(role: .destructive) {
                        pagesPendingDeletion = selectedPageIndices
                        showDeleteConfirmation = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "trash")
                                .font(.system(size: 10.5, weight: .semibold))
                            Text("Seçilenleri Sil (\(selectedPageIndices.count))")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .controlSize(.small)
                    .disabled(selectedPageIndices.isEmpty || selectedPageIndices.count >= viewModel.pageCount)

                    if selectedPageIndices.count >= viewModel.pageCount {
                        Text("Belgede en az 1 sayfa kalmalıdır.")
                            .font(.system(size: 10))
                            .foregroundStyle(.red)
                    } else if selectedPageIndices.isEmpty {
                        Text("Aralık seçmek için ⇧ Shift ile tıklayın.")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color.red.opacity(0.06))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(Color.red.opacity(0.18), lineWidth: 1)
                        )
                )
                .padding(.horizontal, 10)
                .padding(.bottom, 6)
            } else if viewModel.pageCount > 1 {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Hızlı Kaydır:")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("Sayfa \(viewModel.currentPage) / \(viewModel.pageCount)")
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .foregroundStyle(Color.accentColor)
                            .monospacedDigit()
                    }

                    Slider(
                        value: Binding(
                            get: { Double(viewModel.currentPage) },
                            set: { val in
                                let target = Int(val.rounded())
                                if target != viewModel.currentPage && target >= 1 && target <= viewModel.pageCount {
                                    viewModel.goToPage(target - 1)
                                }
                            }
                        ),
                        in: 1...Double(viewModel.pageCount),
                        step: 1
                    )
                    .controlSize(.small)

                    Text("Sıralamak için sayfaları sürükleyin")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color.primary.opacity(0.04))
                )
                .padding(.horizontal, 10)
                .padding(.bottom, 6)
            }

            Divider()

            // Sayfa Önizlemeleri Kaydırma Listesi
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(spacing: 6) {
                        ForEach(0..<viewModel.pageCount, id: \.self) { pageIndex in
                            let dropEdge: PageDropHighlightEdge = {
                                guard !isSelectionMode,
                                      let target = dropTargetPageIndex,
                                      target == pageIndex,
                                      let from = draggingPageIndex,
                                      from != pageIndex else { return .none }
                                return from > pageIndex ? .top : .bottom
                            }()

                            PageThumbnailCard(
                                document: viewModel.pdfView?.document,
                                pageIndex: pageIndex,
                                revision: viewModel.documentRevision,
                                documentURL: viewModel.fileURL,
                                isSelected: viewModel.currentPage == (pageIndex + 1),
                                isSelectionMode: isSelectionMode,
                                isMarkedForDeletion: selectedPageIndices.contains(pageIndex),
                                canDelete: viewModel.pageCount > 1,
                                isBeingDragged: draggingPageIndex == pageIndex,
                                dropHighlightEdge: dropEdge,
                                onClick: {
                                    handleCardClick(pageIndex: pageIndex)
                                },
                                onRequestDelete: {
                                    pagesPendingDeletion = [pageIndex]
                                    showDeleteConfirmation = true
                                }
                            )
                            .modifier(
                                PageDragReorderModifier(
                                    enabled: !isSelectionMode && viewModel.pageCount > 1,
                                    pageIndex: pageIndex,
                                    draggingPageIndex: $draggingPageIndex,
                                    dropTargetPageIndex: $dropTargetPageIndex,
                                    onMove: { from, to in
                                        viewModel.movePage(from: from, to: to)
                                    }
                                )
                            )
                            .id(pageIndex + 1)
                            .contextMenu {
                                Button {
                                    viewModel.printDocument(pageRange: (pageIndex + 1)...(pageIndex + 1))
                                } label: {
                                    Label("Bu Sayfayı Yazdır (Sayfa \(pageIndex + 1))…", systemImage: "printer")
                                }

                                Button {
                                    viewModel.printDocument()
                                } label: {
                                    Label("Tüm Belgeyi Yazdır…", systemImage: "printer.fill")
                                }

                                if viewModel.pageCount > 1 {
                                    Divider()

                                    Button {
                                        viewModel.movePage(from: pageIndex, to: pageIndex - 1)
                                    } label: {
                                        Label("Yukarı Taşı", systemImage: "arrow.up")
                                    }
                                    .disabled(pageIndex <= 0)

                                    Button {
                                        viewModel.movePage(from: pageIndex, to: pageIndex + 1)
                                    } label: {
                                        Label("Aşağı Taşı", systemImage: "arrow.down")
                                    }
                                    .disabled(pageIndex >= viewModel.pageCount - 1)

                                    Divider()

                                    Button {
                                        withAnimation(.easeInOut(duration: 0.15)) {
                                            isSelectionMode = true
                                            selectedPageIndices.insert(pageIndex)
                                            lastSelectedPageIndex = pageIndex
                                            draggingPageIndex = nil
                                            dropTargetPageIndex = nil
                                        }
                                    } label: {
                                        Label("Çoklu Sayfa Seçimi…", systemImage: "checkmark.circle")
                                    }

                                    Button(role: .destructive) {
                                        pagesPendingDeletion = [pageIndex]
                                        showDeleteConfirmation = true
                                    } label: {
                                        Label("Bu Sayfayı Sil (Sayfa \(pageIndex + 1))…", systemImage: "trash")
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                }
                .onChange(of: viewModel.currentPage) { newPage in
                    withAnimation(.easeInOut(duration: 0.2)) {
                        proxy.scrollTo(newPage, anchor: .center)
                    }
                }
            }

            if !viewModel.deletedVaultEntries.isEmpty {
                Divider()
                Button {
                    showVaultSheet = true
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "tray.and.arrow.up.fill")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(Color.accentColor)

                        Text("Silinen Sayfalar Kasası")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        Spacer(minLength: 4)

                        Text("\(viewModel.deletedVaultEntries.count)")
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(Color.accentColor))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .background(Color(NSColor.controlBackgroundColor).opacity(0.65))
                .help("Silinen sayfaları tek sayfa olarak buradan geri yükleyebilirsiniz")
            }
        }
        .frame(width: 224)
        .sheet(isPresented: $showVaultSheet) {
            DeletedPageVaultSheet(viewModel: viewModel, isPresented: $showVaultSheet)
        }
        .background(Color(NSColor.windowBackgroundColor))
        .onHover { _ in
            if NSEvent.pressedMouseButtons == 0 && (draggingPageIndex != nil || dropTargetPageIndex != nil) {
                draggingPageIndex = nil
                dropTargetPageIndex = nil
            }
        }
        .onChange(of: viewModel.documentRevision) { _ in
            selectedPageIndices = selectedPageIndices.filter { $0 >= 0 && $0 < viewModel.pageCount }
            if viewModel.pageCount <= 1 {
                isSelectionMode = false
                selectedPageIndices.removeAll()
                lastSelectedPageIndex = nil
            }
            draggingPageIndex = nil
            dropTargetPageIndex = nil
        }
        .alert(deleteAlertTitle, isPresented: $showDeleteConfirmation) {
            Button("Vazgeç", role: .cancel) {
                pagesPendingDeletion.removeAll()
            }
            Button("Sil", role: .destructive) {
                let toDelete = pagesPendingDeletion
                pagesPendingDeletion.removeAll()
                selectedPageIndices.removeAll()
                lastSelectedPageIndex = nil
                isSelectionMode = false
                viewModel.deletePages(at: toDelete)
            }
        } message: {
            Text(deleteAlertMessage)
        }
        .onExitCommand {
            withAnimation(.easeInOut(duration: 0.22)) {
                isPresented = false
                PDFThumbnailCache.shared.clear()
            }
        }
        .onDisappear {
            draggingPageIndex = nil
            dropTargetPageIndex = nil
            PDFThumbnailCache.shared.clear()
        }
    }

    private func handleCardClick(pageIndex: Int) {
        if isSelectionMode {
            let isShift = NSEvent.modifierFlags.contains(.shift)
            if isShift, let last = lastSelectedPageIndex {
                let range = min(last, pageIndex)...max(last, pageIndex)
                for idx in range {
                    selectedPageIndices.insert(idx)
                }
            } else if selectedPageIndices.contains(pageIndex) {
                selectedPageIndices.remove(pageIndex)
            } else {
                selectedPageIndices.insert(pageIndex)
            }
            lastSelectedPageIndex = pageIndex
        } else {
            viewModel.goToPage(pageIndex)
        }
    }
}

// MARK: - Text Panel Popover
struct TextPanel: View {
    @Binding var selectedColor: Color
    @Binding var selectedSize: CGFloat
    @Binding var customColor: Color
    @Binding var isBold: Bool
    @Binding var isItalic: Bool
    @Binding var bgMode: TextBackgroundMode
    let presetColors: [Color]
    let sizes: [(String, CGFloat)]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Metin & Yazı Düzenleme")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
            }

            // Renk Seçimi
            VStack(alignment: .leading, spacing: 6) {
                Text("Yazı Rengi").font(.caption).foregroundStyle(.tertiary)
                HStack(spacing: 7) {
                    ForEach(presetColors.indices, id: \.self) { i in
                        ColorSwatch(color: presetColors[i], selected: selectedColor == presetColors[i]) {
                            selectedColor = presetColors[i]
                        }
                    }
                    ColorPicker("", selection: $customColor, supportsOpacity: false)
                        .labelsHidden()
                        .frame(width: 24, height: 24)
                        .onChange(of: customColor) { c in selectedColor = c }
                        .help("Özel Renk")
                }
            }

            // Boyut ve Stil
            VStack(alignment: .leading, spacing: 6) {
                Text("Boyut ve Stil").font(.caption).foregroundStyle(.tertiary)
                HStack(spacing: 8) {
                    ForEach(sizes, id: \.0) { label, val in
                        SizeChip(label: label, value: val, selected: selectedSize == val) {
                            selectedSize = val
                        }
                    }

                    Divider().frame(height: 18)

                    // Kalın (Bold)
                    Button {
                        isBold.toggle()
                    } label: {
                        Image(systemName: "bold")
                            .font(.system(size: 11, weight: .bold))
                            .frame(width: 26, height: 24)
                            .background(isBold ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(isBold ? Color.accentColor : Color.clear, lineWidth: 1))
                            .foregroundStyle(isBold ? Color.accentColor : Color.primary)
                    }
                    .buttonStyle(.plain)
                    .help("Kalın")

                    // İtalik
                    Button {
                        isItalic.toggle()
                    } label: {
                        Image(systemName: "italic")
                            .font(.system(size: 11, weight: .medium))
                            .frame(width: 26, height: 24)
                            .background(isItalic ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(isItalic ? Color.accentColor : Color.clear, lineWidth: 1))
                            .foregroundStyle(isItalic ? Color.accentColor : Color.primary)
                    }
                    .buttonStyle(.plain)
                    .help("İtalik")
                }
            }

            // Arka Plan Modu (Kapatıcı vs Saydam vs Not)
            VStack(alignment: .leading, spacing: 6) {
                Text("Arka Plan (Kapatıcı)").font(.caption).foregroundStyle(.tertiary)
                HStack(spacing: 8) {
                    ForEach(TextBackgroundMode.allCases, id: \.self) { mode in
                        Button {
                            bgMode = mode
                        } label: {
                            Text(mode.rawValue)
                                .font(.system(size: 11, weight: bgMode == mode ? .semibold : .regular))
                                .foregroundStyle(bgMode == mode ? Color.accentColor : Color.primary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(
                                    RoundedRectangle(cornerRadius: 6)
                                        .fill(bgMode == mode ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.06))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6)
                                        .stroke(bgMode == mode ? Color.accentColor : Color.clear, lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // Önizleme
            HStack {
                Text("Örnek Metin (Preview)")
                    .font(previewFont)
                    .foregroundStyle(selectedColor)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 32)
            .background(bgMode.previewColor, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.1), lineWidth: 0.5))

            // Bilgilendirici İpucu
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "info.circle")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.top, 1)
                Text("PDF içindeki mevcut bir yazıya tıklayarak düzenleyebilir veya boş bir yere tıklayarak yeni yazı kutusu ekleyebilirsiniz.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 2)
        }
        .padding(16)
        .frame(width: 320)
    }

    private var previewFont: Font {
        var font: Font = .system(size: min(selectedSize, 18))
        if isBold { font = font.bold() }
        if isItalic { font = font.italic() }
        return font
    }
}

// MARK: - PDF Arama Çubuğu
struct PDFSearchBar: View {
    @Binding var query: String
    let resultLabel: String
    let hasResults: Bool
    let onSearch: () -> Void
    let onNext: () -> Void
    let onPrevious: () -> Void
    let onClose: () -> Void

    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)

            TextField("Belgede ara…", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($isFocused)
                .onSubmit {
                    if query.isEmpty { return }
                    onSearch()
                    onNext()
                }
                .onChange(of: query) { _ in
                    onSearch()
                }

            if !resultLabel.isEmpty {
                Text(resultLabel)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(hasResults ? Color.accentColor : Color.secondary)
                    .monospacedDigit()
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(Capsule().fill(
                        hasResults ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.07)
                    ))
                    .animation(.easeInOut(duration: 0.15), value: hasResults)
            }

            Divider().frame(height: 16)

            Button(action: onPrevious) {
                Image(systemName: "chevron.up")
                    .font(.system(size: 10, weight: .bold))
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!hasResults)
            .help("Önceki Sonuç (⌘⇧G)")
            .keyboardShortcut("g", modifiers: [.command, .shift])

            Button(action: onNext) {
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .bold))
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!hasResults)
            .help("Sonraki Sonuç (⌘G)")
            .keyboardShortcut("g", modifiers: .command)

            Divider().frame(height: 16)

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .frame(width: 20, height: 20)
                    .background(Circle().fill(Color.primary.opacity(0.07)))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Aramayı Kapat (Esc)")
            .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.primary.opacity(0.1), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                isFocused = true
            }
        }
    }
}

// MARK: - Quick Jump Floating Widget (Sağ Kenar Cevap Anahtarı)
struct QuickJumpRightWidget: View {
    @ObservedObject var viewModel: PDFEditorViewModel
    @State private var dragOffsetY: CGFloat = 0
    @State private var currentYOffset: CGFloat = 0
    @State private var isHovered: Bool = false
    @State private var showPageSheet: Bool = false

    private var pinnedPageNum: Int? {
        viewModel.pinnedPageIndex.map { $0 + 1 }
    }

    private var returnPageNum: Int? {
        viewModel.returnPageIndex.map { $0 + 1 }
    }

    var body: some View {
        HStack(spacing: 0) {
            // Sürükleme Tutamacı
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(Color.primary.opacity(isHovered ? 0.45 : 0.2))
                .frame(width: 14)
                .padding(.leading, 6)
                .help("Yukarı / aşağı sürükleyerek konumu ayarlayın")

            // Ana Buton (Tıklanınca Cevap Anahtarına veya Kaldığı Sayfaya Gider)
            Button {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) {
                    viewModel.toggleQuickJump()
                }
            } label: {
                HStack(spacing: 7) {
                    if let pinned = pinnedPageNum {
                        if viewModel.isOnPinnedPage {
                            // Cevap anahtarındayız -> Kaldığımız soru sayfasına dön
                            Image(systemName: "arrow.uturn.backward.circle.fill")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(Color.accentColor)

                            VStack(alignment: .leading, spacing: 1) {
                                if let ret = returnPageNum {
                                    Text("Sayfa \(ret)'e Dön")
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundStyle(Color.primary)
                                } else {
                                    Text("Kaldığın Sayfaya Dön")
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundStyle(Color.primary)
                                }
                                Text("Cevap Anahtarındasınız")
                                    .font(.system(size: 9.5, weight: .medium))
                                    .foregroundStyle(Color.secondary)
                            }
                        } else {
                            // Soru sayfasındayız -> Cevap anahtarına git
                            Image(systemName: "key.horizontal.fill")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(Color.accentColor)

                            VStack(alignment: .leading, spacing: 1) {
                                HStack(spacing: 4) {
                                    Text("Cevap Anahtarı")
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundStyle(Color.primary)

                                    Text("s. \(pinned)")
                                        .font(.system(size: 10.5, weight: .heavy, design: .rounded))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Capsule().fill(Color.accentColor))
                                }

                                Text("Gitmek için tıkla (⌘J)")
                                    .font(.system(size: 9.5, weight: .regular))
                                    .foregroundStyle(Color.secondary)
                            }

                            Image(systemName: "chevron.right")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(Color.secondary)
                                .padding(.leading, 1)
                        }
                    } else {
                        // Henüz sabitlenmiş bir sayfa yok
                        Image(systemName: "pin.fill")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(Color.accentColor)

                        VStack(alignment: .leading, spacing: 1) {
                            Text("Cevap Anahtarı Sabitle")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(Color.primary)

                            Text("Mevcut: Sayfa \(viewModel.currentPage)")
                                .font(.system(size: 9.5, weight: .regular))
                                .foregroundStyle(Color.secondary)
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 7)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // Seçenekler Menüsü
            Menu {
                menuContent
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Color.secondary)
                    .frame(width: 20, height: 28)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .help("Cevap anahtarı seçenekleri")

            // Kapat (Gizle) Butonu
            Button {
                withAnimation(.easeInOut(duration: 0.22)) {
                    AppSettings.shared.showQuickJumpFloatingWidget = false
                }
                viewModel.showQuickJumpToast("Sağ buton gizlendi. Üst araç çubuğundan tekrar açabilirsiniz.")
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(Color.secondary)
                    .frame(width: 18, height: 18)
                    .background(Circle().fill(Color.primary.opacity(isHovered ? 0.08 : 0.04)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .padding(.trailing, 6)
            .help("Bu butonu gizle (Üst araç çubuğundaki Cevap butonundan tekrar açabilirsiniz)")
        }
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(viewModel.isOnPinnedPage ? Color.accentColor.opacity(0.12) : Color.clear)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(
                    viewModel.isOnPinnedPage
                        ? Color.accentColor.opacity(0.4)
                        : (isHovered ? Color.primary.opacity(0.22) : Color.primary.opacity(0.12)),
                    lineWidth: 1
                )
        )
        .shadow(
            color: Color.black.opacity(isHovered ? 0.22 : 0.12),
            radius: isHovered ? 10 : 6,
            x: 0,
            y: 3
        )
        .scaleEffect(isHovered ? 1.02 : 1.0)
        .animation(.spring(response: 0.25, dampingFraction: 0.75), value: isHovered)
        .onHover { inside in
            isHovered = inside
            if inside {
                NSCursor.pointingHand.push()
            } else {
                NSCursor.pop()
            }
        }
        .offset(y: currentYOffset + dragOffsetY)
        .gesture(
            DragGesture()
                .onChanged { value in
                    dragOffsetY = value.translation.height
                }
                .onEnded { value in
                    currentYOffset += value.translation.height
                    currentYOffset = max(-300, min(currentYOffset, 300))
                    dragOffsetY = 0
                }
        )
        .contextMenu {
            menuContent
        }
        .sheet(isPresented: $showPageSheet) {
            QuickJumpSetPageSheet(viewModel: viewModel, isPresented: $showPageSheet)
        }
    }

    @ViewBuilder
    private var menuContent: some View {
        Button {
            viewModel.pinPage(viewModel.currentPage - 1)
        } label: {
            Label("Mevcut Sayfayı (\(viewModel.currentPage)) Sabitle", systemImage: "pin.fill")
        }

        Button {
            showPageSheet = true
        } label: {
            Label("Sayfa Numarası Girerek Sabitle…", systemImage: "number")
        }

        if viewModel.pinnedPageIndex != nil {
            Divider()

            Button(role: .destructive) {
                viewModel.clearPinnedPage()
            } label: {
                Label("Sabitlemeyi Kaldır", systemImage: "trash")
            }
        }

        if currentYOffset != 0 {
            Divider()
            Button {
                withAnimation(.spring()) {
                    currentYOffset = 0
                }
            } label: {
                Label("Buton Konumunu Sıfırla", systemImage: "arrow.counterclockwise")
            }
        }

        Divider()

        Button {
            withAnimation(.easeInOut(duration: 0.22)) {
                AppSettings.shared.showQuickJumpFloatingWidget = false
            }
            viewModel.showQuickJumpToast("Sağ buton gizlendi. Üst araç çubuğundan tekrar açabilirsiniz.")
        } label: {
            Label("Sağ Yüzen Butonu Gizle", systemImage: "eye.slash")
        }
    }
}

// MARK: - Toolbar Quick Jump Button
struct QuickJumpToolbarButton: View {
    @ObservedObject var viewModel: PDFEditorViewModel
    @State private var showPageSheet: Bool = false

    @State private var isPressing: Bool = false
    @State private var isHovered: Bool = false
    @State private var holdProgress: CGFloat = 0.0
    @State private var didTriggerLongPress: Bool = false
    @State private var holdTask: Task<Void, Never>?
    @State private var pressStartTime: Date?
    @State private var isCancelledByDrag: Bool = false

    var body: some View {
        ZStack(alignment: .bottom) {
            buttonContent
            progressBar
        }
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(backgroundColor)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(borderColor, lineWidth: 1)
        )
        .foregroundStyle(foregroundColor)
        .contentShape(Rectangle())
        .onHover { inside in
            isHovered = inside
            if inside {
                NSCursor.pointingHand.push()
            } else {
                NSCursor.pop()
            }
        }
        .gesture(dragGesture)
        .background(
            Button("") {
                viewModel.toggleQuickJump()
            }
            .keyboardShortcut("j", modifiers: .command)
            .opacity(0.001)
            .frame(width: 1, height: 1)
        )
        .help(tooltipText)
        .contextMenu {
            contextMenuItems
        }
        .sheet(isPresented: $showPageSheet) {
            QuickJumpSetPageSheet(viewModel: viewModel, isPresented: $showPageSheet)
        }
    }

    private var backgroundColor: Color {
        if didTriggerLongPress {
            return Color.green.opacity(0.18)
        }
        if viewModel.isOnPinnedPage {
            return Color.accentColor.opacity(0.16)
        }
        if isPressing {
            return Color.accentColor.opacity(0.10 + 0.12 * holdProgress)
        }
        return isHovered ? Color.primary.opacity(0.06) : Color.clear
    }

    private var borderColor: Color {
        if didTriggerLongPress {
            return Color.green.opacity(0.6)
        }
        if viewModel.isOnPinnedPage {
            return Color.accentColor.opacity(0.5)
        }
        if isPressing {
            return Color.accentColor.opacity(0.4)
        }
        return Color.clear
    }

    private var foregroundColor: Color {
        if didTriggerLongPress {
            return .green
        }
        return viewModel.isOnPinnedPage ? Color.accentColor : Color.primary
    }

    @ViewBuilder
    private var buttonContent: some View {
        HStack(spacing: 4) {
            if didTriggerLongPress {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(.green)
                Text("Sabitlendi!")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(.green)
                    .lineLimit(1)
                    .fixedSize()
            } else if holdProgress > 0.05 {
                ZStack {
                    Circle()
                        .stroke(Color.primary.opacity(0.18), lineWidth: 2)
                        .frame(width: 10, height: 10)
                    Circle()
                        .trim(from: 0, to: holdProgress)
                        .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .frame(width: 10, height: 10)
                        .rotationEffect(.degrees(-90))
                }

                Text("Sabitleniyor…")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.accentColor)
                    .lineLimit(1)
                    .fixedSize()
            } else if let pinned = viewModel.pinnedPageIndex {
                if viewModel.isOnPinnedPage {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color.accentColor)

                    if let ret = viewModel.returnPageIndex {
                        Text("s. \(ret + 1)'e Dön")
                            .font(.system(size: 10.5, weight: .medium, design: .rounded))
                            .lineLimit(1)
                            .fixedSize()
                    } else {
                        Text("Geri Dön")
                            .font(.system(size: 10.5, weight: .medium))
                            .lineLimit(1)
                            .fixedSize()
                    }
                } else {
                    Image(systemName: "key.horizontal.fill")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color.accentColor)

                    Text("Cevap (s. \(pinned + 1))")
                        .font(.system(size: 10.5, weight: .medium, design: .rounded))
                        .lineLimit(1)
                        .fixedSize()
                }
            } else {
                Image(systemName: "pin")
                    .font(.system(size: 10.5, weight: .medium))
                Text("Cevap Sabitle")
                    .font(.system(size: 10.5, weight: .medium))
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .padding(.horizontal, 5)
        .frame(minWidth: 26, minHeight: 26)
    }

    @ViewBuilder
    private var progressBar: some View {
        if holdProgress > 0 {
            GeometryReader { geo in
                VStack {
                    Spacer()
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(Color.primary.opacity(0.12))
                            .frame(height: 2.5)

                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(didTriggerLongPress ? Color.green : Color.accentColor)
                            .frame(width: geo.size.width * holdProgress, height: 2.5)
                    }
                }
            }
            .allowsHitTesting(false)
        }
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if !isPressing {
                    isPressing = true
                    didTriggerLongPress = false
                    isCancelledByDrag = false
                    pressStartTime = Date()
                    startHoldTimer()
                } else if !isCancelledByDrag {
                    if abs(value.translation.width) > 28 || abs(value.translation.height) > 28 {
                        isCancelledByDrag = true
                        cancelHoldTimer()
                        withAnimation(.easeOut(duration: 0.15)) {
                            holdProgress = 0.0
                            isPressing = false
                        }
                    }
                }
            }
            .onEnded { value in
                cancelHoldTimer()
                let wasTriggered = didTriggerLongPress
                let wasCancelled = isCancelledByDrag

                withAnimation(.easeOut(duration: 0.15)) {
                    isPressing = false
                    if !wasTriggered {
                        holdProgress = 0.0
                    }
                }

                if !wasTriggered && !wasCancelled {
                    viewModel.toggleQuickJump()
                }
            }
    }

    @ViewBuilder
    private var contextMenuItems: some View {
        Button {
            viewModel.pinPage(viewModel.currentPage - 1)
        } label: {
            Label("Mevcut Sayfayı (\(viewModel.currentPage)) Sabitle", systemImage: "pin.fill")
        }

        Button {
            showPageSheet = true
        } label: {
            Label("Sayfa Numarası Girerek Sabitle…", systemImage: "number")
        }

        if viewModel.pinnedPageIndex != nil {
            Divider()
            Button(role: .destructive) {
                viewModel.clearPinnedPage()
            } label: {
                Label("Sabitlemeyi Kaldır", systemImage: "trash")
            }
        }

        Divider()

        Button {
            withAnimation(.easeInOut(duration: 0.22)) {
                AppSettings.shared.showQuickJumpFloatingWidget.toggle()
            }
        } label: {
            Label(
                AppSettings.shared.showQuickJumpFloatingWidget ? "Sağ Yüzen Butonu Gizle" : "Sağ Yüzen Butonu Göster",
                systemImage: AppSettings.shared.showQuickJumpFloatingWidget ? "eye.slash" : "eye"
            )
        }
    }

    private func startHoldTimer() {
        holdTask?.cancel()
        holdTask = Task { @MainActor in
            let start = Date()
            let duration: Double = 2.0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 16_000_000)
                guard !Task.isCancelled else { break }
                let elapsed = Date().timeIntervalSince(start)
                let progress = min(CGFloat(elapsed / duration), 1.0)
                self.holdProgress = progress
                if elapsed >= duration {
                    self.didTriggerLongPress = true
                    self.isPressing = false
                    NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.7)) {
                        self.viewModel.pinPage(self.viewModel.currentPage - 1)
                    }
                    self.viewModel.showQuickJumpToast("📌 Sayfa \(self.viewModel.currentPage) yeni Cevap Anahtarı olarak kaydedildi!")

                    try? await Task.sleep(nanoseconds: 600_000_000)
                    withAnimation(.easeOut(duration: 0.25)) {
                        self.holdProgress = 0.0
                        self.didTriggerLongPress = false
                    }
                    break
                }
            }
        }
    }

    private func cancelHoldTimer() {
        holdTask?.cancel()
        holdTask = nil
    }

    private var tooltipText: String {
        let holdHint = " • 2 sn basılı tutarak bu sayfayı yeni cevap anahtarı yapın"
        if let pinned = viewModel.pinnedPageIndex {
            if viewModel.isOnPinnedPage {
                if let ret = viewModel.returnPageIndex {
                    return "Kaldığın sayfaya dön (Sayfa \(ret + 1)) (⌘J)\(holdHint)"
                } else {
                    return "Kaldığın sayfaya dön (⌘J)\(holdHint)"
                }
            } else {
                return "Cevap anahtarına git (Sayfa \(pinned + 1)) (⌘J)\(holdHint)"
            }
        } else {
            return "Mevcut sayfayı (Sayfa \(viewModel.currentPage)) cevap anahtarı olarak sabitle (⌘J)\(holdHint)"
        }
    }
}

// MARK: - Quick Jump Sayfa Numarası Belirleme Penceresi
struct QuickJumpSetPageSheet: View {
    @ObservedObject var viewModel: PDFEditorViewModel
    @Binding var isPresented: Bool

    @State private var pageInput: String = ""
    @State private var jumpImmediately: Bool = false
    @State private var errorMessage: String? = nil

    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "key.horizontal.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(Color.accentColor)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Cevap Anahtarı Sayfası Belirle")
                        .font(.headline)
                    Text("Toplam \(viewModel.pageCount) sayfa mevcut (1 - \(viewModel.pageCount))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Hedef Sayfa:")
                        .font(.subheadline)
                    TextField("Örn: \(viewModel.pageCount)", text: $pageInput)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 90)
                }

                if let err = errorMessage {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                Toggle("Kaydettikten sonra hemen bu sayfaya git", isOn: $jumpImmediately)
                    .font(.subheadline)
                    .padding(.top, 4)
            }

            HStack {
                Button("İptal") {
                    isPresented = false
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button("Kaydet ve Sabitle") {
                    savePage()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 340)
        .onAppear {
            if let pinned = viewModel.pinnedPageIndex {
                pageInput = "\(pinned + 1)"
            } else {
                pageInput = "\(viewModel.currentPage)"
            }
        }
    }

    private func savePage() {
        guard let num = Int(pageInput.trimmingCharacters(in: .whitespaces)),
              num >= 1 && num <= viewModel.pageCount else {
            errorMessage = "Lütfen 1 ile \(viewModel.pageCount) arasında geçerli bir sayfa girin."
            return
        }

        viewModel.pinPage(num - 1)
        if jumpImmediately {
            viewModel.goToPage(num - 1)
        }
        isPresented = false
    }
}

// MARK: - Silinen Sayfalar Kasası Penceresi
struct DeletedPageVaultSheet: View {
    @ObservedObject var viewModel: PDFEditorViewModel
    @Binding var isPresented: Bool

    private static let byteFormatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.allowedUnits = [.useMB, .useKB]
        f.countStyle = .file
        return f
    }()

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "tr_TR")
        f.dateStyle = .short
        f.timeStyle = .short
        return f
    }()

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "tray.and.arrow.up.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(Color.accentColor)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Silinen Sayfalar Kasası")
                        .font(.headline)
                    Text("Yalnızca silinen sayfalar tek sayfa olarak saklanır; disk alanını şişirmez.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button("Kapat") {
                    isPresented = false
                }
                .keyboardShortcut(.cancelAction)
            }
            .padding(16)

            Divider()

            if viewModel.deletedVaultEntries.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "checkmark.shield.fill")
                        .font(.system(size: 28))
                        .foregroundStyle(.secondary.opacity(0.6))
                    Text("Bu belge için kasada silinmiş sayfa bulunmuyor")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 180)
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(viewModel.deletedVaultEntries) { entry in
                            DeletedPageVaultRow(
                                entry: entry,
                                sizeText: Self.byteFormatter.string(fromByteCount: entry.fileSize),
                                dateText: Self.dateFormatter.string(from: entry.deletedAt),
                                onRestore: {
                                    viewModel.restorePageFromVault(entry)
                                    if viewModel.deletedVaultEntries.isEmpty {
                                        isPresented = false
                                    }
                                },
                                onDelete: {
                                    viewModel.permanentlyDeleteFromVault(entry)
                                }
                            )
                        }
                    }
                    .padding(16)
                }
                .frame(maxHeight: 360)
            }
        }
        .frame(width: 460)
    }
}

private struct DeletedPageVaultRow: View {
    let entry: DeletedPageVaultEntry
    let sizeText: String
    let dateText: String
    let onRestore: () -> Void
    let onDelete: () -> Void

    @State private var thumbnail: NSImage? = nil

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.primary.opacity(0.05))
                    .frame(width: 46, height: 62)

                if let thumb = thumbnail {
                    Image(nsImage: thumb)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 44, height: 60)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                } else {
                    Image(systemName: "doc.richtext")
                        .font(.system(size: 16))
                        .foregroundStyle(.secondary)
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(Color.primary.opacity(0.1), lineWidth: 1)
            )

            VStack(alignment: .leading, spacing: 3) {
                Text("Eski Sayfa \(entry.originalPageIndex + 1)")
                    .font(.system(size: 13, weight: .semibold))
                Text("\(dateText) • \(sizeText)")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button("Geri Yükle") {
                onRestore()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)

            Button(role: .destructive) {
                onDelete()
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 11))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Kasadan kalıcı olarak sil")
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color(NSColor.controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .onAppear {
            loadThumbnailAsync()
        }
        .onChange(of: entry.id) { _ in
            thumbnail = nil
            loadThumbnailAsync()
        }
    }

    private func loadThumbnailAsync() {
        let entryID = entry.id
        DispatchQueue.global(qos: .utility).async {
            let img = DeletedPageVault.shared.loadThumbnail(entryID: entryID, size: CGSize(width: 96, height: 128))
            DispatchQueue.main.async {
                if self.entry.id == entryID {
                    self.thumbnail = img
                }
            }
        }
    }
}
