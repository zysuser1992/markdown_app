(function () {
  'use strict';

  var editor = document.getElementById('editor');
  var preview = document.getElementById('preview');
  var previewPane = document.getElementById('previewpane');
  var gutterInner = document.getElementById('gutter-inner');
  var docnameEl = document.getElementById('docname');
  var statusEl = document.getElementById('status');
  var modeButtons = Array.prototype.slice.call(document.querySelectorAll('#modes button'));
  var tocEl = document.getElementById('toc');
  var tocBtn = document.getElementById('tocbtn');
  var sidebarBtn = document.getElementById('sidebarbtn');
  var tocPane = document.getElementById('tocpane');
  var tocDivider = document.getElementById('tocdivider');

  sidebarBtn.addEventListener('click', function () {
    post({ type: 'toggleSidebar' });
  });

  var doc = null;        // { name, path, dir }
  var dirty = false;
  var renderTimer = null;

  function post(msg) {
    try { window.webkit.messageHandlers.bridge.postMessage(msg); } catch (e) {}
  }

  /* ---------- Markdown 渲染 ---------- */
  marked.setOptions({ gfm: true, breaks: false });

  function render() {
    if (!doc) return;
    var html = marked.parse(editor.value);
    preview.innerHTML = html;

    // 代码高亮
    preview.querySelectorAll('pre code').forEach(function (block) {
      try { hljs.highlightElement(block); } catch (e) {}
    });

    // 相对路径图片 → 基于文档目录的 file:// URL
    var base = 'file://' + encodeURI(doc.dir).replace(/\/?$/, '/');
    preview.querySelectorAll('img').forEach(function (img) {
      var src = img.getAttribute('src') || '';
      if (!/^(https?:|data:|file:)/i.test(src)) {
        try { img.src = new URL(src, base).href; } catch (e) {}
      }
    });

    updateStats();
    buildBlockMap();
    buildTOC();
    if (searchQuery) {
      buildHits();
      if (hitIndex >= 0) applyCurrent(false);
    }
  }

  function scheduleRender() {
    if (renderTimer) clearTimeout(renderTimer);
    renderTimer = setTimeout(render, 120);
  }

  function updateStats() {
    var text = editor.value;
    var lines = text.length ? text.split('\n').length : 0;
    var chars = text.replace(/\s/g, '').length;
    var saveState = dirty ? '未保存' : '已保存';
    statusEl.textContent = chars + ' 字 · ' + lines + ' 行 · ' + saveState;
  }

  /* ---------- 行号 ---------- */
  function updateGutter() {
    var count = editor.value.split('\n').length;
    var nums = [];
    for (var i = 1; i <= count; i++) nums.push(i);
    gutterInner.textContent = nums.join('\n');
    syncGutterScroll();
  }

  function syncGutterScroll() {
    gutterInner.style.transform = 'translateY(' + (-editor.scrollTop) + 'px)';
  }

  /* ---------- 脏状态 ---------- */
  function setDirty(value) {
    if (dirty === value) return;
    dirty = value;
    post({ type: 'dirty', value: value });
    updateDocTitle();
    updateStats();
  }

  function updateDocTitle() {
    if (!doc) { docnameEl.textContent = '未打开文件'; return; }
    docnameEl.innerHTML = '';
    docnameEl.appendChild(document.createTextNode(doc.name));
    if (dirty) {
      var dot = document.createElement('span');
      dot.className = 'dirty-dot';
      dot.textContent = '●';
      docnameEl.appendChild(dot);
    }
    docnameEl.title = doc.path;
  }

  /* ---------- 模式切换 ---------- */
  function setMode(mode) {
    if (['read', 'split', 'edit'].indexOf(mode) < 0) mode = 'split';
    document.body.dataset.mode = mode;
    modeButtons.forEach(function (b) {
      b.classList.toggle('active', b.dataset.mode === mode);
    });
    if (mode !== 'read' && doc) editor.focus();
    if (searchQuery) {
      hitIndex = Math.min(hitIndex, activeList().length - 1);
      applyCurrent(false);
    }
  }

  modeButtons.forEach(function (b) {
    b.addEventListener('click', function () { setMode(b.dataset.mode); });
  });

  /* ---------- 编辑器事件 ---------- */
  editor.addEventListener('input', function () {
    setDirty(true);
    updateGutter();
    scheduleRender();
  });

  editor.addEventListener('scroll', function () {
    syncGutterScroll();
    if (document.body.dataset.mode === 'split') {
      var max = editor.scrollHeight - editor.clientHeight;
      var ratio = max > 0 ? editor.scrollTop / max : 0;
      previewPane.scrollTop = ratio * (previewPane.scrollHeight - previewPane.clientHeight);
    }
  });

  editor.addEventListener('keydown', function (e) {
    // Tab 缩进
    if (e.key === 'Tab') {
      e.preventDefault();
      var s = editor.selectionStart, t = editor.selectionEnd;
      editor.setRangeText('  ', s, t, 'end');
      editor.dispatchEvent(new Event('input'));
    }
    // Cmd+S 保存（双保险，原生菜单也有）
    if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === 's') {
      e.preventDefault();
      requestSave();
    }
  });

  function requestSave() {
    if (!doc) return;
    post({ type: 'save', text: editor.value });
  }

  /* ---------- 预览区链接处理 ---------- */
  preview.addEventListener('click', function (e) {
    var a = e.target.closest('a');
    if (!a) return;
    e.preventDefault();
    var href = a.getAttribute('href') || '';
    if (/^https?:/i.test(href)) {
      post({ type: 'openExternal', url: href });
    } else if (href.charAt(0) === '#') {
      var target = document.getElementById(decodeURIComponent(href.slice(1)));
      if (target) target.scrollIntoView({ behavior: 'smooth' });
    } else if (href && !/^(data|file):/i.test(href) && doc) {
      try {
        var base = 'file://' + encodeURI(doc.dir).replace(/\/?$/, '/');
        post({ type: 'openExternal', url: new URL(href, base).href });
      } catch (err) {}
    }
  });

  /* ---------- 跳转关键词高亮 ---------- */
  function markKeywordIn(block, kw) {
    var lq = kw.toLowerCase();
    var walker = document.createTreeWalker(block, NodeFilter.SHOW_TEXT, null);
    var nodes = [];
    while (walker.nextNode()) nodes.push(walker.currentNode);
    var first = null;
    nodes.forEach(function (node) {
      var s = node.nodeValue;
      var ls = s.toLowerCase();
      if (ls.indexOf(lq) < 0) return;
      var frag = document.createDocumentFragment();
      var last = 0, idx;
      while ((idx = ls.indexOf(lq, last)) !== -1) {
        if (idx > last) frag.appendChild(document.createTextNode(s.slice(last, idx)));
        var m = document.createElement('mark');
        m.className = 'search-hit goto-hit' + (first ? '' : ' current');
        m.textContent = s.slice(idx, idx + kw.length);
        if (!first) first = m;
        frag.appendChild(m);
        last = idx + kw.length;
      }
      if (last < s.length) frag.appendChild(document.createTextNode(s.slice(last)));
      node.parentNode.replaceChild(frag, node);
    });
    return first;
  }

  /* ---------- 源码行号 → 渲染块映射 ---------- */
  function buildBlockMap() {
    var tokens;
    try { tokens = marked.lexer(editor.value); } catch (e) { return; }
    var line = 1, ci = 0;
    var children = preview.children;
    for (var t = 0; t < tokens.length; t++) {
      var raw = tokens[t].raw || '';
      var nl = (raw.match(/\n/g) || []).length;
      var startLine = line;
      var endLine = line + nl - (raw.charAt(raw.length - 1) === '\n' ? 1 : 0);
      var type = tokens[t].type;
      if (type !== 'space' && type !== 'def') {
        var el = children[ci++];
        if (el) {
          el.dataset.lineStart = startLine;
          el.dataset.lineEnd = Math.max(startLine, endLine);
        }
      }
      line += nl;
    }
  }

  /* ---------- 目录菜单 ---------- */
  function buildTOC() {
    var heads = preview.querySelectorAll('h1,h2,h3,h4,h5,h6');
    document.getElementById('toc-title').textContent = heads.length ? '目录 · ' + heads.length : '目录';
    tocEl.innerHTML = '';
    if (!heads.length) {
      var empty = document.createElement('div');
      empty.className = 'toc-empty';
      empty.textContent = '本文档没有标题';
      tocEl.appendChild(empty);
      return;
    }
    heads.forEach(function (h, i) {
      if (!h.id) h.id = 'md-heading-' + i;
      var b = document.createElement('button');
      b.className = 'toc-item';
      b.textContent = h.textContent;
      b.title = h.textContent;
      b.style.paddingLeft = (8 + (parseInt(h.tagName.charAt(1), 10) - 1) * 14) + 'px';
      b.dataset.target = h.id;
      b.addEventListener('click', function () {
        if (document.body.dataset.mode === 'edit') setMode('split');
        var el = document.getElementById(b.dataset.target);
        if (el) {
          var top = el.getBoundingClientRect().top - previewPane.getBoundingClientRect().top
            + previewPane.scrollTop - 12;
          previewPane.scrollTo({ top: top, behavior: 'smooth' });
        }
      });
      tocEl.appendChild(b);
    });
    updateTOCActive();
  }

  function updateTOCActive() {
    if (!document.body.classList.contains('toc-open')) return;
    var paneTop = previewPane.getBoundingClientRect().top;
    var items = tocEl.querySelectorAll('.toc-item');
    var activeId = null;
    preview.querySelectorAll('h1,h2,h3,h4,h5,h6').forEach(function (h) {
      if (h.getBoundingClientRect().top - paneTop <= 48) activeId = h.id;
    });
    items.forEach(function (b) {
      b.classList.toggle('active', b.dataset.target === activeId);
    });
  }

  function openTOC() {
    document.body.classList.add('toc-open');
    tocBtn.classList.add('active');
    updateTOCActive();
  }

  function closeTOC() {
    document.body.classList.remove('toc-open');
    tocBtn.classList.remove('active');
  }

  function toggleTOC() {
    if (document.body.classList.contains('toc-open')) closeTOC(); else openTOC();
  }

  tocBtn.addEventListener('click', function (e) {
    e.stopPropagation();
    toggleTOC();
  });
  document.addEventListener('keydown', function (e) {
    if ((e.metaKey || e.ctrlKey) && !e.shiftKey && e.key.toLowerCase() === 'f') {
      e.preventDefault();
      focusSearch();
    } else if (e.key === 'Escape') {
      if (document.activeElement === searchInput && searchInput.value) {
        resetSearch();
      } else if (document.activeElement === searchInput) {
        searchInput.blur();
      } else {
        closeTOC();
      }
    }
  });
  previewPane.addEventListener('scroll', updateTOCActive);

  /* ---------- 目录栏宽度拖拽 ---------- */
  var TOC_MIN = 160, TOC_MAX = 480;
  var resizing = false, resizeStartX = 0, resizeStartW = 0;

  function clampTOCWidth(w) {
    return Math.min(TOC_MAX, Math.max(TOC_MIN, w));
  }

  function applyTOCWidth(w) {
    tocPane.style.flexBasis = clampTOCWidth(w) + 'px';
  }

  tocDivider.addEventListener('pointerdown', function (e) {
    resizing = true;
    resizeStartX = e.clientX;
    resizeStartW = tocPane.getBoundingClientRect().width;
    tocDivider.classList.add('dragging');
    document.body.classList.add('resizing');
    try { tocDivider.setPointerCapture(e.pointerId); } catch (err) {}
    e.preventDefault();
  });

  tocDivider.addEventListener('pointermove', function (e) {
    if (!resizing) return;
    applyTOCWidth(resizeStartW + (e.clientX - resizeStartX));
  });

  function endResize() {
    if (!resizing) return;
    resizing = false;
    tocDivider.classList.remove('dragging');
    document.body.classList.remove('resizing');
    post({ type: 'tocWidth', value: tocPane.getBoundingClientRect().width });
  }

  tocDivider.addEventListener('pointerup', endResize);
  tocDivider.addEventListener('pointercancel', endResize);

  /* ---------- 文件内搜索 ---------- */
  var searchInput = document.getElementById('searchinput');
  var searchCount = document.getElementById('searchcount');
  var searchPrevBtn = document.getElementById('searchprev');
  var searchNextBtn = document.getElementById('searchnext');
  var searchQuery = '';
  var hits = [];            // 预览区 <mark> 元素（DOM 顺序）
  var sourceMatches = [];   // 源码 [start, end] 区间
  var hitIndex = -1;
  var searchTimer = null;

  function clearMarks() {
    preview.querySelectorAll('mark.search-hit').forEach(function (m) {
      var parent = m.parentNode;
      parent.replaceChild(document.createTextNode(m.textContent), m);
      parent.normalize();
    });
  }

  function buildHits() {
    clearMarks();
    hits = [];
    sourceMatches = [];
    searchQuery = searchInput.value;
    if (!searchQuery) { refreshSearchStatus(); return; }
    var lq = searchQuery.toLowerCase();

    // 源码匹配区间（编辑模式跳转用）
    var lt = editor.value.toLowerCase();
    var i = 0;
    while ((i = lt.indexOf(lq, i)) !== -1) {
      sourceMatches.push([i, i + searchQuery.length]);
      i += Math.max(1, searchQuery.length);
    }

    // 预览区文本节点包裹 <mark>
    var walker = document.createTreeWalker(preview, NodeFilter.SHOW_TEXT, null);
    var nodes = [];
    while (walker.nextNode()) nodes.push(walker.currentNode);
    nodes.forEach(function (node) {
      var s = node.nodeValue;
      var ls = s.toLowerCase();
      if (ls.indexOf(lq) < 0) return;
      var frag = document.createDocumentFragment();
      var last = 0, idx;
      while ((idx = ls.indexOf(lq, last)) !== -1) {
        if (idx > last) frag.appendChild(document.createTextNode(s.slice(last, idx)));
        var m = document.createElement('mark');
        m.className = 'search-hit';
        m.textContent = s.slice(idx, idx + searchQuery.length);
        frag.appendChild(m);
        hits.push(m);
        last = idx + searchQuery.length;
      }
      if (last < s.length) frag.appendChild(document.createTextNode(s.slice(last)));
      node.parentNode.replaceChild(frag, node);
    });
    refreshSearchStatus();
  }

  function activeList() {
    return document.body.dataset.mode === 'edit' ? sourceMatches : hits;
  }

  function refreshSearchStatus() {
    if (!searchQuery) { searchCount.textContent = ''; return; }
    var n = activeList().length;
    searchCount.textContent = (hitIndex >= 0 && n ? hitIndex + 1 : 0) + '/' + n;
  }

  function applyCurrent(scroll) {
    var list = activeList();
    if (document.body.dataset.mode === 'edit') {
      if (hitIndex >= 0 && hitIndex < list.length) {
        var m = list[hitIndex];
        editor.focus();
        editor.setSelectionRange(m[0], m[1]);
        if (scroll) {
          var line = editor.value.slice(0, m[0]).split('\n').length - 1;
          editor.scrollTop = Math.max(0, line * 21 - editor.clientHeight / 2);
        }
      }
    } else {
      hits.forEach(function (m, i) { m.classList.toggle('current', i === hitIndex); });
      if (scroll && hits[hitIndex]) hits[hitIndex].scrollIntoView({ block: 'center', behavior: 'smooth' });
    }
    refreshSearchStatus();
  }

  function gotoHit(dir) {
    var list = activeList();
    if (!list.length) { refreshSearchStatus(); return; }
    hitIndex = ((hitIndex + dir) % list.length + list.length) % list.length;
    applyCurrent(true);
  }

  function focusSearch() {
    searchInput.focus();
    searchInput.select();
  }

  function resetSearch() {
    searchInput.value = '';
    searchQuery = '';
    hitIndex = -1;
    hits = [];
    sourceMatches = [];
    clearMarks();
    refreshSearchStatus();
  }

  searchInput.addEventListener('input', function () {
    if (searchTimer) clearTimeout(searchTimer);
    searchTimer = setTimeout(function () {
      hitIndex = -1;
      buildHits();
      if (activeList().length) gotoHit(1);
    }, 150);
  });

  searchInput.addEventListener('keydown', function (e) {
    if (e.key === 'Enter') {
      e.preventDefault();
      gotoHit(e.shiftKey ? -1 : 1);
    }
  });

  searchPrevBtn.addEventListener('click', function () { gotoHit(-1); });
  searchNextBtn.addEventListener('click', function () { gotoHit(1); });

  /* ---------- 对外接口（Swift 调用） ---------- */
  window.app = {
    loadDocument: function (d) {
      doc = d;
      document.body.classList.remove('no-doc');
      editor.value = d.text;
      dirty = false;
      resetSearch();
      updateDocTitle();
      updateGutter();
      render();
      editor.scrollTop = 0;
      previewPane.scrollTop = 0;
      setMode('read');
      openTOC();
      post({ type: 'dirty', value: false });
      // 打开并定位：同一次调用内完成，避免滚动被加载流程覆盖
      if (d.goto && d.goto.line) {
        var g = d.goto;
        setTimeout(function () { window.app.gotoLine(g.line, g.keyword); }, 50);
      }
    },
    showEmpty: function () {
      doc = null;
      dirty = false;
      document.body.classList.add('no-doc');
      updateDocTitle();
      statusEl.textContent = '';
      closeTOC();
    },
    markSaved: function () {
      dirty = false;
      updateDocTitle();
      updateStats();
    },
    getText: function () {
      return editor.value;
    },
    setMode: setMode,
    toggleTOC: toggleTOC,
    setTOCWidth: applyTOCWidth,
    focusSearch: focusSearch,
    searchNext: function () { gotoHit(1); },
    searchPrev: function () { gotoHit(-1); },
    gotoLine: function (line, keyword) {
      setMode('read');
      resetSearch();
      var blocks = preview.children;
      var block = null;
      for (var i = 0; i < blocks.length; i++) {
        var s = parseInt(blocks[i].dataset.lineStart || '0', 10);
        var e = parseInt(blocks[i].dataset.lineEnd || '0', 10);
        if (s && line >= s && line <= e) { block = blocks[i]; break; }
      }
      var paneTop = previewPane.getBoundingClientRect().top;
      if (!block) {
        // 兜底：按行号比例滚动
        var lines = editor.value.split('\n').length;
        var max = previewPane.scrollHeight - previewPane.clientHeight;
        var ratio = lines > 1 ? (line - 1) / (lines - 1) : 0;
        previewPane.scrollTo({ top: ratio * max, behavior: 'auto' });
        return;
      }
      var blockTop = block.getBoundingClientRect().top - paneTop + previewPane.scrollTop;
      var kw = keyword || '';
      var firstMark = kw ? markKeywordIn(block, kw) : null;
      var top;
      if (firstMark) {
        var row = firstMark.closest('p,h1,h2,h3,h4,h5,h6,li,td,th,blockquote') || firstMark;
        top = row.getBoundingClientRect().top - paneTop + previewPane.scrollTop - 40;
      } else if (block.tagName === 'PRE') {
        // 代码块：按块内行偏移定位
        var bs = parseInt(block.dataset.lineStart || '1', 10);
        top = blockTop + Math.max(0, line - bs - 1) * 21 - 40;
        block.classList.add('goto-flash');
        setTimeout(function () { block.classList.remove('goto-flash'); }, 1400);
      } else {
        top = blockTop - 40;
        block.classList.add('goto-flash');
        setTimeout(function () { block.classList.remove('goto-flash'); }, 1400);
      }
      previewPane.scrollTo({ top: Math.max(0, top), behavior: 'auto' });
    },
    setSidebarCollapsed: function (collapsed) {
      document.body.classList.toggle('sidebar-collapsed', !!collapsed);
    }
  };

  document.body.classList.add('no-doc');
  setMode('read');
  post({ type: 'ready' });
})();