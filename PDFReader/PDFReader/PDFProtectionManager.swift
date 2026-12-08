import Foundation
@preconcurrency import PDFKit
import AppKit
import CryptoKit
import Darwin

// MARK: - Bildirimler
extension Notification.Name {
    static let deletedPageVaultDidChange = Notification.Name("ExamPDF.DeletedPageVaultDidChange")
    static let walStateDidChange = Notification.Name("ExamPDF.WALStateDidChange")
}

// MARK: - Paylaşılan Depolama ve Disk Eşitleme Yardımcıları
enum PDFProtectionStorage {
    static var baseDirectory: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport.appendingPathComponent("ExamPDF", isDirectory: true)
    }

    static var walDirectory: URL {
        baseDirectory.appendingPathComponent("WAL", isDirectory: true)
    }

    static var pageVaultDirectory: URL {
        baseDirectory.appendingPathComponent("PageVault", isDirectory: true)
    }

    static func ensureDirectory(_ url: URL) {
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) {
            try? fm.createDirectory(at: url, withIntermediateDirectories: true, attributes: nil)
        }
    }

    static func fileKey(for url: URL) -> String {
        let cleanPath = url.standardizedFileURL.path
        let digest = SHA256.hash(data: Data(cleanPath.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Geçici veya hedef dosyanın fiziksel diske (NVMe/APFS) gerçekten yazılmasını garantiler.
    @discardableResult
    static func syncFileToDisk(_ url: URL) -> Bool {
        let fd = Darwin.open(url.path, O_RDONLY)
        guard fd >= 0 else { return false }
        defer { Darwin.close(fd) }
        if Darwin.fcntl(fd, F_FULLFSYNC) == -1 {
            return Darwin.fsync(fd) == 0
        }
        return true
    }

    /// Üst dizin girişinin diske kalıcı olarak işlenmesini sağlar (best-effort).
    static func syncDirectoryToDisk(_ dirURL: URL) {
        let fd = Darwin.open(dirURL.path, O_RDONLY)
        guard fd >= 0 else { return }
        defer { Darwin.close(fd) }
        if Darwin.fcntl(fd, F_FULLFSYNC) == -1 {
            _ = Darwin.fsync(fd)
        }
    }

    /// Küçük JSON / PDF verilerini F_FULLFSYNC + atomik değişim ile diske yazar.
    static func writeDataAtomically(_ data: Data, to targetURL: URL) throws {
        let fm = FileManager.default
        let dir = targetURL.deletingLastPathComponent()
        ensureDirectory(dir)

        let tempURL = dir.appendingPathComponent(".\(targetURL.lastPathComponent).\(UUID().uuidString).tmp")
        do {
            try data.write(to: tempURL, options: [])
            _ = syncFileToDisk(tempURL)
            if fm.fileExists(atPath: targetURL.path) {
                _ = try fm.replaceItemAt(targetURL, withItemAt: tempURL, backupItemName: nil, options: [])
            } else {
                try fm.moveItem(at: tempURL, to: targetURL)
            }
            syncDirectoryToDisk(dir)
        } catch {
            try? fm.removeItem(at: tempURL)
            throw error
        }
    }
}

// MARK: - Dosya İmzası (WAL Bütünlük Kontrolü)
struct FileSignature: Codable, Equatable {
    let fileSize: Int64
    let modificationTimestamp: TimeInterval
    let pageCount: Int

    static func capture(url: URL, pageCount: Int) -> FileSignature? {
        let path = url.standardizedFileURL.path
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let sizeNum = attrs[.size] as? NSNumber,
              let modDate = attrs[.modificationDate] as? Date else {
            return nil
        }
        return FileSignature(
            fileSize: sizeNum.int64Value,
            modificationTimestamp: modDate.timeIntervalSince1970,
            pageCount: pageCount
        )
    }

    func matches(other: FileSignature) -> Bool {
        fileSize == other.fileSize &&
        pageCount == other.pageCount &&
        abs(modificationTimestamp - other.modificationTimestamp) < 0.5
    }
}

// MARK: - Güçlendirilmiş Atomik PDF Yazıcı (Yedek Dosya Oluşturmaz)
final class SafePDFWriter: @unchecked Sendable {
    static let shared = SafePDFWriter()

    private let queue = DispatchQueue(label: "com.metinmeliksah.ExamPDF.SafePDFWriter", qos: .utility)

    /// Geçici dosya + F_FULLFSYNC + çok katmanlı PDF doğrulama + atomik değişim.
    /// Kalıcı .pdf.bak kopyası oluşturulmaz; tüm yazmalar seri kuyrukta sırayla çalışır.
    func write(document: PDFDocument, to targetURL: URL) async -> Bool {
        nonisolated(unsafe) let doc = document
        return await withCheckedContinuation { continuation in
            queue.async {
                let cleanTarget = targetURL.standardizedFileURL
                let ok = Self.performAtomicWrite(document: doc, to: cleanTarget)
                continuation.resume(returning: ok)
            }
        }
    }

    /// Uygulama kapanışı veya manuel ⌘S için senkron atomik yazım
    func writeSync(document: PDFDocument, to targetURL: URL) -> Bool {
        let cleanTarget = targetURL.standardizedFileURL
        var ok = false
        queue.sync {
            ok = Self.performAtomicWrite(document: document, to: cleanTarget)
        }
        return ok
    }

    /// Önceki yarıda kalmış bir kayıttan kalan gizli geçici (.tmp / .save_backup_) dosyalarını temizler.
    func cleanupOrphanTempFiles(near targetURL: URL) {
        let cleanTarget = targetURL.standardizedFileURL
        queue.async {
            let fm = FileManager.default
            let dir = cleanTarget.deletingLastPathComponent()
            let prefix = ".\(cleanTarget.lastPathComponent)."
            guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isRegularFileKey], options: []) else {
                return
            }
            for item in items {
                let name = item.lastPathComponent
                guard name.hasPrefix(prefix),
                      name.hasSuffix(".tmp") || name.contains(".save_backup_") else {
                    continue
                }
                if let vals = try? item.resourceValues(forKeys: [.isRegularFileKey]),
                   vals.isRegularFile == true {
                    try? fm.removeItem(at: item)
                }
            }
        }
    }

    func waitForPendingWrites(timeout: TimeInterval = 5.0) {
        queue.sync { }
    }

    private static func performAtomicWrite(document: PDFDocument, to cleanTarget: URL) -> Bool {
        let fm = FileManager.default
        let dir = cleanTarget.deletingLastPathComponent()

        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: nil)
        }

        let tempName = ".\(cleanTarget.lastPathComponent).\(UUID().uuidString).tmp"
        let tempURL = dir.appendingPathComponent(tempName)

        // 1. Doğrudan orijinal dosyanın üzerine yazma; önce gizli geçici dosyaya yaz
        guard document.write(to: tempURL) else {
            try? fm.removeItem(at: tempURL)
            return false
        }

        // 2. Geçici dosyayı fiziksel diske senkronize et (F_FULLFSYNC)
        _ = PDFProtectionStorage.syncFileToDisk(tempURL)

        // 3. Dosya boyutunu doğrula
        guard let attrs = try? fm.attributesOfItem(atPath: tempURL.path),
              let size = attrs[.size] as? Int64, size > 100 else {
            try? fm.removeItem(at: tempURL)
            return false
        }

        // 4. Başlık (%PDF-) ve son işaretçi (%%EOF) kontrolü
        guard verifyHeaderAndTrailer(at: tempURL, fileSize: size) else {
            try? fm.removeItem(at: tempURL)
            return false
        }

        // 5. ZORUNLU PDFKit BÜTÜNLÜK DOĞRULAMASI:
        // PDFDocument(url:) nil dönerse veya sayfa sayısı / sayfa sınırları hatalıysa asla üzerine yazma!
        let expectedPages = document.pageCount
        guard let verifyDoc = PDFDocument(url: tempURL) else {
            print("PDF doğrulama hatası: Yazılan geçici dosya PDFKit tarafından açılamadı. Orijinal dosya korundu.")
            try? fm.removeItem(at: tempURL)
            return false
        }

        guard verifyDoc.pageCount == expectedPages else {
            print("PDF doğrulama hatası: Beklenen \(expectedPages) sayfa, yazılan \(verifyDoc.pageCount) sayfa. Kayıt iptal edildi.")
            try? fm.removeItem(at: tempURL)
            return false
        }

        if expectedPages > 0 {
            let sampleIndices = Array(Set([0, expectedPages / 2, expectedPages - 1])).sorted()
            for idx in sampleIndices {
                guard let page = verifyDoc.page(at: idx) else {
                    try? fm.removeItem(at: tempURL)
                    return false
                }
                let mediaBox = page.bounds(for: .mediaBox)
                guard mediaBox.width > 0 && mediaBox.height > 0 else {
                    try? fm.removeItem(at: tempURL)
                    return false
                }
            }
        }

        // 6. Atomik dosya değişimi (Atomic Replacement) — .pdf.bak OLUŞTURULMAZ
        if fm.fileExists(atPath: cleanTarget.path) {
            do {
                _ = try fm.replaceItemAt(cleanTarget, withItemAt: tempURL, backupItemName: nil, options: [])
                PDFProtectionStorage.syncDirectoryToDisk(dir)
                return true
            } catch {
                // replaceItemAt dosya sistemi kısıtlaması nedeniyle başarısız olursa geçici güvenli fallback
                let fallbackBackup = dir.appendingPathComponent(".\(cleanTarget.lastPathComponent).save_backup_\(UUID().uuidString)")
                do {
                    try fm.copyItem(at: cleanTarget, to: fallbackBackup)
                    try fm.removeItem(at: cleanTarget)
                    try fm.moveItem(at: tempURL, to: cleanTarget)
                    try? fm.removeItem(at: fallbackBackup)
                    PDFProtectionStorage.syncDirectoryToDisk(dir)
                    return true
                } catch {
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
                PDFProtectionStorage.syncDirectoryToDisk(dir)
                return true
            } catch {
                try? fm.removeItem(at: tempURL)
                return false
            }
        }
    }

    private static func verifyHeaderAndTrailer(at url: URL, fileSize: Int64) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }

        let headLength = Int(min(fileSize, 1024))
        guard let headData = try? handle.read(upToCount: headLength),
              headData.range(of: Data("%PDF-".utf8)) != nil else {
            return false
        }

        let tailLength = min(fileSize, 1024)
        let tailOffset = UInt64(max(0, fileSize - tailLength))
        do {
            try handle.seek(toOffset: tailOffset)
            let tailData = try handle.readToEnd() ?? Data()
            return tailData.range(of: Data("%%EOF".utf8)) != nil
        } catch {
            return false
        }
    }
}

// MARK: - WAL (Write-Ahead Log) Veri Modelleri
struct CodablePoint: Codable, Equatable {
    let x: Double
    let y: Double

    init(_ pt: CGPoint) {
        self.x = Double(pt.x)
        self.y = Double(pt.y)
    }

    var cgPoint: CGPoint {
        CGPoint(x: x, y: y)
    }
}

struct CodableRect: Codable, Equatable {
    let x: Double
    let y: Double
    let width: Double
    let height: Double

    init(_ rect: CGRect) {
        self.x = Double(rect.origin.x)
        self.y = Double(rect.origin.y)
        self.width = Double(rect.size.width)
        self.height = Double(rect.size.height)
    }

    var cgRect: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }
}

struct CodableColor: Codable, Equatable {
    let r: Double
    let g: Double
    let b: Double
    let a: Double

    init(nsColor: NSColor) {
        if nsColor == NSColor.clear {
            self.r = 0
            self.g = 0
            self.b = 0
            self.a = 0
            return
        }
        if let converted = nsColor.usingColorSpace(.sRGB) ?? nsColor.usingColorSpace(.deviceRGB) {
            self.r = Double(converted.redComponent)
            self.g = Double(converted.greenComponent)
            self.b = Double(converted.blueComponent)
            self.a = Double(converted.alphaComponent)
        } else {
            self.r = 0
            self.g = 0
            self.b = 0
            self.a = 1
        }
    }

    var nsColor: NSColor {
        if a <= 0.001 {
            return .clear
        }
        return NSColor(srgbRed: r, green: g, blue: b, alpha: a)
    }
}

struct WALDrawingData: Codable {
    let walID: String
    let bounds: CodableRect
    let allStrokes: [[CodablePoint]]
    let rawPressures: [Double]
    let strokeColor: CodableColor
    let strokeWidth: Double
    let isHighlighter: Bool
    let pressureExponent: Double
}

struct WALTextData: Codable {
    let walID: String
    let bounds: CodableRect
    let rawText: String
    let fontName: String
    let fontSize: Double
    let textColor: CodableColor
    let backgroundColor: CodableColor
    let isPdfReplacement: Bool
    let originalPdfText: String?
    let originalBounds: CodableRect
}

enum WALAnnotationPayload: Codable {
    case drawing(WALDrawingData)
    case text(WALTextData)

    init?(annotation: PDFAnnotation) {
        if let draw = annotation as? DrawingAnnotation {
            let strokes = draw.effectiveStrokes.map { $0.map(CodablePoint.init) }
            let data = WALDrawingData(
                walID: draw.walID,
                bounds: CodableRect(draw.bounds),
                allStrokes: strokes,
                rawPressures: draw.rawPressures.map(Double.init),
                strokeColor: CodableColor(nsColor: draw.strokeColor),
                strokeWidth: Double(draw.strokeWidth),
                isHighlighter: draw.isHighlighter,
                pressureExponent: Double(draw.pressureExponent)
            )
            self = .drawing(data)
        } else if let textAnn = annotation as? CustomTextAnnotation {
            let data = WALTextData(
                walID: textAnn.walID,
                bounds: CodableRect(textAnn.bounds),
                rawText: textAnn.rawText,
                fontName: textAnn.textFont.fontName,
                fontSize: Double(textAnn.textFont.pointSize),
                textColor: CodableColor(nsColor: textAnn.textColor),
                backgroundColor: CodableColor(nsColor: textAnn.textBackgroundColor),
                isPdfReplacement: textAnn.isPdfReplacement,
                originalPdfText: textAnn.originalPdfText,
                originalBounds: CodableRect(textAnn.originalBounds)
            )
            self = .text(data)
        } else {
            return nil
        }
    }

    func instantiate() -> PDFAnnotation {
        switch self {
        case .drawing(let d):
            let ann = DrawingAnnotation(bounds: d.bounds.cgRect, forType: .ink, withProperties: nil)
            ann.walID = d.walID
            ann.effectiveStrokes = d.allStrokes.map { $0.map(\.cgPoint) }
            ann.rawPressures = d.rawPressures.map { CGFloat($0) }
            let color = d.strokeColor.nsColor
            ann.strokeColor = color
            ann.strokeWidth = CGFloat(d.strokeWidth)
            ann.isHighlighter = d.isHighlighter
            ann.pressureExponent = CGFloat(d.pressureExponent)
            ann.color = d.isHighlighter ? color.withAlphaComponent(0.35) : color

            let border = PDFBorder()
            border.lineWidth = CGFloat(d.strokeWidth)
            ann.border = border
            ann.rebuildPDFKitPaths()
            ann.shouldDisplay = true
            ann.shouldPrint = true
            return ann

        case .text(let t):
            let font = resolveFont(name: t.fontName, size: CGFloat(t.fontSize))
            let ann = CustomTextAnnotation(
                bounds: t.bounds.cgRect,
                text: t.rawText,
                font: font,
                textColor: t.textColor.nsColor,
                backgroundColor: t.backgroundColor.nsColor,
                isPdfReplacement: t.isPdfReplacement,
                originalPdfText: t.originalPdfText,
                originalBounds: t.originalBounds.cgRect
            )
            ann.walID = t.walID
            return ann
        }
    }
}

struct WALAnnotationMatcher: Codable {
    let walID: String?
    let annotationType: String?
    let bounds: CodableRect
    let contents: String?

    init(annotation: PDFAnnotation) {
        if let draw = annotation as? DrawingAnnotation {
            self.walID = draw.walID
        } else if let text = annotation as? CustomTextAnnotation {
            self.walID = text.walID
        } else {
            self.walID = nil
        }
        self.annotationType = annotation.type
        self.bounds = CodableRect(annotation.bounds)
        self.contents = annotation.contents
    }

    func matches(_ annotation: PDFAnnotation) -> Bool {
        if let targetID = walID {
            if let draw = annotation as? DrawingAnnotation {
                return draw.walID == targetID
            }
            if let text = annotation as? CustomTextAnnotation {
                return text.walID == targetID
            }
        }

        if let expectedType = annotationType, annotation.type != expectedType {
            return false
        }
        if contents != annotation.contents {
            return false
        }
        let b = annotation.bounds
        let tol = 1.5
        return abs(Double(b.origin.x) - bounds.x) <= tol &&
               abs(Double(b.origin.y) - bounds.y) <= tol &&
               abs(Double(b.size.width) - bounds.width) <= tol &&
               abs(Double(b.size.height) - bounds.height) <= tol
    }
}

struct WALRestoredPageRef: Codable {
    let index: Int
    let vaultEntryID: String
}

enum WALOperation: Codable {
    case addAnnotation(pageIndex: Int, payload: WALAnnotationPayload)
    case removeAnnotation(pageIndex: Int, matcher: WALAnnotationMatcher)
    case replaceAnnotation(pageIndex: Int, oldMatcher: WALAnnotationMatcher, newPayload: WALAnnotationPayload)
    case moveAnnotation(pageIndex: Int, matcher: WALAnnotationMatcher, newBounds: CodableRect)
    case updateFreeText(
        pageIndex: Int,
        matcher: WALAnnotationMatcher,
        newText: String,
        newBounds: CodableRect,
        fontName: String,
        fontSize: Double,
        textColor: CodableColor
    )
    case deletePages(indices: [Int], vaultEntryIDs: [String])
    case restorePages(pages: [WALRestoredPageRef])
    case movePage(from: Int, to: Int)
}

struct WALEntry: Codable {
    let seq: Int64
    let timestamp: Date
    let operation: WALOperation
}

struct WALJournalFile: Codable {
    let schemaVersion: Int
    var filePath: String
    var baseSignature: FileSignature
    var lastSeq: Int64
    var entries: [WALEntry]
}

// MARK: - İşlem Günlüğü Yöneticisi (Write-Ahead Log)
final class WALManager: @unchecked Sendable {
    static let shared = WALManager()

    private let queue = DispatchQueue(label: "com.metinmeliksah.ExamPDF.WAL", qos: .utility)
    private var journalsByKey: [String: WALJournalFile] = [:]

    private init() {
        PDFProtectionStorage.ensureDirectory(PDFProtectionStorage.walDirectory)
    }

    private func journalURL(forKey key: String) -> URL {
        PDFProtectionStorage.walDirectory.appendingPathComponent("\(key).wal.json")
    }

    private func loadJournalLocked(key: String) -> WALJournalFile? {
        if let cached = journalsByKey[key] {
            return cached
        }
        let fileURL = journalURL(forKey: key)
        guard FileManager.default.fileExists(atPath: fileURL.path),
              let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode(WALJournalFile.self, from: data) else {
            return nil
        }
        journalsByKey[key] = decoded
        return decoded
    }

    private func persistJournalLocked(_ journal: WALJournalFile, key: String) {
        let fileURL = journalURL(forKey: key)
        if journal.entries.isEmpty {
            journalsByKey.removeValue(forKey: key)
            try? FileManager.default.removeItem(at: fileURL)
        } else {
            journalsByKey[key] = journal
            if let data = try? JSONEncoder().encode(journal) {
                try? PDFProtectionStorage.writeDataAtomically(data, to: fileURL)
            }
        }
        notifyWALChanged()
    }

    private func notifyWALChanged() {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .walStateDidChange, object: nil)
        }
    }

    /// Yapılan her düzenlemeyi anında kilobaytlık işlem günlüğüne yazar.
    func append(_ operation: WALOperation, for url: URL, basePageCount: Int) {
        let cleanURL = url.standardizedFileURL
        let key = PDFProtectionStorage.fileKey(for: cleanURL)
        queue.async {
            var journal: WALJournalFile
            if let existing = self.loadJournalLocked(key: key) {
                journal = existing
            } else {
                guard let sig = FileSignature.capture(url: cleanURL, pageCount: basePageCount) else {
                    return
                }
                journal = WALJournalFile(
                    schemaVersion: 1,
                    filePath: cleanURL.path,
                    baseSignature: sig,
                    lastSeq: 0,
                    entries: []
                )
            }
            journal.lastSeq += 1
            let entry = WALEntry(seq: journal.lastSeq, timestamp: Date(), operation: operation)
            journal.entries.append(entry)
            self.persistJournalLocked(journal, key: key)
        }
    }

    /// Kayıt başlatılmadan hemen önce mevcut WAL sıra numarasını senkron okur.
    func currentSeq(for url: URL) -> Int64 {
        let cleanURL = url.standardizedFileURL
        let key = PDFProtectionStorage.fileKey(for: cleanURL)
        var seq: Int64 = 0
        queue.sync {
            seq = self.loadJournalLocked(key: key)?.lastSeq ?? 0
        }
        return seq
    }

    /// Başarılı PDF kaydı sonrası `upToSeq` kadar olan günlük kayıtlarını temizler;
    /// kayıt sürerken eklenen yeni işlemler (`seq > upToSeq`) varsa onları yeni imzayla korur.
    func checkpoint(for url: URL, upToSeq: Int64, newFileSignature: FileSignature?) {
        let cleanURL = url.standardizedFileURL
        let key = PDFProtectionStorage.fileKey(for: cleanURL)
        queue.async {
            self.checkpointLocked(key: key, upToSeq: upToSeq, newFileSignature: newFileSignature)
        }
    }

    func checkpointSync(for url: URL, upToSeq: Int64, newFileSignature: FileSignature?) {
        let cleanURL = url.standardizedFileURL
        let key = PDFProtectionStorage.fileKey(for: cleanURL)
        queue.sync {
            self.checkpointLocked(key: key, upToSeq: upToSeq, newFileSignature: newFileSignature)
        }
    }

    private func checkpointLocked(key: String, upToSeq: Int64, newFileSignature: FileSignature?) {
        guard var journal = loadJournalLocked(key: key) else { return }
        journal.entries.removeAll { $0.seq <= upToSeq }
        if !journal.entries.isEmpty, let sig = newFileSignature {
            journal.baseSignature = sig
        }
        persistJournalLocked(journal, key: key)
    }

    func hasPendingEntries(for url: URL) -> Bool {
        let cleanURL = url.standardizedFileURL
        let key = PDFProtectionStorage.fileKey(for: cleanURL)
        var has = false
        queue.sync {
            has = !(self.loadJournalLocked(key: key)?.entries.isEmpty ?? true)
        }
        return has
    }

    /// PDF açılırken eşleşen bir WAL günlüğü varsa kaydedilmemiş işlemleri belgeye geri uygular.
    /// İmzalar uyuşmuyorsa (dosya dışarıdan değiştirilmiş veya zaten kaydedilmişse) eski günlüğü temizler.
    @MainActor
    func replayPendingJournalIfValid(for url: URL, onto document: PDFDocument) -> Int {
        let cleanURL = url.standardizedFileURL
        let key = PDFProtectionStorage.fileKey(for: cleanURL)

        var journalOpt: WALJournalFile?
        queue.sync {
            journalOpt = self.loadJournalLocked(key: key)
        }
        guard let journal = journalOpt, !journal.entries.isEmpty else {
            return 0
        }

        guard let currentSig = FileSignature.capture(url: cleanURL, pageCount: document.pageCount),
              currentSig.matches(other: journal.baseSignature) else {
            queue.async {
                let empty = WALJournalFile(
                    schemaVersion: journal.schemaVersion,
                    filePath: journal.filePath,
                    baseSignature: journal.baseSignature,
                    lastSeq: journal.lastSeq,
                    entries: []
                )
                self.persistJournalLocked(empty, key: key)
            }
            return 0
        }

        var replayedCount = 0
        for entry in journal.entries {
            switch entry.operation {
            case .addAnnotation(let pageIndex, let payload):
                guard pageIndex >= 0 && pageIndex < document.pageCount,
                      let page = document.page(at: pageIndex) else { continue }
                let ann = payload.instantiate()
                page.addAnnotation(ann)
                replayedCount += 1

            case .removeAnnotation(let pageIndex, let matcher):
                guard pageIndex >= 0 && pageIndex < document.pageCount,
                      let page = document.page(at: pageIndex) else { continue }
                if let target = page.annotations.first(where: { matcher.matches($0) }) {
                    page.removeAnnotation(target)
                    replayedCount += 1
                }

            case .replaceAnnotation(let pageIndex, let oldMatcher, let newPayload):
                guard pageIndex >= 0 && pageIndex < document.pageCount,
                      let page = document.page(at: pageIndex) else { continue }
                if let target = page.annotations.first(where: { oldMatcher.matches($0) }) {
                    page.removeAnnotation(target)
                }
                let newAnn = newPayload.instantiate()
                page.addAnnotation(newAnn)
                replayedCount += 1

            case .moveAnnotation(let pageIndex, let matcher, let newBounds):
                guard pageIndex >= 0 && pageIndex < document.pageCount,
                      let page = document.page(at: pageIndex) else { continue }
                if let target = page.annotations.first(where: { matcher.matches($0) }) {
                    target.bounds = newBounds.cgRect
                    replayedCount += 1
                }

            case .updateFreeText(let pageIndex, let matcher, let newText, let newBounds, let fontName, let fontSize, let textColor):
                guard pageIndex >= 0 && pageIndex < document.pageCount,
                      let page = document.page(at: pageIndex) else { continue }
                if let target = page.annotations.first(where: { matcher.matches($0) }) {
                    let resolvedFont = resolveFont(name: fontName, size: CGFloat(fontSize))
                    let nsColor = textColor.nsColor
                    if let customAnn = target as? CustomTextAnnotation {
                        customAnn.rawText = newText
                        customAnn.contents = newText
                        customAnn.bounds = newBounds.cgRect
                        customAnn.textFont = resolvedFont
                        customAnn.textColor = nsColor
                        customAnn.font = resolvedFont
                        customAnn.fontColor = nsColor
                        customAnn.shouldDisplay = true
                    } else {
                        target.contents = newText
                        target.bounds = newBounds.cgRect
                        target.font = resolvedFont
                        target.fontColor = nsColor
                        target.shouldDisplay = true
                    }
                    replayedCount += 1
                }

            case .deletePages(let indices, _):
                let validDesc = indices.filter { $0 >= 0 && $0 < document.pageCount }.sorted(by: >)
                var removedAny = false
                for idx in validDesc where document.pageCount > 1 && idx < document.pageCount {
                    document.removePage(at: idx)
                    removedAny = true
                }
                if removedAny { replayedCount += 1 }

            case .restorePages(let pages):
                let sortedAsc = pages.sorted { $0.index < $1.index }
                var restoredAny = false
                for ref in sortedAsc {
                    if let restoredPage = DeletedPageVault.shared.loadPageSync(entryID: ref.vaultEntryID) {
                        let targetIdx = max(0, min(ref.index, document.pageCount))
                        document.insert(restoredPage, at: targetIdx)
                        restoredAny = true
                    }
                }
                if restoredAny { replayedCount += 1 }

            case .movePage(let from, let to):
                guard document.pageCount > 1,
                      from != to,
                      from >= 0 && from < document.pageCount,
                      to >= 0 && to < document.pageCount,
                      let page = document.page(at: from) else { continue }
                document.removePage(at: from)
                document.insert(page, at: to)
                replayedCount += 1
            }
        }

        return replayedCount
    }

    func migrateJournal(from oldURL: URL, to newURL: URL) {
        let oldClean = oldURL.standardizedFileURL
        let newClean = newURL.standardizedFileURL
        let oldKey = PDFProtectionStorage.fileKey(for: oldClean)
        let newKey = PDFProtectionStorage.fileKey(for: newClean)
        queue.async {
            guard var journal = self.loadJournalLocked(key: oldKey) else { return }
            self.journalsByKey.removeValue(forKey: oldKey)
            try? FileManager.default.removeItem(at: self.journalURL(forKey: oldKey))
            journal.filePath = newClean.path
            self.persistJournalLocked(journal, key: newKey)
        }
    }

    func stats() -> (journalCount: Int, totalBytes: Int64) {
        var count = 0
        var totalBytes: Int64 = 0
        queue.sync {
            let fm = FileManager.default
            guard let items = try? fm.contentsOfDirectory(
                at: PDFProtectionStorage.walDirectory,
                includingPropertiesForKeys: [.fileSizeKey],
                options: [.skipsHiddenFiles]
            ) else {
                return
            }
            for item in items where item.lastPathComponent.hasSuffix(".wal.json") {
                count += 1
                if let size = (try? item.resourceValues(forKeys: [.fileSizeKey]))?.fileSize {
                    totalBytes += Int64(size)
                }
            }
        }
        return (count, totalBytes)
    }

    func waitForPendingWrites() {
        queue.sync { }
    }
}

// MARK: - Silinen Sayfalar Kasası (Quota-Managed Deleted Page Vault)
struct DeletedPageVaultEntry: Identifiable, Codable, Equatable {
    let id: String
    var sourceFilePath: String
    var sourceFileName: String
    let originalPageIndex: Int
    let deletedAt: Date
    let fileSize: Int64
    let pageLabel: String?
    var isPendingUndoCleanup: Bool = false
}

final class DeletedPageVault: @unchecked Sendable {
    static let shared = DeletedPageVault()

    private let queue = DispatchQueue(label: "com.metinmeliksah.ExamPDF.PageVault", qos: .utility)
    private let retentionSeconds: TimeInterval = 30 * 24 * 3600
    private var maxQuotaBytes: Int64
    private var entries: [DeletedPageVaultEntry] = []

    private var indexURL: URL {
        PDFProtectionStorage.pageVaultDirectory.appendingPathComponent("index.json")
    }

    private func entryFileURL(for entryID: String) -> URL {
        PDFProtectionStorage.pageVaultDirectory.appendingPathComponent("\(entryID).pdf")
    }

    private init() {
        let savedMB = UserDefaults.standard.integer(forKey: "pageVaultQuotaMB")
        let effectiveMB = savedMB > 0 ? savedMB : 100
        self.maxQuotaBytes = Int64(effectiveMB) * 1024 * 1024
        PDFProtectionStorage.ensureDirectory(PDFProtectionStorage.pageVaultDirectory)

        if let data = try? Data(contentsOf: indexURL),
           let decoded = try? JSONDecoder().decode([DeletedPageVaultEntry].self, from: data) {
            self.entries = decoded
        }

        queue.async {
            self.pruneOrphanFilesLocked()
            self.enforceRetentionAndQuotaLocked(preservingID: nil)
            self.saveIndexLocked()
        }
    }

    private func saveIndexLocked() {
        if let data = try? JSONEncoder().encode(entries) {
            try? PDFProtectionStorage.writeDataAtomically(data, to: indexURL)
        }
    }

    private func notifyChanged() {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .deletedPageVaultDidChange, object: nil)
        }
    }

    private func pruneOrphanFilesLocked() {
        let fm = FileManager.default
        let trackedIDs = Set(entries.map(\.id))
        guard let items = try? fm.contentsOfDirectory(
            at: PDFProtectionStorage.pageVaultDirectory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return
        }
        for item in items where item.pathExtension.lowercased() == "pdf" {
            let id = item.deletingPathExtension().lastPathComponent
            if !trackedIDs.contains(id) {
                try? fm.removeItem(at: item)
            }
        }
        entries.removeAll { !fm.fileExists(atPath: entryFileURL(for: $0.id).path) }
    }

    private func enforceRetentionAndQuotaLocked(preservingID: String?) {
        let fm = FileManager.default
        let now = Date()

        // 1. 30 günü aşan öğeleri temizle
        entries.removeAll { entry in
            guard entry.id != preservingID, !entry.isPendingUndoCleanup else { return false }
            if now.timeIntervalSince(entry.deletedAt) > retentionSeconds {
                try? fm.removeItem(at: entryFileURL(for: entry.id))
                return true
            }
            return false
        }

        // 2. Kota aşılıyorsa en eskiden başlayarak (FIFO) temizle
        var totalBytes = entries.reduce(Int64(0)) { $0 + $1.fileSize }
        if totalBytes > maxQuotaBytes {
            let oldestFirst = entries.sorted { $0.deletedAt < $1.deletedAt }
            for candidate in oldestFirst {
                if totalBytes <= maxQuotaBytes { break }
                if candidate.id == preservingID || candidate.isPendingUndoCleanup { continue }
                try? fm.removeItem(at: entryFileURL(for: candidate.id))
                entries.removeAll { $0.id == candidate.id }
                totalBytes -= candidate.fileSize
            }
        }
    }

    func updateMaxQuotaMB(_ mb: Int) {
        let effectiveMB = max(10, mb)
        queue.async {
            self.maxQuotaBytes = Int64(effectiveMB) * 1024 * 1024
            self.enforceRetentionAndQuotaLocked(preservingID: nil)
            self.saveIndexLocked()
            self.notifyChanged()
        }
    }

    /// Silinen tek sayfayı yalnızca o sayfanın verisi olarak kasaya arşivler.
    @discardableResult
    func archivePage(data: Data, sourceURL: URL, originalPageIndex: Int, pageLabel: String?) -> String {
        let cleanURL = sourceURL.standardizedFileURL
        let entryID = UUID().uuidString
        queue.async {
            let targetFile = self.entryFileURL(for: entryID)
            do {
                try PDFProtectionStorage.writeDataAtomically(data, to: targetFile)
            } catch {
                return
            }
            let entry = DeletedPageVaultEntry(
                id: entryID,
                sourceFilePath: cleanURL.path,
                sourceFileName: cleanURL.lastPathComponent,
                originalPageIndex: originalPageIndex,
                deletedAt: Date(),
                fileSize: Int64(data.count),
                pageLabel: pageLabel,
                isPendingUndoCleanup: false
            )
            self.entries.append(entry)
            self.enforceRetentionAndQuotaLocked(preservingID: entryID)
            self.saveIndexLocked()
            self.notifyChanged()
        }
        return entryID
    }

    /// ⌘Z ile geri alınan sayfanın kasa kaydını geçici olarak gizler; dosya WAL checkpoint'ine kadar diske tutulur.
    func setPendingUndoCleanup(_ pending: Bool, forIDs ids: [String]) {
        guard !ids.isEmpty else { return }
        let idSet = Set(ids)
        queue.async {
            var changed = false
            for idx in self.entries.indices where idSet.contains(self.entries[idx].id) {
                if self.entries[idx].isPendingUndoCleanup != pending {
                    self.entries[idx].isPendingUndoCleanup = pending
                    changed = true
                }
            }
            if changed {
                self.saveIndexLocked()
                self.notifyChanged()
            }
        }
    }

    /// Kayıt kesinleştikten sonra geri alınmış sayfa kalıntılarını diskten temizler.
    func purgePendingUndoCleanup(for url: URL) {
        let cleanPath = url.standardizedFileURL.path
        queue.async {
            let fm = FileManager.default
            var changed = false
            self.entries.removeAll { entry in
                if entry.sourceFilePath == cleanPath && entry.isPendingUndoCleanup {
                    try? fm.removeItem(at: self.entryFileURL(for: entry.id))
                    changed = true
                    return true
                }
                return false
            }
            if changed {
                self.saveIndexLocked()
                self.notifyChanged()
            }
        }
    }

    func visibleEntries(for url: URL) -> [DeletedPageVaultEntry] {
        let cleanPath = url.standardizedFileURL.path
        var result: [DeletedPageVaultEntry] = []
        queue.sync {
            result = self.entries
                .filter { $0.sourceFilePath == cleanPath && !$0.isPendingUndoCleanup }
                .sorted { $0.deletedAt > $1.deletedAt }
        }
        return result
    }

    func loadPageSync(entryID: String) -> PDFPage? {
        var page: PDFPage?
        queue.sync {
            let fileURL = self.entryFileURL(for: entryID)
            guard FileManager.default.fileExists(atPath: fileURL.path),
                  let data = try? Data(contentsOf: fileURL),
                  let doc = PDFDocument(data: data) else {
                return
            }
            page = doc.page(at: 0)
        }
        return page
    }

    func loadThumbnail(entryID: String, size: CGSize) -> NSImage? {
        var image: NSImage?
        queue.sync {
            let fileURL = self.entryFileURL(for: entryID)
            guard FileManager.default.fileExists(atPath: fileURL.path),
                  let data = try? Data(contentsOf: fileURL),
                  let doc = PDFDocument(data: data),
                  let page = doc.page(at: 0) else {
                return
            }
            image = page.thumbnail(of: size, for: .cropBox)
        }
        return image
    }

    func deleteEntryPermanently(id: String) {
        queue.async {
            try? FileManager.default.removeItem(at: self.entryFileURL(for: id))
            let before = self.entries.count
            self.entries.removeAll { $0.id == id }
            if self.entries.count != before {
                self.saveIndexLocked()
                self.notifyChanged()
            }
        }
    }

    func clearAll() {
        queue.async {
            let fm = FileManager.default
            for entry in self.entries {
                try? fm.removeItem(at: self.entryFileURL(for: entry.id))
            }
            self.entries.removeAll()
            self.saveIndexLocked()
            self.notifyChanged()
        }
    }

    func migrateEntries(from oldURL: URL, to newURL: URL) {
        let oldPath = oldURL.standardizedFileURL.path
        let newClean = newURL.standardizedFileURL
        queue.async {
            var changed = false
            for idx in self.entries.indices where self.entries[idx].sourceFilePath == oldPath {
                self.entries[idx].sourceFilePath = newClean.path
                self.entries[idx].sourceFileName = newClean.lastPathComponent
                changed = true
            }
            if changed {
                self.saveIndexLocked()
                self.notifyChanged()
            }
        }
    }

    func stats() -> (entryCount: Int, totalBytes: Int64, quotaBytes: Int64) {
        var result: (Int, Int64, Int64) = (0, 0, 0)
        queue.sync {
            let visible = self.entries.filter { !$0.isPendingUndoCleanup }
            let bytes = visible.reduce(Int64(0)) { $0 + $1.fileSize }
            result = (visible.count, bytes, self.maxQuotaBytes)
        }
        return result
    }

    func waitForPendingOperations() {
        queue.sync { }
    }
}

// MARK: - Evrensel Vektörel PDF İşleme (Flattening / Üstüne Kaydet)
enum PDFPageFlattener {
    private static let interactiveTypes: Set<String> = ["Link", "Widget", "Popup"]
    private static let markupTypes: Set<String> = [
        "Ink", "FreeText", "Highlight", "Underline", "StrikeOut",
        "Line", "Square", "Circle", "Stamp", "Polygon", "PolyLine", "Text"
    ]

    static func isFlattenableMarkup(_ annotation: PDFAnnotation) -> Bool {
        guard annotation.shouldDisplay else { return false }
        if annotation is DrawingAnnotation || annotation is CustomTextAnnotation {
            return true
        }
        let rawType = annotation.type ?? ""
        let cleanType = rawType.hasPrefix("/") ? String(rawType.dropFirst()) : rawType
        if interactiveTypes.contains(cleanType) {
            return false
        }
        return markupTypes.contains(cleanType)
    }

    static func flattenPageVectorData(_ page: PDFPage) -> (data: Data, rotation: Int)? {
        guard let cgPage = page.pageRef else { return nil }
        var mediaBox = page.bounds(for: .mediaBox)
        let cropBox = page.bounds(for: .cropBox)
        let rotation = page.rotation

        guard mediaBox.width > 0 && mediaBox.height > 0 else { return nil }

        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            return nil
        }

        var pageInfo: [CFString: Any] = [
            kCGPDFContextMediaBox: Data(bytes: &mediaBox, count: MemoryLayout<CGRect>.size)
        ]
        var mutableCrop = cropBox
        if cropBox != mediaBox && cropBox.width > 0 && cropBox.height > 0 {
            pageInfo[kCGPDFContextCropBox] = Data(bytes: &mutableCrop, count: MemoryLayout<CGRect>.size)
        }

        ctx.beginPDFPage(pageInfo as CFDictionary)
        ctx.saveGState()
        ctx.drawPDFPage(cgPage)
        ctx.restoreGState()

        for ann in page.annotations where isFlattenableMarkup(ann) {
            ctx.saveGState()
            ann.draw(with: .mediaBox, in: ctx)
            ctx.restoreGState()
        }

        ctx.endPDFPage()
        ctx.closePDF()

        return (data as Data, rotation)
    }

    /// Canlı belgedeki çizim/metin katmanını bozmadan, yalnızca üzerinde çizim veya metin bulunan sayfaları
    /// vektörel olarak sayfa içeriğine gömen bağımsız bir PDFDocument kopyası üretir.
    @MainActor
    static func makeFlattenedExportDocument(from liveDocument: PDFDocument) -> PDFDocument {
        let count = liveDocument.pageCount
        guard count > 0 else { return liveDocument }

        var dirtyIndices: [Int] = []
        for idx in 0..<count {
            if let page = liveDocument.page(at: idx),
               page.annotations.contains(where: isFlattenableMarkup) {
                dirtyIndices.append(idx)
            }
        }
        guard !dirtyIndices.isEmpty else {
            return liveDocument
        }

        var flattenedMap: [Int: (data: Data, rotation: Int)] = [:]
        flattenedMap.reserveCapacity(dirtyIndices.count)
        for idx in dirtyIndices {
            autoreleasepool {
                if let page = liveDocument.page(at: idx),
                   let flat = flattenPageVectorData(page) {
                    flattenedMap[idx] = flat
                }
            }
        }

        guard !flattenedMap.isEmpty,
              let exportDoc = liveDocument.copy() as? PDFDocument else {
            return liveDocument
        }

        var pageReplacements: [ObjectIdentifier: PDFPage] = [:]
        for idx in dirtyIndices {
            guard let (data, rotation) = flattenedMap[idx],
                  idx < exportDoc.pageCount,
                  let oldPage = exportDoc.page(at: idx),
                  let flatDoc = PDFDocument(data: data),
                  let flatPage = flatDoc.page(at: 0) else {
                continue
            }

            flatPage.rotation = rotation
            for ann in oldPage.annotations where !isFlattenableMarkup(ann) {
                let preserved = (ann.copy() as? PDFAnnotation) ?? ann
                flatPage.addAnnotation(preserved)
            }

            exportDoc.removePage(at: idx)
            exportDoc.insert(flatPage, at: idx)
            pageReplacements[ObjectIdentifier(oldPage)] = flatPage
        }

        if !pageReplacements.isEmpty, let rootOutline = exportDoc.outlineRoot {
            rebindOutline(rootOutline, replacements: pageReplacements)
        }

        return exportDoc
    }

    private static func rebindOutline(_ item: PDFOutline, replacements: [ObjectIdentifier: PDFPage]) {
        if let dest = item.destination,
           let oldPage = dest.page,
           let newPage = replacements[ObjectIdentifier(oldPage)] {
            item.destination = PDFDestination(page: newPage, at: dest.point)
        }
        for i in 0..<item.numberOfChildren {
            if let child = item.child(at: i) {
                rebindOutline(child, replacements: replacements)
            }
        }
    }
}
