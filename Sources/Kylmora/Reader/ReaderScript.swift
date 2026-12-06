import Foundation

/// Provides the Safari-grade article extraction, formatting, and interactive
/// Reader view JavaScript injected into web pages.
public enum ReaderScript {
    static let canvasCSS = """
    html, body { background: #000 !important; color-scheme: dark !important; }
    """

    // Both Reader entry points replace the contents of the root, so its old
    // inline backgrounds and filters would otherwise still apply.
    static let applyCanvas = """
    (function(root) {
      root.removeAttribute('style');
      root.style.setProperty('background', '#000', 'important');
      root.style.setProperty('color-scheme', 'dark', 'important');
      root.style.setProperty('filter', 'none', 'important');
      root.setAttribute('data-kylmora-reader', '');
    })(document.documentElement);
    """

    static let replaceDocument = """
    function replaceReaderDocument(markup) {
      const theme = document.getElementById('\(SmartDarkMode.styleElementID)');
      document.documentElement.innerHTML = markup;
      if (theme) document.head.appendChild(theme);
    }
    """

    static let articleCandidate = """
    function findArticle(doc, textOf, minimumLength, includeRoleArticle = false) {
      const selectors = [
        'article',
        '[itemprop="articleBody"]',
        '[itemprop="reviewBody"]',
        '.article-body',
        '.article__body',
        '.article-content',
        '.post-content',
        '.entry-content',
        '.story-body',
        '.story-content',
        'main',
        '[role="main"]',
        '#content',
        '.content'
      ];
      if (includeRoleArticle) selectors.splice(1, 0, '[role="article"]');
      for (const selector of selectors) {
        const element = doc.querySelector(selector);
        if (element && textOf(element).length > minimumLength) return element;
      }

      // Score each parent by the length of its substantial paragraphs.
      const paragraphs = Array.from(doc.querySelectorAll('p'));
      const lengths = paragraphs.map(p => textOf(p).length);
      const scores = new Map();
      let total = 0;
      paragraphs.forEach((p, index) => {
        const length = lengths[index];
        if (length < 30) return;
        total += length;
        if (p.parentElement) {
          scores.set(p.parentElement, (scores.get(p.parentElement) || 0) + length);
        }
      });

      let candidate = null;
      let bestScore = 0;
      for (const [element, score] of scores) {
        if (score > bestScore) {
          candidate = element;
          bestScore = score;
        }
      }
      if (!candidate) return null;

      // Include the ancestor while it still holds most paragraph text.
      while (candidate.parentElement && candidate.parentElement !== doc.body) {
        const parent = candidate.parentElement;
        const length = paragraphs.reduce((sum, p, index) => sum + (parent.contains(p) ? lengths[index] : 0), 0);
        if (length < total * 0.7) break;
        candidate = parent;
      }
      return candidate;
    }
    """

    /// Generates the extraction and interactive reader toggle script.
    public static func toggleScript(force: Bool = true) -> String {
        return """
        (function() {
          var root = document.documentElement;
          \(replaceDocument)
          function exitReader() {
            var original = window.__kylmoraOriginalContent;
            replaceReaderDocument(original.html);
            if (original.style === null) root.removeAttribute('style');
            else root.setAttribute('style', original.style);
            root.removeAttribute('data-kylmora-reader');
            delete window.__kylmoraOriginalContent;
            window.__kylmoraReaderActive = false;
            if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.kylmoraReader) {
              window.webkit.messageHandlers.kylmoraReader.postMessage({ action: 'stateChanged', active: false });
            }
          }
          if (window.__kylmoraReaderActive && window.__kylmoraOriginalContent) {
            exitReader();
            return;
          }

          var force = \(force ? "true" : "false");
          var textOf = function(el) { return (el.innerText || el.textContent || "").trim(); };

          \(articleCandidate)
          var candidate = findArticle(document, textOf, 300) || document.body;

          var candidateText = textOf(candidate);
          if (!force && candidateText.length < 500) {
            return;
          }

          // Save original content for clean restoration
          var theme = document.getElementById('\(SmartDarkMode.styleElementID)');
          theme?.remove();
          window.__kylmoraOriginalContent = { html: root.innerHTML, style: root.getAttribute('style') };
          if (theme) document.head.appendChild(theme);

          // Clone candidate node and strip extraneous elements
          var clone = candidate.cloneNode(true);
          var discardSelectors = [
            'script', 'style', 'nav', 'aside', 'footer', 'header', 'iframe',
            'form', 'button', 'input', 'select', 'textarea', 'noscript', 'svg',
            '[role="navigation"]', '[role="banner"]', '[role="complementary"]',
            '[aria-hidden="true"]', '.ad', '.ads', '.advertisement', '.social-share',
            '.share-buttons', '.comments', '#comments', '.disqus', '.newsletter'
          ];
          clone.querySelectorAll(discardSelectors.join(',')).forEach(function(n) { n.remove(); });

          // Retain clean content attributes
          clone.querySelectorAll('*').forEach(function(n) {
            Array.prototype.slice.call(n.attributes).forEach(function(a) {
              if (!/^(href|src|alt|title|colspan|rowspan|target)$/i.test(a.name)) {
                n.removeAttribute(a.name);
              }
            });
          });

          // Meta extraction
          var heading = document.querySelector('h1') || candidate.querySelector('h1');
          var title = (heading && textOf(heading)) || document.title || 'Untitled Article';
          var byline = document.querySelector('[rel="author"], .byline, .author, [itemprop="author"]');
          var bylineText = byline ? textOf(byline) : '';

          var esc = function(s) {
            return (s || '').replace(/[&<>]/g, function(c) {
              return { '&': '&amp;', '<': '&lt;', '>': '&gt;' }[c];
            });
          };

          // Estimate reading time (approx 200 wpm)
          var wordCount = candidateText.split(/\\s+/).filter(Boolean).length;
          var readMinutes = Math.max(1, Math.ceil(wordCount / 200));

          // Text preview for the reading list.
          var fullText = title + '. ' + (bylineText ? 'By ' + bylineText + '. ' : '') + candidateText;

          var articleHTML = clone.innerHTML;

          var readerHTML = `
            <!DOCTYPE html>
            <html>
            <head>
              <meta charset="utf-8">
              <meta name="viewport" content="width=device-width, initial-scale=1">
              <title>${esc(title)}</title>
              <style>
                \(canvasCSS)
                :root {
                  --text: #e5e5e7;
                  --text-muted: #a1a1aa;
                  --border: #27272a;
                  --accent: #93c5fd;
                  --code-bg: #18181b;
                  --font-family: Charter, Georgia, Cambria, serif;
                  --font-size: 19px;
                  --line-height: 1.7;
                }
                body[data-kylmora-reader-font="sans"] {
                  --font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, Helvetica, Arial, sans-serif;
                }
                body[data-kylmora-reader-font="mono"] {
                  --font-family: ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace;
                  --font-size: 17px;
                }

                * { box-sizing: border-box; }
                body {
                  margin: 0;
                  padding: 0;
                  color: var(--text);
                  font-family: var(--font-family);
                  font-size: var(--font-size);
                  line-height: var(--line-height);
                  -webkit-font-smoothing: antialiased;
                }

                /* Floating Reader HUD */
                .kylmora-hud {
                  position: fixed;
                  top: 16px;
                  right: 20px;
                  display: flex;
                  align-items: center;
                  gap: 6px;
                  background: #000;
                  border: 1px solid var(--border);
                  border-radius: 20px;
                  padding: 4px 10px;
                  box-shadow: 0 4px 12px rgba(0,0,0,0.08);
                  z-index: 10000;
                  user-select: none;
                }
                .kylmora-btn {
                  background: none;
                  border: none;
                  cursor: pointer;
                  padding: 4px 8px;
                  border-radius: 12px;
                  font-size: 13px;
                  font-weight: 500;
                  color: var(--text-muted);
                  display: flex;
                  align-items: center;
                  gap: 4px;
                  transition: background 0.1s, color 0.1s;
                }
                .kylmora-btn:hover {
                  color: var(--text);
                  background: var(--code-bg);
                }
                .kylmora-btn.active {
                  color: var(--accent);
                  font-weight: 600;
                }

                .kylmora-article {
                  max-width: 700px;
                  margin: 0 auto;
                  padding: 64px 24px 120px;
                }

                h1 {
                  font-size: 2em;
                  line-height: 1.25;
                  margin: 0 0 16px;
                  letter-spacing: -0.02em;
                }
                h2 { font-size: 1.5em; margin: 36px 0 14px; line-height: 1.3; }
                h3 { font-size: 1.25em; margin: 28px 0 12px; line-height: 1.4; }

                .kylmora-meta {
                  display: flex;
                  flex-wrap: wrap;
                  align-items: center;
                  gap: 12px;
                  color: var(--text-muted);
                  font-size: 0.88em;
                  margin-bottom: 40px;
                  padding-bottom: 20px;
                  border-bottom: 1px solid var(--border);
                }

                p { margin: 0 0 24px; }
                a { color: var(--accent); text-decoration: underline; text-underline-offset: 3px; }
                img, video, figure { max-width: 100%; height: auto; border-radius: 6px; margin: 28px 0; }
                figcaption { font-size: 0.85em; color: var(--text-muted); text-align: center; margin-top: 6px; }
                blockquote {
                  margin: 28px 0;
                  padding: 8px 0 8px 20px;
                  border-left: 3px solid var(--accent);
                  color: var(--text-muted);
                  font-style: italic;
                }
                pre {
                  background: var(--code-bg);
                  padding: 16px;
                  border-radius: 8px;
                  overflow-x: auto;
                  font-family: ui-monospace, Menlo, monospace;
                  font-size: 0.88em;
                  line-height: 1.5;
                  margin: 24px 0;
                }
                code {
                  font-family: ui-monospace, Menlo, monospace;
                  background: var(--code-bg);
                  padding: 2px 5px;
                  border-radius: 4px;
                  font-size: 0.9em;
                }
                pre code { background: none; padding: 0; }
                ul, ol { margin: 0 0 24px; padding-left: 28px; }
                li { margin-bottom: 8px; }
                table {
                  width: 100%;
                  border-collapse: collapse;
                  margin: 28px 0;
                  font-size: 0.9em;
                }
                th, td {
                  border: 1px solid var(--border);
                  padding: 10px 14px;
                  text-align: left;
                }
                th { background: var(--code-bg); }
              </style>
            </head>
            <body>
              <aside class="kylmora-hud">
                <button class="kylmora-btn" id="btn-font-toggle" title="Toggle Font">Aa</button>
                <button class="kylmora-btn" id="btn-size-down" title="Smaller Font">A-</button>
                <button class="kylmora-btn" id="btn-size-up" title="Larger Font">A+</button>
                <button class="kylmora-btn" id="btn-close" title="Exit Reader">✕</button>
              </aside>

              <main class="kylmora-article">
                <h1>${esc(title)}</h1>
                <div class="kylmora-meta">
                  ${bylineText ? `<span>By ${esc(bylineText)}</span>` : ''}
                  <span>📖 ${readMinutes} min read</span>
                </div>
                <div class="kylmora-body">${articleHTML}</div>
              </main>

            </body>
            </html>
          `;

          replaceReaderDocument(readerHTML);
          \(applyCanvas)
          window.__kylmoraReaderActive = true;

          var hud = document.querySelector('.kylmora-hud');
          var fonts = ['serif', 'sans', 'mono'];
          var currentFontIdx = 0;
          hud.querySelector('#btn-font-toggle').onclick = function() {
            currentFontIdx = (currentFontIdx + 1) % fonts.length;
            document.body.dataset.kylmoraReaderFont = fonts[currentFontIdx];
          };
          function changeFontSize(delta) {
            var pixels = parseFloat(getComputedStyle(document.body).fontSize);
            var size = Math.max(14, Math.min(28, pixels + delta));
            document.body.style.setProperty('--font-size', size + 'px');
          }
          hud.querySelector('#btn-size-up').onclick = function() { changeFontSize(2); };
          hud.querySelector('#btn-size-down').onclick = function() { changeFontSize(-2); };
          hud.querySelector('#btn-close').onclick = exitReader;

          // Notify Kylmora of active state and article payload for reading list caching
          if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.kylmoraReader) {
            window.webkit.messageHandlers.kylmoraReader.postMessage({
              action: 'stateChanged',
              active: true,
              title: title,
              byline: bylineText,
              readMinutes: readMinutes,
              plainText: fullText.slice(0, 5000),
              html: readerHTML
            });
          }
        })();
        """
    }
}
