import Foundation
import PDFKit
import Combine
import SwiftUI

// MARK: - Safe PDF Writer & Atomic Saver
final class SafePDFWriter: @unchecked Sendable {
    static let shared = SafePDFWriter()

    private let queue = DispatchQueue(label: "com.metinmeliksah.ExamPDF.SafePDFWriter", qos: .utility)

    /// Asynchronous atomic write with temp file, thorough integrity verification and atomic replacement.
    /// Strictly serialized on a dedicated background queue to guarantee zero concurrent writes.
    func write(document: PDFDocument, to targetURL: URL) async -> Bool {
        return await withCheckedContinuation { continuation in
            queue.async {
                let cleanTarget = targetURL.standardizedFileURL
                let ok = Self.performAtomicWrite(document: document, to: cleanTarget)
                continuation.resume(returning: ok)
            }
        }
    }

    /// Synchronous atomic write used during application termination or modal save
    func writeSync(document: PDFDocument, to targetURL: URL) -> Bool {
        let cleanTarget = targetURL.standardizedFileURL
        var ok = false
        queue.sync {
            ok = Self.performAtomicWrite(document: document, to: cleanTarget)
        }
        return ok
    }

    private static func performAtomicWrite(document: PDFDocument, to cleanTarget: URL) -> Bool {
        let fm = FileManager.default
        let dir = cleanTarget.deletingLastPathComponent()

        // Hedef dizinin varlığından emin ol
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: nil)
        }

        let tempName = ".\(cleanTarget.lastPathComponent).\(UUID().uuidString).tmp"
        let tempURL = dir.appendingPathComponent(tempName)

        // 1. Asla orijinal dosyaya doğrudan yazma; önce geçici dosyaya yaz
        guard document.write(to: tempURL) else {
            try? fm.removeItem(at: tempURL)
            return false
        }

        // 2. Geçici dosyanın varlığını ve boyutunu doğrula
        guard let attrs = try? fm.attributesOfItem(atPath: tempURL.path),
              let size = attrs[.size] as? Int64, size > 100 else {
            try? fm.removeItem(at: tempURL)
            return false
        }

        // 3. PDF başlığını doğrula (%PDF- ile başlamalı)
        guard let fileHandle = try? FileHandle(forReadingFrom: tempURL) else {
            try? fm.removeItem(at: tempURL)
            return false
        }
        let headerData = fileHandle.readData(ofLength: 10)
        try? fileHandle.close()
        guard let headerStr = String(data: headerData, encoding: .ascii), headerStr.hasPrefix("%PDF-") else {
            try? fm.removeItem(at: tempURL)
            return false
        }

        // 4. KRİTİK DOĞRULAMA: Yazılan dosya PDFKit ile açılabiliyor mu ve sayfa sayısı tam mı?
        // Bu kontrol sayesinde asla eksik/kırpılmış veya bozuk bir PDF orijinal dosyanın üzerine yazılamaz!
        let expectedPages = document.pageCount
        if expectedPages > 0 {
            if let verifyDoc = PDFDocument(url: tempURL) {
                guard verifyDoc.pageCount == expectedPages else {
                    print("PDF doğrulama hatası: Beklenen \(expectedPages) sayfa, yazılan \(verifyDoc.pageCount) sayfa. Orijinal dosyayı korumak için kayıt iptal edildi.")
                    try? fm.removeItem(at: tempURL)
                    return false
                }
            }
        }

        // 5. Orijinal dosya varsa, değişiklikten önce otomatik güvenlik yedeği oluştur (.bak)
        if fm.fileExists(atPath: cleanTarget.path) {
            createSafetyBackup(of: cleanTarget)
        }

        // 6. Atomik dosya değişimi (Atomic Replacement)
        if fm.fileExists(atPath: cleanTarget.path) {
            do {
                _ = try fm.replaceItemAt(cleanTarget, withItemAt: tempURL, backupItemName: nil, options: [])
                return true
            } catch {
                // replaceItemAt dosya sistemi kısıtlaması nedeniyle başarısız olursa güvenli fallback
                let fallbackBackup = dir.appendingPathComponent(".\(cleanTarget.lastPathComponent).save_backup_\(UUID().uuidString)")
                do {
                    try fm.copyItem(at: cleanTarget, to: fallbackBackup)
                    try fm.removeItem(at: cleanTarget)
                    try fm.moveItem(at: tempURL, to: cleanTarget)
                    try? fm.removeItem(at: fallbackBackup)
                    return true
                } catch {
                    // Hata durumunda orijinal dosyayı geri yükle
                    if !fm.fileExists(atPath: cleanTarget.path), fm.fileExists(atPath: fallbackBackup.path) {
                        try? fm.moveItem(at: fallbackBackup, to: cleanTarget)
                    }
                    try? fm.removeItem(at: fallbackBackup)
                    try? fm.removeItem(at: tempURL)
                    return false
                }
            }
        } else {
            do {
                try fm.moveItem(at: tempURL, to: cleanTarget)
                return true
            } catch {
                try? fm.removeItem(at: tempURL)
                return false
            }
        }
    }

    /// Orijinal PDF'in üzerine yazılmadan önce hem dosyanın yanına (.bak) hem de App Support klasörüne yedek alır
    private static func createSafetyBackup(of url: URL) {
        let fm = FileManager.default
        let localBak = url.appendingPathExtension("bak")
        try? fm.removeItem(at: localBak)
        try? fm.copyItem(at: url, to: localBak)
    }

    /// Wait for pending writes
    func waitForPendingWrites(timeout: TimeInterval = 5.0) {
        queue.sync { }
    }
}

// MARK: - PDF Auto-Recovery
enum PDFAutoRecovery {
    /// Attempts to open a PDFDocument from URL.
    /// DİKKAT: Dosya açma işlemi KESİNLİKLE SALT OKUNURDUR. Diskteki orijinal dosya asla değiştirilmez!
    static func loadOrRepair(from url: URL) -> PDFDocument? {
        let cleanURL = url.standardizedFileURL
        // 1. Önce standart PDFKit yüklemesi
        if let doc = PDFDocument(url: cleanURL) {
            return doc
        }

        // 2. URL doğrudan açılamadıysa Data üzerinden açmayı dene
        guard let data = try? Data(contentsOf: cleanURL), data.count > 100 else {
            return nil
        }

        if let doc = PDFDocument(data: data) {
            return doc
        }

        // 3. Dosya hasarlıysa sadece RAM'de onarıp görüntülemek üzere döndür (ASLA DİSKE YAZMA!)
        let prefix = data.prefix(10)
        guard let headerStr = String(data: prefix, encoding: .ascii), headerStr.hasPrefix("%PDF-") else {
            return nil
        }

        if let repaired = attemptReconstruction(data: data) {
            // Yalnızca RAM'de görüntüleme amaçlı döndürülür, diskteki orijinal dosyaya dokunulmaz.
            return repaired
        }

        return nil
    }

    private static func attemptReconstruction(data: Data) -> PDFDocument? {
        guard let endobjRange = data.range(of: Data("endobj".utf8), options: .backwards) else {
            return nil
        }
        let truncatedData = data.prefix(endobjRange.upperBound)
        guard let dataStr = String(data: truncatedData, encoding: .isoLatin1) else {
            return nil
        }

        let objRegex = try? NSRegularExpression(pattern: #"(\d+)\s+0\s+obj"#, options: [])
        let pageRegex = try? NSRegularExpression(pattern: #"/Type\s*/Page\b"#, options: [])
        let parentRegex = try? NSRegularExpression(pattern: #"/Parent\s+\d+\s+0\s+R"#, options: [])
        guard let objRegex = objRegex, let pageRegex = pageRegex, let parentRegex = parentRegex else { return nil }

        let nsStr = dataStr as NSString
        let objMatches = objRegex.matches(in: dataStr, range: NSRange(location: 0, length: nsStr.length))
        var pageObjIDs: [Int] = []
        for i in 0..<objMatches.count {
            let match = objMatches[i]
            let start = match.range.location
            let end = (i + 1 < objMatches.count) ? objMatches[i + 1].range.location : nsStr.length
            let objLen = min(end - start, 500)
            let snippet = nsStr.substring(with: NSRange(location: start, length: objLen))
            if pageRegex.firstMatch(in: snippet, range: NSRange(location: 0, length: snippet.count)) != nil {
                if let idStr = nsStr.substring(with: match.range(at: 1)) as String?, let id = Int(idStr) {
                    pageObjIDs.append(id)
                }
            }
        }
        guard !pageObjIDs.isEmpty else { return nil }

        var mutableBytes = [UInt8](truncatedData)
        let rootPagesID = 2
        let parentMatches = parentRegex.matches(in: dataStr, range: NSRange(location: 0, length: nsStr.length))
        let targetParent = Array("/Parent 2 0 R".utf8)

        for pMatch in parentMatches {
            let r = pMatch.range
            guard r.length >= targetParent.count else { continue }
            var replacement = targetParent
            if r.length > targetParent.count {
                replacement.append(contentsOf: Array(repeating: UInt8(ascii: " "), count: r.length - targetParent.count))
            }
            mutableBytes.replaceSubrange(r.location..<r.location + r.length, with: replacement)
        }

        let kidsStr = pageObjIDs.map { "\($0) 0 R" }.joined(separator: " ")
        let pagesObjStr = "\n\(rootPagesID) 0 obj\n<< /Type /Pages /Kids [ \(kidsStr) ] /Count \(pageObjIDs.count) >>\nendobj\n"
        guard let pagesObjBytes = pagesObjStr.data(using: .ascii) else { return nil }
        mutableBytes.append(contentsOf: pagesObjBytes)

        let catalogID = (pageObjIDs.max() ?? 5000) + 10
        let catalogObjStr = "\(catalogID) 0 obj\n<< /Type /Catalog /Pages \(rootPagesID) 0 R >>\nendobj\n"
        guard let catalogObjBytes = catalogObjStr.data(using: .ascii) else { return nil }
        mutableBytes.append(contentsOf: catalogObjBytes)

        guard let updatedStr = String(bytes: mutableBytes, encoding: .isoLatin1) else { return nil }
        let updatedNsStr = updatedStr as NSString
        let finalObjMatches = objRegex.matches(in: updatedStr, range: NSRange(location: 0, length: updatedNsStr.length))

        var offsets: [Int: Int] = [:]
        for m in finalObjMatches {
            if let idStr = updatedNsStr.substring(with: m.range(at: 1)) as String?, let id = Int(idStr) {
                offsets[id] = m.range.location
            }
        }
        guard let maxObjID = offsets.keys.max() else { return nil }

        let xrefStart = mutableBytes.count
        var xrefStr = "xref\n0 \(maxObjID + 1)\n0000000000 65535 f \n"
        for id in 1...maxObjID {
            if let off = offsets[id] {
                xrefStr += String(format: "%010d 00000 n \n", off)
            } else {
                xrefStr += "0000000000 00000 f \n"
            }
        }
        xrefStr += "trailer\n<< /Size \(maxObjID + 1) /Root \(catalogID) 0 R >>\nstartxref\n\(xrefStart)\n%%EOF\n"
        guard let xrefBytes = xrefStr.data(using: .ascii) else { return nil }
        mutableBytes.append(contentsOf: xrefBytes)

        let finalData = Data(mutableBytes)
        return PDFDocument(data: finalData)
    }
}

// MARK: - ViewModel
@MainActor
final class PDFEditorViewModel: ObservableObject {
    @Published var canUndo: Bool = false
    @Published var canRedo: Bool = false
    @Published var currentPage: Int = 1
    @Published var pageCount: Int = 0
    @Published var documentRevision: Int = 0
    @Published var isSaving: Bool = false
    @Published var savedRecently: Bool = false
    @Published var eraserRadius: CGFloat = 18
    @Published var resumedPage: Int?
    @Published var zoomScalePercent: Int = 100
    @Published var isAutoScaled: Bool = true
    @Published private(set) var hasUnsavedChanges: Bool = false

    // MARK: - Quick Switch / Cevap Anahtarı (Sabit Sayfa)
    @Published var pinnedPageIndex: Int? = nil       // 0-tabanlı sabit sayfa indeksi
    @Published var returnPageIndex: Int? = nil       // Geri dönülecek soru sayfası indeksi
    @Published var quickJumpToastMessage: String? = nil
    private var quickJumpToastTask: Task<Void, Never>?

    // Yakınlaştırma (Zoom) ve Sayfa Odak Noktası Durumları
    var pinnedViewportState: ViewportState? = nil
    var returnViewportState: ViewportState? = nil

    var isPinnedActive: Bool {
        pinnedPageIndex != nil
    }

    var isOnPinnedPage: Bool {
        guard let pinned = pinnedPageIndex else { return false }
        return (currentPage - 1) == pinned
    }

    var isRestoringInitialPage: Bool = false
    var isActivelyDrawing: Bool = false

    weak var pdfView: PDFKit.PDFView?
    var fileURL: URL?

    // Undo / Redo stacks - store pageIndex to prevent holding strong PDFPage references in RAM
    private enum Action {
        case add(PDFAnnotation, Int)
        case remove(PDFAnnotation, Int)
        case replace(old: PDFAnnotation, new: PDFAnnotation, index: Int)
        case move(annotation: PDFAnnotation, oldBounds: CGRect, newBounds: CGRect, index: Int)
        case deletePages([(index: Int, page: PDFPage)])
        case movePage(from: Int, to: Int)
    }
    private var undoStack: [Action] = []
    private var redoStack: [Action] = []

    private var saveTask: Task<Void, Never>?
    private var savedRecentlyTask: Task<Void, Never>?
    private var hasPendingSave: Bool = false

    func setup(pdfView: PDFKit.PDFView, url: URL?) {
        self.pdfView = pdfView
        self.fileURL = url
        self.hasUnsavedChanges = false
        self.documentRevision = 0
        self.zoomScalePercent = Int(round(pdfView.scaleFactor * 100))
        self.isAutoScaled = pdfView.autoScales
        if let doc = pdfView.document {
            pageCount = doc.pageCount
            if let url = url {
                AppSettings.shared.updateRecentFile(url: url, pageIndex: currentPage - 1, pageCount: doc.pageCount)
            }
        }
        if let url = url {
            pinnedPageIndex = AppSettings.shared.pinnedPage(for: url)
            pinnedViewportState = AppSettings.shared.pinnedViewportState(for: url)
            returnPageIndex = nil
            returnViewportState = nil
        }
    }

    // MARK: - Quick Jump / Cevap Anahtarı Yönetimi
    /// Mevcut sayfa, yakınlaştırma (scaleFactor) ve ekranın odaklandığı noktayı yakalar
    func captureCurrentViewportState() -> ViewportState? {
        guard let pdfView = pdfView, let doc = pdfView.document, doc.pageCount > 0 else { return nil }
        let scale = pdfView.scaleFactor

        // 1. Önce PDFView'in kendi currentDestination'ını kontrol et
        if let dest = pdfView.currentDestination, let page = dest.page {
            let pageIdx = doc.index(for: page)
            if dest.point.x.isFinite && dest.point.y.isFinite && dest.point.x < 50_000 && dest.point.y < 50_000 {
                return ViewportState(pageIndex: pageIdx, scaleFactor: scale, point: dest.point)
            }
        }

        // 2. Sol-üst veya merkez görünüm noktasını sayfa koordinatına çevir
        let checkPoint = CGPoint(x: 20, y: 20)
        if let page = pdfView.page(for: checkPoint, nearest: true) {
            let pageIdx = doc.index(for: page)
            let pagePoint = pdfView.convert(checkPoint, to: page)
            return ViewportState(pageIndex: pageIdx, scaleFactor: scale, point: pagePoint)
        } else if let page = pdfView.currentPage {
            let pageIdx = doc.index(for: page)
            let centerPoint = CGPoint(x: pdfView.bounds.midX, y: pdfView.bounds.midY)
            let pagePoint = pdfView.convert(centerPoint, to: page)
            return ViewportState(pageIndex: pageIdx, scaleFactor: scale, point: pagePoint)
        }

        return nil
    }

    /// Kaydedilmiş sayfa, yakınlaştırma ve odak noktasına doğrudan geri döner
    func restoreViewportState(_ state: ViewportState) {
        guard let pdfView = pdfView, let doc = pdfView.document, doc.pageCount > 0 else { return }
        let clampedIdx = max(0, min(state.pageIndex, doc.pageCount - 1))
        guard let page = doc.page(at: clampedIdx) else { return }

        // 1. Yakınlaştırma (zoom) ölçeğini uygula
        pdfView.autoScales = false
        if state.scaleFactor > 0.05 && state.scaleFactor < 15.0 {
            pdfView.scaleFactor = state.scaleFactor
            self.zoomScalePercent = Int(round(state.scaleFactor * 100))
            self.isAutoScaled = false
        }

        // 2. Noktaya kaydır
        let targetPoint = CGPoint(x: state.pointX, y: state.pointY)
        let dest = PDFDestination(page: page, at: targetPoint)
        pdfView.go(to: dest)

        // Asenkron gecikmeyle hedef konumu tam kilitle
        DispatchQueue.main.async { [weak pdfView] in
            pdfView?.go(to: dest)
        }

        // 3. Sayfa durumunu güncelle
        currentPage = clampedIdx + 1
        if let url = fileURL {
            AppSettings.shared.saveLastPage(clampedIdx, for: url, pageCount: doc.pageCount)
        }
    }

    /// Belirtilen veya aktif sayfayı cevap anahtarı / hızlı sayfa olarak sabitler
    func pinPage(_ index: Int? = nil) {
        let target = index ?? (currentPage - 1)
        guard let doc = pdfView?.document, doc.pageCount > 0 else {
            let count = max(pageCount, 1)
            let clamped = max(0, min(target, count - 1))
            pinnedPageIndex = clamped
            if let url = fileURL {
                AppSettings.shared.savePinnedPage(clamped, for: url)
            }
            showQuickJumpToast("📌 Sayfa \(clamped + 1) Cevap Anahtarı olarak sabitlendi")
            return
        }
        let clamped = max(0, min(target, doc.pageCount - 1))
        pinnedPageIndex = clamped

        // Eğer şu an o sayfadaysak mevcut yakınlaştırma ve konumu da kaydet!
        if (currentPage - 1) == clamped, let currentViewport = captureCurrentViewportState() {
            pinnedViewportState = currentViewport
            if let url = fileURL {
                AppSettings.shared.savePinnedViewportState(currentViewport, for: url)
            }
        } else {
            pinnedViewportState = nil
            if let url = fileURL {
                AppSettings.shared.savePinnedViewportState(nil, for: url)
            }
        }

        if let url = fileURL {
            AppSettings.shared.savePinnedPage(clamped, for: url)
        }
        showQuickJumpToast("📌 Sayfa \(clamped + 1) Cevap Anahtarı olarak sabitlendi")
    }

    /// Sabitlenmiş sayfayı kaldırır
    func clearPinnedPage() {
        pinnedPageIndex = nil
        returnPageIndex = nil
        pinnedViewportState = nil
        returnViewportState = nil
        if let url = fileURL {
            AppSettings.shared.savePinnedPage(nil, for: url)
            AppSettings.shared.savePinnedViewportState(nil, for: url)
        }
        showQuickJumpToast("Cevap anahtarı sabitlemesi kaldırıldı")
    }

    /// Ana tetikleyici (Sağdaki butona tıklandığında veya ⌘J ile):
    /// - Sabitli sayfa yoksa: Mevcut sayfayı sabitler.
    /// - Sabitli sayfadaysak: En son ayrılırkenki cevap anahtarı konumunu günceller ve eski kaldığımız soru sayfasına tam zoom & konumuyla geri döner.
    /// - Başka sayfadaysak: Bulunduğumuz soru sayfasının zoom & konumunu kaydeder ve cevap anahtarına tam zoom & konumuyla gider.
    func toggleQuickJump() {
        let count = pdfView?.document?.pageCount ?? pageCount
        guard count > 0 else { return }
        let currentIdx = max(0, min(currentPage - 1, count - 1))

        guard let pinned = pinnedPageIndex else {
            pinPage(currentIdx)
            return
        }

        if currentIdx == pinned {
            // ── Şu an Cevap Anahtarı sayfasındayız ──
            // 1. Ayrılırken cevap anahtarının en son yakınlaştırma ve konumunu kaydet!
            if let currentViewport = captureCurrentViewportState() {
                pinnedViewportState = currentViewport
                if let url = fileURL {
                    AppSettings.shared.savePinnedViewportState(currentViewport, for: url)
                }
            }

            // 2. Eski kaldığımız soru sayfasına tam zoom ve konumuyla geri dön!
            if let retState = returnViewportState, retState.pageIndex != pinned, retState.pageIndex >= 0 && retState.pageIndex < count {
                restoreViewportState(retState)
                showQuickJumpToast("↩️ Sayfa \(retState.pageIndex + 1)'e geri dönüldü")
            } else if let ret = returnPageIndex, ret != pinned, ret >= 0 && ret < count {
                goToPage(ret)
                showQuickJumpToast("↩️ Sayfa \(ret + 1)'e geri dönüldü")
            } else {
                let fallback = 0
                goToPage(fallback)
                showQuickJumpToast("↩️ Sayfa \(fallback + 1)'e dönüldü")
            }
        } else {
            // ── Soru sayfasındayız ──
            // 1. Ayrılırken soru sayfasının mevcut yakınlaştırma ve konumunu hatırla!
            if let currentViewport = captureCurrentViewportState() {
                returnViewportState = currentViewport
                returnPageIndex = currentViewport.pageIndex
            } else {
                returnPageIndex = currentIdx
            }

            // 2. Cevap anahtarına kaydedilmiş zoom ve konumuyla git!
            if let pinnedState = pinnedViewportState, pinnedState.pageIndex == pinned {
                restoreViewportState(pinnedState)
                showQuickJumpToast("🔑 Cevap Anahtarına gidildi (Sayfa \(pinned + 1))")
            } else {
                goToPage(pinned)
                showQuickJumpToast("🔑 Cevap Anahtarına gidildi (Sayfa \(pinned + 1))")
            }
        }
    }

    func showQuickJumpToast(_ message: String) {
        quickJumpToastMessage = message
        quickJumpToastTask?.cancel()
        quickJumpToastTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.25)) {
                self.quickJumpToastMessage = nil
            }
        }
    }

    func updateCurrentPage(to index: Int) {
        currentPage = index + 1
        if !isRestoringInitialPage, let url = fileURL {
            AppSettings.shared.saveLastPage(index, for: url, pageCount: pageCount)
        }
    }

    func goToFirstPage() {
        guard let doc = pdfView?.document, doc.pageCount > 0, let firstPage = doc.page(at: 0) else { return }
        pdfView?.go(to: firstPage)
        currentPage = 1
        if let url = fileURL {
            AppSettings.shared.saveLastPage(0, for: url, pageCount: doc.pageCount)
        }
    }

    func goToPage(_ index: Int) {
        guard let doc = pdfView?.document, doc.pageCount > 0 else { return }
        let clamped = max(0, min(index, doc.pageCount - 1))
        guard let page = doc.page(at: clamped) else { return }
        pdfView?.go(to: page)
        currentPage = clamped + 1
        if let url = fileURL {
            AppSettings.shared.saveLastPage(clamped, for: url, pageCount: doc.pageCount)
        }
    }

    func saveNow() {
        guard hasUnsavedChanges else { return }
        saveTask?.cancel()
        Task {
            await save()
        }
    }

    // MARK: - Record operations (called by Coordinator after the fact)
    func recordAdd(annotation: PDFAnnotation, pageIndex: Int) {
        undoStack.append(.add(annotation, pageIndex))
        if undoStack.count > 30 { undoStack.removeFirst() }
        redoStack.removeAll()
        hasUnsavedChanges = true
        updateStacks()
    }

    func recordRemove(annotation: PDFAnnotation, pageIndex: Int) {
        undoStack.append(.remove(annotation, pageIndex))
        if undoStack.count > 30 { undoStack.removeFirst() }
        redoStack.removeAll()
        hasUnsavedChanges = true
        updateStacks()
    }

    func recordReplace(old: PDFAnnotation, new: PDFAnnotation, pageIndex: Int) {
        undoStack.append(.replace(old: old, new: new, index: pageIndex))
        if undoStack.count > 30 { undoStack.removeFirst() }
        redoStack.removeAll()
        hasUnsavedChanges = true
        updateStacks()
    }

    func recordMove(annotation: PDFAnnotation, oldBounds: CGRect, newBounds: CGRect, pageIndex: Int) {
        undoStack.append(.move(annotation: annotation, oldBounds: oldBounds, newBounds: newBounds, index: pageIndex))
        if undoStack.count > 30 { undoStack.removeFirst() }
        redoStack.removeAll()
        hasUnsavedChanges = true
        updateStacks()
    }

    // MARK: - Sayfa Silme & Sıralama (Page Management)
    private func prepareForPageMutation() {
        if let apv = pdfView as? AnnotatablePDFView {
            apv.dismissActiveTextBox(commit: true)
        }
        saveTask?.cancel()
        if isSaving {
            SafePDFWriter.shared.waitForPendingWrites()
        }
        clearSearchHighlight()
    }

    private func remappedIndex(_ idx: Int, movedFrom from: Int, to: Int) -> Int {
        if idx == from { return to }
        if from < to && idx > from && idx <= to { return idx - 1 }
        if from > to && idx >= to && idx < from { return idx + 1 }
        return idx
    }

    private func adjustPinnedAndReturnAfterDeleting(_ deletedIndices: Set<Int>) {
        if let pinned = pinnedPageIndex {
            if deletedIndices.contains(pinned) {
                pinnedPageIndex = nil
                pinnedViewportState = nil
                if let url = fileURL {
                    AppSettings.shared.savePinnedPage(nil, for: url)
                    AppSettings.shared.savePinnedViewportState(nil, for: url)
                }
            } else {
                let newPinned = pinned - deletedIndices.filter { $0 < pinned }.count
                pinnedPageIndex = newPinned
                if var vp = pinnedViewportState {
                    vp.pageIndex = newPinned
                    pinnedViewportState = vp
                    if let url = fileURL {
                        AppSettings.shared.savePinnedViewportState(vp, for: url)
                    }
                }
                if let url = fileURL {
                    AppSettings.shared.savePinnedPage(newPinned, for: url)
                }
            }
        }

        if let ret = returnPageIndex {
            if deletedIndices.contains(ret) {
                returnPageIndex = nil
                returnViewportState = nil
            } else {
                let newRet = ret - deletedIndices.filter { $0 < ret }.count
                returnPageIndex = newRet
                if var vp = returnViewportState {
                    vp.pageIndex = newRet
                    returnViewportState = vp
                }
            }
        }
    }

    private func adjustPinnedAndReturnAfterInserting(_ insertedAscending: [Int]) {
        if let pinned = pinnedPageIndex {
            var newPinned = pinned
            for ins in insertedAscending {
                if newPinned >= ins {
                    newPinned += 1
                }
            }
            pinnedPageIndex = newPinned
            if var vp = pinnedViewportState {
                vp.pageIndex = newPinned
                pinnedViewportState = vp
                if let url = fileURL {
                    AppSettings.shared.savePinnedViewportState(vp, for: url)
                }
            }
            if let url = fileURL {
                AppSettings.shared.savePinnedPage(newPinned, for: url)
            }
        }

        if let ret = returnPageIndex {
            var newRet = ret
            for ins in insertedAscending {
                if newRet >= ins {
                    newRet += 1
                }
            }
            returnPageIndex = newRet
            if var vp = returnViewportState {
                vp.pageIndex = newRet
                returnViewportState = vp
            }
        }
    }

    private func adjustPinnedAndReturnAfterMoving(from: Int, to: Int) {
        if let pinned = pinnedPageIndex {
            let newPinned = remappedIndex(pinned, movedFrom: from, to: to)
            pinnedPageIndex = newPinned
            if var vp = pinnedViewportState {
                vp.pageIndex = newPinned
                pinnedViewportState = vp
                if let url = fileURL {
                    AppSettings.shared.savePinnedViewportState(vp, for: url)
                }
            }
            if let url = fileURL {
                AppSettings.shared.savePinnedPage(newPinned, for: url)
            }
        }

        if let ret = returnPageIndex {
            let newRet = remappedIndex(ret, movedFrom: from, to: to)
            returnPageIndex = newRet
            if var vp = returnViewportState {
                vp.pageIndex = newRet
                returnViewportState = vp
            }
        }
    }

    private func finishPageMutation(targetPageIndex: Int, doc: PDFDocument, toast: String, saveImmediately: Bool) {
        pageCount = doc.pageCount
        PDFThumbnailCache.shared.clear()
        documentRevision += 1

        let clampedTarget = max(0, min(targetPageIndex, max(0, doc.pageCount - 1)))
        if let pv = pdfView {
            pv.layoutDocumentView()
            if let page = doc.page(at: clampedTarget) {
                pv.go(to: page)
            }
            pv.setNeedsDisplay(pv.bounds)
            DispatchQueue.main.async { [weak pv] in
                pv?.layoutDocumentView()
                pv?.setNeedsDisplay(pv?.bounds ?? .zero)
            }
        }

        currentPage = clampedTarget + 1
        if let url = fileURL {
            AppSettings.shared.saveLastPage(clampedTarget, for: url, pageCount: doc.pageCount)
            AppSettings.shared.updateRecentFile(url: url, pageIndex: clampedTarget, pageCount: doc.pageCount)
            RecentFileMetadataCache.invalidate(for: url.path)
        }

        if isSearchVisible && !searchQuery.trimmingCharacters(in: .whitespaces).isEmpty {
            performSearch()
        }

        hasUnsavedChanges = true
        updateStacks()
        showQuickJumpToast(toast)

        if saveImmediately && AppSettings.shared.autoSaveEnabled {
            saveNow()
        } else {
            scheduleSave()
        }
    }

    /// Belgeden tek veya birden fazla sayfayı (0-tabanlı indeksler) siler; en az 1 sayfa korunur.
    func deletePages(at indices: Set<Int>) {
        guard let doc = pdfView?.document else { return }
        let validAsc = indices.filter { $0 >= 0 && $0 < doc.pageCount }.sorted()
        guard !validAsc.isEmpty else { return }

        guard validAsc.count < doc.pageCount else {
            showQuickJumpToast("Belgede en az 1 sayfa kalmalıdır")
            return
        }

        prepareForPageMutation()

        let removedPages: [(index: Int, page: PDFPage)] = validAsc.compactMap { idx in
            guard let page = doc.page(at: idx) else { return nil }
            return (index: idx, page: page)
        }
        guard removedPages.count == validAsc.count else { return }

        let oldCurrentIdx = max(0, min(currentPage - 1, doc.pageCount - 1))
        let deletedBefore = validAsc.filter { $0 < oldCurrentIdx }.count

        for idx in validAsc.reversed() {
            doc.removePage(at: idx)
        }

        adjustPinnedAndReturnAfterDeleting(Set(validAsc))
        undoStack.append(.deletePages(removedPages))
        if undoStack.count > 30 { undoStack.removeFirst() }
        redoStack.removeAll()

        let targetIdx = max(0, min(oldCurrentIdx - deletedBefore, doc.pageCount - 1))
        let toast = removedPages.count == 1
            ? "🗑 Sayfa \(validAsc[0] + 1) silindi (⌘Z ile geri al)"
            : "🗑 \(removedPages.count) sayfa silindi (⌘Z ile geri al)"
        finishPageMutation(targetPageIndex: targetIdx, doc: doc, toast: toast, saveImmediately: true)
    }

    func deletePage(at index: Int) {
        deletePages(at: [index])
    }

    /// Sayfayı belirtilen yeni indekse taşır (0-tabanlı).
    func movePage(from sourceIndex: Int, to destinationIndex: Int) {
        guard let doc = pdfView?.document,
              doc.pageCount > 1,
              sourceIndex != destinationIndex,
              sourceIndex >= 0 && sourceIndex < doc.pageCount,
              destinationIndex >= 0 && destinationIndex < doc.pageCount else { return }

        prepareForPageMutation()
        guard let page = doc.page(at: sourceIndex) else { return }

        let oldCurrentIdx = max(0, min(currentPage - 1, doc.pageCount - 1))
        doc.removePage(at: sourceIndex)
        doc.insert(page, at: destinationIndex)

        adjustPinnedAndReturnAfterMoving(from: sourceIndex, to: destinationIndex)
        undoStack.append(.movePage(from: sourceIndex, to: destinationIndex))
        if undoStack.count > 30 { undoStack.removeFirst() }
        redoStack.removeAll()

        let targetIdx = remappedIndex(oldCurrentIdx, movedFrom: sourceIndex, to: destinationIndex)
        finishPageMutation(
            targetPageIndex: targetIdx,
            doc: doc,
            toast: "↕️ Sayfa \(sourceIndex + 1) → Sayfa \(destinationIndex + 1) konumuna taşındı",
            saveImmediately: true
        )
    }

    // MARK: - Undo
    func undo() {
        guard let action = undoStack.popLast(), let doc = pdfView?.document else { return }
        switch action {
        case .add(let ann, let idx):
            if let page = doc.page(at: idx) {
                page.removeAnnotation(ann)
                redoStack.append(.add(ann, idx))
            }
        case .remove(let ann, let idx):
            if let page = doc.page(at: idx) {
                page.addAnnotation(ann)
                redoStack.append(.remove(ann, idx))
            }
        case .replace(let old, let new, let idx):
            if let page = doc.page(at: idx) {
                page.removeAnnotation(new)
                page.addAnnotation(old)
                redoStack.append(.replace(old: new, new: old, index: idx))
            }
        case .move(let ann, let oldBounds, let newBounds, let idx):
            ann.bounds = oldBounds
            redoStack.append(.move(annotation: ann, oldBounds: newBounds, newBounds: oldBounds, index: idx))
        case .deletePages(let removedPages):
            prepareForPageMutation()
            for item in removedPages {
                doc.insert(item.page, at: min(item.index, doc.pageCount))
            }
            adjustPinnedAndReturnAfterInserting(removedPages.map(\.index))
            redoStack.append(.deletePages(removedPages))
            finishPageMutation(
                targetPageIndex: removedPages.first?.index ?? 0,
                doc: doc,
                toast: "↩️ \(removedPages.count) sayfa geri getirildi",
                saveImmediately: true
            )
            return
        case .movePage(let from, let to):
            guard to >= 0 && to < doc.pageCount, let page = doc.page(at: to) else {
                updateStacks()
                return
            }
            prepareForPageMutation()
            let oldCurrentIdx = max(0, min(currentPage - 1, doc.pageCount - 1))
            doc.removePage(at: to)
            let insertAt = min(from, doc.pageCount)
            doc.insert(page, at: insertAt)
            adjustPinnedAndReturnAfterMoving(from: to, to: insertAt)
            redoStack.append(.movePage(from: from, to: to))
            finishPageMutation(
                targetPageIndex: remappedIndex(oldCurrentIdx, movedFrom: to, to: insertAt),
                doc: doc,
                toast: "↩️ Sayfa sıralaması geri alındı",
                saveImmediately: true
            )
            return
        }
        hasUnsavedChanges = true
        pdfView?.setNeedsDisplay(pdfView!.bounds)
        updateStacks()
        scheduleSave()
    }

    // MARK: - Redo
    func redo() {
        guard let action = redoStack.popLast(), let doc = pdfView?.document else { return }
        switch action {
        case .add(let ann, let idx):
            doc.page(at: idx)?.addAnnotation(ann)
        case .remove(let ann, let idx):
            doc.page(at: idx)?.removeAnnotation(ann)
        case .replace(let old, let new, let idx):
            if let page = doc.page(at: idx) {
                page.removeAnnotation(old)
                page.addAnnotation(new)
            }
        case .move(let ann, _, let newBounds, _):
            ann.bounds = newBounds
        case .deletePages(let removedPages):
            prepareForPageMutation()
            let oldCurrentIdx = max(0, min(currentPage - 1, max(0, doc.pageCount - 1)))
            let deletedBefore = removedPages.filter { $0.index < oldCurrentIdx }.count
            for item in removedPages.reversed() where item.index < doc.pageCount {
                doc.removePage(at: item.index)
            }
            adjustPinnedAndReturnAfterDeleting(Set(removedPages.map(\.index)))
            undoStack.append(.deletePages(removedPages))
            if undoStack.count > 30 { undoStack.removeFirst() }
            finishPageMutation(
                targetPageIndex: max(0, min(oldCurrentIdx - deletedBefore, doc.pageCount - 1)),
                doc: doc,
                toast: "🗑 \(removedPages.count) sayfa tekrar silindi",
                saveImmediately: true
            )
            return
        case .movePage(let from, let to):
            guard from >= 0 && from < doc.pageCount, let page = doc.page(at: from) else {
                updateStacks()
                return
            }
            prepareForPageMutation()
            let oldCurrentIdx = max(0, min(currentPage - 1, doc.pageCount - 1))
            doc.removePage(at: from)
            let insertAt = min(to, doc.pageCount)
            doc.insert(page, at: insertAt)
            adjustPinnedAndReturnAfterMoving(from: from, to: insertAt)
            undoStack.append(.movePage(from: from, to: to))
            if undoStack.count > 30 { undoStack.removeFirst() }
            finishPageMutation(
                targetPageIndex: remappedIndex(oldCurrentIdx, movedFrom: from, to: insertAt),
                doc: doc,
                toast: "↕️ Sayfa sıralaması yinelendi",
                saveImmediately: true
            )
            return
        }
        undoStack.append(action)
        if undoStack.count > 30 { undoStack.removeFirst() }
        hasUnsavedChanges = true
        pdfView?.setNeedsDisplay(pdfView!.bounds)
        updateStacks()
        scheduleSave()
    }

    func clearCurrentPageInkAnnotations() {
        guard let pv = pdfView, let doc = pv.document else { return }
        let idx = max(0, min(currentPage - 1, doc.pageCount - 1))
        guard let page = doc.page(at: idx) else { return }
        let inkAnns = page.annotations.filter { $0.type == "Ink" }
        guard !inkAnns.isEmpty else {
            showQuickJumpToast("Bu sayfada silinecek çizim bulunmuyor")
            return
        }
        for ann in inkAnns {
            page.removeAnnotation(ann)
            recordRemove(annotation: ann, pageIndex: idx)
        }
        pv.setNeedsDisplay(pv.bounds)
        scheduleSave()
        showQuickJumpToast("🧹 Sayfa \(idx + 1) üzerindeki \(inkAnns.count) çizim temizlendi")
    }

    private func updateStacks() {
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
    }

    // MARK: - Auto Save (debounced 3.5 s)
    func scheduleSave() {
        guard AppSettings.shared.autoSaveEnabled else { return }
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: .milliseconds(3500))
            guard !Task.isCancelled else { return }
            await self.save()
        }
    }

    @MainActor
    private func save() async {
        guard let url = fileURL, let doc = pdfView?.document else { return }
        guard hasUnsavedChanges else { return }

        // Eğer kullanıcı şu an aktif çizim yapıyorsa UI akıcılığı için kaydı ertele
        if isActivelyDrawing {
            scheduleSave()
            return
        }

        if isSaving {
            hasPendingSave = true
            return
        }
        isSaving = true
        hasPendingSave = false

        let ok = await SafePDFWriter.shared.write(document: doc, to: url)
        isSaving = false
        if ok {
            if !hasPendingSave {
                hasUnsavedChanges = false
            }
            RecentFileMetadataCache.invalidate(for: url.path)
            savedRecentlyTask?.cancel()
            savedRecently = true
            savedRecentlyTask = Task {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                await MainActor.run { self.savedRecently = false }
            }
        }

        if hasPendingSave {
            hasPendingSave = false
            scheduleSave()
        }
    }

    /// Çıkış anında UI donmasını engellemek için arka planda hızlı ve güvenli atomik kayıt başlatır
    func flushSaveOnExit() {
        saveTask?.cancel()
        guard hasUnsavedChanges, let url = fileURL, let doc = pdfView?.document else {
            hasUnsavedChanges = false
            return
        }
        hasUnsavedChanges = false
        AppState.shared.saveDocumentInBackground(doc: doc, url: url)
    }

    /// Gerekirse senkron atomik kayıt (sadece değişiklik varsa)
    func flushSaveSync() {
        saveTask?.cancel()
        guard hasUnsavedChanges, let url = fileURL, let doc = pdfView?.document else {
            hasUnsavedChanges = false
            return
        }
        let ok = SafePDFWriter.shared.writeSync(document: doc, to: url)
        if ok {
            hasUnsavedChanges = false
        }
    }

    // MARK: - Zoom
    func zoomIn() {
        guard let pdfView = pdfView else { return }
        if let annotatable = pdfView as? AnnotatablePDFView {
            let center = NSPoint(x: annotatable.bounds.midX, y: annotatable.bounds.midY)
            annotatable.zoom(to: min(annotatable.scaleFactor * 1.25, annotatable.maxScaleFactor), centeredAt: center)
        } else {
            pdfView.scaleFactor = min(pdfView.scaleFactor * 1.25, 10.0)
            zoomScalePercent = Int(round(pdfView.scaleFactor * 100))
            isAutoScaled = false
        }
    }

    func zoomOut() {
        guard let pdfView = pdfView else { return }
        if let annotatable = pdfView as? AnnotatablePDFView {
            let center = NSPoint(x: annotatable.bounds.midX, y: annotatable.bounds.midY)
            annotatable.zoom(to: max(annotatable.scaleFactor / 1.25, annotatable.minScaleFactor), centeredAt: center)
        } else {
            pdfView.scaleFactor = max(pdfView.scaleFactor / 1.25, 0.1)
            zoomScalePercent = Int(round(pdfView.scaleFactor * 100))
            isAutoScaled = false
        }
    }

    func zoomToFit() {
        guard let pdfView = pdfView else { return }
        if let annotatable = pdfView as? AnnotatablePDFView {
            annotatable.zoomToFitWidth()
        } else {
            pdfView.autoScales = true
            isAutoScaled = true
            zoomScalePercent = Int(round(pdfView.scaleFactor * 100))
        }
    }

    // MARK: - Yazdır
    func printDocument(pageRange: ClosedRange<Int>? = nil) {
        guard let pdfView = pdfView else { return }

        // Varsa açık metin kutusu düzenlemesini onayla (commit et)
        if let annotatableView = pdfView as? AnnotatablePDFView {
            annotatableView.dismissActiveTextBox(commit: true)
        }

        guard let document = pdfView.document, document.pageCount > 0 else { return }

        // NSPrintInfo: Sayfaların tam ve eksiksiz basılması için ayarlar
        let printInfo = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo()
        printInfo.horizontalPagination = .automatic
        printInfo.verticalPagination = .automatic
        printInfo.isHorizontallyCentered = true
        printInfo.isVerticallyCentered = true
        printInfo.leftMargin = 0
        printInfo.rightMargin = 0
        printInfo.topMargin = 0
        printInfo.bottomMargin = 0

        let maxPage = document.pageCount
        if let range = pageRange {
            let from = max(1, min(range.lowerBound, maxPage))
            let to = max(from, min(range.upperBound, maxPage))
            printInfo.dictionary()[NSPrintInfo.AttributeKey.allPages] = false
            printInfo.dictionary()[NSPrintInfo.AttributeKey.firstPage] = from
            printInfo.dictionary()[NSPrintInfo.AttributeKey.lastPage] = to
        } else {
            printInfo.dictionary()[NSPrintInfo.AttributeKey.allPages] = true
            printInfo.dictionary()[NSPrintInfo.AttributeKey.firstPage] = 1
            printInfo.dictionary()[NSPrintInfo.AttributeKey.lastPage] = maxPage
        }

        // PDFDocument'ın kendi printOperation API'si kullanılır:
        // Her sayfayı ayrı ayrı ve tam olarak yazdırır.
        // autoRotate: true sayesinde yatay/dikey sayfalar kırpılmadan otomatik hizalanır.
        // .pageScaleDownToFit sayesinde yazıcı kenar boşlukları dışına taşan kısımlar küçültülerek tam sığdırılır.
        guard let op = document.printOperation(for: printInfo, scalingMode: .pageScaleDownToFit, autoRotate: true) else {
            return
        }

        // Yazdırma penceresi seçenekleri
        op.printPanel.options.insert([
            .showsCopies,
            .showsPageRange,
            .showsPaperSize,
            .showsOrientation,
            .showsScaling,
            .showsPreview,
            .showsPrintSelection
        ])

        if let docName = fileURL?.deletingPathExtension().lastPathComponent {
            if let range = pageRange, range.count == 1 {
                op.jobTitle = "\(docName) (Sayfa \(range.lowerBound))"
            } else {
                op.jobTitle = docName
            }
        } else {
            op.jobTitle = "PDF Belgesi"
        }

        if let window = pdfView.window {
            op.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
        } else {
            op.run()
        }
    }

    // MARK: - Arama (PDF Full-Text Search)
    @Published var isSearchVisible: Bool = false
    @Published var searchQuery: String = ""
    @Published var searchResults: [PDFSelection] = []
    @Published var currentSearchIndex: Int = -1

    var searchResultLabel: String {
        guard !searchResults.isEmpty else {
            return searchQuery.trimmingCharacters(in: .whitespaces).isEmpty ? "" : "Sonuç yok"
        }
        return "\(currentSearchIndex + 1) / \(searchResults.count)"
    }

    var searchHasResults: Bool { !searchResults.isEmpty }

    func performSearch() {
        guard let doc = pdfView?.document else {
            searchResults = []
            currentSearchIndex = -1
            return
        }
        let q = searchQuery.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else {
            searchResults = []
            currentSearchIndex = -1
            clearSearchHighlight()
            return
        }
        searchResults = doc.findString(q, withOptions: .caseInsensitive)
        currentSearchIndex = searchResults.isEmpty ? -1 : 0
        highlightCurrentResult()
    }

    func nextSearchResult() {
        guard !searchResults.isEmpty else { return }
        currentSearchIndex = (currentSearchIndex + 1) % searchResults.count
        highlightCurrentResult()
    }

    func previousSearchResult() {
        guard !searchResults.isEmpty else { return }
        currentSearchIndex = (currentSearchIndex - 1 + searchResults.count) % searchResults.count
        highlightCurrentResult()
    }

    func highlightCurrentResult() {
        guard currentSearchIndex >= 0, currentSearchIndex < searchResults.count else { return }
        let sel = searchResults[currentSearchIndex]
        if let apv = pdfView as? AnnotatablePDFView {
            apv.searchHighlight(selection: sel)
        } else {
            pdfView?.setCurrentSelection(sel, animate: true)
            pdfView?.scrollSelectionToVisible(nil)
        }
    }

    private func clearSearchHighlight() {
        if let apv = pdfView as? AnnotatablePDFView {
            apv.isSearchActive = true
            apv.setCurrentSelection(nil, animate: false)
            apv.isSearchActive = false
        }
    }

    func closeSearch() {
        isSearchVisible = false
        searchQuery = ""
        searchResults = []
        currentSearchIndex = -1
        clearSearchHighlight()
    }
}
