import AppKit

/// 全局搜索弹窗（⌘⇧F）：检索左侧列表所有文件（含文件夹递归）的内容
final class GlobalSearchController: NSObject, NSWindowDelegate, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    struct Result {
        let path: String
        let line: Int
        let text: String
    }

    var onPick: ((String, Int, String) -> Void)?

    private var panel: NSWindow?
    private var field: NSTextField!
    private var table: NSTableView!
    private var statusLabel: NSTextField!
    private var results: [Result] = []
    private var pendingWork: DispatchWorkItem?

    // MARK: - 检索引擎

    /// 左侧列表展开为文件路径集合（文件夹递归，跳过隐藏文件）
    static func libraryFilePaths(limit: Int = 5000) -> [String] {
        var out: [String] = []
        let fm = FileManager.default
        for entry in LibraryStore.shared.entries {
            if !entry.isFolder {
                out.append(entry.path)
                continue
            }
            guard let en = fm.enumerator(
                at: URL(fileURLWithPath: entry.path),
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { continue }
            for case let url as URL in en {
                if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true { continue }
                if SidebarViewController.isSupported(url) {
                    out.append(url.path)
                    if out.count >= limit { return out }
                }
            }
        }
        return out
    }

    /// 逐行大小写不敏感匹配
    static func search(_ query: String, in paths: [String], limit: Int = 300) -> [Result] {
        guard !query.isEmpty else { return [] }
        let lq = query.lowercased()
        var out: [Result] = []
        for path in paths {
            guard let text = WindowController.readText(at: path) else { continue }
            for (i, line) in text.components(separatedBy: "\n").enumerated() {
                guard line.lowercased().contains(lq) else { continue }
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                out.append(Result(path: path, line: i + 1, text: String(trimmed.prefix(200))))
                if out.count >= limit { return out }
            }
        }
        return out
    }

    // MARK: - 界面

    func show(relativeTo parent: NSWindow?) {
        if panel == nil { buildPanel() }
        guard let panel = panel else { return }
        if let parent = parent {
            let pf = parent.frame
            let size = panel.frame.size
            let origin = NSPoint(
                x: pf.midX - size.width / 2,
                y: pf.maxY - size.height - 60
            )
            panel.setFrameOrigin(origin)
        } else {
            panel.center()
        }
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(field)
    }

    private func buildPanel() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 680, height: 440),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "全局搜索"
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 480, height: 280)
        window.delegate = self

        let root = NSView()
        window.contentView = root

        field = NSTextField()
        field.placeholderString = "搜索所有文件内容…（回车打开选中结果）"
        field.delegate = self
        field.font = .systemFont(ofSize: 13)
        field.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(field)

        table = NSTableView()
        table.headerView = nil
        table.rowHeight = 42
        table.dataSource = self
        table.delegate = self
        table.allowsEmptySelection = true
        table.allowsMultipleSelection = false
        table.target = self
        table.doubleAction = #selector(pickClicked)
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("result"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(scroll)

        statusLabel = NSTextField(labelWithString: "输入关键字开始搜索")
        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(statusLabel)

        NSLayoutConstraint.activate([
            field.topAnchor.constraint(equalTo: root.topAnchor, constant: 12),
            field.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            field.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            field.heightAnchor.constraint(equalToConstant: 28),

            scroll.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 10),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            scroll.bottomAnchor.constraint(equalTo: statusLabel.topAnchor, constant: -8),

            statusLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            statusLabel.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -10),
        ])

        panel = window
    }

    // MARK: - 搜索调度（防抖 + 后台线程）

    func controlTextDidChange(_ obj: Notification) {
        scheduleSearch()
    }

    private func scheduleSearch() {
        pendingWork?.cancel()
        let query = field.stringValue
        guard !query.isEmpty else {
            results = []
            table.reloadData()
            statusLabel.stringValue = "输入关键字开始搜索"
            return
        }
        statusLabel.stringValue = "搜索中…"
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            let paths = Self.libraryFilePaths()
            let found = Self.search(query, in: paths)
            DispatchQueue.main.async {
                guard self.field.stringValue == query else { return }
                self.results = found
                self.table.reloadData()
                if !found.isEmpty {
                    self.table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
                }
                self.statusLabel.stringValue = found.count >= 300
                    ? "匹配过多，仅显示前 300 条"
                    : "\(found.count) 条匹配 · 回车或双击打开"
            }
        }
        pendingWork = work
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    // MARK: - 结果列表

    func numberOfRows(in tableView: NSTableView) -> Int { results.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let r = results[row]
        let cell = NSTableCellView()

        let title = NSTextField(labelWithString: r.text)
        title.font = .systemFont(ofSize: 12.5)
        title.lineBreakMode = .byTruncatingTail
        title.translatesAutoresizingMaskIntoConstraints = false

        let subtitle = NSTextField(labelWithString:
            "\((r.path as NSString).abbreviatingWithTildeInPath) : \(r.line)")
        subtitle.font = .monospacedSystemFont(ofSize: 10.5, weight: .regular)
        subtitle.textColor = .secondaryLabelColor
        subtitle.lineBreakMode = .byTruncatingMiddle
        subtitle.translatesAutoresizingMaskIntoConstraints = false

        cell.addSubview(title)
        cell.addSubview(subtitle)
        cell.textField = title
        NSLayoutConstraint.activate([
            title.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 8),
            title.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -8),
            title.topAnchor.constraint(equalTo: cell.topAnchor, constant: 4),
            subtitle.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 8),
            subtitle.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -8),
            subtitle.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 2),
        ])
        return cell
    }

    @objc private func pickClicked() {
        pick(row: table.clickedRow)
    }

    private func pick(row: Int) {
        guard row >= 0, row < results.count else { return }
        let r = results[row]
        panel?.orderOut(nil)
        onPick?(r.path, r.line, field.stringValue)
    }

    // MARK: - 键盘

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            let row = table.selectedRow >= 0 ? table.selectedRow : 0
            pick(row: row)
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            panel?.orderOut(nil)
            return true
        }
        if commandSelector == #selector(NSResponder.moveDown(_:)) {
            if table.numberOfRows > 0 {
                table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
                table.scrollRowToVisible(0)
                panel?.makeFirstResponder(table)
            }
            return true
        }
        return false
    }

    func windowWillClose(_ notification: Notification) {
        pendingWork?.cancel()
    }
}