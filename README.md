# ExamPDF

<p align="center">
  <img src="logo.png" alt="ExamPDF Logo" width="600" />
</p>

<p align="center">
  <strong>macOS İçin Sınav, Deneme ve Ders Odaklı Akıllı PDF Okuyucu & Not Düzenleyici</strong>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Platform-macOS%2013.0%2B-blue?logo=apple" alt="macOS" />
  <img src="https://img.shields.io/badge/Architecture-Universal%20(Apple%20Silicon%20%26%20Intel)-brightgreen" alt="Universal" />
  <img src="https://img.shields.io/badge/Swift-5.0%2B-orange?logo=swift" alt="Swift" />
  <img src="https://img.shields.io/badge/Version-1.2.1-purple" alt="Version" />
  <img src="https://img.shields.io/badge/License-MIT-lightgrey" alt="License" />
</p>

<p align="center">
  <a href="https://github.com/metinmeliksah/exam-pdf/releases/latest/download/ExamPDF-Kurulum.dmg">
    <img src="https://img.shields.io/badge/İndir-macOS%20Kurulum%20(.DMG)-2ea44f?style=for-the-badge&logo=apple&logoColor=white" alt="ExamPDF DMG İndir" />
  </a>
  <a href="https://github.com/metinmeliksah/exam-pdf/releases/latest/download/ExamPDF.zip">
    <img src="https://img.shields.io/badge/İndir-Taşınabilir%20(.ZIP)-0969da?style=for-the-badge&logo=zip&logoColor=white" alt="ExamPDF ZIP İndir" />
  </a>
</p>

---

## 🚀 Kolay Kurulum (Önerilen)

ExamPDF'i derlemeye gerek kalmadan doğrudan kullanmak için:

1. [ExamPDF-Kurulum.dmg](https://github.com/metinmeliksah/exam-pdf/releases/latest/download/ExamPDF-Kurulum.dmg) dosyasını indirin.
2. İndirdiğiniz `.dmg` kalıbına çift tıklayın.
3. **ExamPDF** simgesini **Applications (Uygulamalar)** klasörüne sürükleyip bırakın.
4. Çözmek istediğiniz herhangi bir PDF dosyasına sağ tıklayıp *Birlikte Aç > ExamPDF* seçeneğini seçin.

---

## 📌 Genel Bakış

**ExamPDF**, soru bankası çözerken, deneme sınavlarına hazırlanırken (KPSS, YKS, ALES, DGS vb.) veya teknik ders notları üzerinde çalışırken karşılaşılan en büyük zorlukları çözmek için sıfırdan **macOS Native (SwiftUI + AppKit + PDFKit)** mimarisiyle geliştirilmiş hafif, hızlı ve gizlilik odaklı bir PDF okuyucu ve not alma uygulamasıdır.

Standart PDF okuyucularda cevap anahtarına bakmak için yüzlerce sayfa ileri-geri gitmek, ekran yakınlaştırma (zoom) ayarını kaybetmek ve grafik tabletlerle çizim yaparken sayfa kontrolünü kaybetmek artık problem olmaktan çıkıyor.

---

## ✨ Öne Çıkan Özellikler

### 🎯 1. Cevap Anahtarı Hızlı Geçişi (Quick Jump)
- **Tek Tuşla Git-Gel (`⌘J`):** Cevap anahtarını sağ kenardaki yüzen butondan veya üst araç çubuğundan sabitleyin. Soru sayfası ile cevap anahtarı arasında baktığınız **tam zoom seviyesi ve odak noktasını kaybetmeden** anında geçiş yapın.
- **Sağ Kenar Yüzen Butonu:** İsteğe bağlı olarak açılıp kapatılabilen, sayfa kenarında konumlanan ergonomik cevap anahtarı geçiş butonu (`⇧⌘J`).

### ✍️ 2. Harici Grafik Tablet & Kalem (Stylus) Desteği
- **Geniş Donanım Uyumluluğu:** XPPen (Deco serisi vb.), Wacom, Huion, Gaomon grafik tabletleri ve iPad Apple Pencil (Sidecar) ile %100 uyumlu.
- **Basınca Duyarlılık (Pressure Sensitivity):** Kalemi bastırma şiddetinize göre gerçek mürekkep hissi veren doğal çizgi kalınlığı.
- **Çift Uç Desteği:** Kalem ucu ile doğrudan çizim yaparken, kalemin arkasındaki silgi ucuyla dokunulduğunda otomatik olarak silgiye geçiş.
- **Avuç İçi Reddetme (Palm Rejection):** Ekrana veya tablete elinizi yasladığınızda istenmeyen çizimlerin önüne geçer.
- **Donanımsal Kısayol Tuşları (ExpressKeys):** Tablet üzerindeki butonları ve kalem yan tuşlarını `Kalem`, `Silgi`, `El Aracı`, `Sayfa Değiştirme`, `Cevap Anahtarı` gibi eylemlerle serbestçe eşleyin.

### ✋ 3. Kalemle El Aracı & 1:1 Panning (Kağıt Tutma)
- Kalem seçili değilken (El Aracı modunda) kalemin ucuyla kağıdı tutar gibi sayfayı 1:1 piksel hassasiyetinde serbestçe kaydırın.
- Sayfa sınırına gelindiğinde kalemi yukarı/aşağı kaydırarak akıcı bir şekilde önceki veya sonraki sayfaya geçin.

### 🖍️ 4. Profesyonel Not Alma & Fosforlu Kalem
- **Fosforlu Kalem (Multiply Blend):** Çizimler özel renk karışımı ile metinlerin altına işlenir; PDF yazılarını örtmez ve okunabilirliği bozmaz.
- **Hassas Dairesel Silgi:** Çapı ayarlanabilir silgi ile sadece istediğiniz not çizimlerini temizleyin, orijinal PDF içeriğine zarar vermez.
- **Sınırsız Geri Al / Yeniden Yap (`⌘Z` / `⇧⌘Z`):** Yapılan her mürekkep darbesini adım adım geri alın.

### 🔖 5. Akıllı Kaldığın Yerden Devam Etme (Smart Resume)
- Açtığınız her PDF belgesi için son kalınan sayfa numarası ve görünüm ayarları hafızada tutulur; belgeyi günler sonra açsanız bile kaldığınız yerden devam edersiniz.

### 📝 6. Yerinde Metin Düzenleme & Metin Kutuları
- PDF içindeki mevcut metinleri orijinal yazı tipi ve rengiyle yerinde düzenleyebilme.
- İstenilen noktaya tıklayarak yeni metin kutuları ve açıklamalar ekleyebilme.

### 🛡️ 7. Evrensel Vektörel PDF İşleme, Atomik Kayıt & Çökme Koruması (WAL)
- **Başka Uygulamalarda Birebir Görünür:** Çizimler, fosforlu işaretlemeler (Multiply karışım), yeni metinler ve kapatıcı düzenlemeler doğrudan PDF sayfa katmanına vektörel olarak işlenip dosyanın üstüne kaydedilir (varsayılan açık veya tek tıkla **`⇧⌘S`**). Önizleme, Chrome, Adobe, WhatsApp ve mobil okuyucularda ek bir işlem gerekmeden aynen görünür; aktif oturumda silgi ve `⌘Z` ile düzenleme esnekliği korunur.
- **Yedek Dosyası Kirliliği Yok (`.pdf.bak` Kaldırıldı):** Klasörünüzde ikinci bir tam PDF kopyası oluşturulmaz; disk alanınız gereksiz yere iki katına çıkmaz.
- **Güçlendirilmiş Atomik Yazım:** Tüm kayıtlar önce geçici dosyaya yazılıp `F_FULLFSYNC` ile diske indirilir, `%PDF-` / `%%EOF` ve zorunlu PDFKit sayfa bütünlüğü doğrulandıktan sonra atomik olarak değiştirilir.
- **İşlem Günlüğü (Write-Ahead Log - WAL):** Her çizim, metin ve sayfa düzenlemesi anında kilobaytlık işlem günlüğüne yazılır; beklenmedik kapanış veya elektrik kesintisinde kaydedilmemiş işlemler bir sonraki açılışta otomatik kurtarılır.
- **Kotalı Silinen Sayfa Kasası:** Sayfa silindiğinde tüm PDF yerine yalnızca silinen sayfa tek sayfa olarak saklanır; kota (varsayılan 100 MB) veya 30 gün dolduğunda en eski kayıtlar otomatik temizlenir.

### 🔒 8. Gizlilik & %100 Çevrimdışı Çalışma
- Hiçbir veri veya belge internete aktarılmaz; telemetri veya izleyici içermez. Tamamen yerel çalışır.

### ⭐️ 9. Ana Sayfa Favorileri & Sürükle-Bırak Sıralama
- Sık kullandığınız PDF'leri ana sayfadaki **Favoriler** bölümüne sabitleyin; son kullanılanlar, araç çubuğu veya Finder üzerinden sürükle-bırak ile kolayca ekleyin.
- Favori kartlarını sürükle-bırak ile dilediğiniz sıraya göre düzenleyin.

### 🗂️ 10. Sayfa Silme & Sürükle-Bırak Sayfa Sıralama
- **Sayfalar (`⇧⌘P`)** panelinden tekli veya çoklu seçimle istemediğiniz sayfaları PDF'ten silin (`⌘Z` / `⇧⌘Z` ile geri alınabilir).
- Sayfa önizlemelerini sürükle-bırak ile taşıyarak PDF sayfa sırasını doğrudan güncelleyin.

---

## ⌨️ Klavye Kısayolları

| Kısayol | Eylem |
| :--- | :--- |
| **`⌘ O`** | Yeni PDF Belgesi Aç |
| **`⌘ S`** | Değişiklikleri Kaydet |
| **`⇧ ⌘ S`** | Değişiklikleri PDF'e İşle (Üstüne Kaydet) |
| **`⌘ W`** | Açık Belgeyi Kapat |
| **`⇧ ⌘ R`** | Belgeyi Yeniden Adlandır |
| **`⌘ J`** | Cevap Anahtarına Git / Soru Sayfasına Geri Dön |
| **`⇧ ⌘ J`** | Sağ Yüzen Cevap Butonunu Aç / Kapat |
| **`⌘ +`** | Yakınlaştır (Zoom In) |
| **`⌘ -`** | Uzaklaştır (Zoom Out) |
| **`⌘ 0`** | Sayfaya Sığdır (Fit to Window) |
| **`⌘ F`** | PDF İçinde Metin Arama |
| **`⌘ Z`** | Çizimi Geri Al (Undo) |
| **`⇧ ⌘ Z`** | Çizimi Yeniden Yap (Redo) |
| **`⌘ P`** | Tüm Belgeyi Yazdır |
| **`⌥ ⌘ P`** | Mevcut Sayfayı Yazdır |
| **`⌘ ,`** | Ayarlar Penceresi |

---

## 💻 Sistem Gereksinimleri

- **İşletim Sistemi:** macOS 13.0 (Ventura) veya daha yenisi (macOS Sonoma, Sequoia vb.)
- **İşlemci:** Apple Silicon (M1/M2/M3/M4) & Intel Universal Binary
- **Grafik Tablet:** Opsiyonel (Tüm USB/Bluetooth grafik tabletler ve Apple Pencil desteklenir)

---

## 🛠️ Kaynaktan Derleme (Build from Source)

Projeyi Xcode veya terminal üzerinden doğrudan derleyebilirsiniz:

```bash
# Depoyu klonlayın
git clone https://github.com/metinmeliksah/exam-pdf.git
cd exam-pdf

# Release modunda derleyin
xcodebuild -project PDFReader/PDFReader.xcodeproj \
           -scheme ExamPDF \
           -configuration Release \
           build \
           -derivedDataPath build_release

# Derlenen uygulamayı /Applications klasörüne kopyalayın
cp -R build_release/Build/Products/Release/ExamPDF.app /Applications/
```

---

## 📄 Lisans

Bu proje [MIT Lisansı](LICENSE) kapsamında lisanslanmıştır. Detaylar için `LICENSE` dosyasına göz atabilirsiniz.
