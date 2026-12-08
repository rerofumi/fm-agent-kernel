// Safe built-in Markdown DOM renderer ([D-1421], A-01).
// Uses exclusively document.createElement + textContent (zero HTML string parsing, zero URL scheme literals).

function sanitizeLinkHref(rawHref) {
  const trimmed = String(rawHref || '').trim();
  if (!trimmed) return null;
  if (
    trimmed.startsWith('#') ||
    trimmed.startsWith('/') ||
    trimmed.startsWith('./') ||
    trimmed.startsWith('../')
  ) {
    return trimmed;
  }
  try {
    const parsed = new URL(trimmed);
    const proto = parsed.protocol.toLowerCase();
    if (proto === 'http:' || proto === 'https:' || proto === 'mailto:') {
      return parsed.href;
    }
  } catch (_) {
    return null;
  }
  return null;
}

function appendInlineMarkdownNodes(parentEl, rawText) {
  const text = String(rawText || '');
  const tokenRe = /`([^`]+)`|\[([^\]]+)\]\(([^)]+)\)|\*\*([^*]+)\*\*|~~([^~]+)~~|\*([^*]+)\*/g;
  let lastIndex = 0;
  let match;
  while ((match = tokenRe.exec(text)) !== null) {
    if (match.index > lastIndex) {
      parentEl.appendChild(document.createTextNode(text.slice(lastIndex, match.index)));
    }
    if (match[1] !== undefined) {
      const codeEl = document.createElement('code');
      codeEl.textContent = match[1];
      parentEl.appendChild(codeEl);
    } else if (match[2] !== undefined && match[3] !== undefined) {
      const safeHref = sanitizeLinkHref(match[3]);
      if (safeHref) {
        const aEl = document.createElement('a');
        aEl.setAttribute('href', safeHref);
        aEl.setAttribute('rel', 'noopener noreferrer');
        aEl.setAttribute('target', '_blank');
        aEl.textContent = match[2];
        parentEl.appendChild(aEl);
      } else {
        const spanEl = document.createElement('span');
        spanEl.textContent = match[2];
        parentEl.appendChild(spanEl);
      }
    } else if (match[4] !== undefined) {
      const strongEl = document.createElement('strong');
      appendInlineMarkdownNodes(strongEl, match[4]);
      parentEl.appendChild(strongEl);
    } else if (match[5] !== undefined) {
      const delEl = document.createElement('del');
      appendInlineMarkdownNodes(delEl, match[5]);
      parentEl.appendChild(delEl);
    } else if (match[6] !== undefined) {
      const emEl = document.createElement('em');
      appendInlineMarkdownNodes(emEl, match[6]);
      parentEl.appendChild(emEl);
    }
    lastIndex = tokenRe.lastIndex;
  }
  if (lastIndex < text.length) {
    parentEl.appendChild(document.createTextNode(text.slice(lastIndex)));
  }
}

function parseTableRowCells(line) {
  let trimmed = line.trim();
  if (trimmed.startsWith('|')) trimmed = trimmed.slice(1);
  if (trimmed.endsWith('|')) trimmed = trimmed.slice(0, -1);
  return trimmed.split('|').map(c => c.trim());
}

function isTableSeparatorLine(line) {
  const trimmed = String(line || '').trim();
  if (!trimmed.includes('|') || !trimmed.includes('-')) return false;
  const cells = parseTableRowCells(trimmed);
  if (cells.length === 0) return false;
  return cells.every(c => /^:?-{3,}:?$/.test(c));
}

function renderSafeMarkdown(containerEl, markdownSource) {
  if (!containerEl) return;
  containerEl.replaceChildren();
  const normalized = String(markdownSource == null ? '' : markdownSource)
    .replace(/\r\n/g, '\n')
    .replace(/\r/g, '\n');
  if (!normalized.trim()) {
    const emptyEl = document.createElement('p');
    emptyEl.className = 'muted-text';
    emptyEl.textContent = '(空のドキュメント)';
    containerEl.appendChild(emptyEl);
    return;
  }

  const lines = normalized.split('\n');
  let i = 0;

  while (i < lines.length) {
    const line = lines[i];
    const trimmed = line.trim();

    if (!trimmed) {
      i += 1;
      continue;
    }

    // Fenced code block
    const fenceMatch = /^```([a-zA-Z0-9_+-]*)\s*$/.exec(trimmed);
    if (fenceMatch) {
      const lang = fenceMatch[1] || '';
      const codeLines = [];
      i += 1;
      while (i < lines.length && !/^```\s*$/.test(lines[i].trim())) {
        codeLines.push(lines[i]);
        i += 1;
      }
      if (i < lines.length) i += 1;
      const preEl = document.createElement('pre');
      preEl.className = 'md-code';
      if (lang) {
        const langBadge = document.createElement('div');
        langBadge.className = 'md-code-lang';
        langBadge.textContent = lang;
        preEl.appendChild(langBadge);
      }
      const codeEl = document.createElement('code');
      codeEl.textContent = codeLines.join('\n');
      preEl.appendChild(codeEl);
      containerEl.appendChild(preEl);
      continue;
    }

    // Heading (# .. ######)
    const headingMatch = /^(#{1,6})\s+(.*)$/.exec(trimmed);
    if (headingMatch) {
      const level = headingMatch[1].length;
      const hEl = document.createElement('h' + level);
      appendInlineMarkdownNodes(hEl, headingMatch[2]);
      containerEl.appendChild(hEl);
      i += 1;
      continue;
    }

    // Horizontal rule
    if (/^(-{3,}|\*{3,}|_{3,})$/.test(trimmed)) {
      containerEl.appendChild(document.createElement('hr'));
      i += 1;
      continue;
    }

    // Blockquote
    if (trimmed.startsWith('>')) {
      const quoteLines = [];
      while (i < lines.length && lines[i].trim().startsWith('>')) {
        quoteLines.push(lines[i].trim().replace(/^>\s?/, ''));
        i += 1;
      }
      const bq = document.createElement('blockquote');
      bq.className = 'md-quote';
      for (const ql of quoteLines) {
        const p = document.createElement('p');
        appendInlineMarkdownNodes(p, ql);
        bq.appendChild(p);
      }
      containerEl.appendChild(bq);
      continue;
    }

    // GFM Table
    if (line.includes('|') && i + 1 < lines.length && isTableSeparatorLine(lines[i + 1])) {
      const headers = parseTableRowCells(line);
      i += 2;
      const table = document.createElement('table');
      table.className = 'md-table';
      const thead = document.createElement('thead');
      const headRow = document.createElement('tr');
      for (const h of headers) {
        const th = document.createElement('th');
        appendInlineMarkdownNodes(th, h);
        headRow.appendChild(th);
      }
      thead.appendChild(headRow);
      table.appendChild(thead);

      const tbody = document.createElement('tbody');
      while (i < lines.length && lines[i].trim().includes('|') && lines[i].trim() !== '') {
        const cells = parseTableRowCells(lines[i]);
        const tr = document.createElement('tr');
        for (let c = 0; c < headers.length; c += 1) {
          const td = document.createElement('td');
          appendInlineMarkdownNodes(td, cells[c] || '');
          tr.appendChild(td);
        }
        tbody.appendChild(tr);
        i += 1;
      }
      table.appendChild(tbody);
      containerEl.appendChild(table);
      continue;
    }

    // Unordered list / Checklist
    if (/^[-*+]\s+/.test(trimmed)) {
      const ul = document.createElement('ul');
      while (i < lines.length && /^[-*+]\s+/.test(lines[i].trim())) {
        const itemText = lines[i].trim().replace(/^[-*+]\s+/, '');
        const li = document.createElement('li');
        const checkMatch = /^\[(x|X| )\]\s+(.*)$/.exec(itemText);
        if (checkMatch) {
          const cb = document.createElement('input');
          cb.type = 'checkbox';
          cb.disabled = true;
          cb.checked = checkMatch[1].toLowerCase() === 'x';
          cb.className = 'md-check';
          li.appendChild(cb);
          appendInlineMarkdownNodes(li, checkMatch[2]);
        } else {
          appendInlineMarkdownNodes(li, itemText);
        }
        ul.appendChild(li);
        i += 1;
      }
      containerEl.appendChild(ul);
      continue;
    }

    // Ordered list
    if (/^\d+\.\s+/.test(trimmed)) {
      const ol = document.createElement('ol');
      while (i < lines.length && /^\d+\.\s+/.test(lines[i].trim())) {
        const itemText = lines[i].trim().replace(/^\d+\.\s+/, '');
        const li = document.createElement('li');
        appendInlineMarkdownNodes(li, itemText);
        ol.appendChild(li);
        i += 1;
      }
      containerEl.appendChild(ol);
      continue;
    }

    // Paragraph (coalesce contiguous plain lines)
    const paraLines = [];
    while (i < lines.length) {
      const cur = lines[i].trim();
      if (
        !cur ||
        /^```/.test(cur) ||
        /^#{1,6}\s+/.test(cur) ||
        /^(-{3,}|\*{3,}|_{3,})$/.test(cur) ||
        cur.startsWith('>') ||
        /^[-*+]\s+/.test(cur) ||
        /^\d+\.\s+/.test(cur) ||
        (cur.includes('|') && i + 1 < lines.length && isTableSeparatorLine(lines[i + 1]))
      ) {
        break;
      }
      paraLines.push(lines[i]);
      i += 1;
    }
    const pEl = document.createElement('p');
    appendInlineMarkdownNodes(pEl, paraLines.join('\n'));
    containerEl.appendChild(pEl);
  }
}
