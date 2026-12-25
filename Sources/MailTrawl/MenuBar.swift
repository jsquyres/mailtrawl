import AppKit
import ServiceManagement
import SwiftUI
import MailTrawlCore

/// MailTrawl lives in the menu bar: it keeps running, and the index keeps
/// current, with its window closed. A shortcut opens the quick search panel
/// from any app; the menu opens the full window, Settings, or quits.
extension AppModel {
    /// Registers the shortcut, or removes it, to match the settings.
    func applyShortcut() {
        suspendShortcut()
        hotKeyFailure = nil
        guard quickSearchEnabled else { return }
        do {
            unregisterHotKey = try registerHotKey(shortcut) { [weak self] in self?.hotKeyPressed() }
        } catch {
            let reason = (error as? HotKey.Refused)?.reason ?? error.localizedDescription
            hotKeyFailure = "\(shortcut.label) isn't available: \(reason)"
        }
    }

    /// Lets go of the shortcut until `applyShortcut`.
    func suspendShortcut() {
        unregisterHotKey?()
        unregisterHotKey = nil
    }

    /// Changes the shortcut and saves it. If macOS refuses the new keys, the
    /// old ones stay, and Settings says why.
    func changeShortcut(to new: Shortcut) {
        let old = shortcut
        shortcut = new
        applyShortcut()
        if let failure = hotKeyFailure {
            shortcut = old
            applyShortcut()
            hotKeyFailure = failure
        } else {
            UserDefaults.standard.set(new.saved, forKey: "shortcut")
        }
    }

    /// The shortcut: quick search, or the full window, as chosen in Settings.
    /// Pressing it again puts away what it brought up.
    func hotKeyPressed() {
        switch hotKeyTarget {
        case .quickSearch:
            toggleQuickSearch()
        case .fullWindow:
            quickPanel?.hide()
            let mainInFront = NSApp.isActive && (NSApp.keyWindow.map { !($0 is NSPanel) && $0.title == "MailTrawl" } ?? false)
            if mainInFront {
                NSApp.hide(nil)
            } else {
                showMainWindow()
                requestQueryFocus()
            }
        }
    }

    func toggleQuickSearch() {
        if quickPanel == nil { quickPanel = QuickSearchPanel(app: self) }
        quickPanel?.toggle()
    }

    /// Brings the full window forward, opening it if it was closed.
    func showMainWindow() {
        NSApp.activate()
        openMainWindow?()
        // Make it the key window once it exists (openWindow is asynchronous).
        DispatchQueue.main.async {
            NSApp.windows.first { $0.title == "MailTrawl" && !($0 is NSPanel) }?.makeKeyAndOrderFront(nil)
        }
    }

    /// One line for the menu: how many messages, and what indexing is doing.
    var menuStatus: String {
        let count = "\(status.messageCount.formatted()) messages"
        switch access {
        case .needsFullDiskAccess: return "Needs Full Disk Access"
        case .noMailData: return "No Mail data found"
        default: break
        }
        switch status.activity {
        case .starting: return "Starting…"
        case .scanning: return "\(count) · checking Mail"
        case .indexing(let done, let total): return "Indexing \(done.formatted()) of \(total.formatted())"
        case .idle: return "\(count) · up to date"
        case .failed: return "Indexing stopped (see the window)"
        }
    }

    // MARK: Dock and app switcher

    func applyDockSetting() {
        setActivationPolicy(showInDock ? .regular : .accessory)
    }

    /// Whether coming to the front should open the window. Choosing MailTrawl
    /// in the app switcher does nothing else to show that it worked. Not just
    /// after a login launch: macOS may do that by itself, and nobody asked.
    func opensWindow(whenShowing windows: Bool, now: Date = Date()) -> Bool {
        let starting = loginLaunch.map { now.timeIntervalSince($0) < 5 } ?? false
        return showInDock && !windows && !starting
    }

    // MARK: Open at login

    var opensAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                loginItemError = nil
            } catch {
                loginItemError = error.localizedDescription
            }
            objectWillChange.send()
        }
    }

    /// macOS wants the login item approved in System Settings.
    var loginItemNeedsApproval: Bool { SMAppService.mainApp.status == .requiresApproval }
}

struct MenuBarMenu: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        let hotKey = model.quickSearchEnabled ? model.shortcut.menuShortcut : nil
        // The shortcut's label goes on whichever item the shortcut opens.
        Button("Quick Search") { model.toggleQuickSearch() }
            .keyboardShortcut(model.hotKeyTarget == .quickSearch ? hotKey : nil)
        Button("Open MailTrawl") {
            NSApp.activate()
            openWindow(id: "main")
            model.requestQueryFocus()
        }
        .keyboardShortcut(model.hotKeyTarget == .fullWindow ? hotKey : nil)
        Divider()
        Text(model.menuStatus)
        Divider()
        Button("Settings…") {
            // In this order: MailTrawl coming to the front without a window
            // would open the main one.
            openSettings()
            NSApp.activate()
        }
        .keyboardShortcut(",")
        Button("Quit MailTrawl") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}

/// Lets AppKit code open the main window, and closes it at a login launch
/// (MailTrawl then starts in the menu bar only).
struct MainWindowHooks: View {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        Color.clear
            .onAppear {
                model.openMainWindow = { openWindow(id: "main") }
                model.closeMainWindow = { dismissWindow(id: "main") }
                if model.takeLoginLaunch() { dismissWindow(id: "main") }
            }
    }
}
