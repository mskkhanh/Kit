import Foundation

/// Injected into a web view to provide an interactive visual element picker / zapper.
///
/// Highlights elements under the pointer, lets the user click to lock an element,
/// adjust selection with parent/child traversal, preview removing it (live hide),
/// and generates an Adblock Plus cosmetic rule (`domain.com##selector`).
enum ElementPickerScript {
    static let script = #"""
    (function () {
      if (window.__kylmora_picker_active) return;
      window.__kylmora_picker_active = true;

      var hoveredEl = null;
      var selectedEl = null;
      var previewedEl = null;
      var originalDisplay = '';
      var originalPriority = '';
      var drag = null;
      var moved = false;

      var host = document.createElement('div');
      host.id = 'kylmora-element-picker-root';
      host.style.cssText = 'all: initial !important; position: fixed !important; top: 0 !important; left: 0 !important; width: 0 !important; height: 0 !important; z-index: 2147483647 !important; pointer-events: none !important;';

      var shadow = host.attachShadow ? host.attachShadow({ mode: 'open' }) : host;

      var style = document.createElement('style');
      style.textContent = `
        .pick-surface {
          position: fixed;
          inset: 0;
          pointer-events: auto;
          cursor: crosshair;
        }
        .highlighter {
          position: fixed;
          pointer-events: none;
          background: rgba(255, 59, 48, 0.24);
          border: 2px dashed #ff3b30;
          border-radius: 4px;
          z-index: 2147483645;
          transition: all 0.08s ease-out;
          box-sizing: border-box;
          display: none;
        }
        .tag-badge {
          position: absolute;
          top: -26px;
          left: 0;
          background: #ff3b30;
          color: #ffffff;
          font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
          font-size: 11px;
          font-weight: 600;
          padding: 2px 7px;
          border-radius: 4px;
          white-space: nowrap;
          pointer-events: none;
          box-shadow: 0 2px 6px rgba(0,0,0,0.3);
        }
        .hud-bar {
          position: fixed;
          bottom: 24px;
          left: 50%;
          transform: translateX(-50%);
          background: rgba(28, 28, 30, 0.96);
          backdrop-filter: blur(24px);
          -webkit-backdrop-filter: blur(24px);
          border: 1px solid rgba(255, 255, 255, 0.2);
          box-shadow: 0 16px 40px rgba(0, 0, 0, 0.55);
          border-radius: 12px;
          padding: 12px 18px;
          color: #f5f5f7;
          font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
          z-index: 2147483646;
          pointer-events: auto;
          display: flex;
          flex-direction: column;
          gap: 10px;
          width: min(520px, calc(100vw - 24px));
          max-height: calc(100vh - 24px);
          box-sizing: border-box;
          overflow: auto;
        }
        .hud-header {
          display: flex;
          align-items: center;
          justify-content: space-between;
          font-size: 13px;
          font-weight: 600;
          cursor: grab;
          user-select: none;
          touch-action: none;
        }
        .hud-header.dragging {
          cursor: grabbing;
        }
        .hud-title {
          display: flex;
          align-items: center;
          gap: 6px;
        }
        .hud-selector-row {
          display: flex;
          flex-wrap: wrap;
          align-items: center;
          gap: 8px;
        }
        .hud-input {
          flex: 1 1 120px;
          min-width: 0;
          background: rgba(0, 0, 0, 0.5);
          border: 1px solid rgba(255, 255, 255, 0.25);
          border-radius: 6px;
          padding: 6px 10px;
          color: #30d158;
          font-family: ui-monospace, Menlo, Monaco, monospace;
          font-size: 12px;
          outline: none;
        }
        .hud-input:focus {
          border-color: #0a84ff;
        }
        .hud-buttons {
          display: flex;
          flex-wrap: wrap;
          align-items: center;
          justify-content: flex-end;
          gap: 8px;
        }
        .hud-btn {
          background: rgba(255, 255, 255, 0.14);
          border: none;
          border-radius: 6px;
          color: #f5f5f7;
          font-size: 12px;
          font-weight: 500;
          padding: 6px 12px;
          cursor: pointer;
          transition: background 0.12s ease;
        }
        .hud-btn:hover {
          background: rgba(255, 255, 255, 0.22);
        }
        .hud-btn-primary {
          background: #ff3b30;
          color: white;
          font-weight: 600;
        }
        .hud-btn-primary:hover {
          background: #e02d23;
        }
        .hud-hint {
          font-size: 11px;
          color: rgba(255, 255, 255, 0.65);
        }
      `;
      shadow.appendChild(style);

      // A click inside a frame never reaches the parent document. Receive it
      // here and hit-test underneath so the frame itself can be selected.
      var pickSurface = document.createElement('div');
      pickSurface.className = 'pick-surface';
      pickSurface.setAttribute('aria-hidden', 'true');
      shadow.appendChild(pickSurface);

      var highlighter = document.createElement('div');
      highlighter.className = 'highlighter';
      var badge = document.createElement('div');
      badge.className = 'tag-badge';
      highlighter.appendChild(badge);
      shadow.appendChild(highlighter);

      var hud = document.createElement('div');
      hud.className = 'hud-bar';
      hud.tabIndex = -1;
      hud.innerHTML = `
        <div class="hud-header">
          <div class="hud-title" title="Drag to move the picker">
            <span>🎯 Element Picker</span>
            <span class="hud-hint">(Click to select, H to block, Esc to exit)</span>
          </div>
          <button class="hud-btn" id="kylmora-close-btn">✕ Esc</button>
        </div>
        <div class="hud-selector-row">
          <input type="text" class="hud-input" id="kylmora-selector-input" placeholder="Hover or click an element..." />
          <button class="hud-btn" id="kylmora-parent-btn" title="Select parent element">◀ Parent</button>
          <button class="hud-btn" id="kylmora-child-btn" title="Select child element">Child ▶</button>
        </div>
        <div class="hud-buttons">
          <button class="hud-btn" id="kylmora-preview-btn">Preview Hide</button>
          <button class="hud-btn hud-btn-primary" id="kylmora-create-btn" aria-keyshortcuts="H">Block Element</button>
          <button class="hud-btn" id="kylmora-cancel-btn">Cancel</button>
        </div>
      `;
      shadow.appendChild(hud);
      document.documentElement.appendChild(host);

      var selectorInput = shadow.getElementById('kylmora-selector-input');
      var parentBtn = shadow.getElementById('kylmora-parent-btn');
      var childBtn = shadow.getElementById('kylmora-child-btn');
      var previewBtn = shadow.getElementById('kylmora-preview-btn');
      var createBtn = shadow.getElementById('kylmora-create-btn');
      var cancelBtn = shadow.getElementById('kylmora-cancel-btn');
      var closeBtn = shadow.getElementById('kylmora-close-btn');
      var header = shadow.querySelector('.hud-header');

      function moveHUD(left, top) {
        var bounds = hud.getBoundingClientRect();
        hud.style.left = Math.max(0, Math.min(left, document.documentElement.clientWidth - bounds.width)) + 'px';
        hud.style.top = Math.max(0, Math.min(top, document.documentElement.clientHeight - bounds.height)) + 'px';
        hud.style.bottom = 'auto';
        hud.style.transform = 'none';
        moved = true;
      }

      header.addEventListener('pointerdown', function (event) {
        if (event.button !== 0 || drag || event.target.closest('button')) return;
        var bounds = hud.getBoundingClientRect();
        drag = { id: event.pointerId, x: event.clientX - bounds.left, y: event.clientY - bounds.top };
        header.setPointerCapture(event.pointerId);
        header.classList.add('dragging');
        event.preventDefault();
      });
      header.addEventListener('pointermove', function (event) {
        if (drag && drag.id === event.pointerId) moveHUD(event.clientX - drag.x, event.clientY - drag.y);
      });
      header.addEventListener('lostpointercapture', function () {
        drag = null;
        header.classList.remove('dragging');
      });

      function onResize() {
        if (!moved) return;
        var bounds = hud.getBoundingClientRect();
        moveHUD(bounds.left, bounds.top);
      }

      function getSelector(el) {
        if (!el || el === document.body || el === document.documentElement) return '';
        if (el.id && /^[A-Za-z][A-Za-z0-9_-]*$/.test(el.id)) {
          if (document.querySelectorAll('#' + el.id).length === 1) {
            return '#' + el.id;
          }
        }
        var tag = el.tagName.toLowerCase();
        var classes = Array.from(el.classList).filter(function (c) {
          return /^[A-Za-z0-9_-]+$/.test(c) && !c.includes('hover') && !c.includes('focus');
        });
        if (classes.length > 0) {
          var classSelector = tag + '.' + classes.slice(0, 3).join('.');
          if (document.querySelectorAll(classSelector).length === 1) {
            return classSelector;
          }
        }
        var parent = el.parentElement;
        if (parent && parent !== document.body && parent.id) {
          var parentSel = '#' + parent.id + ' > ' + tag;
          if (classes.length > 0) parentSel += '.' + classes[0];
          return parentSel;
        }
        if (classes.length > 0) {
          return tag + '.' + classes[0];
        }
        return tag;
      }

      function updateHighlighter(el) {
        if (!el || el === host || host.contains(el)) {
          highlighter.style.display = 'none';
          return;
        }
        var rect = el.getBoundingClientRect();
        if (rect.width === 0 && rect.height === 0) {
          highlighter.style.display = 'none';
          return;
        }
        highlighter.style.display = 'block';
        highlighter.style.top = rect.top + 'px';
        highlighter.style.left = rect.left + 'px';
        highlighter.style.width = rect.width + 'px';
        highlighter.style.height = rect.height + 'px';
        var text = el.tagName.toLowerCase();
        if (el.id) text += '#' + el.id;
        else if (el.classList.length > 0) text += '.' + Array.from(el.classList).slice(0, 2).join('.');
        text += ' (' + Math.round(rect.width) + '×' + Math.round(rect.height) + ')';
        badge.textContent = text;
      }

      function onMouseMove(e) {
        if (selectedEl || drag || previewedEl) return;
        var el = targetAt(e);
        if (!el) return;
        hoveredEl = el;
        updateHighlighter(el);
        selectorInput.value = getSelector(el);
      }

      function onClick(e) {
        e.preventDefault();
        e.stopPropagation();
        var el = targetAt(e);
        if (!el) return;
        restorePreview();
        selectedEl = el;
        updateHighlighter(el);
        selectorInput.value = getSelector(el);
        hud.focus({preventScroll: true});
      }

      function targetAt(event) {
        return document.elementsFromPoint(event.clientX, event.clientY).find(element => element !== host);
      }

      function cleanUp() {
        window.__kylmora_picker_active = false;
        restorePreview();
        window.removeEventListener('keydown', onKeyDown, true);
        window.removeEventListener('resize', onResize);
        if (host.parentNode) host.parentNode.removeChild(host);
      }

      function onKeyDown(e) {
        if (e.key === 'Escape') {
          cleanUp();
        } else if (selectedEl?.isConnected && e.key.toLowerCase() === 'h' &&
                   !e.metaKey && !e.ctrlKey && !e.altKey && !e.isComposing) {
          var focused = e.composedPath()[0];
          if (focused?.isContentEditable || focused?.matches?.('input, textarea, select')) return;
          e.preventDefault();
          e.stopImmediatePropagation();
          if (!e.repeat) confirmBlock();
        } else if (e.key === 'Enter' && selectedEl) {
          confirmBlock();
        } else if (e.key === 'ArrowUp' && selectedEl && selectedEl.parentElement && selectedEl.parentElement !== document.body) {
          e.preventDefault();
          restorePreview();
          selectedEl = selectedEl.parentElement;
          updateHighlighter(selectedEl);
          selectorInput.value = getSelector(selectedEl);
        } else if (e.key === 'ArrowDown' && selectedEl && selectedEl.firstElementChild) {
          e.preventDefault();
          restorePreview();
          selectedEl = selectedEl.firstElementChild;
          updateHighlighter(selectedEl);
          selectorInput.value = getSelector(selectedEl);
        }
      }

      parentBtn.onclick = function () {
        var target = selectedEl || hoveredEl;
        if (target && target.parentElement && target.parentElement !== document.body && target.parentElement !== document.documentElement) {
          restorePreview();
          selectedEl = target.parentElement;
          updateHighlighter(selectedEl);
          selectorInput.value = getSelector(selectedEl);
        }
      };

      childBtn.onclick = function () {
        var target = selectedEl || hoveredEl;
        if (target && target.firstElementChild) {
          restorePreview();
          selectedEl = target.firstElementChild;
          updateHighlighter(selectedEl);
          selectorInput.value = getSelector(selectedEl);
        }
      };

      function restorePreview() {
        if (!previewedEl) return;
        previewedEl.style.setProperty('display', originalDisplay, originalPriority);
        previewedEl = null;
        previewBtn.textContent = 'Preview Hide';
      }

      previewBtn.onclick = function () {
        var target = selectedEl || hoveredEl;
        if (!target) return;
        if (!previewedEl) {
          previewedEl = target;
          originalDisplay = target.style.getPropertyValue('display');
          originalPriority = target.style.getPropertyPriority('display');
          target.style.setProperty('display', 'none', 'important');
          highlighter.style.display = 'none';
          previewBtn.textContent = 'Restore Preview';
        } else {
          restorePreview();
          updateHighlighter(target);
        }
      };

      function describeElement(element) {
        if (!element) return '';
        var label = ['aria-label', 'title', 'alt'].map(name => element.getAttribute(name)).find(value => value?.trim());
        if (label) return label.trim().replace(/\s+/g, ' ').slice(0, 96);
        var heading = element.querySelector('h1,h2,h3,h4,figcaption');
        var walker = document.createTreeWalker(heading || element, NodeFilter.SHOW_TEXT);
        var words = [];
        for (var node = walker.nextNode(); node && words.length < 4; node = walker.nextNode()) {
          if (node.parentElement?.closest('script,style,template,noscript')) continue;
          var text = node.data.trim();
          if (text) words.push(text.slice(0, 96));
        }
        return words.join(' ').replace(/\s+/g, ' ').slice(0, 96);
      }

      async function confirmBlock() {
        var selector = selectorInput.value.trim();
        if (!selector || createBtn.disabled) return;
        var target;
        try {
          var picked = selectedEl || hoveredEl;
          target = picked?.matches(selector) ? picked : document.querySelector(selector);
        } catch (_) {
          selectorInput.setCustomValidity('Enter a valid CSS selector.');
          selectorInput.reportValidity();
          return;
        }

        createBtn.disabled = true;
        try {
          var result = await window.webkit.messageHandlers.elementPicker.postMessage({
            action: 'createRule', selector: selector, description: describeElement(target)
          });
          cleanUp();
          window.__kitSetHiddenElements?.(result.selectors, result.revision);
        } catch (_) {
          createBtn.disabled = false;
          selectorInput.setCustomValidity('This selector cannot be saved.');
          selectorInput.reportValidity();
        }
      }

      createBtn.onclick = confirmBlock;
      selectorInput.oninput = function () { selectorInput.setCustomValidity(''); };
      cancelBtn.onclick = cleanUp;
      closeBtn.onclick = cleanUp;

      pickSurface.addEventListener('mousemove', onMouseMove);
      pickSurface.addEventListener('click', onClick);
      window.addEventListener('keydown', onKeyDown, true);
      window.addEventListener('resize', onResize);
      hud.focus({preventScroll: true});
    })();
    """#
}
