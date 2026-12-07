import AppKit

protocol SidebarDelegate: AnyObject {
    func sidebar(_ sidebar: SidebarViewController, didSelectPath path: String)
    func sidebarDidRequestAdd(_ sidebar: SidebarViewController)
    func sidebarDidRequestCollapse(_ sidebar: SidebarViewController)
    func sidebar(_ sidebar: SidebarViewController, didRemovePath path: String)
}

/// 树节点：文件或文件夹（文件夹子节点懒加载）
final class FileNode: NSObject {
    let path: String
    let isFolder: Bool
    let isRoot: Bool
    private var cachedChildren: [FileNode]?

    init(path: String, isFolder: Bool, isRoot: Bool) {
        self.path = path
        self.isFolder = isFolder
        self.isRoot = isRoot
    }

    var name: String { (path as NSString).lastPathComponent }

    var children: [FileNode] {
        guard isFolder else { return [] }
        if let cached = cachedChildren { return cached }
        let fm = FileManager.default
        var dirs: [FileNode] = []
        var files: [FileNode] = []
        let names = (try? fm.contentsOfDirectory(atPath: path))?
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending } ?? []
        for name in names where !name.hasPrefix(".") {
            let full = (path as NSString).appendingPathComponent(name)
            var isDir: ObjCBool = false
            fm.fileExists(atPath: full, isDirectory: &isDir)
            if isDir.boolValue {
                dirs.append(FileNode(path: full, isFolder: true, isRoot: false))
            } else if SidebarViewController.isSupported(URL(fileURLWithPath: full)) {
                files.append(FileNode(path: full, isFolder: false, isRoot: false))
            }
        }
        cachedChildren = dirs + files
        return cachedChildren!
    }

    func invalidate() { cachedChildren = nil }
}

/// 接受外部文件/文件夹拖入的大纲视图
final class DropOutlineView: NSOutlineView {
    var onDropURLs: (([URL]) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        registerForDraggedTypes([.fileURL])
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        guard let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL],
              !urls.isEmpty else { return false }
        onDropURLs?(urls)
        return true
    }
}

final class SidebarViewController: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate {
    weak var delegate: SidebarDelegate?

    private var outlineView: DropOutlineView!
    private var removeButton: NSButton!
    private var suppressSelectionEvent = false
    private var roots: [FileNode] = []
    private var expandedPaths: Set<String> = []

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 250, height: 600))

        // ---- 顶部栏：右上角折叠按钮 ----
        let header = NSView()
        header.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(header)

        let headerLabel = NSTextField(labelWithString: "文件")
        headerLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        headerLabel.textColor = .secondaryLabelColor
        headerLabel.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(headerLabel)

        let collapseButton = NSButton(image: NSImage(systemSymbolName: "sidebar.left", accessibilityDescription: nil)!, target: self, action: #selector(collapseClicked))
        collapseButton.isBordered = false
        collapseButton.contentTintColor = .secondaryLabelColor
        collapseButton.toolTip = "折叠侧边栏（⌃⌘S）"
        collapseButton.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(collapseButton)

        // ---- 大纲视图 ----
        outlineView = DropOutlineView(frame: .zero)
        outlineView.dataSource = self
        outlineView.delegate = self
        outlineView.headerView = nil
        outlineView.rowHeight = 44
        outlineView.backgroundColor = .clear
        outlineView.selectionHighlightStyle = .sourceList
        outlineView.style = .sourceList
        outlineView.allowsEmptySelection = true
        outlineView.allowsMultipleSelection = false
        outlineView.intercellSpacing = NSSize(width: 0, height: 2)
        outlineView.indentationPerLevel = 14
        outlineView.autoresizesOutlineColumn = true
        outlineView.onDropURLs = { [weak self] urls in
            self?.handleDroppedURLs(urls)
        }

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("file"))
        column.resizingMask = .autoresizingMask
        outlineView.addTableColumn(column)
        outlineView.outlineTableColumn = column

        // 右键菜单（按点击行构建）
        outlineView.menu = NSMenu()
        outlineView.menu?.delegate = self

        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = outlineView
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.automaticallyAdjustsContentInsets = false
        root.addSubview(scroll)

        // ---- 底部按钮栏 ----
        let bottomBar = NSView()
        bottomBar.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(bottomBar)

        let addButton = NSButton(title: "添加", image: NSImage(systemSymbolName: "plus", accessibilityDescription: nil)!, target: self, action: #selector(addClicked))
        addButton.bezelStyle = .rounded
        addButton.controlSize = .small
        addButton.imagePosition = .imageLeading
        addButton.toolTip = "添加文件或文件夹（⌘O）"
        addButton.translatesAutoresizingMaskIntoConstraints = false
        bottomBar.addSubview(addButton)

        removeButton = NSButton(title: "", image: NSImage(systemSymbolName: "minus", accessibilityDescription: nil)!, target: self, action: #selector(removeClicked(_:)))
        removeButton.bezelStyle = .rounded
        removeButton.controlSize = .small
        removeButton.isEnabled = false
        removeButton.toolTip = "从列表移除"
        removeButton.translatesAutoresizingMaskIntoConstraints = false
        bottomBar.addSubview(removeButton)

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: root.topAnchor),
            header.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            header.heightAnchor.constraint(equalToConstant: 30),
            headerLabel.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 14),
            headerLabel.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            collapseButton.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -10),
            collapseButton.centerYAnchor.constraint(equalTo: header.centerYAnchor),

            scroll.topAnchor.constraint(equalTo: header.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomBar.topAnchor),

            bottomBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            bottomBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            bottomBar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            bottomBar.heightAnchor.constraint(equalToConstant: 40),

            addButton.leadingAnchor.constraint(equalTo: bottomBar.leadingAnchor, constant: 10),
            addButton.centerYAnchor.constraint(equalTo: bottomBar.centerYAnchor),
            removeButton.trailingAnchor.constraint(equalTo: bottomBar.trailingAnchor, constant: -10),
            removeButton.centerYAnchor.constraint(equalTo: bottomBar.centerYAnchor),
        ])

        view = root
        reload()
    }

    // MARK: - 对外接口

    func reload() {
        roots = LibraryStore.shared.entries.map {
            FileNode(path: $0.path, isFolder: $0.isFolder, isRoot: true)
        }
        outlineView.reloadData()
        // 恢复展开状态
        for path in expandedPaths {
            if let node = findNode(path, expand: false), node.isFolder {
                outlineView.expandItem(node)
            }
        }
        removeButton.isEnabled = outlineView.selectedRow >= 0
    }

    func select(path: String?) {
        suppressSelectionEvent = true
        defer { suppressSelectionEvent = false }
        guard let path = path, let node = findNode(path, expand: true) else {
            outlineView.deselectAll(nil)
            removeButton.isEnabled = false
            return
        }
        let row = outlineView.row(forItem: node)
        guard row >= 0 else { return }
        outlineView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        outlineView.scrollRowToVisible(row)
        removeButton.isEnabled = true
    }

    /// 沿路径查找节点；expand 为 true 时顺带展开祖先文件夹
    private func findNode(_ path: String, expand: Bool) -> FileNode? {
        for root in roots {
            if root.path == path { return root }
            if root.isFolder && path.hasPrefix(root.path + "/") {
                if expand { outlineView.expandItem(root) }
                return search(root, path: path, expand: expand)
            }
        }
        return nil
    }

    private func search(_ node: FileNode, path: String, expand: Bool) -> FileNode? {
        for child in node.children {
            if child.path == path { return child }
            if child.isFolder && path.hasPrefix(child.path + "/") {
                if expand { outlineView.expandItem(child) }
                return search(child, path: path, expand: expand)
            }
        }
        return nil
    }

    // MARK: - 数据源

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        guard let node = item as? FileNode else { return roots.count }
        return node.children.count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        guard let node = item as? FileNode else { return roots[index] }
        return node.children[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        (item as? FileNode)?.isFolder ?? false
    }

    // MARK: - 代理

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let node = item as? FileNode else { return nil }
        let exists = FileManager.default.fileExists(atPath: node.path)

        let cell = NSTableCellView()

        let icon = NSImageView()
        let symbol = node.isFolder ? "folder" : "doc.text"
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13, weight: .regular))
        icon.contentTintColor = node.isFolder ? .systemBlue : .secondaryLabelColor
        icon.translatesAutoresizingMaskIntoConstraints = false

        let title = NSTextField(labelWithString: node.name)
        title.font = .systemFont(ofSize: 13, weight: node.isFolder ? .semibold : .medium)
        title.lineBreakMode = .byTruncatingMiddle
        title.translatesAutoresizingMaskIntoConstraints = false
        title.textColor = exists ? .labelColor : .tertiaryLabelColor

        let subtitleText: String
        if !exists {
            subtitleText = node.isFolder ? "文件夹不存在" : "文件不存在"
        } else if node.isFolder {
            subtitleText = "文件夹"
        } else if node.isRoot {
            subtitleText = ((node.path as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath
        } else {
            subtitleText = ""
        }
        let subtitle = NSTextField(labelWithString: subtitleText)
        subtitle.font = .systemFont(ofSize: 10.5)
        subtitle.textColor = exists ? .secondaryLabelColor : .systemRed
        subtitle.lineBreakMode = .byTruncatingMiddle
        subtitle.translatesAutoresizingMaskIntoConstraints = false

        cell.addSubview(icon)
        cell.addSubview(title)
        cell.addSubview(subtitle)
        cell.textField = title
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
            icon.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 16),
            title.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 6),
            title.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -8),
            title.topAnchor.constraint(equalTo: cell.topAnchor, constant: 4),
            subtitle.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            subtitle.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -8),
            subtitle.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 2),
        ])
        return cell
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        let row = outlineView.selectedRow
        removeButton.isEnabled = row >= 0
        guard !suppressSelectionEvent, row >= 0,
              let node = outlineView.item(atRow: row) as? FileNode,
              !node.isFolder else { return }
        delegate?.sidebar(self, didSelectPath: node.path)
    }

    func outlineViewItemDidExpand(_ notification: Notification) {
        if let node = notification.userInfo?["NSObject"] as? FileNode {
            expandedPaths.insert(node.path)
        }
    }

    func outlineViewItemDidCollapse(_ notification: Notification) {
        if let node = notification.userInfo?["NSObject"] as? FileNode {
            expandedPaths.remove(node.path)
        }
    }

    // MARK: - 动作

    @objc private func addClicked() {
        delegate?.sidebarDidRequestAdd(self)
    }

    @objc private func collapseClicked() {
        delegate?.sidebarDidRequestCollapse(self)
    }

    private func clickedNode() -> FileNode? {
        let row = outlineView.clickedRow >= 0 ? outlineView.clickedRow : outlineView.selectedRow
        guard row >= 0 else { return nil }
        return outlineView.item(atRow: row) as? FileNode
    }

    @objc private func removeClicked(_ sender: Any?) {
        guard let node = clickedNode(), node.isRoot else { return }
        LibraryStore.shared.remove(node.path)
        expandedPaths.remove(node.path)
        reload()
        delegate?.sidebar(self, didRemovePath: node.path)
    }

    @objc private func revealClicked(_ sender: Any?) {
        guard let node = clickedNode() else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: node.path)])
    }

    @objc private func refreshClicked(_ sender: Any?) {
        guard let node = clickedNode(), node.isFolder else { return }
        node.invalidate()
        outlineView.reloadItem(node, reloadChildren: true)
    }

    private func handleDroppedURLs(_ urls: [URL]) {
        let paths = urls
            .filter { SidebarViewController.isSupported($0) || SidebarViewController.isDirectory($0) }
            .map { $0.path }
        guard !paths.isEmpty else { return }
        let added = LibraryStore.shared.add(paths)
        reload()
        guard let first = added.first ?? paths.first else { return }
        select(path: first)
        if !SidebarViewController.isDirectory(URL(fileURLWithPath: first)) {
            delegate?.sidebar(self, didSelectPath: first)
        }
    }

    static func isSupported(_ url: URL) -> Bool {
        ["md", "markdown", "mdown", "mkd", "txt", "text"].contains(url.pathExtension.lowercased())
    }

    static func isDirectory(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }
}

// MARK: - 右键菜单动态构建

extension SidebarViewController: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard let node = clickedNode() else { return }
        if node.isFolder {
            menu.addItem(withTitle: "刷新", action: #selector(refreshClicked(_:)), keyEquivalent: "").target = self
        }
        menu.addItem(withTitle: "在 Finder 中显示", action: #selector(revealClicked(_:)), keyEquivalent: "").target = self
        if node.isRoot {
            menu.addItem(.separator())
            menu.addItem(withTitle: "从列表移除", action: #selector(removeClicked(_:)), keyEquivalent: "").target = self
        }
    }
}