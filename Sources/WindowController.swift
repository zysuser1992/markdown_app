import AppKit

final class WindowController: NSWindowController, NSWindowDelegate, SidebarDelegate, EditorDelegate {
    let sidebar = SidebarViewController()
    let editor = EditorViewController()
    let splitVC = NSSplitViewController()
    private var sidebarItem: NSSplitViewItem!

    private(set) var currentPath: String?
    private(set) var isDirty = false

    private var currentName: String {
        currentPath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "未命名"
    }

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1100, height: 720),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Markdown 阅读器"
        window.minSize = NSSize(width: 820, height: 520)
        window.setFrameAutosaveName("MainWindow")
        window.tabbingMode = .disallowed

        super.init(window: window)
        window.delegate = self

        let splitVC = self.splitVC
        sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebar)
        sidebarItem.minimumThickness = 190
        sidebarItem.maximumThickness = 340
        sidebarItem.canCollapse = true
        sidebarItem.isCollapsed = false
        splitVC.addSplitViewItem(sidebarItem)
        splitVC.addSplitViewItem(NSSplitViewItem(viewController: editor))
        window.contentViewController = splitVC

        sidebar.delegate = self
        editor.delegate = self

        if !window.setFrameUsingName("MainWindow") { window.center() }

        // 恢复上次打开的文件
        if let last = LibraryStore.shared.last,
           LibraryStore.shared.contains(last),
           FileManager.default.fileExists(atPath: last) {
            sidebar.select(path: last)
            openFile(path: last)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // MARK: - 文件打开 / 保存

    func addPaths(_ paths: [String]) {
        let valid = paths.filter {
            let url = URL(fileURLWithPath: $0)
            return SidebarViewController.isSupported(url) || SidebarViewController.isDirectory(url)
        }
        guard !valid.isEmpty else { return }
        let added = LibraryStore.shared.add(valid)
        sidebar.reload()
        let target = added.first ?? valid[0]
        // 文件夹：仅加入列表并展开，不触发打开/保存确认
        if SidebarViewController.isDirectory(URL(fileURLWithPath: target)) {
            sidebar.select(path: target)
            return
        }
        confirmDiscardIfNeeded { [weak self] in
            guard let self = self else { return }
            self.sidebar.select(path: target)
            self.openFile(path: target)
        }
    }

    func openFile(path: String, gotoLine: Int? = nil, keyword: String? = nil) {
        guard FileManager.default.fileExists(atPath: path) else {
            let alert = NSAlert()
            alert.messageText = "文件不存在"
            alert.informativeText = "找不到文件：\n\(path)\n\n可能已被移动或删除。"
            alert.addButton(withTitle: "从列表移除")
            alert.addButton(withTitle: "取消")
            if alert.runModal() == .alertFirstButtonReturn {
                LibraryStore.shared.remove(path)
                sidebar.reload()
                if currentPath == path { clearDocument() }
            }
            return
        }

        guard let text = Self.readText(at: path) else {
            let alert = NSAlert()
            alert.messageText = "无法读取文件"
            alert.informativeText = "文件无法按文本读取：\(path)"
            alert.runModal()
            return
        }

        currentPath = path
        isDirty = false
        LibraryStore.shared.last = path
        LibraryStore.shared.save()

        window?.title = currentName
        window?.representedURL = URL(fileURLWithPath: path)
        window?.isDocumentEdited = false
        editor.loadDocument(path: path, text: text, gotoLine: gotoLine, keyword: keyword)
    }

    /// UTF-8 优先，其次 GB18030，最后有损 UTF-8 兜底
    static func readText(at path: String) -> String? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else { return nil }
        if let s = String(data: data, encoding: .utf8) { return s }
        let gbEncoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        if let s = String(data: data, encoding: gbEncoding) { return s }
        return String(decoding: data, as: UTF8.self)
    }

    private func clearDocument() {
        currentPath = nil
        isDirty = false
        window?.title = "Markdown 阅读器"
        window?.representedURL = nil
        window?.isDocumentEdited = false
        editor.showEmpty()
        sidebar.select(path: nil)
    }

    /// 同步取得编辑器文本（在主RunLoop上等待 JS 回调）
    private func currentTextSync() -> String? {
        var result: String?
        var done = false
        editor.getText { text in
            result = text
            done = true
        }
        let deadline = Date(timeIntervalSinceNow: 3)
        while !done && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.005))
        }
        return result
    }

    @discardableResult
    func writeText(_ text: String, to path: String) -> Bool {
        do {
            try text.write(toFile: path, atomically: true, encoding: .utf8)
            if path == currentPath {
                isDirty = false
                window?.isDocumentEdited = false
                editor.markSaved()
            }
            return true
        } catch {
            let alert = NSAlert()
            alert.messageText = "保存失败"
            alert.informativeText = "无法写入文件：\(path)\n\n\(error.localizedDescription)"
            alert.runModal()
            return false
        }
    }

    /// 退出/关窗前确认。返回 true 表示可以继续（已保存或放弃）
    func confirmSaveSync() -> Bool {
        guard isDirty else { return true }
        let alert = NSAlert()
        alert.messageText = "「\(currentName)」有未保存的修改"
        alert.informativeText = "要在继续之前保存修改吗？"
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "放弃修改")
        alert.addButton(withTitle: "取消")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            guard let text = currentTextSync(), let path = currentPath else { return false }
            return writeText(text, to: path)
        case .alertSecondButtonReturn:
            isDirty = false
            window?.isDocumentEdited = false
            return true
        default:
            return false
        }
    }

    /// 切换文件前确认（sheet 异步版）
    private func confirmDiscardIfNeeded(_ proceed: @escaping () -> Void) {
        guard isDirty, let window = window else { proceed(); return }
        let alert = NSAlert()
        alert.messageText = "「\(currentName)」有未保存的修改"
        alert.informativeText = "切换文件前是否保存？"
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "放弃修改")
        alert.addButton(withTitle: "取消")
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self = self else { return }
            switch response {
            case .alertFirstButtonReturn:
                guard let text = self.currentTextSync(), let path = self.currentPath,
                      self.writeText(text, to: path) else {
                    self.sidebar.select(path: self.currentPath)
                    return
                }
                proceed()
            case .alertSecondButtonReturn:
                self.isDirty = false
                window.isDocumentEdited = false
                proceed()
            default:
                self.sidebar.select(path: self.currentPath)
            }
        }
    }

    // MARK: - 菜单动作

    @objc func addFiles(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowedFileTypes = ["md", "markdown", "mdown", "mkd", "txt", "text"]
        panel.message = "选择要加入阅读列表的 Markdown 文件或文件夹"
        panel.prompt = "添加"
        guard let window = window else { return }
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK else { return }
            self?.addPaths(panel.urls.map { $0.path })
        }
    }

    @objc func saveDocument(_ sender: Any?) {
        guard let path = currentPath else { saveDocumentAs(sender); return }
        guard let text = currentTextSync() else { return }
        writeText(text, to: path)
    }

    @objc func saveDocumentAs(_ sender: Any?) {
        guard let text = currentTextSync() else { return }
        let panel = NSSavePanel()
        panel.allowedFileTypes = ["md"]
        panel.nameFieldStringValue = currentPath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "未命名.md"
        panel.prompt = "保存"
        guard let window = window else { return }
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self = self, response == .OK, let url = panel.url else { return }
            guard self.writeText(text, to: url.path) else { return }
            LibraryStore.shared.add([url.path])
            self.sidebar.reload()
            self.sidebar.select(path: url.path)
            self.openFile(path: url.path)
        }
    }

    @objc func revealInFinder(_ sender: Any?) {
        guard let path = currentPath else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    @objc func setReadMode(_ sender: Any?) { editor.setMode("read") }
    @objc func setSplitMode(_ sender: Any?) { editor.setMode("split") }
    @objc func setEditMode(_ sender: Any?) { editor.setMode("edit") }
    @objc func toggleTOC(_ sender: Any?) { editor.toggleTOC() }

    @objc func focusFind(_ sender: Any?) { editor.focusSearch() }

    @objc func showGlobalSearch(_ sender: Any?) { globalSearch.show(relativeTo: window) }

    private lazy var globalSearch: GlobalSearchController = {
        let controller = GlobalSearchController()
        controller.onPick = { [weak self] path, line, query in
            guard let self = self else { return }
            self.confirmDiscardIfNeeded {
                self.sidebar.select(path: path)
                self.openFile(path: path, gotoLine: line, keyword: query)
            }
        }
        return controller
    }()

    @objc func toggleSidebarAction(_ sender: Any?) {
        splitVC.toggleSidebar(nil)
        editor.setSidebarCollapsed(sidebarItem.isCollapsed)
    }

    // MARK: - SidebarDelegate

    func sidebar(_ sidebar: SidebarViewController, didSelectPath path: String) {
        guard path != currentPath else { return }
        confirmDiscardIfNeeded { [weak self] in
            self?.openFile(path: path)
        }
    }

    func sidebarDidRequestAdd(_ sidebar: SidebarViewController) {
        addFiles(nil)
    }

    func sidebarDidRequestCollapse(_ sidebar: SidebarViewController) {
        toggleSidebarAction(nil)
    }

    func sidebar(_ sidebar: SidebarViewController, didRemovePath path: String) {
        if currentPath == path { clearDocument() }
    }

    // MARK: - EditorDelegate

    func editor(_ editor: EditorViewController, didChangeDirty dirty: Bool) {
        isDirty = dirty
        window?.isDocumentEdited = dirty
    }

    func editor(_ editor: EditorViewController, didRequestSave text: String) {
        guard let path = currentPath else { return }
        writeText(text, to: path)
    }

    func editorDidRequestToggleSidebar(_ editor: EditorViewController) {
        toggleSidebarAction(nil)
    }

    // MARK: - NSWindowDelegate

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        confirmSaveSync()
    }
}