import SwiftUI
import PDFKit
import AppKit
import UniformTypeIdentifiers

// MARK: - Recent File Metadata & Icon Cache
@MainActor
enum RecentFileMetadataCache {
    private static var iconCache: [String: NSImage] = [:]
    private static var subtitleCache: [String: String] = [:]
    private static let byteFormatter: ByteCountFormatter = {
        let bcf = ByteCountFormatter()
        bcf.allowedUnits = [.useMB, .useKB]
        bcf.countStyle = .file
        return bcf
    }()

    static func icon(for path: String) -> NSImage {
        if let img = iconCache[path] { return img }
        let img = NSWorkspace.shared.icon(forFile: path)
        iconCache[path] = img
        return img
    }

    static func subtitle(for url: URL) -> String {
        let path = url.path
        if let text = subtitleCache[path] { return text }
        let text: String
        if AppSettings.shared.resumeLastPageEnabled,
           let page = AppSettings.shared.lastPage(for: url),
           page > 0 {
            text = "Sayfa \(page + 1)"
        } else if let attrs = try? FileManager.default.attributesOfItem(atPath: path),
                  let size = attrs[.size] as? Int64 {
            text = byteFormatter.string(fromByteCount: size)
        } else {
            text = "PDF"
        }
        subtitleCache[path] = text
        return text
    }

    static func invalidate(for path: String) {
        iconCache.removeValue(forKey: path)
        subtitleCache.removeValue(forKey: path)
    }

    static func clear() {
        iconCache.removeAll()
        subtitleCache.removeAll()
    }
}

// MARK: - App State (shared singleton)
@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()
    
    @Published var currentURL: URL?
    @Published var recentURLs: [URL] = []
    @Published var favoriteURLs: [URL] = []
    @Published var showSettings: Bool = false
    @Published var selectedSettingsTab: SettingsTab = .reading
    @Published var showRenameCurrentDocument: Bool = false

    func openSettings(tab: SettingsTab = .reading) {
        self.selectedSettingsTab = tab
        self.showSettings = true
    }

    var saveCurrentHandler: (() -> Void)?
    var saveCurrentSyncHandler: (() -> Void)?
    var flattenAndSaveHandler: (() -> Void)?
    var printCurrentHandler: ((ClosedRange<Int>?) -> Void)?
    var printCurrentPageHandler: (() -> Void)?
    var toggleQuickJumpHandler: (() -> Void)?

    func saveCurrentDocument() {
        if let sync = saveCurrentSyncHandler {
            sync()
        } else {
            saveCurrentHandler?()
        }
    }

    func flattenAndSaveCurrentDocument() {
        flattenAndSaveHandler?()
    }

    func printCurrentDocument(pageRange: ClosedRange<Int>? = nil) {
        printCurrentHandler?(pageRange)
    }

    func printCurrentPage() {
        printCurrentPageHandler?()
    }

    func toggleQuickJump() {
        toggleQuickJumpHandler?()
    }
    
    private let maxRecentCount = 30
    private let recentPathsKey = "PDFReader_RecentPaths"
    private let recentBookmarksKey = "PDFReader_RecentBookmarks"

    private let maxFavoriteCount = 50
    private let favoritePathsKey = "PDFReader_FavoritePaths"
    private let favoriteBookmarksKey = "PDFReader_FavoriteBookmarks"
    
    // Arka plan kayıt görevleri takibi
    private var activeSaveTasks: [URL: Task<Bool, Never>] = [:]
    private var memoryPressureSource: DispatchSourceMemoryPressure?
    
    private init() {
        _ = AppSettings.shared
        loadRecentFiles()
        loadFavoriteFiles()
        setupMemoryPressureHandler()
    }
    
    private func setupMemoryPressureHandler() {
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler {
            PDFThumbnailCache.shared.clear()
            RecentFileMetadataCache.clear()
        }
        source.resume()
        self.memoryPressureSource = source
    }
    
    func loadRecentFiles() {
        var loaded: [URL] = []
        
        // 1. Önce doğrudan hızlı dosya yollarından yükleme (disk ve güvenlik IPC beklemesi olmadan anında)
        if let paths = UserDefaults.standard.stringArray(forKey: recentPathsKey) {
            for path in paths {
                let url = URL(fileURLWithPath: path).standardizedFileURL
                if FileManager.default.fileExists(atPath: url.path) && !loaded.contains(where: { $0.path == url.path }) {
                    loaded.append(url)
                }
            }
        }
        
        // 2. Yollar boşsa güvenlikli bookmark verilerinden yükleme
        if loaded.isEmpty, let bookmarkList = UserDefaults.standard.array(forKey: recentBookmarksKey) as? [Data] {
            for data in bookmarkList {
                var isStale = false
                if let url = try? URL(resolvingBookmarkData: data, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &isStale) {
                    let clean = url.standardizedFileURL
                    if FileManager.default.fileExists(atPath: clean.path) && !loaded.contains(where: { $0.path == clean.path }) {
                        loaded.append(clean)
                    }
                }
            }
        }
        
        // 3. Sistem son belgelerinden yedek kontrol
        if loaded.isEmpty {
            for docURL in NSDocumentController.shared.recentDocumentURLs {
                let clean = docURL.standardizedFileURL
                if clean.pathExtension.lowercased() == "pdf" &&
                   FileManager.default.fileExists(atPath: clean.path) &&
                   !loaded.contains(where: { $0.path == clean.path }) {
                    loaded.append(clean)
                }
            }
        }
        
        self.recentURLs = Array(loaded.prefix(maxRecentCount))
    }
    
    func saveRecentFiles() {
        let urlsToSave = Array(recentURLs.prefix(maxRecentCount))
        let paths = urlsToSave.map { $0.path }
        UserDefaults.standard.set(paths, forKey: recentPathsKey)
        
        let bKey = recentBookmarksKey
        Task.detached(priority: .background) {
            var bookmarks: [Data] = []
            for url in urlsToSave {
                if let data = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) {
                    bookmarks.append(data)
                }
            }
            UserDefaults.standard.set(bookmarks, forKey: bKey)
        }
    }
    
    func addRecentURL(_ url: URL) {
        let clean = url.standardizedFileURL
        guard FileManager.default.fileExists(atPath: clean.path) else { return }
        
        recentURLs.removeAll { $0.path == clean.path }
        recentURLs.insert(clean, at: 0)
        if recentURLs.count > maxRecentCount {
            recentURLs = Array(recentURLs.prefix(maxRecentCount))
        }
        saveRecentFiles()
        NSDocumentController.shared.noteNewRecentDocumentURL(clean)
    }
    
    func removeRecentURL(_ url: URL) {
        let clean = url.standardizedFileURL
        RecentFileMetadataCache.invalidate(for: clean.path)
        recentURLs.removeAll { $0.path == clean.path }
        saveRecentFiles()
        AppSettings.shared.removeRecentFile(path: clean.path)
    }
    
    func clearRecentFiles() {
        RecentFileMetadataCache.clear()
        recentURLs.removeAll()
        saveRecentFiles()
        AppSettings.shared.clearRecentFiles()
        NSDocumentController.shared.clearRecentDocuments(nil)
    }

    // MARK: - Favori Dosyalar Yönetimi
    func loadFavoriteFiles() {
        var loaded: [URL] = []

        if let paths = UserDefaults.standard.stringArray(forKey: favoritePathsKey) {
            for path in paths {
                let url = URL(fileURLWithPath: path).standardizedFileURL
                if FileManager.default.fileExists(atPath: url.path) && !loaded.contains(where: { $0.path == url.path }) {
                    loaded.append(url)
                }
            }
        }

        if loaded.isEmpty, let bookmarkList = UserDefaults.standard.array(forKey: favoriteBookmarksKey) as? [Data] {
            for data in bookmarkList {
                var isStale = false
                if let url = try? URL(resolvingBookmarkData: data, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &isStale) {
                    let clean = url.standardizedFileURL
                    if FileManager.default.fileExists(atPath: clean.path) && !loaded.contains(where: { $0.path == clean.path }) {
                        loaded.append(clean)
                    }
                }
            }
        }

        self.favoriteURLs = Array(loaded.prefix(maxFavoriteCount))
    }

    func saveFavoriteFiles() {
        let urlsToSave = Array(favoriteURLs.prefix(maxFavoriteCount))
        let paths = urlsToSave.map { $0.path }
        UserDefaults.standard.set(paths, forKey: favoritePathsKey)

        let bKey = favoriteBookmarksKey
        Task.detached(priority: .background) {
            var bookmarks: [Data] = []
            for url in urlsToSave {
                if let data = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) {
                    bookmarks.append(data)
                }
            }
            UserDefaults.standard.set(bookmarks, forKey: bKey)
        }
    }

    func isFavorite(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        return favoriteURLs.contains { $0.path == path }
    }

    func addFavoriteURL(_ url: URL) {
        let clean = url.standardizedFileURL
        guard FileManager.default.fileExists(atPath: clean.path),
              clean.pathExtension.lowercased() == "pdf" else { return }
        guard !favoriteURLs.contains(where: { $0.path == clean.path }) else { return }

        if favoriteURLs.count >= maxFavoriteCount {
            favoriteURLs = Array(favoriteURLs.prefix(maxFavoriteCount - 1))
        }
        favoriteURLs.append(clean)
        saveFavoriteFiles()
    }

    func removeFavoriteURL(_ url: URL) {
        let path = url.standardizedFileURL.path
        favoriteURLs.removeAll { $0.path == path }
        saveFavoriteFiles()
    }

    func toggleFavoriteURL(_ url: URL) {
        if isFavorite(url) {
            removeFavoriteURL(url)
        } else {
            addFavoriteURL(url)
        }
    }

    func moveFavorite(fromIndex: Int, toIndex: Int) {
        guard fromIndex != toIndex,
              favoriteURLs.indices.contains(fromIndex),
              favoriteURLs.indices.contains(toIndex) else { return }
        favoriteURLs.move(
            fromOffsets: IndexSet(integer: fromIndex),
            toOffset: toIndex > fromIndex ? toIndex + 1 : toIndex
        )
        saveFavoriteFiles()
    }

    func clearFavoriteFiles() {
        favoriteURLs.removeAll()
        saveFavoriteFiles()
    }

    func openFavoriteFilePicker() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.title = "Favorilere PDF Ekle"
        panel.prompt = "Favorilere Ekle"

        if panel.runModal() == .OK {
            for url in panel.urls {
                addFavoriteURL(url)
            }
        }
    }

    func renameFile(at url: URL, to newName: String) throws -> URL {
        let cleanOld = url.standardizedFileURL
        guard FileManager.default.fileExists(atPath: cleanOld.path) else {
            throw NSError(
                domain: "ExamPDF",
                code: 404,
                userInfo: [NSLocalizedDescriptionKey: "Orijinal dosya bulunamadı: \(cleanOld.lastPathComponent)"]
            )
        }
        
        var trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            throw NSError(
                domain: "ExamPDF",
                code: 400,
                userInfo: [NSLocalizedDescriptionKey: "Dosya adı boş olamaz."]
            )
        }
        
        if !trimmed.lowercased().hasSuffix(".pdf") {
            trimmed += ".pdf"
        }
        
        let parentDir = cleanOld.deletingLastPathComponent()
        let cleanNew = parentDir.appendingPathComponent(trimmed).standardizedFileURL
        
        if cleanNew.path == cleanOld.path {
            return cleanOld
        }
        
        if FileManager.default.fileExists(atPath: cleanNew.path) {
            throw NSError(
                domain: "ExamPDF",
                code: 409,
                userInfo: [NSLocalizedDescriptionKey: "'\(trimmed)' adında bir dosya bu klasörde zaten mevcut."]
            )
        }
        
        if currentURL?.path == cleanOld.path {
            saveCurrentDocument()
        }
        
        try FileManager.default.moveItem(at: cleanOld, to: cleanNew)
        WALManager.shared.migrateJournal(from: cleanOld, to: cleanNew)
        DeletedPageVault.shared.migrateEntries(from: cleanOld, to: cleanNew)
        renameRecentURL(from: cleanOld, to: cleanNew)
        return cleanNew
    }

    func renameRecentURL(from oldURL: URL, to newURL: URL) {
        let cleanOld = oldURL.standardizedFileURL
        let cleanNew = newURL.standardizedFileURL
        
        if let idx = recentURLs.firstIndex(where: { $0.path == cleanOld.path }) {
            recentURLs[idx] = cleanNew
        } else {
            recentURLs.removeAll { $0.path == cleanNew.path }
            recentURLs.insert(cleanNew, at: 0)
        }

        if let favIdx = favoriteURLs.firstIndex(where: { $0.path == cleanOld.path }) {
            favoriteURLs[favIdx] = cleanNew
            saveFavoriteFiles()
        }
        RecentFileMetadataCache.invalidate(for: cleanOld.path)
        RecentFileMetadataCache.invalidate(for: cleanNew.path)
        
        if currentURL?.path == cleanOld.path {
            currentURL = cleanNew
        }
        
        saveRecentFiles()
        AppSettings.shared.renameRecentFile(from: cleanOld, to: cleanNew)
        NSDocumentController.shared.noteNewRecentDocumentURL(cleanNew)
    }
    
    func openFilePicker() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.title = "PDF Seç"
        
        if panel.runModal() == .OK, let url = panel.url {
            openURL(url)
        }
    }
    
    func openURL(_ url: URL) {
        let clean = url.standardizedFileURL
        guard FileManager.default.fileExists(atPath: clean.path) else {
            removeRecentURL(clean)
            removeFavoriteURL(clean)
            return
        }

        showSettings = false

        // Eğer bu dosya için devam eden bir arka plan kaydı varsa, tamamlanmasını bekle
        if let pendingSave = activeSaveTasks[clean] {
            Task {
                _ = await pendingSave.value
                await MainActor.run {
                    self.showSettings = false
                    self.currentURL = clean
                    self.addRecentURL(clean)
                    self.updateWindowTitle(for: clean)
                }
            }
            return
        }

        currentURL = clean
        addRecentURL(clean)
        updateWindowTitle(for: clean)
    }
    
    func closeDocument() {
        currentURL = nil
        PDFThumbnailCache.shared.clear()
        updateWindowTitle(for: nil)
    }

    private func updateWindowTitle(for url: URL?) {
        DispatchQueue.main.async {
            if let window = NSApp.windows.first(where: { $0.canBecomeKey }) ?? NSApp.windows.first {
                window.representedURL = url
                window.title = url?.lastPathComponent ?? "ExamPDF"
            }
        }
    }

    /// UI'ı bloke etmeden arka planda güvenle atomik PDF kaydı yapar
    func saveDocumentInBackground(doc: PDFDocument, url: URL, walSnapshotSeq: Int64 = 0, pageCount: Int? = nil) {
        let clean = url.standardizedFileURL
        let expectedPages = pageCount ?? doc.pageCount
        let task = Task {
            let ok = await SafePDFWriter.shared.write(document: doc, to: clean)
            if ok {
                let sig = FileSignature.capture(url: clean, pageCount: expectedPages)
                WALManager.shared.checkpoint(for: clean, upToSeq: walSnapshotSeq, newFileSignature: sig)
                if !WALManager.shared.hasPendingEntries(for: clean) {
                    DeletedPageVault.shared.purgePendingUndoCleanup(for: clean)
                }
            }
            return ok
        }
        activeSaveTasks[clean] = task
        Task {
            _ = await task.value
            await MainActor.run {
                if self.activeSaveTasks[clean] == task {
                    self.activeSaveTasks.removeValue(forKey: clean)
                }
            }
        }
    }

    /// Uygulama kapanırken arkadaki kayıtların diske tam yazılmasını bekler
    func waitForPendingSaves(timeout: TimeInterval = 5.0) {
        SafePDFWriter.shared.waitForPendingWrites(timeout: timeout)
        WALManager.shared.waitForPendingWrites()
        DeletedPageVault.shared.waitForPendingOperations()
    }
}

// MARK: - RootView
struct RootView: View {
    @ObservedObject private var appState = AppState.shared

    var body: some View {
        Group {
            if let url = appState.currentURL {
                ContentView(fileURL: url)
                    .id(url) // Dosya değiştiğinde yeniden oluştur
            } else {
                WelcomeView()
            }
        }
        .frame(minWidth: 760, minHeight: 750)
        .navigationTitle(appState.currentURL?.lastPathComponent ?? "ExamPDF")
        .sheet(isPresented: $appState.showSettings) {
            SettingsView()
        }
        .sheet(isPresented: $appState.showRenameCurrentDocument) {
            if let url = appState.currentURL {
                RenameFileSheet(url: url) { _ in
                    appState.showRenameCurrentDocument = false
                }
            }
        }
    }
}

// MARK: - Welcome / Drop Zone View
struct WelcomeView: View {
    @ObservedObject private var appState = AppState.shared
    @State private var isDraggingOver = false

    var body: some View {
        ZStack {
            Color(NSColor.windowBackgroundColor)

            VStack(spacing: 0) {
                // Üst Sağ: Ayarlar Butonu
                HStack {
                    Spacer()
                    Button {
                        AppState.shared.showSettings = true
                    } label: {
                        Label("Ayarlar", systemImage: "gearshape")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Ayarlar (⌘,)")
                }
                .padding(.horizontal, 24)
                .padding(.top, 14)

                Spacer(minLength: 8)

                // Orta Başlık ve Aç Butonu
                VStack(spacing: 12) {
                    Image(nsImage: NSApplication.shared.applicationIconImage)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 72, height: 72)
                        .shadow(color: .black.opacity(0.12), radius: 8, y: 4)
                    
                    VStack(spacing: 4) {
                        Text("ExamPDF")
                            .font(.system(size: 24, weight: .semibold, design: .rounded))
                            .foregroundStyle(.primary)
                        
                        Text("Bir PDF dosyası sürükleyip bırakın ya da bilgisayarınızdan seçin")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                    }
                    
                    Button {
                        AppState.shared.openFilePicker()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "folder.badge.plus")
                                .font(.system(size: 14, weight: .semibold))
                            Text("PDF Aç…")
                                .font(.system(size: 13, weight: .medium))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .keyboardShortcut("o", modifiers: .command)
                }
                .padding(.horizontal, 40)
                
                Spacer(minLength: 14)
                
                // Alt Bölümler: Favoriler ve Son Kullanılan Dosyalar
                VStack(spacing: 14) {
                    WelcomeFavoritesSection(favoriteURLs: appState.favoriteURLs)
                    WelcomeRecentFilesSection(recentURLs: appState.recentURLs)
                }
                .padding(.horizontal, 32)
                .padding(.bottom, 20)
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(isDraggingOver ? Color.accentColor : Color.clear, lineWidth: 2)
                .padding(8)
        )
        .onDrop(of: [.pdf, .fileURL], isTargeted: $isDraggingOver) { providers in
            handleDroppedFileURLs(from: providers) { url in
                AppState.shared.openURL(url)
            }
        }
    }
}

// MARK: - IdentifiableURL
struct IdentifiableURL: Identifiable {
    var id: String { url.path }
    let url: URL
}

// MARK: - Welcome Helpers
private func welcomeCardWidth(
    availableWidth: CGFloat,
    itemCount: Int,
    fitCount: Int,
    minCardWidth: CGFloat,
    spacing: CGFloat
) -> CGFloat {
    let canScroll = itemCount > fitCount
    if canScroll {
        let raw = (availableWidth - CGFloat(fitCount - 1) * spacing) / CGFloat(fitCount)
        return max(minCardWidth, raw)
    }
    guard itemCount > 0 else { return minCardWidth }
    if itemCount == 1 {
        return min(220, availableWidth)
    } else if itemCount == 2 {
        return min(260, (availableWidth - spacing) / 2)
    } else {
        let raw = (availableWidth - CGFloat(itemCount - 1) * spacing) / CGFloat(itemCount)
        return max(minCardWidth, raw)
    }
}

private func handleDroppedFileURLs(
    from providers: [NSItemProvider],
    onURL: @escaping @MainActor (URL) -> Void
) -> Bool {
    var handled = false
    for provider in providers {
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            handled = true
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                var resolvedURL: URL?
                if let data = item as? Data {
                    resolvedURL = URL(dataRepresentation: data, relativeTo: nil)
                } else if let url = item as? URL {
                    resolvedURL = url
                } else if let nsurl = item as? NSURL {
                    resolvedURL = nsurl as URL
                }
                guard let finalURL = resolvedURL else { return }
                DispatchQueue.main.async {
                    onURL(finalURL)
                }
            }
        }
    }
    return handled
}

private struct WelcomeScrollChevrons: View {
    let currentIndex: Int
    let maxStart: Int
    let onPrevious: () -> Void
    let onNext: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Button(action: onPrevious) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 10, weight: .bold))
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(currentIndex > 0 ? Color.primary : Color.secondary.opacity(0.35))
            .disabled(currentIndex <= 0)
            .help("Önceki Dosyalar")

            Button(action: onNext) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(currentIndex < maxStart ? Color.primary : Color.secondary.opacity(0.35))
            .disabled(currentIndex >= maxStart)
            .help("Sonraki Dosyalar")
        }
        .padding(.horizontal, 4)
    }
}

private struct WelcomeFileCardBody: View {
    let url: URL

    private var fileIcon: NSImage {
        RecentFileMetadataCache.icon(for: url.path)
    }

    private var subtitle: String {
        RecentFileMetadataCache.subtitle(for: url)
    }

    var body: some View {
        Button {
            AppState.shared.openURL(url)
        } label: {
            VStack(spacing: 5) {
                Image(nsImage: fileIcon)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 38, height: 38)
                    .shadow(color: .black.opacity(0.12), radius: 2.5, y: 1.5)

                Text(url.lastPathComponent)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)

                Text(subtitle)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Welcome Favorites Section
struct WelcomeFavoritesSection: View {
    let favoriteURLs: [URL]

    @State private var draggedFavoriteURL: URL? = nil
    @State private var isExternalDropTargeted: Bool = false
    @State private var fileToRename: URL? = nil
    @State private var scrollTargetID: String? = nil

    private let minCardWidth: CGFloat = 104
    private let spacing: CGFloat = 12

    private var currentIndex: Int {
        guard let id = scrollTargetID, let idx = favoriteURLs.firstIndex(where: { $0.path == id }) else {
            return 0
        }
        return idx
    }

    private func scrollPrevious() {
        let prev = max(0, currentIndex - 1)
        if prev < favoriteURLs.count {
            scrollTargetID = favoriteURLs[prev].path
        }
    }

    private func scrollNext(maxStart: Int) {
        let next = min(maxStart, currentIndex + 1)
        if next < favoriteURLs.count {
            scrollTargetID = favoriteURLs[next].path
        }
    }

    var body: some View {
        GeometryReader { geometry in
            let availableWidth = max(200, geometry.size.width - 32)
            let fitCount = max(1, Int((availableWidth + spacing) / (minCardWidth + spacing)))

            VStack(alignment: .leading, spacing: 12) {
                headerView(fitCount: fitCount)

                if favoriteURLs.isEmpty {
                    emptyView
                } else {
                    cardsRow(availableWidth: availableWidth, fitCount: fitCount)
                        .frame(height: 126)
                }
            }
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .fill(isExternalDropTargeted
                          ? Color.orange.opacity(0.06)
                          : Color(NSColor.controlBackgroundColor).opacity(0.75))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14)
                            .stroke(
                                isExternalDropTargeted
                                    ? Color.orange.opacity(0.75)
                                    : Color.primary.opacity(0.07),
                                lineWidth: isExternalDropTargeted ? 1.5 : 1
                            )
                    )
            )
            .onDrop(
                of: [.text, .fileURL],
                delegate: FavoritesContainerDropDelegate(
                    draggedFavoriteURL: $draggedFavoriteURL,
                    isExternalDropTargeted: $isExternalDropTargeted
                )
            )
        }
        .frame(height: favoriteURLs.isEmpty ? 110 : 190)
        .onChange(of: favoriteURLs) { newList in
            if let dragged = draggedFavoriteURL,
               !newList.contains(where: { $0.path == dragged.path }) {
                draggedFavoriteURL = nil
            }
        }
        .onDisappear {
            draggedFavoriteURL = nil
            isExternalDropTargeted = false
        }
        .sheet(item: Binding<IdentifiableURL?>(
            get: { fileToRename.map { IdentifiableURL(url: $0) } },
            set: { fileToRename = $0?.url }
        )) { item in
            RenameFileSheet(url: item.url) { _ in
                fileToRename = nil
            }
        }
    }

    private func headerView(fitCount: Int) -> some View {
        let canScroll = favoriteURLs.count > fitCount
        let maxStart = max(0, favoriteURLs.count - fitCount)

        return HStack(spacing: 8) {
            Image(systemName: "star.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.orange)

            Text("Favoriler")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)

            if !favoriteURLs.isEmpty {
                Text("\(favoriteURLs.count)")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Color.primary.opacity(0.06), in: Capsule())
            }

            if canScroll {
                WelcomeScrollChevrons(
                    currentIndex: currentIndex,
                    maxStart: maxStart,
                    onPrevious: scrollPrevious,
                    onNext: { scrollNext(maxStart: maxStart) }
                )
            }

            if favoriteURLs.count > 1 {
                Text("Sıralamak için sürükleyin")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .padding(.leading, 2)
            }

            Spacer()

            Button {
                AppState.shared.openFavoriteFilePicker()
            } label: {
                Label("PDF Ekle", systemImage: "plus")
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .help("Favorilere bilgisayarınızdan PDF ekleyin")

            if !favoriteURLs.isEmpty {
                Button("Temizle") {
                    AppState.shared.clearFavoriteFiles()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            }
        }
    }

    private var emptyView: some View {
        HStack(spacing: 12) {
            Image(systemName: "star")
                .font(.system(size: 20))
                .foregroundStyle(Color.orange.opacity(0.65))

            VStack(alignment: .leading, spacing: 2) {
                Text("Henüz favori dosya yok")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                Text("Sık kullandığınız PDF'leri buraya sürükleyin, son dosyalardan yıldızlayın veya PDF Ekle ile seçin.")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }

            Spacer()

            Button("PDF Ekle…") {
                AppState.shared.openFavoriteFilePicker()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color.primary.opacity(0.025))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(
                            isExternalDropTargeted ? Color.orange.opacity(0.7) : Color.primary.opacity(0.08),
                            style: StrokeStyle(lineWidth: 1, dash: [4, 4])
                        )
                )
        )
    }

    private func cardsRow(availableWidth: CGFloat, fitCount: Int) -> some View {
        let canScroll = favoriteURLs.count > fitCount
        let cardWidth = welcomeCardWidth(
            availableWidth: availableWidth,
            itemCount: favoriteURLs.count,
            fitCount: fitCount,
            minCardWidth: minCardWidth,
            spacing: spacing
        )
        let needsSpacer = !canScroll && favoriteURLs.count < 3 && (cardWidth * CGFloat(favoriteURLs.count) + CGFloat(max(0, favoriteURLs.count - 1)) * spacing) < availableWidth

        return ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: canScroll) {
                HStack(spacing: spacing) {
                    ForEach(Array(favoriteURLs.enumerated()), id: \.element.path) { index, url in
                        FavoriteFileCard(
                            url: url,
                            index: index,
                            totalCount: favoriteURLs.count,
                            width: cardWidth,
                            draggedFavoriteURL: $draggedFavoriteURL,
                            isExternalDropTargeted: $isExternalDropTargeted,
                            onRename: {
                                fileToRename = url
                            }
                        )
                        .id(url.path)
                    }

                    if needsSpacer {
                        Spacer(minLength: 0)
                    }
                }
                .frame(minWidth: availableWidth, alignment: .leading)
            }
            .onChange(of: scrollTargetID) { target in
                if let target = target {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        proxy.scrollTo(target, anchor: .leading)
                    }
                }
            }
        }
    }
}

// MARK: - Favorite File Card (Welcome Screen)
struct FavoriteFileCard: View {
    let url: URL
    let index: Int
    let totalCount: Int
    let width: CGFloat
    @Binding var draggedFavoriteURL: URL?
    @Binding var isExternalDropTargeted: Bool
    let onRename: () -> Void

    @State private var isHovered = false

    private var isBeingDragged: Bool {
        draggedFavoriteURL?.path == url.path
    }

    var body: some View {
        VStack(spacing: 4) {
            // Üst Bar: Tutamaç / Yeniden Adlandır ve Favori / Kaldır
            HStack(spacing: 4) {
                if isHovered {
                    Button {
                        onRename()
                    } label: {
                        Image(systemName: "pencil")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 16, height: 16)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Yeniden Adlandır")
                } else if totalCount > 1 {
                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .frame(width: 16, height: 16)
                }

                Spacer()

                if isHovered {
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            AppState.shared.removeFavoriteURL(url)
                        }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .frame(width: 16, height: 16)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Favorilerden Kaldır")
                } else {
                    Image(systemName: "star.fill")
                        .font(.system(size: 9.5))
                        .foregroundStyle(Color.orange)
                        .frame(width: 16, height: 16)
                }
            }
            .frame(height: 14)
            .padding(.horizontal, 2)

            WelcomeFileCardBody(url: url)
        }
        .padding(.horizontal, 8)
        .padding(.top, 6)
        .padding(.bottom, 8)
        .frame(width: width, height: 124)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(isHovered ? Color.orange.opacity(0.09) : Color.primary.opacity(0.03))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(isHovered ? Color.orange.opacity(0.55) : Color.primary.opacity(0.07), lineWidth: 1)
        )
        .opacity(isBeingDragged ? 0.45 : 1.0)
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .onHover { hovering in
            if NSEvent.pressedMouseButtons == 0 && draggedFavoriteURL != nil {
                draggedFavoriteURL = nil
            }
            withAnimation(.easeInOut(duration: 0.15)) {
                isHovered = hovering
            }
        }
        .onDrag {
            draggedFavoriteURL = url
            return NSItemProvider(object: ("exampdf-fav:" + url.path) as NSString)
        }
        .onDrop(
            of: [.text, .fileURL],
            delegate: FavoriteCardDropDelegate(
                item: url,
                draggedFavoriteURL: $draggedFavoriteURL,
                isExternalDropTargeted: $isExternalDropTargeted
            )
        )
        .help("\(url.path) (Sıralamak için sürükleyin)")
        .contextMenu {
            Button {
                AppState.shared.openURL(url)
            } label: {
                Label("Aç", systemImage: "arrow.right.circle")
            }
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } label: {
                Label("Finder'da Göster", systemImage: "folder")
            }
            Button {
                onRename()
            } label: {
                Label("Adını Değiştir…", systemImage: "pencil")
            }

            if totalCount > 1 {
                Divider()
                Button {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.82)) {
                        AppState.shared.moveFavorite(fromIndex: index, toIndex: index - 1)
                    }
                } label: {
                    Label("Sola Taşı", systemImage: "arrow.left")
                }
                .disabled(index <= 0)

                Button {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.82)) {
                        AppState.shared.moveFavorite(fromIndex: index, toIndex: index + 1)
                    }
                } label: {
                    Label("Sağa Taşı", systemImage: "arrow.right")
                }
                .disabled(index >= totalCount - 1)
            }

            Divider()
            Button(role: .destructive) {
                withAnimation(.easeInOut(duration: 0.15)) {
                    AppState.shared.removeFavoriteURL(url)
                }
            } label: {
                Label("Favorilerden Kaldır", systemImage: "star.slash")
            }
        }
    }
}

// MARK: - Favorites Drop Delegates
private struct FavoritesContainerDropDelegate: DropDelegate {
    @Binding var draggedFavoriteURL: URL?
    @Binding var isExternalDropTargeted: Bool

    func validateDrop(info: DropInfo) -> Bool {
        draggedFavoriteURL != nil || info.hasItemsConforming(to: [.fileURL])
    }

    func dropEntered(info: DropInfo) {
        if draggedFavoriteURL == nil && info.hasItemsConforming(to: [.fileURL]) {
            isExternalDropTargeted = true
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: draggedFavoriteURL != nil ? .move : .copy)
    }

    func dropExited(info: DropInfo) {
        isExternalDropTargeted = false
    }

    func performDrop(info: DropInfo) -> Bool {
        isExternalDropTargeted = false
        if draggedFavoriteURL != nil {
            draggedFavoriteURL = nil
            return true
        }
        return handleDroppedFileURLs(from: info.itemProviders(for: [.fileURL])) { url in
            AppState.shared.addFavoriteURL(url)
        }
    }
}

private struct FavoriteCardDropDelegate: DropDelegate {
    let item: URL
    @Binding var draggedFavoriteURL: URL?
    @Binding var isExternalDropTargeted: Bool

    func validateDrop(info: DropInfo) -> Bool {
        draggedFavoriteURL != nil || info.hasItemsConforming(to: [.fileURL])
    }

    func dropEntered(info: DropInfo) {
        if let dragged = draggedFavoriteURL, dragged.path != item.path {
            let list = AppState.shared.favoriteURLs
            if let fromIdx = list.firstIndex(where: { $0.path == dragged.path }),
               let toIdx = list.firstIndex(where: { $0.path == item.path }),
               fromIdx != toIdx {
                withAnimation(.spring(response: 0.25, dampingFraction: 0.82)) {
                    AppState.shared.moveFavorite(fromIndex: fromIdx, toIndex: toIdx)
                }
            }
        } else if draggedFavoriteURL == nil && info.hasItemsConforming(to: [.fileURL]) {
            isExternalDropTargeted = true
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: draggedFavoriteURL != nil ? .move : .copy)
    }

    func performDrop(info: DropInfo) -> Bool {
        isExternalDropTargeted = false
        if draggedFavoriteURL != nil {
            draggedFavoriteURL = nil
            return true
        }
        return handleDroppedFileURLs(from: info.itemProviders(for: [.fileURL])) { url in
            AppState.shared.addFavoriteURL(url)
        }
    }
}

// MARK: - Welcome Recent Files Section
struct WelcomeRecentFilesSection: View {
    let recentURLs: [URL]

    @ObservedObject private var appState = AppState.shared
    @State private var fileToRename: URL? = nil
    @State private var scrollTargetID: String? = nil
    
    private let minCardWidth: CGFloat = 104
    private let spacing: CGFloat = 12
    
    private var currentIndex: Int {
        guard let id = scrollTargetID, let idx = recentURLs.firstIndex(where: { $0.path == id }) else {
            return 0
        }
        return idx
    }
    
    private func scrollPrevious() {
        let prev = max(0, currentIndex - 1)
        if prev < recentURLs.count {
            scrollTargetID = recentURLs[prev].path
        }
    }
    
    private func scrollNext(maxStart: Int) {
        let next = min(maxStart, currentIndex + 1)
        if next < recentURLs.count {
            scrollTargetID = recentURLs[next].path
        }
    }
    
    var body: some View {
        GeometryReader { geometry in
            let availableWidth = max(200, geometry.size.width - 32)
            let fitCount = max(1, Int((availableWidth + spacing) / (minCardWidth + spacing)))
            
            VStack(alignment: .leading, spacing: 12) {
                // Başlık Çubuğu
                headerView(availableWidth: availableWidth, fitCount: fitCount)
                
                // Kartlar veya Boş Durum
                if recentURLs.isEmpty {
                    emptyView
                } else {
                    cardsRow(availableWidth: availableWidth, fitCount: fitCount)
                        .frame(height: 126)
                }
            }
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .fill(Color(NSColor.controlBackgroundColor).opacity(0.75))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14)
                            .stroke(Color.primary.opacity(0.07), lineWidth: 1)
                    )
            )
        }
        .frame(height: recentURLs.isEmpty ? 110 : 190)
        .sheet(item: Binding<IdentifiableURL?>(
            get: { fileToRename.map { IdentifiableURL(url: $0) } },
            set: { fileToRename = $0?.url }
        )) { item in
            RenameFileSheet(url: item.url) { _ in
                fileToRename = nil
            }
        }
    }
    
    private func headerView(availableWidth: CGFloat, fitCount: Int) -> some View {
        let canScroll = recentURLs.count > fitCount
        let maxStart = max(0, recentURLs.count - fitCount)
        
        return HStack(spacing: 8) {
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.accentColor)
            
            Text("Son Kullanılan Dosyalar")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
            
            if !recentURLs.isEmpty {
                Text("\(recentURLs.count)")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Color.primary.opacity(0.06), in: Capsule())
            }
            
            if canScroll {
                WelcomeScrollChevrons(
                    currentIndex: currentIndex,
                    maxStart: maxStart,
                    onPrevious: scrollPrevious,
                    onNext: { scrollNext(maxStart: maxStart) }
                )
            }
            
            Spacer()
            
            if !recentURLs.isEmpty {
                Button("Listeyi Temizle") {
                    AppState.shared.clearRecentFiles()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            }
        }
    }
    
    private var emptyView: some View {
        HStack(spacing: 12) {
            Image(systemName: "doc.badge.clock")
                .font(.system(size: 22))
                .foregroundStyle(.secondary.opacity(0.6))
            
            VStack(alignment: .leading, spacing: 2) {
                Text("Henüz son kullanılan dosya yok")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                Text("Açtığınız son dosyalar hızlı erişim için alt tarafta listelenecektir.")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
            Spacer()
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color.primary.opacity(0.025))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(Color.primary.opacity(0.08), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                )
        )
    }
    
    private func cardsRow(availableWidth: CGFloat, fitCount: Int) -> some View {
        let canScroll = recentURLs.count > fitCount
        let cardWidth = welcomeCardWidth(
            availableWidth: availableWidth,
            itemCount: recentURLs.count,
            fitCount: fitCount,
            minCardWidth: minCardWidth,
            spacing: spacing
        )
        let needsSpacer = !canScroll && recentURLs.count < 3 && (cardWidth * CGFloat(recentURLs.count) + CGFloat(max(0, recentURLs.count - 1)) * spacing) < availableWidth
        
        return ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: canScroll) {
                HStack(spacing: spacing) {
                    ForEach(recentURLs, id: \.path) { url in
                        RecentFileCard(
                            url: url,
                            width: cardWidth,
                            isFavorite: appState.isFavorite(url),
                            onRename: {
                                fileToRename = url
                            }
                        )
                        .id(url.path)
                    }
                    
                    if needsSpacer {
                        Spacer(minLength: 0)
                    }
                }
                .frame(minWidth: availableWidth, alignment: .leading)
            }
            .onChange(of: scrollTargetID) { target in
                if let target = target {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        proxy.scrollTo(target, anchor: .leading)
                    }
                }
            }
        }
    }
}



// MARK: - Recent File Card (Welcome Screen)
struct RecentFileCard: View {
    let url: URL
    let width: CGFloat
    let isFavorite: Bool
    let onRename: () -> Void
    
    @State private var isHovered = false
    
    var body: some View {
        VStack(spacing: 4) {
            // Üst Bar: Yeniden Adlandır, Favori Yıldızı ve Sil Butonları
            HStack(spacing: 4) {
                if isHovered {
                    Button {
                        onRename()
                    } label: {
                        Image(systemName: "pencil")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 16, height: 16)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Yeniden Adlandır")
                }
                
                Spacer()

                if isHovered || isFavorite {
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            AppState.shared.toggleFavoriteURL(url)
                        }
                    } label: {
                        Image(systemName: isFavorite ? "star.fill" : "star")
                            .font(.system(size: 10.5))
                            .foregroundStyle(isFavorite ? Color.orange : Color.secondary)
                            .frame(width: 16, height: 16)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(isFavorite ? "Favorilerden Kaldır" : "Favorilere Ekle")
                }
                
                if isHovered {
                    Button {
                        AppState.shared.removeRecentURL(url)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .frame(width: 16, height: 16)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Listeden Kaldır")
                }
            }
            .frame(height: 14)
            .padding(.horizontal, 2)
            
            WelcomeFileCardBody(url: url)
        }
        .padding(.horizontal, 8)
        .padding(.top, 6)
        .padding(.bottom, 8)
        .frame(width: width, height: 124)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(isHovered ? Color.primary.opacity(0.08) : Color.primary.opacity(0.03))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(isHovered ? Color.accentColor.opacity(0.5) : Color.primary.opacity(0.07), lineWidth: 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.15)) {
                isHovered = hovering
            }
        }
        .help(url.path)
        .contextMenu {
            Button {
                AppState.shared.openURL(url)
            } label: {
                Label("Aç", systemImage: "arrow.right.circle")
            }
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } label: {
                Label("Finder'da Göster", systemImage: "folder")
            }
            Button {
                AppState.shared.toggleFavoriteURL(url)
            } label: {
                Label(
                    isFavorite ? "Favorilerden Kaldır" : "Favorilere Ekle",
                    systemImage: isFavorite ? "star.slash" : "star"
                )
            }
            Divider()
            Button {
                onRename()
            } label: {
                Label("Adını Değiştir…", systemImage: "pencil")
            }
            Divider()
            Button(role: .destructive) {
                AppState.shared.removeRecentURL(url)
            } label: {
                Label("Listeden Kaldır", systemImage: "trash")
            }
        }
    }
}

// MARK: - Rename File Sheet
struct RenameFileSheet: View {
    let url: URL
    let onRenamed: (URL) -> Void
    @Environment(\.dismiss) private var dismiss
    
    @State private var newName: String
    @State private var errorMessage: String?
    @FocusState private var isFocused: Bool
    
    init(url: URL, onRenamed: @escaping (URL) -> Void) {
        self.url = url
        self.onRenamed = onRenamed
        let baseName = url.deletingPathExtension().lastPathComponent
        _newName = State(initialValue: baseName)
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Başlık ve İkon
            HStack(spacing: 12) {
                Image(nsImage: RecentFileMetadataCache.icon(for: url.path))
                    .resizable()
                    .scaledToFit()
                    .frame(width: 40, height: 40)
                    .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
                
                VStack(alignment: .leading, spacing: 3) {
                    Text("Dosyayı Yeniden Adlandır")
                        .font(.system(size: 14, weight: .semibold))
                    Text(url.deletingLastPathComponent().path)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
            }
            
            // İsim Giriş Alanı
            VStack(alignment: .leading, spacing: 6) {
                Text("Yeni Dosya Adı")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                
                HStack(spacing: 6) {
                    TextField("Dosya adı", text: $newName)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 13))
                        .focused($isFocused)
                        .onSubmit {
                            submitRename()
                        }
                    
                    Text(".pdf")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                }
            }
            
            // Hata Mesajı
            if let error = errorMessage {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.red)
                    Text(error)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.red)
                        .lineLimit(2)
                }
            }
            
            // Alt Butonlar
            HStack {
                Spacer()
                Button("Vazgeç") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                
                Button("Yeniden Adlandır") {
                    submitRename()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.top, 4)
        }
        .padding(20)
        .frame(width: 420)
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                isFocused = true
            }
        }
    }
    
    private func submitRename() {
        var cleanName = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else {
            errorMessage = "Dosya adı boş olamaz."
            return
        }
        
        if cleanName.lowercased().hasSuffix(".pdf") {
            cleanName = String(cleanName.dropLast(4)).trimmingCharacters(in: .whitespacesAndNewlines)
            if cleanName.isEmpty {
                errorMessage = "Geçerli bir dosya adı girin."
                return
            }
        }
        
        if cleanName.contains(":") || cleanName.contains("/") {
            errorMessage = "Dosya adı ':' veya '/' karakterlerini içeremez."
            return
        }
        
        do {
            let finalName = cleanName + ".pdf"
            let newURL = try AppState.shared.renameFile(at: url, to: finalName)
            onRenamed(newURL)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
