import AppKit

// MARK: - Menus

enum MainMenu {
    static func build(window: MainWindowController) -> NSMenu {
        let main = NSMenu()
        main.addItem(appMenuItem(window: window))
        main.addItem(fileMenuItem(window: window))
        main.addItem(editMenuItem())
        main.addItem(viewMenuItem(window: window))
        let windows = windowMenuItem()
        main.addItem(windows)
        NSApp.windowsMenu = windows.submenu
        return main
    }

    private static func submenu(_ title: String) -> (NSMenuItem, NSMenu) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let menu = NSMenu(title: title)
        item.submenu = menu
        return (item, menu)
    }

    private static func item(_ title: String, _ action: Selector?, _ key: String = "",
                             _ modifiers: NSEvent.ModifierFlags = .command) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = key.isEmpty ? [] : modifiers
        return item
    }

    private static func appMenuItem(window: MainWindowController) -> NSMenuItem {
        let (root, menu) = submenu(L10n.text("app.name"))
        menu.addItem(item(String(format: L10n.text("menu.about"), L10n.text("app.name")),
                          #selector(NSApplication.orderFrontStandardAboutPanel(_:))))
        menu.addItem(.separator())
        let settings = item(L10n.text("action.settings"), #selector(MainWindowController.openSettings(_:)), ",")
        settings.target = window
        menu.addItem(settings)
        menu.addItem(.separator())
        menu.addItem(item(L10n.text("menu.hide"), #selector(NSApplication.hide(_:)), "h"))
        menu.addItem(item(L10n.text("menu.quit"), #selector(NSApplication.terminate(_:)), "q"))
        return root
    }

    private static func fileMenuItem(window: MainWindowController) -> NSMenuItem {
        let (root, menu) = submenu(L10n.text("menu.file"))
        let add = item(L10n.text("action.add"), #selector(MainWindowController.newCard(_:)), "n")
        add.target = window
        menu.addItem(add)
        let save = item(L10n.text("menu.save_item"), #selector(MainWindowController.saveItem(_:)), "s")
        save.target = window
        menu.addItem(save)
        let cancel = item(L10n.text("menu.cancel_editing"), #selector(MainWindowController.cancelEditing(_:)))
        cancel.target = window
        menu.addItem(cancel)
        menu.addItem(.separator())
        let importBackup = item(L10n.text("menu.import_backup_udpt"), #selector(MainWindowController.importUDPT(_:)), "i", [.command, .shift])
        importBackup.target = window
        menu.addItem(importBackup)
        let exportBackup = item(L10n.text("menu.export_backup_udpt"), #selector(MainWindowController.exportUDPT(_:)), "e", [.command, .shift])
        exportBackup.target = window
        menu.addItem(exportBackup)
        menu.addItem(.separator())
        let lock = item(L10n.text("action.lock"), #selector(MainWindowController.requestLock(_:)), "l", [.command, .shift])
        lock.target = window
        menu.addItem(lock)
        menu.addItem(item(L10n.text("action.closeVault"), #selector(NSWindow.performClose(_:)), "w"))
        return root
    }

    private static func editMenuItem() -> NSMenuItem {
        let (root, menu) = submenu(L10n.text("menu.edit"))
        menu.addItem(item(L10n.text("menu.undo"), Selector(("undo:")), "z"))
        menu.addItem(item(L10n.text("menu.redo"), Selector(("redo:")), "z", [.command, .shift]))
        menu.addItem(.separator())
        menu.addItem(item(L10n.text("menu.cut"), #selector(NSText.cut(_:)), "x"))
        menu.addItem(item(L10n.text("menu.copy"), #selector(NSText.copy(_:)), "c"))
        menu.addItem(item(L10n.text("menu.paste"), #selector(NSText.paste(_:)), "v"))
        menu.addItem(item(L10n.text("menu.selectAll"), #selector(NSText.selectAll(_:)), "a"))
        return root
    }

    private static func viewMenuItem(window: MainWindowController) -> NSMenuItem {
        let (root, menu) = submenu(L10n.text("menu.view"))
        let search = item(L10n.text("action.search"), #selector(MainWindowController.focusSearch(_:)), "f")
        search.target = window
        menu.addItem(search)
        let sidebar = item(L10n.text("menu.toggle_sidebar"), #selector(MainWindowController.toggleSidebar(_:)), "s", [.command, .control])
        sidebar.target = window
        menu.addItem(sidebar)
        return root
    }

    private static func windowMenuItem() -> NSMenuItem {
        let (root, menu) = submenu(L10n.text("menu.window"))
        menu.addItem(item(L10n.text("menu.minimize"), #selector(NSWindow.performMiniaturize(_:)), "m"))
        menu.addItem(item(L10n.text("menu.zoom"), #selector(NSWindow.performZoom(_:))))
        return root
    }
}
