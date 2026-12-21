import WebKit

enum ArticleMarkdownScript {
    static func isWebPage(_ url: URL?) -> Bool {
        guard let url, let scheme = url.scheme?.lowercased(), url.host() != nil else { return false }
        return scheme == "http" || scheme == "https"
    }

    @MainActor
    static func extract(in webView: WKWebView) async -> NoteArticle? {
        guard let article = try? await read(in: webView, titleOnly: false),
              !article.markdown.isEmpty else { return nil }
        return article
    }

    @MainActor
    static func title(in webView: WKWebView) async throws -> String? {
        try await read(in: webView, titleOnly: true)?.title
    }

    @MainActor
    private static func read(in webView: WKWebView, titleOnly: Bool) async throws -> NoteArticle? {
        let result = try await webView.evaluateJavaScript("\(script)(\(titleOnly))", in: nil, contentWorld: .defaultClient)
        guard let value = result as? [String: Any],
              let title = value["title"] as? String,
              let markdown = value["markdown"] as? String else { return nil }
        return NoteArticle(title: title, markdown: markdown, byline: value["byline"] as? String)
    }

    private static let script = #"""
    (function (titleOnly) {
      // Reader Mode first: the same choice of article the Reader view makes,
      // read from the live page where innerText ignores what is not shown.
      // When Reader is already on, its own article body is the source. The
      // node is found again in the copy by its path, so the page is not touched.
      const liveText = element => (element.innerText || element.textContent || '').trim();
      const readerBody = window.__kylmoraReaderActive ? document.querySelector('.kylmora-body') : null;
      const readerSource = readerBody || findArticle(document, liveText, 300) || document.body;
      const readerPath = [];
      for (let node = readerSource; node && node.parentNode && node !== document.documentElement; node = node.parentNode) {
        readerPath.unshift(Array.prototype.indexOf.call(node.parentNode.childNodes, node));
      }
      const liveImages = Array.from(document.images);
      const doc = document.cloneNode(true);
      const originalImage = new Map(Array.from(doc.images, (image, index) => [image, liveImages[index]]));
      let readerNode = readerSource ? doc.documentElement : null;
      for (const index of readerPath) readerNode = readerNode?.childNodes[index] || null;
      const discard = [
        'script', 'style', 'noscript', 'nav', 'footer', 'aside', 'form', 'button',
        'input', 'select', 'textarea', 'svg', 'iframe',
        '[hidden]', '[aria-hidden="true"]', '[role="navigation"]',
        '[role="complementary"]', '[role="contentinfo"]', '[role="group"]', '[role="button"]', '.sidebar', '#sidebar',
        '.ad', '.ads', '.advertisement', '.social-share', '.share-buttons', '.sharing',
        '.related', '.related-posts', '.related-articles', '#related', '.comment',
        '.comments', '#comments', '.disqus', '.newsletter'
      ].join(',');
      if (!doc.body || doc.body.matches(discard)) return null;

      const compact = text => text.replace(/\s+/g, ' ').trim();
      const textOf = node => node ? compact(node.textContent) : '';
      const host = location.hostname;
      const onX = /^(?:(?:www|mobile)\.)?(?:x|twitter)\.com$/.test(host);
      const status = onX && /^\/([^/]+)\/status\/\d+\/?$/.exec(location.pathname);
      const x = {
        post: ':is([role="main"], [data-testid="primaryColumn"], main) article[data-testid="tweet"]',
        article: ':is([role="main"], [data-testid="primaryColumn"], main) article',
        title: '[data-testid="twitter-article-title"]',
        body: ['[data-testid="twitterArticleRichTextView"]', '[data-testid="longformRichTextComponent"]'],
        text: '[data-testid="tweetText"]',
        author: '[data-testid="User-Name"]'
      };

      doc.body.querySelectorAll(discard).forEach(element => element.remove());
      const focusedPost = status ? doc.querySelector(x.post) || doc.querySelector(x.article) : null;
      const xAuthor = focusedPost?.querySelector(x.author);
      const authorName = textOf(xAuthor?.querySelector('a')) || textOf(xAuthor).split(/\s*@/)[0]
        || (status ? status[1] : '');
      const author = '[rel~="author"], [rel~="publisher"], [itemprop="author"], [itemprop="publisher"], .author, .byline, .channel';
      const authorNodes = Array.from(doc.body.querySelectorAll(author));
      const authors = authorNodes.map(element => ({ parent: element.parentElement, text: textOf(element) }));
      authorNodes.forEach(element => element.remove());
      if (onX) doc.body.querySelectorAll(x.author).forEach(element => element.remove());

      doc.body.querySelectorAll('time').forEach(element => (element.closest('a') || element).remove());
      doc.body.querySelectorAll('a[href]').forEach(link => {
        let url;
        try { url = new URL(link.getAttribute('href'), document.baseURI); } catch { return; }
        const action = /\/(?:analytics|quotes|likes|retweets|reposts)\/?$/i.test(url.pathname);
        const profile = status && /(?:^|\.)(?:x|twitter)\.com$/.test(url.hostname)
          && url.pathname.replace(/\/$/, '').toLowerCase() === '/' + status[1].toLowerCase();
        if (action || profile) link.remove();
      });
      const clutter = /^(?:pinned(?: post)?|click to subscribe\b.*|view quotes|show more|translate post|follow|subscribe|[\d,.]+\s*[kmb]?\s+(?:views?|likes?|reposts?|replies|shares?|bookmarks?))$/i;
      doc.body.querySelectorAll('a, div, p, span').forEach(element => {
        if (clutter.test(textOf(element))) element.remove();
      });

      \#(ReaderScript.articleCandidate)
      const facebook = host === 'facebook.com' || host.endsWith('.facebook.com');
      const postPath = /^(?:\/[^/]+\/posts\/|\/permalink\.php(?:\/|$)|\/photo(?:s|\.php|\/|$))/.test(location.pathname);
      const post = facebook && postPath ? doc.querySelector('[role="main"] [role="article"]') : null;
      const message = post?.querySelector('[data-ad-preview="message"], [data-ad-comet-preview="message"]');
      const xTitle = focusedPost?.querySelector(x.title);
      const xArticle = x.body.map(selector => focusedPost?.querySelector(selector)).find(element => textOf(element));
      const readerArticle = readerNode && readerNode.nodeType === Node.ELEMENT_NODE && doc.contains(readerNode)
        && textOf(readerNode).length >= 200 ? readerNode : null;
      const candidate = focusedPost || message || readerArticle
        || findArticle(doc, textOf, 199, true) || findArticle(doc, textOf, 0, true);

      const meta = selector => compact(doc.querySelector(selector)?.getAttribute('content') || '');
      const siteNames = [meta('meta[property="og:site_name"]'), meta('meta[name="application-name"]'),
        host, host.replace(/^(?:www|mobile|m)\./, '').split('.')[0]];
      if (onX) siteNames.push('X', 'Twitter');
      const isSiteName = title => siteNames.some(name => name.toLowerCase() === title.toLowerCase());
      const usableTitle = title => title && !isSiteName(title)
        && !/^(?:conversation|articles?|home|posts?|thread|explore|for you)$/i.test(title);
      const unwrapXTitle = title => title.match(/\bon X:\s*["“](.+)["”](?:\s*\/\s*X)?$/i)?.[1] || title;
      function cleanDocumentTitle(title) {
        const unwrapped = unwrapXTitle(title);
        return unwrapped !== title ? unwrapped : title.replace(/\s+(?:\|\s+.+|-\s+.+|\/\s+X)$/i, '');
      }
      function shorten(title) {
        const characters = Array.from(title);
        if (characters.length <= 90) return title;
        const prefix = characters.slice(0, 89).join('');
        const boundary = characters[89] === ' ' ? prefix.length : prefix.lastIndexOf(' ');
        return (boundary > 0 ? prefix.slice(0, boundary) : prefix).trimEnd() + '…';
      }

      const headings = ['h1', 'h2'].flatMap(tag => Array.from(candidate?.querySelectorAll(tag) || []));
      const heading = headings.find(element => usableTitle(textOf(element)));
      const tweetText = focusedPost?.querySelector(x.text);
      const isXPost = focusedPost && !xTitle && !xArticle && (tweetText || !heading);
      const xPost = isXPost ? tweetText : null;
      const postText = xPost?.cloneNode(true);
      postText?.querySelectorAll('br').forEach(element => element.replaceWith(' '));
      const sentence = textOf(postText);
      const postTitle = sentence.match(/^.+?[.!?。！？]+(?:["”’')\]]+)?(?=\s|$)/u)?.[0] || sentence;
      const documentTitle = cleanDocumentTitle(compact(document.title));
      const rawTitle = [textOf(xTitle), postTitle, isXPost && authorName ? authorName + ' on X' : '',
        textOf(heading), unwrapXTitle(meta('meta[property="og:title"], meta[name="og:title"]')),
        unwrapXTitle(meta('meta[name="twitter:title"], meta[property="twitter:title"]')),
        documentTitle].find(usableTitle) || host;
      const title = shorten(rawTitle);
      if (titleOnly || !candidate || (isXPost && !xPost)) return { title, markdown: '' };
      const byline = authors.find(entry => candidate.contains(entry.parent))?.text || authors[0]?.text;
      xTitle?.remove();
      doc.body.querySelectorAll('header, [role="banner"]').forEach(element => element.remove());

      let body = xArticle || xPost || candidate;
      if (focusedPost && !xArticle && !xPost) {
        let length = 0;
        for (const block of focusedPost.querySelectorAll('section, div, p')) {
          const size = textOf(block).length;
          if (size > length) {
            body = block;
            length = size;
          }
        }
      }
      if (textOf(body).length < (focusedPost || message ? 1 : 200)) return { title, markdown: '' };

      const blockTags = new Set(('address article blockquote dd div dl dt figcaption figure h1 h2 h3 h4 h5 h6 ' +
        'li main ol p pre section table tbody td th thead tr ul').split(' '));
      const blockList = tag => tag === 'ul' || tag === 'ol';
      const escapeText = text => text.replace(/[\\\x60*_[\]<>]/g, '\\$&');
      const children = node => Array.from(node.childNodes);
      const seenImages = new Set();

      function imageURL(value) {
        if (!value?.trim()) return null;
        try {
          const url = new URL(value, document.baseURI);
          if (url.protocol === 'data:') {
            return /^data:image\//i.test(url.href) && url.href.length >= 256 ? url : null;
          }
          if (!/^https?:$/.test(url.protocol) || url.username || url.password) return null;
          const path = url.pathname.toLowerCase();
          if (/\.svg$/.test(path) && url.hash) return null;
          if (/(?:^|[\/_.-])(?:icons?|favicons?|avatars?|logos?|emoji|emojis|tracking|tracker|pixels?|spacer|sprite|placeholder)(?:[\/_.-]|$)/.test(path)) return null;
          url.hash = '';
          return url;
        } catch {
          return null;
        }
      }

      function bestSrcset(value) {
        // Read the URL up to whitespace so commas in URLs (including data URIs)
        // don't split a candidate. Descriptor-free entries may end in a comma.
        const candidates = [];
        let rest = (value || '').replace(/^[\s,]+/, '');
        while (rest) {
          const match = /^(\S+)/.exec(rest);
          rest = rest.slice(match[0].length);
          const trailingComma = match[1].endsWith(',');
          const url = imageURL(match[1].replace(/,+$/, ''));
          const descriptor = trailingComma ? '' : rest.split(',', 1)[0].trim();
          if (!trailingComma) rest = rest.slice(rest.indexOf(',') === -1 ? rest.length : rest.indexOf(',') + 1);
          rest = rest.replace(/^[\s,]+/, '');
          if (url) {
            const size = descriptor.match(/^(\d+)w$/)?.[1];
            const density = descriptor.match(/^(\d*\.?\d+)x$/)?.[1];
            if (!descriptor || size || density) candidates.push({ url, size: Number(size || density || 1) });
          }
        }
        candidates.sort((a, b) => b.size - a.size);
        return (candidates.find(candidate => candidate.size <= 2000) || candidates[0])?.url;
      }

      function renderImage(image) {
        const small = value => Number(value) > 0 && Number(value) < 100;
        const live = originalImage.get(image);
        const decoration = /(?:^|[\s_-])(?:icons?|favicons?|avatars?|logos?|emoji|emojis|tracking|pixels?|spacer|sprite)(?:$|[\s_-])/i;
        const picture = image.parentElement?.localName === 'picture' ? image.parentElement : null;
        if (decoration.test([image.className, image.id, picture?.className, picture?.id].join(' '))) return '';
        if (/^(?:presentation|none)$/.test(image.getAttribute('role') || '')) return '';
        if (['width', 'height'].some(name => small(parseFloat(image.getAttribute(name))) ||
          (image.style[name].endsWith('px') && small(parseFloat(image.style[name]))))) return '';
        const responsive = element => ['data-srcset', 'data-lazy-srcset', 'data-original-srcset', 'srcset']
          .map(name => bestSrcset(element.getAttribute(name))).find(Boolean);
        const pictureURL = Array.from(picture?.children || []).filter(element => element.localName === 'source'
          && (!element.media || window.matchMedia(element.media).matches)).map(responsive).find(Boolean);
        const responsiveURL = responsive(image);
        const lazy = ['data-src', 'data-original', 'data-lazy-src', 'data-original-src', 'data-url', 'data-lazy']
          .map(name => imageURL(image.getAttribute(name))).find(Boolean);
        const current = imageURL(live?.currentSrc);
        const preferred = pictureURL || responsiveURL || lazy;
        const url = preferred || current || imageURL(image.getAttribute('src'));
        if (!url || seenImages.has(url.href)) return '';
        // Lazy images can still have a tiny placeholder loaded in the live DOM.
        if ((!preferred || current?.href === url.href)
            && (small(live?.naturalWidth) || small(live?.naturalHeight))) return '';
        seenImages.add(url.href);
        const alt = escapeText(compact(image.getAttribute('alt') || '').replace(/[\[\]]/g, ''))
          .replace(/&/g, '&amp;');
        const destination = url.href.replace(/[\s<>\\]/g, encodeURIComponent).replace(/&/g, '&amp;');
        return '![' + alt + '](<' + destination + '>)';
      }

      function backticks(text, minimum) {
        let length = minimum;
        for (const run of text.matchAll(/\x60+/g)) length = Math.max(length, run[0].length + 1);
        return String.fromCharCode(96).repeat(length);
      }

      // Image objects break an inline run even inside a link or emphasis.
      function renderInline(node, emit) {
        if (node.nodeType === Node.TEXT_NODE) return emit(escapeText(node.nodeValue.replace(/\s+/g, ' ')));
        if (node.nodeType !== Node.ELEMENT_NODE) return;
        const tag = node.localName;
        if (tag === 'img') {
          const image = renderImage(node);
          if (image) emit({ image });
          return;
        }
        if (tag === 'br') return emit('\n');
        if (tag === 'code') {
          const code = textOf(node);
          if (!code) return;
          const fence = backticks(code, 1);
          const pad = /^\x60|\x60$/.test(code) ? ' ' : '';
          return emit(fence + pad + code + pad + fence);
        }
        let wrap = text => text;
        if (tag === 'strong' || tag === 'b') wrap = text => '**' + text + '**';
        if (tag === 'em' || tag === 'i') wrap = text => '*' + text + '*';
        if (tag === 'a' && node.hasAttribute('href')) {
          try {
            const link = new URL(node.getAttribute('href'), document.baseURI);
            if (!/^(?:javascript|data|vbscript):$/.test(link.protocol)) {
              wrap = text => '[' + text + '](' + link.href.replace(/[()]/g, '\\$&') + ')';
            }
          } catch {
            // Keep the text of links whose destination cannot be resolved.
          }
        }
        let content = '';
        function flush() {
          const text = content.trim();
          if (content) emit(text ? content.replace(text, () => wrap(text)) : content);
          content = '';
        }
        for (const child of children(node)) renderInline(child, part => {
          if (typeof part === 'string') content += part;
          else {
            flush();
            emit(part);
          }
        });
        flush();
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
            renderInline(node, part => {
              if (typeof part === 'string') inline += part;
              else {
                flush();
                append(part.image);
              }
            });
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
          const indent = ' '.repeat(marker.length + 1);
          if (first.startsWith('![')) return [marker, ...[first, ...rest].map(line => line ? indent + line : '')].join('\n');
          return [first ? marker + ' ' + first : marker,
            ...rest.map(line => line ? indent + line : '')].join('\n');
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
        if (tag === 'figcaption') return '*' + body + '*';
        if (/^h[1-6]$/.test(tag)) return body.split('\n\n').map(block => block.startsWith('![')
          ? block : '#'.repeat(Number(tag[1])) + ' ' + block.replace(/\n+/g, ' ')).join('\n\n');
        if (tag === 'blockquote') {
          return body.split('\n').map(line => line ? '> ' + line : '>').join('\n');
        }
        return body;
      }

      let markdown = blockTags.has(body.localName) ? renderBlock(body) : renderFlow(body);
      if (!xPost) {
        const [first] = markdown.split('\n', 1);
        const line = first.replace(/^#{1,6} /, '');
        const escapedTitle = escapeText(rawTitle);
        if ([escapedTitle, '**' + escapedTitle + '**', '*' + escapedTitle + '*'].includes(line)
            || (heading && textOf(heading) === rawTitle && first === renderBlock(heading))) {
          markdown = markdown.slice(first.length).trimStart();
        }
      }
      return byline ? { title, markdown, byline } : { title, markdown };
    })
    """#
}
