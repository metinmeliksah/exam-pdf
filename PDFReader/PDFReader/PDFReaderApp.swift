import SwiftUI
import AppKit

@main
struct ExamPDFApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @ObservedObject private var appState = AppState.shared
    
    var body: some Scene {
        WindowGroup {
            RootView()
                .frame(minWidth: 760, minHeight: 750)
                .onOpenURL { url in
                    AppState.shared.openURL(url)
                    AppDelegate.bringWindowToFront()
                }
        }
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified(showsTitle: true))
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .newItem) {
                Button("Aç…") {
                    AppState.shared.openFilePicker()
                }
                .keyboardShortcut("o", modifiers: .command)
                
                Menu("Son Açılanlar") {
                    if appState.recentURLs.isEmpty {
                        Text("Son Kullanılan Dosya Yok").disabled(true)
                    } else {
                        ForEach(appState.recentURLs.prefix(20), id: \.path) { url in
                            Button(url.lastPathComponent) {
                                AppState.shared.openURL(url)
                            }
                        }
                        Divider()
                        Button("Listeyi Temizle") {
                            AppState.shared.clearRecentFiles()
                        }
                    }
                }

                Menu("Favoriler") {
                    if appState.favoriteURLs.isEmpty {
                        Text("Favori Dosya Yok").disabled(true)
                    } else {
                        ForEach(appState.favoriteURLs, id: \.path) { url in
                            Button(url.lastPathComponent) {
                                AppState.shared.openURL(url)
                            }
                        }
                    }
                    Divider()
                    Button(
                        appState.currentURL.map { appState.isFavorite($0) } == true
                            ? "Mevcut Belgeyi Favorilerden Kaldır"
                            : "Mevcut Belgeyi Favorilere Ekle"
                    ) {
                        if let url = appState.currentURL {
                            AppState.shared.toggleFavoriteURL(url)
                        }
                    }
                    .disabled(appState.currentURL == nil)
                }
                
                Button("Belgeyi Kapat") {
                    AppState.shared.closeDocument()
                }
                .keyboardShortcut("w", modifiers: .command)
                .disabled(appState.currentURL == nil)

                Divider()

                Button("Kaydet") {
                    AppState.shared.saveCurrentDocument()
                }
                .keyboardShortcut("s", modifiers: .command)
                .disabled(appState.currentURL == nil)

                Button("Değişiklikleri PDF'e İşle (Üstüne Kaydet)") {
                    AppState.shared.flattenAndSaveCurrentDocument()
                }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(appState.currentURL == nil)

                Button("Yeniden Adlandır…") {
                    AppState.shared.showRenameCurrentDocument = true
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(appState.currentURL == nil)
            }

            CommandGroup(replacing: .appSettings) {
                Button("Ayarlar…") {
                    AppState.shared.showSettings = true
                }
                .keyboardShortcut(",", modifiers: .command)
            }

            CommandGroup(replacing: .printItem) {
                Button("Tüm Sayfaları Yazdır…") {
                    AppState.shared.printCurrentDocument()
                }
                .keyboardShortcut("p", modifiers: .command)
                .disabled(appState.currentURL == nil)

                Button("Mevcut Sayfayı Yazdır…") {
                    AppState.shared.printCurrentPage()
                }
                .keyboardShortcut("p", modifiers: [.command, .option])
                .disabled(appState.currentURL == nil)
            }

            CommandMenu("Gezinme") {
                Button("Cevap Anahtarına Git / Geri Dön") {
                    AppState.shared.toggleQuickJump()
                }
                .keyboardShortcut("j", modifiers: .command)
                .disabled(appState.currentURL == nil)

                Divider()

                Button(AppSettings.shared.showQuickJumpFloatingWidget ? "Sağ Yüzen Butonu Gizle" : "Sağ Yüzen Butonu Göster") {
                    withAnimation {
                        AppSettings.shared.showQuickJumpFloatingWidget.toggle()
                    }
                }
                .keyboardShortcut("j", modifiers: [.command, .shift])
            }
        }

        Settings {
            SettingsView()
        }
    }
}

// AppDelegate for handling file opens from Finder / LaunchServices / Open With
final class AppDelegate: NSObject, NSApplicationDelegate {
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            AppState.shared.openURL(url)
        }
        AppDelegate.bringWindowToFront()
    }
    
    func application(_ sender: NSApplication, openFile filename: String) -> Bool {
        AppState.shared.openURL(URL(fileURLWithPath: filename))
        AppDelegate.bringWindowToFront()
        return true
    }
    
    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        for filename in filenames {
            AppState.shared.openURL(URL(fileURLWithPath: filename))
        }
        AppDelegate.bringWindowToFront()
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        return false
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.register(defaults: [
            "NSQuitAlwaysKeepsWindows": false,
            "ApplePersistenceIgnoreState": true
        ])
        UserDefaults.standard.set(false, forKey: "NSQuitAlwaysKeepsWindows")

        // Also check if any file path was passed via command line arguments
        let args = CommandLine.arguments
        for arg in args.dropFirst() {
            if !arg.hasPrefix("-") {
                let url = URL(fileURLWithPath: arg)
                if FileManager.default.fileExists(atPath: url.path) && url.pathExtension.lowercased() == "pdf" {
                    AppState.shared.openURL(url)
                    AppDelegate.bringWindowToFront()
                    break
                }
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            for window in sender.windows where !(window is NSPanel) && !window.isSheet {
                window.makeKeyAndOrderFront(nil)
            }
        }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppState.shared.saveCurrentDocument()
        AppState.shared.closeDocument()
        AppState.shared.waitForPendingSaves()
    }

    static func bringWindowToFront() {
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            if let window = NSApp.windows.first(where: { $0.canBecomeKey }) ?? NSApp.windows.first {
                if window.isMiniaturized {
                    window.deminiaturize(nil)
                }
                window.makeKeyAndOrderFront(nil)
            }
        }
    }
}

