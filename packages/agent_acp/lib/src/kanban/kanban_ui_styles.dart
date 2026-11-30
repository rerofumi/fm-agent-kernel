/// Embedded CSS styles for the self-contained 3-pane Bot & Kanban Workbench UI ([D-918]).
/// Strictly contains zero external network URLs or CDN references.
const String kanbanUiStyles = r'''
    :root {
      --bg: #0b1120;
      --surface: #131c31;
      --surface-2: #1c2841;
      --surface-3: #243352;
      --border: #304163;
      --text: #f1f5f9;
      --muted: #94a3b8;
      --accent: #38bdf8;
      --accent-soft: rgba(56, 189, 248, 0.14);
      --ok: #22c55e;
      --ok-soft: rgba(34, 197, 94, 0.15);
      --warn: #f59e0b;
      --warn-soft: rgba(245, 158, 11, 0.16);
      --danger: #ef4444;
      --danger-soft: rgba(239, 68, 68, 0.16);
      --purple: #a78bfa;
      --purple-soft: rgba(167, 139, 250, 0.16);
    }
    * { box-sizing: border-box; }
    body {
      margin: 0;
      font-family: system-ui, -apple-system, "Segoe UI", sans-serif;
      background: var(--bg);
      color: var(--text);
      min-height: 100vh;
      display: flex;
      flex-direction: column;
      font-size: 13px;
    }
    header.topbar {
      display: flex;
      flex-wrap: wrap;
      align-items: center;
      gap: 8px 10px;
      padding: 10px 14px;
      background: var(--surface);
      border-bottom: 1px solid var(--border);
    }
    .brand {
      font-weight: 700;
      font-size: 15px;
      color: var(--accent);
      display: inline-flex;
      align-items: center;
      gap: 6px;
    }
    .mode-badge {
      font-size: 11px;
      font-weight: 700;
      padding: 2px 8px;
      border-radius: 999px;
      background: var(--accent-soft);
      border: 1px solid var(--accent);
      color: var(--accent);
    }
    .mode-badge.bot {
      background: var(--purple-soft);
      border-color: var(--purple);
      color: var(--purple);
    }
    .meta-pill {
      font-size: 11px;
      padding: 3px 8px;
      border-radius: 999px;
      background: var(--surface-2);
      border: 1px solid var(--border);
      color: var(--muted);
      max-width: 260px;
      overflow: hidden;
      text-overflow: ellipsis;
      white-space: nowrap;
    }
    .spacer { flex: 1; }
    .pane-tabs {
      display: flex;
      gap: 4px;
      background: var(--bg);
      padding: 3px;
      border-radius: 8px;
      border: 1px solid var(--border);
    }
    .pane-tabs button {
      background: transparent;
      border: none;
      padding: 4px 10px;
      font-size: 12px;
      color: var(--muted);
      border-radius: 6px;
    }
    .pane-tabs button.active {
      background: var(--surface-3);
      color: var(--text);
    }
    select, input, textarea, button {
      font-family: inherit;
      font-size: 12px;
      border-radius: 6px;
      border: 1px solid var(--border);
      background: var(--surface-2);
      color: var(--text);
      padding: 6px 9px;
    }
    textarea { resize: vertical; }
    button { cursor: pointer; font-weight: 600; transition: opacity 0.15s; }
    button:hover:not(:disabled) { opacity: 0.92; }
    button.primary { background: #0284c7; border-color: #0369a1; }
    button.warn { background: #b45309; border-color: #92400e; }
    button.danger { background: #b91c1c; border-color: #991b1b; }
    button.ok { background: #15803d; border-color: #166534; }
    button.subtle { background: var(--surface-2); color: var(--muted); }
    button.small { padding: 3px 7px; font-size: 11px; }
    button:disabled { opacity: 0.45; cursor: not-allowed; }
    .perm-banner {
      display: none;
      flex-direction: column;
      gap: 8px;
      padding: 10px 14px 0 14px;
    }
    .perm-banner.visible { display: flex; }
    .perm-box {
      background: var(--surface);
      border: 1px solid var(--warn);
      border-radius: 8px;
      padding: 8px 10px;
      display: flex;
      flex-direction: column;
      gap: 6px;
    }
    .perm-title { font-weight: 700; font-size: 13px; color: var(--warn); }
    .perm-reason { font-size: 12px; color: var(--text); word-break: break-word; }
    .toast-bar {
      display: none;
      margin: 8px 14px 0 14px;
      padding: 8px 12px;
      border-radius: 8px;
      font-size: 12px;
      border: 1px solid var(--border);
      background: var(--surface-2);
    }
    .toast-bar.visible { display: block; }
    .toast-bar.error { border-color: var(--danger); background: var(--danger-soft); color: #fecaca; }
    .toast-bar.ok { border-color: var(--ok); background: var(--ok-soft); color: #bbf7d0; }
    main.workbench {
      flex: 1;
      display: grid;
      grid-template-columns: minmax(290px, 1.05fr) minmax(440px, 1.85fr) minmax(300px, 1.1fr);
      gap: 10px;
      padding: 10px 12px 14px 12px;
      min-height: 0;
    }
    main.workbench.mode-a {
      grid-template-columns: minmax(260px, 0.8fr) minmax(560px, 2.2fr) minmax(240px, 0.7fr);
    }
    .pane {
      background: var(--surface);
      border: 1px solid var(--border);
      border-radius: 10px;
      display: flex;
      flex-direction: column;
      min-height: 520px;
      max-height: calc(100vh - 96px);
      overflow: hidden;
    }
    .pane.hidden { display: none; }
    .pane-header {
      padding: 9px 12px;
      border-bottom: 1px solid var(--border);
      display: flex;
      align-items: center;
      justify-content: space-between;
      gap: 8px;
      background: var(--surface-2);
    }
    .pane-title { font-weight: 700; font-size: 13px; }
    .pane-body {
      padding: 10px;
      display: flex;
      flex-direction: column;
      gap: 10px;
      flex: 1;
      overflow-y: auto;
      min-height: 0;
    }
    .subtab-row { display: flex; gap: 4px; }
    .subtab-row button.active {
      background: var(--accent-soft);
      border-color: var(--accent);
      color: var(--accent);
    }
    .bootstrap-banner {
      display: none;
      padding: 10px 12px;
      border-radius: 8px;
      border: 1px solid var(--warn);
      background: var(--warn-soft);
      color: #fde68a;
      font-size: 12px;
      line-height: 1.45;
    }
    .bootstrap-banner.visible { display: block; }
    .stream-list {
      flex: 1;
      overflow-y: auto;
      display: flex;
      flex-direction: column;
      gap: 8px;
      min-height: 180px;
      padding-right: 2px;
    }
    .msg-item {
      background: var(--surface-2);
      border: 1px solid var(--border);
      border-radius: 8px;
      padding: 8px 10px;
      display: flex;
      flex-direction: column;
      gap: 4px;
    }
    .msg-item.user { border-left: 3px solid var(--accent); }
    .msg-item.bot { border-left: 3px solid var(--purple); }
    .msg-item.event { border-left: 3px solid var(--ok); font-size: 12px; }
    .msg-head {
      display: flex;
      flex-wrap: wrap;
      align-items: center;
      gap: 6px;
      font-size: 11px;
      color: var(--muted);
    }
    .msg-body {
      white-space: pre-wrap;
      word-break: break-word;
      font-size: 12.5px;
      line-height: 1.45;
    }
    .chat-form {
      border-top: 1px solid var(--border);
      padding-top: 8px;
      display: flex;
      flex-direction: column;
      gap: 6px;
    }
    .chat-controls { display: flex; gap: 6px; align-items: center; flex-wrap: wrap; }
    .filter-bar {
      display: flex;
      flex-wrap: wrap;
      gap: 6px;
      align-items: center;
    }
    .kanban-lanes {
      display: grid;
      grid-template-columns: repeat(3, minmax(175px, 1fr));
      gap: 8px;
    }
    .lane {
      background: var(--bg);
      border: 1px solid var(--border);
      border-radius: 8px;
      display: flex;
      flex-direction: column;
      min-height: 160px;
    }
    .lane[data-lane="needs_input"] {
      border-color: var(--warn);
      box-shadow: inset 0 0 0 1px rgba(245, 158, 11, 0.25);
    }
    .lane-header {
      padding: 7px 9px;
      font-weight: 700;
      font-size: 12px;
      border-bottom: 1px solid var(--border);
      display: flex;
      justify-content: space-between;
      align-items: center;
    }
    .lane[data-lane="needs_input"] .lane-header { color: var(--warn); }
    .lane-body {
      padding: 7px;
      display: flex;
      flex-direction: column;
      gap: 7px;
      flex: 1;
    }
    .card {
      background: var(--surface-2);
      border: 1px solid var(--border);
      border-radius: 7px;
      padding: 8px;
      display: flex;
      flex-direction: column;
      gap: 5px;
      cursor: pointer;
    }
    .card.selected { border-color: var(--accent); box-shadow: 0 0 0 1px var(--accent); }
    .card.needs-input-card { border-color: var(--warn); }
    .card-title { font-weight: 700; font-size: 12.5px; word-break: break-word; }
    .card-sub { font-size: 11px; color: var(--muted); word-break: break-word; }
    .badge-row { display: flex; flex-wrap: wrap; gap: 4px; }
    .badge {
      font-size: 10.5px;
      padding: 2px 6px;
      border-radius: 4px;
      background: var(--surface);
      border: 1px solid var(--border);
      color: var(--accent);
    }
    .badge.conflict, .badge.failed, .badge.danger { color: var(--danger); border-color: var(--danger); }
    .badge.queued, .badge.needs-input, .badge.tentative, .badge.paused, .badge.warn {
      color: var(--warn);
      border-color: var(--warn);
    }
    .badge.verified, .badge.core, .badge.ok { color: var(--ok); border-color: var(--ok); }
    .badge.shared, .badge.persona { color: var(--purple); border-color: var(--purple); }
    .badge.subprocess { color: var(--warn); border-color: var(--warn); }
    .card-actions { display: flex; flex-wrap: wrap; gap: 5px; margin-top: 3px; }
    .detail-panel {
      background: var(--bg);
      border: 1px solid var(--border);
      border-radius: 8px;
      padding: 10px;
      display: flex;
      flex-direction: column;
      gap: 8px;
    }
    .detail-grid {
      display: grid;
      grid-template-columns: repeat(2, minmax(120px, 1fr));
      gap: 6px 10px;
      font-size: 11.5px;
    }
    .budget-meter {
      display: flex;
      flex-direction: column;
      gap: 4px;
      font-size: 11.5px;
    }
    .meter-track {
      height: 6px;
      border-radius: 999px;
      background: var(--surface-2);
      border: 1px solid var(--border);
      overflow: hidden;
    }
    .meter-fill {
      height: 100%;
      background: var(--accent);
      width: 0%;
    }
    .meter-fill.warn { background: var(--warn); }
    .meter-fill.danger { background: var(--danger); }
    .needs-input-box {
      display: none;
      flex-direction: column;
      gap: 7px;
      padding: 10px;
      border-radius: 8px;
      border: 1px solid var(--warn);
      background: var(--warn-soft);
    }
    .needs-input-box.visible { display: flex; }
    .stream-box, .code-viewer {
      font-family: ui-monospace, SFMono-Regular, Consolas, monospace;
      font-size: 11px;
      background: var(--bg);
      border: 1px solid var(--border);
      border-radius: 6px;
      padding: 7px;
      max-height: 160px;
      overflow: auto;
      white-space: pre-wrap;
      word-break: break-word;
    }
    .section-box {
      background: var(--bg);
      border: 1px solid var(--border);
      border-radius: 8px;
      padding: 9px;
      display: flex;
      flex-direction: column;
      gap: 7px;
    }
    .section-title {
      font-weight: 700;
      font-size: 12px;
      color: var(--accent);
      display: flex;
      justify-content: space-between;
      align-items: center;
      gap: 6px;
    }
    .pill-row { display: flex; flex-wrap: wrap; gap: 5px; }
    .pill-btn.active { background: var(--purple-soft); border-color: var(--purple); color: var(--text); }
    .skill-item, .growth-item {
      background: var(--surface-2);
      border: 1px solid var(--border);
      border-radius: 6px;
      padding: 7px 8px;
      display: flex;
      flex-direction: column;
      gap: 4px;
    }
    details summary { cursor: pointer; font-weight: 600; font-size: 11.5px; color: var(--muted); }
    dialog {
      background: var(--surface);
      color: var(--text);
      border: 1px solid var(--border);
      border-radius: 10px;
      max-width: 680px;
      width: 94vw;
      padding: 16px;
    }
    dialog::backdrop { background: rgba(0, 0, 0, 0.68); }
    .form-grid {
      display: grid;
      grid-template-columns: repeat(2, minmax(180px, 1fr));
      gap: 8px 10px;
    }
    .form-row { display: flex; flex-direction: column; gap: 4px; margin-bottom: 8px; }
    .form-row.full { grid-column: 1 / -1; }
    .diff-pre {
      background: var(--bg);
      border: 1px solid var(--border);
      padding: 10px;
      border-radius: 6px;
      max-height: 300px;
      overflow: auto;
      font-family: ui-monospace, Consolas, monospace;
      font-size: 11.5px;
      white-space: pre-wrap;
    }
    @media (max-width: 1180px) {
      main.workbench, main.workbench.mode-a {
        grid-template-columns: 1fr;
      }
      .pane { max-height: none; }
      .kanban-lanes { grid-template-columns: repeat(2, minmax(150px, 1fr)); }
    }
''';
