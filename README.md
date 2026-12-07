# Markdown 阅读器（macOS 原生版）

轻量级原生 Markdown 阅读/编辑器：AppKit 外壳 + WKWebView 渲染，完全离线运行。

## 下载安装（推荐）

1. 到 [Releases](https://github.com/zysuser1992/markdown_app/releases) 下载最新 `MarkdownReader-x.y.z.dmg`
2. 双击打开 DMG，把 **Markdown Reader** 拖入 **Applications** 文件夹
3. 首次打开若提示「无法验证开发者」：在应用图标上 **右键 → 打开**（开源 ad-hoc 签名，未做 Apple 公证）

系统要求：macOS 12+，Intel 与 Apple Silicon 通用。
推送 `v*` tag 后 GitHub Actions 会自动构建 DMG 并发布到 Releases。

## 功能

- **左侧文件列表**：添加本地 `.md/.markdown/.txt` 文件或**整个文件夹**（树形展开子目录与文档），支持拖拽入列表、右键刷新/移除/在 Finder 中显示；列表持久化，重启保留
- **右侧分屏编辑**：左源码（行号、Tab 缩进）右实时预览；GFM 表格、任务列表、代码高亮、本地图片
- **三栏布局**：左侧文件菜单 / 中间目录栏 / 右侧正文；打开文件默认**阅读模式**并自动展开目录栏
- **目录栏**：标题大纲按层级缩进，点击跳转章节，滚动自动高亮当前章节；工具栏「☰ 目录」按钮（⌘T）隐藏/显示中间栏；**右边界可拖拽调宽**（160–480px，宽度自动保存）；编辑模式下点击目录自动切回分屏
- **侧边栏折叠**：侧边栏右上角小按钮 / `⌃⌘S` / 「显示」菜单折叠；折叠后预览工具栏左侧出现恢复按钮；不占用窗口标题栏空间
- **内容搜索**：
  - 文件内：工具栏搜索框（目录开关左侧），`⌘F` 聚焦；预览高亮所有匹配，`Enter`/`↓` 下一个、`⇧Enter`/`↑` 上一个循环跳转并显示 `x/n` 计数；编辑模式下按源码区间选中定位
  - 全局：`⌘⇧F` 弹窗，递归搜索左侧列表全部文件（含文件夹），结果列表显示匹配行内容 + 文件路径:行号；回车/双击以**阅读模式**打开对应文件，基于「源码行号→渲染块」精确映射 + 关键词文本定位，滚动到匹配位置并闪烁提示（代码块按块内行偏移定位）
- **三种模式**：阅读 `⌘1` / 分屏 `⌘2` / 编辑 `⌘3`（打开文件时默认阅读）
- **保存**：`⌘S` 写回原文件，`⇧⌘S` 另存为；未保存修改在切换文件/关窗/退出时提示
- **其他**：跟随系统深浅色、滚动同步、Finder「打开方式」文件关联、GBK 编码文件读取兜底

## 使用

已安装到 `/Applications/Markdown Reader.app`，可从启动台 / Spotlight（搜「Markdown」）打开。

快捷键：`⌘O` 添加文件/文件夹 · `⌘S` 保存 · `⇧⌘S` 另存为 · `⌘1/2/3` 阅读/分屏/编辑 · `⌘T` 目录 · `⌃⌘S` 折叠侧边栏 · `⌘F` 文件内搜索 · `⌘⇧F` 全局搜索 · `⇧⌘R` 在 Finder 中显示

## 重新构建安装

```bash
./build.sh        # 编译并安装到 /Applications
./package.sh      # 只构建并生成 DMG 安装包（build/MarkdownReader-<版本>.dmg）
```

要求：macOS 12+，Xcode Command Line Tools（`swiftc`）。

## 目录结构

```
Sources/                 Swift 源码（窗口、侧边栏、WebView 桥接、持久化）
Resources/               前端页面与离线 JS 库（marked / highlight.js）
Tools/makeicon.swift     应用图标生成脚本
Tools/selftest.swift     进程内自检（渲染/桥接验证）
examples/测试文档.md      功能测试样例
build.sh                 编译 → 打包 .app → 签名 → 安装到 /Applications
package.sh               构建可分发 DMG（含 Applications 快捷方式）
.github/workflows/       推 v* tag 自动构建 DMG 并发布 Release
```

数据目录：`~/Library/Application Support/MarkdownReader/`（文件列表、页面缓存）。