// 进程内自检：验证 WebView 页面加载、Markdown 渲染、消息桥接
// 由 build.sh 之外的测试命令编译运行，不随应用分发
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)

let window = NSWindow(
    contentRect: NSRect(x: -3000, y: -3000, width: 900, height: 600),
    styleMask: [.titled], backing: .buffered, defer: false
)
let editor = EditorViewController()
window.contentViewController = editor
window.orderFront(nil)

final class Recorder: NSObject, EditorDelegate {
    var dirtyMessages: [Bool] = []
    var saveMessages: [String] = []
    func editor(_ editor: EditorViewController, didChangeDirty dirty: Bool) {
        dirtyMessages.append(dirty)
    }
    func editor(_ editor: EditorViewController, didRequestSave text: String) {
        saveMessages.append(text)
    }
    func editorDidRequestToggleSidebar(_ editor: EditorViewController) {}
}
let recorder = Recorder()
editor.delegate = recorder

// 侧边栏折叠能力验证
let wc = WindowController()
let sidebarItem = wc.splitVC.splitViewItems[0]
guard sidebarItem.canCollapse else { fail("侧边栏不可折叠") }
wc.toggleSidebarAction(nil)
guard sidebarItem.isCollapsed else { fail("侧边栏折叠失败") }
wc.toggleSidebarAction(nil)
guard !sidebarItem.isCollapsed else { fail("侧边栏展开失败") }
wc.window?.orderOut(nil)
print("PASS: 侧边栏折叠/展开")

let md = """
# 标题测试

## 二级标题

| 列A | 列B |
| --- | --- |
| 1 | 2 |

```swift
let x = 1
```

- [x] 已完成任务
"""
let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("mdreader_selftest.md")
try! md.write(to: tmp, atomically: true, encoding: .utf8)

func fail(_ msg: String) -> Never {
    print("FAIL: \(msg)")
    exit(1)
}

// 看门狗：15 秒超时
DispatchQueue.main.asyncAfter(deadline: .now() + 15) { fail("超时") }

func waitReady(_ attempts: Int = 0) {
    editor.getText { text in
        if text != nil {
            editor.loadDocument(path: tmp.path, text: md)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { verify() }
        } else if attempts < 50 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { waitReady(attempts + 1) }
        } else {
            fail("JS 页面未就绪")
        }
    }
}

func verify() {
    editor.getText { text in
        guard text == md else { fail("loadDocument 文本不一致") }
        editor.getRenderedHTML { html in
            guard let html = html else { fail("无法取得渲染结果") }
            guard html.contains("<h1") else { fail("标题未渲染") }
            guard html.contains("<table") else { fail("表格未渲染") }
            guard html.contains("hljs") else { fail("代码高亮未生效") }
            guard html.contains("checkbox") else { fail("任务列表未渲染") }
            guard recorder.dirtyMessages.contains(false) else { fail("桥接消息未收到") }
            editor.query("document.querySelectorAll('#toc .toc-item').length") { count in
                guard (count as? Int) == 2 else { fail("目录条目数不正确: \(String(describing: count))") }
                editor.query("document.body.dataset.mode") { mode in
                    guard (mode as? String) == "read" else { fail("打开文件后默认不是阅读模式") }
                    editor.query("document.body.classList.contains('toc-open')") { open in
                        guard (open as? Bool) == true else { fail("打开文件后目录栏未展开") }
                        editor.toggleTOC()
                        editor.query("document.body.classList.contains('toc-open')") { open2 in
                            guard (open2 as? Bool) == false else { fail("目录开关隐藏失败") }
                            editor.toggleTOC()
                            editor.query("document.body.classList.contains('toc-open')") { open3 in
                                guard (open3 as? Bool) == true else { fail("目录开关显示失败") }
                                verifyResize()
                            }
                        }
                    }
                }
            }
        }
    }
}

waitReady()
app.run()

func verifyResize() {
    let savedWidth = LibraryStore.shared.tocWidth
    editor.query("document.getElementById('tocpane').getBoundingClientRect().width") { w0 in
        let startW = (w0 as? Double) ?? 250
        let dragJS = """
        (function(){
          var d = document.getElementById('tocdivider');
          var r = d.getBoundingClientRect();
          var x = r.left + 2;
          d.dispatchEvent(new PointerEvent('pointerdown', {clientX: x, clientY: 100, pointerId: 1, bubbles: true}));
          d.dispatchEvent(new PointerEvent('pointermove', {clientX: x + 60, clientY: 100, pointerId: 1, bubbles: true}));
          d.dispatchEvent(new PointerEvent('pointerup', {clientX: x + 60, clientY: 100, pointerId: 1, bubbles: true}));
          return document.getElementById('tocpane').getBoundingClientRect().width;
        })()
        """
        editor.query(dragJS) { width in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                let stored = LibraryStore.shared.tocWidth
                // 先恢复用户原有宽度设置，再做断言
                LibraryStore.shared.tocWidth = savedWidth
                LibraryStore.shared.save()
                guard let w = width as? Double, abs(w - (startW + 60)) < 2 else {
                    fail("拖拽调宽失败: \(String(describing: width))，期望 \(startW + 60)")
                }
                guard let stored = stored, abs(stored - (startW + 60)) < 2 else {
                    fail("目录栏宽度未持久化")
                }
                verifySearch()
            }
        }
    }
}

func verifySearch() {
    let setJS = "(function(){ var i = document.getElementById('searchinput'); i.value = '标题'; i.dispatchEvent(new Event('input')); return true; })()"
    editor.query(setJS) { _ in
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            editor.query("document.querySelectorAll('mark.search-hit').length") { n in
                guard (n as? Int) == 2 else { fail("文件内搜索高亮数不正确: \(String(describing: n))") }
                editor.query("(function(){ window.app.searchNext(); var c = document.querySelector('mark.search-hit.current'); return c ? c.textContent : null; })()") { cur in
                    guard (cur as? String) == "标题" else { fail("搜索匹配跳转失败") }
                    editor.query("(function(){ window.app.gotoLine(3, '二级'); return document.body.dataset.mode + '|' + (document.getElementById('preview').children[1].dataset.lineStart || '') + '|' + (document.querySelector('mark.goto-hit.current') ? 'mark' : 'nomark'); })()") { info in
                        guard (info as? String) == "read|3|mark" else { fail("全局搜索定位失败: \(String(describing: info))") }
                        verifyGlobalEngine()
                    }
                }
            }
        }
    }
}

func verifyGlobalEngine() {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mdreader_globalsearch")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let f1 = dir.appendingPathComponent("a.md")
    let f2 = dir.appendingPathComponent("b.md")
    try! "第一行\n含斑马关键词的行\n".write(to: f1, atomically: true, encoding: .utf8)
    try! "another 斑马 line\n".write(to: f2, atomically: true, encoding: .utf8)
    let results = GlobalSearchController.search("斑马", in: [f1.path, f2.path])
    guard results.count == 2, results[0].line == 2, results[1].line == 1 else {
        fail("全局搜索引擎结果不正确: \(results)")
    }
    try? FileManager.default.removeItem(at: dir)
    verifyPickFlow()
}

func verifyPickFlow() {
    var long = "# 长文档\n\n"
    for i in 1...60 { long += "段落 \(i)：这是一段用于撑高预览区的填充文字。\n\n" }
    long += "## 目标章节\n\n这里包含斑马关键词的目标段落。\n"
    let f = FileManager.default.temporaryDirectory.appendingPathComponent("mdreader_pick.md")
    try! long.write(to: f, atomically: true, encoding: .utf8)
    // 模拟全局搜索选中：打开与定位同一次调用
    editor.loadDocument(path: f.path, text: long, gotoLine: 125, keyword: "斑马")
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
        editor.query("(function(){ var p = document.getElementById('previewpane'); var mk = document.querySelector('mark.goto-hit.current'); return p.scrollTop + '|' + (mk ? mk.textContent : 'none'); })()") { info in
            guard let s = info as? String,
                  let top = Double(s.split(separator: "|")[0]),
                  top > 100, s.contains("斑马") else {
                fail("选择搜索结果后未定位/高亮关键词: \(String(describing: info))")
            }
            try? FileManager.default.removeItem(at: f)
            print("PASS: 页面加载 / GFM渲染 / 代码高亮 / 消息桥接 / 三栏布局 / 默认阅读+目录 / 目录开关 / 拖拽调宽 / 文件内搜索+跳转 / 全局搜索引擎 / 打开即定位关键词 全部正常")
            try? FileManager.default.removeItem(at: tmp)
            exit(0)
        }
    }
}