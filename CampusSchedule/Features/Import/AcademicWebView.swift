import Foundation
import WebKit

/// 从 WebView 读取 HTML 的辅助。使用 `evaluateJavaScript` 只读取，不修改页面。
///
/// 标记为 `@MainActor`：`WKWebView` 只能在主线程访问，返回值也不该跨隔离域传递。
@MainActor
enum WebContentCollector {
    /// 只读取已显示的同源子页面。页面副本标明计算样式隐藏的区域，保留登录和来源校验所需的结构。
    static func collect(from webView: WKWebView) async throws -> String {
        let html: String = try await withCheckedThrowingContinuation { continuation in
            webView.evaluateJavaScript("""
                (function () {
                  var queue = [document], seen = [], pages = [], size = 0;
                  while (queue.length && seen.length < 32) {
                    var doc = queue.shift();
                    if (!doc || !doc.documentElement || seen.indexOf(doc) >= 0) continue;
                    seen.push(doc);
                    var root = doc.documentElement;
                    size += root.outerHTML.length;
                    if (size > 4 * 1024 * 1024) throw new Error('页面内容过大，请切到单独的课表页后重试。');
                    // 在无浏览上下文的文档中复制，避免修改当前页面或加载副本里的资源。
                    var copy = doc.implementation.createHTMLDocument('').importNode(root, true);
                    var nodes = [root].concat(Array.from(root.querySelectorAll('*')));
                    var copies = [copy].concat(Array.from(copy.querySelectorAll('*')));
                    var hidden = new WeakSet();
                    for (var i = 0; i < nodes.length; i++) {
                      var node = nodes[i], target = copies[i], name = node.localName;
                      var frame = name === 'iframe' || name === 'frame';
                      if (name === 'input') target.removeAttribute('value');
                      if (name === 'textarea' || name === 'style') target.textContent = '';
                      if (name === 'template' && target.content) target.content.textContent = '';
                      if (frame) {
                        target.removeAttribute('srcdoc');
                        // 页面样式可以覆盖宽高属性，此处只采用下面判断的实时尺寸。
                        target.removeAttribute('width');
                        target.removeAttribute('height');
                      }
                      var ancestorHidden = hidden.has(node.parentElement);
                      var hide = ancestorHidden || node.hasAttribute('hidden') ||
                        ((name === 'details' || name === 'dialog') && !node.hasAttribute('open')) ||
                        (node.getAttribute('aria-hidden') || '').trim().toLowerCase() === 'true';
                      // head 和脚本的默认 display:none 不表示这份数据属于隐藏面板。
                      if (!hide && !['head','script','style','link','meta','title'].includes(name)) {
                        var style = doc.defaultView.getComputedStyle(node);
                        hide = style.display === 'none' || style.visibility === 'hidden' ||
                          style.visibility === 'collapse' || style.contentVisibility === 'hidden' ||
                          style.opacity === '0' || (frame && (!node.clientWidth || !node.clientHeight));
                      }
                      if (hide) {
                        hidden.add(node);
                        if (!ancestorHidden) target.setAttribute('hidden', '');
                        if (frame) target.setAttribute('data-frame-skipped', '');
                        // 仅保留隐藏节点的结构，以便识别登录页、占位列及多个数据来源。
                        for (var child = target.firstChild; child; child = child.nextSibling) {
                          if (child.nodeType === 3) child.data = '';
                        }
                        continue;
                      }
                      if (!frame || queue.length + seen.length >= 32) continue;
                      try { if (node.contentDocument) queue.push(node.contentDocument); }
                      catch (_) { /* 跨域 frame 由浏览器保护，不读取。 */ }
                    }
                    pages.push(copy.outerHTML);
                  }
                  return pages.join('\\n');
                })()
                """) { result, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let text = result as? String, !text.isEmpty {
                    continuation.resume(returning: text)
                } else {
                    continuation.resume(throwing: CollectError.emptyDocument)
                }
            }
        }
        return html
    }

    /// 教务系统通用的桌面版 UA：移动版页面常把课表裁成单日视图。
    static let desktopUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    enum CollectError: LocalizedError {
        case emptyDocument

        var errorDescription: String? {
            switch self {
            case .emptyDocument: "页面内容为空，请等待加载完成或重新登录。"
            }
        }
    }
}
