import SwiftUI
import PDFKit
import AppKit

// MARK: - Drawing Stroke Helper for Variable Width & Pressure
enum DrawingStrokeHelper {
    static func calcStrokeWidth(baseWidth: CGFloat, pressure: CGFloat, exponent: CGFloat = 1.0) -> CGFloat {
        let clampedP = min(max(pressure, 0.15), 1.0)
        let curvedP = pow(clampedP, exponent * 0.65)
        let factor = 0.65 + 0.85 * curvedP
        return max(1.2, baseWidth * factor)
    }

    static func drawVariableWidth(in context: CGContext, points: [CGPoint], widths: [CGFloat]) {
        guard points.count >= 2, widths.count == points.count else { return }

        for i in 0..<points.count - 1 {
            let p0 = points[i]
            let p1 = points[i + 1]
            let segWidth = (widths[i] + widths[i + 1]) * 0.5

            context.setLineWidth(segWidth)
            context.beginPath()
            context.move(to: p0)
            context.addLine(to: p1)
            context.strokePath()
        }
    }
}

// MARK: - Custom Drawing Annotation
class DrawingAnnotation: PDFAnnotation {
    var walID: String = UUID().uuidString
    var rawPoints: [CGPoint] = []        // in page coordinates (backward compatible / first stroke)
    var allStrokes: [[CGPoint]] = []     // all strokes in page coordinates (highlighter merges multiple strokes)
    var rawPressures: [CGFloat] = []     // pressure factors for each point
    var strokeColor: NSColor = .red
    var strokeWidth: CGFloat = 3
    var isHighlighter: Bool = false
    var pressureExponent: CGFloat = 1.0

    var effectiveStrokes: [[CGPoint]] {
        get {
            if !allStrokes.isEmpty {
                return allStrokes
            }
            return rawPoints.count >= 2 ? [rawPoints] : []
        }
        set {
            allStrokes = newValue
            if let first = newValue.first {
                rawPoints = first
            } else {
                rawPoints = []
            }
        }
    }

    override init(bounds: CGRect, forType type: PDFAnnotationSubtype, withProperties properties: [AnyHashable : Any]?) {
        super.init(bounds: bounds, forType: type, withProperties: properties)
        self.shouldPrint = true
        self.shouldDisplay = true
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    func clone() -> DrawingAnnotation {
        let copy = DrawingAnnotation(bounds: bounds, forType: .ink, withProperties: nil)
        copy.walID = self.walID
        copy.rawPoints = self.rawPoints
        copy.allStrokes = self.allStrokes
        copy.rawPressures = self.rawPressures
        copy.strokeColor = self.strokeColor
        copy.strokeWidth = self.strokeWidth
        copy.isHighlighter = self.isHighlighter
        copy.pressureExponent = self.pressureExponent
        copy.color = self.color

        let border = PDFBorder()
        border.lineWidth = self.strokeWidth
        copy.border = border

        for p in self.paths ?? [] {
            copy.add(p)
        }
        copy.shouldDisplay = true
        copy.shouldPrint = true
        return copy
    }

    func recomputeBounds() {
        let allPts = effectiveStrokes.flatMap { $0 }
        guard !allPts.isEmpty else { return }
        let pad = strokeWidth * 2.0 + 8
        let xs = allPts.map(\.x); let ys = allPts.map(\.y)
        guard let minX = xs.min(), let maxX = xs.max(),
              let minY = ys.min(), let maxY = ys.max() else { return }
        self.bounds = CGRect(
            x: minX - pad,
            y: minY - pad,
            width: max(maxX - minX + pad * 2, 8),
            height: max(maxY - minY + pad * 2, 8)
        )
    }

    func rebuildPDFKitPaths() {
        let origin = bounds.origin
        for p in self.paths ?? [] {
            self.remove(p)
        }
        for stroke in effectiveStrokes {
            guard stroke.count >= 2 else { continue }
            let p = NSBezierPath()
            p.lineWidth = strokeWidth
            p.lineCapStyle = .round
            p.lineJoinStyle = .round
            p.move(to: CGPoint(x: stroke[0].x - origin.x, y: stroke[0].y - origin.y))
            for pt in stroke.dropFirst() {
                p.line(to: CGPoint(x: pt.x - origin.x, y: pt.y - origin.y))
            }
            self.add(p)
        }
    }

    override func draw(with box: PDFDisplayBox, in context: CGContext) {
        let strokes = effectiveStrokes
        guard !strokes.isEmpty else {
            super.draw(with: box, in: context)
            return
        }

        context.saveGState()

        if isHighlighter {
            // Fosforlu Kalem (Highlighter):
            // Tek bir şeffaflık katmanı (transparency layer) içerisinde %100 opak renkle çizilir.
            // Bu sayede aynı yerin üzerinden defalarca geçilse, çizgiler birbiriyle çakışsa veya
            // zikzaklar yapılsa dahi katman içinde renk tek ve pürüzsüz kalır.
            // Katman kapatılırken PDF sayfasına Multiply (Çarpma) modunda ve tek seferde 0.35 opaklıkla uygulanır.
            // Asla kat kat koyulaşmaz, alttaki metinleri kirletmez ve karartmaz!
            context.setBlendMode(.multiply)
            context.setAlpha(0.35)
            context.beginTransparencyLayer(auxiliaryInfo: nil)

            context.setStrokeColor(strokeColor.cgColor)
            context.setFillColor(strokeColor.cgColor)
            context.setLineWidth(strokeWidth)
            context.setLineCap(.round)
            context.setLineJoin(.round)

            for stroke in strokes {
                guard stroke.count >= 2 else { continue }
                context.beginPath()
                context.move(to: stroke[0])
                for i in 1..<stroke.count {
                    context.addLine(to: stroke[i])
                }
                context.strokePath()
            }

            context.endTransparencyLayer()
        } else {
            let color = strokeColor
            context.setStrokeColor(color.cgColor)
            context.setFillColor(color.cgColor)
            context.setLineWidth(strokeWidth)
            context.setLineCap(.round)
            context.setLineJoin(.round)

            let hasVariablePressure = rawPressures.count == rawPoints.count &&
                rawPressures.contains(where: { abs($0 - 1.0) > 0.05 && $0 > 0.0 })

            if hasVariablePressure {
                let widths = rawPressures.map { p in
                    DrawingStrokeHelper.calcStrokeWidth(baseWidth: strokeWidth, pressure: p, exponent: pressureExponent)
                }
                DrawingStrokeHelper.drawVariableWidth(in: context, points: rawPoints, widths: widths)
            } else {
                for stroke in strokes {
                    guard stroke.count >= 2 else { continue }
                    context.beginPath()
                    context.move(to: stroke[0])
                    for i in 1..<stroke.count {
                        context.addLine(to: stroke[i])
                    }
                    context.strokePath()
                }
            }
        }

        context.restoreGState()
    }

    func hitTest(pagePoint: CGPoint, radius: CGFloat) -> Bool {
        let expanded = bounds.insetBy(dx: -radius, dy: -radius)
        guard expanded.contains(pagePoint) else { return false }

        let r2 = radius * radius
        for stroke in effectiveStrokes {
            for pt in stroke {
                let dx = pt.x - pagePoint.x
                let dy = pt.y - pagePoint.y
                if dx * dx + dy * dy <= r2 {
                    return true
                }
            }
        }
        return false
    }

    /// Çoklu çizgiye sahip (birleştirilmiş) fosforlu kalemden sadece silginin dokunduğu çizgiyi çıkarır
    func removingStrokes(at pagePoint: CGPoint, radius: CGFloat) -> [[CGPoint]] {
        let r2 = radius * radius
        return effectiveStrokes.filter { stroke in
            for pt in stroke {
                let dx = pt.x - pagePoint.x
                let dy = pt.y - pagePoint.y
                if dx * dx + dy * dy <= r2 {
                    return false
                }
            }
            return true
        }
    }
}

// MARK: - Text Background Mode
enum TextBackgroundMode: String, CaseIterable {
    case white = "Beyaz (Kapatıcı)"
    case clear = "Saydam"
    case yellow = "Sarı Not"

    var nsColor: NSColor {
        switch self {
        case .white: return .white
        case .clear: return .clear
        case .yellow: return NSColor(calibratedRed: 1.0, green: 0.96, blue: 0.72, alpha: 1.0)
        }
    }

    var previewColor: Color {
        switch self {
        case .white: return .white
        case .clear: return Color.primary.opacity(0.05)
        case .yellow: return Color(red: 1.0, green: 0.96, blue: 0.72)
        }
    }
}

// MARK: - Font Resolution Helper
func resolveFont(name: String, size: CGFloat) -> NSFont {
    if let f = NSFont(name: name, size: size) { return f }
    var clean = name
    if let plusIdx = clean.firstIndex(of: "+") {
        clean = String(clean[clean.index(after: plusIdx)...])
    }
    if let f = NSFont(name: clean, size: size) { return f }

    var family = clean
    for suffix in ["MT", "PSMT", "PS", "-Roman", "-Regular"] {
        if family.hasSuffix(suffix) {
            family = String(family.dropLast(suffix.count))
            break
        }
    }
    if let f = NSFont(name: family, size: size) { return f }

    let lower = clean.lowercased()
    let isBold = lower.contains("bold") || lower.contains("heavy") || lower.contains("black") || lower.contains("w6") || lower.contains("w7")
    let isItalic = lower.contains("italic") || lower.contains("oblique")

    var baseFont = NSFont.systemFont(ofSize: size)
    if lower.contains("times") || lower.contains("serif") || lower.contains("georgia") {
        baseFont = NSFont(name: "Times New Roman", size: size) ?? baseFont
    } else if lower.contains("courier") || lower.contains("mono") || lower.contains("menlo") {
        baseFont = NSFont(name: "Courier", size: size) ?? baseFont
    } else if lower.contains("arial") {
        baseFont = NSFont(name: "Arial", size: size) ?? baseFont
    } else if lower.contains("helvetica") || lower.contains("sans") {
        baseFont = NSFont(name: "Helvetica", size: size) ?? baseFont
    }

    var traits: NSFontDescriptor.SymbolicTraits = []
    if isBold { traits.insert(.bold) }
    if isItalic { traits.insert(.italic) }
    if !traits.isEmpty {
        let desc = baseFont.fontDescriptor.withSymbolicTraits(traits)
        return NSFont(descriptor: desc, size: size) ?? baseFont
    }
    return baseFont
}

// MARK: - Custom Text Annotation
class CustomTextAnnotation: PDFAnnotation {
    var walID: String = UUID().uuidString
    var rawText: String = ""
    var textFont: NSFont = NSFont.systemFont(ofSize: 14)
    var textColor: NSColor = .black
    var textBackgroundColor: NSColor = .clear
    var isPdfReplacement: Bool = false
    var originalPdfText: String?
    var originalBounds: CGRect = .zero

    init(bounds: CGRect,
         text: String,
         font: NSFont,
         textColor: NSColor,
         backgroundColor: NSColor,
         isPdfReplacement: Bool = false,
         originalPdfText: String? = nil,
         originalBounds: CGRect? = nil) {
        self.rawText = text
        self.textFont = font
        self.textColor = textColor
        self.textBackgroundColor = backgroundColor
        self.isPdfReplacement = isPdfReplacement
        self.originalPdfText = originalPdfText
        self.originalBounds = originalBounds ?? bounds
        super.init(bounds: bounds, forType: .freeText, withProperties: nil)
        self.contents = text
        self.font = font
        self.fontColor = textColor
        self.color = backgroundColor
        self.shouldDisplay = true
        self.shouldPrint = true

        let border = PDFBorder()
        border.lineWidth = 0
        self.border = border
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    override func draw(with box: PDFDisplayBox, in context: CGContext) {
        context.saveGState()

        // 1. Arka plan
        if isPdfReplacement {
            // Orijinal PDF metninin üstünü temiz beyazla kapat
            context.setFillColor(NSColor.white.cgColor)
            let eraseRect = originalBounds.union(bounds).insetBy(dx: -0.5, dy: -0.5)
            context.fill(eraseRect)
        } else if textBackgroundColor != .clear {
            context.setFillColor(textBackgroundColor.cgColor)
            context.fill(bounds)
        }

        // Metin boşsa sadece kapatıcı arka planı çiz (silme durumu)
        guard !rawText.isEmpty else {
            context.restoreGState()
            return
        }

        // 2. Metni CoreText ile orijinal satır taban çizgisine çiz
        let lines = rawText.components(separatedBy: "\n")
        let descent = abs(textFont.descender)

        if lines.count == 1 {
            let baseLineY = (originalBounds.height > 0 ? originalBounds.minY : bounds.minY) + descent
            let attrStr = NSAttributedString(string: lines[0], attributes: [
                .font: textFont,
                .foregroundColor: textColor
            ])
            let ctLine = CTLineCreateWithAttributedString(attrStr)
            context.textPosition = CGPoint(x: bounds.origin.x, y: baseLineY)
            CTLineDraw(ctLine, context)
        } else {
            let totalLines = CGFloat(lines.count)
            let singleLineH = bounds.height / totalLines
            for (idx, lineStr) in lines.enumerated() {
                guard !lineStr.isEmpty else { continue }
                let attrStr = NSAttributedString(string: lineStr, attributes: [
                    .font: textFont,
                    .foregroundColor: textColor
                ])
                let ctLine = CTLineCreateWithAttributedString(attrStr)
                let yPos = (bounds.maxY - CGFloat(idx + 1) * singleLineH) + descent
                context.textPosition = CGPoint(x: bounds.origin.x, y: yPos)
                CTLineDraw(ctLine, context)
            }
        }

        context.restoreGState()
    }
}

// MARK: - Zero Padding Text Field (Tam piksel hizalama için)
final class ZeroPaddingTextFieldCell: NSTextFieldCell {
    override func drawingRect(forBounds rect: NSRect) -> NSRect { rect }
    override func titleRect(forBounds rect: NSRect) -> NSRect { rect }
}

final class ZeroPaddingTextField: NSTextField {
    override var acceptsFirstResponder: Bool { true }
}

// MARK: - Live Text Box View
final class LiveTextBoxView: NSView, NSTextFieldDelegate {
    enum Mode {
        case editing
        case selected
    }

    weak var pdfView: AnnotatablePDFView?
    let page: PDFPage
    let pageIndex: Int
    var targetAnnotation: PDFAnnotation?
    var targetPdfTextLine: (originalText: String, bounds: CGRect)?

    var pageBounds: CGRect
    var initialPageBounds: CGRect
    var initialText: String

    var textFont: NSFont
    var textColor: NSColor
    var textBackgroundColor: NSColor
    var isPdfReplacement: Bool

    private(set) var mode: Mode = .editing

    // Subviews
    let contentView = TextBoxContentView()
    let textField = ZeroPaddingTextField()
    let pillBar = PillBarView()

    // Drag state
    private var isDragging = false
    private var dragStartMouseWindow: NSPoint = .zero
    private var dragStartOrigin: NSPoint = .zero

    init(pdfView: AnnotatablePDFView,
         page: PDFPage,
         pageIndex: Int,
         targetAnnotation: PDFAnnotation?,
         targetPdfTextLine: (originalText: String, bounds: CGRect)?,
         initialBounds: CGRect,
         initialText: String,
         font: NSFont,
         textColor: NSColor,
         backgroundColor: NSColor,
         isPdfReplacement: Bool,
         initialMode: Mode) {
        self.pdfView = pdfView
        self.page = page
        self.pageIndex = pageIndex
        self.targetAnnotation = targetAnnotation
        self.targetPdfTextLine = targetPdfTextLine
        self.pageBounds = initialBounds
        self.initialPageBounds = initialBounds
        self.initialText = initialText
        self.textFont = font
        self.textColor = textColor
        self.textBackgroundColor = backgroundColor
        self.isPdfReplacement = isPdfReplacement
        self.mode = initialMode

        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false

        setupContentView()
        setupTextField()
        setupPillBar()

        setMode(initialMode)
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setupContentView() {
        contentView.textBox = self
        contentView.wantsLayer = true
        contentView.layer?.masksToBounds = true
        contentView.layer?.cornerRadius = (isPdfReplacement || textBackgroundColor == .clear) ? 0 : 3
        updateBackground()
        addSubview(contentView)
    }

    private func updateBackground() {
        if isPdfReplacement {
            contentView.layer?.backgroundColor = NSColor.white.cgColor
        } else if textBackgroundColor != .clear {
            contentView.layer?.backgroundColor = textBackgroundColor.cgColor
        } else {
            contentView.layer?.backgroundColor = NSColor.clear.cgColor
        }
    }

    private func setupTextField() {
        let cell = ZeroPaddingTextFieldCell(textCell: initialText)
        cell.isBordered = false
        cell.isScrollable = false
        cell.wraps = true
        cell.focusRingType = .none
        textField.cell = cell

        textField.stringValue = initialText
        textField.font = textFont
        textField.textColor = textColor
        textField.placeholderString = isPdfReplacement ? "" : "Metin yazın…"
        textField.isBordered = false
        textField.drawsBackground = false
        textField.focusRingType = .none
        textField.lineBreakMode = .byWordWrapping
        textField.autoresizingMask = [.width, .height]
        textField.delegate = self
        contentView.addSubview(textField)
    }

    private func setupPillBar() {
        pillBar.textBox = self
        addSubview(pillBar)
    }

    override func layout() {
        super.layout()
        if isPdfReplacement {
            textField.frame = contentView.bounds
        } else {
            textField.frame = contentView.bounds.insetBy(dx: 2, dy: 1)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        let cr = contentView.frame

        if isPdfReplacement && mode == .editing {
            let borderPath = NSBezierPath(rect: cr.insetBy(dx: -0.5, dy: -0.5))
            NSColor.controlAccentColor.withAlphaComponent(0.85).setStroke()
            borderPath.lineWidth = 1.0
            let dashes: [CGFloat] = [3.0, 2.0]
            borderPath.setLineDash(dashes, count: 2, phase: 0)
            borderPath.stroke()
            return
        }

        let borderPath = NSBezierPath(roundedRect: cr.insetBy(dx: -1.5, dy: -1.5), xRadius: 4, yRadius: 4)
        NSColor.controlAccentColor.setStroke()
        borderPath.lineWidth = 1.5
        let dashes: [CGFloat] = [4.0, 3.0]
        borderPath.setLineDash(dashes, count: 2, phase: 0)
        borderPath.stroke()

        if mode == .selected {
            let dotRadius: CGFloat = 3.5
            let corners: [CGPoint] = [
                CGPoint(x: cr.minX - 1.5, y: cr.minY - 1.5),
                CGPoint(x: cr.maxX + 1.5, y: cr.minY - 1.5),
                CGPoint(x: cr.minX - 1.5, y: cr.maxY + 1.5),
                CGPoint(x: cr.maxX + 1.5, y: cr.maxY + 1.5)
            ]
            for pt in corners {
                let dotRect = NSRect(x: pt.x - dotRadius, y: pt.y - dotRadius, width: dotRadius * 2, height: dotRadius * 2)
                let dotPath = NSBezierPath(ovalIn: dotRect)
                NSColor.white.setFill()
                dotPath.fill()
                NSColor.controlAccentColor.setStroke()
                dotPath.lineWidth = 1.5
                dotPath.stroke()
            }
        }
    }

    func updateLayout(contentFrame: NSRect) {
        guard let pv = pdfView else { return }
        let margin: CGFloat = (isPdfReplacement && mode == .editing) ? 0 : 4
        let showPill = (mode == .selected) || (!isPdfReplacement && mode == .editing)
        let barH: CGFloat = showPill ? 20 : 0
        let barGap: CGFloat = showPill ? 3 : 0
        let minBarW: CGFloat = 108

        let barW = max(min(contentFrame.width, 140), minBarW)
        let totalW = max(contentFrame.width, showPill ? barW : contentFrame.width) + margin * 2
        let totalH = contentFrame.height + margin * 2 + barGap + barH

        let fitsAbove = (contentFrame.maxY + barGap + barH + 4) < (pv.bounds.height - 52)

        let originX = contentFrame.minX - margin
        let originY = fitsAbove ? (contentFrame.minY - margin) : (contentFrame.minY - barGap - barH - margin)

        self.frame = NSRect(x: originX, y: originY, width: totalW, height: totalH)

        let contentY = fitsAbove ? margin : (margin + barH + barGap)
        contentView.frame = NSRect(x: margin, y: contentY, width: contentFrame.width, height: contentFrame.height)
        if isPdfReplacement {
            textField.frame = contentView.bounds
        } else {
            textField.frame = contentView.bounds.insetBy(dx: 2, dy: 1)
        }

        if showPill {
            let barY = fitsAbove ? (contentY + contentFrame.height + barGap) : margin
            pillBar.frame = NSRect(x: margin, y: barY, width: barW, height: barH)
            pillBar.isHidden = false
        } else {
            pillBar.isHidden = true
        }

        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }

    func updateFrameFromPageBounds() {
        guard let pv = pdfView else { return }
        let contentInPv = pv.convert(pageBounds, from: page)
        updateLayout(contentFrame: contentInPv)
    }

    func autoResize() {
        guard let pv = pdfView else { return }
        let text = textField.stringValue
        let sample = text.isEmpty ? (isPdfReplacement ? " " : "Metin yazın…") : text

        let attrs: [NSAttributedString.Key: Any] = [.font: textFont]
        let str = NSAttributedString(string: sample, attributes: attrs)
        let measured = str.size()

        let lines = max(text.components(separatedBy: "\n").count, 1)

        if isPdfReplacement && lines == 1 {
            // Orijinal PDF metni tek satırsa: Y ve yükseklik kesinlikle sabit kalır,
            // sadece yazılan metin orijinalinden uzunsa sağa doğru genişler.
            let neededW = max(measured.width + 4, initialPageBounds.width)
            let newPageBounds = CGRect(
                x: initialPageBounds.origin.x,
                y: initialPageBounds.origin.y,
                width: neededW,
                height: initialPageBounds.height
            )
            self.pageBounds = newPageBounds
            let newContentInPv = pv.convert(newPageBounds, from: page)
            updateLayout(contentFrame: newContentInPv)
            return
        }

        let singleLineH = max(initialPageBounds.height, textFont.pointSize * 1.2)
        let neededH = max(CGFloat(lines) * singleLineH, initialPageBounds.height)
        let neededW = max(measured.width + 8, initialPageBounds.width)

        let newPageBounds = CGRect(
            x: pageBounds.origin.x,
            y: initialPageBounds.maxY - neededH,
            width: neededW,
            height: neededH
        )

        self.pageBounds = newPageBounds
        let newContentInPv = pv.convert(newPageBounds, from: page)
        updateLayout(contentFrame: newContentInPv)
    }

    func startDragging(with event: NSEvent) {
        isDragging = true
        dragStartMouseWindow = event.locationInWindow
        dragStartOrigin = self.frame.origin
        NSCursor.closedHand.set()
    }

    func continueDragging(with event: NSEvent) {
        guard isDragging, let pv = pdfView else { return }
        let curWindow = event.locationInWindow
        let dx = curWindow.x - dragStartMouseWindow.x
        let dy = curWindow.y - dragStartMouseWindow.y
        self.frame.origin = CGPoint(
            x: dragStartOrigin.x + dx,
            y: dragStartOrigin.y + dy
        )

        let contentInPv = NSRect(
            x: self.frame.minX + contentView.frame.minX,
            y: self.frame.minY + contentView.frame.minY,
            width: contentView.frame.width,
            height: contentView.frame.height
        )
        self.pageBounds = pv.convert(contentInPv, to: page)

        NSCursor.closedHand.set()
        needsDisplay = true
    }

    func endDragging(with event: NSEvent) {
        guard isDragging else { return }
        isDragging = false
        NSCursor.openHand.set()

        if let pv = pdfView {
            let contentInPv = NSRect(
                x: self.frame.minX + contentView.frame.minX,
                y: self.frame.minY + contentView.frame.minY,
                width: contentView.frame.width,
                height: contentView.frame.height
            )
            self.pageBounds = pv.convert(contentInPv, to: page)

            if let ann = targetAnnotation {
                ann.bounds = self.pageBounds
                if let vm = pv.coordinator?.viewModel, pageBounds != initialPageBounds {
                    vm.recordMove(annotation: ann, oldBounds: initialPageBounds, newBounds: pageBounds, pageIndex: pageIndex)
                    initialPageBounds = pageBounds
                    vm.scheduleSave()
                }
            }
        }
    }

    func setMode(_ newMode: Mode) {
        self.mode = newMode
        pillBar.updateMode(isEditing: newMode == .editing)
        switch newMode {
        case .editing:
            textField.isEditable = true
            textField.isSelectable = true
            window?.makeFirstResponder(textField)
            textField.selectText(nil)
        case .selected:
            textField.isEditable = false
            textField.isSelectable = false
            window?.makeFirstResponder(self)
        }
        updateFrameFromPageBounds()
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
        window?.invalidateCursorRects(for: pillBar)
        window?.invalidateCursorRects(for: contentView)
    }

    func activateFocus(in window: NSWindow?) {
        if mode == .editing {
            window?.makeFirstResponder(textField)
            textField.selectText(nil)
        } else {
            window?.makeFirstResponder(self)
        }
    }

    func applyStyle(font: NSFont, textColor: NSColor, backgroundColor: NSColor) {
        self.textFont = font
        self.textColor = textColor
        if !isPdfReplacement {
            self.textBackgroundColor = backgroundColor
        }

        self.textField.font = font
        self.textField.textColor = textColor
        updateBackground()
        self.autoResize()
        self.needsDisplay = true
    }

    func controlTextDidChange(_ obj: Notification) {
        autoResize()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            if NSEvent.modifierFlags.contains(.shift) || NSEvent.modifierFlags.contains(.option) {
                textView.insertNewlineIgnoringFieldEditor(nil)
                autoResize()
                return true
            } else {
                // Enter -> Doğrudan kaydet ve bitir
                pdfView?.dismissActiveTextBox(commit: true)
                return true
            }
        } else if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            pdfView?.dismissActiveTextBox(commit: false)
            return true
        }
        return false
    }

    override var acceptsFirstResponder: Bool { return true }

    override func keyDown(with event: NSEvent) {
        guard mode == .selected else {
            super.keyDown(with: event)
            return
        }
        // Delete veya Backspace
        if event.keyCode == 51 || event.charactersIgnoringModifiers == String(UnicodeScalar(NSDeleteCharacter)!) {
            deleteSelf()
            return
        }
        // Enter / Return -> Düzenleme moduna gir
        if event.keyCode == 36 || event.keyCode == 76 {
            setMode(.editing)
            return
        }
        // Escape -> Kapat ve seçimi kaldır
        if event.keyCode == 53 {
            pdfView?.dismissActiveTextBox(commit: true)
            return
        }
        super.keyDown(with: event)
    }

    func deleteSelf() {
        guard let pv = pdfView, let vm = pv.coordinator?.viewModel else {
            removeFromSuperview()
            return
        }
        pv.activeTextBox = nil

        if let ann = targetAnnotation {
            page.removeAnnotation(ann)
            vm.recordRemove(annotation: ann, pageIndex: pageIndex)
            vm.scheduleSave()
        } else if let pdfLine = targetPdfTextLine {
            let whiteoutAnn = CustomTextAnnotation(
                bounds: pdfLine.bounds,
                text: "",
                font: textFont,
                textColor: .clear,
                backgroundColor: .white,
                isPdfReplacement: true,
                originalPdfText: pdfLine.originalText,
                originalBounds: pdfLine.bounds
            )
            page.addAnnotation(whiteoutAnn)
            vm.recordAdd(annotation: whiteoutAnn, pageIndex: pageIndex)
            vm.scheduleSave()
        }

        removeFromSuperview()
        pv.setNeedsDisplay(pv.bounds)
        pv.documentView?.setNeedsDisplay(pv.documentView?.bounds ?? .zero)
    }

    func commit() {
        guard let pv = pdfView, let vm = pv.coordinator?.viewModel else {
            removeFromSuperview()
            return
        }
        let trimmed = textField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)

        if let ann = targetAnnotation {
            if trimmed.isEmpty {
                page.removeAnnotation(ann)
                vm.recordRemove(annotation: ann, pageIndex: pageIndex)
            } else {
                let boundsChanged = (pageBounds != initialPageBounds)
                let textChanged = (trimmed != initialText)

                if let customAnn = ann as? CustomTextAnnotation {
                    let oldAnnCopy = CustomTextAnnotation(
                        bounds: initialPageBounds,
                        text: initialText,
                        font: customAnn.textFont,
                        textColor: customAnn.textColor,
                        backgroundColor: customAnn.textBackgroundColor,
                        isPdfReplacement: customAnn.isPdfReplacement,
                        originalPdfText: customAnn.originalPdfText,
                        originalBounds: customAnn.originalBounds
                    )
                    oldAnnCopy.walID = customAnn.walID
                    customAnn.rawText = textField.stringValue
                    customAnn.contents = textField.stringValue
                    customAnn.textFont = textFont
                    customAnn.textColor = textColor
                    customAnn.textBackgroundColor = textBackgroundColor
                    customAnn.bounds = pageBounds
                    customAnn.shouldDisplay = true

                    if boundsChanged || textChanged {
                        vm.recordReplace(old: oldAnnCopy, new: customAnn, pageIndex: pageIndex)
                    }
                } else {
                    let oldMatcher = WALAnnotationMatcher(annotation: ann)
                    ann.contents = textField.stringValue
                    ann.bounds = pageBounds
                    ann.font = textFont
                    ann.fontColor = textColor
                    ann.shouldDisplay = true
                    if boundsChanged || textChanged || (textField.stringValue != initialText) {
                        vm.recordFreeTextUpdate(
                            oldMatcher: oldMatcher,
                            annotation: ann,
                            oldBounds: initialPageBounds,
                            newBounds: pageBounds,
                            boundsChanged: boundsChanged,
                            textChanged: textChanged || (textField.stringValue != initialText),
                            pageIndex: pageIndex
                        )
                    }
                }
            }
        } else if let pdfLine = targetPdfTextLine {
            if trimmed.isEmpty {
                let whiteoutAnn = CustomTextAnnotation(
                    bounds: pdfLine.bounds,
                    text: "",
                    font: textFont,
                    textColor: .clear,
                    backgroundColor: .white,
                    isPdfReplacement: true,
                    originalPdfText: pdfLine.originalText,
                    originalBounds: pdfLine.bounds
                )
                page.addAnnotation(whiteoutAnn)
                vm.recordAdd(annotation: whiteoutAnn, pageIndex: pageIndex)
            } else if textField.stringValue != pdfLine.originalText || pageBounds != pdfLine.bounds {
                let replacementAnn = CustomTextAnnotation(
                    bounds: pageBounds,
                    text: textField.stringValue,
                    font: textFont,
                    textColor: textColor,
                    backgroundColor: .white,
                    isPdfReplacement: true,
                    originalPdfText: pdfLine.originalText,
                    originalBounds: pdfLine.bounds
                )
                page.addAnnotation(replacementAnn)
                vm.recordAdd(annotation: replacementAnn, pageIndex: pageIndex)
            }
        } else {
            if !trimmed.isEmpty {
                let newAnn = CustomTextAnnotation(
                    bounds: pageBounds,
                    text: textField.stringValue,
                    font: textFont,
                    textColor: textColor,
                    backgroundColor: textBackgroundColor,
                    isPdfReplacement: false
                )
                page.addAnnotation(newAnn)
                vm.recordAdd(annotation: newAnn, pageIndex: pageIndex)
            }
        }

        removeFromSuperview()
        pv.activeTextBox = nil
        pv.setNeedsDisplay(pv.bounds)
        pv.documentView?.setNeedsDisplay(pv.documentView?.bounds ?? .zero)
        vm.scheduleSave()
    }

    func cancel() {
        if let ann = targetAnnotation {
            ann.bounds = initialPageBounds
            ann.shouldDisplay = true
        }
        removeFromSuperview()
        pdfView?.activeTextBox = nil
        pdfView?.setNeedsDisplay(pdfView?.bounds ?? .zero)
        pdfView?.documentView?.setNeedsDisplay(pdfView?.documentView?.bounds ?? .zero)
    }

    override func mouseDown(with event: NSEvent) {
        if mode == .selected {
            if event.clickCount == 2 {
                setMode(.editing)
            } else {
                startDragging(with: event)
            }
            return
        }
        super.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        if isDragging {
            continueDragging(with: event)
            return
        }
        super.mouseDragged(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        if isDragging {
            endDragging(with: event)
            return
        }
        super.mouseUp(with: event)
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if mode == .selected {
            addCursorRect(bounds, cursor: .openHand)
        }
    }
}

// MARK: - Pill Bar View
final class PillBarView: NSView {
    weak var textBox: LiveTextBoxView?

    let gripLabel = NSTextField(labelWithString: "⠿")
    let modeButton = NSButton()
    let deleteButton = NSButton()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.96).cgColor
        layer?.borderColor = NSColor.separatorColor.cgColor
        layer?.borderWidth = 1.0
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.16
        layer?.shadowRadius = 3
        layer?.shadowOffset = CGSize(width: 0, height: -1)

        gripLabel.font = .systemFont(ofSize: 13, weight: .bold)
        gripLabel.textColor = .secondaryLabelColor
        gripLabel.toolTip = "Sürükle & Bırak ile taşı"
        gripLabel.alignment = .center
        addSubview(gripLabel)

        modeButton.bezelStyle = .inline
        modeButton.controlSize = .small
        modeButton.font = .systemFont(ofSize: 10, weight: .medium)
        modeButton.target = self
        modeButton.action = #selector(handleModeToggle)
        addSubview(modeButton)

        deleteButton.title = "✕"
        deleteButton.bezelStyle = .inline
        deleteButton.controlSize = .small
        deleteButton.font = .systemFont(ofSize: 11, weight: .bold)
        deleteButton.contentTintColor = .systemRed
        deleteButton.toolTip = "Yazıyı Sil"
        deleteButton.target = self
        deleteButton.action = #selector(handleDelete)
        addSubview(deleteButton)
    }

    required init?(coder: NSCoder) { fatalError() }

    func updateMode(isEditing: Bool) {
        if isEditing {
            modeButton.title = "✓ Bitti"
            modeButton.toolTip = "Yazmayı bitir (↵)"
        } else {
            modeButton.title = "✎ Düzenle"
            modeButton.toolTip = "Yazıyı düzenle (Çift tıkla)"
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        gripLabel.frame = NSRect(x: 4, y: (h - 16) / 2, width: 20, height: 16)
        modeButton.frame = NSRect(x: 26, y: (h - 18) / 2, width: 56, height: 18)
        deleteButton.frame = NSRect(x: bounds.width - 22, y: (h - 18) / 2, width: 18, height: 18)
    }

    @objc private func handleModeToggle() {
        guard let tb = textBox else { return }
        if tb.mode == .editing {
            tb.setMode(.selected)
        } else {
            tb.setMode(.editing)
        }
    }

    @objc private func handleDelete() {
        textBox?.deleteSelf()
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if deleteButton.frame.contains(pt) || modeButton.frame.contains(pt) {
            super.mouseDown(with: event)
            return
        }
        textBox?.startDragging(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        textBox?.continueDragging(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        textBox?.endDragging(with: event)
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .openHand)
        addCursorRect(deleteButton.frame, cursor: .pointingHand)
        addCursorRect(modeButton.frame, cursor: .pointingHand)
    }
}

// MARK: - Text Box Content View
final class TextBoxContentView: NSView {
    weak var textBox: LiveTextBoxView?

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard self.frame.contains(point) else { return nil }
        if textBox?.mode == .selected {
            return self
        }
        return super.hitTest(point)
    }

    override func mouseDown(with event: NSEvent) {
        guard let tb = textBox else { super.mouseDown(with: event); return }
        if tb.mode == .selected {
            if event.clickCount == 2 {
                tb.setMode(.editing)
            } else {
                tb.startDragging(with: event)
            }
            return
        }
        super.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let tb = textBox else { super.mouseDragged(with: event); return }
        if tb.mode == .selected {
            tb.continueDragging(with: event)
            return
        }
        super.mouseDragged(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        guard let tb = textBox else { super.mouseUp(with: event); return }
        if tb.mode == .selected {
            tb.endDragging(with: event)
            return
        }
        super.mouseUp(with: event)
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        guard let tb = textBox else { return }
        if tb.mode == .selected {
            addCursorRect(bounds, cursor: .openHand)
        }
    }
}

// MARK: - Custom Cursors (Flipped: true, HotSpot: (0, 0) exact tip alignment)
extension NSCursor {
    // MARK: Kalem İmleci (Uç tam (0,0) pikselinde, kontursuz temiz tasarım)
    static let penCursor: NSCursor = {
        let size = NSSize(width: 24, height: 24)
        let image = NSImage(size: size, flipped: true) { rect in
            // 1. Sarı Kalem Gövdesi
            let body = NSBezierPath()
            body.move(to: NSPoint(x: 6, y: 2))
            body.line(to: NSPoint(x: 18, y: 14))
            body.line(to: NSPoint(x: 14, y: 18))
            body.line(to: NSPoint(x: 2, y: 6))
            body.close()
            NSColor(calibratedRed: 0.98, green: 0.72, blue: 0.12, alpha: 1.0).setFill()
            body.fill()

            // Gövde ayrım çizgisi
            let stripe = NSBezierPath()
            stripe.move(to: NSPoint(x: 4, y: 4))
            stripe.line(to: NSPoint(x: 16, y: 16))
            NSColor(calibratedRed: 0.85, green: 0.58, blue: 0.05, alpha: 1.0).setStroke()
            stripe.lineWidth = 1.0
            stripe.stroke()

            // 2. Arka Metal Bilezik
            let ferrule = NSBezierPath()
            ferrule.move(to: NSPoint(x: 17, y: 13))
            ferrule.line(to: NSPoint(x: 19.5, y: 15.5))
            ferrule.line(to: NSPoint(x: 15.5, y: 19.5))
            ferrule.line(to: NSPoint(x: 13, y: 17))
            ferrule.close()
            NSColor(calibratedWhite: 0.75, alpha: 1.0).setFill()
            ferrule.fill()

            // 3. Arka Pembe Silgi
            let eraser = NSBezierPath()
            eraser.move(to: NSPoint(x: 19, y: 15))
            eraser.line(to: NSPoint(x: 22.5, y: 18.5))
            eraser.line(to: NSPoint(x: 18.5, y: 22.5))
            eraser.line(to: NSPoint(x: 15, y: 19))
            eraser.close()
            NSColor(calibratedRed: 0.95, green: 0.45, blue: 0.55, alpha: 1.0).setFill()
            eraser.fill()

            // 4. Ahşap Koni
            let wood = NSBezierPath()
            wood.move(to: NSPoint(x: 0, y: 0))
            wood.line(to: NSPoint(x: 6, y: 2))
            wood.line(to: NSPoint(x: 2, y: 6))
            wood.close()
            NSColor(calibratedRed: 0.92, green: 0.82, blue: 0.68, alpha: 1.0).setFill()
            wood.fill()

            // 5. Sivri Grafit Uç (Tam (0,0) noktasında)
            let tip = NSBezierPath()
            tip.move(to: NSPoint(x: 0, y: 0))
            tip.line(to: NSPoint(x: 3.5, y: 1.2))
            tip.line(to: NSPoint(x: 1.2, y: 3.5))
            tip.close()
            NSColor(calibratedWhite: 0.12, alpha: 1.0).setFill()
            tip.fill()

            return true
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: 0, y: 0))
    }()

    // MARK: Fosforlu Kalem İmleci (Kesik uç tam (0,0) noktasında, kontursuz)
    static let highlighterCursor: NSCursor = {
        let size = NSSize(width: 24, height: 24)
        let image = NSImage(size: size, flipped: true) { rect in
            // Tombul gövde (Neon sarı/yeşil)
            let body = NSBezierPath()
            body.move(to: NSPoint(x: 6, y: 2))
            body.line(to: NSPoint(x: 19, y: 15))
            body.line(to: NSPoint(x: 15, y: 19))
            body.line(to: NSPoint(x: 2, y: 6))
            body.close()
            NSColor(calibratedRed: 0.78, green: 0.98, blue: 0.08, alpha: 1.0).setFill()
            body.fill()

            // Vurgulu çizgi
            let stripe = NSBezierPath()
            stripe.move(to: NSPoint(x: 4.5, y: 4.5))
            stripe.line(to: NSPoint(x: 17, y: 17))
            NSColor(calibratedRed: 0.58, green: 0.85, blue: 0.05, alpha: 1.0).setStroke()
            stripe.lineWidth = 1.5
            stripe.stroke()

            // Siyah boğaz
            let collar = NSBezierPath()
            collar.move(to: NSPoint(x: 4.5, y: 1.5))
            collar.line(to: NSPoint(x: 7, y: 4))
            collar.line(to: NSPoint(x: 4, y: 7))
            collar.line(to: NSPoint(x: 1.5, y: 4.5))
            collar.close()
            NSColor(calibratedWhite: 0.22, alpha: 1.0).setFill()
            collar.fill()

            // Kesik uç (Chisel Tip - Tam (0,0) noktası)
            let chisel = NSBezierPath()
            chisel.move(to: NSPoint(x: 0, y: 0))
            chisel.line(to: NSPoint(x: 5, y: 1))
            chisel.line(to: NSPoint(x: 3, y: 5))
            chisel.line(to: NSPoint(x: 1, y: 4))
            chisel.close()
            NSColor(calibratedRed: 0.9, green: 1.0, blue: 0.15, alpha: 1.0).setFill()
            chisel.fill()

            return true
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: 0, y: 0))
    }()

    // MARK: Silgi İmleci (Hotspot tam merkez (10, 10))
    static let eraserCursor: NSCursor = {
        let size = NSSize(width: 24, height: 24)
        let image = NSImage(size: size, flipped: true) { rect in
            let body = NSBezierPath(roundedRect: NSRect(x: 3, y: 3, width: 18, height: 18), xRadius: 4, yRadius: 4)
            NSColor(calibratedRed: 1.0, green: 0.4, blue: 0.6, alpha: 0.95).setFill()
            body.fill()

            let band = NSBezierPath(rect: NSRect(x: 3, y: 7, width: 18, height: 4))
            NSColor(calibratedWhite: 0.82, alpha: 0.95).setFill()
            band.fill()

            NSColor.white.setStroke()
            body.lineWidth = 1.5
            body.stroke()

            return true
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: 10, y: 10))
    }()
}

// MARK: - PDFViewWrapper
struct PDFViewWrapper: NSViewRepresentable {
    let fileURL: URL?
    @Binding var tool: DrawingTool
    let penColor: Color
    let penWidth: CGFloat
    @Binding var textColor: Color
    @Binding var textSize: CGFloat
    @Binding var isBold: Bool
    @Binding var isItalic: Bool
    let textBgMode: TextBackgroundMode
    @ObservedObject var viewModel: PDFEditorViewModel

    func makeNSView(context: Context) -> AnnotatablePDFView {
        let pdfView = AnnotatablePDFView()
        pdfView.autoScales = true
        pdfView.minScaleFactor = 0.1
        pdfView.maxScaleFactor = 10.0
        pdfView.displayMode = AppSettings.shared.displayMode.pdfDisplayMode
        pdfView.displaysPageBreaks = true
        pdfView.backgroundColor = NSColor(white: 0.14, alpha: 1)
        pdfView.enableDataDetectors = false

        var recoveredOps = 0
        if let url = fileURL, let doc = PDFAutoRecovery.loadOrRepair(from: url) {
            SafePDFWriter.shared.cleanupOrphanTempFiles(near: url)
            recoveredOps = WALManager.shared.replayPendingJournalIfValid(for: url, onto: doc)
            if recoveredOps == 0 {
                DeletedPageVault.shared.purgePendingUndoCleanup(for: url)
            }
            pdfView.document = doc
            if let savedIdx = AppSettings.shared.lastPage(for: url),
               savedIdx > 0 && doc.pageCount > 0 {
                let clampedIdx = min(savedIdx, doc.pageCount - 1)
                pdfView.pendingScrollPageIndex = clampedIdx
                context.coordinator.isRestoringInitialPage = true
                viewModel.isRestoringInitialPage = true
                DispatchQueue.main.async {
                    viewModel.resumedPage = clampedIdx + 1
                    viewModel.updateCurrentPage(to: clampedIdx)
                }
            }
        }

        context.coordinator.attach(to: pdfView, viewModel: viewModel, fileURL: fileURL, recoveredOperations: recoveredOps)

        NotificationCenter.default.addObserver(
            context.coordinator,
            selector: #selector(Coordinator.pageChanged(_:)),
            name: .PDFViewPageChanged,
            object: pdfView
        )

        NotificationCenter.default.addObserver(
            context.coordinator,
            selector: #selector(Coordinator.scaleChanged(_:)),
            name: .PDFViewScaleChanged,
            object: pdfView
        )
        return pdfView
    }

    func updateNSView(_ nsView: AnnotatablePDFView, context: Context) {
        let coord = context.coordinator
        coord.toolBinding = _tool

        coord.onDetectedStyle = { [self] size, color, bold, italic in
            DispatchQueue.main.async {
                self.textSize = size
                self.textColor = color
                self.isBold = bold
                self.isItalic = italic
            }
        }

        if coord.tool != tool && tool == .none {
            coord.cancelDrawing()
        }
        coord.tool = tool
        coord.penColor = NSColor(penColor)
        coord.penWidth = penWidth

        let styleChangedInToolbar = (
            coord.lastAppliedTextSize != textSize ||
            coord.lastAppliedTextColor != NSColor(textColor) ||
            coord.lastAppliedIsBold != isBold ||
            coord.lastAppliedIsItalic != isItalic ||
            coord.lastAppliedTextBgMode != textBgMode
        )

        if tool != .text && nsView.activeTextBox != nil {
            nsView.dismissActiveTextBox(commit: true)
        } else if tool == .text, let box = nsView.activeTextBox, styleChangedInToolbar {
            box.applyStyle(
                font: coord.currentFont(size: textSize, isBold: isBold, isItalic: isItalic),
                textColor: NSColor(textColor),
                backgroundColor: box.isPdfReplacement ? .white : textBgMode.nsColor
            )
        }

        coord.textColor = NSColor(textColor)
        coord.textSize = textSize
        coord.isBold = isBold
        coord.isItalic = isItalic
        coord.textBgMode = textBgMode
        coord.lastAppliedTextSize = textSize
        coord.lastAppliedTextColor = NSColor(textColor)
        coord.lastAppliedIsBold = isBold
        coord.lastAppliedIsItalic = isItalic
        coord.lastAppliedTextBgMode = textBgMode

        let targetMode = AppSettings.shared.displayMode.pdfDisplayMode
        if nsView.displayMode != targetMode {
            nsView.displayMode = targetMode
        }

        nsView.overlay.isEraserMode = (tool == .eraser)
        nsView.overlay.eraserRadius = AppSettings.shared.eraserRadius
        if tool != .eraser {
            nsView.overlay.updateEraser(at: nil, radius: AppSettings.shared.eraserRadius)
        }
        if tool != .text {
            nsView.overlay.hoveredTextRect = nil
        }

        if tool != .none {
            nsView.clearSelection()
        }

        nsView.applyCurrentToolCursor()
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    static func dismantleNSView(_ nsView: AnnotatablePDFView, coordinator: Coordinator) {
        NotificationCenter.default.removeObserver(coordinator)
        nsView.removeEventMonitor()
        nsView.coordinator = nil
        coordinator.pdfView = nil
        coordinator.viewModel = nil
        nsView.overlay.pdfView = nil
        nsView.document = nil
    }

    // MARK: - Coordinator
    @MainActor
    final class Coordinator: NSObject {
        weak var pdfView: AnnotatablePDFView?
        weak var viewModel: PDFEditorViewModel?
        private var fileURL: URL?
        var isRestoringInitialPage = false

        var tool: DrawingTool = .none
        var toolBinding: Binding<DrawingTool>?
        var previousToolBeforeEraserTip: DrawingTool?
        var penColor: NSColor = .red
        var penWidth: CGFloat = 3
        var textColor: NSColor = .black
        var textSize: CGFloat = 16
        var isBold: Bool = false
        var isItalic: Bool = false
        var textBgMode: TextBackgroundMode = .clear

        var lastAppliedTextSize: CGFloat = 16
        var lastAppliedTextColor: NSColor = .black
        var lastAppliedIsBold: Bool = false
        var lastAppliedIsItalic: Bool = false
        var lastAppliedTextBgMode: TextBackgroundMode = .clear

        var onDetectedStyle: ((CGFloat, Color, Bool, Bool) -> Void)?

        private var activePage: PDFPage?
        private var activePageIndex: Int = 0
        private var strokePoints: [CGPoint] = []   // page-space
        private var strokePressures: [CGFloat] = [] // pressure factors per point
        private(set) var isDrawing = false

        func setTool(_ newTool: DrawingTool) {
            guard tool != newTool else { return }
            tool = newTool
            toolBinding?.wrappedValue = newTool
            pdfView?.applyCurrentToolCursor()
        }

        func extractPressure(from event: NSEvent) -> CGFloat {
            let settings = AppSettings.shared
            guard settings.stylusEnabled && settings.stylusPressureEnabled else {
                return 1.0
            }
            if StylusManager.shared.isTipTouching && StylusManager.shared.currentPressure > 0.05 {
                return min(max(StylusManager.shared.currentPressure, 0.35), 1.0)
            }
            let isStylus = event.isStylusOrTabletEvent

            if isStylus {
                let rawP = CGFloat(event.pressure)
                let p = rawP > 0.001 ? min(1.0, max(0.38, pow(rawP, 0.32))) : max(StylusManager.shared.currentPressure, 0.55)
                StylusManager.shared.registerStylusEvent(type: event.safePointingDeviceType, pressure: p, inProximity: true)
                return min(max(p, 0.35), 1.0)
            }

            if event.pressure > 0.0 && event.pressure < 0.98 {
                let rawP = CGFloat(event.pressure)
                let p = min(1.0, max(0.38, pow(rawP, 0.35)))
                StylusManager.shared.registerStylusEvent(type: .cursor, pressure: p, inProximity: true)
                return p
            }

            return 1.0
        }

        func currentFont(size: CGFloat? = nil, isBold: Bool? = nil, isItalic: Bool? = nil) -> NSFont {
            let targetSize = size ?? textSize
            let targetBold = isBold ?? self.isBold
            let targetItalic = isItalic ?? self.isItalic

            var font = NSFont.systemFont(ofSize: targetSize)
            var traits: NSFontDescriptor.SymbolicTraits = []
            if targetBold { traits.insert(.bold) }
            if targetItalic { traits.insert(.italic) }
            if !traits.isEmpty {
                let descriptor = font.fontDescriptor.withSymbolicTraits(traits)
                font = NSFont(descriptor: descriptor, size: targetSize) ?? font
            }
            return font
        }

        func attach(to view: AnnotatablePDFView, viewModel: PDFEditorViewModel, fileURL: URL?, recoveredOperations: Int = 0) {
            self.pdfView = view
            self.viewModel = viewModel
            self.fileURL = fileURL
            view.coordinator = self
            view.overlay.pdfView = view
            DispatchQueue.main.async {
                viewModel.setup(pdfView: view, url: fileURL, recoveredOperations: recoveredOperations)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak view] in
                view?.performPendingScrollIfNeeded()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak view] in
                view?.performPendingScrollIfNeeded()
            }
        }

        deinit {
            NotificationCenter.default.removeObserver(self)
        }

        @objc func pageChanged(_ notification: Notification) {
            guard let pv = pdfView,
                  let page = pv.currentPage,
                  let doc  = pv.document else { return }
            let idx = doc.index(for: page)
            DispatchQueue.main.async { self.viewModel?.updateCurrentPage(to: idx) }

            if !isRestoringInitialPage, let url = fileURL {
                AppSettings.shared.saveLastPage(idx, for: url, pageCount: doc.pageCount)
            }

            // Bellek Optimizasyonu: Aktif sayfanın uzağındaki önizleme ve görsel tamponlarını RAM'den sil
            PDFThumbnailCache.shared.trim(activePage: idx, window: 10, for: fileURL)
        }

        @objc func scaleChanged(_ notification: Notification) {
            guard let pv = pdfView else { return }
            let percent = Int(round(pv.scaleFactor * 100))
            let isFit = pv.autoScales
            DispatchQueue.main.async {
                self.viewModel?.zoomScalePercent = percent
                self.viewModel?.isAutoScaled = isFit
            }
        }

        func extractFontAndColor(from selection: PDFSelection) -> (font: NSFont, color: NSColor) {
            var detectedFont: NSFont?
            var detectedColor: NSColor?

            if let attr = selection.attributedString, attr.length > 0 {
                for i in 0..<attr.length {
                    let attrs = attr.attributes(at: i, effectiveRange: nil)
                    if detectedFont == nil, let f = attrs[.font] as? NSFont {
                        detectedFont = f
                    }
                    if detectedColor == nil {
                        if let c = attrs[.foregroundColor] as? NSColor {
                            detectedColor = c
                        } else if let c = attrs[NSAttributedString.Key("NSColor")] as? NSColor {
                            detectedColor = c
                        }
                    }
                    if detectedFont != nil && detectedColor != nil { break }
                }
            }

            let finalFont: NSFont = {
                if let df = detectedFont {
                    return resolveFont(name: df.fontName, size: df.pointSize)
                }
                return currentFont()
            }()
            let finalColor: NSColor = detectedColor ?? .black
            return (finalFont, finalColor)
        }

        func findTextCluster(at pt: CGPoint, on page: PDFPage) -> (text: String, bounds: CGRect, font: NSFont, color: NSColor)? {
            guard let wordSel = page.selectionForWord(at: pt),
                  let wordStr = wordSel.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !wordStr.isEmpty else {
                if let lineSel = page.selectionForLine(at: pt),
                   let lineStr = lineSel.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !lineStr.isEmpty {
                    let b = lineSel.bounds(for: page)
                    if b.insetBy(dx: -4, dy: -4).contains(pt) {
                        let (f, c) = extractFontAndColor(from: lineSel)
                        return (lineStr, b, f, c)
                    }
                }
                return nil
            }

            let wordBounds = wordSel.bounds(for: page)
            guard wordBounds.insetBy(dx: -4, dy: -4).contains(pt) else {
                return nil
            }

            guard let lineSel = page.selectionForLine(at: pt) else {
                let (f, c) = extractFontAndColor(from: wordSel)
                return (wordStr, wordBounds, f, c)
            }

            let lineBounds = lineSel.bounds(for: page)
            let y = lineBounds.midY
            var words: [PDFSelection] = [wordSel]

            // Sola doğru tara (aradaki boşluk normal aralıktaysa < 12pt birleştir)
            var curLeft = wordBounds.minX
            while curLeft > lineBounds.minX {
                let probe = CGPoint(x: curLeft - 5, y: y)
                if probe.x < lineBounds.minX { break }
                guard let prevWord = page.selectionForWord(at: probe),
                      let str = prevWord.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !str.isEmpty else { break }
                let prevBounds = prevWord.bounds(for: page)
                let gap = curLeft - prevBounds.maxX
                if gap >= -1 && gap < 12 {
                    words.insert(prevWord, at: 0)
                    curLeft = prevBounds.minX
                } else {
                    break
                }
            }

            // Sağa doğru tara (aradaki boşluk normal aralıktaysa < 12pt birleştir)
            var curRight = wordBounds.maxX
            while curRight < lineBounds.maxX {
                let probe = CGPoint(x: curRight + 5, y: y)
                if probe.x > lineBounds.maxX { break }
                guard let nextWord = page.selectionForWord(at: probe),
                      let str = nextWord.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !str.isEmpty else { break }
                let nextBounds = nextWord.bounds(for: page)
                let gap = nextBounds.minX - curRight
                if gap >= -1 && gap < 12 {
                    words.append(nextWord)
                    curRight = nextBounds.maxX
                } else {
                    break
                }
            }

            let minX = words.first!.bounds(for: page).minX
            let maxX = words.last!.bounds(for: page).maxX
            let clusterBounds = CGRect(
                x: minX,
                y: lineBounds.minY,
                width: maxX - minX,
                height: lineBounds.height
            )
            let text = words.compactMap { $0.string?.trimmingCharacters(in: .whitespacesAndNewlines) }.joined(separator: " ")
            let (font, color) = extractFontAndColor(from: words.first ?? wordSel)
            return (text, clusterBounds, font, color)
        }

        func detectTextBounds(at pagePt: CGPoint, on page: PDFPage) -> CGRect? {
            if let active = pdfView?.activeTextBox, active.page === page, active.pageBounds.insetBy(dx: -4, dy: -4).contains(pagePt) {
                return nil
            }
            // 1. Mevcut metin notlarını kontrol et
            if let ann = page.annotations.first(where: {
                ($0 is CustomTextAnnotation || $0.type == "FreeText") &&
                $0.bounds.insetBy(dx: -4, dy: -4).contains(pagePt)
            }) {
                return ann.bounds
            }
            // 2. Orijinal PDF metin kümesini kontrol et
            if let cluster = findTextCluster(at: pagePt, on: page) {
                return cluster.bounds
            }
            return nil
        }

        private func syncToolbarState(font: NSFont, color: NSColor) {
            let traits = font.fontDescriptor.symbolicTraits
            let isBoldTrait = traits.contains(.bold)
            let isItalicTrait = traits.contains(.italic)

            self.textSize = font.pointSize
            self.textColor = color
            self.isBold = isBoldTrait
            self.isItalic = isItalicTrait
            self.lastAppliedTextSize = font.pointSize
            self.lastAppliedTextColor = color
            self.lastAppliedIsBold = isBoldTrait
            self.lastAppliedIsItalic = isItalicTrait

            onDetectedStyle?(font.pointSize, Color(color), isBoldTrait, isItalicTrait)
        }

        func handleTextToolClick(at viewPt: CGPoint) {
            guard let pv = pdfView,
                  let page = pv.page(for: viewPt, nearest: false) ?? pv.page(for: viewPt, nearest: true),
                  let doc  = pv.document else { return }

            let pagePt = pv.convert(viewPt, to: page)
            let pageIndex = doc.index(for: page)

            // 1. Zaten açık bir metin kutusu varsa
            if let active = pv.activeTextBox {
                let ptInBox = active.convert(viewPt, from: pv)
                if active.bounds.contains(ptInBox) {
                    return
                }
                pv.dismissActiveTextBox(commit: true)

                let clickedOtherAnn = page.annotations.contains { ann in
                    (ann is CustomTextAnnotation || ann.type == "FreeText") &&
                    ann.bounds.insetBy(dx: -4, dy: -4).contains(pagePt)
                }
                let clickedPdfText = (findTextCluster(at: pagePt, on: page) != nil)

                if !clickedOtherAnn && !clickedPdfText {
                    return
                }
            }

            // 2. Mevcut bir CustomTextAnnotation veya FreeText'e mi tıklandı?
            if let existingAnn = page.annotations.first(where: { ann in
                guard ann is CustomTextAnnotation || ann.type == "FreeText" else { return false }
                return ann.bounds.insetBy(dx: -4, dy: -4).contains(pagePt)
            }) {
                let text = existingAnn.contents ?? ""
                let customAnn = existingAnn as? CustomTextAnnotation
                let font = customAnn?.textFont ?? existingAnn.font ?? currentFont()
                let color = customAnn?.textColor ?? existingAnn.fontColor ?? textColor
                let isReplacement = customAnn?.isPdfReplacement ?? (existingAnn.color == .white)
                let bg = isReplacement ? .white : (customAnn?.textBackgroundColor ?? existingAnn.color ?? textBgMode.nsColor)
                let origBounds = customAnn?.originalBounds ?? existingAnn.bounds
                let origText = customAnn?.originalPdfText

                // Düzenleme sırasında çift yazı görünmemesi için mevcut notu geçici gizle
                existingAnn.shouldDisplay = false
                pv.setNeedsDisplay(pv.bounds)
                pv.documentView?.setNeedsDisplay(pv.documentView?.bounds ?? .zero)

                syncToolbarState(font: font, color: color)

                let box = LiveTextBoxView(
                    pdfView: pv,
                    page: page,
                    pageIndex: pageIndex,
                    targetAnnotation: existingAnn,
                    targetPdfTextLine: isReplacement ? (originalText: origText ?? text, bounds: origBounds) : nil,
                    initialBounds: existingAnn.bounds,
                    initialText: text,
                    font: font,
                    textColor: color,
                    backgroundColor: bg,
                    isPdfReplacement: isReplacement,
                    initialMode: .editing
                )
                pv.presentTextBox(box)
                return
            }

            // 3. Orijinal PDF metnine mi tıklandı? (Doğrudan yerinde, aynı font ve renkle düzenleme)
            if let cluster = findTextCluster(at: pagePt, on: page) {
                syncToolbarState(font: cluster.font, color: cluster.color)

                let box = LiveTextBoxView(
                    pdfView: pv,
                    page: page,
                    pageIndex: pageIndex,
                    targetAnnotation: nil,
                    targetPdfTextLine: (originalText: cluster.text, bounds: cluster.bounds),
                    initialBounds: cluster.bounds,
                    initialText: cluster.text,
                    font: cluster.font,
                    textColor: cluster.color,
                    backgroundColor: .white,
                    isPdfReplacement: true,
                    initialMode: .editing
                )
                pv.presentTextBox(box)
                return
            }

            // 4. Boş bir alana tıklandı -> Yeni Saydam Yazı Kutusu Ekle
            let font = currentFont()
            let color = textColor
            let bg = textBgMode.nsColor
            let defaultH = max(font.pointSize * 1.3, 22)
            let defaultW: CGFloat = 140
            let defaultBounds = CGRect(x: pagePt.x, y: pagePt.y - defaultH / 2, width: defaultW, height: defaultH)

            let box = LiveTextBoxView(
                pdfView: pv,
                page: page,
                pageIndex: pageIndex,
                targetAnnotation: nil,
                targetPdfTextLine: nil,
                initialBounds: defaultBounds,
                initialText: "",
                font: font,
                textColor: color,
                backgroundColor: bg,
                isPdfReplacement: false,
                initialMode: .editing
            )
            pv.presentTextBox(box)
        }

        // ── Doğrudan HID Kalem Dokunuşu (Çok hafif dokunuşlarda bile çizim) ──
        func beginOrContinueDirectStylus(at viewPt: CGPoint, pressure: CGFloat, deviceType: NSEvent.PointingDeviceType) {
            guard let pv = pdfView else { return }
            let settings = AppSettings.shared
            guard settings.stylusEnabled else { return }

            if settings.stylusAutoSwitch {
                if deviceType == .eraser && settings.stylusEraserTipEnabled {
                    if tool != .eraser {
                        previousToolBeforeEraserTip = tool
                        setTool(.eraser)
                    }
                }
            }

            guard tool != .none && tool != .text else { return }

            if tool == .eraser {
                pv.overlay.updateEraser(at: viewPt, radius: settings.eraserRadius)
                guard let page = pv.page(for: viewPt, nearest: false) ?? pv.page(for: viewPt, nearest: true),
                      let doc = pv.document else { return }
                erase(at: pv.convert(viewPt, to: page), on: page, pageIndex: doc.index(for: page))
                return
            }

            let effectiveP = settings.stylusPressureEnabled ? min(max(pressure, 0.38), 1.0) : 1.0

            if !isDrawing {
                guard let page = pv.page(for: viewPt, nearest: false) ?? pv.page(for: viewPt, nearest: true),
                      let doc = pv.document else { return }
                let box = page.bounds(for: .cropBox)
                var pagePt = pv.convert(viewPt, to: page)
                pagePt.x = min(max(pagePt.x, box.minX), box.maxX)
                pagePt.y = min(max(pagePt.y, box.minY), box.maxY)

                activePage = page
                activePageIndex = doc.index(for: page)
                strokePoints = [pagePt]
                strokePressures = [effectiveP]
                isDrawing = true
                viewModel?.isActivelyDrawing = true

                let al: CGFloat = tool == .highlighter ? 0.35 : 1.0
                pv.overlay.beginStroke(at: viewPt, color: penColor, lineWidth: penWidth, alpha: al, pressure: effectiveP)
            } else {
                guard let page = activePage else { return }
                let box = page.bounds(for: .cropBox).insetBy(dx: -30, dy: -30)
                var pagePt = pv.convert(viewPt, to: page)
                pagePt.x = min(max(pagePt.x, box.minX), box.maxX)
                pagePt.y = min(max(pagePt.y, box.minY), box.maxY)

                if let last = strokePoints.last, hypot(last.x - pagePt.x, last.y - pagePt.y) < 0.25 {
                    return
                }

                strokePoints.append(pagePt)
                strokePressures.append(effectiveP)
                pv.overlay.addStrokePoint(viewPt, pressure: effectiveP)
            }
        }

        func endDirectStylus(at viewPt: CGPoint, deviceType: NSEvent.PointingDeviceType) {
            guard let pv = pdfView else { return }
            let settings = AppSettings.shared
            if tool == .eraser {
                pv.overlay.updateEraser(at: viewPt, radius: settings.eraserRadius)
                if let prev = previousToolBeforeEraserTip, deviceType == .pen {
                    setTool(prev)
                    previousToolBeforeEraserTip = nil
                }
                return
            }

            guard isDrawing, let page = activePage else { return }
            pv.overlay.endStroke()
            isDrawing = false
            viewModel?.isActivelyDrawing = false

            let box = page.bounds(for: .cropBox).insetBy(dx: -30, dy: -30)
            var pagePt = pv.convert(viewPt, to: page)
            pagePt.x = min(max(pagePt.x, box.minX), box.maxX)
            pagePt.y = min(max(pagePt.y, box.minY), box.maxY)

            let lastP = strokePressures.last ?? 0.65
            if let last = strokePoints.last {
                if hypot(last.x - pagePt.x, last.y - pagePt.y) >= 0.25 {
                    strokePoints.append(pagePt)
                    strokePressures.append(lastP)
                }
            } else {
                strokePoints.append(pagePt)
                strokePressures.append(lastP)
            }

            if strokePoints.count < 2 {
                strokePoints.append(CGPoint(x: strokePoints[0].x + 0.5, y: strokePoints[0].y))
                strokePressures.append(strokePressures.first ?? 1.0)
            }

            commit(points: strokePoints, pressures: strokePressures, to: page, pageIndex: activePageIndex)
            strokePoints = []
            strokePressures = []
            activePage = nil
        }

        // ── Mouse down ─────────────────────────────────────────────────────
        func mouseDown(at viewPt: CGPoint, event: NSEvent) {
            guard let pv = pdfView else { return }

            if isDrawing {
                mouseDragged(at: viewPt, event: event)
                return
            }

            let isStylus = event.isStylusOrTabletEvent
            let settings = AppSettings.shared

            // Auto-switch to pen or eraser if stylus is used
            if isStylus && settings.stylusEnabled && settings.stylusAutoSwitch {
                if event.safePointingDeviceType == .eraser && settings.stylusEraserTipEnabled {
                    if tool != .eraser {
                        previousToolBeforeEraserTip = tool
                        setTool(.eraser)
                    }
                }
            }

            guard tool != .none else { return }

            if tool == .text {
                handleTextToolClick(at: viewPt)
                return
            }

            // Tıklanan sayfayı kesin olarak belirle (en yakın sayfa yerine imlecin tam altındaki sayfayı tercih et)
            guard let page = pv.page(for: viewPt, nearest: false) ?? pv.page(for: viewPt, nearest: true),
                  let doc  = pv.document else { return }

            let box = page.bounds(for: .cropBox)
            var pagePt = pv.convert(viewPt, to: page)
            pagePt.x = min(max(pagePt.x, box.minX), box.maxX)
            pagePt.y = min(max(pagePt.y, box.minY), box.maxY)

            if tool == .eraser {
                pv.overlay.updateEraser(at: viewPt, radius: settings.eraserRadius)
                erase(at: pagePt, on: page, pageIndex: doc.index(for: page))
                return
            }

            let pressure = extractPressure(from: event)
            activePage      = page
            activePageIndex = doc.index(for: page)
            strokePoints    = [pagePt]
            strokePressures = [pressure]
            isDrawing       = true
            viewModel?.isActivelyDrawing = true

            let al: CGFloat = tool == .highlighter ? 0.35 : 1.0
            pv.overlay.beginStroke(at: viewPt, color: penColor, lineWidth: penWidth, alpha: al, pressure: pressure)
        }

        // ── Mouse dragged ──────────────────────────────────────────────────
        func mouseDragged(at viewPt: CGPoint, event: NSEvent) {
            guard let pv = pdfView else { return }
            if tool == .text { return }

            let settings = AppSettings.shared

            if tool == .eraser {
                pv.overlay.updateEraser(at: viewPt, radius: settings.eraserRadius)
                guard let page = pv.page(for: viewPt, nearest: false) ?? pv.page(for: viewPt, nearest: true),
                      let doc  = pv.document else { return }
                erase(at: pv.convert(viewPt, to: page), on: page, pageIndex: doc.index(for: page))
                return
            }
            guard isDrawing, let page = activePage else { return }

            // Koordinatı kesinlikle aktif sayfaya dönüştür ve sayfa sınırları içinde sınırla
            let box = page.bounds(for: .cropBox).insetBy(dx: -30, dy: -30)
            var pagePt = pv.convert(viewPt, to: page)
            pagePt.x = min(max(pagePt.x, box.minX), box.maxX)
            pagePt.y = min(max(pagePt.y, box.minY), box.maxY)

            // Sayfa kenarında basılı tutulduğunda gereksiz nokta yığılmasını önle
            if let last = strokePoints.last, hypot(last.x - pagePt.x, last.y - pagePt.y) < 0.25 {
                return
            }

            let pressure = extractPressure(from: event)
            strokePoints.append(pagePt)
            strokePressures.append(pressure)
            pv.overlay.addStrokePoint(viewPt, pressure: pressure)
        }

        // ── Mouse up ───────────────────────────────────────────────────────
        func mouseUp(at viewPt: CGPoint, event: NSEvent) {
            guard let pv = pdfView else { return }
            if tool == .text { return }

            let settings = AppSettings.shared

            // Eğer kalem ucu hâlâ fiziksel olarak tablete değiyorsa çizimi yarıda kesme
            if StylusManager.shared.isTipTouching && settings.stylusEnabled {
                mouseDragged(at: viewPt, event: event)
                return
            }

            pv.overlay.endStroke()

            if tool == .eraser {
                pv.overlay.updateEraser(at: viewPt, radius: settings.eraserRadius)
                if let prev = previousToolBeforeEraserTip, event.safePointingDeviceType == .pen {
                    setTool(prev)
                    previousToolBeforeEraserTip = nil
                }
                return
            }

            guard isDrawing, let page = activePage else {
                isDrawing = false
                viewModel?.isActivelyDrawing = false
                return
            }
            isDrawing = false
            viewModel?.isActivelyDrawing = false

            // Çizim bitiş noktasını kesinlikle aktif sayfaya dönüştür ve sınırla.
            let box = page.bounds(for: .cropBox).insetBy(dx: -30, dy: -30)
            var pagePt = pv.convert(viewPt, to: page)
            pagePt.x = min(max(pagePt.x, box.minX), box.maxX)
            pagePt.y = min(max(pagePt.y, box.minY), box.maxY)

            let pressure = extractPressure(from: event)

            if let last = strokePoints.last {
                if hypot(last.x - pagePt.x, last.y - pagePt.y) >= 0.25 {
                    strokePoints.append(pagePt)
                    strokePressures.append(pressure)
                }
            } else {
                strokePoints.append(pagePt)
                strokePressures.append(pressure)
            }

            if strokePoints.count < 2 {
                strokePoints.append(CGPoint(x: strokePoints[0].x + 0.5, y: strokePoints[0].y))
                strokePressures.append(strokePressures.first ?? 1.0)
            }

            commit(points: strokePoints, pressures: strokePressures, to: page, pageIndex: activePageIndex)
            strokePoints = []
            strokePressures = []
            activePage   = nil
        }

        func cancelDrawing() {
            guard isDrawing else { return }
            isDrawing = false
            viewModel?.isActivelyDrawing = false
            strokePoints = []
            strokePressures = []
            activePage = nil
            pdfView?.overlay.endStroke()
        }

        // ── Commit ink annotation ──────────────────────────────────────────
        private func commit(points: [CGPoint], pressures: [CGFloat], to page: PDFPage, pageIndex: Int) {
            guard points.count >= 2, let pv = pdfView else { return }

            let currentScale = max(pv.scaleFactor, 0.05)
            let pageStrokeWidth = penWidth / currentScale

            let pad: CGFloat = pageStrokeWidth * 2.0 + 8

            let xs = points.map(\.x); let ys = points.map(\.y)
            let minX = xs.min()!
            let maxX = xs.max()!
            let minY = ys.min()!
            let maxY = ys.max()!

            let bounds = CGRect(
                x: minX - pad,
                y: minY - pad,
                width: max(maxX - minX + pad * 2, 8),
                height: max(maxY - minY + pad * 2, 8)
            )

            if tool == .highlighter {
                // Aynı sayfadaki aynı renk fosforlu kalemleri birleştirerek
                // üzerinden tekrar tekrar geçildiğinde veya çizgiler kesiştiğinde
                // kat kat koyulaşmayı ve kararmayı tamamen önle
                let existingHighlighters = page.annotations.compactMap({ $0 as? DrawingAnnotation }).filter {
                    $0.isHighlighter && $0.strokeColor == penColor
                }
                if let primary = existingHighlighters.first {
                    let oldSnapshot = primary.clone()
                    if existingHighlighters.count > 1 {
                        for extra in existingHighlighters.dropFirst() {
                            primary.allStrokes.append(contentsOf: extra.effectiveStrokes)
                            page.removeAnnotation(extra)
                            viewModel?.recordWALRemoveOnly(annotation: extra, pageIndex: pageIndex)
                        }
                    }
                    primary.allStrokes.append(points)
                    primary.recomputeBounds()
                    primary.rebuildPDFKitPaths()

                    pdfView?.setNeedsDisplay(pdfView!.bounds)
                    pdfView?.documentView?.setNeedsDisplay(pdfView?.documentView?.bounds ?? .zero)

                    viewModel?.recordReplace(old: oldSnapshot, new: primary, pageIndex: pageIndex)
                    viewModel?.scheduleSave()
                    return
                }
            }

            let ann = DrawingAnnotation(bounds: bounds, forType: .ink, withProperties: nil)
            ann.rawPoints = points
            ann.allStrokes = [points]
            ann.rawPressures = pressures
            ann.strokeColor = penColor
            ann.strokeWidth = pageStrokeWidth
            ann.isHighlighter = (tool == .highlighter)
            ann.pressureExponent = AppSettings.shared.stylusPressurePreset.exponent

            let drawColor = tool == .highlighter
                ? penColor.withAlphaComponent(0.35)
                : penColor
            ann.color = drawColor

            let border = PDFBorder()
            border.lineWidth = pageStrokeWidth
            ann.border = border

            let origin = bounds.origin
            let localPoints = points.map { CGPoint(x: $0.x - origin.x, y: $0.y - origin.y) }
            let path = NSBezierPath()
            path.lineWidth = pageStrokeWidth
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.move(to: localPoints[0])
            for i in 1..<localPoints.count {
                path.line(to: localPoints[i])
            }
            ann.add(path)

            ann.shouldDisplay = true
            ann.shouldPrint = true

            page.addAnnotation(ann)

            pdfView?.setNeedsDisplay(pdfView!.bounds)
            pdfView?.documentView?.setNeedsDisplay(pdfView?.documentView?.bounds ?? .zero)

            viewModel?.recordAdd(annotation: ann, pageIndex: pageIndex)
            viewModel?.scheduleSave()
        }

        // ── Erase ──────────────────────────────────────────────────────────
        private func erase(at pagePt: CGPoint, on page: PDFPage, pageIndex: Int) {
            let currentScale = max(pdfView?.scaleFactor ?? 1.0, 0.05)
            let radius: CGFloat = AppSettings.shared.eraserRadius / currentScale
            let hitRect = CGRect(x: pagePt.x - radius, y: pagePt.y - radius,
                                 width: radius * 2,    height: radius * 2)

            let toRemove = page.annotations.filter { ann in
                if let drawAnn = ann as? DrawingAnnotation {
                    return drawAnn.hitTest(pagePoint: pagePt, radius: radius)
                }
                return ann.bounds.insetBy(dx: -radius, dy: -radius).intersects(hitRect)
            }
            guard !toRemove.isEmpty else { return }

            for ann in toRemove {
                if let drawAnn = ann as? DrawingAnnotation, drawAnn.isHighlighter && drawAnn.effectiveStrokes.count > 1 {
                    let oldSnapshot = drawAnn.clone()
                    let remaining = drawAnn.removingStrokes(at: pagePt, radius: radius)
                    if remaining.count < drawAnn.effectiveStrokes.count {
                        if remaining.isEmpty {
                            page.removeAnnotation(drawAnn)
                            viewModel?.recordRemove(annotation: drawAnn, pageIndex: pageIndex)
                        } else {
                            drawAnn.allStrokes = remaining
                            drawAnn.recomputeBounds()
                            drawAnn.rebuildPDFKitPaths()
                            viewModel?.recordReplace(old: oldSnapshot, new: drawAnn, pageIndex: pageIndex)
                        }
                    }
                } else {
                    page.removeAnnotation(ann)
                    viewModel?.recordRemove(annotation: ann, pageIndex: pageIndex)
                }
            }
            pdfView?.setNeedsDisplay(pdfView!.bounds)
            pdfView?.documentView?.setNeedsDisplay(pdfView?.documentView?.bounds ?? .zero)
            viewModel?.scheduleSave()
        }
    }
}

// MARK: - Live Stroke & Eraser Overlay
final class StrokeOverlayView: NSView {
    weak var pdfView: AnnotatablePDFView?

    private var drawPath = NSBezierPath()
    private var drawColor = NSColor.red
    private var drawAlpha: CGFloat = 1
    private var isDrawing = false

    private var livePoints: [CGPoint] = []
    private var liveWidths: [CGFloat] = []
    private var baseStrokeWidth: CGFloat = 3
    private var hasVariableWidths: Bool = false

    var isEraserMode = false
    var eraserPoint: CGPoint?
    var eraserRadius: CGFloat = 20

    var hoveredTextRect: NSRect?
    private var stylusObserverID: UUID?

    override init(frame: CGRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.isOpaque = false
    }
    required init?(coder: NSCoder) { super.init(coder: coder) }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let id = stylusObserverID {
            StylusManager.shared.removeDirectTouchObserver(id)
            stylusObserverID = nil
        }
        if window != nil {
            stylusObserverID = StylusManager.shared.addDirectTouchObserver { [weak self] isTouching, pressure, deviceType in
                self?.handleDirectStylusEvent(isTouching: isTouching, pressure: pressure, deviceType: deviceType)
            }
        }
    }

    private func handleDirectStylusEvent(isTouching: Bool, pressure: CGFloat, deviceType: NSEvent.PointingDeviceType) {
        guard let pv = pdfView,
              let c = pv.coordinator,
              let win = self.window,
              win.isVisible,
              win.attachedSheet == nil,
              AppSettings.shared.stylusEnabled else {
            return
        }

        let winPt = win.mouseLocationOutsideOfEventStream
        let viewPt = convert(winPt, from: nil)

        // El Aracı modunda doğrudan kalem dokunuşları el ile kaydırmaya (hand pan) yönlendirilir
        if c.tool == .none {
            if isTouching {
                if !pv.isHandPanningActive {
                    pv.beginHandPanning(at: winPt)
                } else {
                    pv.continueHandPanning(to: winPt)
                }
            } else {
                if pv.isHandPanningActive {
                    pv.endHandPanning()
                }
            }
            return
        }

        if isTouching {
            if c.isDrawing {
                pv.currentCursor().set()
                c.beginOrContinueDirectStylus(at: viewPt, pressure: pressure, deviceType: deviceType)
            } else {
                if win.contentView?.hitTest(winPt) === self {
                    pv.currentCursor().set()
                    c.beginOrContinueDirectStylus(at: viewPt, pressure: pressure, deviceType: deviceType)
                }
            }
        } else {
            if c.isDrawing {
                c.endDirectStylus(at: viewPt, deviceType: deviceType)
            }
        }
    }

    // Sadece PDF sayfası üzerindeyken ve toolbar altında değilken overlay olayları yakalar
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let pv = pdfView else { return nil }

        let winHeight = pv.window?.contentView?.bounds.height ?? pv.window?.frame.height ?? 0
        let winPt = pv.convert(point, to: nil)
        if winPt.y >= winHeight - 52 {
            return nil // Toolbar butonlarına erişim serbest
        }
        // Kaydırma çubuğunun (scroller) tıklamaları yakalamasına izin ver
        if let sv = pv.findScrollView(), let vs = sv.verticalScroller, !vs.isHidden {
            let scrollerPt = vs.convert(point, from: self)
            if vs.bounds.contains(scrollerPt) {
                return nil
            }
        }
        if let sv = pv.findScrollView(), let hs = sv.horizontalScroller, !hs.isHidden {
            let scrollerPt = hs.convert(point, from: self)
            if hs.bounds.contains(scrollerPt) {
                return nil
            }
        }
        let page = pv.page(for: point, nearest: false)
        if page == nil {
            return nil // Sayfa dışındaki gri alanda normal serbestlik
        }
        return self
    }

    override func resetCursorRects() {
        guard let pv = pdfView else {
            super.resetCursorRects()
            return
        }
        discardCursorRects()
        addCursorRect(visibleRect, cursor: pv.currentCursor())
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas {
            removeTrackingArea(area)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect, .cursorUpdate],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
    }

    private func updateCursorForLocation(event: NSEvent) {
        guard let pv = pdfView, let win = pv.window else { return }

        let viewPt = convert(event.locationInWindow, from: nil)
        let winHeight = win.contentView?.bounds.height ?? win.frame.height
        let isOverToolbar = event.locationInWindow.y >= winHeight - 52

        // Kaydırma çubuğu üzerinde imleç ok kalmalıdır
        if let sv = pv.findScrollView(), let vs = sv.verticalScroller, !vs.isHidden {
            let scrollerPt = vs.convert(viewPt, from: self)
            if vs.bounds.contains(scrollerPt) {
                NSCursor.arrow.set()
                updateEraser(at: nil, radius: AppSettings.shared.eraserRadius)
                if hoveredTextRect != nil {
                    hoveredTextRect = nil
                    needsDisplay = true
                }
                return
            }
        }

        let page = pv.page(for: viewPt, nearest: false)

        guard let tool = pv.coordinator?.tool, tool != .none else {
            if !isOverToolbar && page != nil {
                pv.currentCursor().set()
            } else {
                NSCursor.arrow.set()
            }
            if hoveredTextRect != nil {
                hoveredTextRect = nil
                needsDisplay = true
            }
            return
        }

        if !isOverToolbar && page != nil {
            pv.currentCursor().set()
            if tool == .eraser {
                updateEraser(at: viewPt, radius: AppSettings.shared.eraserRadius)
            } else {
                updateEraser(at: nil, radius: AppSettings.shared.eraserRadius)
            }

            if tool == .text, let pg = page {
                let pagePt = pv.convert(viewPt, to: pg)
                if let targetRect = pv.coordinator?.detectTextBounds(at: pagePt, on: pg) {
                    let viewRect = pv.convert(targetRect, from: pg)
                    hoveredTextRect = viewRect.insetBy(dx: -4, dy: -2)
                } else {
                    hoveredTextRect = nil
                }
                needsDisplay = true
            } else {
                if hoveredTextRect != nil {
                    hoveredTextRect = nil
                    needsDisplay = true
                }
            }
        } else {
            NSCursor.arrow.set()
            updateEraser(at: nil, radius: AppSettings.shared.eraserRadius)
            if hoveredTextRect != nil {
                hoveredTextRect = nil
                needsDisplay = true
            }
        }
    }

    override func cursorUpdate(with event: NSEvent) {
        updateCursorForLocation(event: event)
    }

    override func mouseEntered(with event: NSEvent) {
        updateCursorForLocation(event: event)
        super.mouseEntered(with: event)
    }

    override func mouseMoved(with event: NSEvent) {
        updateCursorForLocation(event: event)

        guard let pv = pdfView, let c = pv.coordinator else {
            return
        }

        if c.tool == .none {
            if pv.isHandPanningActive {
                pv.continueHandPanning(to: event.locationInWindow)
            }
            return
        }

        if StylusManager.shared.isTipTouching && AppSettings.shared.stylusEnabled {
            let winPt = event.locationInWindow
            let viewPt = convert(winPt, from: nil)
            let p = max(StylusManager.shared.currentPressure, CGFloat(event.pressure))
            if c.isDrawing || window?.contentView?.hitTest(winPt) === self {
                pv.currentCursor().set()
                c.beginOrContinueDirectStylus(
                    at: viewPt,
                    pressure: p,
                    deviceType: StylusManager.shared.currentDeviceType
                )
            }
        }
    }

    override func mouseExited(with event: NSEvent) {
        updateEraser(at: nil, radius: AppSettings.shared.eraserRadius)
        hoveredTextRect = nil
        needsDisplay = true
        NSCursor.arrow.set()
        super.mouseExited(with: event)
    }

    override func tabletPoint(with event: NSEvent) {
        let pressure = CGFloat(event.pressure)
        StylusManager.shared.registerStylusEvent(type: event.safePointingDeviceType, pressure: pressure, inProximity: true)
        super.tabletPoint(with: event)
    }

    override func tabletProximity(with event: NSEvent) {
        let entering = event.isEnteringProximity
        let deviceType = event.safePointingDeviceType
        StylusManager.shared.registerStylusEvent(type: deviceType, pressure: 0, inProximity: entering)

        let settings = AppSettings.shared
        if entering && settings.stylusEnabled && settings.stylusEraserTipEnabled {
            if deviceType == .eraser {
                if pdfView?.coordinator?.tool != .eraser {
                    pdfView?.coordinator?.previousToolBeforeEraserTip = pdfView?.coordinator?.tool
                    pdfView?.coordinator?.setTool(.eraser)
                }
            } else if deviceType == .pen {
                if let prev = pdfView?.coordinator?.previousToolBeforeEraserTip {
                    pdfView?.coordinator?.setTool(prev)
                    pdfView?.coordinator?.previousToolBeforeEraserTip = nil
                }
            }
        }
        super.tabletProximity(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        guard let pv = pdfView, let c = pv.coordinator else {
            super.mouseDown(with: event)
            return
        }

        if c.tool == .none {
            pv.beginHandPanning(at: event.locationInWindow)
            return
        }

        let isStylus = event.isStylusOrTabletEvent
        let settings = AppSettings.shared

        // Palm Rejection: If user enabled "Yalnızca Kalemle Çiz" and this is NOT a stylus
        if settings.stylusEnabled && settings.stylusPalmRejection && !isStylus {
            pv.mouseDown(with: event)
            return
        }

        pv.currentCursor().set()
        let viewPt = convert(event.locationInWindow, from: nil)
        c.mouseDown(at: viewPt, event: event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let pv = pdfView, let c = pv.coordinator else {
            super.mouseDragged(with: event)
            return
        }

        if c.tool == .none {
            pv.continueHandPanning(to: event.locationInWindow)
            return
        }

        let isStylus = event.isStylusOrTabletEvent
        let settings = AppSettings.shared

        if settings.stylusEnabled && settings.stylusPalmRejection && !isStylus {
            pv.mouseDragged(with: event)
            return
        }

        pv.currentCursor().set()
        let viewPt = convert(event.locationInWindow, from: nil)
        if c.tool == .eraser {
            updateEraser(at: viewPt, radius: settings.eraserRadius)
        }
        c.mouseDragged(at: viewPt, event: event)
    }

    override func mouseUp(with event: NSEvent) {
        guard let pv = pdfView, let c = pv.coordinator else {
            super.mouseUp(with: event)
            return
        }

        if c.tool == .none {
            pv.endHandPanning()
            return
        }

        let isStylus = event.isStylusOrTabletEvent
        let settings = AppSettings.shared

        if settings.stylusEnabled && settings.stylusPalmRejection && !isStylus {
            pv.mouseUp(with: event)
            return
        }

        pv.currentCursor().set()
        let viewPt = convert(event.locationInWindow, from: nil)
        if c.tool == .eraser {
            updateEraser(at: viewPt, radius: settings.eraserRadius)
        }
        c.mouseUp(at: viewPt, event: event)
    }

    override func magnify(with event: NSEvent) {
        pdfView?.magnify(with: event)
    }

    override func smartMagnify(with event: NSEvent) {
        pdfView?.smartMagnify(with: event)
    }

    override func scrollWheel(with event: NSEvent) {
        pdfView?.scrollWheel(with: event)
    }

    func beginStroke(at pt: CGPoint, color: NSColor, lineWidth: CGFloat, alpha: CGFloat, pressure: CGFloat = 1.0) {
        drawColor = color
        drawAlpha = alpha
        baseStrokeWidth = lineWidth
        let exponent = AppSettings.shared.stylusPressurePreset.exponent
        let w = DrawingStrokeHelper.calcStrokeWidth(baseWidth: lineWidth, pressure: pressure, exponent: exponent)
        livePoints = [pt]
        liveWidths = [w]
        hasVariableWidths = false

        drawPath = NSBezierPath()
        drawPath.lineWidth = lineWidth
        drawPath.lineCapStyle  = .round
        drawPath.lineJoinStyle = .round
        drawPath.move(to: pt)
        isDrawing = true
        needsDisplay = true
    }

    func addStrokePoint(_ pt: CGPoint, pressure: CGFloat = 1.0) {
        guard isDrawing else { return }
        let exponent = AppSettings.shared.stylusPressurePreset.exponent
        let w = DrawingStrokeHelper.calcStrokeWidth(baseWidth: baseStrokeWidth, pressure: pressure, exponent: exponent)
        if abs(w - (liveWidths.last ?? baseStrokeWidth)) > 0.15 {
            hasVariableWidths = true
        }
        livePoints.append(pt)
        liveWidths.append(w)
        drawPath.line(to: pt)
        needsDisplay = true
    }

    func endStroke() {
        isDrawing = false
        livePoints = []
        liveWidths = []
        hasVariableWidths = false
        drawPath = NSBezierPath()
        needsDisplay = true
    }

    func updateEraser(at pt: CGPoint?, radius: CGFloat) {
        eraserPoint = pt
        eraserRadius = radius
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        if isDrawing {
            if drawAlpha < 0.9, let ctx = NSGraphicsContext.current?.cgContext {
                // Fosforlu Kalem canlı çizimi:
                // Canlı çizim sırasında dahi aynı yerin üzerinden geçildiğinde (zikzak veya geri dönüşlerde)
                // kat kat koyulaşmayı önlemek için transparency layer içinde %100 opak renkle çizilir
                // ve tüm canlı hat tek seferde drawAlpha (0.35) opaklığında Multiply olarak ekrana basılır.
                ctx.saveGState()
                ctx.setBlendMode(.multiply)
                ctx.setAlpha(drawAlpha)
                ctx.beginTransparencyLayer(auxiliaryInfo: nil)
                ctx.setStrokeColor(drawColor.cgColor)
                ctx.setFillColor(drawColor.cgColor)
                ctx.setLineWidth(baseStrokeWidth)
                ctx.setLineCap(.round)
                ctx.setLineJoin(.round)

                if livePoints.count >= 2 {
                    ctx.beginPath()
                    ctx.move(to: livePoints[0])
                    for i in 1..<livePoints.count {
                        ctx.addLine(to: livePoints[i])
                    }
                    ctx.strokePath()
                }
                ctx.endTransparencyLayer()
                ctx.restoreGState()
            } else if hasVariableWidths && livePoints.count >= 2 && AppSettings.shared.stylusEnabled && AppSettings.shared.stylusPressureEnabled,
               let ctx = NSGraphicsContext.current?.cgContext {
                ctx.saveGState()
                let c = drawColor.withAlphaComponent(drawAlpha)
                ctx.setStrokeColor(c.cgColor)
                ctx.setFillColor(c.cgColor)
                ctx.setLineCap(.round)
                ctx.setLineJoin(.round)
                DrawingStrokeHelper.drawVariableWidth(in: ctx, points: livePoints, widths: liveWidths)
                ctx.restoreGState()
            } else {
                drawColor.withAlphaComponent(drawAlpha).setStroke()
                drawPath.stroke()
            }
        }

        if isEraserMode, let pt = eraserPoint {
            let rect = NSRect(
                x: pt.x - eraserRadius,
                y: pt.y - eraserRadius,
                width: eraserRadius * 2,
                height: eraserRadius * 2
            )
            let circle = NSBezierPath(ovalIn: rect)

            NSColor(calibratedRed: 1.0, green: 0.35, blue: 0.55, alpha: 0.22).setFill()
            circle.fill()

            NSColor(calibratedRed: 0.95, green: 0.15, blue: 0.4, alpha: 0.9).setStroke()
            circle.lineWidth = 1.5
            let dashes: [CGFloat] = [4.0, 3.0]
            circle.setLineDash(dashes, count: 2, phase: 0)
            circle.stroke()
        }

        // Metin modunda hover efekti (sadece text modunda!)
        if let pv = pdfView, pv.coordinator?.tool == .text, let hoverRect = hoveredTextRect {
            let path = NSBezierPath(roundedRect: hoverRect, xRadius: 4, yRadius: 4)
            NSColor.controlAccentColor.withAlphaComponent(0.12).setFill()
            path.fill()
            NSColor.controlAccentColor.withAlphaComponent(0.75).setStroke()
            path.lineWidth = 1.2
            let dashes: [CGFloat] = [4.0, 3.0]
            path.setLineDash(dashes, count: 2, phase: 0)
            path.stroke()
        }
    }
}

// MARK: - Prominent High-Contrast Scroller
final class ProminentScroller: NSScroller {
    override class var isCompatibleWithOverlayScrollers: Bool {
        return true
    }

    override var alphaValue: CGFloat {
        get { return super.alphaValue }
        set {
            super.alphaValue = max(newValue, 0.75)
        }
    }

    override func drawKnob() {
        let knobRect = rect(for: .knob)
        guard !knobRect.isEmpty else { return }

        let inset = knobRect.insetBy(dx: 2, dy: 1)
        guard inset.width > 0, inset.height > 0 else { return }
        let path = NSBezierPath(roundedRect: inset, xRadius: 4, yRadius: 4)

        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let knobColor = isDark
            ? NSColor(white: 0.75, alpha: 0.95)
            : NSColor(white: 0.30, alpha: 0.95)

        knobColor.setFill()
        path.fill()

        let strokeColor = isDark
            ? NSColor.white.withAlphaComponent(0.25)
            : NSColor.black.withAlphaComponent(0.2)
        strokeColor.setStroke()
        path.lineWidth = 0.5
        path.stroke()
    }

    override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {
        guard !slotRect.isEmpty else { return }
        let trackRect = slotRect.insetBy(dx: 1, dy: 0)
        guard trackRect.width > 0, trackRect.height > 0 else { return }
        let path = NSBezierPath(roundedRect: trackRect, xRadius: 4, yRadius: 4)

        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let trackColor = isDark
            ? NSColor(white: 0.22, alpha: 0.45)
            : NSColor(white: 0.85, alpha: 0.55)

        trackColor.setFill()
        path.fill()
    }
}

// MARK: - AnnotatablePDFView
final class AnnotatablePDFView: PDFKit.PDFView {
    weak var coordinator: PDFViewWrapper.Coordinator?
    let overlay = StrokeOverlayView()

    var activeTextBox: LiveTextBoxView?

    var pendingScrollPageIndex: Int?
    private var didPerformInitialScroll = false
    private var eventMonitor: Any?
    private(set) var isHandPanning = false
    private var panStartMouseInWindow: NSPoint = .zero
    private var panStartClipOrigin: NSPoint = .zero
    private var pageTransitionTriggeredInCurrentPan = false

    var isHandPanningActive: Bool {
        return isHandPanning
    }
    private var lastScalePublishTime: TimeInterval = 0

    /// Arama vurgulaması sırasında true — seçim engelini bypass eder
    var isSearchActive: Bool = false

    override var document: PDFKit.PDFDocument? {
        didSet {
            super.document = document
            configureScrollerIfNeeded()
        }
    }

    override init(frame: NSRect) { super.init(frame: frame); setup() }
    required init?(coder: NSCoder) { super.init(coder: coder); setup() }

    deinit {
        removeEventMonitor()
        NotificationCenter.default.removeObserver(self)
    }

    private func setup() {
        minScaleFactor = 0.1
        maxScaleFactor = 10.0
        overlay.pdfView = self
        overlay.autoresizingMask = [.width, .height]
        addSubview(overlay, positioned: .above, relativeTo: nil)
        configureScrollerIfNeeded()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleScrollNotification),
            name: NSScrollView.didLiveScrollNotification,
            object: nil
        )

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleScaleNotification),
            name: .PDFViewScaleChanged,
            object: self
        )
    }

    @objc private func handleScrollNotification() {
        activeTextBox?.updateFrameFromPageBounds()
    }

    @objc private func handleScaleNotification() {
        activeTextBox?.updateFrameFromPageBounds()
    }

    func presentTextBox(_ box: LiveTextBoxView) {
        dismissActiveTextBox(commit: true)
        self.activeTextBox = box
        box.updateFrameFromPageBounds()
        addSubview(box, positioned: .above, relativeTo: overlay)
        box.activateFocus(in: window)
    }

    func dismissActiveTextBox(commit: Bool) {
        guard let box = activeTextBox else { return }
        activeTextBox = nil
        if commit {
            box.commit()
        } else {
            box.cancel()
        }
    }

    /// Arama sonucunu vurgular ve ilgili sayfaya scroll eder.
    /// Çizim aracı aktif olsa bile seçimi gösterir.
    func searchHighlight(selection: PDFSelection) {
        isSearchActive = true
        setCurrentSelection(selection, animate: true)
        scrollSelectionToVisible(nil)
        isSearchActive = false
    }

    func findScrollView() -> NSScrollView? {
        if let sv = enclosingScrollView { return sv }
        if let sv = documentView?.enclosingScrollView { return sv }
        return subviews.first(where: { $0 is NSScrollView }) as? NSScrollView
    }

    func configureScrollerIfNeeded() {
        guard let sv = findScrollView() else { return }
        sv.hasVerticalScroller = true
        sv.autohidesScrollers = false
        if !(sv.verticalScroller is ProminentScroller) {
            let scroller = ProminentScroller()
            sv.verticalScroller = scroller
        }
        sv.verticalScroller?.alphaValue = 0.85
        sv.verticalScroller?.needsDisplay = true
    }

    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        if subview is NSScrollView {
            configureScrollerIfNeeded()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyCurrentToolCursor()
        configureScrollerIfNeeded()
        if window != nil {
            setupEventMonitor()
            performPendingScrollIfNeeded()
        } else {
            removeEventMonitor()
        }
    }

    override func layout() {
        super.layout()
        overlay.frame = bounds
        addSubview(overlay, positioned: .above, relativeTo: nil)
        if let box = activeTextBox {
            addSubview(box, positioned: .above, relativeTo: overlay)
            box.updateFrameFromPageBounds()
        }
        configureScrollerIfNeeded()
        performPendingScrollIfNeeded()
    }

    func performPendingScrollIfNeeded() {
        guard !didPerformInitialScroll,
              let rawTarget = pendingScrollPageIndex,
              let doc = document,
              doc.pageCount > 0,
              bounds.width > 50, bounds.height > 50 else { return }

        let targetIdx = min(max(0, rawTarget), doc.pageCount - 1)
        didPerformInitialScroll = true

        DispatchQueue.main.async { [weak self] in
            guard let self, let doc = self.document,
                  targetIdx < doc.pageCount,
                  let page = doc.page(at: targetIdx) else { return }

            self.go(to: page)

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                self?.coordinator?.isRestoringInitialPage = false
                self?.coordinator?.viewModel?.isRestoringInitialPage = false
            }
        }
    }

    func currentCursor() -> NSCursor {
        guard let tool = coordinator?.tool else { return isHandPanning ? .closedHand : .openHand }
        switch tool {
        case .none: return isHandPanning ? .closedHand : .openHand
        case .pen: return .penCursor
        case .highlighter: return .highlighterCursor
        case .text: return .iBeam
        case .eraser: return .eraserCursor
        }
    }

    // Sayfa içindeki imleci ayarlar; toolbar/çubuklar normal ok imleci kalır
    func applyCurrentToolCursor() {
        guard let win = window else { return }
        if !win.areCursorRectsEnabled {
            win.enableCursorRects()
        }
        win.invalidateCursorRects(for: self)
        win.invalidateCursorRects(for: overlay)
        currentCursor().set()
    }

    override func resetCursorRects() {
        discardCursorRects()
        addCursorRect(visibleRect, cursor: currentCursor())
    }

    override var currentSelection: PDFSelection? {
        get {
            if coordinator?.tool != .none && !isSearchActive { return nil }
            return super.currentSelection
        }
        set {
            if coordinator?.tool != .none && !isSearchActive {
                super.currentSelection = nil
            } else {
                super.currentSelection = newValue
            }
        }
    }

    override func setCurrentSelection(_ selection: PDFSelection?, animate: Bool) {
        if coordinator?.tool != .none && !isSearchActive {
            super.setCurrentSelection(nil, animate: false)
            return
        }
        super.setCurrentSelection(selection, animate: animate)
    }

    // MARK: - El Aracı / Sayfa Kaydırma (Hand Panning)
    func beginHandPanning(at pointInWindow: NSPoint) {
        guard let sv = findScrollView() else { return }
        isHandPanning = true
        panStartMouseInWindow = pointInWindow
        panStartClipOrigin = sv.contentView.bounds.origin
        pageTransitionTriggeredInCurrentPan = false
        NSCursor.closedHand.set()
    }

    func continueHandPanning(to pointInWindow: NSPoint) {
        guard isHandPanning, let sv = findScrollView() else { return }

        let startInClip = sv.contentView.convert(panStartMouseInWindow, from: nil)
        let curInClip = sv.contentView.convert(pointInWindow, from: nil)
        let deltaX = curInClip.x - startInClip.x
        let deltaY = curInClip.y - startInClip.y

        // Single-page modunda veya sayfa sınırındayken yukarı/aşağı veya sağa/sola çekerek sayfa değiştir
        if displayMode == .singlePage {
            if let docView = sv.documentView {
                let docBounds = docView.frame
                let clipBounds = sv.contentView.bounds
                let fitsVertically = docBounds.height <= clipBounds.height + 10
                let fitsHorizontally = docBounds.width <= clipBounds.width + 10

                if fitsVertically && fitsHorizontally && !pageTransitionTriggeredInCurrentPan {
                    let threshold: CGFloat = 45
                    if deltaY < -threshold || deltaX < -threshold {
                        if canGoToNextPage {
                            goToNextPage(nil)
                            pageTransitionTriggeredInCurrentPan = true
                            panStartMouseInWindow = pointInWindow
                            panStartClipOrigin = sv.contentView.bounds.origin
                            return
                        }
                    } else if deltaY > threshold || deltaX > threshold {
                        if canGoToPreviousPage {
                            goToPreviousPage(nil)
                            pageTransitionTriggeredInCurrentPan = true
                            panStartMouseInWindow = pointInWindow
                            panStartClipOrigin = sv.contentView.bounds.origin
                            return
                        }
                    }
                }
            }
        }

        let newOrigin = NSPoint(
            x: panStartClipOrigin.x - deltaX,
            y: panStartClipOrigin.y - deltaY
        )

        if let docView = sv.documentView {
            let docBounds = docView.frame
            let clipBounds = sv.contentView.bounds

            let minX = docBounds.minX
            let minY = docBounds.minY
            let maxX = max(minX, docBounds.maxX - clipBounds.width)
            let maxY = max(minY, docBounds.maxY - clipBounds.height)

            let clampedX = min(max(newOrigin.x, minX), maxX)
            let clampedY = min(max(newOrigin.y, minY), maxY)

            // Tek sayfa modunda dikeyde sınıra dayanıldığında da sonraki/önceki sayfaya geçebilme
            if displayMode == .singlePage && !pageTransitionTriggeredInCurrentPan {
                let threshold: CGFloat = 50
                if clampedY >= maxY - 1 && deltaY < -threshold && canGoToNextPage {
                    goToNextPage(nil)
                    pageTransitionTriggeredInCurrentPan = true
                    panStartMouseInWindow = pointInWindow
                    panStartClipOrigin = sv.contentView.bounds.origin
                    return
                } else if clampedY <= minY + 1 && deltaY > threshold && canGoToPreviousPage {
                    goToPreviousPage(nil)
                    pageTransitionTriggeredInCurrentPan = true
                    panStartMouseInWindow = pointInWindow
                    panStartClipOrigin = sv.contentView.bounds.origin
                    return
                }
            }

            sv.contentView.scroll(to: NSPoint(x: clampedX, y: clampedY))
        } else {
            sv.contentView.scroll(to: newOrigin)
        }

        sv.reflectScrolledClipView(sv.contentView)
        activeTextBox?.updateFrameFromPageBounds()
        NSCursor.closedHand.set()
    }

    func endHandPanning() {
        guard isHandPanning else { return }
        isHandPanning = false
        pageTransitionTriggeredInCurrentPan = false
        currentCursor().set()
    }

    override func mouseDown(with event: NSEvent) {
        if coordinator?.tool != .none {
            clearSelection()
            return
        }

        beginHandPanning(at: event.locationInWindow)
    }

    override func mouseDragged(with event: NSEvent) {
        if coordinator?.tool != .none {
            return
        }

        continueHandPanning(to: event.locationInWindow)
    }

    override func mouseUp(with event: NSEvent) {
        if coordinator?.tool != .none {
            clearSelection()
            return
        }

        endHandPanning()
    }

    override func areaOfInterest(for cursorLocation: NSPoint) -> PDFAreaOfInterest {
        return []
    }

    override func mouseMoved(with event: NSEvent) {
        let viewPt = convert(event.locationInWindow, from: nil)
        let winHeight = window?.contentView?.bounds.height ?? window?.frame.height ?? 0
        let isOverToolbar = event.locationInWindow.y >= winHeight - 52

        if let sv = findScrollView(), let vs = sv.verticalScroller, !vs.isHidden {
            let scrollerPt = vs.convert(viewPt, from: self)
            if vs.bounds.contains(scrollerPt) {
                NSCursor.arrow.set()
                return
            }
        }

        let page = page(for: viewPt, nearest: false)
        if !isOverToolbar && page != nil {
            currentCursor().set()
        } else {
            NSCursor.arrow.set()
        }
    }

    override func cursorUpdate(with event: NSEvent) {
        mouseMoved(with: event)
    }

    override func tabletPoint(with event: NSEvent) {
        let pressure = CGFloat(event.pressure)
        StylusManager.shared.registerStylusEvent(type: event.safePointingDeviceType, pressure: pressure, inProximity: true)
        super.tabletPoint(with: event)
    }

    override func tabletProximity(with event: NSEvent) {
        let entering = event.isEnteringProximity
        let deviceType = event.safePointingDeviceType
        StylusManager.shared.registerStylusEvent(type: deviceType, pressure: 0, inProximity: entering)
        super.tabletProximity(with: event)
    }

    // MARK: - Event Monitor for Pinch & Scroll Wheel Zoom
    func setupEventMonitor() {
        guard eventMonitor == nil else { return }
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .magnify, .smartMagnify, .tabletPoint, .tabletProximity]) { [weak self] event in
            guard let self = self,
                  let win = self.window,
                  event.window == win else {
                return event
            }

            switch event.type {
            case .tabletPoint:
                StylusManager.shared.registerStylusEvent(type: event.safePointingDeviceType, pressure: CGFloat(event.pressure), inProximity: true)
                return event

            case .tabletProximity:
                StylusManager.shared.registerStylusEvent(type: event.safePointingDeviceType, pressure: 0, inProximity: event.isEnteringProximity)
                return event

            default:
                break
            }

            let locInView = self.convert(event.locationInWindow, from: nil)
            guard self.bounds.contains(locInView) else {
                return event
            }

            // Top toolbar: pass through
            let winHeight = win.contentView?.bounds.height ?? win.frame.height
            if event.locationInWindow.y >= winHeight - 52 {
                return event
            }

            // Vertical scrollbar: pass through
            if let sv = self.findScrollView(), let vs = sv.verticalScroller, !vs.isHidden {
                let scrollerPt = vs.convert(locInView, from: self)
                if vs.bounds.contains(scrollerPt) {
                    return event
                }
            }

            // Do not zoom while actively dragging a stroke
            if self.coordinator?.viewModel?.isActivelyDrawing == true {
                return event
            }

            switch event.type {
            case .magnify:
                self.handleTrackpadMagnify(event: event)
                return nil

            case .smartMagnify:
                self.handleTrackpadSmartMagnify(event: event)
                return nil

            case .scrollWheel:
                let isTrackpad = event.hasPreciseScrollingDeltas
                let isModifier = event.modifierFlags.contains(.command) ||
                                 event.modifierFlags.contains(.control) ||
                                 event.modifierFlags.contains(.option)
                let isDirectMouseZoom = !isTrackpad && AppSettings.shared.scrollWheelZoomsDirectly

                if isModifier || isDirectMouseZoom {
                    self.handleScrollWheelZoom(event: event)
                    return nil
                }

                // 2 parmakla serbest gezinme (Trackpad Pan) veya normal fare kaydırma:
                // Doğrudan NSScrollView'a ilet
                if let sv = self.findScrollView() {
                    sv.scrollWheel(with: event)
                    return nil
                }
                return event

            default:
                return event
            }
        }
    }

    func removeEventMonitor() {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
    }

    // MARK: - Smooth Anchor-Point Zooming
    func zoom(to targetScale: CGFloat, centeredAt mouseLocation: NSPoint) {
        guard let docView = documentView,
              let sv = findScrollView() else {
            scaleFactor = targetScale
            return
        }

        let clampedScale = min(max(targetScale, minScaleFactor), maxScaleFactor)
        guard abs(clampedScale - scaleFactor) > 0.0005 else { return }

        let clipView = sv.contentView
        let ptInDocView = docView.convert(mouseLocation, from: self)

        scaleFactor = clampedScale
        layoutDocumentView()

        let newOrigin = NSPoint(
            x: ptInDocView.x - (mouseLocation.x / clampedScale),
            y: ptInDocView.y - (mouseLocation.y / clampedScale)
        )
        clipView.scroll(to: newOrigin)
        sv.reflectScrolledClipView(clipView)

        activeTextBox?.updateFrameFromPageBounds()

        let now = CACurrentMediaTime()
        if now - lastScalePublishTime > 0.08 {
            lastScalePublishTime = now
            DispatchQueue.main.async { [weak self] in
                self?.coordinator?.viewModel?.zoomScalePercent = Int(round(clampedScale * 100))
                self?.coordinator?.viewModel?.isAutoScaled = false
            }
        }
    }

    func zoomToFitWidth() {
        autoScales = true
        layoutDocumentView()
        coordinator?.viewModel?.isAutoScaled = true
        coordinator?.viewModel?.zoomScalePercent = Int(round(scaleFactor * 100))
        activeTextBox?.updateFrameFromPageBounds()
    }

    func handleTrackpadMagnify(event: NSEvent) {
        let mouseLocation = convert(event.locationInWindow, from: nil)
        let delta = event.magnification
        guard abs(delta) > 0.0001 else { return }

        let multiplier = 1.0 + delta
        let targetScale = scaleFactor * multiplier
        zoom(to: targetScale, centeredAt: mouseLocation)
    }

    func handleTrackpadSmartMagnify(event: NSEvent) {
        let mouseLocation = convert(event.locationInWindow, from: nil)
        let fitScale = scaleFactorForSizeToFit

        if autoScales || scaleFactor <= (fitScale * 1.15) {
            let targetScale = max(fitScale * 2.0, 1.8)
            zoom(to: targetScale, centeredAt: mouseLocation)
        } else {
            zoomToFitWidth()
        }
    }

    func handleScrollWheelZoom(event: NSEvent) {
        let mouseLocation = convert(event.locationInWindow, from: nil)
        var factor: CGFloat = 1.0

        if event.hasPreciseScrollingDeltas {
            let delta = event.scrollingDeltaY
            guard abs(delta) > 0.02 else { return }
            factor = 1.0 + (delta * 0.008)
        } else {
            let delta = event.scrollingDeltaY != 0 ? event.scrollingDeltaY : event.deltaY
            guard abs(delta) > 0.01 else { return }
            if delta > 0 {
                factor = 1.12
            } else {
                factor = 1.0 / 1.12
            }
        }

        factor = min(max(factor, 0.7), 1.4)
        let targetScale = scaleFactor * factor
        zoom(to: targetScale, centeredAt: mouseLocation)
    }

    func handleScrollWheel(event: NSEvent) {
        let isTrackpad = event.hasPreciseScrollingDeltas
        let isModifier = event.modifierFlags.contains(.command) ||
                         event.modifierFlags.contains(.control) ||
                         event.modifierFlags.contains(.option)
        let isDirectMouseZoom = !isTrackpad && AppSettings.shared.scrollWheelZoomsDirectly

        if isModifier || isDirectMouseZoom {
            handleScrollWheelZoom(event: event)
        } else {
            guard let sv = findScrollView() else {
                super.scrollWheel(with: event)
                return
            }
            sv.scrollWheel(with: event)
        }
    }

    override func magnify(with event: NSEvent) {
        handleTrackpadMagnify(event: event)
    }

    override func smartMagnify(with event: NSEvent) {
        handleTrackpadSmartMagnify(event: event)
    }

    override func scrollWheel(with event: NSEvent) {
        handleScrollWheel(event: event)
    }
}
