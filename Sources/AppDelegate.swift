import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    var windowController: WindowController!

    func applicationDidFinishLaunching(_ notification: Notification) {
        windowController = WindowController()
        buildMenu()
        windowController.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if let wc = windowController, wc.isDirty {
            return wc.confirmSaveSync() ? .terminateNow : .terminateCancel
        }
        return .terminateNow
    }

    /// Finder「打开方式」/ 拖到 Dock 图标
    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        if windowController == nil {
            windowController = WindowController()
            windowController.showWindow(nil)
        }
        windowController.addPaths(filenames)
        sender.reply(toOpenOrPrint: .success)
    }

    // MARK: - 菜单

    private func buildMenu() {
        let mainMenu = NSMenu()

        // 应用菜单
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenuItem.submenu = appMenu
        appMenu.addItem(withTitle: "关于 Markdown 阅读器", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "隐藏 Markdown 阅读器", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(withTitle: "隐藏其他", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "显示全部", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "退出 Markdown 阅读器", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        // 文件菜单
        let fileMenuItem = NSMenuItem()
        mainMenu.addItem(fileMenuItem)
        let fileMenu = NSMenu(title: "文件")
        fileMenuItem.submenu = fileMenu
        let wc = windowController
        let add = fileMenu.addItem(withTitle: "添加文件…", action: #selector(WindowController.addFiles(_:)), keyEquivalent: "o")
        add.target = wc
        let save = fileMenu.addItem(withTitle: "保存", action: #selector(WindowController.saveDocument(_:)), keyEquivalent: "s")
        save.target = wc
        let saveAs = fileMenu.addItem(withTitle: "另存为…", action: #selector(WindowController.saveDocumentAs(_:)), keyEquivalent: "s")
        saveAs.keyEquivalentModifierMask = [.command, .shift]
        saveAs.target = wc
        fileMenu.addItem(.separator())
        let reveal = fileMenu.addItem(withTitle: "在 Finder 中显示", action: #selector(WindowController.revealInFinder(_:)), keyEquivalent: "r")
        reveal.keyEquivalentModifierMask = [.command, .shift]
        reveal.target = wc
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")

        // 编辑菜单（作用于 WebView 内的编辑器）
        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "编辑")
        editMenuItem.submenu = editMenu
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = editMenu.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenu.addItem(.separator())
        let find = editMenu.addItem(withTitle: "查找…", action: #selector(WindowController.focusFind(_:)), keyEquivalent: "f")
        find.target = wc
        let globalFind = editMenu.addItem(withTitle: "全局搜索…", action: #selector(WindowController.showGlobalSearch(_:)), keyEquivalent: "f")
        globalFind.keyEquivalentModifierMask = [.command, .shift]
        globalFind.target = wc

        // 显示菜单
        let viewMenuItem = NSMenuItem()
        mainMenu.addItem(viewMenuItem)
        let viewMenu = NSMenu(title: "显示")
        viewMenuItem.submenu = viewMenu
        let toggleSidebar = viewMenu.addItem(withTitle: "显示/隐藏侧边栏", action: #selector(WindowController.toggleSidebarAction(_:)), keyEquivalent: "s")
        toggleSidebar.keyEquivalentModifierMask = [.command, .control]
        toggleSidebar.target = wc
        viewMenu.addItem(.separator())
        let read = viewMenu.addItem(withTitle: "阅读模式", action: #selector(WindowController.setReadMode(_:)), keyEquivalent: "1")
        read.target = wc
        let split = viewMenu.addItem(withTitle: "分屏模式", action: #selector(WindowController.setSplitMode(_:)), keyEquivalent: "2")
        split.target = wc
        let edit = viewMenu.addItem(withTitle: "编辑模式", action: #selector(WindowController.setEditMode(_:)), keyEquivalent: "3")
        edit.target = wc
        viewMenu.addItem(.separator())
        let toc = viewMenu.addItem(withTitle: "目录", action: #selector(WindowController.toggleTOC(_:)), keyEquivalent: "t")
        toc.target = wc

        // 窗口菜单
        let windowMenuItem = NSMenuItem()
        mainMenu.addItem(windowMenuItem)
        let windowMenu = NSMenu(title: "窗口")
        windowMenuItem.submenu = windowMenu
        windowMenu.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "缩放", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        NSApp.windowsMenu = windowMenu

        NSApp.mainMenu = mainMenu
    }
}