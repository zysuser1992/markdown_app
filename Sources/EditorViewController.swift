import AppKit
import WebKit

protocol EditorDelegate: AnyObject {
    func editor(_ editor: EditorViewController, didChangeDirty dirty: Bool)
    func editor(_ editor: EditorViewController, didRequestSave text: String)
    func editorDidRequestToggleSidebar(_ editor: EditorViewController)
}

/// 避免 WKUserContentController 强引用造成的循环引用
private final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}

final class EditorViewController: NSViewController, WKScriptMessageHandler, WKNavigationDelegate {
    weak var delegate: EditorDelegate?

    private var webView: WKWebView!
    private var isReady = false
    private var pendingDocument: [String: Any]?
    private var pendingMode: String?
    private var pendingSidebarCollapsed: Bool?

    override func loadView() {
        let config = WKWebViewConfiguration()
        config.userContentController.add(WeakScriptHandler(self), name: "bridge")
        config.preferences.setValue(true, forKey: "developerExtrasEnabled")
        webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), configuration: config)
        webView.navigationDelegate = self
        webView.allowsMagnification = false
        view = webView
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        guard let html = assembleHTML() else { return }
        let webDir = LibraryStore.shared.dir.appendingPathComponent("web", isDirectory: true)
        try? FileManager.default.createDirectory(at: webDir, withIntermediateDirectories: true)
        let htmlURL = webDir.appendingPathComponent("editor.html")
        do {
            try html.write(to: htmlURL, atomically: true, encoding: .utf8)
            // 允许读取本机文件，便于渲染 Markdown 中的本地图片
            webView.loadFileURL(htmlURL, allowingReadAccessTo: URL(fileURLWithPath: "/"))
        } catch {
            NSLog("写入编辑器页面失败: \(error)")
        }
    }

    /// 将 HTML/CSS/JS 资源合并为单文件页面
    private func assembleHTML() -> String? {
        guard let res = Bundle.main.resourceURL else { return nil }
        func read(_ name: String) -> String? {
            try? String(contentsOf: res.appendingPathComponent(name), encoding: .utf8)
        }
        guard var html = read("editor.html"),
              let css = read("app.css"),
              let appJS = read("app.js"),
              let marked = read("marked.min.js"),
              let hljs = read("highlight.min.js") else { return nil }

        func safeScript(_ s: String) -> String {
            s.replacingOccurrences(of: "</script", with: "<\\/script")
        }
        html = html.replacingOccurrences(of: "@@APP_CSS@@", with: css)
        html = html.replacingOccurrences(of: "@@MARKED_JS@@", with: safeScript(marked))
        html = html.replacingOccurrences(of: "@@HLJS_JS@@", with: safeScript(hljs))
        html = html.replacingOccurrences(of: "@@APP_JS@@", with: safeScript(appJS))
        return html
    }

    // MARK: - 对外接口

    func loadDocument(path: String, text: String, gotoLine: Int? = nil, keyword: String? = nil) {
        let url = URL(fileURLWithPath: path)
        var doc: [String: Any] = [
            "name": url.lastPathComponent,
            "path": path,
            "dir": url.deletingLastPathComponent().path,
            "text": text,
        ]
        if let line = gotoLine {
            doc["goto"] = ["line": line, "keyword": keyword ?? ""]
        }
        if isReady {
            evaluate("window.app.loadDocument(\(jsonString(doc)))")
        } else {
            pendingDocument = doc
        }
    }

    func showEmpty() {
        pendingDocument = nil
        if isReady { evaluate("window.app.showEmpty()") }
    }

    func markSaved() {
        if isReady { evaluate("window.app.markSaved()") }
    }

    func setMode(_ mode: String) {
        if isReady {
            evaluate("window.app.setMode(\(jsonString(mode)))")
        } else {
            pendingMode = mode
        }
    }

    func toggleTOC() {
        if isReady { evaluate("window.app.toggleTOC()") }
    }

    func focusSearch() {
        if isReady { evaluate("window.app.focusSearch()") }
    }

    func gotoLine(_ line: Int, keyword: String) {
        if isReady { evaluate("window.app.gotoLine(\(line), \(jsonString(keyword)))") }
    }

    func setSidebarCollapsed(_ collapsed: Bool) {
        if isReady {
            evaluate("window.app.setSidebarCollapsed(\(collapsed ? "true" : "false"))")
        } else {
            pendingSidebarCollapsed = collapsed
        }
    }

    func getText(completion: @escaping (String?) -> Void) {
        guard isReady else { completion(nil); return }
        webView.evaluateJavaScript("window.app.getText()") { result, _ in
            completion(result as? String)
        }
    }

    func getRenderedHTML(completion: @escaping (String?) -> Void) {
        guard isReady else { completion(nil); return }
        webView.evaluateJavaScript("document.getElementById('preview').innerHTML") { result, _ in
            completion(result as? String)
        }
    }

    /// 通用 JS 查询（自检与后续扩展用）
    func query(_ js: String, completion: @escaping (Any?) -> Void) {
        guard isReady else { completion(nil); return }
        webView.evaluateJavaScript(js) { result, _ in completion(result) }
    }

    private func evaluate(_ js: String) {
        webView.evaluateJavaScript(js) { _, error in
            if let error = error { NSLog("JS 执行失败: \(error)") }
        }
    }

    private func jsonString(_ value: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed]),
              let s = String(data: data, encoding: .utf8) else { return "null" }
        return s
    }

    // MARK: - JS 消息

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "bridge", let body = message.body as? [String: Any] else { return }
        switch body["type"] as? String {
        case "ready":
            isReady = true
            if let w = LibraryStore.shared.tocWidth {
                evaluate("window.app.setTOCWidth(\(w))")
            }
            if let mode = pendingMode {
                pendingMode = nil
                setMode(mode)
            }
            if let doc = pendingDocument {
                pendingDocument = nil
                evaluate("window.app.loadDocument(\(jsonString(doc)))")
            }
            if let collapsed = pendingSidebarCollapsed {
                pendingSidebarCollapsed = nil
                setSidebarCollapsed(collapsed)
            }
        case "dirty":
            delegate?.editor(self, didChangeDirty: (body["value"] as? Bool) ?? false)
        case "save":
            if let text = body["text"] as? String {
                delegate?.editor(self, didRequestSave: text)
            }
        case "openExternal":
            if let s = body["url"] as? String, let url = URL(string: s) {
                NSWorkspace.shared.open(url)
            }
        case "toggleSidebar":
            delegate?.editorDidRequestToggleSidebar(self)
        case "tocWidth":
            if let w = body["value"] as? Double {
                LibraryStore.shared.tocWidth = w
                LibraryStore.shared.save()
            }
        default:
            break
        }
    }

    // MARK: - 导航策略：链接在外部打开，禁止页面内跳转

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if navigationAction.navigationType == .linkActivated, let url = navigationAction.request.url {
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }
}