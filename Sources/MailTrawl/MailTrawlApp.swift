import AppKit
import SwiftUI
import MailTrawlCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var model: AppModel { AppModel.shared }

    /// Whether the event that started the app says macOS opened it at login.
    nonisolated static func isLoginLaunch(_ event: NSAppleEventDescriptor?) -> Bool {
        event?.eventID == kAEOpenApplication
            && event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Started at login: stay in the menu bar. The event isn't there yet
        // in applicationWillFinishLaunching. The window may or may not have
        // appeared by now; whichever comes second closes it.
        let atLogin = Self.isLoginLaunch(NSAppleEventManager.shared().currentAppleEvent)
        model.launchedAtLogin = atLogin
        model.loginLaunch = atLogin ? Date() : nil
        if let close = model.closeMainWindow, model.takeLoginLaunch() { close() }
        // A menu bar app: no Dock icon unless asked for in Settings.
        // Info.plist (LSUIElement) keeps one from showing up before this.
        model.applyDockSetting()
        model.applyShortcut()
        // Development aid: `-MailTrawlShowQuick YES` opens quick search.
        if UserDefaults.standard.bool(forKey: "MailTrawlShowQuick") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                MainActor.assumeIsolated {
                    self.model.toggleQuickSearch()
                    // `-MailTrawlQuickQuery 'text'` searches in it.
                    if let q = UserDefaults.standard.string(forKey: "MailTrawlQuickQuery") {
                        if let quick = self.model.quickPanel?.model {
                            quick.query = q
                            quick.edited(caret: (q as NSString).length)
                        }
                    }
                }
            }
        }
        // Development aid: `-MailTrawlAppearance dark|light` forces an appearance.
        switch UserDefaults.standard.string(forKey: "MailTrawlAppearance") {
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        default: break
        }
        // Development aid: `-MailTrawlDeactivate YES` stays in the background.
        if !UserDefaults.standard.bool(forKey: "MailTrawlDeactivate") && !atLogin {
            NSApp.activate()
        }
    }

    /// Closing the window leaves MailTrawl in the menu bar, still indexing.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Chosen in the app switcher, perhaps with its window closed.
    func applicationDidBecomeActive(_ notification: Notification) {
        // Windows that come along with this are on screen by the next turn.
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                let shown = NSApp.windows.contains { $0.styleMask.contains(.titled) && ($0.isVisible || $0.isMiniaturized) }
                if self.model.opensWindow(whenShowing: shown) { self.model.showMainWindow() }
            }
        }
    }

    /// Opening MailTrawl again (Finder, Spotlight) shows the window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { MainActor.assumeIsolated { model.showMainWindow() } }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { model.stop() }
    }
}

@main
struct MailTrawlApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel.shared

    var body: some Scene {
        Window("MailTrawl", id: "main") {
            ContentView()
                .environmentObject(model)
                .tint(Theme.control)
                .background(MainWindowHooks(model: model))
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 800)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .toolbar) {
                Button(model.showFields ? "Hide Search Fields" : "Show Search Fields") {
                    model.showFields.toggle()
                }
                .keyboardShortcut("f", modifiers: [.command, .option])
                Toggle("Include Trash & Junk", isOn: $model.includeHidden)
                Divider()
            }
            CommandMenu("Message") {
                Button("Open in Mail") { model.open(model.selection) }
                    .keyboardShortcut("o")
                    .disabled(model.hit(model.selection)?.mailURL == nil)
                Button("Copy Message Link") { model.copyMessageLink(model.selection) }
                    .keyboardShortcut("c", modifiers: [.command, .shift])
                    .disabled(model.hit(model.selection)?.mailURL == nil)
            }
            CommandGroup(replacing: .appInfo) {
                Button("About MailTrawl") { AppVersion.showAbout() }
                Button("Re-check All Messages") { model.recheckEverything() }
            }
        }

        Settings {
            SettingsView()
                .environmentObject(model)
                .tint(Theme.control)
        }

        MenuBarExtra {
            MenuBarMenu()
                .environmentObject(model)
        } label: {
            Image(nsImage: MenuBarIcon.image)
                .accessibilityLabel("MailTrawl")
        }
    }
}
