import SwiftUI
import PDFKit
import AppKit

// MARK: - Settings Tab Enum
enum SettingsTab: String, CaseIterable, Identifiable {
    case reading   = "Okuma & Gezinme"
    case tools     = "Çizim & Araçlar"
    case stylus    = "Kalem & Tablet"
    case data      = "Geçmiş & Bellek"
    case shortcuts = "Kısayollar"
    case about     = "Hakkında"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .reading:   return "book.pages.fill"
        case .tools:     return "pencil.tip.crop.circle.fill"
        case .stylus:    return "applepencil.and.scribble"
        case .data:      return "clock.arrow.circlepath"
        case .shortcuts: return "command"
        case .about:     return "info.circle.fill"
        }
    }

    var badgeColor: Color {
        switch self {
        case .reading:   return .blue
        case .tools:     return .orange
        case .stylus:    return .indigo
        case .data:      return .purple
        case .shortcuts: return .teal
        case .about:     return .gray
        }
    }

    var subtitle: String {
        switch self {
        case .reading:   return "Sayfa görüntüleme modu ve sayfa hatırlama seçenekleri"
        case .tools:     return "Silgi boyutu ve otomatik kaydetme tercihleri"
        case .stylus:    return "Harici grafik tablet, dijital kalem ve dinamik basınç tercihleri"
        case .data:      return "Kayıtlı konumlar ve son kullanılan dosyalar yönetimi"
        case .shortcuts: return "Hızlı kullanım için klavye kısayolları tablosu"
        case .about:     return "Uygulama sürümü, özellikler ve sistem bilgileri"
        }
    }
}

// MARK: - Main Settings View
struct SettingsView: View {
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var stylusManager = StylusManager.shared
    @Environment(\.dismiss) private var dismiss

    @State private var selectedTab: SettingsTab = AppState.shared.selectedSettingsTab
    @State private var showClearPagesAlert = false
    @State private var showClearRecentAlert = false
    @State private var showClearVaultAlert = false
    @State private var bannerText: String? = nil
    @State private var stylusTestClearTrigger = 0
    @State private var vaultCount: Int = 0
    @State private var vaultBytes: Int64 = 0
    @State private var walCount: Int = 0
    @State private var walBytes: Int64 = 0

    var body: some View {
        HStack(spacing: 0) {
            // Sol Kenar Çubuğu (Responsive Sidebar)
            sidebar
                .frame(minWidth: 175, idealWidth: 190, maxWidth: 210)

            Divider()

            // Sağ İçerik Alanı (Responsive Detail Pane)
            VStack(spacing: 0) {
                detailHeader

                Divider()

                ZStack(alignment: .bottom) {
                    ScrollView(.vertical, showsIndicators: true) {
                        VStack(spacing: 18) {
                            switch selectedTab {
                            case .reading:
                                readingTab
                            case .tools:
                                toolsTab
                            case .stylus:
                                stylusTab
                            case .data:
                                dataTab
                            case .shortcuts:
                                shortcutsTab
                            case .about:
                                aboutTab
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.vertical, 18)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    // Alt Bildirim Hapı (Toast Banner)
                    if let banner = bannerText {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                                .font(.system(size: 13))
                            Text(banner)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(.regularMaterial, in: Capsule())
                        .overlay(Capsule().stroke(Color.primary.opacity(0.1), lineWidth: 1))
                        .shadow(color: .black.opacity(0.12), radius: 6, y: 3)
                        .padding(.bottom, 14)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(NSColor.windowBackgroundColor))
        }
        // Responsive Pencere Sınırları (Taşma ve sığmama sorunlarını önler)
        .frame(
            minWidth: 580,
            idealWidth: 670,
            maxWidth: 860,
            minHeight: 460,
            idealHeight: 520,
            maxHeight: 760
        )
        .alert("Kayıtlı Sayfa Konumlarını Sıfırla", isPresented: $showClearPagesAlert) {
            Button("Vazgeç", role: .cancel) {}
            Button("Sıfırla", role: .destructive) {
                settings.clearSavedPages()
                showToast("Tüm kayıtlı sayfa konumları sıfırlandı.")
            }
        } message: {
            Text("Tüm PDF belgeleri için hatırlanan son sayfa konumları silinecektir. Açılacak belgeler 1. sayfadan başlayacaktır.")
        }
        .alert("Son Kullanılan Dosyaları Temizle", isPresented: $showClearRecentAlert) {
            Button("Vazgeç", role: .cancel) {}
            Button("Temizle", role: .destructive) {
                settings.clearRecentFiles()
                AppState.shared.clearRecentFiles()
                showToast("Son kullanılan dosyalar listesi temizlendi.")
            }
        } message: {
            Text("Başlangıç ekranındaki ve Dosya menüsündeki son açılan belgeler listesi temizlenecektir. Bilgisayarınızdaki orijinal dosyalar etkilenmez.")
        }
        .alert("Silinen Sayfalar Kasasını Temizle", isPresented: $showClearVaultAlert) {
            Button("Vazgeç", role: .cancel) {}
            Button("Kasayı Temizle", role: .destructive) {
                DeletedPageVault.shared.clearAll()
                refreshProtectionStats()
                showToast("Silinen Sayfalar Kasası temizlendi.")
            }
        } message: {
            Text("Kasada saklanan tüm silinmiş sayfalar kalıcı olarak silinecektir. Açık veya kayıtlı PDF dosyalarınız etkilenmez.")
        }
        .onAppear {
            selectedTab = AppState.shared.selectedSettingsTab
            refreshProtectionStats()
        }
        .onReceive(NotificationCenter.default.publisher(for: .deletedPageVaultDidChange)) { _ in
            refreshProtectionStats()
        }
        .onReceive(NotificationCenter.default.publisher(for: .walStateDidChange)) { _ in
            refreshProtectionStats()
        }
        .onChange(of: AppState.shared.selectedSettingsTab) { newTab in
            selectedTab = newTab
        }
    }

    // MARK: - Sol Kenar Çubuğu (Sidebar)
    private var sidebar: some View {
        VStack(spacing: 0) {
            // Üst Başlık & Uygulama Rozeti
            HStack(spacing: 9) {
                Image(nsImage: NSApplication.shared.applicationIconImage)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 26, height: 26)
                    .shadow(color: .black.opacity(0.15), radius: 2, y: 1)

                VStack(alignment: .leading, spacing: 1) {
                    Text("Ayarlar")
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(.primary)
                    Text("ExamPDF")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }

                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.top, 14)
            .padding(.bottom, 12)

            Divider()
                .padding(.horizontal, 10)
                .padding(.bottom, 8)

            // Menü Öğeleri Listesi
            VStack(spacing: 3) {
                ForEach(SettingsTab.allCases) { tab in
                    SidebarTabButton(
                        tab: tab,
                        isSelected: selectedTab == tab
                    ) {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            selectedTab = tab
                        }
                    }
                }
            }
            .padding(.horizontal, 8)

            Spacer()
        }
        .background(Color(NSColor.controlBackgroundColor).opacity(0.5))
    }

    // MARK: - Sağ Üst Başlık Çubuğu
    private var detailHeader: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(selectedTab.rawValue)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.primary)

                Text(selectedTab.subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .layoutPriority(0)

            Spacer(minLength: 12)

            Button("Kapat") {
                AppState.shared.showSettings = false
                dismiss()
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
            .keyboardShortcut(.cancelAction)
            .help("Ayarlar penceresini kapat (Esc)")
            .layoutPriority(1)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(Color(NSColor.controlBackgroundColor).opacity(0.35))
    }

    // MARK: - 1. Okuma & Gezinme Sekmesi
    private var readingTab: some View {
        VStack(alignment: .leading, spacing: 18) {
            // Kaldığı Sayfadan Devam Et
            VStack(alignment: .leading, spacing: 8) {
                SettingsSectionHeader(title: "Sayfa Konumu Hatırlama")

                SettingsCard {
                    SettingsRow(
                        title: "Kaldığım Sayfadan Devam Et",
                        subtitle: "Daha önce açtığınız PDF'lerde son kalınan sayfa otomatik hatırlanır ve belge açıldığında o sayfadan başlatılır.",
                        icon: "bookmark.fill",
                        iconColor: .blue
                    ) {
                        Toggle("", isOn: $settings.resumeLastPageEnabled)
                            .toggleStyle(.switch)
                            .labelsHidden()
                    }

                    if settings.resumeLastPageEnabled {
                        Divider()
                            .padding(.vertical, 2)

                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                                .font(.system(size: 12))
                            Text("Otomatik sayfa hatırlama etkin. Belgeleri kapatırken son konum anında kaydedilir.")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.top, 2)
                    }
                }
            }

            // Varsayılan Sayfa Akış Düzeni
            VStack(alignment: .leading, spacing: 8) {
                SettingsSectionHeader(title: "Varsayılan Sayfa Akışı")

                SettingsCard {
                    Text("Yeni açılan belgelerde uygulanacak varsayılan sayfa düzenini seçin:")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 10) {
                        ForEach(AppDisplayMode.allCases) { mode in
                            DisplayModeCard(
                                mode: mode,
                                isSelected: settings.displayMode == mode
                            ) {
                                withAnimation(.easeInOut(duration: 0.15)) {
                                    settings.displayMode = mode
                                }
                            }
                        }
                    }
                    .padding(.top, 4)
                }
            }

            // Yakınlaştırma & Fare Davranışı
            VStack(alignment: .leading, spacing: 8) {
                SettingsSectionHeader(title: "Yakınlaştırma & Fare Davranışı")

                SettingsCard {
                    SettingsRow(
                        title: "Fare Tekerleği ile Doğrudan Yakınlaştır",
                        subtitle: "Etkinleştirildiğinde tuşa basmadan fare tekerleğini kaydırarak belgeyi doğrudan yakınlaştırıp uzaklaştırabilirsiniz. Kapalıyken ⌘ Command veya ⌃ Control tuşuna basarak yakınlaştırılır.",
                        icon: "cursorarrow.motionlines",
                        iconColor: .teal
                    ) {
                        Toggle("", isOn: $settings.scrollWheelZoomsDirectly)
                            .toggleStyle(.switch)
                            .labelsHidden()
                    }

                    Divider()
                        .padding(.vertical, 2)

                    VStack(alignment: .leading, spacing: 9) {
                        featureBullet(
                            icon: "hand.draw.fill",
                            title: "2 Parmak ile Büyütme (Trackpad Pinch)",
                            desc: "Trackpad üzerinde iki parmağınızı açıp kapatarak belgeyi dilediğiniz gibi pürüzsüzce yakınlaştırıp uzaklaştırabilirsiniz."
                        )
                        featureBullet(
                            icon: "hand.tap.fill",
                            title: "2 Parmakla Çift Dokunma (Akıllı Zoom)",
                            desc: "Trackpad'e iki parmakla çift dokunarak sayfayı anında büyütebilir veya sayfaya sığdırabilirsiniz."
                        )
                        featureBullet(
                            icon: "command",
                            title: "⌘ / ⌃ / ⌥ + Fare Tekerleği",
                            desc: "Command, Control veya Option tuşuna basılı tutarak fare tekerleğini kaydırdığınızda imlecin tam altındaki noktaya akıllıca yakınlaşırsınız."
                        )
                    }
                    .padding(.top, 2)
                }
            }

            // Cevap Anahtarı Yüzen Butonu
            VStack(alignment: .leading, spacing: 8) {
                SettingsSectionHeader(title: "Cevap Anahtarı (Hızlı Atlama)")

                SettingsCard {
                    SettingsRow(
                        title: "Sağ Kenar Yüzen Butonunu Göster",
                        subtitle: "PDF sayfasının sağ kenarında yüzen Cevap Anahtarı butonunu görüntüler. Kapatıldığında üst araç çubuğundaki Cevap butonu veya ⌘J kısayolu ile geçiş yapılmaya devam edilebilir.",
                        icon: "key.horizontal.fill",
                        iconColor: .orange
                    ) {
                        Toggle("", isOn: $settings.showQuickJumpFloatingWidget)
                            .toggleStyle(.switch)
                            .labelsHidden()
                    }
                }
            }
        }
    }

    // MARK: - 2. Çizim & Araçlar Sekmesi
    private var toolsTab: some View {
        VStack(alignment: .leading, spacing: 18) {
            // Otomatik Kaydetme
            VStack(alignment: .leading, spacing: 8) {
                SettingsSectionHeader(title: "Kaydetme Davranışı")

                SettingsCard {
                    VStack(spacing: 12) {
                        SettingsRow(
                            title: "Çizimleri Otomatik Kaydet",
                            subtitle: "Kalem veya silgi ile yapılan değişiklikler arka planda orijinal PDF dosyasına anında ve kesintisiz kaydedilir.",
                            icon: "square.and.arrow.down.fill",
                            iconColor: .orange
                        ) {
                            Toggle("", isOn: $settings.autoSaveEnabled)
                                .toggleStyle(.switch)
                                .labelsHidden()
                        }

                        Divider()

                        SettingsRow(
                            title: "Değişiklikleri PDF'e İşleyerek Kaydet (Evrensel Uyumluluk)",
                            subtitle: "Çizimler, fosforlu işaretlemeler ve metinler doğrudan PDF sayfa katmanına vektörel olarak işlenir ve dosyanın üstüne kaydedilir; Önizleme, Chrome, Adobe, WhatsApp ve mobil uygulamalarda birebir görünür.",
                            icon: "checkmark.seal.fill",
                            iconColor: .green
                        ) {
                            Toggle("", isOn: $settings.embedChangesIntoPDFEnabled)
                                .toggleStyle(.switch)
                                .labelsHidden()
                        }
                    }
                }
            }

            // Harici Kalem & Grafik Tablet Hızlı Yönlendirme Kartı
            VStack(alignment: .leading, spacing: 8) {
                SettingsSectionHeader(title: "Harici Kalem & Grafik Tablet")

                SettingsCard {
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.indigo.opacity(0.12))
                                .frame(width: 36, height: 36)

                            Image(systemName: "applepencil.and.scribble")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(Color.indigo)
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text("Kalem & Tablet Yapılandırması")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(.primary)

                                if settings.stylusEnabled {
                                    Text("Etkin")
                                        .font(.system(size: 10, weight: .bold))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.green.opacity(0.15), in: Capsule())
                                        .foregroundStyle(.green)
                                }
                            }

                            Text("XP-Pen, Wacom, Huion, 8 kısayol tuşu (ExpressKey), dinamik basınç hassasiyeti ve canlı test tuvali")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        Button {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                selectedTab = .stylus
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text("Kalem Ayarlarına Git")
                                Image(systemName: "arrow.right")
                                    .font(.system(size: 10, weight: .bold))
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.regular)
                    }
                    .padding(.vertical, 3)
                }
            }

            // Silgi Boyutu ve Canlı Önizleme
            VStack(alignment: .leading, spacing: 8) {
                SettingsSectionHeader(title: "Silgi Aracı Yapılandırması")

                SettingsCard {
                    VStack(alignment: .leading, spacing: 14) {
                        // 1. Başlık Satırı: İkon, Açıklama ve Mevcut Boyut Rozeti
                        HStack(alignment: .center, spacing: 12) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Color.pink.opacity(0.14))
                                    .frame(width: 32, height: 32)

                                Image(systemName: "eraser.fill")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(Color.pink)
                            }

                            VStack(alignment: .leading, spacing: 2) {
                                Text("Silgi Boyutu")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(.primary)

                                Text("PDF belgelerindeki çizimleri temizleme etki alanını belirleyin.")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }

                            Spacer(minLength: 8)

                            // Seçili Boyut Rozeti (Pink Capsule)
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(Color.pink)
                                    .frame(width: 6, height: 6)

                                Text("\(Int(settings.eraserRadius)) pt")
                                    .font(.system(size: 11.5, weight: .bold, design: .rounded))
                                    .foregroundStyle(Color.pink)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(Color.pink.opacity(0.12), in: Capsule())
                        }

                        Divider()

                        // 2. Hazır Boyut Seçenekleri (3 Kart Yan Yana)
                        HStack(spacing: 10) {
                            ForEach(EraserSizePreset.allCases) { preset in
                                EraserPresetCard(
                                    preset: preset,
                                    isSelected: abs(Double(settings.eraserRadius) - preset.rawValue) < 0.5
                                ) {
                                    withAnimation(.easeInOut(duration: 0.15)) {
                                        settings.eraserRadius = CGFloat(preset.rawValue)
                                    }
                                }
                            }
                        }

                        // 3. İnce Ayar Kaydırıcısı (Slider)
                        VStack(spacing: 4) {
                            HStack(spacing: 10) {
                                Image(systemName: "circle")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)

                                Slider(
                                    value: Binding<Double>(
                                        get: { Double(settings.eraserRadius) },
                                        set: { settings.eraserRadius = CGFloat($0) }
                                    ),
                                    in: 10...40,
                                    step: 1
                                )
                                .tint(.pink)

                                Image(systemName: "circle")
                                    .font(.system(size: 18))
                                    .foregroundStyle(.secondary)
                            }

                            HStack {
                                Text("10 pt (Hassas)")
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(.tertiary)
                                Spacer()
                                Text("40 pt (Geniş)")
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 2)
                        }

                        Divider()

                        // 4. Canlı İnteraktif Önizleme Tuvali (Geniş, Ortalı & Dengeli)
                        VStack(spacing: 5) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Color.primary.opacity(0.03))
                                    .frame(height: 70)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .stroke(Color(NSColor.separatorColor).opacity(0.4), lineWidth: 1)
                                    )

                                // Temsili Çizgi
                                HStack(spacing: 0) {
                                    Rectangle()
                                        .fill(Color.red.opacity(0.35))
                                        .frame(height: 2.5)
                                }
                                .padding(.horizontal, 30)

                                // Canlı Silgi Dairesi
                                ZStack {
                                    Circle()
                                        .fill(Color.pink.opacity(0.22))
                                        .frame(width: settings.eraserRadius * 2, height: settings.eraserRadius * 2)

                                    Circle()
                                        .stroke(Color.pink, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                                        .frame(width: settings.eraserRadius * 2, height: settings.eraserRadius * 2)

                                    Circle()
                                        .fill(Color.pink)
                                        .frame(width: 3.5, height: 3.5)
                                }
                                .animation(.spring(response: 0.25, dampingFraction: 0.8), value: settings.eraserRadius)
                            }

                            Text("Silme Etki Çapı: \(Int(settings.eraserRadius * 2)) piksel")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            // Çizim Motoru Bilgisi
            VStack(alignment: .leading, spacing: 8) {
                SettingsSectionHeader(title: "Not ve Çizim Teknolojisi")

                SettingsCard {
                    VStack(alignment: .leading, spacing: 10) {
                        featureBullet(
                            icon: "scribble.variable",
                            title: "Vektörel Pürüzsüzleştirme",
                            desc: "Bézier eğrileri ile fare veya trackpad çizimleriniz doğal ve pürüzsüz hatlara dönüştürülür."
                        )
                        featureBullet(
                            icon: "highlighter",
                            title: "Metin Üstü Fosforlu Vurgulama",
                            desc: "Çarpma (Multiply) renk karışımı sayesinde çizimler PDF metinlerinin okunmasını engellemez."
                        )
                        featureBullet(
                            icon: "doc.badge.gearshape",
                            title: "Standart PDF Uyumluluğu",
                            desc: "Çizimleriniz standart Apple ve Adobe Acrobat uyumlu Ink (Mürekkep) notu olarak kaydedilir."
                        )
                    }
                }
            }
        }
    }

    // MARK: - 3. Kalem & Tablet Sekmesi (Harici Stylus & Grafik Tablet)
    private var stylusTab: some View {
        VStack(alignment: .leading, spacing: 18) {
            // 1. Ana Kalem Desteği Açma / Kapama & Cihaz Durumu
            VStack(alignment: .leading, spacing: 8) {
                SettingsSectionHeader(title: "Harici Kalem & Grafik Tablet Desteği")

                SettingsCard {
                    SettingsRow(
                        title: "Kalem ile Kullanımı Etkinleştir",
                        subtitle: "Cihazınıza harici bağlanan grafik tablet kalemleri (Wacom, Huion, XP-Pen, Gaomon vb.), iPad Apple Pencil (Sidecar) ve harici sayısallaştırıcı kalemlerle doğrudan PDF üzerine çizim ve not alma yapılmasını sağlar.",
                        icon: "applepencil.and.scribble",
                        iconColor: .indigo
                    ) {
                        Toggle("", isOn: $settings.stylusEnabled)
                            .toggleStyle(.switch)
                            .labelsHidden()
                    }

                    Divider()
                        .padding(.vertical, 4)

                    // Canlı Donanım Algılama ve Yakınlık Rozeti
                    HStack(spacing: 12) {
                        HStack(spacing: 8) {
                            Circle()
                                .fill(stylusManager.isStylusInProximity ? Color.green : (stylusManager.isStylusDetected ? Color.blue : Color.secondary.opacity(0.4)))
                                .frame(width: 9, height: 9)

                            VStack(alignment: .leading, spacing: 1) {
                                Text(stylusManager.statusHeadline)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.primary)

                                Text(stylusManager.statusSubtitle)
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                            }
                        }

                        Spacer()

                        Text(stylusManager.deviceTypeName)
                            .font(.system(size: 11, weight: .medium))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(Color.primary.opacity(0.06), in: Capsule())
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                }
            }

            // 2. Dinamik Basınç Hassasiyeti (İsteğe Bağlı Özellik)
            VStack(alignment: .leading, spacing: 8) {
                SettingsSectionHeader(title: "Basınç Hassasiyeti (Pressure Sensitivity)")

                SettingsCard {
                    SettingsRow(
                        title: "Dinamik Basınç Hassasiyeti",
                        subtitle: "Kalemi bastırma kuvvetinize göre çizgi kalınlığı otomatik olarak incelir veya kalınlaşır. Doğal fırça ve dolmakalem hissi verir. Kapatıldığında sabit çizgi kalınlığı kullanılır.",
                        icon: "waveform.path.ecg",
                        iconColor: .blue
                    ) {
                        Toggle("", isOn: $settings.stylusPressureEnabled)
                            .toggleStyle(.switch)
                            .labelsHidden()
                            .disabled(!settings.stylusEnabled)
                    }

                    if settings.stylusPressureEnabled && settings.stylusEnabled {
                        Divider()
                            .padding(.vertical, 2)

                        VStack(alignment: .leading, spacing: 8) {
                            Text("Basınç Tepki Eğrisi:")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(.primary)

                            HStack(spacing: 10) {
                                ForEach(PressureSensitivityPreset.allCases) { preset in
                                    PressurePresetCard(
                                        preset: preset,
                                        isSelected: settings.stylusPressurePreset == preset
                                    ) {
                                        withAnimation(.easeInOut(duration: 0.15)) {
                                            settings.stylusPressurePreset = preset
                                        }
                                    }
                                }
                            }
                        }
                        .padding(.top, 4)
                    }
                }
            }

            // 3. İsteğe Bağlı Akıllı Kalem Davranışları
            VStack(alignment: .leading, spacing: 8) {
                SettingsSectionHeader(title: "İsteğe Bağlı Tablet & Kalem Davranışları")

                SettingsCard {
                    SettingsRow(
                        title: "Kalem Dokunduğunda Otomatik Kaleme Geç",
                        subtitle: "Gezinme veya metin seçimi modundayken dahi kalem ekrana/tablete dokunduğu anda otomatik olarak Kalem aracına geçiş yapar.",
                        icon: "hand.draw.fill",
                        iconColor: .green
                    ) {
                        Toggle("", isOn: $settings.stylusAutoSwitch)
                            .toggleStyle(.switch)
                            .labelsHidden()
                            .disabled(!settings.stylusEnabled)
                    }

                    Divider()
                        .padding(.vertical, 2)

                    SettingsRow(
                        title: "Kalem Arkası Silgi Ucu Algılama",
                        subtitle: "Kalemi ters çevirip arkasındaki silgi ucuyla dokunduğunuzda araç çubuğuna basmadan doğrudan silgi moduna geçer.",
                        icon: "eraser.line.dashed.fill",
                        iconColor: .pink
                    ) {
                        Toggle("", isOn: $settings.stylusEraserTipEnabled)
                            .toggleStyle(.switch)
                            .labelsHidden()
                            .disabled(!settings.stylusEnabled)
                    }

                    Divider()
                        .padding(.vertical, 2)

                    SettingsRow(
                        title: "Yalnızca Kalemle Çiz (Avuç İçi Koruması / Palm Rejection)",
                        subtitle: "Çizim yalnızca harici kalemle yapılır. Tablet veya ekrana yanlışlıkla değen el, avuç içi ve fare sürüklemeleri sayfayı kaydırmaya yönlendirilir.",
                        icon: "hand.raised.fill",
                        iconColor: .orange
                    ) {
                        Toggle("", isOn: $settings.stylusPalmRejection)
                            .toggleStyle(.switch)
                            .labelsHidden()
                            .disabled(!settings.stylusEnabled)
                    }
                }
            }

            // 4. Tablet & Kalem Kısayol Tuşları (8 ExpressKey + 2 Kalem Gövde Tuşu)
            VStack(alignment: .leading, spacing: 8) {
                SettingsSectionHeader(title: "Tablet ve Kalem Kısayol Tuşları (8 Kısayol + 2 Kalem Tuşu)")

                SettingsCard {
                    VStack(alignment: .leading, spacing: 12) {
                        SettingsRow(
                            title: "Tablet Kısayol Tuşlarını Etkinleştir",
                            subtitle: "Grafik tabletinizin üzerindeki 8 fiziksel kısayol tuşuna (K1–K8) ve kalem üzerindeki 2 gövde tuşuna Kalem, Fosforlu Kalem, Silgi, Renk Değiştirme, Geri Al, Cevap Anahtarı gibi dilediğiniz özellikleri atayın.",
                            icon: "keyboard.badge.ellipsis.fill",
                            iconColor: .purple
                        ) {
                            Toggle("", isOn: $settings.tabletShortcutsEnabled)
                                .toggleStyle(.switch)
                                .labelsHidden()
                                .disabled(!settings.stylusEnabled)
                        }

                        if settings.stylusEnabled && settings.tabletShortcutsEnabled {
                            Divider()

                            // Üst Bilgi ve Canlı Basılan Tuş Göstergesi
                            HStack(spacing: 10) {
                                HStack(spacing: 6) {
                                    Image(systemName: "ipad.landscape.badge.play")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(Color.indigo)

                                    Text(stylusManager.connectedDeviceName.map { "Model: \($0)" } ?? "8 Kısayol Tuşlu Grafik Tablet")
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(.primary)
                                }

                                if let pressedSlot = stylusManager.lastPressedSlot {
                                    HStack(spacing: 5) {
                                        Circle()
                                            .fill(Color.green)
                                            .frame(width: 6, height: 6)
                                        Text("Basılan: \(pressedSlot.shortBadge) → \(stylusManager.lastPressedActionTitle ?? "")")
                                            .font(.system(size: 10.5, weight: .bold))
                                            .foregroundStyle(.green)
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Color.green.opacity(0.14), in: Capsule())
                                    .transition(.opacity.combined(with: .scale))
                                } else {
                                    Text("Tabletinizdeki herhangi bir tuşa basarak burada canlı test edebilirsiniz")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.secondary)
                                }

                                Spacer()

                                Button {
                                    withAnimation(.easeInOut(duration: 0.15)) {
                                        stylusManager.learningSlot = nil
                                        settings.resetTabletShortcutsToDefault()
                                    }
                                } label: {
                                    Label("Varsayılana Sıfırla", systemImage: "arrow.counterclockwise")
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .help("Tüm kısayol tuşlarını önerilen varsayılan görevlere sıfırlar")
                            }

                            // Üst 4 Kısayol Tuşu (K1 - K4)
                            VStack(alignment: .leading, spacing: 6) {
                                Text("ÜST KISAYOL GRUBU (TUŞ 1 – 4)")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(.secondary)
                                    .padding(.top, 2)

                                ForEach(TabletShortcutSlot.upperGroupSlots) { slot in
                                    tabletShortcutRow(for: slot)
                                }
                            }

                            Divider()
                                .padding(.vertical, 2)

                            // Alt 4 Kısayol Tuşu (K5 - K8)
                            VStack(alignment: .leading, spacing: 6) {
                                Text("ALT KISAYOL GRUBU (TUŞ 5 – 8)")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(.secondary)

                                ForEach(TabletShortcutSlot.lowerGroupSlots) { slot in
                                    tabletShortcutRow(for: slot)
                                }
                            }

                            Divider()
                                .padding(.vertical, 2)

                            // Kalem Üzerindeki 2 Gövde Tuşu (P1 - P2)
                            VStack(alignment: .leading, spacing: 6) {
                                Text("KALEM ÜZERİNDEKİ GÖVDE TUŞLARI")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(.secondary)

                                ForEach(TabletShortcutSlot.penButtonSlots) { slot in
                                    tabletShortcutRow(for: slot)
                                }
                            }
                        }
                    }
                }
            }

            // 5. Canlı Kalem & Basınç Test Tuvali
            VStack(alignment: .leading, spacing: 8) {
                SettingsSectionHeader(title: "Canlı Kalem & Basınç Test Alanı")

                SettingsCard {
                    VStack(alignment: .leading, spacing: 10) {
                        // Basınç Gösterge Çubuğu
                        HStack(spacing: 10) {
                            Image(systemName: "gauge.with.needle.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(Color.indigo)

                            Text("Anlık Basınç:")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)

                            GeometryReader { barGeo in
                                ZStack(alignment: .leading) {
                                    Capsule()
                                        .fill(Color.primary.opacity(0.08))
                                        .frame(height: 8)

                                    Capsule()
                                        .fill(LinearGradient(colors: [.blue, .indigo, .purple], startPoint: .leading, endPoint: .trailing))
                                        .frame(width: max(0, min(barGeo.size.width * stylusManager.currentPressure, barGeo.size.width)), height: 8)
                                        .animation(.easeOut(duration: 0.08), value: stylusManager.currentPressure)
                                }
                            }
                            .frame(height: 8)

                            Text("%\(Int(round(stylusManager.currentPressure * 100)))")
                                .font(.system(size: 11, weight: .bold, design: .rounded))
                                .foregroundStyle(Color.accentColor)
                                .frame(width: 38, alignment: .trailing)
                                .monospacedDigit()

                            Button {
                                stylusTestClearTrigger += 1
                            } label: {
                                Label("Temizle", systemImage: "trash")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .help("Test tuvalini temizle")
                        }

                        // Test Tuvali
                        ZStack(alignment: .bottomTrailing) {
                            StylusTestCanvasRepresentable(clearTrigger: $stylusTestClearTrigger)
                                .frame(height: 110)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8)
                                        .stroke(Color(NSColor.separatorColor).opacity(0.35), lineWidth: 1)
                                )

                            Text("Kaleminizle veya tabletinizle buraya çizerek basınç ve çizgi tepkisini deneyin")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary.opacity(0.7))
                                .padding(8)
                                .allowsHitTesting(false)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func tabletShortcutRow(for slot: TabletShortcutSlot) -> some View {
        let currentAction = settings.shortcutAction(for: slot)
        let isHighlighted = (stylusManager.lastPressedSlot == slot)
        let isLearning = (stylusManager.learningSlot == slot)
        let hasCustomKey = (settings.learnedKeyCode(for: slot) != nil)

        HStack(spacing: 10) {
            // Tuş Rozeti (K1..K8 / P1..P2)
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isHighlighted ? Color.green : (isLearning ? Color.orange : Color.indigo.opacity(0.14)))
                    .frame(width: 34, height: 28)

                Text(slot.shortBadge)
                    .font(.system(size: 11.5, weight: .bold, design: .rounded))
                    .foregroundStyle(isHighlighted || isLearning ? Color.white : Color.indigo)
            }

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(slot.title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary)

                    if hasCustomKey {
                        Text("Özel Tanımlı")
                            .font(.system(size: 9.5, weight: .semibold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.purple.opacity(0.14), in: Capsule())
                            .foregroundStyle(.purple)
                    }
                }

                Text(slot.subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 6)

            // İsteğe bağlı özel tuş tanıtma butonu (K1-K8 için)
            if TabletShortcutSlot.expressKeySlots.contains(slot) {
                Button {
                    if isLearning {
                        stylusManager.learningSlot = nil
                    } else {
                        stylusManager.learningSlot = slot
                    }
                } label: {
                    Text(isLearning ? "Tuşa Basın…" : "Tuş Tanıt")
                        .font(.system(size: 10.5, weight: isLearning ? .bold : .medium))
                }
                .buttonStyle(.bordered)
                .tint(isLearning ? .orange : .primary)
                .controlSize(.small)
                .help("Farklı bir tablet modeli veya özel sürücü ayarı kullanıyorsanız bu yuvaya basılacak tuşu tanıtın")
            }

            // İşlev Seçici (Picker)
            Picker(
                "",
                selection: Binding<TabletShortcutAction>(
                    get: { settings.shortcutAction(for: slot) },
                    set: { newAction in
                        settings.setShortcutAction(newAction, for: slot)
                    }
                )
            ) {
                ForEach(TabletShortcutAction.allCases) { action in
                    Label(action.title, systemImage: action.iconName)
                        .tag(action)
                }
            }
            .labelsHidden()
            .frame(width: 235)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isHighlighted ? Color.green.opacity(0.10) : (isLearning ? Color.orange.opacity(0.10) : Color.primary.opacity(0.025)))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(isHighlighted ? Color.green.opacity(0.5) : (isLearning ? Color.orange.opacity(0.5) : Color.clear), lineWidth: 1)
        )
        .animation(.easeInOut(duration: 0.15), value: isHighlighted)
        .animation(.easeInOut(duration: 0.15), value: isLearning)
    }

    // MARK: - 4. Geçmiş & Bellek Sekmesi
    private var dataTab: some View {
        VStack(alignment: .leading, spacing: 18) {
            // Depolama ve Sayaç Özeti
            VStack(alignment: .leading, spacing: 8) {
                SettingsSectionHeader(title: "Kayıt Özeti")

                HStack(spacing: 10) {
                    StatSummaryCard(
                        title: "Kayıtlı Sayfa Konumu",
                        value: "\(settings.savedPositionsCount)",
                        subtitle: "Hatırlanan PDF belgesi",
                        icon: "bookmark.fill",
                        color: .blue
                    )

                    StatSummaryCard(
                        title: "Son Açılan Dosyalar",
                        value: "\(settings.recentFiles.count)",
                        subtitle: "Hızlı erişim listesinde",
                        icon: "clock.fill",
                        color: .purple
                    )
                }
            }

            // Veri Koruma & Depolama (Yedeksiz Atomik Motor)
            VStack(alignment: .leading, spacing: 8) {
                SettingsSectionHeader(title: "Veri Koruma & Depolama (Yedeksiz Atomik Motor)")

                SettingsCard {
                    VStack(spacing: 12) {
                        SettingsRow(
                            title: "Atomik Kayıt + İşlem Günlüğü (WAL)",
                            subtitle: "Dosyalarınızın yanında .pdf.bak kopyası oluşturulmaz. Kayıtlar F_FULLFSYNC + PDF doğrulama + atomik değişim ile yapılır; kaydedilmemiş işlemleriniz çökme korumalı işlem günlüğünde saklanır.",
                            icon: "checkmark.shield.fill",
                            iconColor: .green
                        ) {
                            Text(walCount == 0 ? "Temiz (0 KB)" : "\(walCount) dosya • \(formatBytes(walBytes))")
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                                .foregroundStyle(walCount == 0 ? Color.secondary : Color.orange)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(
                                    Capsule().fill((walCount == 0 ? Color.primary : Color.orange).opacity(0.08))
                                )
                        }

                        Divider()

                        SettingsRow(
                            title: "Silinen Sayfalar Kasası Kotası",
                            subtitle: "Yalnızca silinen sayfalar tek sayfa olarak saklanır (\(formatBytes(vaultBytes)) / \(settings.pageVaultQuotaMB) MB • \(vaultCount) sayfa). 30 günden eski veya kotayı aşan en eski kayıtlar otomatik temizlenir.",
                            icon: "tray.and.arrow.up.fill",
                            iconColor: .blue
                        ) {
                            Picker("", selection: $settings.pageVaultQuotaMB) {
                                Text("50 MB").tag(50)
                                Text("100 MB").tag(100)
                                Text("250 MB").tag(250)
                            }
                            .labelsHidden()
                            .frame(width: 96)
                        }

                        Divider()

                        SettingsRow(
                            title: "Silinen Sayfalar Kasasını Temizle",
                            subtitle: "Kasa içindeki tüm tek sayfalık kurtarma arşivlerini hemen boşaltır.",
                            icon: "externaldrive.badge.minus",
                            iconColor: .red
                        ) {
                            Button(role: .destructive) {
                                showClearVaultAlert = true
                            } label: {
                                Text("Kasayı Temizle…")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(vaultCount == 0)
                        }
                    }
                }
            }

            // Veri Temizleme İşlemleri
            VStack(alignment: .leading, spacing: 8) {
                SettingsSectionHeader(title: "Veri Yönetimi & Sıfırlama")

                SettingsCard {
                    VStack(spacing: 12) {
                        SettingsRow(
                            title: "Kayıtlı Sayfa Konumlarını Sıfırla",
                            subtitle: "Tüm PDF'ler için hafızadaki son sayfa numaralarını siler. Belgeler tekrar 1. sayfadan açılır.",
                            icon: "arrow.counterclockwise.circle.fill",
                            iconColor: .red
                        ) {
                            Button(role: .destructive) {
                                showClearPagesAlert = true
                            } label: {
                                Text("Konumları Sıfırla…")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }

                        Divider()

                        SettingsRow(
                            title: "Son Kullanılan Dosyaları Temizle",
                            subtitle: "Başlangıç ekranında ve Dosya menüsünde gösterilen geçmiş listesini temizler.",
                            icon: "trash.circle.fill",
                            iconColor: .red
                        ) {
                            Button(role: .destructive) {
                                showClearRecentAlert = true
                            } label: {
                                Text("Listeyi Temizle…")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }
            }
        }
    }

    // MARK: - 4. Kısayollar Sekmesi
    private var shortcutsTab: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                SettingsSectionHeader(title: "Belge & Uygulama Kısayolları")

                SettingsCard {
                    VStack(spacing: 9) {
                        shortcutRow(label: "Yeni PDF Belgesi Aç", keys: ["⌘", "O"])
                        Divider()
                        shortcutRow(label: "Mevcut Belgeyi Kapat", keys: ["⌘", "W"])
                        Divider()
                        shortcutRow(label: "Değişiklikleri Manuel Kaydet", keys: ["⌘", "S"])
                        Divider()
                        shortcutRow(label: "Değişiklikleri PDF'e İşle (Üstüne Kaydet)", keys: ["⌘", "⇧", "S"])
                        Divider()
                        shortcutRow(label: "Ayarlar Penceresini Aç", keys: ["⌘", ","])
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                SettingsSectionHeader(title: "Çizim & Düzenleme Kısayolları")

                SettingsCard {
                    VStack(spacing: 9) {
                        shortcutRow(label: "Son Çizimi / Silmeyi Geri Al", keys: ["⌘", "Z"])
                        Divider()
                        shortcutRow(label: "Geri Alınan İşlemi Yeniden Yap", keys: ["⌘", "⇧", "Z"])
                        Divider()
                        shortcutRow(label: "Harici Kalem ile Doğal Çizim", keys: ["Basınç", "Duyarlı"])
                        Divider()
                        shortcutRow(label: "Otomatik Silgi", keys: ["Kalem", "Arkası", "Ucu"])
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                SettingsSectionHeader(title: "Sayfa Gezinme")

                SettingsCard {
                    VStack(spacing: 9) {
                        shortcutRow(label: "Cevap Anahtarına Git / Geri Dön", keys: ["⌘", "J"])
                        Divider()
                        shortcutRow(label: "Sağ Yüzen Butonu Göster / Gizle", keys: ["⌘", "⇧", "J"])
                        Divider()
                        shortcutRow(label: "Sayfa Önizlemeleri Paneli", keys: ["⌘", "⇧", "P"])
                        Divider()
                        shortcutRow(label: "Sonraki Sayfaya Kaydır", keys: ["Boşluk", "veya", "↓"])
                        Divider()
                        shortcutRow(label: "Önceki Sayfaya Kaydır", keys: ["⇧", "Boşluk", "veya", "↑"])
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                SettingsSectionHeader(title: "Yakınlaştırma & Büyütme")

                SettingsCard {
                    VStack(spacing: 9) {
                        shortcutRow(label: "2 Parmakla Kıstırma (Pinch)", keys: ["Trackpad"])
                        Divider()
                        shortcutRow(label: "2 Parmakla Çift Dokunma", keys: ["Akıllı", "Zoom"])
                        Divider()
                        shortcutRow(label: "İmleç Odaklı Yakınlaştırma", keys: ["⌘", "veya", "⌃", "+", "Scroll"])
                        Divider()
                        shortcutRow(label: "Belgeyi Yakınlaştır", keys: ["⌘", "="])
                        Divider()
                        shortcutRow(label: "Belgeyi Uzaklaştır", keys: ["⌘", "-"])
                        Divider()
                        shortcutRow(label: "Sayfaya Sığdır", keys: ["⌘", "0"])
                    }
                }
            }
        }
    }

    // MARK: - 5. Hakkında Sekmesi
    private var aboutTab: some View {
        VStack(spacing: 18) {
            // Uygulama Başlık Kartı
            VStack(spacing: 8) {
                Image(nsImage: NSApplication.shared.applicationIconImage)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 68, height: 68)
                    .shadow(color: .black.opacity(0.16), radius: 8, y: 4)

                VStack(spacing: 3) {
                    Text("ExamPDF")
                        .font(.system(size: 16, weight: .bold))

                    let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.2.1"
                    Text("Sürüm \(appVersion) (macOS Native)")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.top, 4)

            // Özellikler Kartı
            SettingsCard {
                VStack(alignment: .leading, spacing: 11) {
                    featureBullet(
                        icon: "bookmark.fill",
                        title: "Kaldığınız Yerden Devam Etme",
                        desc: "Açtığınız her PDF için son kalınan sayfa otomatik olarak hatırlanır."
                    )
                    featureBullet(
                        icon: "key.horizontal.fill",
                        title: "Cevap Anahtarı Hızlı Geçişi",
                        desc: "Cevap anahtarını sağ taraftaki butondan veya üst çubuktan sabitleyin; tek tıkla veya ⌘J ile soru sayfası ve cevap anahtarı arasında baktığınız tam zoom seviyesi ve odak noktası korunarak anında geçiş yapın."
                    )
                    featureBullet(
                        icon: "pencil.tip.crop.circle",
                        title: "Doğal Çizim & Fosforlu Kalem",
                        desc: "Hızlı not alma, metin vurgulama ve hassas dairesel silgi."
                    )
                    featureBullet(
                        icon: "applepencil.and.scribble",
                        title: "Harici Kalem & Grafik Tablet Desteği",
                        desc: "Wacom, Huion, XP-Pen ve tüm USB/Bluetooth grafik tabletleri ile basınca duyarlı çizim, otomatik kalem ucu/silgi ucu algılama ve avuç içi koruması."
                    )
                    featureBullet(
                        icon: "arrow.uturn.backward.circle",
                        title: "Geri Al / Yeniden Yap",
                        desc: "Yapılan her mürekkep çizimi adım adım geri alınabilir."
                    )
                    featureBullet(
                        icon: "checkmark.shield",
                        title: "Atomik Kayıt, Çökme Koruması (WAL) & Sayfa Kasası",
                        desc: "Dosyaların yanında .bak yedeği üretmeden F_FULLFSYNC, katı PDF doğrulama, işlem günlüğü (WAL) ve tek sayfalık kotalı kurtarma kasası ile çalışır."
                    )
                    featureBullet(
                        icon: "lock.shield",
                        title: "Gizlilik & Güvenlik",
                        desc: "Belgeleriniz tamamen yerel olarak işlenir; hiçbir veri dışarıya aktarılmaz."
                    )
                }
            }

            // Sistem Bilgisi
            HStack(spacing: 10) {
                Label("Apple Silicon & Intel", systemImage: "cpu")
                Text("•")
                Label("macOS Native SwiftUI", systemImage: "macwindow")
            }
            .font(.system(size: 10.5))
            .foregroundStyle(.tertiary)
        }
    }

    // MARK: - Yardımcı Görünümler
    private func featureBullet(icon: String, title: String, desc: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 14))
                .foregroundStyle(Color.accentColor)
                .frame(width: 20, height: 20)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)

                Text(desc)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func shortcutRow(label: String, keys: [String]) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(0)

            Spacer(minLength: 10)

            HStack(spacing: 4) {
                ForEach(keys, id: \.self) { key in
                    if key == "veya" {
                        Text("veya")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 2)
                    } else {
                        Text(key)
                            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2.5)
                            .background(Color(NSColor.controlBackgroundColor))
                            .overlay(
                                RoundedRectangle(cornerRadius: 5)
                                    .stroke(Color(NSColor.separatorColor).opacity(0.8), lineWidth: 1)
                            )
                            .shadow(color: .black.opacity(0.06), radius: 1, y: 1)
                    }
                }
            }
            .layoutPriority(1)
        }
    }

    private func refreshProtectionStats() {
        let vaultStats = DeletedPageVault.shared.stats()
        let walStats = WALManager.shared.stats()
        self.vaultCount = vaultStats.entryCount
        self.vaultBytes = vaultStats.totalBytes
        self.walCount = walStats.journalCount
        self.walBytes = walStats.totalBytes
    }

    private func formatBytes(_ bytes: Int64) -> String {
        if bytes <= 0 { return "0 KB" }
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useMB, .useKB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }

    private func showToast(_ text: String) {
        bannerText = text
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {}
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.8) {
            withAnimation {
                bannerText = nil
            }
        }
    }
}

// MARK: - Kenar Çubuğu Butonu (SidebarTabButton)
struct SidebarTabButton: View {
    let tab: SettingsTab
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                // Renkli Squircle Rozet İkonu
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(tab.badgeColor.gradient)
                        .frame(width: 22, height: 22)

                    Image(systemName: tab.icon)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                }

                Text(tab.rawValue)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Color.primary : Color.primary.opacity(0.85))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)

                Spacer(minLength: 4)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isSelected
                          ? Color.accentColor.opacity(0.18)
                          : (isHovered ? Color.primary.opacity(0.06) : Color.clear))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(isSelected ? Color.accentColor.opacity(0.4) : Color.clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

// MARK: - Ayar Kartı (SettingsCard)
struct SettingsCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            content
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(NSColor.controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color(NSColor.separatorColor).opacity(0.4), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.02), radius: 2, y: 1)
    }
}

// MARK: - Ayar Bölüm Başlığı (SettingsSectionHeader)
struct SettingsSectionHeader: View {
    let title: String

    var body: some View {
        Text(title.uppercased())
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(.secondary)
            .padding(.leading, 3)
            .padding(.bottom, -2)
    }
}

// MARK: - Ayar Satırı (SettingsRow)
struct SettingsRow<Control: View>: View {
    let title: String
    var subtitle: String? = nil
    var icon: String? = nil
    var iconColor: Color = .accentColor
    @ViewBuilder let control: Control

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            if let icon = icon {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(iconColor)
                    .frame(width: 20)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)

                if let subtitle = subtitle {
                    Text(subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .layoutPriority(0)

            Spacer(minLength: 12)

            control
                .layoutPriority(1)
        }
    }
}

// MARK: - Görsel Sayfa Akış Seçim Kartı (DisplayModeCard)
struct DisplayModeCard: View {
    let mode: AppDisplayMode
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                // Mini Görsel Düzen İllüstrasyonu
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isSelected ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.04))
                        .frame(height: 50)

                    layoutIllustration
                }

                VStack(spacing: 1) {
                    HStack(spacing: 3) {
                        Text(mode.title)
                            .font(.system(size: 11, weight: isSelected ? .bold : .medium))
                            .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)

                        if isSelected {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 9.5))
                                .foregroundStyle(Color.accentColor)
                        }
                    }

                    Text(modeDescription)
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .minimumScaleFactor(0.85)
                }
            }
            .padding(6)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isSelected ? Color.accentColor.opacity(0.06) : Color.primary.opacity(0.015))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(isSelected ? Color.accentColor : Color(NSColor.separatorColor).opacity(0.4), lineWidth: isSelected ? 1.5 : 1)
            )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var layoutIllustration: some View {
        switch mode {
        case .continuous:
            VStack(spacing: 2.5) {
                RoundedRectangle(cornerRadius: 1.5).fill(Color.primary.opacity(0.35)).frame(width: 30, height: 9)
                RoundedRectangle(cornerRadius: 1.5).fill(Color.primary.opacity(0.35)).frame(width: 30, height: 9)
                RoundedRectangle(cornerRadius: 1.5).fill(Color.primary.opacity(0.35)).frame(width: 30, height: 9)
            }
        case .single:
            RoundedRectangle(cornerRadius: 2.5)
                .fill(Color.primary.opacity(0.35))
                .frame(width: 24, height: 34)
                .overlay(
                    VStack(alignment: .leading, spacing: 2) {
                        Rectangle().fill(Color.white.opacity(0.6)).frame(width: 12, height: 1.5)
                        Rectangle().fill(Color.white.opacity(0.6)).frame(width: 16, height: 1.5)
                        Rectangle().fill(Color.white.opacity(0.6)).frame(width: 10, height: 1.5)
                    }
                )
        case .twoPages:
            HStack(spacing: 2.5) {
                RoundedRectangle(cornerRadius: 1.5).fill(Color.primary.opacity(0.35)).frame(width: 16, height: 26)
                RoundedRectangle(cornerRadius: 1.5).fill(Color.primary.opacity(0.35)).frame(width: 16, height: 26)
            }
        }
    }

    private var modeDescription: String {
        switch mode {
        case .continuous: return "Dikey sürekli akış"
        case .single:     return "Ekranda tek sayfa"
        case .twoPages:   return "Yan yana çift sayfa"
        }
    }
}

// MARK: - Basınç Tepki Eğrisi Seçim Kartı (PressurePresetCard)
struct PressurePresetCard: View {
    let preset: PressureSensitivityPreset
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                // Mini Görsel Eğri Grafiği
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isSelected ? Color.indigo.opacity(0.12) : Color.primary.opacity(0.04))
                        .frame(height: 48)

                    curveGraph
                }

                VStack(spacing: 2) {
                    HStack(spacing: 3) {
                        Text(preset.title)
                            .font(.system(size: 11, weight: isSelected ? .bold : .medium))
                            .foregroundStyle(isSelected ? Color.indigo : Color.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)

                        if isSelected {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 9.5))
                                .foregroundStyle(Color.indigo)
                        }
                    }

                    Text(preset.subtitle)
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .minimumScaleFactor(0.85)
                }
            }
            .padding(6)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isSelected ? Color.indigo.opacity(0.06) : Color.primary.opacity(0.015))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(
                        isSelected ? Color.indigo : Color(NSColor.separatorColor).opacity(0.35),
                        lineWidth: isSelected ? 1.5 : 1
                    )
            )
        }
        .buttonStyle(.plain)
    }

    private var curveGraph: some View {
        Canvas { ctx, size in
            let w = size.width
            let h = size.height
            let padH: CGFloat = 10
            let padV: CGFloat = 8

            var path = Path()
            path.move(to: CGPoint(x: padH, y: h - padV))

            let steps = 24
            for i in 1...steps {
                let normX = CGFloat(i) / CGFloat(steps)
                let normY = pow(normX, preset.exponent)
                let x = padH + normX * (w - padH * 2)
                let y = (h - padV) - normY * (h - padV * 2)
                path.addLine(to: CGPoint(x: x, y: y))
            }

            let strokeColor = isSelected ? Color.indigo : Color.secondary.opacity(0.7)
            ctx.stroke(
                path,
                with: .color(strokeColor),
                style: StrokeStyle(lineWidth: isSelected ? 2.2 : 1.5, lineCap: .round, lineJoin: .round)
            )
        }
        .frame(height: 36)
    }
}

// MARK: - İstatistik Özeti Kartı (StatSummaryCard)
struct StatSummaryCard: View {
    let title: String
    let value: String
    let subtitle: String
    let icon: String
    let color: Color

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(color.opacity(0.14))
                    .frame(width: 34, height: 34)

                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(color)
            }
            .layoutPriority(1)

            VStack(alignment: .leading, spacing: 1) {
                Text(value)
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)

                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.primary.opacity(0.9))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)

                Text(subtitle)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .layoutPriority(0)

            Spacer(minLength: 4)
        }
        .padding(11)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(NSColor.controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color(NSColor.separatorColor).opacity(0.4), lineWidth: 1)
        )
    }
}

// MARK: - Silgi Hazır Boyut Kartı (EraserPresetCard)
struct EraserPresetCard: View {
    let preset: EraserSizePreset
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                // Temsili Daire
                ZStack {
                    Circle()
                        .fill(isSelected ? Color.pink.opacity(0.14) : Color.primary.opacity(0.04))
                        .frame(width: 34, height: 34)

                    Circle()
                        .fill(isSelected ? Color.pink : Color.secondary.opacity(0.7))
                        .frame(width: dotSize, height: dotSize)
                }

                VStack(spacing: 1) {
                    Text(titleText)
                        .font(.system(size: 11, weight: isSelected ? .bold : .medium))
                        .foregroundStyle(isSelected ? Color.pink : Color.primary)

                    Text("\(Int(preset.rawValue)) pt")
                        .font(.system(size: 9.5))
                        .foregroundStyle(isSelected ? Color.pink.opacity(0.85) : .secondary)
                }
            }
            .padding(.vertical, 7)
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? Color.pink.opacity(0.08) : Color.primary.opacity(0.015))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(isSelected ? Color.pink : Color(NSColor.separatorColor).opacity(0.4), lineWidth: isSelected ? 1.5 : 1)
            )
        }
        .buttonStyle(.plain)
    }

    private var dotSize: CGFloat {
        switch preset {
        case .small: return 8
        case .medium: return 14
        case .large: return 22
        }
    }

    private var titleText: String {
        switch preset {
        case .small: return "Küçük"
        case .medium: return "Normal"
        case .large: return "Büyük"
        }
    }
}

// MARK: - Kalem & Basınç Test Tuvali (StylusTestCanvasRepresentable)
struct StylusTestCanvasRepresentable: NSViewRepresentable {
    @Binding var clearTrigger: Int

    func makeNSView(context: Context) -> StylusTestNSView {
        let view = StylusTestNSView()
        return view
    }

    func updateNSView(_ nsView: StylusTestNSView, context: Context) {
        if nsView.lastClearTrigger != clearTrigger {
            nsView.lastClearTrigger = clearTrigger
            nsView.clear()
        }
    }
}

final class StylusTestNSView: NSView {
    var lastClearTrigger: Int = 0

    private struct Stroke {
        var points: [CGPoint]
        var widths: [CGFloat]
    }

    private var strokes: [Stroke] = []
    private var currentPoints: [CGPoint] = []
    private var currentWidths: [CGFloat] = []
    private var isDrawing = false
    private var stylusObserverID: UUID?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.6).cgColor
    }

    required init?(coder: NSCoder) { fatalError() }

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

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas {
            removeTrackingArea(area)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
    }

    private func handleDirectStylusEvent(isTouching: Bool, pressure: CGFloat, deviceType: NSEvent.PointingDeviceType) {
        guard let win = self.window, win.isVisible else { return }
        let winPt = win.mouseLocationOutsideOfEventStream
        let pt = convert(winPt, from: nil)

        if isTouching {
            guard bounds.contains(pt) else { return }
            if deviceType == .eraser && AppSettings.shared.stylusEraserTipEnabled {
                clear()
                return
            }
            let baseW: CGFloat = 3.5
            let p = max(pressure, 0.38)
            let w = AppSettings.shared.stylusPressureEnabled
                ? DrawingStrokeHelper.calcStrokeWidth(baseWidth: baseW, pressure: p, exponent: AppSettings.shared.stylusPressurePreset.exponent)
                : baseW

            if !isDrawing {
                currentPoints = [pt]
                currentWidths = [w]
                isDrawing = true
                needsDisplay = true
            } else {
                if let last = currentPoints.last, hypot(last.x - pt.x, last.y - pt.y) < 0.2 {
                    return
                }
                currentPoints.append(pt)
                currentWidths.append(w)
                needsDisplay = true
            }
        } else {
            if isDrawing {
                if currentPoints.count >= 2 {
                    strokes.append(Stroke(points: currentPoints, widths: currentWidths))
                }
                currentPoints = []
                currentWidths = []
                isDrawing = false
                needsDisplay = true
            }
        }
    }

    func clear() {
        strokes.removeAll()
        currentPoints.removeAll()
        currentWidths.removeAll()
        isDrawing = false
        needsDisplay = true
    }

    override func tabletPoint(with event: NSEvent) {
        let p = CGFloat(event.pressure)
        StylusManager.shared.registerStylusEvent(type: event.safePointingDeviceType, pressure: p, inProximity: true)
        super.tabletPoint(with: event)
    }

    override func tabletProximity(with event: NSEvent) {
        StylusManager.shared.registerStylusEvent(type: event.safePointingDeviceType, pressure: 0, inProximity: event.isEnteringProximity)
        super.tabletProximity(with: event)
    }

    private func getPressure(from event: NSEvent) -> CGFloat {
        if StylusManager.shared.isTipTouching && StylusManager.shared.currentPressure > 0.05 {
            return StylusManager.shared.currentPressure
        }
        let p = CGFloat(event.pressure)
        let isStylus = event.isStylusOrTabletEvent
        if isStylus {
            let boosted = p > 0.001 ? min(1.0, max(0.38, pow(p, 0.32))) : max(StylusManager.shared.currentPressure, 0.55)
            StylusManager.shared.registerStylusEvent(type: event.safePointingDeviceType, pressure: boosted, inProximity: true)
            return boosted
        }
        if p > 0.0 && p < 0.98 {
            StylusManager.shared.registerStylusEvent(type: .cursor, pressure: p, inProximity: true)
            return p
        }
        return 0.5
    }

    override func mouseMoved(with event: NSEvent) {
        if StylusManager.shared.isTipTouching && AppSettings.shared.stylusEnabled {
            handleDirectStylusEvent(
                isTouching: true,
                pressure: max(StylusManager.shared.currentPressure, CGFloat(event.pressure)),
                deviceType: StylusManager.shared.currentDeviceType
            )
        }
    }

    override func mouseDown(with event: NSEvent) {
        if isDrawing {
            mouseDragged(with: event)
            return
        }
        let pt = convert(event.locationInWindow, from: nil)
        let p = getPressure(from: event)
        if event.safePointingDeviceType == .eraser && AppSettings.shared.stylusEraserTipEnabled {
            clear()
            return
        }
        let baseW: CGFloat = 3.5
        let w = AppSettings.shared.stylusPressureEnabled
            ? DrawingStrokeHelper.calcStrokeWidth(baseWidth: baseW, pressure: p, exponent: AppSettings.shared.stylusPressurePreset.exponent)
            : baseW

        currentPoints = [pt]
        currentWidths = [w]
        isDrawing = true
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard isDrawing else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let p = getPressure(from: event)
        let baseW: CGFloat = 3.5
        let w = AppSettings.shared.stylusPressureEnabled
            ? DrawingStrokeHelper.calcStrokeWidth(baseWidth: baseW, pressure: p, exponent: AppSettings.shared.stylusPressurePreset.exponent)
            : baseW

        currentPoints.append(pt)
        currentWidths.append(w)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        if StylusManager.shared.isTipTouching && AppSettings.shared.stylusEnabled {
            return
        }
        guard isDrawing else { return }
        if currentPoints.count >= 2 {
            strokes.append(Stroke(points: currentPoints, widths: currentWidths))
        }
        currentPoints = []
        currentWidths = []
        isDrawing = false
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        ctx.saveGState()
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
        ctx.setFillColor(NSColor.controlAccentColor.cgColor)

        for s in strokes {
            DrawingStrokeHelper.drawVariableWidth(in: ctx, points: s.points, widths: s.widths)
        }
        if isDrawing && currentPoints.count >= 2 {
            DrawingStrokeHelper.drawVariableWidth(in: ctx, points: currentPoints, widths: currentWidths)
        }

        ctx.restoreGState()
    }
}
