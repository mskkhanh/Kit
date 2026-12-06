import WebKit

enum ArticleMarkdownScript {
    static func isWebPage(_ url: URL?) -> Bool {
        guard let url, let scheme = url.scheme?.lowercased(), url.host() != nil else { return false }
        return scheme == "http" || scheme == "https"
    }

    @MainActor
    static func extract(in webView: WKWebView) async -> NoteArticle? {
        try? await extractReportingErrors(in: webView)
    }

    @MainActor
    static func extractReportingErrors(in webView: WKWebView) async throws -> NoteArticle? {
        let result = try await webView.evaluateJavaScript(script, in: nil, contentWorld: .defaultClient)
        guard let value = result as? [String: Any],
              let title = value["title"] as? String,
              let markdown = value["markdown"] as? String else { return nil }
        return NoteArticle(title: title, markdown: markdown, byline: value["byline"] as? String)
    }

    private static let script = #"""
    (function () {
      const doc = document.cloneNode(true);
      const discard = [
        'script', 'style', 'noscript', 'nav', 'footer', 'aside', 'form', 'button',
        'input', 'select', 'textarea', 'svg', 'iframe', 'img', 'picture',
        '[hidden]', '[aria-hidden="true"]', '[role="navigation"]',
        '[role="complementary"]', '[role="contentinfo"]', '.sidebar', '#sidebar',
        '.ad', '.ads', '.advertisement', '.social-share', '.share-buttons', '.sharing',
        '.related', '.related-posts', '.related-articles', '#related', '.comment',
        '.comments', '#comments', '.disqus', '.newsletter'
      ].join(',');
      if (!doc.body || doc.body.matches(discard)) return null;

      const compact = text => text.replace(/\s+/g, ' ').trim();
      const textOf = node => node ? compact(node.textContent) : '';
      const author = '[rel="author"], .byline, .author, [itemprop="author"]';
      // Article headers can hold their title and byline even when the header
      // itself should be left out of the saved body.
      const header = 'header, [role="banner"]';
      const metadata = selector => Array.from(doc.body.querySelectorAll(selector))
        .filter(element => !element.closest(discard))
        .map(element => ({ node: element.closest(header)?.parentElement || element, text: textOf(element) }))
        .filter(entry => entry.text);
      const headings = metadata('h1');
      const authors = metadata(author);
      doc.body.querySelectorAll(discard + ', ' + header).forEach(element => element.remove());

      \#(ReaderScript.articleCandidate)
      const host = location.hostname;
      const facebook = host === 'facebook.com' || host.endsWith('.facebook.com');
      const postPath = /^(?:\/[^/]+\/posts\/|\/permalink\.php(?:\/|$)|\/photo(?:s|\.php|\/|$))/.test(location.pathname);
      const post = facebook && postPath ? doc.querySelector('[role="main"] [role="article"]') : null;
      const message = post?.querySelector('[data-ad-preview="message"], [data-ad-comet-preview="message"]');
      const candidate = message || findArticle(doc, textOf, 199, true);
      // A Facebook post is saved whatever its length; elsewhere short text is not an article.
      if (textOf(candidate).length < (message ? 1 : 200)) return null;

      const blockTags = new Set(('address article blockquote dd div dl dt figcaption figure h1 h2 h3 h4 h5 h6 ' +
        'li main ol p pre section table tbody td th thead tr ul').split(' '));
      const blockList = tag => tag === 'ul' || tag === 'ol';
      const escapeText = text => text.replace(/[\\\x60*_[\]<>]/g, '\\$&');
      const children = node => Array.from(node.childNodes);

      function backticks(text, minimum) {
        let length = minimum;
        for (const run of text.matchAll(/\x60+/g)) length = Math.max(length, run[0].length + 1);
        return String.fromCharCode(96).repeat(length);
      }

      function renderInline(node) {
        if (node.nodeType === Node.TEXT_NODE) return escapeText(node.nodeValue.replace(/\s+/g, ' '));
        if (node.nodeType !== Node.ELEMENT_NODE) return '';
        const tag = node.localName;
        if (tag === 'br') return '\n';
        if (tag === 'code') {
          const code = textOf(node);
          if (!code) return '';
          const fence = backticks(code, 1);
          const pad = /^\x60|\x60$/.test(code) ? ' ' : '';
          return fence + pad + code + pad + fence;
        }
        const content = children(node).map(renderInline).join('');
        const text = content.trim();
        if (!text) return content;
        if (tag === 'strong' || tag === 'b') return content.replace(text, () => '**' + text + '**');
        if (tag === 'em' || tag === 'i') return content.replace(text, () => '*' + text + '*');
        if (tag === 'a' && node.hasAttribute('href')) {
          try {
            const link = new URL(node.getAttribute('href'), document.baseURI);
            if (!/^(?:javascript|data|vbscript):$/.test(link.protocol)) {
              return content.replace(text, () => '[' + text + '](' + link.href.replace(/[()]/g, '\\$&') + ')');
            }
          } catch {
            // Keep the text of links whose destination cannot be resolved.
          }
        }
        return content;
      }

      function renderFlow(parent, inListItem = false) {
        let result = '';
        let inline = '';
        function append(block, separator = '\n\n') {
          if (block) result += (result ? separator : '') + block;
        }
        function flush() {
          append(inline.replace(/ +/g, ' ').split('\n').map(line => line.trim()).join('\n')
            .trim().replace(/\n{3,}/g, '\n\n'));
          inline = '';
        }
        for (const node of children(parent)) {
          const tag = node.localName;
          if (blockTags.has(tag)) {
            flush();
            append(renderBlock(node), inListItem && blockList(tag) ? '\n' : '\n\n');
          } else {
            inline += renderInline(node);
          }
        }
        flush();
        return result;
      }

      function renderList(list) {
        const ordered = list.localName === 'ol';
        const items = Array.from(list.children).filter(node => node.localName === 'li');
        return items.map((item, index) => {
          const marker = ordered ? String(list.start + index) + '.' : '-';
          const [first, ...rest] = renderFlow(item, true).split('\n');
          return [first ? marker + ' ' + first : marker,
            ...rest.map(line => line ? '  ' + line : '')].join('\n');
        }).join('\n');
      }

      function renderBlock(node) {
        const tag = node.localName;
        if (blockList(tag)) return renderList(node);
        if (tag === 'pre') {
          const code = node.textContent.replace(/\r\n?/g, '\n').replace(/\n$/, '');
          if (!code.trim()) return '';
          const fence = backticks(code, 3);
          return fence + '\n' + code + '\n' + fence;
        }
        const body = renderFlow(node);
        if (!body) return '';
        if (/^h[1-6]$/.test(tag)) return '#'.repeat(Number(tag[1])) + ' ' + body.replace(/\n+/g, ' ');
        if (tag === 'blockquote') {
          return body.split('\n').map(line => line ? '> ' + line : '>').join('\n');
        }
        return body;
      }

      const markdown = blockTags.has(candidate.localName) ? renderBlock(candidate) : renderFlow(candidate);
      if (!markdown) return null;
      const bestMetadata = entries => entries.find(entry => candidate.contains(entry.node))?.text || entries[0]?.text;
      const title = bestMetadata(headings) || compact(document.title) || host;
      const byline = bestMetadata(authors);
      return byline ? { title, markdown, byline } : { title, markdown };
    })();
    """#
}
