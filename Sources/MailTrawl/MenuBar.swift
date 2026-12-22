import AppKit
import Carbon.HIToolbox
import ServiceManagement
import SwiftUI
import MailTrawlCore

/// MailTrawl lives in the menu bar: it keeps running, and the index keeps
/// current, with its window closed. ⌃⌘M opens the quick search panel from
/// any app; the menu opens the full window, Settings, or quits.
extension AppModel {
    /// The global shortcut, shown in menus and Settings.
    static let quickSearchShortcut = "⌃⌘M"

    /// Registers or removes the ⌃⌘M shortcut to match the setting.
    func applyQuickSearchShortcut() {
        hotKey?.unregister()
        hotKey = nil
        guard quickSearchEnabled else {
            hotKeyFailure = nil
            return
        }
        let key = HotKey(keyCode: kVK_ANSI_M, modifiers: cmdKey | controlKey) { [weak self] in
            self?.hotKeyPressed()
        }
        hotKeyFailure = key.failure
        hotKey = key.failure == nil ? key : nil
    }

    /// ⌃⌘M: quick search, or the full window, as chosen in Settings.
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
    private let hotKey = KeyboardShortcut("m", modifiers: [.command, .control])

    var body: some View {
        // The ⌃⌘M label goes on whichever item the shortcut opens.
        Button("Quick Search") { model.toggleQuickSearch() }
            .keyboardShortcut(model.quickSearchEnabled && model.hotKeyTarget == .quickSearch ? hotKey : nil)
        Button("Open MailTrawl") {
            NSApp.activate()
            openWindow(id: "main")
            model.requestQueryFocus()
        }
        .keyboardShortcut(model.quickSearchEnabled && model.hotKeyTarget == .fullWindow ? hotKey : nil)
        Divider()
        Text(model.menuStatus)
        Divider()
        Button("Settings…") {
            NSApp.activate()
            openSettings()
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
