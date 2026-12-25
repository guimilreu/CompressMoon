import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let shelf: Shelf
    private(set) var window: NSWindow!

    init(shelf: Shelf = Shelf()) {
        self.shelf = shelf
        super.init()
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
        buildMenu()
        window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1120, height: 800), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: ShelfView(shelf: shelf))
        window.title = "CompressMoon"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        // The empty toolbar only moves the window buttons down to the middle of the pills.
        window.toolbar = NSToolbar()
        window.toolbarStyle = .unified
        window.backgroundColor = NSColor(Palette.back)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        window.setFrameAutosaveName("shelf")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        window.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate()
    }

    /// Files dropped on the icon in the Dock.
    func application(_ application: NSApplication, open urls: [URL]) { withAnimation(.liquid) { shelf.add(urls) } }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !shelf.isWorking }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        window.makeKeyAndOrderFront(nil)
        return true
    }
    func applicationWillTerminate(_ notification: Notification) { shelf.stopAll() }

    // In full screen the empty toolbar would become a strip over the panel.
    func windowWillEnterFullScreen(_ notification: Notification) { window.toolbar = nil }
    func windowDidExitFullScreen(_ notification: Notification) { window.toolbar = NSToolbar() }

    private func buildMenu() {
        let main = NSMenu()
        func menu(_ title: String, _ items: [NSMenuItem]) {
            let item = NSMenuItem(), menu = NSMenu(title: title)
            menu.items = items
            item.submenu = menu
            main.addItem(item)
        }
        func item(_ title: String, _ action: Selector, _ key: String, tag: Int = 0) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.tag = tag
            return item
        }
        menu("CompressMoon", [
            item("About CompressMoon", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), ""),
            .separator(),
            item("Settings…", #selector(openSettings), ","),
            .separator(),
            item("Hide CompressMoon", #selector(NSApplication.hide(_:)), "h"),
            item("Quit CompressMoon", #selector(NSApplication.terminate(_:)), "q")
        ])
        menu("File", [
            item("Choose Files…", #selector(chooseFiles), "o"),
            item("Paste Files", #selector(pasteFiles), "v"),
            .separator(),
            item("Clear Finished", #selector(clear), "k"),
            item("Close", #selector(NSWindow.performClose(_:)), "w")
        ])
        menu("Look", Look.allCases.indices.map { item(Look.allCases[$0].title, #selector(pickLook), "\($0 + 1)", tag: $0) })
        menu("Window", [item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m")])
        NSApplication.shared.mainMenu = main
    }

    @objc private func openSettings() { withAnimation(.liquid) { shelf.stage = shelf.stage == .settings ? .moon : .settings } }
    @objc private func chooseFiles() { shelf.choose() }
    @objc private func pasteFiles() { withAnimation(.liquid) { shelf.paste() } }
    @objc private func clear() { withAnimation(.liquid) { shelf.clear() } }
    @objc private func pickLook(_ item: NSMenuItem) { withAnimation(.liquid) { shelf.options.look = Look.allCases[item.tag] } }
}
