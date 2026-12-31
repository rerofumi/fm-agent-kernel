// GENERATED CODE - DO NOT MODIFY BY HAND.
// Source: packages/agent_workbench/web/{index.html,styles.css,js/*.js}
// Regenerate: dart run packages/agent_workbench/tool/embed_web_assets.dart

/// Embedded CSS styles for the self-contained 3-pane Bot & Kanban Workbench UI ([D-918], [D-1325]).
/// Strictly contains zero external network URLs or CDN references.
const String kanbanUiStyles = r'''
:root {
  --bg: #09090b;
  --surface: #111114;
  --surface-2: #18181c;
  --surface-3: #222228;
  --surface-hover: rgba(255, 255, 255, 0.045);
  --border: #27272a;
  --border-strong: #3f3f46;
  --text: #fafafa;
  --text-sub: #d4d4d8;
  --muted: #a1a1aa;
  --accent: #2563eb;
  --accent-text: #60a5fa;
  --accent-soft: rgba(37, 99, 235, 0.16);
  --ok: #16a34a;
  --ok-text: #4ade80;
  --ok-soft: rgba(22, 163, 74, 0.16);
  --warn: #d97706;
  --warn-text: #fbbf24;
  --warn-soft: rgba(217, 119, 6, 0.16);
  --danger: #dc2626;
  --danger-text: #f87171;
  --danger-soft: rgba(220, 38, 38, 0.16);
  color-scheme: dark;
  --on-accent: #ffffff;
  --on-danger: #ffffff;
  --on-warn: #09090b;
  --accent-hover: #2b6bf0;
  --danger-hover: #e02828;
  --danger-border: #fecaca;
  --danger-ghost-hover-bg: #dc2626;
  --danger-ghost-hover-text: #ffffff;
  --warn-border: #d97706;
  --warn-border-hover: #f59e0b;
  --warn-border-subtle: rgba(217, 119, 6, 0.25);
  --warn-border-strong: rgba(217, 119, 6, 0.45);
  --warn-hover: rgba(217, 119, 6, 0.24);
  --control-border: #71717a;
  --control-border-hover: #a1a1aa;
  --focus-ring: #60a5fa;
  --shadow-sm: 0 8px 24px rgba(0, 0, 0, 0.45);
  --shadow-md: 0 12px 32px rgba(0, 0, 0, 0.55);
  --shadow-lg: 0 20px 48px rgba(0, 0, 0, 0.6);
  --backdrop: rgba(0, 0, 0, 0.65);
}

html[data-theme="light"] {
  color-scheme: light;
  --bg: #f4f4f5;
  --surface: #ffffff;
  --surface-2: #f8f8fa;
  --surface-3: #e4e4e7;
  --surface-hover: rgba(0, 0, 0, 0.05);
  --border: #d4d4d8;
  --border-strong: #a1a1aa;
  --text: #09090b;
  --text-sub: #27272a;
  --muted: #52525b;
  --accent: #2563eb;
  --accent-text: #1d4ed8;
  --accent-soft: rgba(37, 99, 235, 0.12);
  --ok: #15803d;
  --ok-text: #166534;
  --ok-soft: rgba(22, 163, 74, 0.14);
  --warn: #d97706;
  --warn-text: #92400e;
  --warn-soft: rgba(217, 119, 6, 0.14);
  --danger: #dc2626;
  --danger-text: #b91c1c;
  --danger-soft: rgba(220, 38, 38, 0.12);
  --on-accent: #ffffff;
  --on-danger: #ffffff;
  --on-warn: #09090b;
  --accent-hover: #1e40af;
  --danger-hover: #991b1b;
  --danger-border: #dc2626;
  --danger-ghost-hover-bg: #450a0a;
  --danger-ghost-hover-text: #ffffff;
  --warn-border: #b45309;
  --warn-border-hover: #92400e;
  --warn-border-subtle: rgba(180, 83, 9, 0.28);
  --warn-border-strong: rgba(180, 83, 9, 0.52);
  --warn-hover: rgba(217, 119, 6, 0.22);
  --control-border: #71717a;
  --control-border-hover: #52525b;
  --focus-ring: #2563eb;
  --shadow-sm: 0 8px 24px rgba(0, 0, 0, 0.12);
  --shadow-md: 0 12px 32px rgba(0, 0, 0, 0.16);
  --shadow-lg: 0 20px 48px rgba(0, 0, 0, 0.22);
  --backdrop: rgba(9, 9, 11, 0.38);
}

* {
  box-sizing: border-box;
}

body {
  margin: 0;
  font-family: system-ui, -apple-system, "Segoe UI", sans-serif;
  background: var(--bg);
  color: var(--text);
  height: 100vh;
  display: flex;
  flex-direction: column;
  font-size: 13px;
  line-height: 1.45;
  overflow: hidden;
}

.hidden {
  display: none !important;
}

.spacer {
  flex: 1 1 auto;
}

.flex-1 {
  flex: 1 1 0%;
}

.full-width {
  width: 100%;
}

.muted-text {
  color: var(--muted);
  font-size: 12px;
}

/* Tabular Numbers & Right-Aligned Numeric Columns ([D-3302]) */
.tabular-nums,
.lane-count,
.badge,
.meta-pill,
.perm-count-badge,
#group-turn-counter,
#chat-activity-bar,
.growth-table td,
.growth-table th.col-num,
.md-table td,
.detail-grid,
.budget-meter,
.msg-head span,
input[type="number"],
.col-num {
  font-variant-numeric: tabular-nums;
}

.col-num,
.growth-table th.col-num,
.growth-table td.col-num {
  text-align: right;
  font-variant-numeric: tabular-nums;
}

/* Controls & Strict Button Hierarchy ([D-3303], [D-3304], [D-3305]) */
select,
input:not([type="checkbox"]):not([type="radio"]):not([type="file"]),
textarea,
button {
  font-family: inherit;
  font-size: 12px;
  border-radius: 6px;
  border: 1px solid var(--control-border);
  background: var(--surface-2);
  color: var(--text);
}

select,
input:not([type="checkbox"]):not([type="radio"]):not([type="file"]) {
  height: 32px;
  padding: 0 8px;
}

textarea {
  padding: 8px;
  resize: vertical;
}

input[type="checkbox"],
input[type="radio"] {
  accent-color: var(--accent);
  cursor: pointer;
}

select:focus-visible,
input:focus-visible,
textarea:focus-visible,
button:focus-visible,
a:focus-visible,
[tabindex]:focus-visible {
  outline: 2px solid var(--focus-ring);
  outline-offset: 2px;
}

button {
  height: 32px;
  padding: 0 12px;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  gap: 6px;
  cursor: pointer;
  font-weight: 500;
  color: var(--text-sub);
  background: var(--surface-2);
  border: 1px solid var(--control-border);
  white-space: nowrap;
  transition: background 0.12s ease, border-color 0.12s ease, color 0.12s ease;
}

button:hover:not(:disabled) {
  background: var(--surface-3);
  border-color: var(--control-border-hover);
  color: var(--text);
}

button:disabled {
  opacity: 0.45;
  cursor: not-allowed;
}

button.small {
  height: 28px;
  min-height: 28px;
  padding: 0 8px;
  font-size: 11.5px;
  gap: 4px;
}

/* Secondary neutral aliases (solid green/amber abolished per [D-3304]) */
button.subtle,
button.ok,
button.warn {
  background: var(--surface-2);
  border-color: var(--control-border);
  color: var(--text-sub);
}

button.subtle:hover:not(:disabled),
button.ok:hover:not(:disabled),
button.warn:hover:not(:disabled) {
  background: var(--surface-3);
  border-color: var(--control-border-hover);
  color: var(--text);
}

/* Primary action (max 1 per active view/dialog, 0 in topbar) */
button.primary {
  background: var(--accent);
  border-color: var(--accent);
  color: var(--on-accent);
  font-weight: 600;
}

button.primary:hover:not(:disabled) {
  background: var(--accent-hover);
  border-color: var(--accent-hover);
  color: var(--on-accent);
}

/* Ghost & Danger-Ghost (neutral at rest; danger-ghost shifts to high-contrast danger tokens on hover for 3:1 boundary/bg and 4.5:1 text) */
button.ghost {
  background: transparent;
  border-color: transparent;
  color: var(--muted);
}

button.ghost:hover:not(:disabled) {
  background: var(--surface-hover);
  border-color: transparent;
  color: var(--text);
}

button.danger-ghost,
.card-quick-delete,
.lane-clear-btn {
  background: transparent;
  border-color: transparent;
  color: var(--muted);
}

button.danger-ghost:hover:not(:disabled),
.card-quick-delete:hover:not(:disabled),
.lane-clear-btn:hover:not(:disabled) {
  background: var(--danger-ghost-hover-bg);
  border-color: var(--danger-border);
  color: var(--danger-ghost-hover-text);
}

/* Solid .danger class reserved strictly for final delete confirmation modal (#btn-delete-confirm); danger-ghost uses hover-only tokens above */
button.danger {
  background: var(--danger);
  border-color: var(--danger);
  color: var(--on-danger);
  font-weight: 600;
}

button.danger:hover:not(:disabled) {
  background: var(--danger-hover);
  border-color: var(--danger-hover);
  color: var(--on-danger);
}

button.warn-pill {
  background: var(--warn-soft);
  border-color: var(--warn-border);
  color: var(--warn-text);
}

button.warn-pill:hover:not(:disabled) {
  background: var(--warn-hover);
  border-color: var(--warn-border-hover);
  color: var(--warn-text);
}

.num-narrow {
  width: 64px;
  text-align: right;
}

/* Slim 44px Topbar ([D-3305], [D-3306], [D-3307]) */
header.topbar {
  height: 44px;
  min-height: 44px;
  max-height: 44px;
  padding: 0 12px;
  display: flex;
  align-items: center;
  flex-wrap: nowrap;
  gap: 8px;
  background: var(--surface);
  border-bottom: 1px solid var(--border);
  flex-shrink: 0;
  overflow: hidden;
}

.brand {
  font-weight: 600;
  font-size: 13px;
  color: var(--text);
  display: inline-flex;
  align-items: center;
  gap: 6px;
  white-space: nowrap;
  flex-shrink: 0;
}

.mode-badge {
  font-size: 11px;
  font-weight: 600;
  height: 22px;
  padding: 0 8px;
  border-radius: 999px;
  background: var(--surface-3);
  color: var(--text-sub);
  display: inline-flex;
  align-items: center;
  white-space: nowrap;
  flex-shrink: 0;
}

.mode-badge.bot {
  background: var(--accent-soft);
  color: var(--accent-text);
}

.mode-badge.bootstrap {
  background: var(--warn-soft);
  color: var(--warn-text);
}

.cwd-bar,
.topbar-controls {
  display: flex;
  align-items: center;
  gap: 6px;
  flex-wrap: nowrap;
  min-width: 0;
}

.cwd-bar {
  flex: 0 1 auto;
  overflow: hidden;
}

.topbar-controls {
  flex-shrink: 0;
}

.ctrl-label {
  display: inline-flex;
  align-items: center;
  gap: 4px;
  font-size: 11.5px;
  color: var(--muted);
  white-space: nowrap;
  flex-shrink: 0;
}

.meta-pill {
  font-size: 11px;
  height: 24px;
  padding: 0 8px;
  border-radius: 4px;
  border: none;
  background: var(--surface-2);
  color: var(--muted);
  display: inline-flex;
  align-items: center;
  max-width: 200px;
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.cwd-pill {
  color: var(--text-sub);
  max-width: 220px;
  cursor: pointer;
}

.cwd-pill:hover,
.bothome-pill:hover {
  background: var(--surface-3);
  color: var(--text);
}

.bothome-pill {
  color: var(--text-sub);
  max-width: 180px;
  cursor: pointer;
}

#change-pill {
  max-width: 130px;
}

.perm-indicator-btn {
  color: var(--warn-text);
  background: var(--warn-soft);
}

.perm-indicator-btn:hover:not(:disabled) {
  background: var(--warn-hover);
  color: var(--warn-text);
}

.perm-count-badge {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  min-width: 18px;
  height: 18px;
  padding: 0 5px;
  border-radius: 999px;
  background: var(--warn);
  color: var(--on-warn);
  font-size: 10.5px;
  font-weight: 700;
}

.pane-tabs {
  display: inline-flex;
  align-items: center;
  gap: 2px;
  background: var(--bg);
  padding: 2px;
  border-radius: 6px;
  border: 1px solid var(--border);
  flex-shrink: 0;
}

.pane-tabs button {
  height: 24px;
  min-height: 24px;
  background: transparent;
  border: 1px solid transparent;
  padding: 0 8px;
  font-size: 11.5px;
  color: var(--muted);
  border-radius: 4px;
}

.pane-tabs button:hover:not(:disabled) {
  background: var(--surface-hover);
  border-color: var(--control-border);
  color: var(--text);
}

.pane-tabs button.active {
  background: var(--surface-3);
  border-color: var(--focus-ring);
  color: var(--text);
  font-weight: 600;
}

.pane-tabs button.active:hover:not(:disabled) {
  background: var(--surface-3);
  border-color: var(--focus-ring);
  color: var(--text);
}

.settings-open-btn {
  flex-shrink: 0;
}

/* Fixed Bottom-Right Toast with Top-Layer Popover Reset ([D-3306].1) */
.toast-bar {
  display: none;
  position: fixed;
  inset: auto 16px 16px auto;
  right: 16px;
  bottom: 16px;
  z-index: 900;
  margin: 0;
  padding: 8px 12px;
  max-width: min(420px, calc(100vw - 32px));
  border-radius: 6px;
  font-size: 12px;
  border: 1px solid var(--border-strong);
  background: var(--surface-2);
  color: var(--text);
  box-shadow: var(--shadow-sm);
}

.toast-bar.visible,
.toast-bar:popover-open {
  display: block;
  position: fixed;
  inset: auto 16px 16px auto;
  right: 16px;
  bottom: 16px;
  margin: 0;
}

.toast-bar.error {
  border-color: var(--danger);
  background: var(--surface-2);
  color: var(--danger-text);
}

.toast-bar.ok {
  border-color: var(--border-strong);
  background: var(--surface-2);
  color: var(--text);
}

/* Fixed Bottom-Right Floating Permission Drawer ([D-3306].2) */
.perm-banner {
  display: none;
  position: fixed;
  right: 16px;
  bottom: 60px;
  z-index: 850;
  width: min(400px, calc(100vw - 32px));
  max-height: min(55vh, 440px);
  padding: 0;
  margin: 0;
  flex-direction: column;
  background: var(--surface);
  border: 1px solid var(--border-strong);
  border-radius: 8px;
  box-shadow: var(--shadow-md);
  overflow: hidden;
}

.perm-banner.visible {
  display: flex;
}

.perm-floating-head {
  height: 36px;
  min-height: 36px;
  padding: 0 12px;
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  background: var(--surface-2);
  border-bottom: 1px solid var(--border);
  font-size: 12px;
  color: var(--warn-text);
  flex-shrink: 0;
}

.perm-floating-body {
  padding: 8px;
  display: flex;
  flex-direction: column;
  gap: 8px;
  overflow-y: auto;
  max-height: calc(min(55vh, 440px) - 36px);
}

.perm-banner.is-collapsed .perm-floating-body {
  display: none;
}

.perm-banner.is-collapsed .perm-floating-head {
  border-bottom: none;
}

.perm-box {
  background: var(--surface-2);
  border: 1px solid var(--border);
  border-left: 3px solid var(--warn);
  border-radius: 6px;
  padding: 8px 10px;
  display: flex;
  flex-direction: column;
  gap: 6px;
}

.perm-title {
  font-weight: 600;
  font-size: 12px;
  color: var(--warn-text);
}

.perm-reason {
  font-size: 11.5px;
  color: var(--text-sub);
  word-break: break-word;
}

.dialog-perm-jump {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding: 6px 10px;
  margin-bottom: 8px;
  border-radius: 6px;
  background: var(--warn-soft);
  color: var(--warn-text);
  font-size: 12px;
}

/* Full-Bleed 1px Split 3-Pane Workbench ([D-3305].1 & .4) */
main#workbench-layout.workbench {
  flex: 1;
  display: grid;
  grid-template-columns: 240px minmax(360px, 1.05fr) minmax(480px, 1.45fr);
  gap: 0;
  padding: 0;
  min-height: 0;
  overflow: hidden;
}

main#workbench-layout.workbench.single-pane {
  grid-template-columns: 1fr;
}

.pane {
  background: var(--surface);
  border: none;
  border-radius: 0;
  border-right: 1px solid var(--border);
  display: flex;
  flex-direction: column;
  min-height: 0;
  overflow: hidden;
}

#pane-right-workspace,
main#workbench-layout.workbench.single-pane .pane {
  border-right: none;
}

/* Strictly Aligned 40px Pane Headers across Left / Center / Right ([D-3305].4) */
.pane-header {
  height: 40px;
  min-height: 40px;
  max-height: 40px;
  padding: 0 12px;
  border-bottom: 1px solid var(--border);
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  flex-wrap: nowrap;
  background: var(--surface);
  flex-shrink: 0;
  overflow: hidden;
}

.pane-header button,
#single-chat-header button,
.kanban-toolbar button,
header.topbar button {
  flex-shrink: 0;
  white-space: nowrap;
}

.pane-title {
  font-weight: 600;
  font-size: 12.5px;
  color: var(--text);
  white-space: nowrap;
}

.pane-body,
.left-body,
.chat-body,
.right-body {
  padding: 0;
  gap: 0;
  display: flex;
  flex-direction: column;
  flex: 1;
  min-height: 0;
  overflow: hidden;
}

/* Left Pane: Flat Bot List & Monogram Avatars ([D-3301], [D-3304], [D-3305]) */
.bot-list {
  flex: 1;
  overflow-y: auto;
  display: flex;
  flex-direction: column;
  gap: 0;
  min-height: 0;
}

.left-footer {
  padding: 8px 12px;
  border-top: 1px solid var(--border);
  flex-shrink: 0;
}

.bot-list-item {
  position: relative;
  display: flex;
  flex-direction: column;
  gap: 4px;
  padding: 8px 12px;
  border: none;
  border-bottom: 1px solid var(--border);
  border-radius: 0;
  background: transparent;
  cursor: pointer;
  transition: background 0.12s ease;
}

.bot-list-item:hover {
  background: var(--surface-hover);
}

.bot-list-item.is-selected {
  background: var(--surface-2);
  box-shadow: inset 2px 0 0 var(--accent);
}

.bot-item-top {
  display: flex;
  align-items: center;
  gap: 8px;
}

.bot-item-edit-btn {
  height: 24px;
  min-height: 24px;
  padding: 0 6px;
  font-size: 11px;
  flex-shrink: 0;
}

.avatar-chip {
  width: 28px;
  height: 28px;
  border-radius: 6px;
  background: var(--surface-3);
  border: 1px solid var(--border);
  display: inline-flex;
  align-items: center;
  justify-content: center;
  font-size: 11px;
  font-weight: 600;
  letter-spacing: 0.03em;
  color: var(--text-sub);
  flex-shrink: 0;
  overflow: hidden;
}

.avatar-chip.small {
  width: 22px;
  height: 22px;
  font-size: 10px;
}

.avatar-chip.large {
  width: 40px;
  height: 40px;
  font-size: 14px;
}

.avatar-chip img {
  width: 100%;
  height: 100%;
  object-fit: cover;
}

.bot-item-meta {
  flex: 1;
  min-width: 0;
  display: flex;
  flex-direction: column;
  gap: 1px;
}

.bot-item-name {
  font-weight: 600;
  font-size: 12.5px;
  color: var(--text);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.bot-item-handle {
  font-size: 11px;
  color: var(--muted);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.bot-item-model {
  font-size: 10.5px;
  color: var(--muted);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.bot-indicators-row {
  display: flex;
  flex-wrap: wrap;
  gap: 4px;
  align-items: center;
}

.selected-badge {
  font-size: 10px;
  font-weight: 600;
  padding: 1px 6px;
  border-radius: 4px;
  border: none;
  background: var(--accent-soft);
  color: var(--accent-text);
}

/* Status Dots & Activity Pills ([D-3301], [D-3303], [D-3305]) */
.status-dot,
.pulse-dot {
  width: 6px;
  height: 6px;
  border-radius: 50%;
  display: inline-block;
  flex-shrink: 0;
  background: currentColor;
}

.pulse-dot {
  animation: pulseDot 1.2s ease-in-out infinite;
}

@keyframes pulseDot {
  0%, 100% {
    opacity: 1;
    transform: scale(1);
  }
  50% {
    opacity: 0.35;
    transform: scale(0.75);
  }
}

.activity-pill {
  display: inline-flex;
  align-items: center;
  gap: 4px;
  font-size: 10px;
  font-weight: 600;
  padding: 1px 6px;
  border-radius: 4px;
  border: none;
}

.activity-speaking {
  background: var(--ok-soft);
  color: var(--ok-text);
}

.activity-speaking .pulse-dot {
  background: var(--ok-text);
}

.activity-checking {
  background: var(--warn-soft);
  color: var(--warn-text);
}

.activity-checking .pulse-dot {
  background: var(--warn-text);
}

.activity-working {
  background: var(--accent-soft);
  color: var(--accent-text);
}

.activity-reflecting {
  background: var(--surface-3);
  color: var(--text-sub);
}

.activity-tool {
  background: var(--accent-soft);
  color: var(--accent-text);
}

.activity-tool .pulse-dot {
  background: var(--accent-text);
}

.activity-subprocess {
  background: var(--warn-soft);
  color: var(--warn-text);
}

.activity-subprocess .pulse-dot {
  background: var(--warn-text);
}

/* Center Pane: Achromatic Single / Group Chat ([D-3303], [D-3305], [D-3306]) */
#pane-center-chat[data-chat-mode="single"],
#pane-center-chat[data-chat-mode="group"] {
  background: var(--surface);
  box-shadow: none;
}

.chat-mode-tabs {
  display: flex;
  align-items: center;
  gap: 4px;
  flex-wrap: nowrap;
}

.mode-tab {
  height: 28px;
  min-height: 28px;
  background: transparent;
  border: 1px solid transparent;
  color: var(--muted);
  padding: 0 10px;
  font-size: 12px;
  border-radius: 6px;
}

.mode-tab:not(.active):hover:not(:disabled) {
  background: var(--surface-hover);
  border-color: var(--control-border);
  color: var(--text);
}

.mode-tab.active,
.mode-tab.active:hover:not(:disabled) {
  background: var(--surface-3);
  border-color: var(--focus-ring);
  color: var(--text);
  font-weight: 600;
}

/* 40px 1-Row Fixed Single Chat Subbar (top: 84px, bottom: 124px) ([D-3305].4, [D-3306].3) */
#single-chat-header.chat-subbar {
  height: 40px;
  min-height: 40px;
  max-height: 40px;
  padding: 0 12px;
  border-bottom: 1px solid var(--border);
  background: var(--surface);
  display: flex;
  align-items: center;
  gap: 8px;
  flex-wrap: nowrap;
  flex-shrink: 0;
  overflow: hidden;
}

.single-target-info {
  display: flex;
  flex-direction: row;
  align-items: center;
  gap: 8px;
  flex: 1;
  min-width: 0;
  overflow: hidden;
}

#single-chat-target-name {
  flex-shrink: 0;
  white-space: nowrap;
  font-size: 12.5px;
  color: var(--text);
}

#single-chat-target-meta {
  flex: 1;
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  cursor: pointer;
  color: var(--muted);
  font-size: 11.5px;
}

#single-chat-target-meta:hover {
  color: var(--text);
  text-decoration: underline;
}

.bootstrap-banner {
  display: none;
  padding: 8px 12px;
  border-bottom: 1px solid var(--border);
  background: var(--warn-soft);
  color: var(--warn-text);
  font-size: 12px;
  line-height: 1.45;
  flex-shrink: 0;
}

.bootstrap-banner.visible {
  display: block;
}

.mode-a-notice {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding: 8px 12px;
  border-bottom: 1px solid var(--border);
  background: var(--surface-2);
  color: var(--text-sub);
  font-size: 12px;
  flex-shrink: 0;
}

.stream-list {
  flex: 1;
  overflow-y: auto;
  display: flex;
  flex-direction: column;
  gap: 0;
  min-height: 80px;
}

#chat-stream {
  padding: 0;
}

#chat-stream > .muted-text {
  padding: 12px;
}

.compact-list {
  max-height: 240px;
  min-height: 48px;
}

.msg-item {
  background: transparent;
  border: none;
  border-bottom: 1px solid var(--border);
  border-radius: 0;
  padding: 8px 12px;
  display: flex;
  flex-direction: column;
  gap: 4px;
  transition: background 0.12s ease;
}

.msg-item:hover {
  background: var(--surface-hover);
}

.msg-item.user {
  box-shadow: inset 2px 0 0 var(--accent);
}

.msg-item.bot {
  box-shadow: none;
}

.msg-item.system {
  font-size: 12px;
  color: var(--text-sub);
}

.msg-item.event {
  font-size: 11.5px;
}

.msg-head {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 6px;
  font-size: 11px;
  color: var(--muted);
}

.msg-head strong {
  color: var(--text);
}

.msg-body {
  white-space: pre-wrap;
  word-break: break-word;
  font-size: 12.5px;
  line-height: 1.5;
  color: var(--text);
}

/* Inline Task Notification Card in Chat */
.chat-task-notify-card {
  background: var(--surface-2);
  border: none;
  border-bottom: 1px solid var(--border);
  border-left: 3px solid var(--accent);
  border-radius: 0;
  padding: 10px 12px;
  display: flex;
  flex-direction: column;
  gap: 6px;
}

.chat-task-notify-card.state-done {
  border-left-color: var(--ok);
}

.chat-task-notify-card.state-review {
  border-left-color: var(--accent);
}

.chat-task-notify-card.state-blocked {
  border-left-color: var(--warn);
}

.chat-task-notify-card.state-failed {
  border-left-color: var(--danger);
}

.notify-header {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 6px;
  flex-wrap: wrap;
}

.notify-inline-form {
  display: flex;
  flex-direction: column;
  gap: 6px;
  padding-top: 6px;
  border-top: 1px solid var(--border);
}

.notify-review-quote {
  margin: 4px 0;
  padding: 6px 10px;
  border-left: 2px solid var(--border-strong);
  background: var(--surface-3);
  color: var(--text-sub);
  font-size: 12px;
  white-space: pre-wrap;
  word-break: break-word;
}

.group-controls-bar {
  display: flex;
  align-items: center;
  gap: 8px;
  flex-wrap: nowrap;
  height: 36px;
  min-height: 36px;
  padding: 0 12px;
  border-top: 1px solid var(--border);
  background: var(--surface-2);
  flex-shrink: 0;
  overflow-x: auto;
  scrollbar-width: none;
}

.group-controls-bar select,
.group-controls-bar input {
  height: 28px;
}

/* Permanent 28px Chat Status Footer ([D-3306].4) */
#chat-activity-bar.chat-activity-bar {
  height: 28px;
  min-height: 28px;
  max-height: 28px;
  padding: 0 12px;
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  border-top: 1px solid var(--border);
  background: var(--surface);
  color: var(--muted);
  font-size: 11.5px;
  flex-shrink: 0;
  overflow: hidden;
}

#chat-activity-status {
  flex: 1;
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.chat-model-shortcut {
  height: 22px;
  min-height: 22px;
  padding: 0 6px;
  font-size: 11px;
  flex-shrink: 0;
}

.chat-form {
  border-top: 1px solid var(--border);
  padding: 8px 12px;
  display: flex;
  flex-direction: column;
  gap: 8px;
  background: var(--surface);
  flex-shrink: 0;
}

.chat-controls {
  display: flex;
  gap: 6px;
  align-items: center;
  flex-wrap: wrap;
}

.chat-attachment-bar {
  display: flex;
  flex-direction: column;
  gap: 4px;
}

.chat-attachment-row {
  display: flex;
  align-items: center;
  gap: 8px;
  flex-wrap: wrap;
}

.chat-attachment-preview {
  display: flex;
  gap: 6px;
  flex-wrap: wrap;
}

.chat-attachment-item {
  display: flex;
  align-items: center;
  gap: 4px;
  border: 1px solid var(--border);
  border-radius: 6px;
  padding: 2px 6px;
  background: var(--surface-2);
}

.chat-attachment-thumb {
  width: 48px;
  height: 48px;
  object-fit: cover;
  border-radius: 4px;
}

.chat-attachment-remove {
  height: 22px;
  min-height: 22px;
  padding: 0 6px;
  background: transparent;
  border: 1px solid var(--border);
  border-radius: 4px;
  cursor: pointer;
}

.chat-form.is-dragover {
  outline: 1px dashed var(--accent);
}

.chat-attachment-chips {
  display: flex;
  gap: 4px;
  flex-wrap: wrap;
  margin-top: 2px;
}

.chat-attachment-chip {
  font-size: 11px;
  color: var(--muted);
  background: var(--surface-2);
  border-radius: 4px;
  padding: 1px 6px;
}

/* Right Pane: 4 Practical Tabs ([D-3305].4, [D-3307].1) */
.right-tabs {
  display: flex;
  align-items: center;
  gap: 4px;
  flex-wrap: nowrap;
  width: 100%;
  overflow: hidden;
}

.rtab {
  position: relative;
  height: 28px;
  min-height: 28px;
  background: transparent;
  border: 1px solid transparent;
  color: var(--muted);
  padding: 0 10px;
  font-size: 12px;
  border-radius: 6px;
  display: inline-flex;
  align-items: center;
  gap: 6px;
  flex-shrink: 0;
}

.rtab:not(.active):hover:not(:disabled) {
  background: var(--surface-hover);
  border-color: var(--control-border);
  color: var(--text);
}

.rtab.active,
.rtab.active:hover:not(:disabled) {
  background: var(--surface-3);
  border-color: var(--focus-ring);
  color: var(--text);
  font-weight: 600;
}

.tab-unread-dot {
  display: none;
  width: 6px;
  height: 6px;
  border-radius: 50%;
  background: var(--accent-text);
}

.tab-unread-dot.visible {
  display: inline-block;
}

.rtab-panel {
  position: relative;
  display: flex;
  flex-direction: column;
  gap: 0;
  flex: 1;
  min-height: 0;
  overflow: hidden;
}

#rtab-panel-growth,
#rtab-panel-logs {
  overflow-y: auto;
}

/* Kanban: 40px Fixed 1-Row Toolbar & 6-Column Borderless Lanes ([D-3305], [D-3306]) */
.kanban-toolbar {
  height: 40px;
  min-height: 40px;
  max-height: 40px;
  padding: 0 12px;
  border-bottom: 1px solid var(--border);
  background: var(--surface);
  display: flex;
  align-items: center;
  gap: 6px;
  flex-wrap: nowrap;
  flex-shrink: 0;
  overflow-x: auto;
  overflow-y: hidden;
  scrollbar-width: none;
}

.kanban-toolbar::-webkit-scrollbar {
  display: none;
}

.kanban-toolbar select {
  height: 28px;
  max-width: 120px;
  text-overflow: ellipsis;
}

#board-exception-filter {
  max-width: 100px;
}

/* Non-Shifting Kanban Error Overlay ([D-3306].5) */
#kanban-error-banner.kanban-error-banner {
  position: absolute;
  top: 48px;
  left: 12px;
  right: 12px;
  z-index: 30;
  margin: 0;
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  background: var(--surface-2);
  border: 1px solid var(--danger);
  color: var(--danger-text);
  box-shadow: var(--shadow-sm);
}

#kanban-lanes.kanban-lanes {
  display: flex;
  flex-direction: row;
  flex-wrap: nowrap;
  overflow-x: auto;
  gap: 8px;
  padding: 12px;
  flex: 1;
  min-height: 0;
  align-items: stretch;
}

.lane {
  flex: 0 0 228px;
  display: flex;
  flex-direction: column;
  background: var(--surface-2);
  border: none;
  box-shadow: none;
  border-radius: 8px;
  min-height: 0;
  overflow: hidden;
}

.lane.lane-blocked {
  border: none;
  box-shadow: none;
}

.lane-header {
  height: 36px;
  min-height: 36px;
  padding: 0 10px;
  border-bottom: 1px solid var(--border);
  display: flex;
  align-items: center;
  justify-content: space-between;
  font-weight: 600;
  font-size: 12px;
  color: var(--text-sub);
  flex-shrink: 0;
}

.lane.lane-blocked .lane-header {
  background: var(--warn-soft);
  color: var(--warn-text);
  border-bottom-color: var(--warn-border-subtle);
}

.lane-header-actions {
  display: inline-flex;
  align-items: center;
  gap: 6px;
}

.lane-clear-btn {
  height: 22px;
  min-height: 22px;
  padding: 0 6px;
  font-size: 10.5px;
}

.lane-count {
  font-size: 11px;
  padding: 1px 6px;
  border-radius: 999px;
  border: none;
  background: var(--surface-3);
  color: var(--muted);
}

.lane-body {
  flex: 1;
  overflow-y: auto;
  padding: 8px;
  display: flex;
  flex-direction: column;
  gap: 8px;
  min-height: 0;
}

.kanban-card {
  background: var(--surface);
  border: 1px solid var(--border);
  border-radius: 6px;
  padding: 8px 10px;
  display: flex;
  flex-direction: column;
  gap: 6px;
  cursor: pointer;
  transition: background 0.12s ease, border-color 0.12s ease;
}

.kanban-card:hover {
  background: var(--surface-hover);
  border-color: var(--border-strong);
}

.kanban-card.drag-over {
  border-color: var(--accent);
  border-style: dashed;
}

.kanban-card.bulk-selected {
  border-color: var(--accent);
  background: var(--accent-soft);
}

.card-bulk-row {
  display: flex;
  align-items: center;
  gap: 6px;
  font-size: 11px;
  color: var(--muted);
}

.card-quick-delete {
  height: 24px;
  min-height: 24px;
  padding: 0 6px;
  font-size: 11px;
}

.delete-target-list {
  margin: 8px 0;
  padding: 4px 0;
  list-style: none;
  max-height: 160px;
  overflow-y: auto;
  background: var(--surface-2);
  border: 1px solid var(--border);
  border-radius: 6px;
  font-size: 11.5px;
  color: var(--text);
}

.delete-target-list li {
  padding: 4px 10px;
  border-bottom: 1px solid var(--border);
  word-break: break-word;
}

.delete-target-list li:last-child {
  border-bottom: none;
}

.delete-target-list li:hover {
  background: var(--surface-hover);
}

.force-highlight {
  padding: 6px 8px;
  border-radius: 6px;
  border: 1px solid var(--warn-border);
  background: var(--warn-soft);
}

.card-title {
  font-weight: 600;
  font-size: 12.5px;
  color: var(--text);
  word-break: break-word;
}

.card-sub {
  font-size: 11.5px;
  color: var(--muted);
  word-break: break-word;
}

.badge-row {
  display: flex;
  flex-wrap: wrap;
  gap: 4px;
  align-items: center;
}

/* Borderless Semantic & Neutral Badges ([D-3303], [D-3305].2) */
.badge {
  font-size: 10.5px;
  font-weight: 600;
  padding: 1px 6px;
  border-radius: 4px;
  border: none;
  background: var(--surface-3);
  color: var(--muted);
  display: inline-flex;
  align-items: center;
  gap: 4px;
}

.badge.subtle,
.badge.purple,
.badge.integ-empty,
.badge.ws-archived {
  background: var(--surface-3);
  color: var(--text-sub);
}

.badge.needs-input,
.badge.blocked,
.badge.step-limit,
.badge.dep-wait {
  background: var(--warn-soft);
  color: var(--warn-text);
}

.badge.conflict,
.badge.failed,
.badge.integ-conflict,
.badge.integ-failed {
  background: var(--danger-soft);
  color: var(--danger-text);
}

.badge.ok,
.badge.integ-ok,
.badge.integ-squashed {
  background: var(--ok-soft);
  color: var(--ok-text);
}

.badge.accent,
.badge.integ-running {
  background: var(--accent-soft);
  color: var(--accent-text);
}

.card-actions {
  display: flex;
  flex-wrap: wrap;
  gap: 6px;
  align-items: center;
}

.card-reorder-row {
  display: flex;
  gap: 4px;
  align-items: center;
  padding-top: 6px;
  border-top: 1px solid var(--border);
}

.card-reorder-row button {
  height: 24px;
  min-height: 24px;
  padding: 0 6px;
  font-size: 11px;
}

.card-live-tool {
  display: flex;
  align-items: center;
  gap: 6px;
  font-size: 11px;
  color: var(--accent-text);
  background: var(--accent-soft);
  border-radius: 4px;
  padding: 3px 6px;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.card-review-summary {
  color: var(--text-sub);
}

.card-model-footer {
  font-size: 10.5px;
  color: var(--muted);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

/* Shared Notes, Growth, Logs & Constrained Max-Width ([D-3305].3) */
.shared-board-wrap {
  display: flex;
  flex-direction: column;
  gap: 8px;
  padding: 12px;
  flex: 1;
  min-height: 0;
  overflow: hidden;
}

.growth-wrap,
.logs-wrap {
  display: flex;
  flex-direction: column;
  gap: 0;
  padding: 8px 16px 16px 16px;
  max-width: 960px;
  width: 100%;
}

.logs-wrap {
  flex: 1;
  min-height: 0;
}

.profiles-wrap {
  display: flex;
  flex-direction: column;
  gap: 12px;
}

.sb-toolbar {
  display: flex;
  align-items: center;
  gap: 8px;
  flex-wrap: wrap;
  flex-shrink: 0;
}

.sb-toolbar select {
  height: 28px;
}

.sb-title-input {
  flex: 1;
  min-width: 140px;
  height: 28px !important;
}

.subtab-row {
  display: flex;
  gap: 4px;
  flex-wrap: wrap;
}

.subtab-row button.active {
  background: var(--accent-soft);
  border-color: var(--accent);
  color: var(--accent-text);
}

/* Bottom-Right Non-Obstructing Shared Board External Update Overlay ([D-3306].5) */
#shared-board-external-banner.external-update-banner {
  position: absolute;
  right: 16px;
  bottom: 16px;
  top: auto;
  z-index: 30;
  max-width: min(460px, calc(100% - 32px));
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding: 8px 12px;
  border-radius: 6px;
  border: 1px solid var(--warn-border-strong);
  background: var(--surface-2);
  color: var(--warn-text);
  font-size: 12px;
  box-shadow: var(--shadow-sm);
}

.sb-workspace {
  flex: 1;
  min-height: 0;
  display: grid;
  gap: 8px;
}

.sb-workspace.mode-split {
  grid-template-columns: 1fr 1fr;
}

.sb-workspace.mode-edit {
  grid-template-columns: 1fr;
}

.sb-workspace.mode-edit .sb-preview {
  display: none;
}

.sb-workspace.mode-preview {
  grid-template-columns: 1fr;
}

.sb-workspace.mode-preview .sb-editor {
  display: none;
}

.sb-editor {
  width: 100%;
  height: 100%;
  min-height: 220px;
  font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace;
  font-size: 12px;
  line-height: 1.5;
  resize: none;
}

.sb-preview {
  overflow-y: auto;
  padding: 12px;
  border: 1px solid var(--border);
  border-radius: 6px;
  background: var(--bg);
  min-height: 220px;
}

/* Safe Markdown Rendered Styles */
.md-body {
  font-size: 12.5px;
  line-height: 1.6;
  color: var(--text);
  word-break: break-word;
}

.md-body h1,
.md-body h2,
.md-body h3,
.md-body h4,
.md-body h5,
.md-body h6 {
  margin: 12px 0 6px 0;
  color: var(--text);
  border-bottom: 1px solid var(--border);
  padding-bottom: 4px;
}

.md-body h1 {
  font-size: 16px;
}

.md-body h2 {
  font-size: 14.5px;
}

.md-body h3 {
  font-size: 13.5px;
  border-bottom: none;
}

.md-body p {
  margin: 0 0 8px 0;
}

.md-body ul,
.md-body ol {
  margin: 0 0 8px 0;
  padding-left: 20px;
}

.md-body li {
  margin: 2px 0;
}

.md-body hr {
  border: none;
  border-top: 1px solid var(--border);
  margin: 12px 0;
}

.md-body code {
  font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace;
  font-size: 11.5px;
  background: var(--surface-3);
  padding: 1px 4px;
  border-radius: 4px;
}

.md-code {
  background: var(--bg);
  border: 1px solid var(--border);
  border-radius: 6px;
  padding: 8px 12px;
  overflow-x: auto;
  margin: 8px 0;
}

.md-code code {
  background: transparent;
  padding: 0;
  font-size: 11.5px;
}

.md-code-lang {
  display: inline-block;
  font-size: 10px;
  color: var(--muted);
  margin-bottom: 4px;
}

.md-quote {
  margin: 8px 0;
  padding: 6px 12px;
  border-left: 2px solid var(--border-strong);
  background: var(--surface-2);
  color: var(--text-sub);
}

.md-table {
  width: 100%;
  border-collapse: collapse;
  margin: 8px 0;
  font-size: 12px;
}

.md-table th,
.md-table td {
  border-bottom: 1px solid var(--border);
  padding: 6px 8px;
  text-align: left;
}

.md-table th {
  background: var(--surface-2);
  color: var(--text-sub);
  font-weight: 600;
}

.md-table tbody tr:hover {
  background: var(--surface-hover);
}

.md-body a {
  color: var(--accent-text);
  text-decoration: underline;
}

.md-check {
  margin-right: 6px;
}

/* Flat Sections & Tables ([D-3304].2, [D-3305].2) */
.section-box {
  background: transparent;
  border: none;
  border-bottom: 1px solid var(--border);
  border-radius: 0;
  padding: 12px 0;
  display: flex;
  flex-direction: column;
  gap: 8px;
}

.section-box:last-child {
  border-bottom: none;
}

.flex-grow-box {
  flex: 1;
  min-height: 200px;
}

.section-title {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  flex-wrap: wrap;
  font-weight: 600;
  font-size: 13px;
  color: var(--text);
}

.section-subtitle {
  font-size: 11.5px;
  font-weight: 600;
  color: var(--muted);
  margin-top: 4px;
}

.growth-table-wrap {
  overflow-x: auto;
}

.growth-table {
  width: 100%;
  border-collapse: collapse;
  font-size: 12px;
}

.growth-table th,
.growth-table td {
  border-bottom: 1px solid var(--border);
  padding: 6px 8px;
  text-align: left;
}

.growth-table th {
  color: var(--muted);
  font-weight: 600;
  font-size: 11px;
  background: var(--surface-2);
}

.growth-table tbody tr:hover {
  background: var(--surface-hover);
}

/* Profile Form Elements */
.profile-form {
  display: flex;
  flex-direction: column;
  gap: 12px;
}

.icon-picker-row {
  display: flex;
  align-items: center;
  gap: 8px;
  flex-wrap: wrap;
}

.icon-preset-grid {
  display: flex;
  gap: 4px;
  flex-wrap: wrap;
}

.icon-preset-btn {
  height: 28px;
  min-height: 28px;
  padding: 0 8px;
  font-size: 11px;
  background: var(--surface-2);
  border: 1px solid var(--border);
}

.icon-preset-btn.active {
  border-color: var(--accent);
  background: var(--accent-soft);
  color: var(--accent-text);
}

.file-upload-btn {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  height: 28px;
  padding: 0 10px;
  border-radius: 6px;
  border: 1px solid var(--border);
  background: var(--surface-2);
  color: var(--text-sub);
  cursor: pointer;
  font-size: 11.5px;
  font-weight: 500;
}

.file-upload-btn:hover {
  background: var(--surface-3);
  border-color: var(--control-border-hover);
  color: var(--text);
}

.pf-md-section {
  display: flex;
  flex-direction: column;
  gap: 8px;
}

.pf-md-preview {
  min-height: 160px;
  max-height: 300px;
  overflow-y: auto;
  padding: 10px 12px;
  border: 1px solid var(--border);
  border-radius: 6px;
  background: var(--bg);
}

/* Forms & 2-Tier Width Dialogs ([D-3305].3, [D-3307].2) */
.form-grid {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 12px;
}

.form-row {
  display: flex;
  flex-direction: column;
  gap: 4px;
}

.form-row.full {
  grid-column: 1 / -1;
}

.form-row label {
  font-size: 11.5px;
  color: var(--muted);
}

.checkbox-label {
  display: inline-flex;
  align-items: center;
  gap: 8px;
  font-size: 12px;
  color: var(--text) !important;
  cursor: pointer;
}

.input-with-btn {
  display: flex;
  gap: 8px;
  align-items: center;
}

.input-with-btn input,
.input-with-btn select {
  flex: 1;
  min-width: 0;
}

.pill-row {
  display: flex;
  flex-wrap: wrap;
  gap: 6px;
}

dialog.wb-dialog {
  background: var(--surface);
  color: var(--text);
  border: 1px solid var(--border-strong);
  border-radius: 8px;
  padding: 16px;
  width: min(520px, 92vw);
  max-width: 92vw;
  max-height: 90vh;
  overflow-y: auto;
  box-shadow: var(--shadow-lg);
}

dialog.wb-dialog.wide-dialog {
  width: min(840px, 94vw);
  max-width: 94vw;
}

dialog.wb-dialog::backdrop {
  background: var(--backdrop);
}

dialog.wb-dialog h3 {
  margin: 0 0 12px 0;
  font-size: 15px;
  font-weight: 600;
}

/* Integrated Settings Dialog (Left Sidebar Nav + 4 Panels) ([D-3307].2) */
dialog.wb-dialog.settings-dialog {
  padding: 0;
  overflow: hidden;
}

dialog.wb-dialog.settings-dialog[open] {
  display: flex;
  flex-direction: column;
  height: min(680px, 88vh);
}

.settings-header {
  height: 44px;
  min-height: 44px;
  padding: 0 16px;
  border-bottom: 1px solid var(--border);
  display: flex;
  align-items: center;
  gap: 8px;
  flex-shrink: 0;
}

.settings-header h3 {
  margin: 0;
  font-size: 14px;
}

.settings-body {
  flex: 1;
  min-height: 0;
  display: grid;
  grid-template-columns: 180px minmax(0, 1fr);
  overflow: hidden;
}

.settings-nav {
  border-right: 1px solid var(--border);
  background: var(--bg);
  padding: 8px;
  display: flex;
  flex-direction: column;
  gap: 4px;
  overflow-y: auto;
}

.settings-nav-btn {
  width: 100%;
  height: 32px;
  padding: 0 10px;
  border: none;
  border-radius: 6px;
  background: transparent;
  color: var(--muted);
  justify-content: flex-start;
  text-align: left;
  font-size: 12.5px;
  font-weight: 500;
}

.settings-nav-btn:hover:not(:disabled) {
  background: var(--surface-hover);
  border-color: transparent;
  color: var(--text);
}

.settings-nav-btn.active {
  background: var(--surface-3);
  color: var(--text);
  font-weight: 600;
  box-shadow: inset 2px 0 0 var(--focus-ring);
}

.settings-panels {
  flex: 1;
  min-height: 0;
  overflow-y: auto;
  padding: 16px 20px;
}

.settings-panel-inner {
  max-width: 960px;
  width: 100%;
  display: flex;
  flex-direction: column;
  gap: 12px;
}

.settings-section-heading {
  margin: 0;
  font-size: 13.5px;
  font-weight: 600;
  color: var(--text);
}

.dialog-footer {
  margin-top: 12px;
  padding-top: 12px;
  border-top: 1px solid var(--border);
}

.dialog-error {
  margin-top: 8px;
  padding: 8px 10px;
  border-radius: 6px;
  border: 1px solid var(--danger);
  background: var(--danger-soft);
  color: var(--danger-text);
  font-size: 12px;
}

.dir-browser {
  max-height: 200px;
  overflow-y: auto;
  border: 1px solid var(--border);
  border-radius: 6px;
  background: var(--bg);
  display: flex;
  flex-direction: column;
}

.dir-entry {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding: 6px 10px;
  border-bottom: 1px solid var(--border);
  cursor: pointer;
  font-size: 12px;
}

.dir-entry:last-child {
  border-bottom: none;
}

.dir-entry:hover {
  background: var(--surface-hover);
}

.governance-section {
  margin-top: 12px;
  padding-top: 12px;
  border-top: 1px solid var(--border);
  display: flex;
  flex-direction: column;
  gap: 8px;
}

.detail-grid {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 4px 12px;
  font-size: 11.5px;
  background: var(--surface-2);
  padding: 8px 10px;
  border-radius: 6px;
}

.budget-meter {
  display: flex;
  flex-direction: column;
  gap: 4px;
  font-size: 11.5px;
}

.needs-input-box {
  padding: 10px 12px;
  border-radius: 6px;
  border-left: 3px solid var(--warn);
  background: var(--surface-2);
  display: flex;
  flex-direction: column;
  gap: 8px;
}

.code-viewer {
  background: var(--bg);
  border: 1px solid var(--border);
  border-radius: 6px;
  padding: 10px 12px;
  font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace;
  font-size: 11.5px;
  white-space: pre-wrap;
  word-break: break-word;
  overflow-y: auto;
  margin: 0;
}

.diff-viewer-pre {
  min-height: 200px;
  max-height: 60vh;
}

/* Decomposition Preview Dialog */
.dec-summary {
  padding: 8px 10px;
  border-radius: 6px;
  background: var(--surface-2);
  font-size: 12px;
  margin-bottom: 10px;
  white-space: pre-wrap;
}

.dec-items-list {
  display: flex;
  flex-direction: column;
  gap: 8px;
  max-height: 48vh;
  overflow-y: auto;
  margin-bottom: 10px;
}

.dec-item-card {
  background: var(--surface-2);
  border: 1px solid var(--border);
  border-radius: 6px;
  padding: 8px 10px;
  display: flex;
  flex-direction: column;
  gap: 6px;
  transition: background 0.12s ease, border-color 0.12s ease;
}

.dec-item-card:hover {
  background: var(--surface-hover);
  border-color: var(--border-strong);
}

/* 3-Choice Approval Policy Switch & Model Resolution Badges ([D-4205]) */
.approval-policy-group {
  display: inline-flex;
  align-items: stretch;
  border: 1px solid var(--border);
  border-radius: 6px;
  overflow: hidden;
  background: var(--surface-2);
  width: fit-content;
}

.approval-policy-btn {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  height: 32px;
  min-width: 76px;
  padding: 0 14px;
  border: 0;
  border-right: 1px solid var(--border);
  border-radius: 0;
  background: transparent;
  color: var(--text-sub);
  font-size: 12px;
  font-weight: 500;
  cursor: pointer;
  transition: background 0.12s ease, color 0.12s ease;
}

.approval-policy-btn:last-child {
  border-right: 0;
}

.approval-policy-btn:hover:not(:disabled) {
  background: var(--surface-hover);
  color: var(--text);
}

.approval-policy-btn.is-selected {
  background: var(--surface-3);
  color: var(--text);
  font-weight: 600;
  box-shadow: inset 0 -2px 0 var(--focus-ring);
}

.approval-policy-btn[data-policy="allow_once"].is-selected {
  background: var(--warn-soft);
  color: var(--warn-text);
  box-shadow: inset 0 -2px 0 var(--warn-border-strong);
}

.approval-policy-btn:disabled {
  opacity: 0.45;
  cursor: not-allowed;
}

.approval-mode-hint {
  margin-top: 4px;
  font-size: 11px;
  line-height: 1.4;
}

.auto-approve-btn {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  height: 32px;
  padding: 0 12px;
  font-size: 12px;
  border-radius: 6px;
  border: 1px solid var(--control-border);
  background: var(--surface-2);
  color: var(--text-sub);
}

.auto-approve-btn.is-on {
  background: var(--warn-soft);
  border-color: var(--warn-border-strong);
  color: var(--warn-text);
}

.model-reason-badge {
  font-size: 11px;
  max-width: 180px;
  flex-shrink: 0;
}

.model-reason-badge.is-warn {
  background: var(--danger-soft);
  color: var(--danger-text);
}

.effective-models-preview {
  background: var(--surface-2);
  border-radius: 6px;
  padding: 8px 10px;
  display: flex;
  flex-direction: column;
  gap: 4px;
  font-size: 11.5px;
}

.preview-model-row {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 6px;
}

.discussion-section {
  display: flex;
  flex-direction: column;
  gap: 6px;
  margin-top: 4px;
}

.discussion-list {
  display: flex;
  flex-direction: column;
  max-height: 220px;
  overflow-y: auto;
  border: 1px solid var(--border);
  border-radius: 6px;
  background: var(--bg);
}

.discussion-entry {
  padding: 8px 10px;
  border: none;
  border-bottom: 1px solid var(--border);
  border-radius: 0;
  background: transparent;
  display: flex;
  flex-direction: column;
  gap: 4px;
}

.discussion-entry:last-child {
  border-bottom: none;
}

.discussion-entry:hover {
  background: var(--surface-hover);
}

.discussion-entry-head {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 6px;
  font-size: 11px;
}

.discussion-entry-body {
  font-size: 12px;
  white-space: pre-wrap;
  word-break: break-word;
  color: var(--text);
}

.dep-checkbox-list {
  display: flex;
  flex-direction: column;
  gap: 2px;
  max-height: 120px;
  overflow-y: auto;
  padding: 4px;
  border: 1px solid var(--border);
  border-radius: 6px;
  background: var(--bg);
}

.dep-checkbox-item {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  padding: 4px 6px;
  border-radius: 4px;
  font-size: 11.5px;
  color: var(--text);
  cursor: pointer;
}

.dep-checkbox-item:hover {
  background: var(--surface-hover);
}

/* Appearance theme selector inside #spanel-runtime (REQ-02 / D-002) */
.settings-subsection {
  margin-top: 8px;
  padding-top: 12px;
  border-top: 1px solid var(--border);
  display: flex;
  flex-direction: column;
  gap: 8px;
}

.theme-fieldset {
  margin: 0;
  padding: 10px 12px;
  border: 1px solid var(--border);
  border-radius: 6px;
  background: var(--surface-2);
}

.theme-fieldset legend {
  padding: 0 4px;
}

.theme-radio-group {
  display: flex;
  flex-wrap: wrap;
  gap: 8px;
}

.theme-radio-option {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  min-height: 32px;
  padding: 4px 12px;
  border: 1px solid var(--control-border);
  border-radius: 6px;
  background: var(--surface);
  color: var(--text);
  font-size: 12px;
  cursor: pointer;
  transition: background 0.12s ease, border-color 0.12s ease;
}

.theme-radio-option:hover {
  background: var(--surface-hover);
}

.theme-radio-option:has(input[type="radio"]:checked) {
  background: var(--surface-3);
  border-color: var(--focus-ring);
  color: var(--text);
  font-weight: 600;
}

.theme-radio-option input[type="radio"]:checked {
  accent-color: var(--focus-ring);
}

.theme-radio-option:has(input[type="radio"]:focus-visible) {
  outline: 2px solid var(--focus-ring);
  outline-offset: 2px;
}

.theme-radio-option input[type="radio"] {
  margin: 0;
}''';

/// Embedded Vanilla ES2022 JS bundle for the self-contained 3-pane Bot & Kanban Workbench UI ([D-918], [D-1325], [D-1326]).
/// Strictly contains zero external network URLs and enforces safe DOM rendering / XSS escaping.
const String kanbanUiScript = r'''
(() => {
const meta = document.querySelector('meta[name="csrf-token"]');
const csrfToken = meta ? meta.getAttribute('content') : '';

let state = {
  session: {},
  cards: [],
  processes: [],
  pendingPermissions: [],
  queuedRuns: [],
  mode: 'mode_a',
  botMode: false,
  botHome: null,
  needsBootstrap: false,
  personas: [],
  growthSummary: null,
  boardStatus: null,
  recentWorkspaces: [],
  activeGroupChat: false,
  permissionPolicy: 'interactive',
  autoApprove: false,
  decisionApproval: {
    available: false,
    unavailableReason: null,
    model: null
  },
  runtimeSettings: {
    chatMaxStepsPerTurn: 64,
    kanbanMaxStepsPerTurn: 200,
    minAllowedStepsPerTurn: 1,
    maxAllowedStepsPerTurn: 1000,
    cliExplicitModel: null,
    startupFallbackModel: null,
    defaultModelId: 'local-ollama/gemma4:12b'
  }
};

let selectedPersonaId = 'default';
let activeChatMode = 'single'; // 'single' | 'group'
let activeRightTab = 'kanban'; // 'kanban' | 'shared-board' | 'growth' | 'logs'
let activeSettingsTab = 'workspace'; // 'workspace' | 'runtime' | 'profiles' | 'system'
let activePaneMode = 'all'; // 'all' | 'left' | 'center' | 'right'
let activeWorkspaceFilter = 'all'; // 'current' | 'all'
let activeExceptionFilter = 'all';

let permDrawerCollapsed = false;
let lastPendingPermCount = 0;

let inspectedPersona = null;
let loadedPersonaInspectorId = null;
let personaInspectorStale = true;
let growthTimelineStale = true;
let growthStatusStale = true;
let sharedBoardsStale = true;

let growthData = { commits: [], conflictPendingJobs: [], sharedSkillProposals: [] };
let growthStatusData = { personas: [], recentJobs: [] };

let sharedBoardsList = [];
let activeSharedBoardId = null;
let activeSharedBoard = null;
let sharedBoardViewMode = 'split'; // 'edit' | 'preview' | 'split'
let sharedBoardDirty = false;
let pendingExternalBoardUpdate = null;

let profileEditorIsNew = false;
let profileEditorIcon = '';
let profileEditorActiveFile = 'SOUL.md';
let profileEditorMdPreview = false;
let profileFileDrafts = {
  'SOUL.md': '',
  'AGENTS.md': '',
  'MEMORY.md': '',
  'WORKSPACE.md': ''
};

let editingCardId = '';
let cardEditorMode = 'create'; // 'create' | 'edit'
let editingTaskId = '';
let currentDecomposePreview = null;
let wsBrowserTarget = 'cwd'; // 'cwd' | 'botHome'
let wsBrowserCurrentPath = '';
let wsBrowserParentPath = null;

let groupTurnCurrent = 0;
let groupTurnMax = 6;
let groupChatRunning = false;

let stateOnlyRefreshTimer = null;
let stateOnlyRefreshPromise = null;

const timelinesByStreamKey = new Map();
const streamingBubbleByKey = new Map();
const activityByPersona = new Map();
const activeToolsByCardId = new Map();
const activeReviewCardIds = new Set();
const continuingCardIds = new Set();
const unifiedEventLogs = [];
const unreadRightTabs = new Set();
const VALID_RIGHT_TABS = new Set(['kanban', 'shared-board', 'growth', 'logs']);

const ICON_PRESETS = [
  { value: 'preset:lead', label: 'Lead', glyph: 'LD' },
  { value: 'preset:architect', label: 'Architect', glyph: 'AR' },
  { value: 'preset:coder', label: 'Coder', glyph: 'CD' },
  { value: 'preset:reviewer', label: 'Reviewer', glyph: 'RV' },
  { value: 'preset:tester', label: 'Tester', glyph: 'TS' },
  { value: 'preset:security', label: 'Security', glyph: 'SC' },
  { value: 'preset:docs', label: 'Docs', glyph: 'DC' }
];

// Image attachment limits mirror the daemon contract
// (`InlineImageIngestor` in packages/agent_drivers: maxImagesPerTurn = 4,
// maxDecodedBytesPerImage = 5242880, maxTotalDecodedBytesPerTurn = 12582912).
// The browser cannot import the Dart package, so the numbers are restated
// here and must stay in sync with it.
const CHAT_ATTACHMENT_MAX_COUNT = 4;
const CHAT_ATTACHMENT_MAX_BYTES = 5242880;
const CHAT_ATTACHMENT_MAX_TOTAL_BYTES = 12582912;
const CHAT_ATTACHMENT_MIME_BY_EXT = {
  png: 'image/png', jpg: 'image/jpeg', jpeg: 'image/jpeg', webp: 'image/webp'
};
// Pending (pre-send) attachments: { key, name, size, mimeType, dataUrl }.
const pendingChatAttachments = [];
// In-flight FileReader counters to enforce limits synchronously across multi-select / rapid drops.
let pendingChatAttachmentReadCount = 0;
let pendingChatAttachmentReadBytes = 0;

function resolveChatAttachmentMimeType(file) {
  const declared = String((file && file.type) || '').trim().toLowerCase();
  if (declared === 'image/png' || declared === 'image/jpeg' || declared === 'image/webp') {
    return declared;
  }
  const name = String((file && file.name) || '').toLowerCase();
  const dot = name.lastIndexOf('.');
  const ext = dot >= 0 ? name.slice(dot + 1) : '';
  return CHAT_ATTACHMENT_MIME_BY_EXT[ext] || '';
}

function escapeHtml(raw) {
  return String(raw == null ? '' : raw)
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}

function _parseValidDate(isoOrDate) {
  if (isoOrDate == null || isoOrDate === '' || typeof isoOrDate === 'boolean') {
    return null;
  }
  if (isoOrDate instanceof Date) {
    return Number.isNaN(isoOrDate.getTime()) ? null : isoOrDate;
  }
  if (typeof isoOrDate === 'string' && !isoOrDate.trim()) {
    return null;
  }
  const d = new Date(isoOrDate);
  return Number.isNaN(d.getTime()) ? null : d;
}

function _pad2(n) {
  return String(n).padStart(2, '0');
}

function formatDateTime(isoOrDate) {
  const d = _parseValidDate(isoOrDate);
  if (!d) return '-';
  return (
    d.getFullYear() + '-' +
    _pad2(d.getMonth() + 1) + '-' +
    _pad2(d.getDate()) + ' ' +
    _pad2(d.getHours()) + ':' +
    _pad2(d.getMinutes())
  );
}

function formatTime(isoOrDate) {
  const d = _parseValidDate(isoOrDate);
  if (!d) return '-';
  return (
    _pad2(d.getHours()) + ':' +
    _pad2(d.getMinutes()) + ':' +
    _pad2(d.getSeconds())
  );
}

function formatNumber(value) {
  if (value == null || value === '' || typeof value === 'boolean') {
    return '-';
  }
  if (typeof value === 'string' && !value.trim()) {
    return '-';
  }
  const num = typeof value === 'number' ? value : Number(String(value).trim());
  if (!Number.isFinite(num)) {
    return '-';
  }
  const intVal = Math.trunc(num);
  if (intVal === 0) return '0';
  const sign = intVal < 0 ? '-' : '';
  const digits = String(Math.abs(intVal)).replace(/\B(?=(\d{3})+(?!\d))/g, ',');
  return sign + digits;
}

function formatBytes(bytes) {
  if (bytes == null || bytes === '' || typeof bytes === 'boolean') {
    return '-';
  }
  if (typeof bytes === 'string' && !bytes.trim()) {
    return '-';
  }
  const b = typeof bytes === 'number' ? bytes : Number(String(bytes).trim());
  if (!Number.isFinite(b) || b < 0) {
    return '-';
  }
  if (b < 1024) {
    return formatNumber(Math.trunc(b)) + ' B';
  }
  if (b < 1048576) {
    return (b / 1024).toFixed(1).replace(/\.0$/, '') + ' KB';
  }
  return (b / 1048576).toFixed(1).replace(/\.0$/, '') + ' MB';
}

function formatRatio(current, max) {
  const curStr = formatNumber(current == null ? 0 : current);
  const maxStr = (max == null || max === '-' || max === '') ? '-' : formatNumber(max);
  return curStr + ' / ' + maxStr;
}

function showToast(message, kind = 'ok') {
  const el = document.getElementById('toast-bar');
  if (!el) return;
  el.textContent = String(message || '');
  el.className = 'toast-bar visible ' + kind;
  if (typeof el.hidePopover === 'function') {
    try { el.hidePopover(); } catch (_) {}
  }
  if (typeof el.showPopover === 'function') {
    try { el.showPopover(); } catch (_) {}
  }
  clearTimeout(showToast._timer);
  showToast._timer = setTimeout(() => {
    el.className = 'toast-bar';
    if (typeof el.hidePopover === 'function') {
      try { el.hidePopover(); } catch (_) {}
    }
  }, 4500);
}

async function api(path, method = 'GET', body = null) {
  const opts = {
    method,
    headers: { 'X-CSRF-Token': csrfToken }
  };
  if (body !== null) {
    opts.headers['Content-Type'] = 'application/json';
    opts.body = JSON.stringify(body);
  }
  const res = await fetch(path, opts);
  const text = await res.text();
  let parsed = null;
  try {
    parsed = text ? JSON.parse(text) : {};
  } catch (_) {
    parsed = { error: text };
  }
  if (!res.ok) {
    let msg =
      (parsed && (parsed.reason ? (parsed.reason + ': ' + (parsed.error || '')) : parsed.error)) ||
      ('Status ' + res.status);
    const data = parsed && parsed.data;
    if (data && Array.isArray(data.unmetDependencyCardIds) && data.unmetDependencyCardIds.length > 0) {
      msg += ' [未完了の先行カード: ' + data.unmetDependencyCardIds.join(', ') + ']';
    }
    const err = new Error(msg);
    err.status = res.status;
    err.code = parsed && parsed.code;
    err.reason = parsed && parsed.reason;
    err.data = data || null;
    throw err;
  }
  return parsed;
}

function showKanbanErrorBanner(message) {
  const el = document.getElementById('kanban-error-banner');
  if (!el) return;
  const msgEl = document.getElementById('kanban-error-msg');
  if (msgEl) {
    msgEl.textContent = String(message || '');
  } else {
    el.textContent = String(message || '');
  }
  el.classList.remove('hidden');
}

function clearKanbanErrorBanner() {
  const el = document.getElementById('kanban-error-banner');
  if (!el) return;
  const msgEl = document.getElementById('kanban-error-msg');
  if (msgEl) {
    msgEl.textContent = '';
  } else {
    el.textContent = '';
  }
  el.classList.add('hidden');
}

const BOARD_ACTION_REASON_MESSAGES = {
  UNMET_CARD_DEPENDENCIES: '依存未充足により開始できません',
  INVALID_BOARD_TRANSITION: '現在の状態からは遷移できません',
  CARD_NOT_READY: 'カードが Ready 状態ではないため開始できません',
  CARD_HAS_CONFLICTS: '未解消のコンフリクトがあるため操作できません',
  CARD_ACTIVE: 'このカードは現在実行中です',
  CARD_IS_ACTIVE: 'このカードは現在実行中です',
  MISSING_ASSIGNEE_PERSONA: '担当ペルソナが未設定のため開始できません',
  MISSING_REVIEWER_PERSONA: '独立レビュアーが未設定のため実行できません',
  SEGREGATION_OF_DUTIES_VIOLATION: '職務分掌違反のため操作できません',
  CARD_NOT_FOUND: 'カードが見つかりません',
  CARD_NOT_IN_REVIEW: 'カードが Review 状態ではありません',
  CARD_REVIEW_ALREADY_ACTIVE: 'このカードは自動レビュー実行中です',
  CARD_NOT_AWAITING_INPUT: 'このカードは回答待ちではありません',
  EMPTY_REWORK_COMMENT: '差し戻し理由を入力してください',
  EMPTY_ANSWER: '回答を入力してください',
  CARD_ALREADY_EXISTS: '同じ ID のカードが既に存在します',
  INVALID_CARD_TITLE: 'カードタイトルが不正です',
  INVALID_CARD_ID: 'カード ID が不正です',
  INVALID_CARD_STATE: 'カード状態が不正です',
  INVALID_CARD_LIMITS: 'カード上限値が不正です',
  INVALID_CARD_BUDGET: 'カード予算が不正です',
  INVALID_ARGS: '入力内容が不正です'
};

function resolveBoardActionErrorMessage(err, opts) {
  const options = opts || {};
  const reason = (err && err.reason) ? String(err.reason) : '';
  const rawMessage = (err && err.message) ? String(err.message) : String(err || 'Unknown error');
  const cid = options.cardId ? (' (' + String(options.cardId) + ')') : '';
  if (reason && Object.prototype.hasOwnProperty.call(BOARD_ACTION_REASON_MESSAGES, reason)) {
    return BOARD_ACTION_REASON_MESSAGES[reason] + cid + ': ' + rawMessage;
  }
  if (reason) {
    return 'カード操作に失敗しました' + cid + ' (' + reason + '): ' + rawMessage;
  }
  return 'カード操作に失敗しました' + cid + ': ' + rawMessage;
}

function clearBubblesForStreamPrefix(prefix) {
  if (!prefix) return;
  for (const key of Array.from(streamingBubbleByKey.keys())) {
    if (String(key).startsWith(prefix)) {
      streamingBubbleByKey.delete(key);
    }
  }
}

function cardIdOf(card) {
  return (card && (card.cardId || card.taskId)) || '';
}

function canonicalLaneForCard(card, pendingPerms) {
  const rawState = String((card && card.state) || 'backlog').toLowerCase();
  if (rawState === 'done') return 'done';
  if (
    rawState === 'needs_input' ||
    rawState === 'blocked' ||
    rawState === 'conflict' ||
    rawState === 'failed' ||
    Boolean(card && card.hasConflicts)
  ) {
    return 'blocked';
  }
  if (rawState === 'review') return 'review';
  if (rawState === 'in_progress' || rawState === 'running' || Boolean(card && card.queued)) {
    return 'in_progress';
  }
  if (rawState === 'ready' || rawState === 'todo') return 'ready';
  if (rawState === 'backlog' || rawState === 'paused' || rawState === 'stopped') {
    return 'backlog';
  }
  const cid = cardIdOf(card);
  if (cid && (pendingPerms || []).some(p => p.taskId === cid)) {
    return 'review';
  }
  return 'backlog';
}

function compareCardsByPriority(a, b) {
  const sa = typeof a.sortOrder === 'number' ? a.sortOrder : Number.MAX_SAFE_INTEGER;
  const sb = typeof b.sortOrder === 'number' ? b.sortOrder : Number.MAX_SAFE_INTEGER;
  if (sa !== sb) return sa - sb;
  const ca = String(a.createdAtUtc || '');
  const cb = String(b.createdAtUtc || '');
  if (ca !== cb) return ca < cb ? -1 : 1;
  const ia = cardIdOf(a);
  const ib = cardIdOf(b);
  return ia < ib ? -1 : (ia > ib ? 1 : 0);
}

function normalizePathForCompare(p) {
  return String(p || '').trim().replace(/\\/g, '/').replace(/\/+$/, '').toLowerCase();
}

function matchesWorkspaceFilter(card) {
  if (activeWorkspaceFilter !== 'current') return true;
  const activeCwd = normalizePathForCompare(state && state.session && state.session.cwd);
  if (!activeCwd) return true;
  const cardDir = normalizePathForCompare(card && card.targetWorkspaceDir);
  if (!cardDir) return true;
  return cardDir === activeCwd;
}

function matchesExceptionFilter(card) {
  if (activeExceptionFilter === 'all') return true;
  const st = String((card && card.state) || '').toLowerCase();
  if (activeExceptionFilter === 'blocked_group') {
    return canonicalLaneForCard(card, state.pendingPermissions) === 'blocked';
  }
  if (activeExceptionFilter === 'conflict') {
    return st === 'conflict' || Boolean(card && card.hasConflicts);
  }
  return st === activeExceptionFilter;
}

function isCompleteCardPayload(card) {
  if (!card || typeof card !== 'object') return false;
  const id = cardIdOf(card);
  return Boolean(id) && typeof card.title === 'string' && typeof card.state === 'string';
}

function upsertCardInState(card) {
  const id = cardIdOf(card);
  if (!id) return;
  if (!Array.isArray(state.cards)) state.cards = [];
  const idx = state.cards.findIndex(c => cardIdOf(c) === id);
  if (idx >= 0) {
    state.cards[idx] = Object.assign({}, state.cards[idx], card);
  } else {
    state.cards.push(card);
  }
}

function removeCardFromState(cardId) {
  const id = String(cardId || '').trim();
  if (!id || !Array.isArray(state.cards)) return;
  state.cards = state.cards.filter(c => cardIdOf(c) !== id);
}

function shortCommitId(raw) {
  const s = String(raw || '').trim();
  if (!s) return '';
  return s.length > 8 ? s.slice(0, 8) : s;
}

function isPostApprovalIntegrationEscalation(card) {
  if (!card || typeof card !== 'object') return false;
  const st = String(card.rawState || card.state || '').toLowerCase();
  const integ = String(card.integrationStatus || 'not_integrated').toLowerCase();
  const diag = String(card.diagnosticReason || '');
  if (st === 'done') {
    return integ !== 'integrated' && integ !== 'skipped_empty';
  }
  if (st === 'conflict' || st === 'needs_input' || st === 'blocked') {
    return (
      integ === 'conflict' ||
      integ === 'failed' ||
      diag === 'MAINLINE_MERGE_CONFLICT' ||
      diag === 'MAINLINE_WORKING_COPY_CONFLICT' ||
      diag === 'MAINLINE_INTEGRATION_FAILED' ||
      diag === 'PLAN_FINALIZER_FAILED' ||
      diag === 'INTEGRATION_INTERRUPTED_ON_RESTART'
    );
  }
  return false;
}

function parsePlanAcceptanceHeader(card) {
  if (!card || typeof card !== 'object') return null;
  const sources = [card.acceptanceCriteria, card.description];
  const headerRe = /^Plan:\s*([^|\r\n]+?)\s*\|\s*Kind:\s*(plan|wp|acceptance|replan)\b/i;
  for (const src of sources) {
    if (typeof src !== 'string' || !src.trim()) continue;
    const lines = src.split(/\r?\n/);
    for (const line of lines) {
      const trimmed = line.trim();
      if (!trimmed) continue;
      const m = headerRe.exec(trimmed);
      if (!m) break;
      if (m[2].toLowerCase() !== 'acceptance') return null;
      let planDir = m[1].trim().replace(/\\/g, '/');
      if (planDir.startsWith('/workspace/')) planDir = planDir.slice('/workspace/'.length);
      if (planDir.startsWith('./')) planDir = planDir.slice(2);
      planDir = planDir.replace(/\/+$/, '');
      if (!planDir || planDir.includes('..') || /^[a-zA-Z]:/.test(planDir)) {
        return null;
      }
      return { planDir, kind: 'acceptance' };
    }
  }
  return null;
}

function formatIntegrationBadgeInfo(card) {
  if (!card || typeof card !== 'object') return null;
  const integ = String(card.integrationStatus || 'not_integrated').toLowerCase();
  if (integ === 'integrating') {
    return { label: '本流統合中', cls: 'integ-running' };
  }
  if (integ === 'integrated') {
    if (card.squashedCommitId) {
      return {
        label: 'Squash済 (' + shortCommitId(card.squashedCommitId) + ')',
        cls: 'integ-squashed'
      };
    }
    const shortId = shortCommitId(card.integratedCommitId);
    return {
      label: shortId ? ('本流統合済 (' + shortId + ')') : '本流統合済',
      cls: 'integ-ok'
    };
  }
  if (integ === 'skipped_empty') {
    return { label: '変更なし統合完', cls: 'integ-empty' };
  }
  if (integ === 'conflict') {
    const cnt = Array.isArray(card.conflictedFiles) ? card.conflictedFiles.length : 0;
    return { label: '本流競合 (' + formatNumber(cnt) + '件)', cls: 'integ-conflict' };
  }
  if (integ === 'failed') {
    return { label: '統合失敗', cls: 'integ-failed' };
  }
  return null;
}

function getPersonaActivity(personaId) {
  const key = String(personaId || 'default');
  let entry = activityByPersona.get(key);
  if (!entry) {
    entry = {
      speaking: false,
      checkingIntent: false,
      reflecting: false,
      runningCardIds: new Set(),
      activeTools: new Map(),
      spawnedChildCount: 0,
      lastContextId: ''
    };
    activityByPersona.set(key, entry);
  }
  return entry;
}

function clearPersonaChatActivity(personaId) {
  const act = getPersonaActivity(personaId);
  act.speaking = false;
  act.checkingIntent = false;
  act.spawnedChildCount = 0;
  for (const [tcId, info] of Array.from(act.activeTools.entries())) {
    if (!info || !String(info.contextId || '').startsWith('card:')) {
      act.activeTools.delete(tcId);
    }
  }
}

function clearAllGroupChatActivity() {
  for (const pid of Array.from(activityByPersona.keys())) {
    clearPersonaChatActivity(pid);
  }
  groupChatRunning = false;
  state.activeGroupChat = false;
}

function formatLayerLabel(layer) {
  switch (String(layer || '').trim()) {
    case 'turn_override':
      return 'カード個別指定';
    case 'session_selected':
      return 'GUI設定';
    case 'persona_preferred_model':
      return 'Profile優先';
    case 'persona_fallback_model':
      return 'Profile代替';
    case 'cli_explicit_model':
      return '--model';
    case 'startup_fallback_model':
      return '--default-model';
    case 'default_model':
      return '既定';
    case 'policy_blocked':
      return 'ポリシー制限';
    default:
      return String(layer || '').trim() || '既定';
  }
}

function resolveDefaultFallbackModelInfo() {
  const rs = (state && state.runtimeSettings) || {};
  if (rs.cliExplicitModel) {
    return { model: rs.cliExplicitModel, reasonLabel: formatLayerLabel('cli_explicit_model') };
  }
  if (rs.startupFallbackModel) {
    return { model: rs.startupFallbackModel, reasonLabel: formatLayerLabel('startup_fallback_model') };
  }
  const sess = (state && state.session) || {};
  if (sess.currentModel && !state.botMode) {
    return {
      model: sess.currentModel,
      reasonLabel: formatLayerLabel(sess.modelResolutionLayer || 'default_model')
    };
  }
  return {
    model: rs.defaultModelId || 'local-ollama/gemma4:12b',
    reasonLabel: formatLayerLabel('default_model')
  };
}

function resolvePredictedCardModels({ assignedModel, assigneePersonaId, reviewerPersonaId }) {
  const personas = Array.isArray(state && state.personas) ? state.personas : [];
  const trimmedAssigned = String(assignedModel || '').trim();
  const trimmedAssignee = String(assigneePersonaId || '').trim();
  const trimmedReviewer = String(reviewerPersonaId || '').trim();
  const fallbackInfo = resolveDefaultFallbackModelInfo();

  let executor;
  if (trimmedAssigned) {
    executor = {
      model: trimmedAssigned,
      reasonLabel: formatLayerLabel('turn_override'),
      warning: null
    };
  } else {
    const p = personas.find(item => item.personaId === (trimmedAssignee || 'default'));
    if (p) {
      const layer = p.baseModelResolutionLayer || p.modelResolutionLayer || p.effectiveModelLayer || 'default_model';
      executor = {
        model: p.baseEffectiveModel || p.effectiveModel || fallbackInfo.model,
        reasonLabel: formatLayerLabel(layer),
        warning: p.modelPolicyWarning || null
      };
    } else {
      executor = {
        model: fallbackInfo.model,
        reasonLabel: fallbackInfo.reasonLabel,
        warning: null
      };
    }
  }

  let reviewer;
  if (trimmedReviewer) {
    const rp = personas.find(item => item.personaId === trimmedReviewer);
    if (rp) {
      const layer = rp.baseModelResolutionLayer || rp.modelResolutionLayer || rp.effectiveModelLayer || 'default_model';
      reviewer = {
        model: rp.baseEffectiveModel || rp.effectiveModel || fallbackInfo.model,
        reasonLabel: formatLayerLabel(layer),
        warning: rp.modelPolicyWarning || null
      };
    } else {
      reviewer = {
        model: fallbackInfo.model,
        reasonLabel: fallbackInfo.reasonLabel,
        warning: null
      };
    }
  } else {
    reviewer = {
      model: '人間レビュー（自動レビュアー未設定）',
      reasonLabel: '',
      warning: null
    };
  }

  return { executor, reviewer };
}

function isStepLimitPausedCard(card) {
  if (!card || typeof card !== 'object') return false;
  const st = String(card.rawState || card.state || '').toLowerCase();
  if (st !== 'needs_input') return false;
  const pi = card.pendingInput;
  return Boolean(pi && pi.escalationReason === 'STEP_LIMIT_REACHED');
}

function syncActiveReviewCardIdsFromState() {
  activeReviewCardIds.clear();
  const list = state && state.boardStatus && Array.isArray(state.boardStatus.activeReviewCardIds)
    ? state.boardStatus.activeReviewCardIds
    : [];
  for (const id of list) {
    if (id) activeReviewCardIds.add(String(id));
  }
}

async function continuePausedCard(cardId, optionalAnswerText) {
  const cid = String(cardId || '').trim();
  if (!cid || continuingCardIds.has(cid)) return;
  continuingCardIds.add(cid);
  if (typeof renderKanbanBoard === 'function') renderKanbanBoard();
  try {
    const payload = { cardId: cid, continueRun: true };
    const extra = String(optionalAnswerText || '').trim();
    if (extra) payload.answerText = extra;
    await api('/api/board/answer', 'POST', payload);
    showToast('タスクを再開しました: ' + cid, 'ok');
    scheduleStateOnlyRefresh();
  } catch (err) {
    showToast('再開エラー: ' + err.message, 'error');
  } finally {
    continuingCardIds.delete(cid);
    if (typeof renderKanbanBoard === 'function') renderKanbanBoard();
  }
}

async function triggerManualBoardReview(cardId, reviewerPersonaId) {
  const cid = String(cardId || '').trim();
  if (!cid) return;
  try {
    const payload = { cardId: cid };
    if (reviewerPersonaId) payload.reviewerPersonaId = reviewerPersonaId;
    await api('/api/board/review', 'POST', payload);
    activeReviewCardIds.add(cid);
    showToast('自動レビューを起動しました: ' + cid, 'ok');
    if (typeof renderKanbanBoard === 'function') renderKanbanBoard();
    scheduleStateOnlyRefresh();
  } catch (err) {
    showToast('自動レビュー起動エラー: ' + err.message, 'error');
  }
}

async function retryIntegrateCardApi(cardId) {
  const cid = String(cardId || '').trim();
  if (!cid) throw new Error('cardId is required');
  return api('/api/board/retry_integrate', 'POST', { cardId: cid });
}

async function archiveCardApi(cardId, abandonChange = false) {
  const cid = String(cardId || '').trim();
  if (!cid) throw new Error('cardId is required');
  return api('/api/board/archive', 'POST', {
    cardId: cid,
    abandonChange: Boolean(abandonChange)
  });
}

async function deleteCardApi(cardId, abandonChange, force) {
  const cid = String(cardId || '').trim();
  if (!cid) throw new Error('cardId is required');
  const payload = { cardId: cid };
  if (typeof abandonChange === 'boolean') {
    payload.abandonChange = abandonChange;
  }
  if (typeof force === 'boolean') {
    payload.force = force;
  }
  return api('/api/board/delete', 'POST', payload);
}

async function batchDeleteCardsApi({ cardIds, states, abandonChange, force } = {}) {
  const payload = {};
  if (Array.isArray(cardIds) && cardIds.length > 0) {
    payload.cardIds = cardIds.map(id => String(id || '').trim()).filter(Boolean);
  }
  if (Array.isArray(states) && states.length > 0) {
    payload.states = states.map(s => String(s || '').trim()).filter(Boolean);
  }
  if ((!payload.cardIds || payload.cardIds.length === 0) &&
      (!payload.states || payload.states.length === 0)) {
    throw new Error('cardIds or states is required');
  }
  if (typeof abandonChange === 'boolean') {
    payload.abandonChange = abandonChange;
  }
  if (typeof force === 'boolean') {
    payload.force = force;
  }
  return api('/api/board/batch_delete', 'POST', payload);
}

async function planSquashApi({ planDir, cardId, message }) {
  const payload = {};
  if (planDir && String(planDir).trim()) payload.planDir = String(planDir).trim();
  if (cardId && String(cardId).trim()) payload.cardId = String(cardId).trim();
  if (message && String(message).trim()) payload.message = String(message).trim();
  return api('/api/board/plan_squash', 'POST', payload);
}

function countWorkingCardsForPersona(personaId) {
  const pid = String(personaId || '');
  if (!pid || !Array.isArray(state.cards)) return 0;
  let count = 0;
  for (const c of state.cards) {
    const st = String(c.state || '').toLowerCase();
    if (st === 'in_progress' || st === 'running' || c.queued) {
      if (c.assigneePersonaId === pid || c.reviewerPersonaId === pid) {
        count += 1;
      }
    }
  }
  return count;
}

function currentChatStreamKey() {
  if (activeChatMode === 'group') return 'chat:group';
  if (!state.botMode) return 'chat:direct:mode_a';
  return 'chat:direct:' + (selectedPersonaId || 'default');
}

function renderAvatarInto(containerEl, persona) {
  if (!containerEl) return;
  containerEl.replaceChildren();
  const icon = persona && typeof persona.icon === 'string' ? persona.icon.trim() : '';
  if (icon && /^data:image\/(png|jpeg|webp|gif);base64,[A-Za-z0-9+/=]+$/i.test(icon)) {
    const img = document.createElement('img');
    img.src = icon;
    img.alt = (persona && (persona.displayName || persona.personaId)) || 'icon';
    containerEl.appendChild(img);
    return;
  }
  const preset = ICON_PRESETS.find(p => p.value === icon);
  if (preset) {
    containerEl.textContent = preset.glyph;
    return;
  }
  if (icon && /^[A-Za-z0-9]{1,4}$/.test(icon)) {
    containerEl.textContent = icon.toUpperCase();
    return;
  }
  const rawLabel = String((persona && (persona.displayName || persona.personaId)) || 'AG')
    .replace(/^@+/, '')
    .trim();
  const fallback = rawLabel ? rawLabel.slice(0, 2).toUpperCase() : 'AG';
  containerEl.textContent = fallback || 'AG';
}

function markTabUnread(tabKey) {
  if (!VALID_RIGHT_TABS.has(tabKey)) return;
  if (activeRightTab === tabKey) return;
  unreadRightTabs.add(tabKey);
  const dot = document.querySelector('.tab-unread-dot[data-dot="' + tabKey + '"]');
  if (dot) dot.classList.add('visible');
}

function clearTabUnread(tabKey) {
  unreadRightTabs.delete(tabKey);
  const dot = document.querySelector('.tab-unread-dot[data-dot="' + tabKey + '"]');
  if (dot) dot.classList.remove('visible');
}

function selectRightTab(tabKey) {
  if (tabKey === 'profiles') {
    if (typeof openSettingsDialog === 'function') {
      openSettingsDialog('profiles');
    }
    return;
  }
  const nextTab = VALID_RIGHT_TABS.has(tabKey) ? tabKey : 'kanban';
  activeRightTab = nextTab;
  clearTabUnread(nextTab);
  document.querySelectorAll('.rtab').forEach(btn => {
    const isAct = btn.getAttribute('data-rtab') === nextTab;
    btn.classList.toggle('active', isAct);
    btn.setAttribute('aria-selected', isAct ? 'true' : 'false');
  });
  document.querySelectorAll('.rtab-panel').forEach(panel => {
    const isAct = panel.id === 'rtab-panel-' + nextTab;
    panel.classList.toggle('hidden', !isAct);
    panel.classList.toggle('active', isAct);
  });

  if (nextTab === 'shared-board' && state.botMode && sharedBoardsStale) {
    refreshSharedBoards({ force: false });
  } else if (nextTab === 'growth' && state.botMode) {
    if (growthStatusStale) refreshGrowthStatus({ force: false });
    if (growthTimelineStale) refreshGrowthTimeline({ force: false });
    if (personaInspectorStale) inspectSelectedPersona({ force: false });
  }
}

function applyPaneVisibility() {
  const layout = document.getElementById('workbench-layout');
  const pLeft = document.getElementById('pane-left-bots');
  const pCenter = document.getElementById('pane-center-chat');
  const pRight = document.getElementById('pane-right-workspace');
  if (!layout || !pLeft || !pCenter || !pRight) return;

  const isAll = activePaneMode === 'all';
  layout.classList.toggle('single-pane', !isAll);
  pLeft.classList.toggle('hidden', !isAll && activePaneMode !== 'left');
  pCenter.classList.toggle('hidden', !isAll && activePaneMode !== 'center');
  pRight.classList.toggle('hidden', !isAll && activePaneMode !== 'right');

  document.querySelectorAll('#pane-tabs button').forEach(btn => {
    btn.classList.toggle('active', btn.getAttribute('data-pane') === activePaneMode);
  });
}

function getCacheState() {
  return {
    selectedPersonaId,
    loadedPersonaInspectorId,
    personaInspectorStale,
    growthTimelineStale,
    growthStatusStale,
    sharedBoardsStale,
    activeChatMode,
    activeRightTab,
    activeSettingsTab,
    permDrawerCollapsed
  };
}

function pushUnifiedLog(category, title, detail) {
  unifiedEventLogs.push({
    category,
    title: String(title || ''),
    detail: String(detail || ''),
    timestamp: formatTime(new Date())
  });
  if (unifiedEventLogs.length > 400) {
    unifiedEventLogs.shift();
  }
  if (typeof renderLogsTab === 'function') {
    renderLogsTab();
  }
}

async function openDiffViewerDialog(cardId, title) {
  const dlg = document.getElementById('diff-viewer-dialog');
  const titleEl = document.getElementById('diff-viewer-title');
  const conflictsEl = document.getElementById('diff-viewer-conflicts');
  const contentEl = document.getElementById('diff-viewer-content');
  if (!dlg || !contentEl) return;
  if (titleEl) titleEl.textContent = 'jj diff — ' + (title || cardId || 'workspace');
  if (conflictsEl) {
    conflictsEl.textContent = '';
    conflictsEl.classList.add('hidden');
  }
  contentEl.textContent = '差分を読み込み中...';
  if (typeof dlg.showModal === 'function' && !dlg.open) {
    dlg.showModal();
  }
  try {
    const res = await api('/api/diff', 'POST', cardId ? { taskId: cardId } : {});
    contentEl.textContent = (res && res.diff) ? res.diff : '(変更差分なし)';
    if (conflictsEl && res && Array.isArray(res.conflictedFiles) && res.conflictedFiles.length > 0) {
      conflictsEl.textContent = '競合ファイル: ' + res.conflictedFiles.join(', ');
      conflictsEl.classList.remove('hidden');
    }
  } catch (err) {
    contentEl.textContent = '差分読込エラー: ' + err.message;
  }
}

function renderAll() {
  if (typeof renderHeader === 'function') renderHeader();
  if (typeof renderPermissions === 'function') renderPermissions();
  if (typeof renderLeftBotList === 'function') renderLeftBotList();
  if (typeof renderCenterChat === 'function') renderCenterChat();
  if (typeof renderKanbanBoard === 'function') renderKanbanBoard();
  if (typeof renderSharedBoardTab === 'function') renderSharedBoardTab();
  if (typeof renderProfilesTab === 'function') renderProfilesTab();
  if (typeof renderGrowthTab === 'function') renderGrowthTab();
  if (typeof renderLogsTab === 'function') renderLogsTab();
  applyPaneVisibility();
}

async function refreshStateOnly() {
  try {
    state = await api('/api/state', 'GET');
    if (state.botMode && Array.isArray(state.personas) && state.personas.length > 0) {
      const exists = state.personas.some(p => p.personaId === selectedPersonaId);
      if (!exists) {
        selectedPersonaId = state.personas[0].personaId || 'default';
      }
    } else if (!state.botMode) {
      selectedPersonaId = 'mode_a';
    }
    groupChatRunning = Boolean(state.activeGroupChat);
    syncActiveReviewCardIdsFromState();
    renderAll();
  } catch (err) {
    console.error(err);
  }
}

function scheduleStateOnlyRefresh() {
  if (stateOnlyRefreshTimer !== null) {
    return stateOnlyRefreshPromise;
  }
  stateOnlyRefreshPromise = new Promise((resolve) => {
    stateOnlyRefreshTimer = setTimeout(async () => {
      stateOnlyRefreshTimer = null;
      try {
        await refreshStateOnly();
      } finally {
        resolve();
      }
    }, 0);
  });
  return stateOnlyRefreshPromise;
}

async function refresh() {
  await refreshStateOnly();
  if (typeof refreshActiveChatHistory === 'function') {
    await refreshActiveChatHistory();
  }
  if (state.botMode) {
    personaInspectorStale = true;
    growthTimelineStale = true;
    growthStatusStale = true;
    sharedBoardsStale = true;
    const tasks = [];
    if (typeof inspectSelectedPersona === 'function') {
      tasks.push(inspectSelectedPersona({ force: true }));
    }
    if (typeof refreshGrowthTimeline === 'function') {
      tasks.push(refreshGrowthTimeline({ force: true }));
    }
    if (typeof refreshGrowthStatus === 'function') {
      tasks.push(refreshGrowthStatus({ force: true }));
    }
    if (typeof refreshSharedBoards === 'function') {
      tasks.push(refreshSharedBoards({ force: true }));
    }
    await Promise.all(tasks);
  }
}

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

// Topbar, Unified Settings Dialog (4 Sections), Floating Permissions Drawer,
// and Left Pane Bot Profile List ([D-3301]..[D-3307]).

const VALID_SETTINGS_TABS = ['workspace', 'runtime', 'profiles', 'system'];
const THEME_STORAGE_KEY = 'tsuka_kanban_theme';
const VALID_THEMES = ['dark', 'light'];
let currentTheme = 'dark';

function normalizeTheme(raw) {
  return VALID_THEMES.includes(raw) ? raw : null;
}

function readStoredTheme() {
  try {
    return normalizeTheme(window.localStorage.getItem(THEME_STORAGE_KEY));
  } catch (_) {
    return null;
  }
}

function persistTheme(theme) {
  try {
    window.localStorage.setItem(THEME_STORAGE_KEY, theme);
    return true;
  } catch (_) {
    return false;
  }
}

function syncThemeRadios(theme) {
  const normalized = normalizeTheme(theme) || 'dark';
  const radios = document.querySelectorAll('input[name="theme-choice"]');
  radios.forEach(radio => {
    radio.checked = radio.value === normalized;
  });
}

function applyTheme(theme) {
  const next = normalizeTheme(theme) || 'dark';
  currentTheme = next;
  if (document.documentElement) {
    document.documentElement.setAttribute('data-theme', next);
  }
  syncThemeRadios(next);
  return next;
}

function setTheme(theme) {
  const next = applyTheme(theme);
  persistTheme(next);
  return next;
}

function initTheme() {
  const initial = readStoredTheme() || 'dark';
  return applyTheme(initial);
}

function getCurrentTheme() {
  return currentTheme;
}

function formatShortCwd(fullPath) {
  const raw = String(fullPath || '').trim();
  if (!raw) return '-';
  const parts = raw.replace(/\\/g, '/').split('/').filter(Boolean);
  if (parts.length <= 2) return raw;
  return '.../' + parts.slice(-2).join('/');
}

function renderHeader() {
  const s = state.session || {};
  const modeBadge = document.getElementById('mode-badge');
  if (modeBadge) {
    if (state.botMode) {
      modeBadge.textContent = state.needsBootstrap ? '初期設定' : 'Bot 接続中';
      modeBadge.className = 'mode-badge ' + (state.needsBootstrap ? 'bootstrap' : 'bot');
    } else {
      modeBadge.textContent = 'Mode A';
      modeBadge.className = 'mode-badge';
    }
  }

  const cwdPill = document.getElementById('cwd-display-pill');
  if (cwdPill) {
    const cwdVal = s.cwd || '-';
    cwdPill.textContent = 'cwd: ' + formatShortCwd(cwdVal);
    cwdPill.setAttribute('title', cwdVal + ' (クリックして設定を開く)');
  }

  const changePill = document.getElementById('change-pill');
  if (changePill) {
    changePill.textContent = 'change: ' + (s.jjChangeId || '-');
  }

  const botHomePill = document.getElementById('bothome-pill');
  if (botHomePill) {
    if (state.botMode && state.botHome) {
      botHomePill.textContent = 'Bot Home: ' + formatShortCwd(state.botHome);
      botHomePill.setAttribute('title', state.botHome + ' (クリックして設定を開く)');
    } else {
      botHomePill.textContent = 'Bot Home: 未接続';
      botHomePill.setAttribute('title', 'Bot Home 未接続 (クリックして設定を開く)');
    }
  }

  // Model selector inside #spanel-runtime ([D-1516], [D-3307])
  const modelSel = document.getElementById('session-model');
  const reasonBadge = document.getElementById('session-model-reason-badge');
  if (modelSel) {
    const models = Array.isArray(s.availableModels) ? s.availableModels : [];
    modelSel.replaceChildren();

    if (activeChatMode === 'group' && state.botMode) {
      modelSel.disabled = true;
      const grpOpt = document.createElement('option');
      grpOpt.value = '';
      grpOpt.textContent = 'グループチャット（各プロファイル設定モデルを使用）';
      modelSel.appendChild(grpOpt);
      modelSel.value = '';
      if (reasonBadge) {
        reasonBadge.textContent = '各プロファイル設定';
        reasonBadge.className = 'meta-pill model-reason-badge';
        reasonBadge.setAttribute('title', 'グループチャットでは各プロファイルの設定モデルを使用します');
      }
    } else {
      modelSel.disabled = false;
      const personas = Array.isArray(state.personas) ? state.personas : [];
      const activePersona = state.botMode
        ? (personas.find(p => p.personaId === selectedPersonaId) || personas[0] || null)
        : null;
      const fallbackInfo = resolveDefaultFallbackModelInfo();
      const baseModel = activePersona
        ? (activePersona.baseEffectiveModel || activePersona.effectiveModel || fallbackInfo.model)
        : fallbackInfo.model;
      const baseLayer = activePersona
        ? (activePersona.baseModelResolutionLayer || activePersona.modelResolutionLayer || activePersona.effectiveModelLayer || 'default_model')
        : ((s.modelResolutionLayer && s.modelResolutionLayer !== 'session_selected') ? s.modelResolutionLayer : 'default_model');
      const sessionSelected = activePersona
        ? (activePersona.sessionSelectedModel || null)
        : (s.sessionSelectedModel || null);
      const directLayer = activePersona
        ? (activePersona.directChatModelResolutionLayer || (sessionSelected ? 'session_selected' : baseLayer))
        : (s.modelResolutionLayer || (sessionSelected ? 'session_selected' : baseLayer));
      const policyWarn = activePersona ? (activePersona.modelPolicyWarning || null) : null;

      const autoOpt = document.createElement('option');
      autoOpt.value = 'default';
      autoOpt.textContent = '自動（プロファイル／起動設定: ' + baseModel + ' [' + formatLayerLabel(baseLayer) + ']）';
      modelSel.appendChild(autoOpt);

      const seenValues = new Set(['default']);
      for (const m of models) {
        const val = m.value || m.id || '';
        if (!val || seenValues.has(val)) continue;
        seenValues.add(val);
        const opt = document.createElement('option');
        opt.value = val;
        opt.textContent = m.name || val;
        modelSel.appendChild(opt);
      }
      if (sessionSelected && !seenValues.has(sessionSelected)) {
        const extraOpt = document.createElement('option');
        extraOpt.value = sessionSelected;
        extraOpt.textContent = sessionSelected;
        modelSel.appendChild(extraOpt);
      }
      modelSel.value = sessionSelected || 'default';

      if (reasonBadge) {
        reasonBadge.textContent = policyWarn ? 'ポリシー制限' : formatLayerLabel(directLayer);
        reasonBadge.className = 'meta-pill model-reason-badge' + (policyWarn ? ' is-warn' : '');
        reasonBadge.setAttribute('title', policyWarn || ('解決階層: ' + directLayer));
      }
    }

    // Sync profile datalist options
    const dl = document.getElementById('pf-model-datalist');
    if (dl) {
      dl.replaceChildren();
      for (const m of models) {
        const opt = document.createElement('option');
        opt.value = m.value || m.id || '';
        dl.appendChild(opt);
      }
    }
  }

  // 3-choice approval policy segmented control ([D-4205])
  const currentPolicy = normalizeApprovalPolicy(state.permissionPolicy, state.autoApprove);
  const decisionInfo = (state.decisionApproval && typeof state.decisionApproval === 'object')
    ? state.decisionApproval
    : { available: false, unavailableReason: null, model: null };
  const decisionAvailable = Boolean(decisionInfo.available);
  const policyButtons = [
    { id: 'approval-mode-interactive', policy: 'interactive' },
    { id: 'approval-mode-decision', policy: 'decision' },
    { id: 'approval-mode-allow-once', policy: 'allow_once' }
  ];
  for (const item of policyButtons) {
    const btn = document.getElementById(item.id);
    if (!btn) continue;
    const isSelected = currentPolicy === item.policy;
    btn.setAttribute('aria-checked', isSelected ? 'true' : 'false');
    btn.classList.toggle('is-selected', isSelected);
    if (item.policy === 'decision') {
      btn.disabled = !decisionAvailable;
      btn.setAttribute('aria-disabled', decisionAvailable ? 'false' : 'true');
    }
  }
  const approvalHint = document.getElementById('approval-mode-hint');
  if (approvalHint) {
    if (!decisionAvailable) {
      approvalHint.textContent = 'AI判定を利用するには .agent_os/models.json に "decision" を設定してください';
    } else if (currentPolicy === 'decision') {
      const modelLabel = decisionInfo.model ? (' (' + decisionInfo.model + ')') : '';
      approvalHint.textContent = 'AI判定承認有効' + modelLabel + ' — 判定不能・不確実時は手動承認へフォールバックします';
    } else if (currentPolicy === 'allow_once') {
      approvalHint.textContent = '全自動承認 (allow_once) — すべてのツール実行を確認なしで許可します';
    } else {
      const modelHint = decisionInfo.model ? ('（AI判定モデル利用可能: ' + decisionInfo.model + '）') : '';
      approvalHint.textContent = '手動承認 — ツール実行ごとに確認プロンプトを表示します' + modelHint;
    }
  }

  // Topbar runtime summary pill button ([D-3307].3, [D-4205]: zero layout shift)
  const limitsBtn = document.getElementById('btn-runtime-limits');
  if (limitsBtn) {
    const rs = state.runtimeSettings || {};
    const chatMax = rs.chatMaxStepsPerTurn || 64;
    const kanbanMax = rs.kanbanMaxStepsPerTurn || 200;
    const policyLabel = currentPolicy === 'decision'
      ? 'AI判定承認'
      : (currentPolicy === 'allow_once' ? '全自動承認' : '手動承認');
    limitsBtn.textContent = policyLabel + ' · 上限 ' + formatNumber(chatMax) + ' / ' + formatNumber(kanbanMax);
  }

  // Reasoning effort selector ([D-1012])
  const effortSel = document.getElementById('session-reasoning-effort');
  if (effortSel) {
    const efforts = Array.isArray(s.availableReasoningEfforts) && s.availableReasoningEfforts.length > 0
      ? s.availableReasoningEfforts
      : [
          { value: 'default', name: 'Default' },
          { value: 'off', name: 'Off' },
          { value: 'low', name: 'Low' },
          { value: 'medium', name: 'Medium' },
          { value: 'high', name: 'High' },
          { value: 'max', name: 'Max' }
        ];
    const currentEffort = s.currentReasoningEffort || 'default';
    effortSel.replaceChildren();
    for (const ef of efforts) {
      const opt = document.createElement('option');
      opt.value = ef.value || '';
      opt.textContent = ef.name || ef.value || '';
      effortSel.appendChild(opt);
    }
    effortSel.value = currentEffort;
  }

  if (typeof renderChatStreamIndicator === 'function') {
    renderChatStreamIndicator();
  }
}

function normalizeApprovalPolicy(rawPolicy, autoApproveFlag) {
  const normalized = String(rawPolicy || '').trim().toLowerCase();
  if (normalized === 'decision') return 'decision';
  if (normalized === 'allow_once' || normalized === 'allow_always') return 'allow_once';
  if (normalized === 'interactive') return 'interactive';
  return autoApproveFlag ? 'allow_once' : 'interactive';
}

async function setApprovalPolicy(nextPolicy) {
  const normalized = normalizeApprovalPolicy(nextPolicy, false);
  if (normalized === 'decision') {
    const decisionInfo = (state.decisionApproval && typeof state.decisionApproval === 'object')
      ? state.decisionApproval
      : { available: false };
    if (!decisionInfo.available) {
      showToast('AI判定を利用するには .agent_os/models.json に "decision" を設定してください', 'error');
      renderHeader();
      return;
    }
  }
  try {
    const res = await api('/api/permissions/policy', 'POST', { policy: normalized });
    state.permissionPolicy = res.permissionPolicy || normalized;
    state.autoApprove = Boolean(res.autoApprove);
    if (res.decisionApproval && typeof res.decisionApproval === 'object') {
      state.decisionApproval = res.decisionApproval;
    }
    renderHeader();
    if (state.permissionPolicy === 'allow_once') {
      const resolved = typeof res.resolvedCount === 'number' ? res.resolvedCount : 0;
      showToast(
        resolved > 0
          ? ('全自動承認に切替（保留中 ' + formatNumber(resolved) + ' 件を即時承認しました）')
          : '全自動承認に切り替えました',
        'ok'
      );
    } else if (state.permissionPolicy === 'decision') {
      showToast('AI判定承認に切り替えました（判定不能時は手動承認へフォールバック）', 'ok');
    } else {
      showToast('手動承認モードに切り替えました', 'ok');
    }
    scheduleStateOnlyRefresh();
  } catch (err) {
    showToast('承認方式切替エラー: ' + err.message, 'error');
    renderHeader();
  }
}

function _syncRuntimeLimitsInputsFromState() {
  const rs = state.runtimeSettings || {};
  const chatInput = document.getElementById('input-chat-max-steps');
  const kanbanInput = document.getElementById('input-kanban-max-steps');
  const errEl = document.getElementById('runtime-limits-error');
  if (chatInput) chatInput.value = String(rs.chatMaxStepsPerTurn || 64);
  if (kanbanInput) kanbanInput.value = String(rs.kanbanMaxStepsPerTurn || 200);
  if (errEl) {
    errEl.textContent = '';
    errEl.classList.add('hidden');
  }
}

function _syncWorkspaceInputsFromState() {
  const cwdInput = document.getElementById('ws-cwd-input');
  const homeInput = document.getElementById('ws-bothome-input');
  const initJj = document.getElementById('ws-init-jj');
  const errEl = document.getElementById('ws-dialog-error');
  const recentEl = document.getElementById('ws-recent-list');

  if (cwdInput) cwdInput.value = (state.session && state.session.cwd) || '';
  if (homeInput) homeInput.value = state.botHome || '';
  if (initJj) initJj.checked = false;
  if (errEl) {
    errEl.textContent = '';
    errEl.classList.add('hidden');
  }

  if (recentEl) {
    recentEl.replaceChildren();
    const recents = Array.isArray(state.recentWorkspaces) ? state.recentWorkspaces : [];
    if (recents.length === 0) {
      const empty = document.createElement('span');
      empty.className = 'muted-text';
      empty.textContent = '(履歴なし)';
      recentEl.appendChild(empty);
    } else {
      for (const r of recents) {
        const pill = document.createElement('button');
        pill.type = 'button';
        pill.className = 'subtle small';
        pill.textContent = formatShortCwd(r);
        pill.setAttribute('title', r);
        pill.addEventListener('click', () => {
          if (cwdInput) cwdInput.value = r;
          browseWorkspacePath(r);
        });
        recentEl.appendChild(pill);
      }
    }
  }
}

async function openSettingsDialog(tabKey = 'workspace', options = {}) {
  const opts = (options && typeof options === 'object') ? options : {};
  const normalized = VALID_SETTINGS_TABS.includes(tabKey) ? tabKey : 'workspace';
  activeSettingsTab = normalized;

  for (const key of VALID_SETTINGS_TABS) {
    const navBtn = document.getElementById('snav-' + key);
    if (navBtn) {
      const isAct = key === normalized;
      navBtn.classList.toggle('active', isAct);
      navBtn.setAttribute('aria-selected', isAct ? 'true' : 'false');
    }
    const panel = document.getElementById('spanel-' + key);
    if (panel) {
      const isAct = key === normalized;
      panel.classList.toggle('hidden', !isAct);
      panel.classList.toggle('active', isAct);
    }
  }

  const wsErr = document.getElementById('ws-dialog-error');
  if (wsErr) {
    wsErr.textContent = '';
    wsErr.classList.add('hidden');
  }
  const rtErr = document.getElementById('runtime-limits-error');
  if (rtErr) {
    rtErr.textContent = '';
    rtErr.classList.add('hidden');
  }

  const dlg = document.getElementById('settings-dialog');
  if (dlg && typeof dlg.showModal === 'function' && !dlg.open) {
    dlg.showModal();
  }

  renderPermissions();

  if (normalized === 'workspace') {
    _syncWorkspaceInputsFromState();
    const target = opts.target === 'botHome' ? 'botHome' : 'cwd';
    setWsBrowserTarget(target);
    const startPath = (target === 'botHome' && state.botHome)
      ? state.botHome
      : ((state.session && state.session.cwd) || '');
    await browseWorkspacePath(startPath);
  } else if (normalized === 'runtime') {
    renderHeader();
    _syncRuntimeLimitsInputsFromState();
    syncThemeRadios(currentTheme);
  } else if (normalized === 'profiles') {
    if (opts.personaId) {
      await selectPersona(opts.personaId);
    }
    if (opts.newProfile === true) {
      if (typeof enterProfileNewMode === 'function') {
        enterProfileNewMode();
      }
    } else {
      if (state.botMode && typeof inspectSelectedPersona === 'function') {
        await inspectSelectedPersona({ force: false });
      }
      if (typeof renderProfilesTab === 'function') {
        renderProfilesTab();
      }
    }
  }
}

function openWorkspaceSwitchDialog(initialTarget) {
  return openSettingsDialog('workspace', { target: initialTarget || 'cwd' });
}

function openRuntimeLimitsDialog() {
  return openSettingsDialog('runtime');
}

async function saveRuntimeLimitsDialog() {
  const chatRaw = (document.getElementById('input-chat-max-steps')?.value || '').trim();
  const kanbanRaw = (document.getElementById('input-kanban-max-steps')?.value || '').trim();
  const errEl = document.getElementById('runtime-limits-error');
  const chatVal = Number(chatRaw);
  const kanbanVal = Number(kanbanRaw);

  if (!Number.isInteger(chatVal) || chatVal < 1 || chatVal > 1000 ||
      !Number.isInteger(kanbanVal) || kanbanVal < 1 || kanbanVal > 1000) {
    if (errEl) {
      errEl.textContent = '1〜1,000 の整数を入力してください。';
      errEl.classList.remove('hidden');
    }
    return;
  }

  if (errEl) {
    errEl.textContent = '';
    errEl.classList.add('hidden');
  }

  try {
    const res = await api('/api/settings/runtime', 'POST', {
      chatMaxStepsPerTurn: chatVal,
      kanbanMaxStepsPerTurn: kanbanVal
    });
    state.runtimeSettings = res;
    renderHeader();
    // Keep #settings-dialog open for continuous configuration; notify via top-layer popover toast ([D-3307].2).
    showToast(
      'ループ上限を保存しました (チャット: ' + formatNumber(chatVal) + ' / カンバン: ' + formatNumber(kanbanVal) + ')',
      'ok'
    );
  } catch (err) {
    if (errEl) {
      errEl.textContent = err.message;
      errEl.classList.remove('hidden');
    }
  }
}

function buildPermissionBox(perm) {
  const box = document.createElement('div');
  box.className = 'perm-box';

  const title = document.createElement('div');
  title.className = 'perm-title';
  const tc = perm.toolCall || {};
  const meta = perm.approvalMeta || {};
  const subPidPrefix = meta.childPid != null ? ('Subprocess PID ' + meta.childPid + ' — ') : '';
  title.textContent = subPidPrefix + 'ツール実行承認待ち: ' + (tc.title || tc.name || perm.requestId);
  box.appendChild(title);

  const reason = document.createElement('div');
  reason.className = 'perm-reason';
  const metaBits = [];
  if (perm.personaId) metaBits.push('@' + perm.personaId);
  if (perm.taskId) metaBits.push('card:' + perm.taskId);
  if (perm.contextId) metaBits.push(perm.contextId);
  reason.textContent = metaBits.join(' / ') || '承認が必要です';
  box.appendChild(reason);

  const actions = document.createElement('div');
  actions.className = 'card-actions';
  const options = Array.isArray(perm.options) && perm.options.length > 0
    ? perm.options
    : [
        { optionId: 'allow_once', name: '1回許可' },
        { optionId: 'allow_always', name: '常に許可' },
        { optionId: 'reject_once', name: '拒否' }
      ];
  for (const opt of options) {
    const btn = document.createElement('button');
    btn.type = 'button';
    btn.className = opt.optionId === 'reject_once' ? 'danger-ghost small' : 'subtle small';
    btn.textContent = opt.name || opt.optionId;
    btn.addEventListener('click', async () => {
      try {
        await api('/api/permissions/respond', 'POST', {
          requestId: perm.requestId,
          optionId: opt.optionId
        });
        showToast('承認応答を送信しました: ' + opt.optionId, 'ok');
        scheduleStateOnlyRefresh();
      } catch (err) {
        showToast('承認送信エラー: ' + err.message, 'error');
      }
    });
    actions.appendChild(btn);
  }
  box.appendChild(actions);
  return box;
}

function closeOpenDialogsAndExpandPermissions() {
  document.querySelectorAll('dialog.wb-dialog[open]').forEach(dlg => {
    if (typeof dlg.close === 'function') dlg.close();
  });
  permDrawerCollapsed = false;
  renderPermissions();
  const firstBtn = document.querySelector('#global-permissions button');
  if (firstBtn && typeof firstBtn.focus === 'function') {
    firstBtn.focus();
  }
}

function renderPermissions() {
  const perms = Array.isArray(state.pendingPermissions) ? state.pendingPermissions : [];
  if (perms.length > lastPendingPermCount) {
    permDrawerCollapsed = false;
  }
  if (perms.length === 0) {
    permDrawerCollapsed = false;
  }
  lastPendingPermCount = perms.length;

  const countStr = formatNumber(perms.length);

  const topbarBtn = document.getElementById('btn-topbar-permissions');
  const topbarCount = document.getElementById('topbar-perm-count');
  if (topbarCount) topbarCount.textContent = countStr;
  if (topbarBtn) topbarBtn.classList.toggle('hidden', perms.length === 0);

  const banner = document.getElementById('permission-banner');
  const titleEl = document.getElementById('perm-floating-title');
  const collapseBtn = document.getElementById('btn-perm-collapse');
  const bodyEl = document.getElementById('global-permissions') || banner;

  if (titleEl) {
    titleEl.textContent = '承認リクエスト (' + countStr + ')';
  }
  if (collapseBtn) {
    collapseBtn.textContent = permDrawerCollapsed ? '展開' : '最小化';
  }
  if (bodyEl) {
    bodyEl.replaceChildren();
    for (const p of perms) {
      bodyEl.appendChild(buildPermissionBox(p));
    }
  }
  if (banner) {
    banner.classList.toggle('visible', perms.length > 0);
    banner.classList.toggle('is-collapsed', perms.length > 0 && permDrawerCollapsed);
  }

  // Sync modal jump button in #settings-dialog and any other open dialog.wb-dialog ([D-3306].2)
  const settingsJumpBtn = document.getElementById('btn-settings-jump-perm');
  if (settingsJumpBtn) {
    settingsJumpBtn.textContent = '承認待ち ' + countStr + ' 件 — 閉じて確認';
    settingsJumpBtn.classList.toggle('hidden', perms.length === 0);
  }

  document.querySelectorAll('dialog.wb-dialog').forEach(dlg => {
    if (dlg.id === 'settings-dialog') return;
    let jumpBar = dlg.querySelector('.dialog-perm-jump');
    if (perms.length > 0 && dlg.open) {
      if (!jumpBar) {
        jumpBar = document.createElement('div');
        jumpBar.className = 'dialog-perm-jump';
        const msgSpan = document.createElement('span');
        msgSpan.className = 'dialog-perm-jump-label';
        const jumpBtn = document.createElement('button');
        jumpBtn.type = 'button';
        jumpBtn.className = 'warn-pill small';
        jumpBtn.textContent = '閉じて承認確認';
        jumpBtn.addEventListener('click', closeOpenDialogsAndExpandPermissions);
        jumpBar.appendChild(msgSpan);
        jumpBar.appendChild(jumpBtn);
        dlg.insertBefore(jumpBar, dlg.firstChild);
      }
      const lbl = jumpBar.querySelector('.dialog-perm-jump-label');
      if (lbl) lbl.textContent = '承認待ち ' + countStr + ' 件';
    } else if (jumpBar) {
      jumpBar.remove();
    }
  });
}

function getEffectivePersonasList() {
  if (state.botMode && Array.isArray(state.personas) && state.personas.length > 0) {
    return state.personas;
  }
  return [
    {
      personaId: 'mode_a',
      displayName: 'Default Agent',
      icon: 'preset:lead',
      effectiveModel: (state.session && state.session.currentModel) || ''
    }
  ];
}

function renderLeftBotList() {
  const listEl = document.getElementById('bot-list');
  if (!listEl) return;
  listEl.replaceChildren();

  const personas = getEffectivePersonasList();
  const newBtn = document.getElementById('btn-left-new-persona');
  if (newBtn) {
    newBtn.disabled = false;
    newBtn.title = '新規プロファイルを追加';
  }

  for (const p of personas) {
    const pid = p.personaId || 'default';
    const isSelected = pid === selectedPersonaId;
    const act = getPersonaActivity(pid);
    const workingCount = countWorkingCardsForPersona(pid);

    const item = document.createElement('div');
    item.className = 'bot-list-item' + (isSelected ? ' is-selected' : '');
    item.setAttribute('data-persona-id', pid);
    item.setAttribute('role', 'option');
    item.setAttribute('aria-selected', isSelected ? 'true' : 'false');
    item.addEventListener('click', () => {
      selectPersona(pid);
    });

    const topRow = document.createElement('div');
    topRow.className = 'bot-item-top';

    const avatar = document.createElement('span');
    avatar.className = 'avatar-chip';
    renderAvatarInto(avatar, p);
    topRow.appendChild(avatar);

    const metaWrap = document.createElement('div');
    metaWrap.className = 'bot-item-meta';

    const nameEl = document.createElement('div');
    nameEl.className = 'bot-item-name';
    nameEl.textContent = p.displayName || pid;
    metaWrap.appendChild(nameEl);

    const handleEl = document.createElement('div');
    handleEl.className = 'bot-item-handle';
    handleEl.textContent = '@' + pid;
    metaWrap.appendChild(handleEl);

    const baseModelText = p.baseEffectiveModel || p.effectiveModel || p.preferredModel || '';
    if (baseModelText) {
      const modelEl = document.createElement('div');
      modelEl.className = 'bot-item-model';
      const shortModel = baseModelText.includes('/') ? baseModelText.split('/').slice(1).join('/') : baseModelText;
      const layer = p.baseModelResolutionLayer || p.modelResolutionLayer || p.effectiveModelLayer || '';
      const layerTxt = p.modelPolicyWarning ? 'ポリシー制限' : (layer ? formatLayerLabel(layer) : '');
      modelEl.textContent = layerTxt ? (shortModel + ' · ' + layerTxt) : shortModel;
      modelEl.setAttribute('title', p.modelPolicyWarning ? (baseModelText + ' (' + p.modelPolicyWarning + ')') : baseModelText);
      metaWrap.appendChild(modelEl);
    }

    topRow.appendChild(metaWrap);

    const editBtn = document.createElement('button');
    editBtn.type = 'button';
    editBtn.className = 'ghost small bot-item-edit-btn';
    editBtn.textContent = '編集';
    editBtn.title = 'プロファイルを編集';
    editBtn.addEventListener('click', (ev) => {
      ev.stopPropagation();
      openSettingsDialog('profiles', { personaId: pid });
    });
    topRow.appendChild(editBtn);

    item.appendChild(topRow);

    // Dual independent indicator row: System 1 (Selected) + System 2 (Activity) — zero emojis ([D-3301])
    const indRow = document.createElement('div');
    indRow.className = 'bot-indicators-row';

    if (isSelected) {
      const selBadge = document.createElement('span');
      selBadge.className = 'selected-badge';
      selBadge.textContent = '選択中';
      indRow.appendChild(selBadge);
    }

    const activeToolsList = act.activeTools ? Array.from(act.activeTools.values()) : [];
    const activeSubproc = activeToolsList.find(t => t && t.isSubprocess);
    const activeTool = activeToolsList.length > 0 ? activeToolsList[activeToolsList.length - 1] : null;

    if (activeSubproc || (act.spawnedChildCount && act.spawnedChildCount > 0)) {
      const subBadge = document.createElement('span');
      subBadge.className = 'activity-pill activity-subprocess';
      const dot = document.createElement('span');
      dot.className = 'pulse-dot';
      subBadge.appendChild(dot);
      const subTitle = activeSubproc
        ? (activeSubproc.title || activeSubproc.syscallName || 'subprocess')
        : ('子プロセス (' + formatNumber(act.spawnedChildCount) + ')');
      subBadge.appendChild(document.createTextNode('サブプロセス: ' + String(subTitle).slice(0, 28)));
      indRow.appendChild(subBadge);
    } else if (activeTool) {
      const toolBadge = document.createElement('span');
      toolBadge.className = 'activity-pill activity-tool';
      const dot = document.createElement('span');
      dot.className = 'pulse-dot';
      toolBadge.appendChild(dot);
      toolBadge.appendChild(document.createTextNode('ツール: ' + String(activeTool.title || activeTool.syscallName || 'tool').slice(0, 28)));
      indRow.appendChild(toolBadge);
    }

    if (act.speaking) {
      const sp = document.createElement('span');
      sp.className = 'activity-pill activity-speaking';
      const dot = document.createElement('span');
      dot.className = 'pulse-dot';
      sp.appendChild(dot);
      sp.appendChild(document.createTextNode('応答中'));
      indRow.appendChild(sp);
    }

    if (act.checkingIntent) {
      const ch = document.createElement('span');
      ch.className = 'activity-pill activity-checking';
      const dot = document.createElement('span');
      dot.className = 'pulse-dot';
      ch.appendChild(dot);
      ch.appendChild(document.createTextNode('発言確認中'));
      indRow.appendChild(ch);
    }

    if (workingCount > 0) {
      const wk = document.createElement('span');
      wk.className = 'activity-pill activity-working tabular-nums';
      wk.textContent = '作業中 (' + formatNumber(workingCount) + ')';
      indRow.appendChild(wk);
    }

    if (act.reflecting) {
      const rf = document.createElement('span');
      rf.className = 'activity-pill activity-reflecting';
      rf.textContent = '学習中';
      indRow.appendChild(rf);
    }

    if (indRow.childNodes.length > 0) {
      item.appendChild(indRow);
    }

    listEl.appendChild(item);
  }
}

async function selectPersona(personaId) {
  const nextId = String(personaId || (state.botMode ? 'default' : 'mode_a'));
  const changed = nextId !== selectedPersonaId;
  selectedPersonaId = nextId;
  profileEditorIsNew = false;
  if (changed && selectedPersonaId !== loadedPersonaInspectorId) {
    personaInspectorStale = true;
  }

  renderHeader();
  renderLeftBotList();
  if (typeof renderCenterChat === 'function') {
    renderCenterChat();
  }
  if (activeChatMode === 'single' && typeof refreshActiveChatHistory === 'function') {
    await refreshActiveChatHistory();
  }

  const settingsDlg = document.getElementById('settings-dialog');
  const isProfilesSettingOpen = Boolean(settingsDlg && settingsDlg.open && activeSettingsTab === 'profiles');
  if (state.botMode && (isProfilesSettingOpen || activeRightTab === 'growth')) {
    if (typeof inspectSelectedPersona === 'function') {
      await inspectSelectedPersona({ force: false });
    }
    if (isProfilesSettingOpen && typeof renderProfilesTab === 'function') {
      renderProfilesTab();
    }
  }
}

// Workspace & Bot Home Switcher inside #spanel-workspace ([D-3307].2)

function setWsBrowserTarget(target) {
  wsBrowserTarget = target === 'botHome' ? 'botHome' : 'cwd';
  const label = document.getElementById('ws-browser-target-label');
  if (label) {
    label.textContent =
      wsBrowserTarget === 'botHome'
        ? 'フォルダブラウザ (botHome 選択中)'
        : 'フォルダブラウザ (cwd 選択中)';
  }
}

async function browseWorkspacePath(targetPath) {
  const browserEl = document.getElementById('ws-dir-browser');
  const pathEl = document.getElementById('ws-browser-path');
  const errEl = document.getElementById('ws-dialog-error');
  if (!browserEl) return;
  if (errEl) {
    errEl.textContent = '';
    errEl.classList.add('hidden');
  }
  try {
    const query = targetPath ? ('?path=' + encodeURIComponent(targetPath)) : '';
    const res = await api('/api/workspace/browse' + query, 'GET');
    wsBrowserCurrentPath = res.currentPath || '';
    wsBrowserParentPath = res.parentPath || null;
    if (pathEl) {
      pathEl.textContent = wsBrowserCurrentPath || '(ドライブ一覧)';
      pathEl.setAttribute('title', wsBrowserCurrentPath || '');
    }
    browserEl.replaceChildren();
    const entries = Array.isArray(res.entries) ? res.entries : [];
    if (entries.length === 0) {
      const empty = document.createElement('div');
      empty.className = 'muted-text';
      empty.style.padding = '8px 10px';
      empty.textContent = '(サブフォルダがありません)';
      browserEl.appendChild(empty);
      return;
    }
    for (const entry of entries) {
      const row = document.createElement('div');
      row.className = 'dir-entry';

      const nameSpan = document.createElement('span');
      nameSpan.textContent = entry.name || entry.path;
      row.appendChild(nameSpan);

      const badges = document.createElement('span');
      badges.className = 'badge-row';
      if (entry.isJjRepo) {
        const b = document.createElement('span');
        b.className = 'badge ok';
        b.textContent = '.jj';
        badges.appendChild(b);
      }
      if (entry.hasBotSoul) {
        const b = document.createElement('span');
        b.className = 'badge accent';
        b.textContent = 'SOUL.md';
        badges.appendChild(b);
      }
      if (entry.isGitRepo && !entry.isJjRepo) {
        const b = document.createElement('span');
        b.className = 'badge';
        b.textContent = '.git';
        badges.appendChild(b);
      }
      const pickBtn = document.createElement('button');
      pickBtn.type = 'button';
      pickBtn.className = 'subtle small';
      pickBtn.textContent = '選択';
      pickBtn.addEventListener('click', (ev) => {
        ev.stopPropagation();
        if (wsBrowserTarget === 'botHome') {
          const inp = document.getElementById('ws-bothome-input');
          if (inp) inp.value = entry.path;
        } else {
          const inp = document.getElementById('ws-cwd-input');
          if (inp) inp.value = entry.path;
        }
      });
      badges.appendChild(pickBtn);
      row.appendChild(badges);

      row.addEventListener('click', () => {
        browseWorkspacePath(entry.path);
      });
      browserEl.appendChild(row);
    }
  } catch (err) {
    if (errEl) {
      errEl.textContent = 'フォルダ参照エラー: ' + err.message;
      errEl.classList.remove('hidden');
    }
  }
}

async function submitWorkspaceSwitch() {
  const dlg = document.getElementById('settings-dialog');
  const cwdVal = (document.getElementById('ws-cwd-input')?.value || '').trim();
  const homeVal = (document.getElementById('ws-bothome-input')?.value || '').trim();
  const initJj = Boolean(document.getElementById('ws-init-jj')?.checked);
  const errEl = document.getElementById('ws-dialog-error');

  if (errEl) {
    errEl.textContent = '';
    errEl.classList.add('hidden');
  }

  const payload = { initJjIfMissing: initJj };
  if (cwdVal) payload.cwd = cwdVal;
  if (homeVal) payload.botHome = homeVal;

  try {
    await api('/api/workspace/switch', 'POST', payload);
    if (dlg && dlg.open) dlg.close();
    showToast('プロジェクト / Bot フォルダを切り替えました', 'ok');
    timelinesByStreamKey.clear();
    streamingBubbleByKey.clear();
    await refresh();
  } catch (err) {
    if (errEl) {
      errEl.textContent = err.message;
      errEl.classList.remove('hidden');
    }
  }
}

// Center Pane: 1-on-1 / Group Chat, Permanent 28px Activity Status Footer,
// Stream Isolation, and Inline Task Notification Cards ([D-3301]..[D-3307]).

function setChatMode(mode) {
  activeChatMode = mode === 'group' ? 'group' : 'single';
  const pane = document.getElementById('pane-center-chat');
  if (pane) pane.setAttribute('data-chat-mode', activeChatMode);

  const tabSingle = document.getElementById('tab-chat-single');
  const tabGroup = document.getElementById('tab-chat-group');
  if (tabSingle) {
    tabSingle.classList.toggle('active', activeChatMode === 'single');
    tabSingle.setAttribute('aria-selected', activeChatMode === 'single' ? 'true' : 'false');
  }
  if (tabGroup) {
    tabGroup.classList.toggle('active', activeChatMode === 'group');
    tabGroup.setAttribute('aria-selected', activeChatMode === 'group' ? 'true' : 'false');
  }

  if (typeof renderHeader === 'function') renderHeader();
  renderCenterChat();
  refreshActiveChatHistory();
}

function getOrCreateTimeline(streamKey) {
  let list = timelinesByStreamKey.get(streamKey);
  if (!list) {
    list = [];
    timelinesByStreamKey.set(streamKey, list);
  }
  return list;
}

async function refreshActiveChatHistory() {
  if (activeChatMode === 'group' && !state.botMode) {
    renderCenterChat();
    return;
  }
  const streamKey = currentChatStreamKey();
  try {
    const query = activeChatMode === 'group'
      ? '?mode=group&limit=200'
      : ('?mode=single&personaId=' + encodeURIComponent(selectedPersonaId || 'default') + '&limit=200');
    const res = await api('/api/chat/history' + query, 'GET');
    const entries = Array.isArray(res.entries) ? res.entries : [];
    timelinesByStreamKey.set(streamKey, entries);
    if (typeof res.isGroupActive === 'boolean') {
      groupChatRunning = res.isGroupActive;
    }
    renderCenterChat();
  } catch (err) {
    console.error('Failed to load chat history:', err);
  }
}

function isNonChatContextId(contextId) {
  const ctx = String(contextId || '');
  return (
    ctx.startsWith('card:') ||
    ctx.startsWith('retro:') ||
    ctx.startsWith('consult:') ||
    ctx.startsWith('task:') ||
    ctx.startsWith('conference:')
  );
}

function resolveChatStreamKeyFromEvent(contextId, personaId) {
  const ctx = String(contextId || '');
  if (isNonChatContextId(ctx)) return null;
  if (ctx === 'chat:group') return 'chat:group';
  if (ctx.startsWith('chat:direct:')) return ctx;
  if (!state.botMode) return 'chat:direct:mode_a';
  const pid = String(personaId || selectedPersonaId || 'default');
  return 'chat:direct:' + pid;
}

function extractCardIdFromContext(contextId) {
  const ctx = String(contextId || '');
  if (!ctx.startsWith('card:')) return '';
  let rest = ctx.slice('card:'.length);
  if (rest.endsWith(':review')) {
    rest = rest.slice(0, -':review'.length);
  }
  return rest;
}

function appendSessionChatChunk(msg) {
  const update = msg && msg.params && msg.params.update;
  if (!update) return;
  const updMeta = (update._meta && typeof update._meta === 'object') ? update._meta : {};
  const actor = updMeta['fm_agent_os/actor'] || msg.actor || {};
  const toolMeta = updMeta['fm_agent_os/tool'] || {};
  const ctx = actor.contextId || msg.contextId || '';
  const pid = actor.personaId || msg.personaId || (state.botMode ? 'default' : 'mode_a');

  if (update.sessionUpdate === 'tool_call' || update.sessionUpdate === 'tool_call_update') {
    const toolCallId = String(update.toolCallId || update.id || update.title || update.name || 'tool');
    const title = String(update.title || update.name || toolMeta.syscallName || toolCallId);
    const syscallName = String(toolMeta.syscallName || '');
    const isSubprocess =
      toolMeta.isSubprocess === true ||
      syscallName === 'sys_spawn' ||
      syscallName === 'sys_wait' ||
      /^(Spawn|Wait for children)\b/i.test(title);
    const status = String(update.status || '').toLowerCase();
    const act = getPersonaActivity(pid);
    act.lastContextId = ctx;
    const cardId = extractCardIdFromContext(ctx);

    if (update.sessionUpdate === 'tool_call') {
      const toolInfo = {
        title,
        kind: String(update.kind || ''),
        syscallName,
        isSubprocess,
        contextId: ctx
      };
      act.activeTools.set(toolCallId, toolInfo);
      if (syscallName === 'sys_spawn') {
        act.spawnedChildCount = (act.spawnedChildCount || 0) + 1;
      }
      if (cardId) {
        let cardMap = activeToolsByCardId.get(cardId);
        if (!cardMap) {
          cardMap = new Map();
          activeToolsByCardId.set(cardId, cardMap);
        }
        cardMap.set(toolCallId, toolInfo);
      }
    } else if (status === 'completed' || status === 'failed') {
      act.activeTools.delete(toolCallId);
      if (syscallName === 'sys_wait' || (syscallName === 'sys_spawn' && status === 'failed')) {
        act.spawnedChildCount = 0;
      }
      if (cardId && activeToolsByCardId.has(cardId)) {
        const cardMap = activeToolsByCardId.get(cardId);
        cardMap.delete(toolCallId);
        if (cardMap.size === 0) activeToolsByCardId.delete(cardId);
      }
    } else if (status === 'in_progress' || status === 'pending') {
      const existing = act.activeTools.get(toolCallId) || {
        title,
        kind: String(update.kind || ''),
        syscallName,
        isSubprocess,
        contextId: ctx
      };
      existing.title = title || existing.title;
      act.activeTools.set(toolCallId, existing);
      if (cardId) {
        let cardMap = activeToolsByCardId.get(cardId);
        if (!cardMap) {
          cardMap = new Map();
          activeToolsByCardId.set(cardId, cardMap);
        }
        cardMap.set(toolCallId, existing);
      }
    }

    const statusLabel = status ? (' [' + status + ']') : '';
    pushUnifiedLog('tool', '@' + pid + ' ' + title + statusLabel, ctx);
    renderLeftBotList();
    renderChatStreamIndicator();
    if (cardId && typeof renderKanbanBoard === 'function') {
      renderKanbanBoard();
    }
    return;
  }

  if (update.sessionUpdate !== 'agent_message_chunk') return;
  if (isNonChatContextId(ctx)) return;

  const text = (update.content && update.content.text) || '';
  if (!text) return;

  const streamKey = resolveChatStreamKeyFromEvent(ctx, pid);
  if (!streamKey) return;

  const act = getPersonaActivity(pid);
  act.speaking = true;
  act.checkingIntent = false;
  renderLeftBotList();
  renderChatStreamIndicator();

  const list = getOrCreateTimeline(streamKey);
  const bubbleKey = streamKey + '::' + pid;
  let activeEntry = streamingBubbleByKey.get(bubbleKey);
  if (!activeEntry) {
    activeEntry = {
      entryId: 'stream_' + Date.now() + '_' + Math.random().toString(36).slice(2, 6),
      streamContextId: streamKey,
      kind: 'bot_message',
      personaId: pid,
      displayName: pid,
      text: '',
      timestampUtc: new Date().toISOString(),
      _streaming: true
    };
    list.push(activeEntry);
    streamingBubbleByKey.set(bubbleKey, activeEntry);
  }
  activeEntry.text += text;

  if (streamKey === currentChatStreamKey()) {
    renderCenterChat();
  }
}

function handleChatEvent(msg) {
  const eventKind = msg.eventKind || (msg.params && msg.params.eventKind) || '';
  const payload = msg.params || msg;

  if (eventKind === 'speaking_state') {
    const speakingState = String(payload.activity || payload.state || 'idle');
    const botTurns = typeof payload.botTurnCount === 'number'
      ? payload.botTurnCount
      : payload.botTurnsExecuted;
    const streamCtx = String(payload.streamContextId || payload.contextId || '');
    if (typeof botTurns === 'number') {
      groupTurnCurrent = botTurns;
    }
    if (typeof payload.maxBotTurns === 'number') {
      groupTurnMax = payload.maxBotTurns;
    }

    // IMPORTANT ([D-1517]): check !payload.personaId BEFORE falling back to 'default'.
    if (!payload.personaId) {
      if (speakingState === 'idle') {
        clearAllGroupChatActivity();
      } else if (streamCtx === 'chat:group') {
        groupChatRunning = true;
        state.activeGroupChat = true;
      }
      renderLeftBotList();
      renderCenterChat();
      return;
    }

    const pid = String(payload.personaId);
    const act = getPersonaActivity(pid);
    act.lastContextId = streamCtx;
    if (speakingState === 'speaking') {
      for (const other of activityByPersona.values()) {
        other.checkingIntent = false;
      }
      act.speaking = true;
      act.checkingIntent = false;
    } else if (speakingState === 'checking_intent') {
      act.checkingIntent = true;
      act.speaking = false;
    } else {
      clearPersonaChatActivity(pid);
    }
    if (streamCtx === 'chat:group') {
      groupChatRunning = speakingState !== 'idle';
      state.activeGroupChat = groupChatRunning;
    }
    renderLeftBotList();
    renderCenterChat();
    return;
  }

  if (eventKind === 'group_round_finished') {
    const botTurns = typeof payload.botTurnCount === 'number'
      ? payload.botTurnCount
      : payload.botTurnsExecuted;
    if (typeof botTurns === 'number') {
      groupTurnCurrent = botTurns;
    }
    clearAllGroupChatActivity();
    streamingBubbleByKey.clear();
    renderLeftBotList();
    renderCenterChat();
    return;
  }

  if (eventKind === 'message_appended' || eventKind === 'task_notification') {
    const entry = payload.entry || payload;
    const streamKey = entry.streamContextId || payload.streamContextId;
    if (!streamKey || isNonChatContextId(streamKey)) return;

    const pid = entry.personaId || 'default';
    const bubbleKey = streamKey + '::' + pid;
    const list = getOrCreateTimeline(streamKey);

    if (entry.kind === 'bot_message' && streamingBubbleByKey.has(bubbleKey)) {
      const streamingEntry = streamingBubbleByKey.get(bubbleKey);
      const idx = list.indexOf(streamingEntry);
      streamingBubbleByKey.delete(bubbleKey);
      if (idx >= 0) {
        list[idx] = entry;
      } else {
        list.push(entry);
      }
      clearPersonaChatActivity(pid);
      renderLeftBotList();
    } else {
      const existsIdx = entry.entryId
        ? list.findIndex(e => e.entryId === entry.entryId)
        : -1;
      if (existsIdx >= 0) {
        list[existsIdx] = entry;
      } else {
        list.push(entry);
      }
      if (entry.kind === 'bot_message') {
        clearPersonaChatActivity(pid);
        renderLeftBotList();
      }
    }

    if (streamKey === currentChatStreamKey()) {
      renderCenterChat();
    }
  }
}

function findNextReadyCard() {
  const cards = Array.isArray(state.cards) ? state.cards.slice() : [];
  cards.sort(compareCardsByPriority);
  return cards.find(c => canonicalLaneForCard(c, state.pendingPermissions) === 'ready') || null;
}

function buildTaskNotificationCardEl(entry) {
  const meta = entry.metadata || {};
  const cardId = meta.cardId || meta.taskId || '';
  const toState = String(meta.toState || meta.rawState || '').toLowerCase();
  const title = meta.cardTitle || meta.title || cardId || 'タスク通知';

  const cardEl = document.createElement('div');
  let stateCls = '';
  if (toState === 'done') stateCls = ' state-done';
  else if (toState === 'review') stateCls = ' state-review';
  else if (toState === 'failed' || toState === 'conflict') stateCls = ' state-failed';
  else if (toState === 'needs_input' || toState === 'blocked') stateCls = ' state-blocked';
  cardEl.className = 'chat-task-notify-card' + stateCls;

  const head = document.createElement('div');
  head.className = 'notify-header';

  const titleStrong = document.createElement('strong');
  titleStrong.textContent = '[' + cardId + '] ' + title;
  head.appendChild(titleStrong);

  const badge = document.createElement('span');
  badge.className = 'badge ' + (
    toState === 'done' ? 'ok' :
    toState === 'review' ? 'accent' :
    toState === 'failed' ? 'failed' :
    toState === 'conflict' ? 'conflict' : 'needs-input'
  );
  badge.textContent = toState.toUpperCase().replace('_', ' ') || 'UPDATE';
  head.appendChild(badge);
  cardEl.appendChild(head);

  const body = document.createElement('div');
  body.className = 'msg-body';
  body.textContent = entry.text || '';
  cardEl.appendChild(body);

  if (meta.reviewComment && String(meta.reviewComment).trim()) {
    const quoteEl = document.createElement('blockquote');
    quoteEl.className = 'notify-review-quote';
    quoteEl.textContent = String(meta.reviewComment);
    cardEl.appendChild(quoteEl);
  }

  const infoParts = [];
  if (meta.assigneePersonaId) infoParts.push('担当: @' + meta.assigneePersonaId);
  if (Array.isArray(meta.implementedByPersonaIds) && meta.implementedByPersonaIds.length > 0) {
    infoParts.push('実装関与: ' + meta.implementedByPersonaIds.map(id => '@' + id).join(', '));
  }
  if (infoParts.length > 0) {
    const infoEl = document.createElement('div');
    infoEl.className = 'muted-text';
    infoEl.textContent = infoParts.join(' / ');
    cardEl.appendChild(infoEl);
  }

  // Inline needs_input form inside notification card (secondary subtle buttons only, zero emojis [D-3301], [D-3304])
  if (toState === 'needs_input') {
    const liveCard = (state.cards || []).find(c => cardIdOf(c) === cardId);
    const pendingInput = meta.pendingInput || (liveCard && liveCard.pendingInput) || {};
    const escalationReason = meta.escalationReason || pendingInput.escalationReason || '';
    const isStepLimit = escalationReason === 'STEP_LIMIT_REACHED';
    const liveState = liveCard ? String(liveCard.rawState || liveCard.state || '').toLowerCase() : 'needs_input';
    const stillNeedsInput = !liveCard || liveState === 'needs_input';

    const formWrap = document.createElement('div');
    formWrap.className = 'notify-inline-form';

    if (isStepLimit && cardId) {
      const contRow = document.createElement('div');
      contRow.className = 'card-actions';
      const contBtn = document.createElement('button');
      contBtn.type = 'button';
      contBtn.className = 'subtle small btn-continue-paused';
      contBtn.textContent = stillNeedsInput ? '続けて' : '再開済み';
      contBtn.disabled = !stillNeedsInput || continuingCardIds.has(cardId);
      contBtn.addEventListener('click', async () => {
        contBtn.disabled = true;
        await continuePausedCard(cardId);
      });
      contRow.appendChild(contBtn);
      formWrap.appendChild(contRow);
    }

    if (pendingInput.question) {
      const qEl = document.createElement('div');
      qEl.className = 'card-title';
      qEl.textContent = '質問: ' + pendingInput.question;
      formWrap.appendChild(qEl);
    }

    const ansInput = document.createElement('input');
    ansInput.type = 'text';
    ansInput.placeholder = '回答を入力して再開...';
    formWrap.appendChild(ansInput);

    if (Array.isArray(pendingInput.options) && pendingInput.options.length > 0) {
      const optRow = document.createElement('div');
      optRow.className = 'card-actions';
      for (const opt of pendingInput.options) {
        const optBtn = document.createElement('button');
        optBtn.type = 'button';
        optBtn.className = 'subtle small';
        optBtn.textContent = String(opt);
        optBtn.addEventListener('click', () => {
          ansInput.value = String(opt);
        });
        optRow.appendChild(optBtn);
      }
      formWrap.appendChild(optRow);
    }

    const ansBtn = document.createElement('button');
    ansBtn.type = 'button';
    ansBtn.className = 'subtle small';
    ansBtn.textContent = '回答して再開';
    ansBtn.addEventListener('click', async () => {
      const val = ansInput.value.trim();
      if (!val) {
        showToast('回答を入力してください', 'error');
        return;
      }
      try {
        await api('/api/board/answer', 'POST', { cardId, answerText: val });
        showToast('回答を送信してタスクを再開しました', 'ok');
        scheduleStateOnlyRefresh();
      } catch (err) {
        showToast('回答送信エラー: ' + err.message, 'error');
      }
    });
    formWrap.appendChild(ansBtn);
    cardEl.appendChild(formWrap);
  }

  // Action buttons row (secondary subtle buttons only so #chat-send-btn remains the sole .primary)
  const actions = document.createElement('div');
  actions.className = 'card-actions';

  if (cardId) {
    const diffBtn = document.createElement('button');
    diffBtn.type = 'button';
    diffBtn.className = 'subtle small';
    diffBtn.textContent = '差分 (jj diff)';
    diffBtn.addEventListener('click', () => openDiffViewerDialog(cardId, title));
    actions.appendChild(diffBtn);
  }

  if (toState === 'review' && cardId) {
    const approveBtn = document.createElement('button');
    approveBtn.type = 'button';
    approveBtn.className = 'subtle small';
    approveBtn.textContent = '承認して完了';
    approveBtn.addEventListener('click', async () => {
      try {
        await api('/api/board/transition', 'POST', {
          cardId,
          toState: 'done',
          actorType: 'human'
        });
        showToast('カードを承認して完了しました', 'ok');
        scheduleStateOnlyRefresh();
      } catch (err) {
        showToast('承認エラー: ' + err.message, 'error');
      }
    });
    actions.appendChild(approveBtn);

    const reworkWrap = document.createElement('div');
    reworkWrap.className = 'chat-controls hidden';
    const rwInput = document.createElement('input');
    rwInput.type = 'text';
    rwInput.placeholder = '差し戻し理由 (必須)...';
    const rwSubmit = document.createElement('button');
    rwSubmit.type = 'button';
    rwSubmit.className = 'subtle small';
    rwSubmit.textContent = '差し戻し確定';
    rwSubmit.addEventListener('click', async () => {
      const comment = rwInput.value.trim();
      if (!comment) {
        showToast('差し戻し理由を入力してください', 'error');
        return;
      }
      try {
        await api('/api/board/transition', 'POST', {
          cardId,
          toState: 'in_progress',
          comment,
          actorType: 'human'
        });
        showToast('カードを差し戻しました', 'ok');
        reworkWrap.classList.add('hidden');
        scheduleStateOnlyRefresh();
      } catch (err) {
        showToast('差し戻しエラー: ' + err.message, 'error');
      }
    });
    reworkWrap.appendChild(rwInput);
    reworkWrap.appendChild(rwSubmit);

    const rwToggle = document.createElement('button');
    rwToggle.type = 'button';
    rwToggle.className = 'subtle small';
    rwToggle.textContent = '差し戻し';
    rwToggle.addEventListener('click', () => {
      reworkWrap.classList.toggle('hidden');
    });
    actions.appendChild(rwToggle);
    cardEl.appendChild(actions);
    cardEl.appendChild(reworkWrap);
    return cardEl;
  }

  if (toState === 'done') {
    const nextReady = findNextReadyCard();
    if (nextReady) {
      const nextBtn = document.createElement('button');
      nextBtn.type = 'button';
      nextBtn.className = 'subtle small';
      nextBtn.textContent = '次の Ready タスクを開始 (' + nextReady.title + ')';
      nextBtn.addEventListener('click', async () => {
        if (state.botMode) {
          await startOrResumeCard(nextReady);
        } else {
          try {
            await api('/api/board/transition', 'POST', {
              cardId: cardIdOf(nextReady),
              toState: 'ready',
              actorType: 'human',
              originChatContextId: currentChatStreamKey(),
              originPersonaId: selectedPersonaId
            });
            showToast('次の Ready タスクを開始しました', 'ok');
            scheduleStateOnlyRefresh();
          } catch (err) {
            const mapped = resolveBoardActionErrorMessage(err, { cardId: cardIdOf(nextReady) });
            showKanbanErrorBanner(mapped);
            showToast('タスク開始エラー: ' + mapped, 'error');
          }
        }
      });
      actions.appendChild(nextBtn);
    }
  }

  cardEl.appendChild(actions);
  return cardEl;
}

function renderCenterChat() {
  const pane = document.getElementById('pane-center-chat');
  if (pane) pane.setAttribute('data-chat-mode', activeChatMode);

  const badge = document.getElementById('chat-stream-badge');
  if (badge) {
    badge.textContent = activeChatMode === 'group' ? 'グループ' : '1対1';
    badge.classList.add('hidden');
  }

  const singleBar = document.getElementById('single-chat-header');
  const groupControls = document.getElementById('group-controls-bar');
  const modeANotice = document.getElementById('chat-mode-a-notice');
  const bootBanner = document.getElementById('bootstrap-banner');

  if (bootBanner) {
    bootBanner.classList.toggle('visible', Boolean(state.botMode && state.needsBootstrap));
  }

  const personas = getEffectivePersonasList();
  const selectedPersona = personas.find(p => p.personaId === selectedPersonaId) || personas[0];

  if (singleBar) singleBar.classList.toggle('hidden', activeChatMode !== 'single');
  if (groupControls) groupControls.classList.toggle('hidden', activeChatMode !== 'group' || !state.botMode);
  if (modeANotice) modeANotice.classList.toggle('hidden', !(activeChatMode === 'group' && !state.botMode));
  const newSessionBtn = document.getElementById('btn-chat-new-session');
  if (newSessionBtn) {
    const blocked = activeChatMode === 'group' && !state.botMode;
    newSessionBtn.disabled = blocked;
    newSessionBtn.title = blocked
      ? 'グループチャットには Bot フォルダの接続が必要です'
      : '現在の会話履歴とセッション文脈をリセットして新しいセッションを開始';
  }

  if (activeChatMode === 'single' && selectedPersona) {
    renderAvatarInto(document.getElementById('single-chat-target-avatar'), selectedPersona);
    const nameEl = document.getElementById('single-chat-target-name');
    if (nameEl) nameEl.textContent = selectedPersona.displayName || selectedPersona.personaId;
    const metaEl = document.getElementById('single-chat-target-meta');
    if (metaEl) {
      const s = state.session || {};
      const modelTxt = selectedPersona.directChatEffectiveModel || selectedPersona.effectiveModel || s.currentModel || '-';
      const layer = selectedPersona.directChatModelResolutionLayer || selectedPersona.modelResolutionLayer || selectedPersona.effectiveModelLayer || '';
      const layerLabel = selectedPersona.modelPolicyWarning ? 'ポリシー制限' : (layer ? formatLayerLabel(layer) : '');
      const layerSuffix = layerLabel ? (' [' + layerLabel + ']') : '';
      const effortTxt = s.currentReasoningEffort || 'default';
      const summary = '@' + selectedPersona.personaId + ' · ' + modelTxt + layerSuffix + ' · Effort: ' + effortTxt;
      metaEl.textContent = summary;
      metaEl.setAttribute('title', summary + ' (クリックして設定を開く)');
    }
  }

  renderChatStreamIndicator();

  const counterEl = document.getElementById('group-turn-counter');
  if (counterEl) {
    const maxInput = document.getElementById('group-max-turns');
    const maxVal = maxInput ? (parseInt(maxInput.value, 10) || groupTurnMax) : groupTurnMax;
    counterEl.textContent = '発言 ' + formatRatio(groupTurnCurrent, maxVal) + (groupChatRunning ? ' (議論中)' : '');
  }

  const streamEl = document.getElementById('chat-stream');
  if (!streamEl) return;
  streamEl.replaceChildren();

  const entries = getOrCreateTimeline(currentChatStreamKey());
  if (entries.length === 0) {
    const empty = document.createElement('div');
    empty.className = 'muted-text';
    empty.textContent = activeChatMode === 'group'
      ? 'グループチャット履歴はまだありません。@personaId メンションまたは全体への議題を送信して議論を開始してください。'
      : '会話履歴はまだありません。メッセージを送信してください。';
    streamEl.appendChild(empty);
    return;
  }

  for (const entry of entries) {
    if (entry.kind === 'task_notification') {
      streamEl.appendChild(buildTaskNotificationCardEl(entry));
      continue;
    }
    const item = document.createElement('div');
    const isUser = entry.kind === 'user_message';
    const isSys = entry.kind === 'system_notice';
    item.className = 'msg-item ' + (isUser ? 'user' : (isSys ? 'system' : 'bot'));

    const head = document.createElement('div');
    head.className = 'msg-head';
    const who = document.createElement('strong');
    who.textContent = isUser
      ? 'あなた'
      : (isSys ? 'システム' : ((entry.displayName || entry.personaId || 'Bot') + (entry.personaId ? ' (@' + entry.personaId + ')' : '')));
    head.appendChild(who);

    if (entry.timestampUtc) {
      const ts = document.createElement('span');
      ts.className = 'tabular-nums';
      ts.textContent = formatTime(entry.timestampUtc);
      ts.setAttribute('title', formatDateTime(entry.timestampUtc));
      head.appendChild(ts);
    }
    item.appendChild(head);

    const body = document.createElement('div');
    body.className = 'msg-body';
    body.textContent = entry.text || '';
    item.appendChild(body);
    if (entry.metadata && Array.isArray(entry.metadata.images) && entry.metadata.images.length > 0) {
      item.appendChild(buildChatImageMetaChips(entry.metadata.images));
    }
    streamEl.appendChild(item);
  }
  streamEl.scrollTop = streamEl.scrollHeight;
}

function renderChatStreamIndicator() {
  const bar = document.getElementById('chat-activity-bar');
  if (!bar) return;
  // Permanent 28px status footer: NEVER hide #chat-activity-bar ([D-3306].4).
  bar.classList.remove('hidden');

  let statusEl = document.getElementById('chat-activity-status');
  let modelBtn = document.getElementById('btn-chat-model-shortcut');
  if (!statusEl) {
    statusEl = document.createElement('span');
    statusEl.id = 'chat-activity-status';
    statusEl.className = 'chat-activity-status';
    bar.appendChild(statusEl);
  }
  if (!modelBtn) {
    modelBtn = document.createElement('button');
    modelBtn.id = 'btn-chat-model-shortcut';
    modelBtn.type = 'button';
    modelBtn.className = 'ghost small chat-model-shortcut tabular-nums';
    bar.appendChild(modelBtn);
  }

  const activeItems = [];
  const personas = getEffectivePersonasList();
  for (const p of personas) {
    const pid = p.personaId || 'default';
    if (activeChatMode === 'single' && pid !== (state.botMode ? selectedPersonaId : 'mode_a')) {
      continue;
    }
    const act = getPersonaActivity(pid);
    const chatTools = act.activeTools
      ? Array.from(act.activeTools.values()).filter(t => !t || !String(t.contextId || '').startsWith('card:'))
      : [];
    const subproc = chatTools.find(t => t && t.isSubprocess);
    const tool = chatTools.length > 0 ? chatTools[chatTools.length - 1] : null;

    if (subproc || (act.spawnedChildCount && act.spawnedChildCount > 0)) {
      const label = subproc ? (subproc.title || subproc.syscallName || 'subprocess') : 'subprocess';
      activeItems.push('@' + pid + ' サブプロセス実行中: ' + label);
    } else if (tool) {
      activeItems.push('@' + pid + ' ツール実行中: ' + (tool.title || tool.syscallName || 'tool'));
    } else if (act.speaking) {
      activeItems.push('@' + pid + ' 応答中');
    } else if (act.checkingIntent) {
      activeItems.push('@' + pid + ' 発言確認中');
    }
  }

  const maxInput = document.getElementById('group-max-turns');
  const maxVal = maxInput ? (parseInt(maxInput.value, 10) || groupTurnMax) : groupTurnMax;
  if (activeItems.length > 0) {
    const turnSuffix = activeChatMode === 'group'
      ? (' (発言 ' + formatRatio(groupTurnCurrent, maxVal) + ')')
      : '';
    statusEl.textContent = activeItems.join(' · ') + turnSuffix;
  } else if (activeChatMode === 'group' && groupChatRunning) {
    statusEl.textContent = '議論進行中 (発言 ' + formatRatio(groupTurnCurrent, maxVal) + ')';
  } else {
    statusEl.textContent = '待機中';
  }

  // Sync current effective model display on #btn-chat-model-shortcut
  if (activeChatMode === 'group' && state.botMode) {
    modelBtn.textContent = '各プロファイル設定';
    modelBtn.setAttribute('title', 'グループチャット（各プロファイル設定モデルを使用） — クリックして設定を開く');
  } else {
    const s = state.session || {};
    const targetPid = state.botMode ? selectedPersonaId : 'mode_a';
    const activePersona = personas.find(p => p.personaId === targetPid) || personas[0] || null;
    const fallbackInfo = typeof resolveDefaultFallbackModelInfo === 'function'
      ? resolveDefaultFallbackModelInfo()
      : { model: s.currentModel || '-', reasonLabel: '既定' };
    const rawModel = (activePersona && (
      activePersona.directChatEffectiveModel ||
      activePersona.sessionSelectedModel ||
      activePersona.baseEffectiveModel ||
      activePersona.effectiveModel
    )) || s.sessionSelectedModel || s.currentModel || fallbackInfo.model || '-';
    const shortModel = rawModel.includes('/') ? rawModel.split('/').slice(1).join('/') : rawModel;
    const rawLayer = (activePersona && (
      activePersona.directChatModelResolutionLayer ||
      (activePersona.sessionSelectedModel ? 'session_selected' : (
        activePersona.baseModelResolutionLayer ||
        activePersona.modelResolutionLayer ||
        activePersona.effectiveModelLayer
      ))
    )) || s.modelResolutionLayer || 'default_model';
    const layerLabel = (activePersona && activePersona.modelPolicyWarning)
      ? 'ポリシー制限'
      : formatLayerLabel(rawLayer);
    modelBtn.textContent = shortModel + ' · ' + layerLabel;
    modelBtn.setAttribute('title', rawModel + ' (' + layerLabel + ') — クリックして設定を開く');
  }
}

function buildChatImageMetaChips(images) {
  const row = document.createElement('div');
  row.className = 'chat-attachment-chips';
  const countChip = document.createElement('span');
  countChip.className = 'chat-attachment-chip tabular-nums';
  countChip.textContent = '画像 ' + formatNumber(images.length) + ' 枚';
  row.appendChild(countChip);
  for (const img of images) {
    const chip = document.createElement('span');
    chip.className = 'chat-attachment-chip tabular-nums';
    const parts = [];
    if (img && img.mimeType) parts.push(String(img.mimeType));
    if (img && typeof img.width === 'number' && typeof img.height === 'number') {
      parts.push(img.width + 'x' + img.height);
    }
    if (img && typeof img.byteLength === 'number') {
      parts.push('(' + formatBytes(img.byteLength) + ')');
    }
    chip.textContent = parts.join(' ');
    row.appendChild(chip);
  }
  return row;
}

function updateChatAttachmentNote() {
  const note = document.getElementById('chat-attachment-note');
  if (!note) return;
  const count = pendingChatAttachments.length;
  note.textContent = count > 0 ? (formatNumber(count) + ' 枚添付中') : '';
}

function renderChatAttachmentPreview() {
  const preview = document.getElementById('chat-attachment-preview');
  if (!preview) return;
  preview.replaceChildren();
  if (pendingChatAttachments.length === 0) {
    preview.classList.add('hidden');
    updateChatAttachmentNote();
    return;
  }
  preview.classList.remove('hidden');
  for (const attachment of pendingChatAttachments) {
    const item = document.createElement('div');
    item.className = 'chat-attachment-item';
    const dataUrl = String(attachment.dataUrl || '');
    if (/^data:image\/(png|jpeg|webp);base64,[A-Za-z0-9+/=]+$/.test(dataUrl)) {
      const thumb = document.createElement('img');
      thumb.className = 'chat-attachment-thumb';
      thumb.src = dataUrl;
      thumb.alt = attachment.name;
      item.appendChild(thumb);
    }
    const label = document.createElement('span');
    label.className = 'muted-text tabular-nums';
    label.textContent = attachment.name + ' (' + formatBytes(attachment.size) + ')';
    item.appendChild(label);
    const removeBtn = document.createElement('button');
    removeBtn.type = 'button';
    removeBtn.className = 'chat-attachment-remove';
    removeBtn.textContent = '×';
    removeBtn.addEventListener('click', () => {
      const idx = pendingChatAttachments.findIndex(a => a.key === attachment.key);
      if (idx >= 0) {
        pendingChatAttachments.splice(idx, 1);
      }
      renderChatAttachmentPreview();
    });
    item.appendChild(removeBtn);
    preview.appendChild(item);
  }
  updateChatAttachmentNote();
}

function clearChatAttachments() {
  pendingChatAttachments.length = 0;
  renderChatAttachmentPreview();
}

function addChatAttachmentFiles(fileList) {
  if (!fileList || fileList.length === 0) return;
  let keySeq = Date.now();
  for (const file of Array.from(fileList)) {
    const name = String((file && file.name) || 'image');
    if (pendingChatAttachments.length + pendingChatAttachmentReadCount >= CHAT_ATTACHMENT_MAX_COUNT) {
      showToast('画像は最大 ' + formatNumber(CHAT_ATTACHMENT_MAX_COUNT) + ' 枚まで添付できます', 'error');
      break;
    }
    const mimeType = resolveChatAttachmentMimeType(file);
    if (!mimeType) {
      showToast('未対応の画像形式です（PNG / JPEG / WebP のみ）: ' + name, 'error');
      continue;
    }
    const size = typeof file.size === 'number' ? file.size : 0;
    if (size > CHAT_ATTACHMENT_MAX_BYTES) {
      showToast('画像は 1 枚 ' + formatBytes(CHAT_ATTACHMENT_MAX_BYTES) + ' 以下にしてください: ' + name, 'error');
      continue;
    }
    if (size === 0) {
      showToast('空のファイルは添付できません: ' + name, 'error');
      continue;
    }
    const confirmedBytes = pendingChatAttachments.reduce((sum, a) => sum + a.size, 0);
    if (confirmedBytes + pendingChatAttachmentReadBytes + size > CHAT_ATTACHMENT_MAX_TOTAL_BYTES) {
      showToast('添付画像の合計は ' + formatBytes(CHAT_ATTACHMENT_MAX_TOTAL_BYTES) + ' 以下にしてください: ' + name, 'error');
      continue;
    }
    pendingChatAttachmentReadCount += 1;
    pendingChatAttachmentReadBytes += size;
    keySeq += 1;
    const key = 'att_' + keySeq;
    const reader = new FileReader();
    reader.addEventListener('load', () => {
      pendingChatAttachmentReadCount = Math.max(0, pendingChatAttachmentReadCount - 1);
      pendingChatAttachmentReadBytes = Math.max(0, pendingChatAttachmentReadBytes - size);
      const rawDataUrl = String(reader.result || '');
      const comma = rawDataUrl.indexOf(',');
      const base64 = comma >= 0 ? rawDataUrl.slice(comma + 1) : '';
      if (!/^[A-Za-z0-9+/=]+$/.test(base64)) {
        showToast('画像の読み込みに失敗しました: ' + name, 'error');
        return;
      }
      if (pendingChatAttachments.length >= CHAT_ATTACHMENT_MAX_COUNT) {
        showToast('画像は最大 ' + formatNumber(CHAT_ATTACHMENT_MAX_COUNT) + ' 枚まで添付できます', 'error');
        return;
      }
      const confirmedAfter = pendingChatAttachments.reduce((sum, a) => sum + a.size, 0);
      if (confirmedAfter + size > CHAT_ATTACHMENT_MAX_TOTAL_BYTES) {
        showToast('添付画像の合計は ' + formatBytes(CHAT_ATTACHMENT_MAX_TOTAL_BYTES) + ' 以下にしてください: ' + name, 'error');
        return;
      }
      pendingChatAttachments.push({
        key,
        name,
        size,
        mimeType,
        dataUrl: 'data:' + mimeType + ';base64,' + base64
      });
      renderChatAttachmentPreview();
    });
    reader.addEventListener('error', () => {
      pendingChatAttachmentReadCount = Math.max(0, pendingChatAttachmentReadCount - 1);
      pendingChatAttachmentReadBytes = Math.max(0, pendingChatAttachmentReadBytes - size);
      showToast('画像の読み込みに失敗しました: ' + name, 'error');
    });
    reader.readAsDataURL(file);
  }
}

async function startNewChatSession() {
  if (activeChatMode === 'group' && !state.botMode) {
    showToast('グループチャットには Bot フォルダの接続が必要です', 'error');
    return;
  }
  const ok = window.confirm(
    '現在の会話履歴とセッション文脈をリセットして新しいセッションを開始します。よろしいですか？'
  );
  if (!ok) return;

  const btn = document.getElementById('btn-chat-new-session');
  if (btn) btn.disabled = true;
  const mode = activeChatMode === 'group' ? 'group' : 'single';
  const targetPid = state.botMode ? (selectedPersonaId || 'default') : 'mode_a';
  const payload = { mode };
  if (mode === 'single' && state.botMode) payload.personaId = targetPid;
  try {
    await api('/api/chat/new_session', 'POST', payload);
    if (mode === 'group') {
      timelinesByStreamKey.delete('chat:group');
      clearBubblesForStreamPrefix('chat:group::');
      clearAllGroupChatActivity();
      groupChatRunning = false;
      groupTurnCurrent = 0;
      state.activeGroupChat = false;
    } else {
      const streamKey = currentChatStreamKey();
      timelinesByStreamKey.delete(streamKey);
      clearBubblesForStreamPrefix(streamKey + '::');
      clearPersonaChatActivity(targetPid);
    }
    renderLeftBotList();
    renderCenterChat();
    await refreshActiveChatHistory();
    scheduleStateOnlyRefresh();
    showToast('新しいセッションを開始しました', 'ok');
  } catch (err) {
    if (err && (err.reason === 'CHAT_PROMPT_ACTIVE' || err.reason === 'GROUP_CHAT_ALREADY_ACTIVE')) {
      showToast('実行中のため新しいセッションを開始できません。先にキャンセルしてください', 'error');
    } else {
      showToast('新しいセッション開始エラー: ' + ((err && err.message) || String(err)), 'error');
    }
  } finally {
    renderCenterChat();
  }
}

async function submitChatMessage() {
  const input = document.getElementById('chat-input');
  if (!input) return;
  const message = input.value.trim();
  const attachments = pendingChatAttachments.slice();
  if (!message && attachments.length === 0) return;
  const images = attachments.map(a => ({
    mimeType: a.mimeType,
    data: a.dataUrl.slice(a.dataUrl.indexOf(',') + 1)
  }));

  if (activeChatMode === 'group') {
    if (!state.botMode) {
      showToast('グループチャットには Bot フォルダの接続が必要です', 'error');
      openSettingsDialog('workspace', { target: 'botHome' });
      return;
    }
    const maxInput = document.getElementById('group-max-turns');
    const maxTurns = Math.min(30, Math.max(1, parseInt(maxInput?.value || '6', 10) || 6));
    const protocolSelect = document.getElementById('group-protocol');
    const protocol = (protocolSelect && protocolSelect.value) ? String(protocolSelect.value) : 'brainstorm';
    groupTurnMax = maxTurns;
    groupTurnCurrent = 0;
    const interrupt = groupChatRunning;
    groupChatRunning = true;
    renderCenterChat();
    try {
      const payload = {
        message,
        protocol,
        maxBotTurns: maxTurns,
        defaultResponderPersonaId: selectedPersonaId || 'default',
        interrupt
      };
      if (images.length) payload.images = images;
      const res = await api('/api/chat/group/send', 'POST', payload);
      input.value = '';
      clearChatAttachments();
      groupTurnCurrent = typeof res.botTurnsExecuted === 'number' ? res.botTurnsExecuted : groupTurnCurrent;
      const usedProtocol = res.protocol || protocol;
      showToast('グループ議論終了 [' + usedProtocol + ']: ' + (res.stopReason || 'done'), 'ok');
    } catch (err) {
      showToast('グループチャットエラー: ' + err.message, 'error');
    } finally {
      renderChatAttachmentPreview();
      groupChatRunning = false;
      await refreshActiveChatHistory();
    }
    return;
  }

  // Single chat
  const targetPid = state.botMode ? (selectedPersonaId || 'default') : 'mode_a';
  const ctxId = state.botMode ? ('chat:direct:' + targetPid) : 'chat:direct:mode_a';
  const streamKey = currentChatStreamKey();
  const list = getOrCreateTimeline(streamKey);
  const localEntryId = 'local_u_' + Date.now();
  list.push({
    entryId: localEntryId,
    streamContextId: streamKey,
    kind: 'user_message',
    text: message || ('[画像 ' + formatNumber(attachments.length) + ' 枚]'),
    timestampUtc: new Date().toISOString()
  });
  const act = getPersonaActivity(targetPid);
  act.speaking = true;
  renderLeftBotList();
  renderCenterChat();

  try {
    const payload = {
      message,
      targetPersonaId: state.botMode ? targetPid : undefined,
      contextId: ctxId
    };
    if (images.length) payload.images = images;
    await api('/api/chat/send', 'POST', payload);
    input.value = '';
    clearChatAttachments();
  } catch (err) {
    showToast('チャット送信エラー: ' + err.message, 'error');
    const idx = list.findIndex(e => e.entryId === localEntryId);
    if (idx >= 0) {
      list.splice(idx, 1);
    }
    renderChatAttachmentPreview();
    renderCenterChat();
  } finally {
    clearPersonaChatActivity(targetPid);
    streamingBubbleByKey.delete(streamKey + '::' + targetPid);
    renderLeftBotList();
    renderChatStreamIndicator();
    await refreshActiveChatHistory();
    scheduleStateOnlyRefresh();
  }
}

// Right Pane Tab 1: Horizontal 6-Column Kanban Board, Card Editor Dialog,
// Plan Squash Pre-Close Deadlock Guard, and Task Decomposition Preview ([D-3301]..[D-3307]).

let draggedCardId = '';
let pendingSquashTarget = null;
let pendingDeleteTarget = null;
let kanbanBulkMode = false;
const selectedBulkCardIds = new Set();

function getVisibleFilteredCards() {
  return (Array.isArray(state.cards) ? state.cards : [])
    .filter(matchesWorkspaceFilter)
    .filter(matchesExceptionFilter)
    .slice()
    .sort(compareCardsByPriority);
}

function updateBulkDeleteControls() {
  const bulkBtn = document.getElementById('btn-kanban-bulk-mode');
  const delSelBtn = document.getElementById('btn-kanban-delete-selected');
  const visibleIds = new Set(getVisibleFilteredCards().map(c => cardIdOf(c)));
  for (const id of Array.from(selectedBulkCardIds)) {
    if (!visibleIds.has(id)) selectedBulkCardIds.delete(id);
  }
  if (bulkBtn) {
    bulkBtn.setAttribute('aria-pressed', kanbanBulkMode ? 'true' : 'false');
    bulkBtn.textContent = kanbanBulkMode ? '一括整理を終了' : '一括整理';
    bulkBtn.className = 'subtle small';
  }
  if (delSelBtn) {
    delSelBtn.className = 'danger-ghost small tabular-nums' + (!kanbanBulkMode ? ' hidden' : '');
    delSelBtn.disabled = selectedBulkCardIds.size === 0;
    delSelBtn.textContent = '選択削除 (' + formatNumber(selectedBulkCardIds.size) + ')';
  }
}

function toggleKanbanBulkMode(forceState) {
  kanbanBulkMode = typeof forceState === 'boolean' ? forceState : !kanbanBulkMode;
  if (!kanbanBulkMode) {
    selectedBulkCardIds.clear();
  }
  updateBulkDeleteControls();
  renderKanbanBoard();
}

function populateCardEditorDropdowns(selectedDependsOnIds = []) {
  const personas = getEffectivePersonasList();
  const s = state.session || {};
  const models = Array.isArray(s.availableModels) ? s.availableModels : [];
  const efforts = Array.isArray(s.availableReasoningEfforts) && s.availableReasoningEfforts.length > 0
    ? s.availableReasoningEfforts
    : [
        { value: 'off', name: 'Off' },
        { value: 'low', name: 'Low' },
        { value: 'medium', name: 'Medium' },
        { value: 'high', name: 'High' },
        { value: 'max', name: 'Max' }
      ];

  const assigneeSel = document.getElementById('ce-assignee');
  const reviewerSel = document.getElementById('ce-reviewer');
  for (const sel of [assigneeSel, reviewerSel]) {
    if (!sel) continue;
    sel.replaceChildren();
    const blank = document.createElement('option');
    blank.value = '';
    blank.textContent = '(未指定 / 自動)';
    sel.appendChild(blank);
    for (const p of personas) {
      if (p.personaId === 'mode_a') continue;
      const opt = document.createElement('option');
      opt.value = p.personaId;
      opt.textContent = (p.displayName || p.personaId) + ' (@' + p.personaId + ')';
      sel.appendChild(opt);
    }
  }

  const parentSel = document.getElementById('ce-parent');
  if (parentSel) {
    parentSel.replaceChildren();
    const noneOpt = document.createElement('option');
    noneOpt.value = '';
    noneOpt.textContent = '(なし — ルートカード)';
    parentSel.appendChild(noneOpt);
    for (const c of (state.cards || [])) {
      const cid = cardIdOf(c);
      if (!cid || cid === editingCardId) continue;
      const opt = document.createElement('option');
      opt.value = cid;
      opt.textContent = cid + ': ' + (c.title || '');
      parentSel.appendChild(opt);
    }
  }

  const depListEl = document.getElementById('ce-depends-on-list');
  if (depListEl) {
    depListEl.replaceChildren();
    const selectedSet = new Set(
      Array.isArray(selectedDependsOnIds)
        ? selectedDependsOnIds.map(id => String(id).trim()).filter(Boolean)
        : []
    );
    const candidates = (state.cards || []).filter(c => {
      const cid = cardIdOf(c);
      return Boolean(cid) && cid !== editingCardId;
    });
    if (candidates.length === 0) {
      const empty = document.createElement('span');
      empty.className = 'muted-text';
      empty.textContent = '(選択可能な他カードがありません)';
      depListEl.appendChild(empty);
    } else {
      for (const c of candidates) {
        const cid = cardIdOf(c);
        const lbl = document.createElement('label');
        lbl.className = 'dep-checkbox-item';
        const cb = document.createElement('input');
        cb.type = 'checkbox';
        cb.value = cid;
        cb.checked = selectedSet.has(cid);
        lbl.appendChild(cb);
        lbl.appendChild(
          document.createTextNode(
            cid + ': ' + (c.title || cid) + ' [' + (c.state || 'backlog') + ']'
          )
        );
        depListEl.appendChild(lbl);
      }
    }
  }

  const modelSel = document.getElementById('ce-model');
  if (modelSel) {
    modelSel.replaceChildren();
    const defOpt = document.createElement('option');
    defOpt.value = '';
    defOpt.textContent = '未指定（担当プロファイルの設定モデルを使用）';
    modelSel.appendChild(defOpt);
    for (const m of models) {
      const opt = document.createElement('option');
      opt.value = m.value || m.id || '';
      opt.textContent = m.name || m.value || m.id || '';
      modelSel.appendChild(opt);
    }
  }

  const effortSel = document.getElementById('ce-reasoning-effort');
  if (effortSel) {
    effortSel.replaceChildren();
    const defOpt = document.createElement('option');
    defOpt.value = '';
    defOpt.textContent = '(プロファイル / セッション既定)';
    effortSel.appendChild(defOpt);
    for (const ef of efforts) {
      if (ef.value === 'default') continue;
      const opt = document.createElement('option');
      opt.value = ef.value || '';
      opt.textContent = ef.name || ef.value || '';
      effortSel.appendChild(opt);
    }
  }
}

function getBlockedReasonBadge(card) {
  const st = String((card && (card.rawState || card.state)) || '').toLowerCase();
  if (isStepLimitPausedCard(card)) {
    return { label: 'ループ上限一時停止（継続可能）', cls: 'step-limit' };
  }
  if (st === 'needs_input') return { label: 'NEEDS INPUT', cls: 'needs-input' };
  if (st === 'conflict' || (card && card.hasConflicts)) return { label: 'CONFLICT', cls: 'conflict' };
  if (st === 'failed') return { label: 'FAILED', cls: 'failed' };
  if (st === 'blocked') return { label: 'BLOCKED', cls: 'blocked' };
  return null;
}

function formatDiscussionEventKind(kind) {
  switch (String(kind || '').trim()) {
    case 'review_approved':
      return '承認';
    case 'review_rework':
      return '差し戻し';
    case 'review_findings_pending':
      return '自動レビュー所見';
    case 'review_error':
      return '自動レビューエラー';
    case 'step_limit_paused':
      return 'ループ上限一時停止';
    case 'step_limit_resumed':
      return '継続再開';
    case 'implementation_completed':
      return '実装完了';
    case 'human_comment':
      return 'コメント';
    case 'integration_started':
      return '本流統合開始';
    case 'integrated':
      return '本流統合完了';
    case 'integration_skipped_empty':
      return '変更なし統合完了';
    case 'integration_conflict':
      return '本流統合競合';
    case 'integration_failed':
      return '本流統合失敗';
    case 'plan_finalized':
      return 'プラン確定';
    case 'plan_finalizer_failed':
      return 'プラン確定失敗';
    case 'workspace_archived':
      return 'WS回収済み';
    case 'dependency_ready_promoted':
      return '依存解除→Ready昇格';
    case 'plan_squashed':
      return 'プラン一括Squash';
    default:
      return String(kind || '更新');
  }
}

function getSelectedDependsOnCardIds() {
  const depListEl = document.getElementById('ce-depends-on-list');
  if (!depListEl) return [];
  const selected = [];
  depListEl.querySelectorAll('input[type="checkbox"]').forEach(cb => {
    if (cb.checked && cb.value) selected.push(String(cb.value).trim());
  });
  return selected;
}

function getReviewStatusInfo(card) {
  const cid = cardIdOf(card);
  const st = String((card && (card.rawState || card.state)) || '').toLowerCase();
  if (st !== 'review') return null;

  const log = Array.isArray(card.discussionLog) ? card.discussionLog : [];
  const latestEntry = log.length > 0 ? log[log.length - 1] : null;
  const latestComment = latestEntry && latestEntry.message ? String(latestEntry.message).trim() : '';
  const diag = String(card.diagnosticReason || '');

  if (activeReviewCardIds.has(cid)) {
    return {
      label: '自動レビュー実行中 (@' + (card.reviewerPersonaId || 'reviewer') + ')',
      cls: 'accent',
      isRunning: true,
      hasFindings: false,
      latestComment
    };
  }
  if (!card.reviewerPersonaId) {
    return {
      label: '人間レビュー待ち',
      cls: 'subtle',
      isRunning: false,
      hasFindings: false,
      latestComment
    };
  }
  const latestKind = latestEntry ? String(latestEntry.eventKind || '') : '';
  if (diag === 'AUTO_REVIEW_ERROR' || latestKind === 'review_error') {
    return {
      label: '自動レビュー要確認',
      cls: 'failed',
      isRunning: false,
      hasFindings: true,
      latestComment
    };
  }
  if (diag.startsWith('AUTO_REVIEW_') || latestKind === 'review_findings_pending') {
    return {
      label: '自動レビュー所見あり・人間確認待ち',
      cls: 'needs-input',
      isRunning: false,
      hasFindings: true,
      latestComment
    };
  }
  return {
    label: '自動レビュー待機中 (@' + card.reviewerPersonaId + ')',
    cls: 'subtle',
    isRunning: false,
    hasFindings: false,
    latestComment
  };
}

function updateCardEditorEffectiveModelsPreview() {
  const previewEl = document.getElementById('ce-effective-models-preview');
  if (!previewEl) return;
  previewEl.replaceChildren();
  const assignedModel = (document.getElementById('ce-model')?.value || '').trim();
  const assigneePersonaId = (document.getElementById('ce-assignee')?.value || '').trim();
  const reviewerPersonaId = (document.getElementById('ce-reviewer')?.value || '').trim();
  const predicted = resolvePredictedCardModels({
    assignedModel,
    assigneePersonaId,
    reviewerPersonaId
  });

  const execRow = document.createElement('div');
  execRow.className = 'preview-model-row';
  const execLbl = document.createElement('strong');
  execLbl.textContent = '実行予定モデル: ';
  execRow.appendChild(execLbl);
  execRow.appendChild(document.createTextNode(predicted.executor.model + ' '));
  const execBadge = document.createElement('span');
  execBadge.className = 'badge' + (predicted.executor.warning ? ' failed' : ' accent');
  execBadge.textContent = predicted.executor.reasonLabel;
  execRow.appendChild(execBadge);
  previewEl.appendChild(execRow);

  const revRow = document.createElement('div');
  revRow.className = 'preview-model-row';
  const revLbl = document.createElement('strong');
  revLbl.textContent = 'レビュー予定モデル: ';
  revRow.appendChild(revLbl);
  revRow.appendChild(document.createTextNode(predicted.reviewer.model + ' '));
  if (predicted.reviewer.reasonLabel) {
    const revBadge = document.createElement('span');
    revBadge.className = 'badge' + (predicted.reviewer.warning ? ' failed' : ' subtle');
    revBadge.textContent = predicted.reviewer.reasonLabel;
    revRow.appendChild(revBadge);
  }
  previewEl.appendChild(revRow);
}

async function reorderCardAction(cardId, position, laneKey) {
  try {
    await api('/api/board/reorder', 'POST', {
      cardId,
      position,
      column: laneKey
    });
    scheduleStateOnlyRefresh();
  } catch (err) {
    showToast('順列変更エラー: ' + err.message, 'error');
  }
}

async function startOrResumeCard(card) {
  const cid = cardIdOf(card);
  if (!cid) return;
  clearKanbanErrorBanner();
  const st = String(card.rawState || card.state || '').toLowerCase();
  try {
    if (state.botMode) {
      const origin = {
        originChatContextId: currentChatStreamKey(),
        originPersonaId: selectedPersonaId
      };
      if (st === 'ready') {
        await api('/api/board/dispatch', 'POST', {
          cardId: cid,
          ...origin
        });
      } else if (st === 'paused') {
        await api('/api/board/transition', 'POST', {
          cardId: cid,
          toState: 'in_progress',
          actorType: 'human',
          ...origin,
          reasoningEffort: card.assignedReasoningEffort || undefined
        });
      } else {
        await api('/api/board/transition', 'POST', {
          cardId: cid,
          toState: 'ready',
          actorType: 'human',
          ...origin,
          reasoningEffort: card.assignedReasoningEffort || undefined
        });
      }
    } else {
      await api('/api/cards/run', 'POST', {
        taskId: cid,
        prompt: card.description || card.title,
        model: card.assignedModel || undefined,
        reasoningEffort: card.assignedReasoningEffort || undefined
      });
    }
    showToast('カードを開始しました: ' + cid, 'ok');
    scheduleStateOnlyRefresh();
  } catch (err) {
    const mapped = resolveBoardActionErrorMessage(err, { cardId: cid });
    showKanbanErrorBanner(mapped);
    showToast('カード開始エラー: ' + mapped, 'error');
  }
}

function renderKanbanBoard() {
  const laneKeys = ['backlog', 'ready', 'in_progress', 'blocked', 'review', 'done'];
  const grouped = {};
  for (const k of laneKeys) grouped[k] = [];

  const cards = getVisibleFilteredCards();

  for (const c of cards) {
    const lane = canonicalLaneForCard(c, state.pendingPermissions);
    if (grouped[lane]) grouped[lane].push(c);
    else grouped.backlog.push(c);
  }

  const clearDoneBtn = document.getElementById('btn-lane-clear-done');
  if (clearDoneBtn) {
    const doneCount = grouped.done.length;
    clearDoneBtn.disabled = doneCount === 0;
    clearDoneBtn.title = doneCount > 0
      ? ('表示中の Done カード (' + formatNumber(doneCount) + '件) を一斉削除')
      : '削除対象の Done カードはありません';
  }
  updateBulkDeleteControls();

  for (const laneKey of laneKeys) {
    const bodyEl = document.getElementById('lane-' + laneKey);
    const countEl = document.getElementById('count-' + laneKey);
    const list = grouped[laneKey];
    if (countEl) countEl.textContent = formatNumber(list.length);
    if (!bodyEl) continue;
    bodyEl.replaceChildren();
    bodyEl.ondragover = (ev) => {
      ev.preventDefault();
    };
    bodyEl.ondrop = async (ev) => {
      ev.preventDefault();
      const fromId = draggedCardId || (ev.dataTransfer && ev.dataTransfer.getData('text/plain'));
      draggedCardId = '';
      if (!fromId) return;
      const fromCard = (state.cards || []).find(item => cardIdOf(item) === fromId);
      if (!fromCard) return;
      const fromLane = canonicalLaneForCard(fromCard, state.pendingPermissions);
      if (fromLane !== laneKey && laneKey === 'ready') {
        await startOrResumeCard(fromCard);
      }
    };

    for (const card of list) {
      const cid = cardIdOf(card);
      const cardEl = document.createElement('article');
      cardEl.className = 'kanban-card';
      cardEl.setAttribute('data-card-id', cid);
      cardEl.draggable = true;

      cardEl.addEventListener('dragstart', (ev) => {
        draggedCardId = cid;
        if (ev.dataTransfer) {
          ev.dataTransfer.effectAllowed = 'move';
          ev.dataTransfer.setData('text/plain', cid);
        }
      });
      cardEl.addEventListener('dragover', (ev) => {
        ev.preventDefault();
        cardEl.classList.add('drag-over');
      });
      cardEl.addEventListener('dragleave', () => {
        cardEl.classList.remove('drag-over');
      });
      cardEl.addEventListener('drop', async (ev) => {
        ev.preventDefault();
        ev.stopPropagation();
        cardEl.classList.remove('drag-over');
        const fromId = draggedCardId || (ev.dataTransfer && ev.dataTransfer.getData('text/plain'));
        draggedCardId = '';
        if (!fromId || fromId === cid) return;
        const fromCard = (state.cards || []).find(item => cardIdOf(item) === fromId);
        const fromLane = fromCard ? canonicalLaneForCard(fromCard, state.pendingPermissions) : laneKey;
        if (fromCard && fromLane !== laneKey && laneKey === 'ready') {
          await startOrResumeCard(fromCard);
          return;
        }
        const laneIds = list.map(item => cardIdOf(item)).filter(id => id !== fromId);
        const targetIdx = laneIds.indexOf(cid);
        laneIds.splice(targetIdx >= 0 ? targetIdx : laneIds.length, 0, fromId);
        try {
          await api('/api/board/reorder', 'POST', {
            orderedCardIds: laneIds,
            column: laneKey
          });
          scheduleStateOnlyRefresh();
        } catch (err) {
          showToast('並び替えエラー: ' + err.message, 'error');
        }
      });

      cardEl.addEventListener('click', () => {
        if (kanbanBulkMode) {
          if (selectedBulkCardIds.has(cid)) selectedBulkCardIds.delete(cid);
          else selectedBulkCardIds.add(cid);
          cardEl.classList.toggle('bulk-selected', selectedBulkCardIds.has(cid));
          const cb = cardEl.querySelector('.card-bulk-check');
          if (cb) cb.checked = selectedBulkCardIds.has(cid);
          updateBulkDeleteControls();
          return;
        }
        openCardEditorDialog('edit', card);
      });

      if (kanbanBulkMode) {
        const isSel = selectedBulkCardIds.has(cid);
        if (isSel) cardEl.classList.add('bulk-selected');
        const bulkRow = document.createElement('label');
        bulkRow.className = 'card-bulk-row';
        bulkRow.addEventListener('click', (ev) => ev.stopPropagation());
        const cb = document.createElement('input');
        cb.type = 'checkbox';
        cb.className = 'card-bulk-check';
        cb.checked = isSel;
        cb.addEventListener('change', () => {
          if (cb.checked) selectedBulkCardIds.add(cid);
          else selectedBulkCardIds.delete(cid);
          cardEl.classList.toggle('bulk-selected', cb.checked);
          updateBulkDeleteControls();
        });
        const lbl = document.createElement('span');
        lbl.textContent = '削除対象に選択';
        bulkRow.appendChild(cb);
        bulkRow.appendChild(lbl);
        cardEl.appendChild(bulkRow);
      }

      const badges = document.createElement('div');
      badges.className = 'badge-row';

      const blockedBadge = getBlockedReasonBadge(card);
      if (blockedBadge) {
        const b = document.createElement('span');
        b.className = 'badge ' + blockedBadge.cls;
        b.textContent = blockedBadge.label;
        badges.appendChild(b);
      }

      const idBadge = document.createElement('span');
      idBadge.className = 'badge';
      idBadge.textContent = cid;
      badges.appendChild(idBadge);

      if (card.assigneePersonaId) {
        const ab = document.createElement('span');
        ab.className = 'badge accent';
        ab.textContent = '@' + card.assigneePersonaId;
        badges.appendChild(ab);
      }
      if (card.reviewerPersonaId) {
        const rb = document.createElement('span');
        rb.className = 'badge subtle';
        rb.textContent = 'rev:@' + card.reviewerPersonaId;
        badges.appendChild(rb);
      }
      if (card.assignedReasoningEffort) {
        const eb = document.createElement('span');
        eb.className = 'badge';
        eb.textContent = 'effort: ' + card.assignedReasoningEffort;
        badges.appendChild(eb);
      }
      if (card.queued) {
        const qb = document.createElement('span');
        qb.className = 'badge accent tabular-nums';
        qb.textContent = 'queued #' + formatNumber(card.queuePosition || 1);
        badges.appendChild(qb);
      }

      const rawCardState = String(card.rawState || card.state || '').toLowerCase();
      const unmetDeps = Array.isArray(card.unmetDependencyCardIds)
        ? card.unmetDependencyCardIds
        : [];
      if (rawCardState === 'backlog' && unmetDeps.length > 0) {
        const db = document.createElement('span');
        db.className = 'badge dep-wait tabular-nums';
        db.textContent = '依存待機 (' + formatNumber(unmetDeps.length) + ')';
        db.title = '待機中の先行カード: ' + unmetDeps.join(', ');
        badges.appendChild(db);
      }

      const integBadge = formatIntegrationBadgeInfo(card);
      if (integBadge) {
        const ib = document.createElement('span');
        ib.className = 'badge ' + integBadge.cls;
        ib.textContent = integBadge.label;
        badges.appendChild(ib);
      }

      if (card.workspaceArchived === true) {
        const wb = document.createElement('span');
        wb.className = 'badge ws-archived';
        wb.textContent = 'WS回収済';
        badges.appendChild(wb);
      }
      cardEl.appendChild(badges);

      const titleEl = document.createElement('div');
      titleEl.className = 'card-title';
      titleEl.textContent = card.title || cid;
      cardEl.appendChild(titleEl);

      if (card.description) {
        const sub = document.createElement('div');
        sub.className = 'card-sub';
        sub.textContent = String(card.description).slice(0, 90);
        cardEl.appendChild(sub);
      }

      // Live tool / subprocess indicator on active card ([D-1517], [D-3301]) — status-dot + text
      const cardToolsMap = activeToolsByCardId.get(cid);
      if (cardToolsMap && cardToolsMap.size > 0) {
        const toolsArr = Array.from(cardToolsMap.values());
        const subproc = toolsArr.find(t => t && t.isSubprocess);
        const latestTool = subproc || toolsArr[toolsArr.length - 1];
        if (latestTool) {
          const liveRow = document.createElement('div');
          liveRow.className = 'card-live-tool';
          const dot = document.createElement('span');
          dot.className = 'status-dot';
          liveRow.appendChild(dot);
          const prefix = latestTool.isSubprocess ? 'サブプロセス: ' : 'ツール: ';
          liveRow.appendChild(
            document.createTextNode(prefix + String(latestTool.title || latestTool.syscallName || 'tool').slice(0, 48))
          );
          cardEl.appendChild(liveRow);
        }
      }

      // Review 3-category badge & latest comment summary ([D-1518], [D-3301])
      const reviewInfo = getReviewStatusInfo(card);
      if (reviewInfo) {
        const revRow = document.createElement('div');
        revRow.className = 'badge-row';
        const revBadge = document.createElement('span');
        revBadge.className = 'badge ' + reviewInfo.cls;
        revBadge.textContent = reviewInfo.label;
        revRow.appendChild(revBadge);
        cardEl.appendChild(revRow);
        if (reviewInfo.latestComment) {
          const cmt = document.createElement('div');
          cmt.className = 'card-sub card-review-summary';
          cmt.textContent = reviewInfo.latestComment.slice(0, 100);
          cardEl.appendChild(cmt);
        }
      }

      // Predicted effective model badge footer ([D-1518])
      const predModels = resolvePredictedCardModels({
        assignedModel: card.assignedModel,
        assigneePersonaId: card.assigneePersonaId,
        reviewerPersonaId: card.reviewerPersonaId
      });
      const modelFoot = document.createElement('div');
      modelFoot.className = 'card-model-footer';
      const shortExec = predModels.executor.model.includes('/')
        ? predModels.executor.model.split('/').slice(1).join('/')
        : predModels.executor.model;
      let footText = 'Model: ' + shortExec + ' (' + predModels.executor.reasonLabel + ')';
      if (String(card.rawState || card.state || '').toLowerCase() === 'review' && card.reviewerPersonaId) {
        const shortRev = predModels.reviewer.model.includes('/')
          ? predModels.reviewer.model.split('/').slice(1).join('/')
          : predModels.reviewer.model;
        footText += ' | Rev: ' + shortRev;
      }
      modelFoot.textContent = footText;
      cardEl.appendChild(modelFoot);

      const reorderRow = document.createElement('div');
      reorderRow.className = 'card-reorder-row';

      const btnTop = document.createElement('button');
      btnTop.type = 'button';
      btnTop.className = 'ghost small';
      btnTop.textContent = '先頭';
      btnTop.title = '先頭へ移動';
      btnTop.addEventListener('click', (ev) => {
        ev.stopPropagation();
        reorderCardAction(cid, 'top', laneKey);
      });
      reorderRow.appendChild(btnTop);

      const btnUp = document.createElement('button');
      btnUp.type = 'button';
      btnUp.className = 'ghost small';
      btnUp.textContent = '上へ';
      btnUp.title = '上へ移動';
      btnUp.addEventListener('click', (ev) => {
        ev.stopPropagation();
        reorderCardAction(cid, 'up', laneKey);
      });
      reorderRow.appendChild(btnUp);

      const btnDown = document.createElement('button');
      btnDown.type = 'button';
      btnDown.className = 'ghost small';
      btnDown.textContent = '下へ';
      btnDown.title = '下へ移動';
      btnDown.addEventListener('click', (ev) => {
        ev.stopPropagation();
        reorderCardAction(cid, 'down', laneKey);
      });
      reorderRow.appendChild(btnDown);

      const st = String(card.rawState || card.state || '').toLowerCase();
      if (st === 'backlog' || st === 'ready' || st === 'paused' || st === 'todo') {
        const sp = document.createElement('span');
        sp.className = 'spacer';
        reorderRow.appendChild(sp);

        const startBtn = document.createElement('button');
        startBtn.type = 'button';
        startBtn.className = 'subtle small';
        startBtn.textContent = '開始';
        startBtn.addEventListener('click', (ev) => {
          ev.stopPropagation();
          startOrResumeCard(card);
        });
        reorderRow.appendChild(startBtn);
      } else if (isStepLimitPausedCard(card)) {
        const sp = document.createElement('span');
        sp.className = 'spacer';
        reorderRow.appendChild(sp);

        const contBtn = document.createElement('button');
        contBtn.type = 'button';
        contBtn.className = 'subtle small btn-continue-paused';
        contBtn.textContent = '続けて';
        contBtn.disabled = continuingCardIds.has(cid);
        contBtn.addEventListener('click', (ev) => {
          ev.stopPropagation();
          contBtn.disabled = true;
          continuePausedCard(cid);
        });
        reorderRow.appendChild(contBtn);
      } else if (st === 'review' && card.reviewerPersonaId && !activeReviewCardIds.has(cid)) {
        const sp = document.createElement('span');
        sp.className = 'spacer';
        reorderRow.appendChild(sp);

        const runRevBtn = document.createElement('button');
        runRevBtn.type = 'button';
        runRevBtn.className = 'subtle small btn-run-review';
        runRevBtn.textContent = (reviewInfo && reviewInfo.hasFindings) ? '自動レビューを再実行' : '自動レビューを実行';
        runRevBtn.addEventListener('click', (ev) => {
          ev.stopPropagation();
          triggerManualBoardReview(cid, card.reviewerPersonaId);
        });
        reorderRow.appendChild(runRevBtn);
      } else {
        const sp = document.createElement('span');
        sp.className = 'spacer';
        reorderRow.appendChild(sp);
      }

      const quickDelBtn = document.createElement('button');
      quickDelBtn.type = 'button';
      quickDelBtn.className = 'danger-ghost small card-quick-delete';
      quickDelBtn.textContent = '削除';
      quickDelBtn.title = 'このカードを削除';
      quickDelBtn.addEventListener('click', (ev) => {
        ev.stopPropagation();
        openCardDeleteDialog(card);
      });
      reorderRow.appendChild(quickDelBtn);

      cardEl.appendChild(reorderRow);
      bodyEl.appendChild(cardEl);
    }
  }
}

function validateCardEditorSegregation() {
  const assignee = (document.getElementById('ce-assignee')?.value || '').trim();
  const reviewer = (document.getElementById('ce-reviewer')?.value || '').trim();
  const warnEl = document.getElementById('ce-validation-warn');
  if (!warnEl) return true;
  if (assignee && reviewer && assignee === reviewer) {
    warnEl.textContent = '職務分掌エラー: 担当プロファイル (Assignee) と独立レビュアー (Reviewer) に同一プロファイルは指定できません。';
    warnEl.classList.remove('hidden');
    return false;
  }
  if (cardEditorMode !== 'edit' && state.botMode) {
    const autoStart = Boolean(document.getElementById('ce-autostart')?.checked);
    if (autoStart && !assignee) {
      warnEl.textContent = 'Bot モードで「作成と同時に実行開始」を使うには担当プロファイル (Assignee) を選択してください。';
      warnEl.classList.remove('hidden');
      return false;
    }
  }
  warnEl.textContent = '';
  warnEl.classList.add('hidden');
  return true;
}

function openCardEditorDialog(mode, card) {
  const dlg = document.getElementById('card-editor-dialog');
  if (!dlg) return;

  cardEditorMode = mode === 'edit' && card ? 'edit' : 'create';
  editingCardId = cardEditorMode === 'edit' ? cardIdOf(card) : '';
  const c = card || {};
  populateCardEditorDropdowns(Array.isArray(c.dependsOnCardIds) ? c.dependsOnCardIds : []);

  const heading = document.getElementById('card-editor-heading');
  const submitBtn = document.getElementById('btn-ce-submit');
  const decBtn = document.getElementById('btn-ce-decompose');
  const govSec = document.getElementById('ce-governance-section');
  const autoWrap = document.getElementById('ce-autostart-wrap');
  const modeWrap = document.getElementById('ce-mode-wrap');

  if (heading) {
    heading.textContent = cardEditorMode === 'edit'
      ? ('タスク詳細: ' + editingCardId)
      : '新規タスク作成';
  }
  if (submitBtn) submitBtn.textContent = cardEditorMode === 'edit' ? '保存' : '作成';
  if (decBtn) decBtn.classList.toggle('hidden', cardEditorMode !== 'edit');
  if (govSec) govSec.classList.toggle('hidden', cardEditorMode !== 'edit');
  if (autoWrap) autoWrap.classList.toggle('hidden', cardEditorMode === 'edit');
  if (modeWrap) modeWrap.classList.toggle('hidden', state.botMode || cardEditorMode === 'edit');

  const b = c.budget || {};
  const setVal = (id, val) => {
    const el = document.getElementById(id);
    if (el) el.value = val == null ? '' : String(val);
  };

  setVal('ce-title', c.title || '');
  setVal('ce-description', c.description || '');
  setVal('ce-acceptance', c.acceptanceCriteria || '');
  setVal('ce-assignee', c.assigneePersonaId || '');
  setVal('ce-reviewer', c.reviewerPersonaId || '');
  setVal('ce-target-workspace', c.targetWorkspaceDir || '');
  setVal('ce-parent', c.parentTaskId || '');
  setVal('ce-model', c.assignedModel || '');
  setVal('ce-reasoning-effort', c.assignedReasoningEffort || '');
  setVal('ce-max-reworks', c.maxReworks != null ? c.maxReworks : '');
  setVal('ce-max-replans', c.maxReplans != null ? c.maxReplans : '');
  setVal('ce-budget-total', b.maxTotalTokens != null ? b.maxTotalTokens : '');
  setVal('ce-budget-uncached', b.maxUncachedPromptTokens != null ? b.maxUncachedPromptTokens : '');
  setVal('ce-budget-cost', b.maxCostMicroUsd != null ? b.maxCostMicroUsd : '');

  validateCardEditorSegregation();
  updateCardEditorEffectiveModelsPreview();

  if (cardEditorMode === 'edit') {
    renderCardEditorGovernance(c);
  }

  if (typeof dlg.showModal === 'function' && !dlg.open) {
    dlg.showModal();
  }
  if (typeof renderPermissions === 'function') {
    renderPermissions();
  }
}

function renderCardEditorGovernance(card) {
  const cid = cardIdOf(card);
  const metaEl = document.getElementById('ce-governance-meta');
  const budgetEl = document.getElementById('ce-budget-meters');
  const niBox = document.getElementById('ce-needs-input-box');
  const rwWrap = document.getElementById('ce-rework-wrap');
  const actionBar = document.getElementById('ce-action-bar');

  if (metaEl) {
    metaEl.replaceChildren();
    const rows = [
      ['State', card.state || '-'],
      ['workingChangeId', card.workingChangeId || '-'],
      ['implementedByPersonaIds', Array.isArray(card.implementedByPersonaIds) && card.implementedByPersonaIds.length > 0 ? card.implementedByPersonaIds.join(', ') : '(none)'],
      ['reworkCount', formatRatio(card.reworkCount || 0, card.maxReworks != null ? card.maxReworks : 3)],
      ['sortOrder', card.sortOrder != null ? formatNumber(card.sortOrder) : '-'],
      ['originChatContextId', card.originChatContextId || '-'],
      ['dependsOnCardIds', Array.isArray(card.dependsOnCardIds) && card.dependsOnCardIds.length > 0 ? card.dependsOnCardIds.join(', ') : '(none)'],
      ['unmetDependencyCardIds', Array.isArray(card.unmetDependencyCardIds) && card.unmetDependencyCardIds.length > 0 ? card.unmetDependencyCardIds.join(', ') : '(none)'],
      ['integrationStatus', card.integrationStatus || 'not_integrated'],
      ['integratedCommitId', card.integratedCommitId || '-'],
      ['squashedCommitId', card.squashedCommitId || '-'],
      ['workspaceArchived', String(Boolean(card.workspaceArchived))]
    ];
    for (const [k, v] of rows) {
      const div = document.createElement('div');
      const strong = document.createElement('strong');
      strong.textContent = k + ': ';
      div.appendChild(strong);
      div.appendChild(document.createTextNode(v));
      metaEl.appendChild(div);
    }
  }

  if (budgetEl) {
    budgetEl.replaceChildren();
    const b = card.budget || {};
    const tUsed = b.consumedTotalTokens || 0;
    const tMax = b.maxTotalTokens != null ? b.maxTotalTokens : '-';
    const uUsed = b.consumedUncachedPromptTokens || 0;
    const uMax = b.maxUncachedPromptTokens != null ? b.maxUncachedPromptTokens : '-';
    const line = document.createElement('div');
    line.textContent =
      'Tokens: ' + formatRatio(tUsed, tMax) +
      ' | consumedUncachedPromptTokens: ' + formatRatio(uUsed, uMax);
    budgetEl.appendChild(line);
  }

  const st = String(card.rawState || card.state || '').toLowerCase();
  if (niBox) {
    const hasNi = st === 'needs_input';
    const isStepLimit = isStepLimitPausedCard(card);
    niBox.classList.toggle('hidden', !hasNi);
    if (hasNi) {
      const pi = card.pendingInput || {};
      const rEl = document.getElementById('ce-needs-input-reason');
      const qEl = document.getElementById('ce-needs-input-question');
      const sEl = document.getElementById('ce-needs-input-summary');
      const oEl = document.getElementById('ce-needs-input-options');
      const ansEl = document.getElementById('ce-needs-input-answer');
      const contBtn = document.getElementById('btn-ce-continue-run');
      if (rEl) {
        rEl.textContent = isStepLimit ? 'ループ上限一時停止（継続可能）' : 'NEEDS INPUT';
        rEl.className = 'badge ' + (isStepLimit ? 'step-limit' : 'needs-input');
      }
      if (contBtn) {
        contBtn.textContent = '続けて再開';
        contBtn.classList.toggle('hidden', !isStepLimit);
        contBtn.disabled = continuingCardIds.has(cid);
      }
      if (qEl) qEl.textContent = pi.question || (isStepLimit ? 'ループ上限に到達して一時停止しています。「続けて再開」を押して続行できます。' : '回答を入力してください');
      if (sEl) sEl.textContent = pi.contextSummary || '';
      if (ansEl) ansEl.value = '';
      if (oEl) {
        oEl.replaceChildren();
        for (const opt of (Array.isArray(pi.options) ? pi.options : [])) {
          const btn = document.createElement('button');
          btn.type = 'button';
          btn.className = 'subtle small';
          btn.textContent = String(opt);
          btn.addEventListener('click', () => {
            if (ansEl) ansEl.value = String(opt);
          });
          oEl.appendChild(btn);
        }
      }
    }
  }

  if (rwWrap) {
    rwWrap.classList.toggle('hidden', st !== 'review');
  }

  if (actionBar) {
    actionBar.replaceChildren();

    if (st === 'backlog' || st === 'ready' || st === 'paused' || st === 'todo') {
      const startBtn = document.createElement('button');
      startBtn.type = 'button';
      startBtn.className = 'subtle small';
      startBtn.textContent = '実行開始';
      startBtn.addEventListener('click', async () => {
        await startOrResumeCard(card);
        const dlg = document.getElementById('card-editor-dialog');
        if (dlg && dlg.open) dlg.close();
      });
      actionBar.appendChild(startBtn);
    }

    const diffBtn = document.createElement('button');
    diffBtn.type = 'button';
    diffBtn.className = 'subtle small';
    diffBtn.textContent = '差分 (jj diff)';
    diffBtn.addEventListener('click', () => openDiffViewerDialog(cid, card.title));
    actionBar.appendChild(diffBtn);

    if (st === 'review') {
      if (card.reviewerPersonaId && !activeReviewCardIds.has(cid)) {
        const revInfo = getReviewStatusInfo(card);
        const runRevBtn = document.createElement('button');
        runRevBtn.id = 'btn-ce-run-review';
        runRevBtn.type = 'button';
        runRevBtn.className = 'subtle small';
        runRevBtn.textContent = (revInfo && revInfo.hasFindings) ? '自動レビューを再実行' : '自動レビューを実行';
        runRevBtn.addEventListener('click', async () => {
          await triggerManualBoardReview(cid, card.reviewerPersonaId);
          const dlg = document.getElementById('card-editor-dialog');
          if (dlg && dlg.open) dlg.close();
        });
        actionBar.appendChild(runRevBtn);
      }

      const approveBtn = document.createElement('button');
      approveBtn.type = 'button';
      approveBtn.className = 'subtle small';
      approveBtn.textContent = '承認して完了';
      approveBtn.addEventListener('click', async () => {
        try {
          await api('/api/board/transition', 'POST', {
            cardId: cid,
            toState: 'done',
            actorType: 'human'
          });
          showToast('承認して完了しました', 'ok');
          const dlg = document.getElementById('card-editor-dialog');
          if (dlg && dlg.open) dlg.close();
          scheduleStateOnlyRefresh();
        } catch (err) {
          showToast('承認エラー: ' + err.message, 'error');
        }
      });
      actionBar.appendChild(approveBtn);
    }

    const editWsBtn = document.createElement('button');
    editWsBtn.type = 'button';
    editWsBtn.className = 'subtle small';
    editWsBtn.textContent = 'ワークスペースファイル編集';
    editWsBtn.addEventListener('click', () => {
      editingTaskId = cid;
      const tidEl = document.getElementById('edit-task-id');
      if (tidEl) tidEl.textContent = cid;
      const editDlg = document.getElementById('edit-dialog');
      if (editDlg && typeof editDlg.showModal === 'function') editDlg.showModal();
    });
    actionBar.appendChild(editWsBtn);

    if (isPostApprovalIntegrationEscalation(card)) {
      const retryBtn = document.createElement('button');
      retryBtn.id = 'btn-ce-retry-integrate';
      retryBtn.type = 'button';
      retryBtn.className = 'subtle small';
      retryBtn.textContent = '本流へ再統合';
      retryBtn.addEventListener('click', async () => {
        try {
          await retryIntegrateCardApi(cid);
          showToast('本流への再統合を実行しました: ' + cid, 'ok');
          const dlg = document.getElementById('card-editor-dialog');
          if (dlg && dlg.open) dlg.close();
          scheduleStateOnlyRefresh();
        } catch (err) {
          showToast('再統合エラー: ' + err.message, 'error');
        }
      });
      actionBar.appendChild(retryBtn);
    }

    if (st === 'done' && !card.workspaceArchived) {
      const archiveBtn = document.createElement('button');
      archiveBtn.id = 'btn-ce-archive-ws';
      archiveBtn.type = 'button';
      archiveBtn.className = 'subtle small';
      archiveBtn.textContent = 'WSアーカイブ';
      archiveBtn.addEventListener('click', async () => {
        try {
          const res = await archiveCardApi(cid, false);
          const count = Array.isArray(res && res.archivedCardIds) ? res.archivedCardIds.length : 1;
          showToast('WS をアーカイブしました (' + formatNumber(count) + '件)', 'ok');
          const dlg = document.getElementById('card-editor-dialog');
          if (dlg && dlg.open) dlg.close();
          scheduleStateOnlyRefresh();
        } catch (err) {
          showToast('アーカイブエラー: ' + err.message, 'error');
        }
      });
      actionBar.appendChild(archiveBtn);
    }

    const acceptanceHeader = parsePlanAcceptanceHeader(card);
    if (
      acceptanceHeader &&
      st === 'done' &&
      String(card.integrationStatus || '').toLowerCase() === 'integrated' &&
      !card.squashedCommitId
    ) {
      const squashBtn = document.createElement('button');
      squashBtn.id = 'btn-ce-plan-squash';
      squashBtn.type = 'button';
      squashBtn.className = 'subtle small';
      squashBtn.textContent = 'プラン一括 Squash';
      squashBtn.addEventListener('click', () => {
        openPlanSquashDialog(acceptanceHeader.planDir, cid);
      });
      actionBar.appendChild(squashBtn);
    }

    const deleteBtn = document.createElement('button');
    deleteBtn.id = 'btn-ce-delete-card';
    deleteBtn.type = 'button';
    deleteBtn.className = 'danger-ghost small';
    deleteBtn.textContent = 'カード削除';
    deleteBtn.addEventListener('click', () => {
      openCardDeleteDialog(card);
    });
    actionBar.appendChild(deleteBtn);
  }

  // Review results & discussionLog timeline ([D-1518], strictly DOM textContent)
  const discList = document.getElementById('ce-discussion-list');
  if (discList) {
    discList.replaceChildren();
    const entries = Array.isArray(card.discussionLog) ? card.discussionLog : [];
    if (entries.length === 0) {
      const empty = document.createElement('div');
      empty.className = 'muted-text';
      empty.style.padding = '8px 10px';
      empty.textContent = '(ディスカッション・レビュー履歴はまだありません)';
      discList.appendChild(empty);
    } else {
      for (const entry of entries) {
        const item = document.createElement('div');
        item.className = 'discussion-entry';

        const head = document.createElement('div');
        head.className = 'discussion-entry-head';

        const actorSpan = document.createElement('strong');
        const actorId = entry.actorId || entry.actorPersonaId || 'system';
        const actorType = entry.actorType ? (' (' + entry.actorType + ')') : '';
        actorSpan.textContent = '@' + actorId + actorType;
        head.appendChild(actorSpan);

        const kindBadge = document.createElement('span');
        kindBadge.className = 'badge';
        kindBadge.textContent = formatDiscussionEventKind(entry.eventKind);
        head.appendChild(kindBadge);

        if (entry.fromState || entry.toState) {
          const trans = document.createElement('span');
          trans.className = 'muted-text';
          trans.textContent = (entry.fromState || '?') + ' → ' + (entry.toState || '?');
          head.appendChild(trans);
        }

        if (entry.timestampUtc) {
          const ts = document.createElement('span');
          ts.className = 'muted-text tabular-nums';
          ts.textContent = formatDateTime(entry.timestampUtc);
          head.appendChild(ts);
        }

        item.appendChild(head);

        const body = document.createElement('div');
        body.className = 'discussion-entry-body';
        body.textContent = entry.message;
        item.appendChild(body);

        discList.appendChild(item);
      }
    }
  }
}

async function submitCardEditorForm() {
  if (!validateCardEditorSegregation()) return;

  const title = (document.getElementById('ce-title')?.value || '').trim();
  if (!title) {
    showToast('タイトルは必須です', 'error');
    return;
  }

  const numOrUndef = (id) => {
    const raw = (document.getElementById(id)?.value || '').trim();
    if (!raw) return undefined;
    const n = parseInt(raw, 10);
    return Number.isFinite(n) ? n : undefined;
  };
  const strOrUndef = (id) => {
    const raw = (document.getElementById(id)?.value || '').trim();
    return raw ? raw : undefined;
  };

  const budget = {};
  const bTotal = numOrUndef('ce-budget-total');
  const bUncached = numOrUndef('ce-budget-uncached');
  const bCost = numOrUndef('ce-budget-cost');
  if (bTotal !== undefined) budget.maxTotalTokens = bTotal;
  if (bUncached !== undefined) budget.maxUncachedPromptTokens = bUncached;
  if (bCost !== undefined) budget.maxCostMicroUsd = bCost;

  const dlg = document.getElementById('card-editor-dialog');
  const dependsOnCardIds = getSelectedDependsOnCardIds();

  try {
    if (cardEditorMode === 'edit' && editingCardId) {
      const patch = {
        cardId: editingCardId,
        title,
        description: document.getElementById('ce-description')?.value || '',
        acceptanceCriteria: document.getElementById('ce-acceptance')?.value || '',
        assigneePersonaId: strOrUndef('ce-assignee') || null,
        reviewerPersonaId: strOrUndef('ce-reviewer') || null,
        targetWorkspaceDir: strOrUndef('ce-target-workspace'),
        parentTaskId: strOrUndef('ce-parent') || null,
        dependsOnCardIds,
        assignedModel: strOrUndef('ce-model') || null,
        assignedReasoningEffort: strOrUndef('ce-reasoning-effort') || null,
        maxReworks: numOrUndef('ce-max-reworks'),
        maxReplans: numOrUndef('ce-max-replans'),
        budget: Object.keys(budget).length > 0 ? budget : undefined
      };
      await api('/api/board/update', 'POST', patch);
      showToast('タスクを更新しました: ' + editingCardId, 'ok');
    } else if (state.botMode) {
      await api('/api/board/create', 'POST', {
        title,
        description: document.getElementById('ce-description')?.value || '',
        acceptanceCriteria: document.getElementById('ce-acceptance')?.value || '',
        assigneePersonaId: strOrUndef('ce-assignee'),
        reviewerPersonaId: strOrUndef('ce-reviewer'),
        targetWorkspaceDir: strOrUndef('ce-target-workspace'),
        parentTaskId: strOrUndef('ce-parent'),
        dependsOnCardIds: dependsOnCardIds.length > 0 ? dependsOnCardIds : undefined,
        assignedModel: strOrUndef('ce-model'),
        assignedReasoningEffort: strOrUndef('ce-reasoning-effort'),
        maxReworks: numOrUndef('ce-max-reworks'),
        maxReplans: numOrUndef('ce-max-replans'),
        budget: Object.keys(budget).length > 0 ? budget : undefined,
        autoStart: Boolean(document.getElementById('ce-autostart')?.checked),
        originChatContextId: currentChatStreamKey(),
        originPersonaId: selectedPersonaId
      });
      showToast('タスクを作成しました', 'ok');
    } else {
      await api('/api/cards', 'POST', {
        title,
        description: document.getElementById('ce-description')?.value || '',
        parentTaskId: strOrUndef('ce-parent'),
        model: strOrUndef('ce-model'),
        reasoningEffort: strOrUndef('ce-reasoning-effort'),
        executionMode: document.getElementById('ce-mode')?.value || 'single',
        autoStart: Boolean(document.getElementById('ce-autostart')?.checked)
      });
      showToast('カードを作成しました', 'ok');
    }
    if (dlg && dlg.open) dlg.close();
    scheduleStateOnlyRefresh();
  } catch (err) {
    const warnEl = document.getElementById('ce-validation-warn');
    if (warnEl) {
      warnEl.textContent = err.message;
      warnEl.classList.remove('hidden');
    }
    showToast('カード保存エラー: ' + err.message, 'error');
  }
}

// Task Decomposition Preview Dialog

async function openDecomposePreview({ sourceCardId, requirementText }) {
  if (!state.botMode) {
    showToast('タスク分解には Bot フォルダの接続が必要です', 'error');
    openSettingsDialog('workspace', { target: 'botHome' });
    return;
  }
  const dlg = document.getElementById('decompose-preview-dialog');
  const sumEl = document.getElementById('dec-summary');
  const listEl = document.getElementById('dec-items-list');
  const errEl = document.getElementById('dec-error');
  if (!dlg || !listEl) return;

  if (errEl) {
    errEl.textContent = '';
    errEl.classList.add('hidden');
  }
  if (sumEl) sumEl.textContent = 'コードベースを調査し、サブタスク分解案を生成しています...';
  listEl.replaceChildren();
  currentDecomposePreview = null;
  if (typeof dlg.showModal === 'function' && !dlg.open) {
    dlg.showModal();
  }
  if (typeof renderPermissions === 'function') {
    renderPermissions();
  }

  try {
    const res = await api('/api/board/decompose', 'POST', {
      sourceCardId: sourceCardId || undefined,
      requirementText: requirementText || undefined,
      analyzerPersonaId: selectedPersonaId || 'default',
      originChatContextId: currentChatStreamKey()
    });
    const preview = res.preview || res;
    currentDecomposePreview = {
      sourceCardId: preview.sourceCardId || sourceCardId || null,
      analysisSummary: preview.analysisSummary || '',
      subtasks: (Array.isArray(preview.subtasks) ? preview.subtasks : []).map((st, idx) => ({
        included: true,
        tempId: st.tempId || ('sub_' + (idx + 1)),
        title: st.title || ('Subtask ' + (idx + 1)),
        description: st.description || '',
        acceptanceCriteria: st.acceptanceCriteria || '',
        assigneePersonaId: st.assigneePersonaId || '',
        reviewerPersonaId: st.reviewerPersonaId || '',
        stackOnTempId: st.stackOnTempId || null,
        dependsOnCardIds: Array.isArray(st.dependsOnCardIds)
          ? st.dependsOnCardIds.map(x => String(x).trim()).filter(Boolean)
          : []
      }))
    };
    renderDecomposePreviewItems();
  } catch (err) {
    if (sumEl) sumEl.textContent = '分解プレビュー生成に失敗しました。';
    if (errEl) {
      errEl.textContent = err.message;
      errEl.classList.remove('hidden');
    }
  }
}

function openPlanSquashDialog(planDir, cardId) {
  const dlg = document.getElementById('plan-squash-dialog');
  const metaEl = document.getElementById('squash-target-meta');
  const msgEl = document.getElementById('squash-message-input');
  const errEl = document.getElementById('squash-error');
  if (!dlg) return;
  pendingSquashTarget = { planDir, cardId };
  if (metaEl) metaEl.textContent = '対象プラン: ' + (planDir || '-') + ' (Acceptance: ' + (cardId || '-') + ')';
  if (msgEl) msgEl.value = '';
  if (errEl) {
    errEl.textContent = '';
    errEl.classList.add('hidden');
  }
  if (typeof dlg.showModal === 'function' && !dlg.open) {
    dlg.showModal();
  }
  if (typeof renderPermissions === 'function') {
    renderPermissions();
  }
}

async function submitPlanSquashDialog() {
  if (!pendingSquashTarget) return;
  const target = {
    planDir: pendingSquashTarget.planDir,
    cardId: pendingSquashTarget.cardId
  };
  const dlg = document.getElementById('plan-squash-dialog');
  const editorDlg = document.getElementById('card-editor-dialog');
  const msgEl = document.getElementById('squash-message-input');
  const errEl = document.getElementById('squash-error');
  const message = (msgEl && msgEl.value ? msgEl.value : '').trim();
  if (errEl) {
    errEl.textContent = '';
    errEl.classList.add('hidden');
  }
  pendingSquashTarget = null;
  // Pre-close modal dialogs BEFORE awaiting planSquashApi so modal Top-Layer inertness
  // never blocks the floating #permission-banner approval buttons (RV-001 / [D-3306].2).
  if (dlg && dlg.open) dlg.close();
  if (editorDlg && editorDlg.open) editorDlg.close();
  showToast('一括 Squash の承認リクエストを確認してください', 'ok');
  try {
    const res = await planSquashApi({
      planDir: target.planDir,
      cardId: target.cardId,
      message: message || undefined
    });
    const squashedId = (res && (res.squashedCommitId || res.squashedChangeId)) || 'ok';
    showToast('プラン一括 Squash が完了しました: ' + squashedId, 'ok');
    scheduleStateOnlyRefresh();
  } catch (err) {
    showToast('プラン一括 Squash エラー: ' + err.message, 'error');
  }
}

function renderDecomposePreviewItems() {
  const sumEl = document.getElementById('dec-summary');
  const listEl = document.getElementById('dec-items-list');
  if (!currentDecomposePreview || !listEl) return;

  if (sumEl) {
    sumEl.textContent = currentDecomposePreview.analysisSummary || '(分析サマリなし)';
  }
  listEl.replaceChildren();

  const personas = getEffectivePersonasList().filter(p => p.personaId !== 'mode_a');
  const items = currentDecomposePreview.subtasks;

  items.forEach((item, idx) => {
    const card = document.createElement('div');
    card.className = 'dec-item-card';

    const top = document.createElement('div');
    top.className = 'chat-controls';

    const incLabel = document.createElement('label');
    incLabel.className = 'checkbox-label tabular-nums';
    const cb = document.createElement('input');
    cb.type = 'checkbox';
    cb.checked = item.included;
    cb.addEventListener('change', () => {
      item.included = cb.checked;
    });
    incLabel.appendChild(cb);
    incLabel.appendChild(document.createTextNode('採用 #' + formatNumber(idx + 1)));
    top.appendChild(incLabel);

    const sp = document.createElement('span');
    sp.className = 'spacer';
    top.appendChild(sp);

    const upBtn = document.createElement('button');
    upBtn.type = 'button';
    upBtn.className = 'ghost small';
    upBtn.textContent = '上へ';
    upBtn.disabled = idx === 0;
    upBtn.addEventListener('click', () => {
      const tmp = items[idx - 1];
      items[idx - 1] = items[idx];
      items[idx] = tmp;
      renderDecomposePreviewItems();
    });
    top.appendChild(upBtn);

    const dnBtn = document.createElement('button');
    dnBtn.type = 'button';
    dnBtn.className = 'ghost small';
    dnBtn.textContent = '下へ';
    dnBtn.disabled = idx === items.length - 1;
    dnBtn.addEventListener('click', () => {
      const tmp = items[idx + 1];
      items[idx + 1] = items[idx];
      items[idx] = tmp;
      renderDecomposePreviewItems();
    });
    top.appendChild(dnBtn);
    card.appendChild(top);

    const titleInp = document.createElement('input');
    titleInp.type = 'text';
    titleInp.value = item.title;
    titleInp.placeholder = 'サブタスクタイトル';
    titleInp.addEventListener('input', () => { item.title = titleInp.value; });
    card.appendChild(titleInp);

    const descInp = document.createElement('textarea');
    descInp.rows = 2;
    descInp.value = item.description;
    descInp.placeholder = '説明';
    descInp.addEventListener('input', () => { item.description = descInp.value; });
    card.appendChild(descInp);

    const acInp = document.createElement('input');
    acInp.type = 'text';
    acInp.value = item.acceptanceCriteria;
    acInp.placeholder = '受入条件';
    acInp.addEventListener('input', () => { item.acceptanceCriteria = acInp.value; });
    card.appendChild(acInp);

    const metaRow = document.createElement('div');
    metaRow.className = 'form-grid';

    const makePersonaSelect = (labelText, currentVal, onChange) => {
      const wrap = document.createElement('div');
      wrap.className = 'form-row';
      const lbl = document.createElement('label');
      lbl.textContent = labelText;
      const sel = document.createElement('select');
      const blank = document.createElement('option');
      blank.value = '';
      blank.textContent = '(自動)';
      sel.appendChild(blank);
      for (const p of personas) {
        const opt = document.createElement('option');
        opt.value = p.personaId;
        opt.textContent = '@' + p.personaId;
        sel.appendChild(opt);
      }
      sel.value = currentVal || '';
      sel.addEventListener('change', () => onChange(sel.value));
      wrap.appendChild(lbl);
      wrap.appendChild(sel);
      return wrap;
    };

    metaRow.appendChild(makePersonaSelect('担当 (Assignee)', item.assigneePersonaId, v => { item.assigneePersonaId = v; }));
    metaRow.appendChild(makePersonaSelect('レビュアー (Reviewer)', item.reviewerPersonaId, v => { item.reviewerPersonaId = v; }));
    card.appendChild(metaRow);

    const depWrap = document.createElement('div');
    depWrap.className = 'form-row full';
    const depLbl = document.createElement('label');
    depLbl.textContent = '先行依存ステップ / カード (dependsOnCardIds)';
    depWrap.appendChild(depLbl);
    const depBox = document.createElement('div');
    depBox.className = 'dep-checkbox-list';
    const selectedDepSet = new Set(Array.isArray(item.dependsOnCardIds) ? item.dependsOnCardIds : []);
    const peerSteps = items.filter(other => other.tempId !== item.tempId);
    const existingCards = Array.isArray(state.cards) ? state.cards : [];
    for (const peer of peerSteps) {
      const lbl = document.createElement('label');
      lbl.className = 'dep-checkbox-item';
      const cb = document.createElement('input');
      cb.type = 'checkbox';
      cb.checked = selectedDepSet.has(peer.tempId);
      cb.addEventListener('change', () => {
        const next = new Set(Array.isArray(item.dependsOnCardIds) ? item.dependsOnCardIds : []);
        if (cb.checked) next.add(peer.tempId);
        else next.delete(peer.tempId);
        item.dependsOnCardIds = Array.from(next);
      });
      lbl.appendChild(cb);
      lbl.appendChild(document.createTextNode(peer.tempId + ': ' + (peer.title || peer.tempId)));
      depBox.appendChild(lbl);
    }
    for (const ec of existingCards) {
      const ecId = cardIdOf(ec);
      if (!ecId) continue;
      const lbl = document.createElement('label');
      lbl.className = 'dep-checkbox-item';
      const cb = document.createElement('input');
      cb.type = 'checkbox';
      cb.checked = selectedDepSet.has(ecId);
      cb.addEventListener('change', () => {
        const next = new Set(Array.isArray(item.dependsOnCardIds) ? item.dependsOnCardIds : []);
        if (cb.checked) next.add(ecId);
        else next.delete(ecId);
        item.dependsOnCardIds = Array.from(next);
      });
      lbl.appendChild(cb);
      lbl.appendChild(document.createTextNode(ecId + ': ' + (ec.title || ecId)));
      depBox.appendChild(lbl);
    }
    if (peerSteps.length === 0 && existingCards.length === 0) {
      const none = document.createElement('span');
      none.className = 'muted-text';
      none.textContent = '(選択可能な先行ステップなし)';
      depBox.appendChild(none);
    }
    depWrap.appendChild(depBox);
    card.appendChild(depWrap);

    listEl.appendChild(card);
  });
}

async function commitDecomposePreview() {
  const errEl = document.getElementById('dec-error');
  const dlg = document.getElementById('decompose-preview-dialog');
  if (errEl) {
    errEl.textContent = '';
    errEl.classList.add('hidden');
  }
  if (!currentDecomposePreview) return;
  const selectedItems = currentDecomposePreview.subtasks
    .filter(st => st.included && st.title.trim().length > 0)
    .map(st => ({
      tempId: st.tempId,
      title: st.title.trim(),
      description: st.description,
      acceptanceCriteria: st.acceptanceCriteria,
      assigneePersonaId: st.assigneePersonaId || undefined,
      reviewerPersonaId: st.reviewerPersonaId || undefined,
      stackOnTempId: st.stackOnTempId || undefined,
      dependsOnCardIds: Array.isArray(st.dependsOnCardIds) && st.dependsOnCardIds.length > 0
        ? st.dependsOnCardIds
        : undefined
    }));

  if (selectedItems.length === 0) {
    if (errEl) {
      errEl.textContent = '採用するサブタスクを 1 件以上選択してください。';
      errEl.classList.remove('hidden');
    }
    return;
  }

  try {
    const res = await api('/api/board/batch_create', 'POST', {
      sourceCardId: currentDecomposePreview.sourceCardId || undefined,
      linkSourceAsParent: Boolean(document.getElementById('dec-link-parent')?.checked),
      autoStartFirst: Boolean(document.getElementById('dec-auto-start')?.checked),
      originChatContextId: currentChatStreamKey(),
      originPersonaId: selectedPersonaId,
      items: selectedItems
    });
    const createdCount = Array.isArray(res.cards) ? res.cards.length : selectedItems.length;
    showToast('サブタスクを ' + formatNumber(createdCount) + ' 件カンバンへ反映しました', 'ok');
    currentDecomposePreview = null;
    if (dlg && dlg.open) dlg.close();
    selectRightTab('kanban');
    scheduleStateOnlyRefresh();
  } catch (err) {
    if (errEl) {
      errEl.textContent = err.message;
      errEl.classList.remove('hidden');
    }
  }
}

function renderDeleteTargetList(cards) {
  const listEl = document.getElementById('delete-card-list');
  if (!listEl) return;
  listEl.replaceChildren();
  if (!Array.isArray(cards) || cards.length === 0) {
    listEl.classList.add('hidden');
    return;
  }
  for (const c of cards) {
    const li = document.createElement('li');
    const cid = cardIdOf(c);
    const st = String(c.rawState || c.state || '').toLowerCase();
    li.textContent = '[' + st + '] ' + (c.title || cid) + ' (' + cid + ')';
    listEl.appendChild(li);
  }
  listEl.classList.remove('hidden');
}

function openCardDeleteDialog(card) {
  const cid = cardIdOf(card);
  const dlg = document.getElementById('card-delete-dialog');
  const titleEl = document.getElementById('delete-dialog-title');
  const metaEl = document.getElementById('delete-card-meta');
  const abandonWrap = document.getElementById('delete-abandon-wrap');
  const abandonCb = document.getElementById('delete-abandon-checkbox');
  const forceWrap = document.getElementById('delete-force-wrap');
  const forceCb = document.getElementById('delete-force-checkbox');
  const confirmBtn = document.getElementById('btn-delete-confirm');
  const errEl = document.getElementById('delete-error');
  if (!dlg || !cid) return;
  const isDone = String(card.rawState || card.state || '').toLowerCase() === 'done';
  pendingDeleteTarget = { mode: 'single', cardId: cid, isDone };
  if (titleEl) titleEl.textContent = 'カード削除の確認';
  if (metaEl) metaEl.textContent = 'カード "' + (card.title || cid) + '" (' + cid + ') を削除しますか？';
  renderDeleteTargetList([]);
  if (abandonWrap) abandonWrap.classList.toggle('hidden', isDone);
  if (abandonCb) abandonCb.checked = !isDone;
  if (forceWrap) forceWrap.classList.remove('force-highlight');
  if (forceCb) forceCb.checked = false;
  if (confirmBtn) confirmBtn.textContent = 'カードを削除';
  if (errEl) {
    errEl.textContent = '';
    errEl.classList.add('hidden');
  }
  if (typeof dlg.showModal === 'function' && !dlg.open) {
    dlg.showModal();
  }
  if (typeof renderPermissions === 'function') {
    renderPermissions();
  }
}

function openBatchDeleteDialog(cards, label) {
  const targets = (Array.isArray(cards) ? cards : []).filter(c => Boolean(cardIdOf(c)));
  if (targets.length === 0) {
    showToast('削除対象のカードがありません', 'warn');
    return;
  }
  const dlg = document.getElementById('card-delete-dialog');
  const titleEl = document.getElementById('delete-dialog-title');
  const metaEl = document.getElementById('delete-card-meta');
  const abandonWrap = document.getElementById('delete-abandon-wrap');
  const abandonCb = document.getElementById('delete-abandon-checkbox');
  const forceWrap = document.getElementById('delete-force-wrap');
  const forceCb = document.getElementById('delete-force-checkbox');
  const confirmBtn = document.getElementById('btn-delete-confirm');
  const errEl = document.getElementById('delete-error');
  if (!dlg) return;

  const allDone = targets.every(
    c => String(c.rawState || c.state || '').toLowerCase() === 'done'
  );
  const cardIds = targets.map(c => cardIdOf(c));
  pendingDeleteTarget = {
    mode: 'batch',
    cardIds,
    allDone,
    label: label || 'カード一括削除'
  };
  if (titleEl) titleEl.textContent = (label || 'カード一括削除') + 'の確認';
  if (metaEl) {
    metaEl.textContent = formatNumber(targets.length) + ' 件のカードを一括削除しますか？' +
      (allDone ? '（Done カードの統合済みコミットは保持されます）' : '');
  }
  renderDeleteTargetList(targets);
  if (abandonWrap) abandonWrap.classList.toggle('hidden', allDone);
  if (abandonCb) abandonCb.checked = !allDone;
  if (forceWrap) forceWrap.classList.remove('force-highlight');
  if (forceCb) forceCb.checked = false;
  if (confirmBtn) confirmBtn.textContent = formatNumber(targets.length) + ' 件を一括削除';
  if (errEl) {
    errEl.textContent = '';
    errEl.classList.add('hidden');
  }
  if (typeof dlg.showModal === 'function' && !dlg.open) {
    dlg.showModal();
  }
  if (typeof renderPermissions === 'function') {
    renderPermissions();
  }
}

function openDoneClearDialog() {
  const doneCards = getVisibleFilteredCards().filter(
    c => canonicalLaneForCard(c, state.pendingPermissions) === 'done'
  );
  openBatchDeleteDialog(doneCards, 'Done カード一斉削除');
}

function openSelectedBulkDeleteDialog() {
  const selected = getVisibleFilteredCards().filter(
    c => selectedBulkCardIds.has(cardIdOf(c))
  );
  openBatchDeleteDialog(selected, '選択カードの一括削除');
}

async function confirmCardDeleteDialog() {
  if (!pendingDeleteTarget) return;
  const dlg = document.getElementById('card-delete-dialog');
  const editorDlg = document.getElementById('card-editor-dialog');
  const abandonCb = document.getElementById('delete-abandon-checkbox');
  const forceWrap = document.getElementById('delete-force-wrap');
  const forceCb = document.getElementById('delete-force-checkbox');
  const errEl = document.getElementById('delete-error');
  if (errEl) {
    errEl.textContent = '';
    errEl.classList.add('hidden');
  }
  const force = Boolean(forceCb && forceCb.checked);
  try {
    if (pendingDeleteTarget.mode === 'batch') {
      const abandonChange = pendingDeleteTarget.allDone
        ? false
        : Boolean(abandonCb && abandonCb.checked);
      const res = await batchDeleteCardsApi({
        cardIds: pendingDeleteTarget.cardIds,
        abandonChange,
        force
      });
      const deletedIds = Array.isArray(res && res.deletedCardIds) ? res.deletedCardIds : [];
      const failedCards = Array.isArray(res && res.failedCards) ? res.failedCards : [];
      for (const id of deletedIds) {
        removeCardFromState(id);
        selectedBulkCardIds.delete(id);
      }
      renderKanbanBoard();
      scheduleStateOnlyRefresh();
      if (failedCards.length > 0) {
        const failedIds = failedCards.map(f => f.cardId).filter(Boolean);
        pendingDeleteTarget.cardIds = failedIds;
        const remainingCards = getVisibleFilteredCards().filter(
          c => failedIds.includes(cardIdOf(c))
        );
        renderDeleteTargetList(remainingCards);
        const detailText = failedCards
          .map(f => (f.cardId || '?') + ': ' + (f.message || f.reason || '削除失敗'))
          .join(' / ');
        const hint = force ? '' : '（「強制削除 (force)」にチェックを入れて再試行できます）';
        if (errEl) {
          errEl.textContent =
            formatNumber(deletedIds.length) + ' 件削除、' + formatNumber(failedCards.length) + ' 件失敗: ' + detailText + ' ' + hint;
          errEl.classList.remove('hidden');
        }
        if (!force && forceWrap) {
          forceWrap.classList.add('force-highlight');
        }
        const confirmBtn = document.getElementById('btn-delete-confirm');
        if (confirmBtn) confirmBtn.textContent = '残り ' + formatNumber(failedIds.length) + ' 件を削除';
        showToast(formatNumber(deletedIds.length) + ' 件削除しましたが、' + formatNumber(failedCards.length) + ' 件が失敗しました', 'warn');
        return;
      }
      showToast(formatNumber(deletedIds.length) + ' 件のカードを削除しました', 'ok');
      pendingDeleteTarget = null;
      if (kanbanBulkMode && selectedBulkCardIds.size === 0) {
        kanbanBulkMode = false;
        updateBulkDeleteControls();
      }
      if (dlg && dlg.open) dlg.close();
      if (editorDlg && editorDlg.open) editorDlg.close();
      return;
    }

    const abandonChange = pendingDeleteTarget.isDone
      ? false
      : Boolean(abandonCb && abandonCb.checked);
    const cid = pendingDeleteTarget.cardId;
    await deleteCardApi(cid, abandonChange, force);
    removeCardFromState(cid);
    selectedBulkCardIds.delete(cid);
    showToast('カードを削除しました: ' + cid, 'ok');
    pendingDeleteTarget = null;
    if (dlg && dlg.open) dlg.close();
    if (editorDlg && editorDlg.open) editorDlg.close();
    renderKanbanBoard();
    scheduleStateOnlyRefresh();
  } catch (err) {
    const msg = String((err && err.message) || err || 'Unknown error');
    const isConstraintErr = !force && (
      msg.includes('REFERENCED_BY_DEPENDENT_CARDS') ||
      msg.includes('TASK_HAS_DESCENDANTS') ||
      msg.includes('CARD_ACTIVE') ||
      (err && err.status === 409)
    );
    if (errEl) {
      errEl.textContent = isConstraintErr
        ? (msg + ' — 「強制削除 (force)」にチェックを入れて再試行できます。')
        : msg;
      errEl.classList.remove('hidden');
    }
    if (isConstraintErr && forceWrap) {
      forceWrap.classList.add('force-highlight');
    }
    showToast('カード削除エラー: ' + msg, 'error');
  }
}

// Right Pane Tab 2 (Shared Notes) & Settings Dialog Section 3 (Profile Management CRUD) ([D-1421], [D-1422], [D-3301], [D-3302], [D-3307]).

// --- Tab 2: Shared Text Board ---

function setSharedBoardViewMode(mode) {
  sharedBoardViewMode = mode === 'edit' || mode === 'preview' ? mode : 'split';
  const ws = document.getElementById('shared-board-workspace');
  if (ws) {
    ws.className = 'sb-workspace mode-' + sharedBoardViewMode;
  }
  const map = {
    edit: 'btn-sb-mode-edit',
    preview: 'btn-sb-mode-preview',
    split: 'btn-sb-mode-split'
  };
  for (const [k, id] of Object.entries(map)) {
    const btn = document.getElementById(id);
    if (btn) btn.classList.toggle('active', k === sharedBoardViewMode);
  }
  updateSharedBoardPreview();
}

function updateSharedBoardPreview() {
  const editor = document.getElementById('shared-board-editor');
  const preview = document.getElementById('shared-board-preview');
  if (!preview) return;
  renderSafeMarkdown(preview, editor ? editor.value : '');
}

function renderSharedBoardTab() {
  const notice = document.getElementById('shared-board-mode-a-notice');
  const wrap = document.getElementById('shared-board-content-wrap');
  if (notice) notice.classList.toggle('hidden', state.botMode);
  if (wrap) wrap.classList.toggle('hidden', !state.botMode);
  if (!state.botMode) return;

  const sel = document.getElementById('shared-board-selector');
  if (sel) {
    sel.replaceChildren();
    if (sharedBoardsList.length === 0) {
      const opt = document.createElement('option');
      opt.value = '';
      opt.textContent = '(保存済みボードなし)';
      sel.appendChild(opt);
    } else {
      for (const b of sharedBoardsList) {
        const opt = document.createElement('option');
        opt.value = b.boardId;
        opt.textContent = (b.title || b.boardId) + ' (' + b.boardId + ')';
        sel.appendChild(opt);
      }
      if (activeSharedBoardId) sel.value = activeSharedBoardId;
    }
  }

  const titleEl = document.getElementById('shared-board-title');
  const metaEl = document.getElementById('shared-board-meta');
  const editorEl = document.getElementById('shared-board-editor');
  if (activeSharedBoard) {
    if (titleEl && !sharedBoardDirty) titleEl.value = activeSharedBoard.title || '';
    if (editorEl && !sharedBoardDirty) editorEl.value = activeSharedBoard.contentMarkdown || '';
    if (metaEl) {
      const by = activeSharedBoard.lastEditedById
        ? ('@' + activeSharedBoard.lastEditedById)
        : (activeSharedBoard.lastEditedByActorType || '-');
      const at = formatDateTime(activeSharedBoard.updatedAtUtc);
      metaEl.textContent = '最終更新: ' + by + ' (' + at + ')';
    }
  } else if (metaEl) {
    metaEl.textContent = '最終更新: -';
  }

  const extBanner = document.getElementById('shared-board-external-banner');
  const extMsg = document.getElementById('shared-board-external-msg');
  if (extBanner) {
    extBanner.classList.toggle('hidden', !pendingExternalBoardUpdate);
    if (pendingExternalBoardUpdate && extMsg) {
      const who = pendingExternalBoardUpdate.actorId || 'Bot';
      extMsg.textContent = '@' + who + ' がボードを更新しました。';
    }
  }

  updateSharedBoardPreview();
}

async function refreshSharedBoards({ force = false } = {}) {
  if (!state.botMode) return;
  if (!force && !sharedBoardsStale) return;
  try {
    const listRes = await api('/api/shared_boards', 'GET');
    sharedBoardsList = Array.isArray(listRes.boards) ? listRes.boards : [];
    activeSharedBoardId = listRes.activeBoardId || (sharedBoardsList[0] && sharedBoardsList[0].boardId) || null;
    sharedBoardsStale = false;
    if (activeSharedBoardId) {
      await loadSharedBoard(activeSharedBoardId, { activate: false });
    } else {
      activeSharedBoard = null;
      sharedBoardDirty = false;
      renderSharedBoardTab();
    }
  } catch (err) {
    console.error('Failed to refresh shared boards:', err);
  }
}

async function loadSharedBoard(boardId, { activate = true } = {}) {
  if (!state.botMode || !boardId) return;
  try {
    const res = activate
      ? await api('/api/shared_boards/activate', 'POST', { boardId })
      : await api('/api/shared_boards/get?boardId=' + encodeURIComponent(boardId), 'GET');
    activeSharedBoardId = res.activeBoardId || boardId;
    activeSharedBoard = res.board || null;
    sharedBoardDirty = false;
    pendingExternalBoardUpdate = null;
    renderSharedBoardTab();
  } catch (err) {
    showToast('共有ボード読込エラー: ' + err.message, 'error');
  }
}

async function saveSharedBoard(mode = 'overwrite') {
  if (!state.botMode) return;
  const title = (document.getElementById('shared-board-title')?.value || '').trim();
  const contentMarkdown = document.getElementById('shared-board-editor')?.value || '';
  try {
    const res = await api('/api/shared_boards/save', 'POST', {
      boardId: activeSharedBoardId || undefined,
      title: title || 'Shared Notes',
      contentMarkdown: mode === 'clear' ? '' : contentMarkdown,
      mode,
      setActive: true
    });
    activeSharedBoardId = res.activeBoardId || (res.board && res.board.boardId) || activeSharedBoardId;
    activeSharedBoard = res.board || activeSharedBoard;
    sharedBoardDirty = false;
    pendingExternalBoardUpdate = null;
    sharedBoardsStale = true;
    await refreshSharedBoards({ force: true });
    showToast(mode === 'clear' ? '共有ボード本文をクリアしました' : '共有ボードを保存しました', 'ok');
  } catch (err) {
    showToast('共有ボード保存エラー: ' + err.message, 'error');
  }
}

async function createNewSharedBoard() {
  if (!state.botMode) return;
  const title = 'Notes ' + new Date().toISOString().slice(0, 10);
  const boardId = 'board_' + Date.now();
  try {
    const res = await api('/api/shared_boards/save', 'POST', {
      boardId,
      title,
      contentMarkdown: '# ' + title + '\n\n',
      mode: 'overwrite',
      setActive: true
    });
    activeSharedBoardId = res.activeBoardId || boardId;
    activeSharedBoard = res.board || null;
    sharedBoardDirty = false;
    pendingExternalBoardUpdate = null;
    sharedBoardsStale = true;
    await refreshSharedBoards({ force: true });
    showToast('新規共有ボードを作成しました', 'ok');
  } catch (err) {
    showToast('新規ボード作成エラー: ' + err.message, 'error');
  }
}

async function deleteCurrentSharedBoard() {
  if (!state.botMode || !activeSharedBoardId) return;
  try {
    await api('/api/shared_boards/delete', 'POST', { boardId: activeSharedBoardId });
    activeSharedBoardId = null;
    activeSharedBoard = null;
    sharedBoardDirty = false;
    pendingExternalBoardUpdate = null;
    sharedBoardsStale = true;
    await refreshSharedBoards({ force: true });
    showToast('共有ボードを削除しました', 'ok');
  } catch (err) {
    showToast('共有ボード削除エラー: ' + err.message, 'error');
  }
}

function handleSharedBoardEvent(msg) {
  const payload = msg.params || msg;
  const board = payload.board || null;
  const eventKind = payload.eventKind || '';
  const actorId = payload.actorId || (board && board.lastEditedById) || 'bot';

  if (board && board.boardId) {
    const idx = sharedBoardsList.findIndex(b => b.boardId === board.boardId);
    const summary = {
      boardId: board.boardId,
      title: board.title,
      createdAtUtc: board.createdAtUtc,
      updatedAtUtc: board.updatedAtUtc,
      lastEditedByActorType: board.lastEditedByActorType,
      lastEditedById: board.lastEditedById
    };
    if (idx >= 0) sharedBoardsList[idx] = summary;
    else sharedBoardsList.unshift(summary);

    if (!activeSharedBoardId || activeSharedBoardId === board.boardId || eventKind === 'board_activated') {
      if (sharedBoardDirty && activeSharedBoardId === board.boardId) {
        pendingExternalBoardUpdate = { actorId, board };
      } else {
        activeSharedBoardId = board.boardId;
        activeSharedBoard = board;
        pendingExternalBoardUpdate = null;
      }
    }
  } else if (eventKind === 'board_deleted' && payload.boardId) {
    sharedBoardsList = sharedBoardsList.filter(b => b.boardId !== payload.boardId);
    if (activeSharedBoardId === payload.boardId) {
      activeSharedBoardId = payload.activeBoardId || null;
      activeSharedBoard = null;
    }
  }

  markTabUnread('shared-board');
  pushUnifiedLog('shared_board', eventKind || 'shared_board_event', (board && board.boardId) || payload.boardId || '');
  renderSharedBoardTab();
}

// --- Tab 3: Profile Settings CRUD ([D-1422]) ---

function renderProfileIconPresets() {
  const grid = document.getElementById('pf-icon-presets');
  const prev = document.getElementById('pf-icon-preview');
  if (prev) {
    renderAvatarInto(prev, {
      personaId: document.getElementById('pf-persona-id')?.value || 'new',
      displayName: document.getElementById('pf-display-name')?.value || 'Bot',
      icon: profileEditorIcon
    });
  }
  if (!grid) return;
  grid.replaceChildren();
  for (const preset of ICON_PRESETS) {
    const btn = document.createElement('button');
    btn.type = 'button';
    btn.className = 'icon-preset-btn' + (profileEditorIcon === preset.value ? ' active' : '');
    btn.textContent = preset.glyph + ' ' + preset.label;
    btn.addEventListener('click', () => {
      profileEditorIcon = preset.value;
      renderProfileIconPresets();
    });
    grid.appendChild(btn);
  }
}

function renderProfileMdArea() {
  const editor = document.getElementById('pf-md-editor');
  const preview = document.getElementById('pf-md-preview');
  const editBtn = document.getElementById('btn-pf-md-edit');
  const prevBtn = document.getElementById('btn-pf-md-preview');

  if (editor) {
    editor.value = profileFileDrafts[profileEditorActiveFile] || '';
    editor.classList.toggle('hidden', profileEditorMdPreview);
  }
  if (preview) {
    preview.classList.toggle('hidden', !profileEditorMdPreview);
    if (profileEditorMdPreview) {
      renderSafeMarkdown(preview, profileFileDrafts[profileEditorActiveFile] || '');
    }
  }
  if (editBtn) editBtn.classList.toggle('active', !profileEditorMdPreview);
  if (prevBtn) prevBtn.classList.toggle('active', profileEditorMdPreview);

  document.querySelectorAll('#pf-md-tabs button').forEach(btn => {
    btn.classList.toggle('active', btn.getAttribute('data-file') === profileEditorActiveFile);
  });
}

function enterProfileNewMode() {
  profileEditorIsNew = true;
  profileEditorIcon = 'preset:coder';
  profileFileDrafts = {
    'SOUL.md': '# New Persona\n\n役割と性格を記述してください。\n',
    'AGENTS.md': '専門領域の行動ルールを記述してください。\n',
    'MEMORY.md': '',
    'WORKSPACE.md': (inspectedPersona && inspectedPersona.files && inspectedPersona.files['WORKSPACE.md'] && inspectedPersona.files['WORKSPACE.md'].content) || ''
  };
  const setVal = (id, val) => {
    const el = document.getElementById(id);
    if (el) el.value = val == null ? '' : String(val);
  };
  setVal('pf-persona-id', '');
  setVal('pf-display-name', '');
  setVal('pf-preferred-model', '');
  setVal('pf-fallback-model', '');
  setVal('pf-reasoning-effort', '');
  setVal('pf-temperature', '');
  setVal('pf-allowed-tools', '');
  setVal('pf-writable-subpaths', '');
  renderProfilesTab();
}

function populateProfileFormFromInspected(data) {
  if (!data) return;
  const manifest = data.manifest || {};
  const setVal = (id, val) => {
    const el = document.getElementById(id);
    if (el) el.value = val == null ? '' : String(val);
  };
  setVal('pf-persona-id', data.personaId || selectedPersonaId || 'default');
  setVal('pf-display-name', data.displayName || manifest.displayName || '');
  setVal('pf-preferred-model', manifest.preferredModel || data.preferredModel || '');
  setVal('pf-fallback-model', manifest.fallbackModel || '');
  setVal('pf-reasoning-effort', manifest.preferredReasoningEffort || '');
  setVal('pf-temperature', manifest.temperature != null ? manifest.temperature : '');
  setVal('pf-allowed-tools', Array.isArray(manifest.allowedTools) ? manifest.allowedTools.join('\n') : '');
  setVal('pf-writable-subpaths', Array.isArray(manifest.writableSubpaths) ? manifest.writableSubpaths.join('\n') : '');

  const rawIcon = String(data.icon || manifest.icon || '').trim();
  const isValidIcon =
    ICON_PRESETS.some(p => p.value === rawIcon) ||
    /^data:image\/(png|jpeg|webp|gif);base64,[A-Za-z0-9+/=]+$/i.test(rawIcon) ||
    /^[A-Za-z0-9]{1,4}$/.test(rawIcon);
  profileEditorIcon = isValidIcon ? rawIcon : '';
  const files = data.files || {};
  profileFileDrafts = {
    'SOUL.md': (files['SOUL.md'] && files['SOUL.md'].content) || '',
    'AGENTS.md': (files['AGENTS.md'] && files['AGENTS.md'].content) || '',
    'MEMORY.md': (files['MEMORY.md'] && files['MEMORY.md'].content) || '',
    'WORKSPACE.md': (files['WORKSPACE.md'] && files['WORKSPACE.md'].content) || ''
  };
}

function renderProfilesTab() {
  const notice = document.getElementById('profiles-mode-a-notice');
  const wrap = document.getElementById('profiles-content-wrap');
  if (notice) notice.classList.toggle('hidden', state.botMode);
  if (wrap) wrap.classList.toggle('hidden', !state.botMode);
  if (!state.botMode) return;

  const targetSel = document.getElementById('pf-target-selector');
  if (targetSel) {
    targetSel.replaceChildren();
    if (profileEditorIsNew) {
      const newOpt = document.createElement('option');
      newOpt.value = '__new__';
      newOpt.textContent = '(新規プロファイル作成中)';
      newOpt.selected = true;
      targetSel.appendChild(newOpt);
    }
    const personasList = Array.isArray(state.personas) && state.personas.length > 0
      ? state.personas
      : [{ personaId: selectedPersonaId || 'default', displayName: selectedPersonaId || 'default' }];
    const seenPids = new Set();
    for (const p of personasList) {
      const pid = String((p && p.personaId) || '').trim();
      if (!pid || pid === 'mode_a' || seenPids.has(pid)) continue;
      seenPids.add(pid);
      const opt = document.createElement('option');
      opt.value = pid;
      opt.textContent = p.displayName
        ? (p.displayName + ' (@' + pid + ')')
        : ('@' + pid);
      targetSel.appendChild(opt);
    }
    const activePid = selectedPersonaId || 'default';
    if (!profileEditorIsNew && !seenPids.has(activePid)) {
      const fallbackOpt = document.createElement('option');
      fallbackOpt.value = activePid;
      fallbackOpt.textContent = '@' + activePid;
      targetSel.appendChild(fallbackOpt);
    }
    targetSel.value = profileEditorIsNew ? '__new__' : activePid;
  }

  const modeLabel = document.getElementById('profile-editor-mode-label');
  const idInput = document.getElementById('pf-persona-id');
  const delBtn = document.getElementById('btn-profile-delete');

  if (modeLabel) {
    modeLabel.textContent = profileEditorIsNew
      ? '新規プロファイル作成'
      : ('プロファイル編集: ' + (selectedPersonaId || 'default'));
  }
  if (idInput) {
    idInput.readOnly = !profileEditorIsNew;
  }
  if (delBtn) {
    const canDelete = !profileEditorIsNew && selectedPersonaId && selectedPersonaId !== 'default';
    delBtn.classList.toggle('hidden', !canDelete);
  }

  renderProfileIconPresets();
  renderProfileMdArea();
}

async function inspectSelectedPersona({ force = false } = {}) {
  if (!state.botMode) return;
  if (!force && !personaInspectorStale && loadedPersonaInspectorId === selectedPersonaId && inspectedPersona !== null) {
    return;
  }
  const targetId = selectedPersonaId || 'default';
  try {
    const res = await api('/api/personas/inspect?personaId=' + encodeURIComponent(targetId), 'GET');
    inspectedPersona = res;
    loadedPersonaInspectorId = targetId;
    personaInspectorStale = false;
    if (!profileEditorIsNew) {
      populateProfileFormFromInspected(res);
    }
    renderProfilesTab();
    if (typeof renderGrowthTab === 'function') renderGrowthTab();
  } catch (err) {
    console.error('Failed to inspect persona:', err);
  }
}

async function submitProfileForm() {
  if (!state.botMode) return;
  const pid = (document.getElementById('pf-persona-id')?.value || '').trim();
  if (!pid) {
    showToast('Persona ID を入力してください', 'error');
    return;
  }
  const parseList = (raw) => {
    const items = String(raw || '').split(/[\n,]/).map(s => s.trim()).filter(Boolean);
    return items.length > 0 ? items : null;
  };
  const tempRaw = (document.getElementById('pf-temperature')?.value || '').trim();
  const temperature = tempRaw !== '' ? parseFloat(tempRaw) : null;

  const payload = {
    personaId: pid,
    displayName: (document.getElementById('pf-display-name')?.value || '').trim() || undefined,
    icon: profileEditorIcon || null,
    preferredModel: (document.getElementById('pf-preferred-model')?.value || '').trim() || null,
    fallbackModel: (document.getElementById('pf-fallback-model')?.value || '').trim() || null,
    preferredReasoningEffort: (document.getElementById('pf-reasoning-effort')?.value || '').trim() || null,
    temperature: Number.isFinite(temperature) ? temperature : null,
    allowedTools: parseList(document.getElementById('pf-allowed-tools')?.value),
    writableSubpaths: parseList(document.getElementById('pf-writable-subpaths')?.value),
    soulMd: profileFileDrafts['SOUL.md'],
    agentsMd: profileFileDrafts['AGENTS.md'],
    memoryMd: profileFileDrafts['MEMORY.md'],
    workspaceMd: profileFileDrafts['WORKSPACE.md']
  };

  try {
    if (profileEditorIsNew) {
      await api('/api/personas/create', 'POST', payload);
      selectedPersonaId = pid;
      profileEditorIsNew = false;
      showToast('プロファイルを作成しました: @' + pid, 'ok');
    } else {
      await api('/api/personas/update', 'POST', payload);
      showToast('プロファイルを保存しました: @' + pid, 'ok');
    }
    personaInspectorStale = true;
    await refreshStateOnly();
    await inspectSelectedPersona({ force: true });
  } catch (err) {
    showToast('プロファイル保存エラー: ' + err.message, 'error');
  }
}

async function deleteSelectedPersona() {
  if (!state.botMode || !selectedPersonaId || selectedPersonaId === 'default') return;
  try {
    await api('/api/personas/delete', 'POST', { personaId: selectedPersonaId });
    showToast('プロファイルをアーカイブ削除しました: @' + selectedPersonaId, 'ok');
    selectedPersonaId = 'default';
    personaInspectorStale = true;
    await refreshStateOnly();
    await inspectSelectedPersona({ force: true });
  } catch (err) {
    showToast('プロファイル削除エラー: ' + err.message, 'error');
  }
}

// Right Pane Tab 3 (Skills & Learning History) & Tab 4 (Logs & Processes) ([D-1423], [D-3302]..[D-3304]).

async function refreshGrowthStatus({ force = false } = {}) {
  if (!state.botMode) return;
  if (!force && !growthStatusStale) return;
  try {
    const res = await api('/api/growth/status?limit=30', 'GET');
    growthStatusData = {
      personas: Array.isArray(res.personas) ? res.personas : [],
      recentJobs: Array.isArray(res.recentJobs) ? res.recentJobs : []
    };
    growthStatusStale = false;

    for (const p of growthStatusData.personas) {
      const act = getPersonaActivity(p.personaId);
      act.reflecting = Boolean(p.isReflecting);
    }
    renderLeftBotList();
    renderGrowthTab();
  } catch (err) {
    console.error('Failed to refresh growth status:', err);
  }
}

async function refreshGrowthTimeline({ force = false } = {}) {
  if (!state.botMode) return;
  if (!force && !growthTimelineStale) return;
  try {
    const res = await api('/api/growth/timeline', 'GET');
    growthData = {
      commits: Array.isArray(res.commits) ? res.commits : [],
      conflictPendingJobs: Array.isArray(res.conflictPendingJobs) ? res.conflictPendingJobs : [],
      sharedSkillProposals: Array.isArray(res.sharedSkillProposals) ? res.sharedSkillProposals : []
    };
    growthTimelineStale = false;
    renderGrowthTab();
  } catch (err) {
    console.error('Failed to refresh growth timeline:', err);
  }
}

async function triggerReflectNow() {
  if (!state.botMode) return;
  const sel = document.getElementById('growth-reflect-persona');
  const personaId = (sel && sel.value) || selectedPersonaId || 'default';
  try {
    await api('/api/growth/reflect', 'POST', { personaId, wait: false });
    showToast('学習ジョブを起動しました: @' + personaId, 'ok');
    growthStatusStale = true;
    await refreshGrowthStatus({ force: true });
  } catch (err) {
    showToast('学習実行エラー: ' + err.message, 'error');
  }
}

async function promoteSkill(personaId, skillName) {
  try {
    await api('/api/skills/promote', 'POST', { personaId, skillName });
    showToast('共有スキルへ昇格しました: ' + skillName, 'ok');
    personaInspectorStale = true;
    growthTimelineStale = true;
    await Promise.all([
      inspectSelectedPersona({ force: true }),
      refreshGrowthTimeline({ force: true })
    ]);
  } catch (err) {
    showToast('スキル昇格エラー: ' + err.message, 'error');
  }
}

async function revertGrowthItem({ changeId, jobId }) {
  try {
    await api('/api/growth/revert', 'POST', {
      changeId: changeId || undefined,
      jobId: jobId || undefined
    });
    showToast('変更を取り消しました', 'ok');
    personaInspectorStale = true;
    growthTimelineStale = true;
    growthStatusStale = true;
    await Promise.all([
      inspectSelectedPersona({ force: true }),
      refreshGrowthTimeline({ force: true }),
      refreshGrowthStatus({ force: true })
    ]);
  } catch (err) {
    showToast('取り消しエラー: ' + err.message, 'error');
  }
}

function renderGrowthTab() {
  const notice = document.getElementById('growth-mode-a-notice');
  const wrap = document.getElementById('growth-content-wrap');
  if (notice) notice.classList.toggle('hidden', state.botMode);
  if (wrap) wrap.classList.toggle('hidden', !state.botMode);
  if (!state.botMode) return;

  // Reflect target persona select
  const sel = document.getElementById('growth-reflect-persona');
  if (sel) {
    const prev = sel.value;
    sel.replaceChildren();
    for (const p of getEffectivePersonasList()) {
      if (p.personaId === 'mode_a') continue;
      const opt = document.createElement('option');
      opt.value = p.personaId;
      opt.textContent = '@' + p.personaId;
      sel.appendChild(opt);
    }
    if (prev && Array.from(sel.options).some(o => o.value === prev)) {
      sel.value = prev;
    } else if (selectedPersonaId) {
      sel.value = selectedPersonaId;
    }
  }

  // Section A1: Buffers & Timers Table
  const tableWrap = document.getElementById('growth-buffers-table');
  if (tableWrap) {
    tableWrap.replaceChildren();
    const pList = growthStatusData.personas || [];
    if (pList.length === 0) {
      const empty = document.createElement('div');
      empty.className = 'muted-text';
      empty.textContent = '学習ジョブの状態データがありません。「状態更新」を押して取得してください。';
      tableWrap.appendChild(empty);
    } else {
      const table = document.createElement('table');
      table.className = 'growth-table';
      const thead = document.createElement('thead');
      const hr = document.createElement('tr');
      const cols = ['Persona', '状態', '未蒸留ターン', '摩擦', '残り時間', '直近結果'];
      cols.forEach((col, idx) => {
        const th = document.createElement('th');
        if (idx === 2 || idx === 3 || idx === 4) {
          th.className = 'col-num';
        }
        th.textContent = col;
        hr.appendChild(th);
      });
      thead.appendChild(hr);
      table.appendChild(thead);

      const tbody = document.createElement('tbody');
      for (const p of pList) {
        const tr = document.createElement('tr');
        const buf = p.pendingBuffer || {};
        const timer = p.idleTimer || {};
        const last = p.lastCompletedOrTerminalJob || null;

        const statusLabel = p.isReflecting
          ? '学習中'
          : (timer.active ? '待機タイマー' : '待機中');
        const remSec = timer.active
          ? (formatNumber(Math.ceil((timer.remainingMs || 0) / 1000)) + 's')
          : '-';
        const lastSummary = last
          ? (last.status + (last.noopReason ? (' (' + last.noopReason + ')') : (last.errorMessage ? (' (' + last.errorMessage + ')') : '')))
          : '-';

        const rowVals = [
          '@' + p.personaId,
          statusLabel,
          formatNumber(buf.bufferedTurnCount || 0),
          formatNumber(buf.bufferedFrictionCount || 0),
          remSec,
          lastSummary
        ];
        rowVals.forEach((val, idx) => {
          const td = document.createElement('td');
          if (idx === 2 || idx === 3 || idx === 4) {
            td.className = 'col-num';
          }
          td.textContent = val;
          tr.appendChild(td);
        });
        tbody.appendChild(tr);
      }
      table.appendChild(tbody);
      tableWrap.appendChild(table);
    }
  }

  // Section A2: Recent Jobs List
  const jobsEl = document.getElementById('growth-jobs-list');
  if (jobsEl) {
    jobsEl.replaceChildren();
    const jobs = growthStatusData.recentJobs || [];
    if (jobs.length === 0) {
      const empty = document.createElement('div');
      empty.className = 'muted-text';
      empty.textContent = 'ジョブ履歴はまだありません。';
      jobsEl.appendChild(empty);
    } else {
      for (const job of jobs) {
        const item = document.createElement('div');
        item.className = 'msg-item event';

        const head = document.createElement('div');
        head.className = 'badge-row';
        const stBadge = document.createElement('span');
        const st = String(job.status || '');
        stBadge.className = 'badge ' + (
          st === 'running' ? 'purple' :
          st === 'completed' ? 'ok' :
          st === 'conflict_pending' ? 'conflict' :
          st === 'failed' ? 'failed' : 'accent'
        );
        stBadge.textContent = st.toUpperCase();
        head.appendChild(stBadge);

        const idSpan = document.createElement('strong');
        idSpan.textContent = job.jobId + ' (@' + job.personaId + ')';
        head.appendChild(idSpan);

        if (job.triggerReason) {
          const trBadge = document.createElement('span');
          trBadge.className = 'badge';
          trBadge.textContent = job.triggerReason;
          head.appendChild(trBadge);
        }
        if (st === 'running') {
          const wsBadge = document.createElement('span');
          wsBadge.className = 'badge purple';
          wsBadge.textContent = 'ws-retro-' + job.jobId;
          head.appendChild(wsBadge);
        }
        item.appendChild(head);

        const details = [];
        if (Array.isArray(job.mutatedSkills) && job.mutatedSkills.length > 0) {
          details.push('更新スキル: ' + job.mutatedSkills.join(', '));
        }
        if (job.noopReason) details.push('noopReason: ' + job.noopReason);
        if (job.errorMessage) details.push('error: ' + job.errorMessage);
        if (Array.isArray(job.conflictedFiles) && job.conflictedFiles.length > 0) {
          details.push('conflictedFiles: ' + job.conflictedFiles.join(', '));
        }
        if (details.length > 0) {
          const body = document.createElement('div');
          body.className = 'card-sub';
          body.textContent = details.join(' | ');
          item.appendChild(body);
        }

        if (st === 'conflict_pending') {
          const actions = document.createElement('div');
          actions.className = 'card-actions';
          const discardBtn = document.createElement('button');
          discardBtn.type = 'button';
          discardBtn.className = 'danger-ghost small';
          discardBtn.textContent = '競合ジョブを破棄';
          discardBtn.addEventListener('click', () => revertGrowthItem({ jobId: job.jobId }));
          actions.appendChild(discardBtn);
          item.appendChild(actions);
        }

        jobsEl.appendChild(item);
      }
    }
  }

  // Section B: Skills & Shared Promotion
  const skillsEl = document.getElementById('persona-skills-list');
  if (skillsEl) {
    skillsEl.replaceChildren();
    const personal = (inspectedPersona && Array.isArray(inspectedPersona.personalSkills)) ? inspectedPersona.personalSkills : [];
    const shared = (inspectedPersona && Array.isArray(inspectedPersona.sharedSkills)) ? inspectedPersona.sharedSkills : [];
    const allSkills = [
      ...personal.map(s => Object.assign({}, s, { _scope: 'personal' })),
      ...shared.map(s => Object.assign({}, s, { _scope: 'shared' }))
    ];
    if (allSkills.length === 0) {
      const empty = document.createElement('div');
      empty.className = 'muted-text';
      empty.textContent = '登録済みスキルはまだありません。';
      skillsEl.appendChild(empty);
    } else {
      for (const sk of allSkills) {
        const card = document.createElement('div');
        card.className = 'msg-item';

        const head = document.createElement('div');
        head.className = 'badge-row';
        const nameEl = document.createElement('strong');
        nameEl.textContent = sk.name || '(unnamed)';
        head.appendChild(nameEl);

        const matBadge = document.createElement('span');
        matBadge.className = 'badge ' + (sk._scope === 'shared' ? 'ok' : 'accent');
        matBadge.textContent = sk._scope === 'shared' ? 'SHARED' : String(sk.maturity || 'tentative').toUpperCase();
        head.appendChild(matBadge);

        const stats = sk.stats || {};
        const statSpan = document.createElement('span');
        statSpan.className = 'muted-text tabular-nums';
        statSpan.textContent =
          'act:' + formatNumber(stats.activated_count || 0) +
          ' ok:' + formatNumber(stats.success_count || 0) +
          ' rw:' + formatNumber(stats.rework_count || 0);
        head.appendChild(statSpan);
        card.appendChild(head);

        if (sk.description) {
          const desc = document.createElement('div');
          desc.className = 'card-sub';
          desc.textContent = sk.description;
          card.appendChild(desc);
        }

        if (sk.bodyMarkdown) {
          const det = document.createElement('details');
          const sum = document.createElement('summary');
          sum.className = 'muted-text';
          sum.textContent = 'SKILL.md プレビュー';
          det.appendChild(sum);
          const mdDiv = document.createElement('div');
          mdDiv.className = 'md-body';
          renderSafeMarkdown(mdDiv, sk.bodyMarkdown);
          det.appendChild(mdDiv);
          card.appendChild(det);
        }

        if (sk._scope === 'personal' && (sk.maturity === 'verified' || sk.maturity === 'core')) {
          const actions = document.createElement('div');
          actions.className = 'card-actions';
          const promBtn = document.createElement('button');
          promBtn.type = 'button';
          promBtn.className = 'subtle small';
          promBtn.textContent = '共有スキルへ昇格';
          promBtn.addEventListener('click', () => {
            promoteSkill(selectedPersonaId || 'default', sk.name);
          });
          actions.appendChild(promBtn);
          card.appendChild(actions);
        }

        skillsEl.appendChild(card);
      }
    }
  }

  // Section C: Growth Timeline & Safe Revert
  const tlEl = document.getElementById('growth-timeline-list');
  if (tlEl) {
    tlEl.replaceChildren();
    const commits = growthData.commits || [];
    if (commits.length === 0) {
      const empty = document.createElement('div');
      empty.className = 'muted-text';
      empty.textContent = '[growth:*] / [genesis:*] コミット履歴はまだありません。';
      tlEl.appendChild(empty);
    } else {
      for (const c of commits) {
        const item = document.createElement('div');
        item.className = 'msg-item';

        const head = document.createElement('div');
        head.className = 'badge-row';
        const cid = document.createElement('span');
        cid.className = 'badge purple';
        cid.textContent = c.changeId || '-';
        head.appendChild(cid);
        const pid = document.createElement('strong');
        pid.textContent = '@' + (c.personaId || 'default');
        head.appendChild(pid);
        const ts = document.createElement('span');
        ts.className = 'muted-text tabular-nums';
        const formattedTs = formatDateTime(c.timestamp);
        ts.textContent = formattedTs !== '-' ? formattedTs : (c.timestamp || '-');
        head.appendChild(ts);
        item.appendChild(head);

        const desc = document.createElement('div');
        desc.className = 'msg-body';
        desc.textContent = c.description || '';
        item.appendChild(desc);

        if (Array.isArray(c.changedFiles) && c.changedFiles.length > 0) {
          const files = document.createElement('div');
          files.className = 'card-sub';
          files.textContent = 'Files: ' + c.changedFiles.join(', ');
          item.appendChild(files);
        }

        if (c.changeId) {
          const actions = document.createElement('div');
          actions.className = 'card-actions';
          const revBtn = document.createElement('button');
          revBtn.type = 'button';
          revBtn.className = 'danger-ghost small';
          revBtn.textContent = '変更を取り消す';
          revBtn.addEventListener('click', () => revertGrowthItem({ changeId: c.changeId }));
          actions.appendChild(revBtn);
          item.appendChild(actions);
        }

        tlEl.appendChild(item);
      }
    }
  }
}

// --- Tab 5: Logs & Processes ---

function renderLogsTab() {
  const procEl = document.getElementById('processes-list');
  if (procEl) {
    procEl.replaceChildren();
    const procs = Array.isArray(state.processes) ? state.processes : [];
    if (procs.length === 0) {
      const empty = document.createElement('div');
      empty.className = 'muted-text';
      empty.textContent = 'アクティブな子プロセスはありません (Lead PID 1 待機中)。';
      procEl.appendChild(empty);
    } else {
      for (const pr of procs) {
        const item = document.createElement('div');
        item.className = 'msg-item';

        const head = document.createElement('div');
        head.className = 'badge-row';
        const pidBadge = document.createElement('span');
        pidBadge.className = 'badge accent tabular-nums';
        pidBadge.textContent = 'PID ' + (pr.pid != null ? formatNumber(pr.pid) : '-');
        head.appendChild(pidBadge);
        const nameEl = document.createElement('strong');
        nameEl.textContent = (pr.profile || pr.name || 'process') + ' [' + (pr.state || 'unknown') + ']';
        head.appendChild(nameEl);
        if (pr.step != null) {
          const stepSpan = document.createElement('span');
          stepSpan.className = 'muted-text tabular-nums';
          stepSpan.textContent = 'step ' + formatNumber(pr.step);
          head.appendChild(stepSpan);
        }
        item.appendChild(head);

        const actions = document.createElement('div');
        actions.className = 'card-actions';
        for (const [sig, cls] of [['SIGSTOP', 'subtle'], ['SIGCONT', 'subtle'], ['SIGKILL', 'danger-ghost']]) {
          const btn = document.createElement('button');
          btn.type = 'button';
          btn.className = cls + ' small';
          btn.textContent = sig;
          btn.addEventListener('click', async () => {
            try {
              await api('/api/signal', 'POST', { signal: sig, pid: pr.pid });
              showToast('シグナル送信: ' + sig + ' (PID ' + formatNumber(pr.pid) + ')', 'ok');
              scheduleStateOnlyRefresh();
            } catch (err) {
              showToast('シグナルエラー: ' + err.message, 'error');
            }
          });
          actions.appendChild(btn);
        }
        item.appendChild(actions);
        procEl.appendChild(item);
      }
    }
  }

  const logEl = document.getElementById('event-log-list');
  if (logEl) {
    const filter = document.getElementById('log-type-filter')?.value || 'all';
    logEl.replaceChildren();
    const filtered = filter === 'all'
      ? unifiedEventLogs
      : unifiedEventLogs.filter(e => e.category === filter);
    if (filtered.length === 0) {
      const empty = document.createElement('div');
      empty.className = 'muted-text';
      empty.textContent = 'イベントログはまだありません。';
      logEl.appendChild(empty);
    } else {
      for (let i = filtered.length - 1; i >= 0; i -= 1) {
        const ev = filtered[i];
        const row = document.createElement('div');
        row.className = 'msg-item event';
        const head = document.createElement('div');
        head.className = 'msg-head';
        const cat = document.createElement('span');
        cat.className = 'badge';
        cat.textContent = ev.category;
        head.appendChild(cat);
        const title = document.createElement('strong');
        title.textContent = ev.title;
        head.appendChild(title);
        const ts = document.createElement('span');
        ts.textContent = ev.timestamp;
        head.appendChild(ts);
        row.appendChild(head);
        if (ev.detail) {
          const det = document.createElement('div');
          det.className = 'card-sub';
          det.textContent = ev.detail;
          row.appendChild(det);
        }
        logEl.appendChild(row);
      }
    }
  }
}

// WebSocket Event-Scoped Refresh, DOM Event Wiring, Initialization, and Test Helpers ([D-1424]).

function handleWsMessage(msg) {
  if (!msg || typeof msg !== 'object') return;

  // 1. snapshot (initial connect / WS reconnect)
  if (msg.type === 'snapshot') {
    state = msg;
    if (state.botMode && Array.isArray(state.personas) && state.personas.length > 0) {
      if (!state.personas.some(p => p.personaId === selectedPersonaId)) {
        selectedPersonaId = state.personas[0].personaId || 'default';
      }
    } else if (!state.botMode) {
      selectedPersonaId = 'mode_a';
    }
    groupChatRunning = Boolean(state.activeGroupChat);
    syncActiveReviewCardIdsFromState();
    renderAll();
    refreshActiveChatHistory();
    if (state.botMode) {
      personaInspectorStale = true;
      growthTimelineStale = true;
      growthStatusStale = true;
      sharedBoardsStale = true;
      inspectSelectedPersona({ force: true });
      refreshGrowthTimeline({ force: true });
      refreshGrowthStatus({ force: true });
      refreshSharedBoards({ force: true });
    }
    return;
  }

  // 2. session_update (ZERO HTTP API calls)
  if (msg.type === 'session_update') {
    if (msg.method === '_fm_agent_os/auto_approval_event') {
      const p = (msg.params && typeof msg.params === 'object') ? msg.params : msg;
      const syscallName = p.syscallName || p.title || 'tool';
      const detail = p.resolvedModel ? (p.resolvedModel + (p.probability != null ? (' p=' + p.probability) : '')) : '';
      pushUnifiedLog('tool', '[AI判定 自動承認] ' + syscallName, detail);
      markTabUnread('logs');
      return;
    }
    appendSessionChatChunk(msg);
    return;
  }

  // 3. chat_event (ZERO HTTP API calls)
  if (msg.type === 'chat_event') {
    handleChatEvent(msg);
    return;
  }

  // 4. team_event (ZERO HTTP API calls)
  if (msg.type === 'team_event') {
    const payload = msg.params || msg;
    pushUnifiedLog('team', payload.eventKind || 'team_event', JSON.stringify(payload).slice(0, 180));
    markTabUnread('logs');
    return;
  }

  // 5. board_event (in-place upsert; NEVER calls inspectSelectedPersona or refreshGrowthTimeline)
  if (msg.type === 'board_event') {
    const params = (msg.params && typeof msg.params === 'object') ? msg.params : msg;
    const card = msg.card || params.card;
    const cardsList = Array.isArray(msg.cards) ? msg.cards : (Array.isArray(params.cards) ? params.cards : null);
    const kind = msg.eventKind || msg.kind || params.eventKind || params.kind || '';
    const cid = (card ? cardIdOf(card) : '') || msg.cardId || params.cardId || '';
    if (cid) {
      if (kind === 'card_review_started') {
        activeReviewCardIds.add(cid);
      } else if (kind === 'card_review_finished' || kind === 'card_run_finished') {
        activeReviewCardIds.delete(cid);
        activeToolsByCardId.delete(cid);
        for (const act of activityByPersona.values()) {
          if (act.runningCardIds) act.runningCardIds.delete(cid);
        }
      }
    }
    pushUnifiedLog('board', kind || 'board_event', cid || (msg.planDir || params.planDir || ''));

    let appliedDifferentialUpdate = false;
    if (isCompleteCardPayload(card)) {
      upsertCardInState(card);
      appliedDifferentialUpdate = true;
    } else if (card && typeof card === 'object' && cid) {
      const existing = (state.cards || []).find(c => cardIdOf(c) === cid);
      if (existing) {
        upsertCardInState(Object.assign({ cardId: cid }, card));
        appliedDifferentialUpdate = true;
      }
    }

    if (kind === 'card_integration_started' && cid && !appliedDifferentialUpdate) {
      const existing = (state.cards || []).find(c => cardIdOf(c) === cid);
      if (existing) {
        upsertCardInState({ cardId: cid, integrationStatus: 'integrating' });
        appliedDifferentialUpdate = true;
      }
    } else if (kind === 'card_integrated' && cid && !appliedDifferentialUpdate) {
      const existing = (state.cards || []).find(c => cardIdOf(c) === cid);
      if (existing) {
        upsertCardInState({
          cardId: cid,
          state: msg.state || params.state || 'done',
          integrationStatus: 'integrated',
          integratedCommitId: msg.integratedCommitId || params.integratedCommitId || existing.integratedCommitId
        });
        appliedDifferentialUpdate = true;
      }
    } else if (kind === 'card_integration_failed' && cid && !appliedDifferentialUpdate) {
      const existing = (state.cards || []).find(c => cardIdOf(c) === cid);
      if (existing) {
        const nextState = msg.state || params.state || existing.state;
        upsertCardInState({
          cardId: cid,
          state: nextState,
          integrationStatus: nextState === 'conflict' ? 'conflict' : 'failed'
        });
        appliedDifferentialUpdate = true;
      }
    } else if (kind === 'card_workspace_archived') {
      const archivedIds = Array.isArray(msg.archivedCardIds || params.archivedCardIds)
        ? (msg.archivedCardIds || params.archivedCardIds)
        : (cid ? [cid] : []);
      for (const aid of archivedIds) {
        const existing = (state.cards || []).find(c => cardIdOf(c) === aid);
        if (existing) {
          upsertCardInState({ cardId: aid, workspaceArchived: true });
          appliedDifferentialUpdate = true;
        }
      }
    } else if (kind === 'plan_squashed') {
      if (cardsList && cardsList.length > 0) {
        for (const sc of cardsList) {
          if (sc && typeof sc === 'object' && cardIdOf(sc)) {
            upsertCardInState(sc);
            appliedDifferentialUpdate = true;
          }
        }
      } else {
        const squashedIds = Array.isArray(msg.squashedCardIds || params.squashedCardIds)
          ? (msg.squashedCardIds || params.squashedCardIds)
          : [];
        const sqChangeId = msg.squashedChangeId || params.squashedChangeId || null;
        const sqCommitId = msg.squashedCommitId || params.squashedCommitId || null;
        for (const sid of squashedIds) {
          const existing = (state.cards || []).find(c => cardIdOf(c) === sid);
          if (existing) {
            upsertCardInState({
              cardId: sid,
              squashedChangeId: sqChangeId || existing.squashedChangeId,
              squashedCommitId: sqCommitId || existing.squashedCommitId,
              integratedCommitId: sqCommitId || existing.integratedCommitId
            });
            appliedDifferentialUpdate = true;
          }
        }
      }
    } else if (kind === 'card_deleted' && cid) {
      removeCardFromState(cid);
      appliedDifferentialUpdate = true;
    }

    if (appliedDifferentialUpdate) {
      renderLeftBotList();
      renderKanbanBoard();
      markTabUnread('kanban');
    }
    if (kind === 'cards_reordered' || !appliedDifferentialUpdate) {
      scheduleStateOnlyRefresh();
    }
    return;
  }

  // 6. shared_board_event (ZERO HTTP API calls)
  if (msg.type === 'shared_board_event') {
    handleSharedBoardEvent(msg);
    return;
  }

  // 7. persona_event
  if (msg.type === 'persona_event') {
    personaInspectorStale = true;
    scheduleStateOnlyRefresh();
    const evPid = msg.personaId || (msg.params && msg.params.personaId);
    if (!evPid || evPid === selectedPersonaId) {
      inspectSelectedPersona({ force: true });
    }
    return;
  }

  // 8. growth_event
  if (msg.type === 'growth_event') {
    const kind = msg.kind || (msg.params && msg.params.kind) || '';
    const pid = msg.personaId || (msg.params && msg.params.personaId) || '';
    pushUnifiedLog('growth', kind || 'growth_event', pid ? ('@' + pid) : '');

    if (kind === 'job_started') {
      if (pid) {
        getPersonaActivity(pid).reflecting = true;
        renderLeftBotList();
      }
      growthStatusStale = true;
      refreshGrowthStatus({ force: true });
      return;
    }

    if (pid) {
      getPersonaActivity(pid).reflecting = false;
      renderLeftBotList();
    }
    growthStatusStale = true;
    growthTimelineStale = true;
    refreshGrowthStatus({ force: true });
    refreshGrowthTimeline({ force: true });
    if (
      kind === 'persona_bootstrapped' ||
      pid === 'shared' ||
      pid === selectedPersonaId
    ) {
      personaInspectorStale = true;
      inspectSelectedPersona({ force: true });
    }
    scheduleStateOnlyRefresh();
    markTabUnread('growth');
    return;
  }

  // 9. workspace_event / workspace_switched
  if (msg.type === 'workspace_event' || msg.type === 'workspace_switched') {
    pushUnifiedLog('workspace', msg.type, msg.cwd || '');
    timelinesByStreamKey.clear();
    streamingBubbleByKey.clear();
    refresh();
    return;
  }

  // 10. permission_policy_updated / permission_auto_approved / runtime_settings_updated / model_changed ([D-1516], [D-4205])
  if (msg.type === 'permission_policy_updated') {
    state.permissionPolicy = msg.permissionPolicy || state.permissionPolicy;
    state.autoApprove = Boolean(msg.autoApprove);
    if (msg.decisionApproval && typeof msg.decisionApproval === 'object') {
      state.decisionApproval = msg.decisionApproval;
    }
    if (state.autoApprove) {
      state.pendingPermissions = [];
      renderPermissions();
    }
    renderHeader();
    pushUnifiedLog(
      'tool',
      'permission_policy_updated: ' + state.permissionPolicy,
      'resolvedCount=' + (msg.resolvedCount || 0)
    );
    return;
  }

  if (msg.type === 'permission_auto_approved') {
    const tc = msg.toolCall || {};
    const toolTitle = tc.title || tc.name || tc.toolCallId || 'tool';
    const actorStr = msg.personaId ? ('@' + msg.personaId) : 'agent';
    const prefix = msg.source === 'decision'
      ? '[AI判定 自動承認] '
      : ('[自動承認 ' + (msg.optionId || 'allow_once') + '] ');
    pushUnifiedLog(
      'tool',
      prefix + actorStr + ' ' + toolTitle,
      msg.contextId || msg.taskId || ''
    );
    markTabUnread('logs');
    return;
  }

  if (msg.type === 'runtime_settings_updated') {
    if (msg.runtimeSettings && typeof msg.runtimeSettings === 'object') {
      state.runtimeSettings = msg.runtimeSettings;
    }
    renderHeader();
    pushUnifiedLog(
      'workspace',
      'runtime_settings_updated',
      'chat=' + (state.runtimeSettings && state.runtimeSettings.chatMaxStepsPerTurn) +
      ' kanban=' + (state.runtimeSettings && state.runtimeSettings.kanbanMaxStepsPerTurn)
    );
    return;
  }

  if (msg.type === 'model_changed') {
    scheduleStateOnlyRefresh();
    return;
  }

  // permission_requested / permission_resolved / queue_changed / signal_sent
  scheduleStateOnlyRefresh();
}

function connectWs() {
  const proto = location.protocol === 'https:' ? 'wss:' : 'ws:';
  const ws = new WebSocket(proto + '//' + location.host + '/ws?token=' + encodeURIComponent(csrfToken));
  ws.addEventListener('message', (ev) => {
    try {
      const parsed = JSON.parse(ev.data);
      handleWsMessage(parsed);
    } catch (err) {
      console.error('WS parse error:', err);
    }
  });
  ws.addEventListener('close', () => {
    setTimeout(connectWs, 1500);
  });
}

function bindWorkbenchEvents() {
  // Copy cwd
  document.getElementById('btn-copy-cwd')?.addEventListener('click', async () => {
    const cwd = (state.session && state.session.cwd) || '';
    if (!cwd) return;
    try {
      if (navigator.clipboard && navigator.clipboard.writeText) {
        await navigator.clipboard.writeText(cwd);
        showToast('cwd パスをコピーしました', 'ok');
      }
    } catch (_) {
      showToast(cwd, 'ok');
    }
  });

  // Unified Settings Dialog (#settings-dialog) controls ([D-3307], RV-001, RV-005)
  document.querySelectorAll('.settings-nav-btn').forEach(btn => {
    btn.addEventListener('click', () => {
      const stab = btn.getAttribute('data-stab') || 'workspace';
      openSettingsDialog(stab);
    });
  });
  document.getElementById('btn-settings-close')?.addEventListener('click', () => {
    const dlg = document.getElementById('settings-dialog');
    if (dlg && dlg.open) dlg.close();
  });
  document.getElementById('btn-settings-jump-perm')?.addEventListener('click', () => {
    document.querySelectorAll('dialog[open]').forEach(d => d.close());
    permDrawerCollapsed = false;
    if (typeof renderPermissions === 'function') renderPermissions();
    const banner = document.getElementById('permission-banner');
    const firstBtn = banner ? banner.querySelector('.perm-floating-body button') : null;
    if (firstBtn && typeof firstBtn.focus === 'function') {
      firstBtn.focus();
    } else {
      banner?.focus?.();
    }
  });
  document.getElementById('pf-target-selector')?.addEventListener('change', async (ev) => {
    const val = ev.target.value;
    if (val && val !== '__new__') {
      profileEditorIsNew = false;
      await selectPersona(val);
    }
  });

  // 5 entry points for openSettingsDialog ([D-3307].3)
  document.getElementById('btn-open-settings')?.addEventListener('click', () => {
    openSettingsDialog(activeSettingsTab || 'workspace');
  });
  document.getElementById('btn-open-workspace-dialog')?.addEventListener('click', () => {
    openSettingsDialog('workspace', { target: 'cwd' });
  });
  document.getElementById('cwd-display-pill')?.addEventListener('click', () => {
    openSettingsDialog('workspace', { target: 'cwd' });
  });
  document.getElementById('bothome-pill')?.addEventListener('click', () => {
    openSettingsDialog('workspace', { target: 'botHome' });
  });
  document.getElementById('btn-connect-bothome')?.addEventListener('click', () => {
    openSettingsDialog('workspace', { target: 'botHome' });
  });
  document.getElementById('btn-chat-model-shortcut')?.addEventListener('click', () => {
    openSettingsDialog('runtime');
  });
  const singleTargetMetaEl = document.getElementById('single-chat-target-meta');
  if (singleTargetMetaEl) {
    singleTargetMetaEl.addEventListener('click', () => {
      openSettingsDialog('runtime');
    });
    singleTargetMetaEl.addEventListener('keydown', (ev) => {
      if (ev.key === 'Enter' || ev.key === ' ') {
        ev.preventDefault();
        openSettingsDialog('runtime');
      }
    });
  }
  document.getElementById('btn-runtime-limits')?.addEventListener('click', () => {
    openSettingsDialog('runtime');
  });
  document.getElementById('btn-left-new-persona')?.addEventListener('click', () => {
    openSettingsDialog('profiles', { newProfile: true });
  });
  document.getElementById('btn-chat-connect-bothome')?.addEventListener('click', () => {
    openSettingsDialog('workspace', { target: 'botHome' });
  });
  document.getElementById('btn-sb-connect-bothome')?.addEventListener('click', () => {
    openSettingsDialog('workspace', { target: 'botHome' });
  });
  document.getElementById('btn-pf-connect-bothome')?.addEventListener('click', () => {
    openSettingsDialog('workspace', { target: 'botHome' });
  });
  document.getElementById('btn-growth-connect-bothome')?.addEventListener('click', () => {
    openSettingsDialog('workspace', { target: 'botHome' });
  });

  // Floating permission drawer & overlay notification banners ([D-3306], RV-003, RV-004)
  document.getElementById('btn-perm-collapse')?.addEventListener('click', () => {
    permDrawerCollapsed = !permDrawerCollapsed;
    if (typeof renderPermissions === 'function') renderPermissions();
  });
  document.getElementById('btn-topbar-permissions')?.addEventListener('click', () => {
    permDrawerCollapsed = false;
    if (typeof renderPermissions === 'function') renderPermissions();
    const banner = document.getElementById('permission-banner');
    const firstBtn = banner ? banner.querySelector('.perm-floating-body button') : null;
    if (firstBtn && typeof firstBtn.focus === 'function') {
      firstBtn.focus();
    } else {
      banner?.focus?.();
    }
  });
  document.getElementById('btn-kanban-error-close')?.addEventListener('click', () => {
    clearKanbanErrorBanner();
  });
  document.getElementById('btn-sb-external-dismiss')?.addEventListener('click', () => {
    pendingExternalBoardUpdate = null;
    renderSharedBoardTab();
  });

  // Workspace browser & switch controls
  document.getElementById('btn-ws-browse-cwd')?.addEventListener('click', () => setWsBrowserTarget('cwd'));
  document.getElementById('btn-ws-browse-bothome')?.addEventListener('click', () => setWsBrowserTarget('botHome'));
  document.getElementById('btn-ws-browse-up')?.addEventListener('click', () => {
    if (wsBrowserParentPath) browseWorkspacePath(wsBrowserParentPath);
  });
  document.getElementById('btn-ws-browse-roots')?.addEventListener('click', () => browseWorkspacePath('__roots__'));
  document.getElementById('btn-ws-switch-submit')?.addEventListener('click', submitWorkspaceSwitch);

  // 3-Choice Approval Policy Switch & Runtime Limits Save ([D-1516], [D-3307], [D-4205])
  document.querySelectorAll('#approval-policy-group [data-policy]').forEach(btn => {
    btn.addEventListener('click', () => {
      if (btn.disabled) return;
      const nextPolicy = btn.getAttribute('data-policy');
      if (nextPolicy) {
        setApprovalPolicy(nextPolicy);
      }
    });
  });
  document.getElementById('btn-save-runtime-limits')?.addEventListener('click', saveRuntimeLimitsDialog);
  document.querySelectorAll('input[name="theme-choice"]').forEach(radio => {
    radio.addEventListener('change', (ev) => {
      if (ev.target && ev.target.checked) {
        setTheme(ev.target.value);
      }
    });
  });

  // Model & Reasoning Effort
  document.getElementById('session-model')?.addEventListener('change', async (ev) => {
    const val = ev.target.value;
    if (!val) return;
    const isReset = val === 'default';
    try {
      await api('/api/model', 'POST', {
        personaId: state.botMode ? selectedPersonaId : undefined,
        model: isReset ? null : val,
        resetToAuto: isReset
      });
      showToast(isReset ? 'モデル設定を自動（プロファイル／起動設定）へリセットしました' : ('モデルを変更しました: ' + val), 'ok');
      await refreshStateOnly();
    } catch (err) {
      showToast('モデル変更エラー: ' + err.message, 'error');
      renderHeader();
    }
  });

  document.getElementById('session-reasoning-effort')?.addEventListener('change', async (ev) => {
    const reasoningEffort = ev.target.value;
    if (!reasoningEffort) return;
    try {
      await api('/api/reasoning_effort', 'POST', { reasoningEffort });
      showToast('推論強度を変更しました: ' + reasoningEffort, 'ok');
      scheduleStateOnlyRefresh();
    } catch (err) {
      showToast('推論強度変更エラー: ' + err.message, 'error');
    }
  });

  // Pane visibility tabs
  document.querySelectorAll('#pane-tabs button').forEach(btn => {
    btn.addEventListener('click', () => {
      activePaneMode = btn.getAttribute('data-pane') || 'all';
      applyPaneVisibility();
    });
  });

  // Global signals & shutdown
  document.getElementById('btn-global-stop')?.addEventListener('click', async () => {
    try {
      await api('/api/signal', 'POST', { signal: 'SIGSTOP' });
      showToast('全プロセスを一時停止しました (SIGSTOP)', 'ok');
      scheduleStateOnlyRefresh();
    } catch (err) {
      showToast('SIGSTOP エラー: ' + err.message, 'error');
    }
  });
  document.getElementById('btn-global-cont')?.addEventListener('click', async () => {
    try {
      await api('/api/signal', 'POST', { signal: 'SIGCONT' });
      showToast('全プロセスを再開しました (SIGCONT)', 'ok');
      scheduleStateOnlyRefresh();
    } catch (err) {
      showToast('SIGCONT エラー: ' + err.message, 'error');
    }
  });
  document.getElementById('btn-shutdown')?.addEventListener('click', async () => {
    if (typeof window.confirm === 'function' && !window.confirm('ワークベンチを終了しますか？')) {
      return;
    }
    try {
      await api('/api/shutdown', 'POST', {});
      showToast('ワークベンチを終了しています...', 'ok');
    } catch (err) {
      showToast('終了エラー: ' + err.message, 'error');
    }
  });

  // Center pane chat mode & controls
  document.getElementById('tab-chat-single')?.addEventListener('click', () => setChatMode('single'));
  document.getElementById('tab-chat-group')?.addEventListener('click', () => setChatMode('group'));
  document.getElementById('chat-form')?.addEventListener('submit', (ev) => {
    ev.preventDefault();
    submitChatMessage();
  });
  document.getElementById('chat-input')?.addEventListener('keydown', (ev) => {
    if ((ev.ctrlKey || ev.metaKey) && ev.key === 'Enter') {
      ev.preventDefault();
      submitChatMessage();
    }
  });
  const chatFormEl = document.getElementById('chat-form');
  if (chatFormEl) {
    chatFormEl.addEventListener('dragover', (ev) => {
      ev.preventDefault();
      chatFormEl.classList.add('is-dragover');
    });
    chatFormEl.addEventListener('dragleave', () => {
      chatFormEl.classList.remove('is-dragover');
    });
    chatFormEl.addEventListener('drop', (ev) => {
      ev.preventDefault();
      chatFormEl.classList.remove('is-dragover');
      addChatAttachmentFiles(ev.dataTransfer && ev.dataTransfer.files);
    });
  }
  document.getElementById('btn-chat-attach')?.addEventListener('click', () => {
    document.getElementById('chat-attach-input')?.click();
  });
  document.getElementById('chat-attach-input')?.addEventListener('change', (ev) => {
    addChatAttachmentFiles(ev.target.files);
    ev.target.value = '';
  });
  document.getElementById('btn-chat-new-session')?.addEventListener('click', () => {
    startNewChatSession();
  });
  document.getElementById('chat-cancel-btn')?.addEventListener('click', async () => {
    try {
      if (activeChatMode === 'group') {
        await api('/api/chat/group/cancel', 'POST', {});
        clearAllGroupChatActivity();
      } else {
        await api('/api/chat/cancel', 'POST', {
          personaId: state.botMode ? selectedPersonaId : undefined,
          contextId: currentChatStreamKey()
        });
        clearPersonaChatActivity(state.botMode ? selectedPersonaId : 'mode_a');
      }
      renderLeftBotList();
      renderCenterChat();
      showToast('キャンセル要求を送信しました', 'ok');
    } catch (err) {
      showToast('キャンセルエラー: ' + err.message, 'error');
    }
  });
  document.getElementById('btn-group-stop')?.addEventListener('click', async () => {
    try {
      await api('/api/chat/group/cancel', 'POST', {});
      clearAllGroupChatActivity();
      showToast('グループ議論を停止しました', 'ok');
      renderLeftBotList();
      renderCenterChat();
    } catch (err) {
      showToast('グループ議論停止エラー: ' + err.message, 'error');
    }
  });
  document.getElementById('btn-chat-decompose')?.addEventListener('click', () => {
    const reqText = (document.getElementById('chat-input')?.value || '').trim();
    openDecomposePreview({ requirementText: reqText || '現在の会話・要件をサブタスクへ分解してください' });
  });

  // Right pane 4 tabs
  document.querySelectorAll('.rtab').forEach(btn => {
    btn.addEventListener('click', () => {
      const tabKey = btn.getAttribute('data-rtab') || 'kanban';
      selectRightTab(tabKey);
    });
  });

  // Kanban toolbar & dialogs
  document.getElementById('btn-new-card')?.addEventListener('click', () => openCardEditorDialog('create', null));
  document.getElementById('btn-board-decompose')?.addEventListener('click', () => {
    openDecomposePreview({ requirementText: 'プロジェクトの要件を調査してサブタスクへ分解してください' });
  });
  document.getElementById('board-workspace-filter')?.addEventListener('change', (ev) => {
    activeWorkspaceFilter = ev.target.value || 'all';
    renderKanbanBoard();
  });
  document.getElementById('board-exception-filter')?.addEventListener('change', (ev) => {
    activeExceptionFilter = ev.target.value || 'all';
    renderKanbanBoard();
  });

  document.getElementById('ce-assignee')?.addEventListener('change', () => {
    validateCardEditorSegregation();
    updateCardEditorEffectiveModelsPreview();
  });
  document.getElementById('ce-reviewer')?.addEventListener('change', () => {
    validateCardEditorSegregation();
    updateCardEditorEffectiveModelsPreview();
  });
  document.getElementById('ce-autostart')?.addEventListener('change', () => {
    validateCardEditorSegregation();
  });
  document.getElementById('ce-model')?.addEventListener('change', updateCardEditorEffectiveModelsPreview);
  document.getElementById('btn-ce-continue-run')?.addEventListener('click', async () => {
    if (!editingCardId) return;
    const extraText = (document.getElementById('ce-needs-input-answer')?.value || '').trim();
    await continuePausedCard(editingCardId, extraText);
    const dlg = document.getElementById('card-editor-dialog');
    if (dlg && dlg.open) dlg.close();
  });
  document.getElementById('card-editor-form')?.addEventListener('submit', (ev) => {
    ev.preventDefault();
    submitCardEditorForm();
  });
  document.getElementById('btn-ce-cancel')?.addEventListener('click', () => {
    const dlg = document.getElementById('card-editor-dialog');
    if (dlg && dlg.open) dlg.close();
  });
  document.getElementById('btn-ce-decompose')?.addEventListener('click', () => {
    const dlg = document.getElementById('card-editor-dialog');
    if (dlg && dlg.open) dlg.close();
    openDecomposePreview({ sourceCardId: editingCardId });
  });
  document.getElementById('btn-ce-answer-resume')?.addEventListener('click', async () => {
    const ans = (document.getElementById('ce-needs-input-answer')?.value || '').trim();
    if (!ans || !editingCardId) {
      showToast('回答を入力してください', 'error');
      return;
    }
    const updBudget = {};
    const tVal = parseInt(document.getElementById('ce-needs-input-budget-tokens')?.value || '', 10);
    const uVal = parseInt(document.getElementById('ce-needs-input-budget-uncached')?.value || '', 10);
    if (Number.isFinite(tVal) && tVal > 0) updBudget.maxTotalTokens = tVal;
    if (Number.isFinite(uVal) && uVal > 0) updBudget.maxUncachedPromptTokens = uVal;
    try {
      await api('/api/board/answer', 'POST', {
        cardId: editingCardId,
        answerText: ans,
        updatedBudget: Object.keys(updBudget).length > 0 ? updBudget : undefined
      });
      showToast('回答を送信してタスクを再開しました', 'ok');
      const dlg = document.getElementById('card-editor-dialog');
      if (dlg && dlg.open) dlg.close();
      scheduleStateOnlyRefresh();
    } catch (err) {
      showToast('回答エラー: ' + err.message, 'error');
    }
  });
  document.getElementById('btn-ce-request-rework')?.addEventListener('click', async () => {
    const comment = (document.getElementById('ce-rework-comment')?.value || '').trim();
    if (!comment || !editingCardId) {
      showToast('差し戻し理由を入力してください', 'error');
      return;
    }
    try {
      await api('/api/board/transition', 'POST', {
        cardId: editingCardId,
        toState: 'in_progress',
        comment,
        actorType: 'human'
      });
      showToast('カードを差し戻しました', 'ok');
      const dlg = document.getElementById('card-editor-dialog');
      if (dlg && dlg.open) dlg.close();
      scheduleStateOnlyRefresh();
    } catch (err) {
      showToast('差し戻しエラー: ' + err.message, 'error');
    }
  });

  // Decompose preview dialog
  document.getElementById('btn-dec-commit')?.addEventListener('click', commitDecomposePreview);
  document.getElementById('btn-dec-cancel')?.addEventListener('click', () => {
    currentDecomposePreview = null;
    const dlg = document.getElementById('decompose-preview-dialog');
    if (dlg && dlg.open) dlg.close();
  });

  // Plan Squash & Card Delete confirmation dialogs ([D-1820])
  document.getElementById('btn-squash-submit')?.addEventListener('click', submitPlanSquashDialog);
  document.getElementById('btn-squash-cancel')?.addEventListener('click', () => {
    pendingSquashTarget = null;
    const dlg = document.getElementById('plan-squash-dialog');
    if (dlg && dlg.open) dlg.close();
  });
  document.getElementById('btn-delete-confirm')?.addEventListener('click', confirmCardDeleteDialog);
  document.getElementById('btn-delete-cancel')?.addEventListener('click', () => {
    pendingDeleteTarget = null;
    const dlg = document.getElementById('card-delete-dialog');
    if (dlg && dlg.open) dlg.close();
  });
  document.getElementById('btn-lane-clear-done')?.addEventListener('click', openDoneClearDialog);
  document.getElementById('btn-kanban-bulk-mode')?.addEventListener('click', () => toggleKanbanBulkMode());
  document.getElementById('btn-kanban-delete-selected')?.addEventListener('click', openSelectedBulkDeleteDialog);

  // Diff viewer & Edit dialog
  document.getElementById('btn-diff-close')?.addEventListener('click', () => {
    const dlg = document.getElementById('diff-viewer-dialog');
    if (dlg && dlg.open) dlg.close();
  });
  document.getElementById('edit-cancel')?.addEventListener('click', () => {
    const dlg = document.getElementById('edit-dialog');
    if (dlg && dlg.open) dlg.close();
  });
  document.getElementById('edit-save')?.addEventListener('click', async () => {
    const relPath = (document.getElementById('edit-path')?.value || '').trim();
    const content = document.getElementById('edit-content')?.value || '';
    if (!editingTaskId || !relPath) {
      showToast('相対パスを入力してください', 'error');
      return;
    }
    try {
      await api('/api/cards/edit', 'POST', {
        taskId: editingTaskId,
        relativePath: relPath,
        content
      });
      showToast('ファイルを保存しスタックをリベースしました', 'ok');
      const dlg = document.getElementById('edit-dialog');
      if (dlg && dlg.open) dlg.close();
      scheduleStateOnlyRefresh();
    } catch (err) {
      showToast('ファイル編集エラー: ' + err.message, 'error');
    }
  });

  // Shared board tab controls
  document.getElementById('shared-board-selector')?.addEventListener('change', (ev) => {
    if (ev.target.value) loadSharedBoard(ev.target.value, { activate: true });
  });
  document.getElementById('btn-shared-board-new')?.addEventListener('click', createNewSharedBoard);
  document.getElementById('btn-sb-mode-edit')?.addEventListener('click', () => setSharedBoardViewMode('edit'));
  document.getElementById('btn-sb-mode-preview')?.addEventListener('click', () => setSharedBoardViewMode('preview'));
  document.getElementById('btn-sb-mode-split')?.addEventListener('click', () => setSharedBoardViewMode('split'));
  document.getElementById('shared-board-editor')?.addEventListener('input', () => {
    sharedBoardDirty = true;
    updateSharedBoardPreview();
  });
  document.getElementById('shared-board-title')?.addEventListener('input', () => {
    sharedBoardDirty = true;
  });
  document.getElementById('btn-sb-save')?.addEventListener('click', () => saveSharedBoard('overwrite'));
  document.getElementById('btn-sb-clear')?.addEventListener('click', () => saveSharedBoard('clear'));
  document.getElementById('btn-sb-delete')?.addEventListener('click', deleteCurrentSharedBoard);
  document.getElementById('btn-sb-reload-latest')?.addEventListener('click', () => {
    if (pendingExternalBoardUpdate && pendingExternalBoardUpdate.board) {
      activeSharedBoard = pendingExternalBoardUpdate.board;
      sharedBoardDirty = false;
      pendingExternalBoardUpdate = null;
      renderSharedBoardTab();
    } else if (activeSharedBoardId) {
      loadSharedBoard(activeSharedBoardId, { activate: false });
    }
  });

  // Profile Management controls (#spanel-profiles)
  document.getElementById('btn-profile-new-mode')?.addEventListener('click', enterProfileNewMode);
  document.getElementById('btn-persona-reload')?.addEventListener('click', async () => {
    try {
      await api('/api/personas/reload', 'POST', { personaId: selectedPersonaId || 'default' });
      personaInspectorStale = true;
      await inspectSelectedPersona({ force: true });
      showToast('コンテキストを再読み込みしました', 'ok');
    } catch (err) {
      showToast('再読み込みエラー: ' + err.message, 'error');
    }
  });
  document.getElementById('btn-profile-delete')?.addEventListener('click', deleteSelectedPersona);
  document.getElementById('profile-editor-form')?.addEventListener('submit', (ev) => {
    ev.preventDefault();
    submitProfileForm();
  });
  document.getElementById('btn-pf-icon-clear')?.addEventListener('click', () => {
    profileEditorIcon = '';
    renderProfileIconPresets();
  });
  document.getElementById('pf-icon-file')?.addEventListener('change', (ev) => {
    const file = ev.target.files && ev.target.files[0];
    if (!file) return;
    if (file.size > 65536) {
      showToast('アイコン画像は 64 KB 以下にしてください', 'error');
      ev.target.value = '';
      return;
    }
    const reader = new FileReader();
    reader.addEventListener('load', () => {
      if (typeof reader.result === 'string') {
        profileEditorIcon = reader.result;
        renderProfileIconPresets();
      }
    });
    reader.readAsDataURL(file);
  });
  document.querySelectorAll('#pf-md-tabs button').forEach(btn => {
    btn.addEventListener('click', () => {
      const editor = document.getElementById('pf-md-editor');
      if (editor) profileFileDrafts[profileEditorActiveFile] = editor.value;
      profileEditorActiveFile = btn.getAttribute('data-file') || 'SOUL.md';
      renderProfileMdArea();
    });
  });
  document.getElementById('pf-md-editor')?.addEventListener('input', (ev) => {
    profileFileDrafts[profileEditorActiveFile] = ev.target.value;
  });
  document.getElementById('btn-pf-md-edit')?.addEventListener('click', () => {
    profileEditorMdPreview = false;
    renderProfileMdArea();
  });
  document.getElementById('btn-pf-md-preview')?.addEventListener('click', () => {
    const editor = document.getElementById('pf-md-editor');
    if (editor) profileFileDrafts[profileEditorActiveFile] = editor.value;
    profileEditorMdPreview = true;
    renderProfileMdArea();
  });

  // Growth & Logs tab controls
  document.getElementById('btn-reflect-now')?.addEventListener('click', triggerReflectNow);
  document.getElementById('btn-growth-refresh')?.addEventListener('click', async () => {
    growthStatusStale = true;
    growthTimelineStale = true;
    await Promise.all([
      refreshGrowthStatus({ force: true }),
      refreshGrowthTimeline({ force: true })
    ]);
  });
  document.getElementById('log-type-filter')?.addEventListener('change', renderLogsTab);
  document.getElementById('btn-log-clear')?.addEventListener('click', () => {
    unifiedEventLogs.length = 0;
    renderLogsTab();
  });
}

// Expose deterministic helpers for automated UI & purity tests ([D-1424], [D-1516]..[D-1518], [D-3302], [D-3307]).
window.__fmWorkbenchHelpers = {
  escapeHtml,
  renderSafeMarkdown,
  sanitizeLinkHref,
  canonicalLaneForCard,
  handleWsMessage,
  selectPersona,
  getCacheState,
  formatLayerLabel,
  resolvePredictedCardModels,
  isStepLimitPausedCard,
  getPersonaActivity,
  activeToolsByCardId,
  activeReviewCardIds,
  clearAllGroupChatActivity,
  isPostApprovalIntegrationEscalation,
  parsePlanAcceptanceHeader,
  formatIntegrationBadgeInfo,
  retryIntegrateCardApi,
  archiveCardApi,
  deleteCardApi,
  batchDeleteCardsApi,
  planSquashApi,
  openDoneClearDialog,
  openBatchDeleteDialog,
  toggleKanbanBulkMode,
  formatDateTime,
  formatTime,
  formatNumber,
  formatBytes,
  formatRatio,
  openSettingsDialog,
  THEME_STORAGE_KEY,
  readStoredTheme,
  persistTheme,
  applyTheme,
  setTheme,
  initTheme,
  getCurrentTheme
};

initTheme();
bindWorkbenchEvents();
connectWs();
refresh();
})();''';

/// Self-contained embedded HTML/CSS/Vanilla ES2022 JS for the local 3-pane
/// Bot & Kanban Workbench UI ([D-323], [D-918], [D-919], [D-1325]).
/// Strictly contains ZERO external network URLs or CDN references (`TA-P4-06`).
const String kanbanIndexHtml = r'''
<!DOCTYPE html>
<html lang="ja">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <meta name="csrf-token" content="__CSRF_TOKEN__" />
  <script>
    (function () {
      var theme = 'dark';
      try {
        var stored = window.localStorage.getItem('tsuka_kanban_theme');
        if (stored === 'light' || stored === 'dark') theme = stored;
      } catch (_) {}
      document.documentElement.setAttribute('data-theme', theme);
    })();
  </script>
  <title>束石 (Tsuka-Ishi) — ワークベンチ</title>
  <style>
:root {
  --bg: #09090b;
  --surface: #111114;
  --surface-2: #18181c;
  --surface-3: #222228;
  --surface-hover: rgba(255, 255, 255, 0.045);
  --border: #27272a;
  --border-strong: #3f3f46;
  --text: #fafafa;
  --text-sub: #d4d4d8;
  --muted: #a1a1aa;
  --accent: #2563eb;
  --accent-text: #60a5fa;
  --accent-soft: rgba(37, 99, 235, 0.16);
  --ok: #16a34a;
  --ok-text: #4ade80;
  --ok-soft: rgba(22, 163, 74, 0.16);
  --warn: #d97706;
  --warn-text: #fbbf24;
  --warn-soft: rgba(217, 119, 6, 0.16);
  --danger: #dc2626;
  --danger-text: #f87171;
  --danger-soft: rgba(220, 38, 38, 0.16);
  color-scheme: dark;
  --on-accent: #ffffff;
  --on-danger: #ffffff;
  --on-warn: #09090b;
  --accent-hover: #2b6bf0;
  --danger-hover: #e02828;
  --danger-border: #fecaca;
  --danger-ghost-hover-bg: #dc2626;
  --danger-ghost-hover-text: #ffffff;
  --warn-border: #d97706;
  --warn-border-hover: #f59e0b;
  --warn-border-subtle: rgba(217, 119, 6, 0.25);
  --warn-border-strong: rgba(217, 119, 6, 0.45);
  --warn-hover: rgba(217, 119, 6, 0.24);
  --control-border: #71717a;
  --control-border-hover: #a1a1aa;
  --focus-ring: #60a5fa;
  --shadow-sm: 0 8px 24px rgba(0, 0, 0, 0.45);
  --shadow-md: 0 12px 32px rgba(0, 0, 0, 0.55);
  --shadow-lg: 0 20px 48px rgba(0, 0, 0, 0.6);
  --backdrop: rgba(0, 0, 0, 0.65);
}

html[data-theme="light"] {
  color-scheme: light;
  --bg: #f4f4f5;
  --surface: #ffffff;
  --surface-2: #f8f8fa;
  --surface-3: #e4e4e7;
  --surface-hover: rgba(0, 0, 0, 0.05);
  --border: #d4d4d8;
  --border-strong: #a1a1aa;
  --text: #09090b;
  --text-sub: #27272a;
  --muted: #52525b;
  --accent: #2563eb;
  --accent-text: #1d4ed8;
  --accent-soft: rgba(37, 99, 235, 0.12);
  --ok: #15803d;
  --ok-text: #166534;
  --ok-soft: rgba(22, 163, 74, 0.14);
  --warn: #d97706;
  --warn-text: #92400e;
  --warn-soft: rgba(217, 119, 6, 0.14);
  --danger: #dc2626;
  --danger-text: #b91c1c;
  --danger-soft: rgba(220, 38, 38, 0.12);
  --on-accent: #ffffff;
  --on-danger: #ffffff;
  --on-warn: #09090b;
  --accent-hover: #1e40af;
  --danger-hover: #991b1b;
  --danger-border: #dc2626;
  --danger-ghost-hover-bg: #450a0a;
  --danger-ghost-hover-text: #ffffff;
  --warn-border: #b45309;
  --warn-border-hover: #92400e;
  --warn-border-subtle: rgba(180, 83, 9, 0.28);
  --warn-border-strong: rgba(180, 83, 9, 0.52);
  --warn-hover: rgba(217, 119, 6, 0.22);
  --control-border: #71717a;
  --control-border-hover: #52525b;
  --focus-ring: #2563eb;
  --shadow-sm: 0 8px 24px rgba(0, 0, 0, 0.12);
  --shadow-md: 0 12px 32px rgba(0, 0, 0, 0.16);
  --shadow-lg: 0 20px 48px rgba(0, 0, 0, 0.22);
  --backdrop: rgba(9, 9, 11, 0.38);
}

* {
  box-sizing: border-box;
}

body {
  margin: 0;
  font-family: system-ui, -apple-system, "Segoe UI", sans-serif;
  background: var(--bg);
  color: var(--text);
  height: 100vh;
  display: flex;
  flex-direction: column;
  font-size: 13px;
  line-height: 1.45;
  overflow: hidden;
}

.hidden {
  display: none !important;
}

.spacer {
  flex: 1 1 auto;
}

.flex-1 {
  flex: 1 1 0%;
}

.full-width {
  width: 100%;
}

.muted-text {
  color: var(--muted);
  font-size: 12px;
}

/* Tabular Numbers & Right-Aligned Numeric Columns ([D-3302]) */
.tabular-nums,
.lane-count,
.badge,
.meta-pill,
.perm-count-badge,
#group-turn-counter,
#chat-activity-bar,
.growth-table td,
.growth-table th.col-num,
.md-table td,
.detail-grid,
.budget-meter,
.msg-head span,
input[type="number"],
.col-num {
  font-variant-numeric: tabular-nums;
}

.col-num,
.growth-table th.col-num,
.growth-table td.col-num {
  text-align: right;
  font-variant-numeric: tabular-nums;
}

/* Controls & Strict Button Hierarchy ([D-3303], [D-3304], [D-3305]) */
select,
input:not([type="checkbox"]):not([type="radio"]):not([type="file"]),
textarea,
button {
  font-family: inherit;
  font-size: 12px;
  border-radius: 6px;
  border: 1px solid var(--control-border);
  background: var(--surface-2);
  color: var(--text);
}

select,
input:not([type="checkbox"]):not([type="radio"]):not([type="file"]) {
  height: 32px;
  padding: 0 8px;
}

textarea {
  padding: 8px;
  resize: vertical;
}

input[type="checkbox"],
input[type="radio"] {
  accent-color: var(--accent);
  cursor: pointer;
}

select:focus-visible,
input:focus-visible,
textarea:focus-visible,
button:focus-visible,
a:focus-visible,
[tabindex]:focus-visible {
  outline: 2px solid var(--focus-ring);
  outline-offset: 2px;
}

button {
  height: 32px;
  padding: 0 12px;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  gap: 6px;
  cursor: pointer;
  font-weight: 500;
  color: var(--text-sub);
  background: var(--surface-2);
  border: 1px solid var(--control-border);
  white-space: nowrap;
  transition: background 0.12s ease, border-color 0.12s ease, color 0.12s ease;
}

button:hover:not(:disabled) {
  background: var(--surface-3);
  border-color: var(--control-border-hover);
  color: var(--text);
}

button:disabled {
  opacity: 0.45;
  cursor: not-allowed;
}

button.small {
  height: 28px;
  min-height: 28px;
  padding: 0 8px;
  font-size: 11.5px;
  gap: 4px;
}

/* Secondary neutral aliases (solid green/amber abolished per [D-3304]) */
button.subtle,
button.ok,
button.warn {
  background: var(--surface-2);
  border-color: var(--control-border);
  color: var(--text-sub);
}

button.subtle:hover:not(:disabled),
button.ok:hover:not(:disabled),
button.warn:hover:not(:disabled) {
  background: var(--surface-3);
  border-color: var(--control-border-hover);
  color: var(--text);
}

/* Primary action (max 1 per active view/dialog, 0 in topbar) */
button.primary {
  background: var(--accent);
  border-color: var(--accent);
  color: var(--on-accent);
  font-weight: 600;
}

button.primary:hover:not(:disabled) {
  background: var(--accent-hover);
  border-color: var(--accent-hover);
  color: var(--on-accent);
}

/* Ghost & Danger-Ghost (neutral at rest; danger-ghost shifts to high-contrast danger tokens on hover for 3:1 boundary/bg and 4.5:1 text) */
button.ghost {
  background: transparent;
  border-color: transparent;
  color: var(--muted);
}

button.ghost:hover:not(:disabled) {
  background: var(--surface-hover);
  border-color: transparent;
  color: var(--text);
}

button.danger-ghost,
.card-quick-delete,
.lane-clear-btn {
  background: transparent;
  border-color: transparent;
  color: var(--muted);
}

button.danger-ghost:hover:not(:disabled),
.card-quick-delete:hover:not(:disabled),
.lane-clear-btn:hover:not(:disabled) {
  background: var(--danger-ghost-hover-bg);
  border-color: var(--danger-border);
  color: var(--danger-ghost-hover-text);
}

/* Solid .danger class reserved strictly for final delete confirmation modal (#btn-delete-confirm); danger-ghost uses hover-only tokens above */
button.danger {
  background: var(--danger);
  border-color: var(--danger);
  color: var(--on-danger);
  font-weight: 600;
}

button.danger:hover:not(:disabled) {
  background: var(--danger-hover);
  border-color: var(--danger-hover);
  color: var(--on-danger);
}

button.warn-pill {
  background: var(--warn-soft);
  border-color: var(--warn-border);
  color: var(--warn-text);
}

button.warn-pill:hover:not(:disabled) {
  background: var(--warn-hover);
  border-color: var(--warn-border-hover);
  color: var(--warn-text);
}

.num-narrow {
  width: 64px;
  text-align: right;
}

/* Slim 44px Topbar ([D-3305], [D-3306], [D-3307]) */
header.topbar {
  height: 44px;
  min-height: 44px;
  max-height: 44px;
  padding: 0 12px;
  display: flex;
  align-items: center;
  flex-wrap: nowrap;
  gap: 8px;
  background: var(--surface);
  border-bottom: 1px solid var(--border);
  flex-shrink: 0;
  overflow: hidden;
}

.brand {
  font-weight: 600;
  font-size: 13px;
  color: var(--text);
  display: inline-flex;
  align-items: center;
  gap: 6px;
  white-space: nowrap;
  flex-shrink: 0;
}

.mode-badge {
  font-size: 11px;
  font-weight: 600;
  height: 22px;
  padding: 0 8px;
  border-radius: 999px;
  background: var(--surface-3);
  color: var(--text-sub);
  display: inline-flex;
  align-items: center;
  white-space: nowrap;
  flex-shrink: 0;
}

.mode-badge.bot {
  background: var(--accent-soft);
  color: var(--accent-text);
}

.mode-badge.bootstrap {
  background: var(--warn-soft);
  color: var(--warn-text);
}

.cwd-bar,
.topbar-controls {
  display: flex;
  align-items: center;
  gap: 6px;
  flex-wrap: nowrap;
  min-width: 0;
}

.cwd-bar {
  flex: 0 1 auto;
  overflow: hidden;
}

.topbar-controls {
  flex-shrink: 0;
}

.ctrl-label {
  display: inline-flex;
  align-items: center;
  gap: 4px;
  font-size: 11.5px;
  color: var(--muted);
  white-space: nowrap;
  flex-shrink: 0;
}

.meta-pill {
  font-size: 11px;
  height: 24px;
  padding: 0 8px;
  border-radius: 4px;
  border: none;
  background: var(--surface-2);
  color: var(--muted);
  display: inline-flex;
  align-items: center;
  max-width: 200px;
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.cwd-pill {
  color: var(--text-sub);
  max-width: 220px;
  cursor: pointer;
}

.cwd-pill:hover,
.bothome-pill:hover {
  background: var(--surface-3);
  color: var(--text);
}

.bothome-pill {
  color: var(--text-sub);
  max-width: 180px;
  cursor: pointer;
}

#change-pill {
  max-width: 130px;
}

.perm-indicator-btn {
  color: var(--warn-text);
  background: var(--warn-soft);
}

.perm-indicator-btn:hover:not(:disabled) {
  background: var(--warn-hover);
  color: var(--warn-text);
}

.perm-count-badge {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  min-width: 18px;
  height: 18px;
  padding: 0 5px;
  border-radius: 999px;
  background: var(--warn);
  color: var(--on-warn);
  font-size: 10.5px;
  font-weight: 700;
}

.pane-tabs {
  display: inline-flex;
  align-items: center;
  gap: 2px;
  background: var(--bg);
  padding: 2px;
  border-radius: 6px;
  border: 1px solid var(--border);
  flex-shrink: 0;
}

.pane-tabs button {
  height: 24px;
  min-height: 24px;
  background: transparent;
  border: 1px solid transparent;
  padding: 0 8px;
  font-size: 11.5px;
  color: var(--muted);
  border-radius: 4px;
}

.pane-tabs button:hover:not(:disabled) {
  background: var(--surface-hover);
  border-color: var(--control-border);
  color: var(--text);
}

.pane-tabs button.active {
  background: var(--surface-3);
  border-color: var(--focus-ring);
  color: var(--text);
  font-weight: 600;
}

.pane-tabs button.active:hover:not(:disabled) {
  background: var(--surface-3);
  border-color: var(--focus-ring);
  color: var(--text);
}

.settings-open-btn {
  flex-shrink: 0;
}

/* Fixed Bottom-Right Toast with Top-Layer Popover Reset ([D-3306].1) */
.toast-bar {
  display: none;
  position: fixed;
  inset: auto 16px 16px auto;
  right: 16px;
  bottom: 16px;
  z-index: 900;
  margin: 0;
  padding: 8px 12px;
  max-width: min(420px, calc(100vw - 32px));
  border-radius: 6px;
  font-size: 12px;
  border: 1px solid var(--border-strong);
  background: var(--surface-2);
  color: var(--text);
  box-shadow: var(--shadow-sm);
}

.toast-bar.visible,
.toast-bar:popover-open {
  display: block;
  position: fixed;
  inset: auto 16px 16px auto;
  right: 16px;
  bottom: 16px;
  margin: 0;
}

.toast-bar.error {
  border-color: var(--danger);
  background: var(--surface-2);
  color: var(--danger-text);
}

.toast-bar.ok {
  border-color: var(--border-strong);
  background: var(--surface-2);
  color: var(--text);
}

/* Fixed Bottom-Right Floating Permission Drawer ([D-3306].2) */
.perm-banner {
  display: none;
  position: fixed;
  right: 16px;
  bottom: 60px;
  z-index: 850;
  width: min(400px, calc(100vw - 32px));
  max-height: min(55vh, 440px);
  padding: 0;
  margin: 0;
  flex-direction: column;
  background: var(--surface);
  border: 1px solid var(--border-strong);
  border-radius: 8px;
  box-shadow: var(--shadow-md);
  overflow: hidden;
}

.perm-banner.visible {
  display: flex;
}

.perm-floating-head {
  height: 36px;
  min-height: 36px;
  padding: 0 12px;
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  background: var(--surface-2);
  border-bottom: 1px solid var(--border);
  font-size: 12px;
  color: var(--warn-text);
  flex-shrink: 0;
}

.perm-floating-body {
  padding: 8px;
  display: flex;
  flex-direction: column;
  gap: 8px;
  overflow-y: auto;
  max-height: calc(min(55vh, 440px) - 36px);
}

.perm-banner.is-collapsed .perm-floating-body {
  display: none;
}

.perm-banner.is-collapsed .perm-floating-head {
  border-bottom: none;
}

.perm-box {
  background: var(--surface-2);
  border: 1px solid var(--border);
  border-left: 3px solid var(--warn);
  border-radius: 6px;
  padding: 8px 10px;
  display: flex;
  flex-direction: column;
  gap: 6px;
}

.perm-title {
  font-weight: 600;
  font-size: 12px;
  color: var(--warn-text);
}

.perm-reason {
  font-size: 11.5px;
  color: var(--text-sub);
  word-break: break-word;
}

.dialog-perm-jump {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding: 6px 10px;
  margin-bottom: 8px;
  border-radius: 6px;
  background: var(--warn-soft);
  color: var(--warn-text);
  font-size: 12px;
}

/* Full-Bleed 1px Split 3-Pane Workbench ([D-3305].1 & .4) */
main#workbench-layout.workbench {
  flex: 1;
  display: grid;
  grid-template-columns: 240px minmax(360px, 1.05fr) minmax(480px, 1.45fr);
  gap: 0;
  padding: 0;
  min-height: 0;
  overflow: hidden;
}

main#workbench-layout.workbench.single-pane {
  grid-template-columns: 1fr;
}

.pane {
  background: var(--surface);
  border: none;
  border-radius: 0;
  border-right: 1px solid var(--border);
  display: flex;
  flex-direction: column;
  min-height: 0;
  overflow: hidden;
}

#pane-right-workspace,
main#workbench-layout.workbench.single-pane .pane {
  border-right: none;
}

/* Strictly Aligned 40px Pane Headers across Left / Center / Right ([D-3305].4) */
.pane-header {
  height: 40px;
  min-height: 40px;
  max-height: 40px;
  padding: 0 12px;
  border-bottom: 1px solid var(--border);
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  flex-wrap: nowrap;
  background: var(--surface);
  flex-shrink: 0;
  overflow: hidden;
}

.pane-header button,
#single-chat-header button,
.kanban-toolbar button,
header.topbar button {
  flex-shrink: 0;
  white-space: nowrap;
}

.pane-title {
  font-weight: 600;
  font-size: 12.5px;
  color: var(--text);
  white-space: nowrap;
}

.pane-body,
.left-body,
.chat-body,
.right-body {
  padding: 0;
  gap: 0;
  display: flex;
  flex-direction: column;
  flex: 1;
  min-height: 0;
  overflow: hidden;
}

/* Left Pane: Flat Bot List & Monogram Avatars ([D-3301], [D-3304], [D-3305]) */
.bot-list {
  flex: 1;
  overflow-y: auto;
  display: flex;
  flex-direction: column;
  gap: 0;
  min-height: 0;
}

.left-footer {
  padding: 8px 12px;
  border-top: 1px solid var(--border);
  flex-shrink: 0;
}

.bot-list-item {
  position: relative;
  display: flex;
  flex-direction: column;
  gap: 4px;
  padding: 8px 12px;
  border: none;
  border-bottom: 1px solid var(--border);
  border-radius: 0;
  background: transparent;
  cursor: pointer;
  transition: background 0.12s ease;
}

.bot-list-item:hover {
  background: var(--surface-hover);
}

.bot-list-item.is-selected {
  background: var(--surface-2);
  box-shadow: inset 2px 0 0 var(--accent);
}

.bot-item-top {
  display: flex;
  align-items: center;
  gap: 8px;
}

.bot-item-edit-btn {
  height: 24px;
  min-height: 24px;
  padding: 0 6px;
  font-size: 11px;
  flex-shrink: 0;
}

.avatar-chip {
  width: 28px;
  height: 28px;
  border-radius: 6px;
  background: var(--surface-3);
  border: 1px solid var(--border);
  display: inline-flex;
  align-items: center;
  justify-content: center;
  font-size: 11px;
  font-weight: 600;
  letter-spacing: 0.03em;
  color: var(--text-sub);
  flex-shrink: 0;
  overflow: hidden;
}

.avatar-chip.small {
  width: 22px;
  height: 22px;
  font-size: 10px;
}

.avatar-chip.large {
  width: 40px;
  height: 40px;
  font-size: 14px;
}

.avatar-chip img {
  width: 100%;
  height: 100%;
  object-fit: cover;
}

.bot-item-meta {
  flex: 1;
  min-width: 0;
  display: flex;
  flex-direction: column;
  gap: 1px;
}

.bot-item-name {
  font-weight: 600;
  font-size: 12.5px;
  color: var(--text);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.bot-item-handle {
  font-size: 11px;
  color: var(--muted);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.bot-item-model {
  font-size: 10.5px;
  color: var(--muted);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.bot-indicators-row {
  display: flex;
  flex-wrap: wrap;
  gap: 4px;
  align-items: center;
}

.selected-badge {
  font-size: 10px;
  font-weight: 600;
  padding: 1px 6px;
  border-radius: 4px;
  border: none;
  background: var(--accent-soft);
  color: var(--accent-text);
}

/* Status Dots & Activity Pills ([D-3301], [D-3303], [D-3305]) */
.status-dot,
.pulse-dot {
  width: 6px;
  height: 6px;
  border-radius: 50%;
  display: inline-block;
  flex-shrink: 0;
  background: currentColor;
}

.pulse-dot {
  animation: pulseDot 1.2s ease-in-out infinite;
}

@keyframes pulseDot {
  0%, 100% {
    opacity: 1;
    transform: scale(1);
  }
  50% {
    opacity: 0.35;
    transform: scale(0.75);
  }
}

.activity-pill {
  display: inline-flex;
  align-items: center;
  gap: 4px;
  font-size: 10px;
  font-weight: 600;
  padding: 1px 6px;
  border-radius: 4px;
  border: none;
}

.activity-speaking {
  background: var(--ok-soft);
  color: var(--ok-text);
}

.activity-speaking .pulse-dot {
  background: var(--ok-text);
}

.activity-checking {
  background: var(--warn-soft);
  color: var(--warn-text);
}

.activity-checking .pulse-dot {
  background: var(--warn-text);
}

.activity-working {
  background: var(--accent-soft);
  color: var(--accent-text);
}

.activity-reflecting {
  background: var(--surface-3);
  color: var(--text-sub);
}

.activity-tool {
  background: var(--accent-soft);
  color: var(--accent-text);
}

.activity-tool .pulse-dot {
  background: var(--accent-text);
}

.activity-subprocess {
  background: var(--warn-soft);
  color: var(--warn-text);
}

.activity-subprocess .pulse-dot {
  background: var(--warn-text);
}

/* Center Pane: Achromatic Single / Group Chat ([D-3303], [D-3305], [D-3306]) */
#pane-center-chat[data-chat-mode="single"],
#pane-center-chat[data-chat-mode="group"] {
  background: var(--surface);
  box-shadow: none;
}

.chat-mode-tabs {
  display: flex;
  align-items: center;
  gap: 4px;
  flex-wrap: nowrap;
}

.mode-tab {
  height: 28px;
  min-height: 28px;
  background: transparent;
  border: 1px solid transparent;
  color: var(--muted);
  padding: 0 10px;
  font-size: 12px;
  border-radius: 6px;
}

.mode-tab:not(.active):hover:not(:disabled) {
  background: var(--surface-hover);
  border-color: var(--control-border);
  color: var(--text);
}

.mode-tab.active,
.mode-tab.active:hover:not(:disabled) {
  background: var(--surface-3);
  border-color: var(--focus-ring);
  color: var(--text);
  font-weight: 600;
}

/* 40px 1-Row Fixed Single Chat Subbar (top: 84px, bottom: 124px) ([D-3305].4, [D-3306].3) */
#single-chat-header.chat-subbar {
  height: 40px;
  min-height: 40px;
  max-height: 40px;
  padding: 0 12px;
  border-bottom: 1px solid var(--border);
  background: var(--surface);
  display: flex;
  align-items: center;
  gap: 8px;
  flex-wrap: nowrap;
  flex-shrink: 0;
  overflow: hidden;
}

.single-target-info {
  display: flex;
  flex-direction: row;
  align-items: center;
  gap: 8px;
  flex: 1;
  min-width: 0;
  overflow: hidden;
}

#single-chat-target-name {
  flex-shrink: 0;
  white-space: nowrap;
  font-size: 12.5px;
  color: var(--text);
}

#single-chat-target-meta {
  flex: 1;
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  cursor: pointer;
  color: var(--muted);
  font-size: 11.5px;
}

#single-chat-target-meta:hover {
  color: var(--text);
  text-decoration: underline;
}

.bootstrap-banner {
  display: none;
  padding: 8px 12px;
  border-bottom: 1px solid var(--border);
  background: var(--warn-soft);
  color: var(--warn-text);
  font-size: 12px;
  line-height: 1.45;
  flex-shrink: 0;
}

.bootstrap-banner.visible {
  display: block;
}

.mode-a-notice {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding: 8px 12px;
  border-bottom: 1px solid var(--border);
  background: var(--surface-2);
  color: var(--text-sub);
  font-size: 12px;
  flex-shrink: 0;
}

.stream-list {
  flex: 1;
  overflow-y: auto;
  display: flex;
  flex-direction: column;
  gap: 0;
  min-height: 80px;
}

#chat-stream {
  padding: 0;
}

#chat-stream > .muted-text {
  padding: 12px;
}

.compact-list {
  max-height: 240px;
  min-height: 48px;
}

.msg-item {
  background: transparent;
  border: none;
  border-bottom: 1px solid var(--border);
  border-radius: 0;
  padding: 8px 12px;
  display: flex;
  flex-direction: column;
  gap: 4px;
  transition: background 0.12s ease;
}

.msg-item:hover {
  background: var(--surface-hover);
}

.msg-item.user {
  box-shadow: inset 2px 0 0 var(--accent);
}

.msg-item.bot {
  box-shadow: none;
}

.msg-item.system {
  font-size: 12px;
  color: var(--text-sub);
}

.msg-item.event {
  font-size: 11.5px;
}

.msg-head {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 6px;
  font-size: 11px;
  color: var(--muted);
}

.msg-head strong {
  color: var(--text);
}

.msg-body {
  white-space: pre-wrap;
  word-break: break-word;
  font-size: 12.5px;
  line-height: 1.5;
  color: var(--text);
}

/* Inline Task Notification Card in Chat */
.chat-task-notify-card {
  background: var(--surface-2);
  border: none;
  border-bottom: 1px solid var(--border);
  border-left: 3px solid var(--accent);
  border-radius: 0;
  padding: 10px 12px;
  display: flex;
  flex-direction: column;
  gap: 6px;
}

.chat-task-notify-card.state-done {
  border-left-color: var(--ok);
}

.chat-task-notify-card.state-review {
  border-left-color: var(--accent);
}

.chat-task-notify-card.state-blocked {
  border-left-color: var(--warn);
}

.chat-task-notify-card.state-failed {
  border-left-color: var(--danger);
}

.notify-header {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 6px;
  flex-wrap: wrap;
}

.notify-inline-form {
  display: flex;
  flex-direction: column;
  gap: 6px;
  padding-top: 6px;
  border-top: 1px solid var(--border);
}

.notify-review-quote {
  margin: 4px 0;
  padding: 6px 10px;
  border-left: 2px solid var(--border-strong);
  background: var(--surface-3);
  color: var(--text-sub);
  font-size: 12px;
  white-space: pre-wrap;
  word-break: break-word;
}

.group-controls-bar {
  display: flex;
  align-items: center;
  gap: 8px;
  flex-wrap: nowrap;
  height: 36px;
  min-height: 36px;
  padding: 0 12px;
  border-top: 1px solid var(--border);
  background: var(--surface-2);
  flex-shrink: 0;
  overflow-x: auto;
  scrollbar-width: none;
}

.group-controls-bar select,
.group-controls-bar input {
  height: 28px;
}

/* Permanent 28px Chat Status Footer ([D-3306].4) */
#chat-activity-bar.chat-activity-bar {
  height: 28px;
  min-height: 28px;
  max-height: 28px;
  padding: 0 12px;
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  border-top: 1px solid var(--border);
  background: var(--surface);
  color: var(--muted);
  font-size: 11.5px;
  flex-shrink: 0;
  overflow: hidden;
}

#chat-activity-status {
  flex: 1;
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.chat-model-shortcut {
  height: 22px;
  min-height: 22px;
  padding: 0 6px;
  font-size: 11px;
  flex-shrink: 0;
}

.chat-form {
  border-top: 1px solid var(--border);
  padding: 8px 12px;
  display: flex;
  flex-direction: column;
  gap: 8px;
  background: var(--surface);
  flex-shrink: 0;
}

.chat-controls {
  display: flex;
  gap: 6px;
  align-items: center;
  flex-wrap: wrap;
}

.chat-attachment-bar {
  display: flex;
  flex-direction: column;
  gap: 4px;
}

.chat-attachment-row {
  display: flex;
  align-items: center;
  gap: 8px;
  flex-wrap: wrap;
}

.chat-attachment-preview {
  display: flex;
  gap: 6px;
  flex-wrap: wrap;
}

.chat-attachment-item {
  display: flex;
  align-items: center;
  gap: 4px;
  border: 1px solid var(--border);
  border-radius: 6px;
  padding: 2px 6px;
  background: var(--surface-2);
}

.chat-attachment-thumb {
  width: 48px;
  height: 48px;
  object-fit: cover;
  border-radius: 4px;
}

.chat-attachment-remove {
  height: 22px;
  min-height: 22px;
  padding: 0 6px;
  background: transparent;
  border: 1px solid var(--border);
  border-radius: 4px;
  cursor: pointer;
}

.chat-form.is-dragover {
  outline: 1px dashed var(--accent);
}

.chat-attachment-chips {
  display: flex;
  gap: 4px;
  flex-wrap: wrap;
  margin-top: 2px;
}

.chat-attachment-chip {
  font-size: 11px;
  color: var(--muted);
  background: var(--surface-2);
  border-radius: 4px;
  padding: 1px 6px;
}

/* Right Pane: 4 Practical Tabs ([D-3305].4, [D-3307].1) */
.right-tabs {
  display: flex;
  align-items: center;
  gap: 4px;
  flex-wrap: nowrap;
  width: 100%;
  overflow: hidden;
}

.rtab {
  position: relative;
  height: 28px;
  min-height: 28px;
  background: transparent;
  border: 1px solid transparent;
  color: var(--muted);
  padding: 0 10px;
  font-size: 12px;
  border-radius: 6px;
  display: inline-flex;
  align-items: center;
  gap: 6px;
  flex-shrink: 0;
}

.rtab:not(.active):hover:not(:disabled) {
  background: var(--surface-hover);
  border-color: var(--control-border);
  color: var(--text);
}

.rtab.active,
.rtab.active:hover:not(:disabled) {
  background: var(--surface-3);
  border-color: var(--focus-ring);
  color: var(--text);
  font-weight: 600;
}

.tab-unread-dot {
  display: none;
  width: 6px;
  height: 6px;
  border-radius: 50%;
  background: var(--accent-text);
}

.tab-unread-dot.visible {
  display: inline-block;
}

.rtab-panel {
  position: relative;
  display: flex;
  flex-direction: column;
  gap: 0;
  flex: 1;
  min-height: 0;
  overflow: hidden;
}

#rtab-panel-growth,
#rtab-panel-logs {
  overflow-y: auto;
}

/* Kanban: 40px Fixed 1-Row Toolbar & 6-Column Borderless Lanes ([D-3305], [D-3306]) */
.kanban-toolbar {
  height: 40px;
  min-height: 40px;
  max-height: 40px;
  padding: 0 12px;
  border-bottom: 1px solid var(--border);
  background: var(--surface);
  display: flex;
  align-items: center;
  gap: 6px;
  flex-wrap: nowrap;
  flex-shrink: 0;
  overflow-x: auto;
  overflow-y: hidden;
  scrollbar-width: none;
}

.kanban-toolbar::-webkit-scrollbar {
  display: none;
}

.kanban-toolbar select {
  height: 28px;
  max-width: 120px;
  text-overflow: ellipsis;
}

#board-exception-filter {
  max-width: 100px;
}

/* Non-Shifting Kanban Error Overlay ([D-3306].5) */
#kanban-error-banner.kanban-error-banner {
  position: absolute;
  top: 48px;
  left: 12px;
  right: 12px;
  z-index: 30;
  margin: 0;
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  background: var(--surface-2);
  border: 1px solid var(--danger);
  color: var(--danger-text);
  box-shadow: var(--shadow-sm);
}

#kanban-lanes.kanban-lanes {
  display: flex;
  flex-direction: row;
  flex-wrap: nowrap;
  overflow-x: auto;
  gap: 8px;
  padding: 12px;
  flex: 1;
  min-height: 0;
  align-items: stretch;
}

.lane {
  flex: 0 0 228px;
  display: flex;
  flex-direction: column;
  background: var(--surface-2);
  border: none;
  box-shadow: none;
  border-radius: 8px;
  min-height: 0;
  overflow: hidden;
}

.lane.lane-blocked {
  border: none;
  box-shadow: none;
}

.lane-header {
  height: 36px;
  min-height: 36px;
  padding: 0 10px;
  border-bottom: 1px solid var(--border);
  display: flex;
  align-items: center;
  justify-content: space-between;
  font-weight: 600;
  font-size: 12px;
  color: var(--text-sub);
  flex-shrink: 0;
}

.lane.lane-blocked .lane-header {
  background: var(--warn-soft);
  color: var(--warn-text);
  border-bottom-color: var(--warn-border-subtle);
}

.lane-header-actions {
  display: inline-flex;
  align-items: center;
  gap: 6px;
}

.lane-clear-btn {
  height: 22px;
  min-height: 22px;
  padding: 0 6px;
  font-size: 10.5px;
}

.lane-count {
  font-size: 11px;
  padding: 1px 6px;
  border-radius: 999px;
  border: none;
  background: var(--surface-3);
  color: var(--muted);
}

.lane-body {
  flex: 1;
  overflow-y: auto;
  padding: 8px;
  display: flex;
  flex-direction: column;
  gap: 8px;
  min-height: 0;
}

.kanban-card {
  background: var(--surface);
  border: 1px solid var(--border);
  border-radius: 6px;
  padding: 8px 10px;
  display: flex;
  flex-direction: column;
  gap: 6px;
  cursor: pointer;
  transition: background 0.12s ease, border-color 0.12s ease;
}

.kanban-card:hover {
  background: var(--surface-hover);
  border-color: var(--border-strong);
}

.kanban-card.drag-over {
  border-color: var(--accent);
  border-style: dashed;
}

.kanban-card.bulk-selected {
  border-color: var(--accent);
  background: var(--accent-soft);
}

.card-bulk-row {
  display: flex;
  align-items: center;
  gap: 6px;
  font-size: 11px;
  color: var(--muted);
}

.card-quick-delete {
  height: 24px;
  min-height: 24px;
  padding: 0 6px;
  font-size: 11px;
}

.delete-target-list {
  margin: 8px 0;
  padding: 4px 0;
  list-style: none;
  max-height: 160px;
  overflow-y: auto;
  background: var(--surface-2);
  border: 1px solid var(--border);
  border-radius: 6px;
  font-size: 11.5px;
  color: var(--text);
}

.delete-target-list li {
  padding: 4px 10px;
  border-bottom: 1px solid var(--border);
  word-break: break-word;
}

.delete-target-list li:last-child {
  border-bottom: none;
}

.delete-target-list li:hover {
  background: var(--surface-hover);
}

.force-highlight {
  padding: 6px 8px;
  border-radius: 6px;
  border: 1px solid var(--warn-border);
  background: var(--warn-soft);
}

.card-title {
  font-weight: 600;
  font-size: 12.5px;
  color: var(--text);
  word-break: break-word;
}

.card-sub {
  font-size: 11.5px;
  color: var(--muted);
  word-break: break-word;
}

.badge-row {
  display: flex;
  flex-wrap: wrap;
  gap: 4px;
  align-items: center;
}

/* Borderless Semantic & Neutral Badges ([D-3303], [D-3305].2) */
.badge {
  font-size: 10.5px;
  font-weight: 600;
  padding: 1px 6px;
  border-radius: 4px;
  border: none;
  background: var(--surface-3);
  color: var(--muted);
  display: inline-flex;
  align-items: center;
  gap: 4px;
}

.badge.subtle,
.badge.purple,
.badge.integ-empty,
.badge.ws-archived {
  background: var(--surface-3);
  color: var(--text-sub);
}

.badge.needs-input,
.badge.blocked,
.badge.step-limit,
.badge.dep-wait {
  background: var(--warn-soft);
  color: var(--warn-text);
}

.badge.conflict,
.badge.failed,
.badge.integ-conflict,
.badge.integ-failed {
  background: var(--danger-soft);
  color: var(--danger-text);
}

.badge.ok,
.badge.integ-ok,
.badge.integ-squashed {
  background: var(--ok-soft);
  color: var(--ok-text);
}

.badge.accent,
.badge.integ-running {
  background: var(--accent-soft);
  color: var(--accent-text);
}

.card-actions {
  display: flex;
  flex-wrap: wrap;
  gap: 6px;
  align-items: center;
}

.card-reorder-row {
  display: flex;
  gap: 4px;
  align-items: center;
  padding-top: 6px;
  border-top: 1px solid var(--border);
}

.card-reorder-row button {
  height: 24px;
  min-height: 24px;
  padding: 0 6px;
  font-size: 11px;
}

.card-live-tool {
  display: flex;
  align-items: center;
  gap: 6px;
  font-size: 11px;
  color: var(--accent-text);
  background: var(--accent-soft);
  border-radius: 4px;
  padding: 3px 6px;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.card-review-summary {
  color: var(--text-sub);
}

.card-model-footer {
  font-size: 10.5px;
  color: var(--muted);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

/* Shared Notes, Growth, Logs & Constrained Max-Width ([D-3305].3) */
.shared-board-wrap {
  display: flex;
  flex-direction: column;
  gap: 8px;
  padding: 12px;
  flex: 1;
  min-height: 0;
  overflow: hidden;
}

.growth-wrap,
.logs-wrap {
  display: flex;
  flex-direction: column;
  gap: 0;
  padding: 8px 16px 16px 16px;
  max-width: 960px;
  width: 100%;
}

.logs-wrap {
  flex: 1;
  min-height: 0;
}

.profiles-wrap {
  display: flex;
  flex-direction: column;
  gap: 12px;
}

.sb-toolbar {
  display: flex;
  align-items: center;
  gap: 8px;
  flex-wrap: wrap;
  flex-shrink: 0;
}

.sb-toolbar select {
  height: 28px;
}

.sb-title-input {
  flex: 1;
  min-width: 140px;
  height: 28px !important;
}

.subtab-row {
  display: flex;
  gap: 4px;
  flex-wrap: wrap;
}

.subtab-row button.active {
  background: var(--accent-soft);
  border-color: var(--accent);
  color: var(--accent-text);
}

/* Bottom-Right Non-Obstructing Shared Board External Update Overlay ([D-3306].5) */
#shared-board-external-banner.external-update-banner {
  position: absolute;
  right: 16px;
  bottom: 16px;
  top: auto;
  z-index: 30;
  max-width: min(460px, calc(100% - 32px));
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding: 8px 12px;
  border-radius: 6px;
  border: 1px solid var(--warn-border-strong);
  background: var(--surface-2);
  color: var(--warn-text);
  font-size: 12px;
  box-shadow: var(--shadow-sm);
}

.sb-workspace {
  flex: 1;
  min-height: 0;
  display: grid;
  gap: 8px;
}

.sb-workspace.mode-split {
  grid-template-columns: 1fr 1fr;
}

.sb-workspace.mode-edit {
  grid-template-columns: 1fr;
}

.sb-workspace.mode-edit .sb-preview {
  display: none;
}

.sb-workspace.mode-preview {
  grid-template-columns: 1fr;
}

.sb-workspace.mode-preview .sb-editor {
  display: none;
}

.sb-editor {
  width: 100%;
  height: 100%;
  min-height: 220px;
  font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace;
  font-size: 12px;
  line-height: 1.5;
  resize: none;
}

.sb-preview {
  overflow-y: auto;
  padding: 12px;
  border: 1px solid var(--border);
  border-radius: 6px;
  background: var(--bg);
  min-height: 220px;
}

/* Safe Markdown Rendered Styles */
.md-body {
  font-size: 12.5px;
  line-height: 1.6;
  color: var(--text);
  word-break: break-word;
}

.md-body h1,
.md-body h2,
.md-body h3,
.md-body h4,
.md-body h5,
.md-body h6 {
  margin: 12px 0 6px 0;
  color: var(--text);
  border-bottom: 1px solid var(--border);
  padding-bottom: 4px;
}

.md-body h1 {
  font-size: 16px;
}

.md-body h2 {
  font-size: 14.5px;
}

.md-body h3 {
  font-size: 13.5px;
  border-bottom: none;
}

.md-body p {
  margin: 0 0 8px 0;
}

.md-body ul,
.md-body ol {
  margin: 0 0 8px 0;
  padding-left: 20px;
}

.md-body li {
  margin: 2px 0;
}

.md-body hr {
  border: none;
  border-top: 1px solid var(--border);
  margin: 12px 0;
}

.md-body code {
  font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace;
  font-size: 11.5px;
  background: var(--surface-3);
  padding: 1px 4px;
  border-radius: 4px;
}

.md-code {
  background: var(--bg);
  border: 1px solid var(--border);
  border-radius: 6px;
  padding: 8px 12px;
  overflow-x: auto;
  margin: 8px 0;
}

.md-code code {
  background: transparent;
  padding: 0;
  font-size: 11.5px;
}

.md-code-lang {
  display: inline-block;
  font-size: 10px;
  color: var(--muted);
  margin-bottom: 4px;
}

.md-quote {
  margin: 8px 0;
  padding: 6px 12px;
  border-left: 2px solid var(--border-strong);
  background: var(--surface-2);
  color: var(--text-sub);
}

.md-table {
  width: 100%;
  border-collapse: collapse;
  margin: 8px 0;
  font-size: 12px;
}

.md-table th,
.md-table td {
  border-bottom: 1px solid var(--border);
  padding: 6px 8px;
  text-align: left;
}

.md-table th {
  background: var(--surface-2);
  color: var(--text-sub);
  font-weight: 600;
}

.md-table tbody tr:hover {
  background: var(--surface-hover);
}

.md-body a {
  color: var(--accent-text);
  text-decoration: underline;
}

.md-check {
  margin-right: 6px;
}

/* Flat Sections & Tables ([D-3304].2, [D-3305].2) */
.section-box {
  background: transparent;
  border: none;
  border-bottom: 1px solid var(--border);
  border-radius: 0;
  padding: 12px 0;
  display: flex;
  flex-direction: column;
  gap: 8px;
}

.section-box:last-child {
  border-bottom: none;
}

.flex-grow-box {
  flex: 1;
  min-height: 200px;
}

.section-title {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  flex-wrap: wrap;
  font-weight: 600;
  font-size: 13px;
  color: var(--text);
}

.section-subtitle {
  font-size: 11.5px;
  font-weight: 600;
  color: var(--muted);
  margin-top: 4px;
}

.growth-table-wrap {
  overflow-x: auto;
}

.growth-table {
  width: 100%;
  border-collapse: collapse;
  font-size: 12px;
}

.growth-table th,
.growth-table td {
  border-bottom: 1px solid var(--border);
  padding: 6px 8px;
  text-align: left;
}

.growth-table th {
  color: var(--muted);
  font-weight: 600;
  font-size: 11px;
  background: var(--surface-2);
}

.growth-table tbody tr:hover {
  background: var(--surface-hover);
}

/* Profile Form Elements */
.profile-form {
  display: flex;
  flex-direction: column;
  gap: 12px;
}

.icon-picker-row {
  display: flex;
  align-items: center;
  gap: 8px;
  flex-wrap: wrap;
}

.icon-preset-grid {
  display: flex;
  gap: 4px;
  flex-wrap: wrap;
}

.icon-preset-btn {
  height: 28px;
  min-height: 28px;
  padding: 0 8px;
  font-size: 11px;
  background: var(--surface-2);
  border: 1px solid var(--border);
}

.icon-preset-btn.active {
  border-color: var(--accent);
  background: var(--accent-soft);
  color: var(--accent-text);
}

.file-upload-btn {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  height: 28px;
  padding: 0 10px;
  border-radius: 6px;
  border: 1px solid var(--border);
  background: var(--surface-2);
  color: var(--text-sub);
  cursor: pointer;
  font-size: 11.5px;
  font-weight: 500;
}

.file-upload-btn:hover {
  background: var(--surface-3);
  border-color: var(--control-border-hover);
  color: var(--text);
}

.pf-md-section {
  display: flex;
  flex-direction: column;
  gap: 8px;
}

.pf-md-preview {
  min-height: 160px;
  max-height: 300px;
  overflow-y: auto;
  padding: 10px 12px;
  border: 1px solid var(--border);
  border-radius: 6px;
  background: var(--bg);
}

/* Forms & 2-Tier Width Dialogs ([D-3305].3, [D-3307].2) */
.form-grid {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 12px;
}

.form-row {
  display: flex;
  flex-direction: column;
  gap: 4px;
}

.form-row.full {
  grid-column: 1 / -1;
}

.form-row label {
  font-size: 11.5px;
  color: var(--muted);
}

.checkbox-label {
  display: inline-flex;
  align-items: center;
  gap: 8px;
  font-size: 12px;
  color: var(--text) !important;
  cursor: pointer;
}

.input-with-btn {
  display: flex;
  gap: 8px;
  align-items: center;
}

.input-with-btn input,
.input-with-btn select {
  flex: 1;
  min-width: 0;
}

.pill-row {
  display: flex;
  flex-wrap: wrap;
  gap: 6px;
}

dialog.wb-dialog {
  background: var(--surface);
  color: var(--text);
  border: 1px solid var(--border-strong);
  border-radius: 8px;
  padding: 16px;
  width: min(520px, 92vw);
  max-width: 92vw;
  max-height: 90vh;
  overflow-y: auto;
  box-shadow: var(--shadow-lg);
}

dialog.wb-dialog.wide-dialog {
  width: min(840px, 94vw);
  max-width: 94vw;
}

dialog.wb-dialog::backdrop {
  background: var(--backdrop);
}

dialog.wb-dialog h3 {
  margin: 0 0 12px 0;
  font-size: 15px;
  font-weight: 600;
}

/* Integrated Settings Dialog (Left Sidebar Nav + 4 Panels) ([D-3307].2) */
dialog.wb-dialog.settings-dialog {
  padding: 0;
  overflow: hidden;
}

dialog.wb-dialog.settings-dialog[open] {
  display: flex;
  flex-direction: column;
  height: min(680px, 88vh);
}

.settings-header {
  height: 44px;
  min-height: 44px;
  padding: 0 16px;
  border-bottom: 1px solid var(--border);
  display: flex;
  align-items: center;
  gap: 8px;
  flex-shrink: 0;
}

.settings-header h3 {
  margin: 0;
  font-size: 14px;
}

.settings-body {
  flex: 1;
  min-height: 0;
  display: grid;
  grid-template-columns: 180px minmax(0, 1fr);
  overflow: hidden;
}

.settings-nav {
  border-right: 1px solid var(--border);
  background: var(--bg);
  padding: 8px;
  display: flex;
  flex-direction: column;
  gap: 4px;
  overflow-y: auto;
}

.settings-nav-btn {
  width: 100%;
  height: 32px;
  padding: 0 10px;
  border: none;
  border-radius: 6px;
  background: transparent;
  color: var(--muted);
  justify-content: flex-start;
  text-align: left;
  font-size: 12.5px;
  font-weight: 500;
}

.settings-nav-btn:hover:not(:disabled) {
  background: var(--surface-hover);
  border-color: transparent;
  color: var(--text);
}

.settings-nav-btn.active {
  background: var(--surface-3);
  color: var(--text);
  font-weight: 600;
  box-shadow: inset 2px 0 0 var(--focus-ring);
}

.settings-panels {
  flex: 1;
  min-height: 0;
  overflow-y: auto;
  padding: 16px 20px;
}

.settings-panel-inner {
  max-width: 960px;
  width: 100%;
  display: flex;
  flex-direction: column;
  gap: 12px;
}

.settings-section-heading {
  margin: 0;
  font-size: 13.5px;
  font-weight: 600;
  color: var(--text);
}

.dialog-footer {
  margin-top: 12px;
  padding-top: 12px;
  border-top: 1px solid var(--border);
}

.dialog-error {
  margin-top: 8px;
  padding: 8px 10px;
  border-radius: 6px;
  border: 1px solid var(--danger);
  background: var(--danger-soft);
  color: var(--danger-text);
  font-size: 12px;
}

.dir-browser {
  max-height: 200px;
  overflow-y: auto;
  border: 1px solid var(--border);
  border-radius: 6px;
  background: var(--bg);
  display: flex;
  flex-direction: column;
}

.dir-entry {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding: 6px 10px;
  border-bottom: 1px solid var(--border);
  cursor: pointer;
  font-size: 12px;
}

.dir-entry:last-child {
  border-bottom: none;
}

.dir-entry:hover {
  background: var(--surface-hover);
}

.governance-section {
  margin-top: 12px;
  padding-top: 12px;
  border-top: 1px solid var(--border);
  display: flex;
  flex-direction: column;
  gap: 8px;
}

.detail-grid {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 4px 12px;
  font-size: 11.5px;
  background: var(--surface-2);
  padding: 8px 10px;
  border-radius: 6px;
}

.budget-meter {
  display: flex;
  flex-direction: column;
  gap: 4px;
  font-size: 11.5px;
}

.needs-input-box {
  padding: 10px 12px;
  border-radius: 6px;
  border-left: 3px solid var(--warn);
  background: var(--surface-2);
  display: flex;
  flex-direction: column;
  gap: 8px;
}

.code-viewer {
  background: var(--bg);
  border: 1px solid var(--border);
  border-radius: 6px;
  padding: 10px 12px;
  font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace;
  font-size: 11.5px;
  white-space: pre-wrap;
  word-break: break-word;
  overflow-y: auto;
  margin: 0;
}

.diff-viewer-pre {
  min-height: 200px;
  max-height: 60vh;
}

/* Decomposition Preview Dialog */
.dec-summary {
  padding: 8px 10px;
  border-radius: 6px;
  background: var(--surface-2);
  font-size: 12px;
  margin-bottom: 10px;
  white-space: pre-wrap;
}

.dec-items-list {
  display: flex;
  flex-direction: column;
  gap: 8px;
  max-height: 48vh;
  overflow-y: auto;
  margin-bottom: 10px;
}

.dec-item-card {
  background: var(--surface-2);
  border: 1px solid var(--border);
  border-radius: 6px;
  padding: 8px 10px;
  display: flex;
  flex-direction: column;
  gap: 6px;
  transition: background 0.12s ease, border-color 0.12s ease;
}

.dec-item-card:hover {
  background: var(--surface-hover);
  border-color: var(--border-strong);
}

/* 3-Choice Approval Policy Switch & Model Resolution Badges ([D-4205]) */
.approval-policy-group {
  display: inline-flex;
  align-items: stretch;
  border: 1px solid var(--border);
  border-radius: 6px;
  overflow: hidden;
  background: var(--surface-2);
  width: fit-content;
}

.approval-policy-btn {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  height: 32px;
  min-width: 76px;
  padding: 0 14px;
  border: 0;
  border-right: 1px solid var(--border);
  border-radius: 0;
  background: transparent;
  color: var(--text-sub);
  font-size: 12px;
  font-weight: 500;
  cursor: pointer;
  transition: background 0.12s ease, color 0.12s ease;
}

.approval-policy-btn:last-child {
  border-right: 0;
}

.approval-policy-btn:hover:not(:disabled) {
  background: var(--surface-hover);
  color: var(--text);
}

.approval-policy-btn.is-selected {
  background: var(--surface-3);
  color: var(--text);
  font-weight: 600;
  box-shadow: inset 0 -2px 0 var(--focus-ring);
}

.approval-policy-btn[data-policy="allow_once"].is-selected {
  background: var(--warn-soft);
  color: var(--warn-text);
  box-shadow: inset 0 -2px 0 var(--warn-border-strong);
}

.approval-policy-btn:disabled {
  opacity: 0.45;
  cursor: not-allowed;
}

.approval-mode-hint {
  margin-top: 4px;
  font-size: 11px;
  line-height: 1.4;
}

.auto-approve-btn {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  height: 32px;
  padding: 0 12px;
  font-size: 12px;
  border-radius: 6px;
  border: 1px solid var(--control-border);
  background: var(--surface-2);
  color: var(--text-sub);
}

.auto-approve-btn.is-on {
  background: var(--warn-soft);
  border-color: var(--warn-border-strong);
  color: var(--warn-text);
}

.model-reason-badge {
  font-size: 11px;
  max-width: 180px;
  flex-shrink: 0;
}

.model-reason-badge.is-warn {
  background: var(--danger-soft);
  color: var(--danger-text);
}

.effective-models-preview {
  background: var(--surface-2);
  border-radius: 6px;
  padding: 8px 10px;
  display: flex;
  flex-direction: column;
  gap: 4px;
  font-size: 11.5px;
}

.preview-model-row {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 6px;
}

.discussion-section {
  display: flex;
  flex-direction: column;
  gap: 6px;
  margin-top: 4px;
}

.discussion-list {
  display: flex;
  flex-direction: column;
  max-height: 220px;
  overflow-y: auto;
  border: 1px solid var(--border);
  border-radius: 6px;
  background: var(--bg);
}

.discussion-entry {
  padding: 8px 10px;
  border: none;
  border-bottom: 1px solid var(--border);
  border-radius: 0;
  background: transparent;
  display: flex;
  flex-direction: column;
  gap: 4px;
}

.discussion-entry:last-child {
  border-bottom: none;
}

.discussion-entry:hover {
  background: var(--surface-hover);
}

.discussion-entry-head {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 6px;
  font-size: 11px;
}

.discussion-entry-body {
  font-size: 12px;
  white-space: pre-wrap;
  word-break: break-word;
  color: var(--text);
}

.dep-checkbox-list {
  display: flex;
  flex-direction: column;
  gap: 2px;
  max-height: 120px;
  overflow-y: auto;
  padding: 4px;
  border: 1px solid var(--border);
  border-radius: 6px;
  background: var(--bg);
}

.dep-checkbox-item {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  padding: 4px 6px;
  border-radius: 4px;
  font-size: 11.5px;
  color: var(--text);
  cursor: pointer;
}

.dep-checkbox-item:hover {
  background: var(--surface-hover);
}

/* Appearance theme selector inside #spanel-runtime (REQ-02 / D-002) */
.settings-subsection {
  margin-top: 8px;
  padding-top: 12px;
  border-top: 1px solid var(--border);
  display: flex;
  flex-direction: column;
  gap: 8px;
}

.theme-fieldset {
  margin: 0;
  padding: 10px 12px;
  border: 1px solid var(--border);
  border-radius: 6px;
  background: var(--surface-2);
}

.theme-fieldset legend {
  padding: 0 4px;
}

.theme-radio-group {
  display: flex;
  flex-wrap: wrap;
  gap: 8px;
}

.theme-radio-option {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  min-height: 32px;
  padding: 4px 12px;
  border: 1px solid var(--control-border);
  border-radius: 6px;
  background: var(--surface);
  color: var(--text);
  font-size: 12px;
  cursor: pointer;
  transition: background 0.12s ease, border-color 0.12s ease;
}

.theme-radio-option:hover {
  background: var(--surface-hover);
}

.theme-radio-option:has(input[type="radio"]:checked) {
  background: var(--surface-3);
  border-color: var(--focus-ring);
  color: var(--text);
  font-weight: 600;
}

.theme-radio-option input[type="radio"]:checked {
  accent-color: var(--focus-ring);
}

.theme-radio-option:has(input[type="radio"]:focus-visible) {
  outline: 2px solid var(--focus-ring);
  outline-offset: 2px;
}

.theme-radio-option input[type="radio"] {
  margin: 0;
}
  </style>
</head>
<body>
  <header class="topbar">
    <span class="brand">
      <svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" stroke-width="2" aria-hidden="true">
        <rect x="3" y="4" width="5" height="16" rx="1"></rect>
        <rect x="10" y="4" width="5" height="16" rx="1"></rect>
        <rect x="17" y="4" width="4" height="7" rx="1"></rect>
        <rect x="17" y="13" width="4" height="7" rx="1"></rect>
      </svg>
      <span>束石 (Tsuka-Ishi)</span>
    </span>
    <span id="mode-badge" class="mode-badge">Mode A</span>

    <div class="cwd-bar">
      <button id="btn-open-workspace-dialog" type="button" class="subtle small" title="ワークスペース切替 / Bot フォルダ接続">ワークスペース</button>
      <span id="cwd-display-pill" class="meta-pill cwd-pill" title="-">cwd: -</span>
      <button id="btn-copy-cwd" type="button" class="ghost small" title="カレントディレクトリパスをコピー">コピー</button>
      <span id="change-pill" class="meta-pill tabular-nums" title="jj Change ID">change: -</span>
      <span id="bothome-pill" class="meta-pill bothome-pill" title="Bot Home">Bot Home: 未接続</span>
    </div>

    <div class="spacer"></div>

    <div class="topbar-controls">
      <button id="btn-topbar-permissions" type="button" class="ghost small perm-indicator-btn hidden" title="保留中の承認リクエスト">
        <span>承認待ち</span>
        <span id="topbar-perm-count" class="perm-count-badge tabular-nums">0</span>
      </button>
      <button id="btn-runtime-limits" type="button" class="subtle small tabular-nums" title="実行・承認・ループ上限設定を開く">手動承認 · 上限 64 / 200</button>
      <div id="pane-tabs" class="pane-tabs" role="tablist" aria-label="表示レイアウト切替">
        <button type="button" data-pane="all" class="active">3ペイン</button>
        <button type="button" data-pane="left">Bot</button>
        <button type="button" data-pane="center">チャット</button>
        <button type="button" data-pane="right">ボード</button>
      </div>
      <button id="btn-open-settings" type="button" class="subtle small settings-open-btn" title="設定を開く">
        <svg viewBox="0 0 24 24" width="14" height="14" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
          <circle cx="12" cy="12" r="3"></circle>
          <path d="M19.4 15a1.65 1.65 0 0 0 .33 1.82l.06.06a2 2 0 0 1-2.83 2.83l-.06-.06a1.65 1.65 0 0 0-1.82-.33 1.65 1.65 0 0 0-1 1.51V21a2 2 0 0 1-4 0v-.09A1.65 1.65 0 0 0 9 19.4a1.65 1.65 0 0 0-1.82.33l-.06.06a2 2 0 0 1-2.83-2.83l.06-.06a1.65 1.65 0 0 0 .33-1.82 1.65 1.65 0 0 0-1.51-1H3a2 2 0 0 1 0-4h.09A1.65 1.65 0 0 0 4.6 9a1.65 1.65 0 0 0-.33-1.82l-.06-.06a2 2 0 0 1 2.83-2.83l.06.06a1.65 1.65 0 0 0 1.82.33H9a1.65 1.65 0 0 0 1-1.51V3a2 2 0 0 1 4 0v.09a1.65 1.65 0 0 0 1 1.51 1.65 1.65 0 0 0 1.82-.33l.06-.06a2 2 0 0 1 2.83 2.83l-.06.06a1.65 1.65 0 0 0-.33 1.82V9a1.65 1.65 0 0 0 1.51 1H21a2 2 0 0 1 0 4h-.09a1.65 1.65 0 0 0-1.51 1z"></path>
        </svg>
        <span>設定</span>
      </button>
    </div>
  </header>

  <div id="toast-bar" class="toast-bar" popover="manual" role="status" aria-live="polite"></div>

  <section id="permission-banner" class="perm-banner" aria-label="ツール実行承認リクエスト">
    <div class="perm-floating-head">
      <strong id="perm-floating-title">承認リクエスト</strong>
      <button id="btn-perm-collapse" type="button" class="ghost small">最小化</button>
    </div>
    <div id="global-permissions" class="perm-floating-body"></div>
  </section>

  <main id="workbench-layout" class="workbench">
    <!-- Left Pane: Bot / Profile List -->
    <aside id="pane-left-bots" class="pane pane-left" aria-label="プロファイル一覧">
      <div class="pane-header">
        <span class="pane-title">プロファイル</span>
        <button id="btn-left-new-persona" type="button" class="subtle small" title="新規プロファイルを追加">+ 追加</button>
      </div>
      <div class="pane-body left-body">
        <div id="bot-list" class="bot-list" role="listbox" aria-label="プロファイル一覧"></div>
        <div class="left-footer">
          <button id="btn-connect-bothome" type="button" class="subtle small full-width">Bot フォルダを選択／初期化</button>
        </div>
      </div>
    </aside>

    <!-- Center Pane: 1-on-1 / Group Chat -->
    <section id="pane-center-chat" class="pane pane-center" data-chat-mode="single" aria-label="チャット">
      <div class="pane-header chat-mode-header">
        <div class="chat-mode-tabs" role="tablist" aria-label="チャットモード">
          <button id="tab-chat-single" type="button" class="mode-tab active" role="tab" aria-selected="true">1対1</button>
          <button id="tab-chat-group" type="button" class="mode-tab" role="tab" aria-selected="false">グループ</button>
        </div>
        <span id="chat-stream-badge" class="meta-pill hidden">1対1</span>
        <div class="spacer"></div>
        <button id="btn-chat-new-session" type="button" class="subtle small" title="現在の会話履歴とセッション文脈をリセットして新しいセッションを開始">
          新しいセッション
        </button>
      </div>

      <div id="single-chat-header" class="chat-subbar single-subbar">
        <span id="single-chat-target-avatar" class="avatar-chip small"></span>
        <div class="single-target-info">
          <strong id="single-chat-target-name">Default Agent</strong>
          <span id="single-chat-target-meta" class="muted-text single-target-meta" role="button" tabindex="0" title="実行・モデル設定を開く">@mode_a</span>
        </div>
      </div>

      <div class="pane-body chat-body">
        <div id="bootstrap-banner" class="bootstrap-banner" role="alert">
          <strong>初期設定モード:</strong> SOUL.md が未作成です。この Bot の名前・性格・口調・役割をチャットで伝えると初期設定が完了します。
        </div>
        <div id="chat-mode-a-notice" class="mode-a-notice hidden">
          <span>Bot フォルダ（<code>--bot-home</code>）を接続するとマルチプロファイルのグループ議論機能が有効になります。</span>
          <button id="btn-chat-connect-bothome" type="button" class="subtle small">Bot フォルダを接続</button>
        </div>

        <div id="chat-stream" class="stream-list" aria-live="polite"></div>

        <div id="group-controls-bar" class="group-controls-bar hidden">
          <label class="ctrl-label" for="group-protocol">議論方式:
            <select id="group-protocol">
              <option value="brainstorm" selected>Brainstorm (自由議論)</option>
              <option value="delphi">Delphi (独立評価→統合)</option>
              <option value="debate">Debate (賛否議論→裁定)</option>
            </select>
          </label>
          <label class="ctrl-label" for="group-max-turns">最大発言数:
            <input id="group-max-turns" type="number" min="1" max="30" value="6" class="num-narrow" />
          </label>
          <span id="group-turn-counter" class="meta-pill tabular-nums">発言 0 / 6</span>
          <div class="spacer"></div>
          <button id="btn-group-stop" type="button" class="subtle small">議論を停止</button>
        </div>

        <div id="chat-activity-bar" class="chat-activity-bar" aria-live="polite">
          <span id="chat-activity-status" class="chat-activity-status">待機中</span>
          <button id="btn-chat-model-shortcut" type="button" class="ghost small chat-model-shortcut tabular-nums" title="実行・モデル設定を開く">モデル設定</button>
        </div>

        <form id="chat-form" class="chat-form">
          <div id="chat-attachment-bar" class="chat-attachment-bar">
            <input id="chat-attach-input" type="file" accept="image/png,image/jpeg,image/webp" multiple class="hidden" />
            <div class="chat-attachment-row">
              <button id="btn-chat-attach" type="button" class="subtle small">画像を添付</button>
              <span id="chat-attachment-hint" class="muted-text">最大 4 枚 / 1 枚 5 MB / 合計 12 MB（ファイル選択またはドラッグ＆ドロップ）</span>
            </div>
            <div id="chat-attachment-preview" class="chat-attachment-preview hidden"></div>
            <div id="chat-attachment-note" class="muted-text" aria-live="polite"></div>
          </div>
          <textarea id="chat-input" rows="3" placeholder="メッセージを入力... (Ctrl+Enter で送信)"></textarea>
          <div class="chat-controls">
            <button id="chat-send-btn" type="submit" class="primary">送信</button>
            <button id="chat-cancel-btn" type="button" class="subtle small">キャンセル</button>
            <div class="spacer"></div>
            <button id="btn-chat-decompose" type="button" class="subtle small" title="要件をサブタスクへ分解してプレビューを開く">タスクに分解</button>
          </div>
        </form>
      </div>
    </section>

    <!-- Right Pane: 4-Tab Practical Workspace -->
    <section id="pane-right-workspace" class="pane pane-right" aria-label="作業ボード">
      <div class="pane-header right-tab-header">
        <div class="right-tabs" role="tablist" aria-label="作業タブ">
          <button id="rtab-kanban" type="button" class="rtab active" data-rtab="kanban" role="tab" aria-selected="true">
            カンバン<span class="tab-unread-dot" data-dot="kanban"></span>
          </button>
          <button id="rtab-shared-board" type="button" class="rtab" data-rtab="shared-board" role="tab" aria-selected="false">
            共有メモ<span class="tab-unread-dot" data-dot="shared-board"></span>
          </button>
          <button id="rtab-growth" type="button" class="rtab" data-rtab="growth" role="tab" aria-selected="false">
            スキル・履歴<span class="tab-unread-dot" data-dot="growth"></span>
          </button>
          <button id="rtab-logs" type="button" class="rtab" data-rtab="logs" role="tab" aria-selected="false">
            ログ・プロセス<span class="tab-unread-dot" data-dot="logs"></span>
          </button>
        </div>
      </div>

      <div class="pane-body right-body">
        <!-- Tab 1: Kanban (Horizontal 6-Column Non-Wrapping Lanes) -->
        <div id="rtab-panel-kanban" class="rtab-panel active" role="tabpanel">
          <div class="kanban-toolbar">
            <button id="btn-new-card" type="button" class="primary small">+ タスク追加</button>
            <button id="btn-board-decompose" type="button" class="subtle small">タスクに分解</button>
            <button id="btn-kanban-bulk-mode" type="button" class="subtle small" aria-pressed="false">一括整理</button>
            <button id="btn-kanban-delete-selected" type="button" class="danger-ghost small hidden" disabled>選択削除 (0)</button>
            <label class="ctrl-label" for="board-workspace-filter">範囲:
              <select id="board-workspace-filter">
                <option value="current">現在のプロジェクト (cwd) のみ</option>
                <option value="all" selected>全プロジェクトのカード</option>
              </select>
            </label>
            <label class="ctrl-label" for="board-exception-filter">状態:
              <select id="board-exception-filter">
                <option value="all">すべて</option>
                <option value="blocked_group">Blocked 系統すべて</option>
                <option value="needs_input">needs_input</option>
                <option value="blocked">blocked</option>
                <option value="conflict">conflict</option>
                <option value="failed">failed</option>
                <option value="paused">paused</option>
              </select>
            </label>
          </div>
          <div id="kanban-error-banner" class="dialog-error kanban-error-banner hidden" role="alert">
            <span id="kanban-error-msg"></span>
            <button id="btn-kanban-error-close" type="button" class="ghost small" aria-label="閉じる">×</button>
          </div>
          <div id="kanban-lanes" class="kanban-lanes">
            <section class="lane" data-lane="backlog">
              <div class="lane-header"><span>Backlog</span><span id="count-backlog" class="lane-count tabular-nums">0</span></div>
              <div class="lane-body" id="lane-backlog"></div>
            </section>
            <section class="lane" data-lane="ready">
              <div class="lane-header"><span>Ready</span><span id="count-ready" class="lane-count tabular-nums">0</span></div>
              <div class="lane-body" id="lane-ready"></div>
            </section>
            <section class="lane" data-lane="in_progress">
              <div class="lane-header"><span>In Progress</span><span id="count-in_progress" class="lane-count tabular-nums">0</span></div>
              <div class="lane-body" id="lane-in_progress"></div>
            </section>
            <section class="lane lane-blocked" data-lane="blocked">
              <div class="lane-header"><span>Blocked</span><span id="count-blocked" class="lane-count tabular-nums">0</span></div>
              <div class="lane-body" id="lane-blocked"></div>
            </section>
            <section class="lane" data-lane="review">
              <div class="lane-header"><span>Review</span><span id="count-review" class="lane-count tabular-nums">0</span></div>
              <div class="lane-body" id="lane-review"></div>
            </section>
            <section class="lane" data-lane="done">
              <div class="lane-header">
                <span>Done</span>
                <div class="lane-header-actions">
                  <button id="btn-lane-clear-done" type="button" class="danger-ghost small lane-clear-btn" title="表示中の Done カードを一斉削除" disabled>一斉削除</button>
                  <span id="count-done" class="lane-count tabular-nums">0</span>
                </div>
              </div>
              <div class="lane-body" id="lane-done"></div>
            </section>
          </div>
        </div>

        <!-- Tab 2: Shared Notes & Safe Markdown Preview -->
        <div id="rtab-panel-shared-board" class="rtab-panel hidden" role="tabpanel">
          <div id="shared-board-mode-a-notice" class="mode-a-notice hidden">
            <span>Bot フォルダ（<code>--bot-home</code>）を接続すると共有メモの保存・共同編集機能が有効になります。</span>
            <button id="btn-sb-connect-bothome" type="button" class="subtle small">Bot フォルダを接続</button>
          </div>
          <div id="shared-board-content-wrap" class="shared-board-wrap">
            <div class="sb-toolbar">
              <label class="ctrl-label" for="shared-board-selector">ボード:
                <select id="shared-board-selector"></select>
              </label>
              <button id="btn-shared-board-new" type="button" class="subtle small">+ 新規ボード</button>
              <input id="shared-board-title" type="text" placeholder="ボードタイトル..." class="sb-title-input" />
              <span id="shared-board-meta" class="meta-pill tabular-nums">最終更新: -</span>
            </div>
            <div class="sb-toolbar">
              <div class="subtab-row" role="group" aria-label="表示モード">
                <button id="btn-sb-mode-edit" type="button" class="small">編集</button>
                <button id="btn-sb-mode-preview" type="button" class="small">Markdown プレビュー</button>
                <button id="btn-sb-mode-split" type="button" class="small active">左右分割</button>
              </div>
              <div class="spacer"></div>
              <button id="btn-sb-save" type="button" class="primary small">保存</button>
              <button id="btn-sb-clear" type="button" class="subtle small">本文をクリア</button>
              <button id="btn-sb-delete" type="button" class="danger-ghost small">ボード削除</button>
            </div>
            <div id="shared-board-external-banner" class="external-update-banner hidden">
              <span id="shared-board-external-msg">Bot がボードを更新しました。</span>
              <div class="card-actions">
                <button id="btn-sb-reload-latest" type="button" class="subtle small">最新を読み込む</button>
                <button id="btn-sb-external-dismiss" type="button" class="ghost small" aria-label="閉じる">×</button>
              </div>
            </div>
            <div id="shared-board-workspace" class="sb-workspace mode-split">
              <textarea id="shared-board-editor" class="sb-editor" placeholder="# 共有メモ / 仕様ドラフト&#10;人間と Bot が共同編集する Markdown テキスト..."></textarea>
              <div id="shared-board-preview" class="sb-preview md-body" aria-label="Markdown プレビュー"></div>
            </div>
          </div>
        </div>

        <!-- Tab 3: Skills & Learning History -->
        <div id="rtab-panel-growth" class="rtab-panel hidden" role="tabpanel">
          <div id="growth-mode-a-notice" class="mode-a-notice hidden">
            <span>Bot フォルダ（<code>--bot-home</code>）を接続するとスキル・学習履歴機能が有効になります。</span>
            <button id="btn-growth-connect-bothome" type="button" class="subtle small">Bot フォルダを接続</button>
          </div>
          <div id="growth-content-wrap" class="growth-wrap">
            <div class="section-box">
              <div class="section-title">
                <span>学習ジョブ</span>
                <div class="chat-controls">
                  <select id="growth-reflect-persona"></select>
                  <button id="btn-reflect-now" type="button" class="primary small">今すぐ学習を実行</button>
                  <button id="btn-growth-refresh" type="button" class="subtle small">状態更新</button>
                </div>
              </div>
              <div id="growth-buffers-table" class="growth-table-wrap"></div>
              <div class="section-subtitle">ジョブ履歴</div>
              <div id="growth-jobs-list" class="stream-list compact-list"></div>
            </div>

            <div class="section-box">
              <div class="section-title"><span>スキル一覧</span></div>
              <div id="persona-skills-list" class="stream-list compact-list"></div>
            </div>

            <div class="section-box">
              <div class="section-title"><span>変更履歴</span></div>
              <div id="growth-timeline-list" class="stream-list compact-list"></div>
            </div>
          </div>
        </div>

        <!-- Tab 4: Logs & Processes -->
        <div id="rtab-panel-logs" class="rtab-panel hidden" role="tabpanel">
          <div class="logs-wrap">
            <div class="section-box">
              <div class="section-title"><span>実行中プロセス</span></div>
              <div id="processes-list" class="stream-list compact-list"></div>
            </div>
            <div class="section-box flex-grow-box">
              <div class="section-title">
                <span>イベントログ</span>
                <div class="chat-controls">
                  <select id="log-type-filter">
                    <option value="all">すべて</option>
                    <option value="tool">ツール・Syscall</option>
                    <option value="team">チーム連携</option>
                    <option value="board">カンバン</option>
                    <option value="growth">スキル・履歴</option>
                    <option value="shared_board">共有メモ</option>
                    <option value="workspace">ワークスペース</option>
                  </select>
                  <button id="btn-log-clear" type="button" class="subtle small">クリア</button>
                </div>
              </div>
              <div id="event-log-list" class="stream-list"></div>
            </div>
          </div>
        </div>
      </div>
    </section>
  </main>

  <!-- Dialog 1: Unified Settings Dialog (4 Sections with Left Sidebar Nav) -->
  <dialog id="settings-dialog" class="wb-dialog wide-dialog settings-dialog">
    <div class="settings-header">
      <h3>設定</h3>
      <div class="spacer"></div>
      <button id="btn-settings-jump-perm" type="button" class="warn-pill small hidden">承認待ちを確認</button>
      <button id="btn-settings-close" type="button" class="ghost small" aria-label="設定を閉じる">閉じる</button>
    </div>
    <div class="settings-body">
      <nav class="settings-nav" role="tablist" aria-label="設定セクション">
        <button id="snav-workspace" type="button" class="settings-nav-btn active" data-stab="workspace" role="tab" aria-selected="true">ワークスペース</button>
        <button id="snav-runtime" type="button" class="settings-nav-btn" data-stab="runtime" role="tab" aria-selected="false">実行・承認</button>
        <button id="snav-profiles" type="button" class="settings-nav-btn" data-stab="profiles" role="tab" aria-selected="false">プロファイル管理</button>
        <button id="snav-system" type="button" class="settings-nav-btn" data-stab="system" role="tab" aria-selected="false">システム制御</button>
      </nav>
      <div class="settings-panels">
        <!-- Section 1: Workspace & Bot Home -->
        <section id="spanel-workspace" class="settings-panel active" role="tabpanel">
          <div class="settings-panel-inner">
            <h4 class="settings-section-heading">ワークスペース接続</h4>
            <div class="form-grid">
              <div class="form-row full">
                <label for="ws-cwd-input">作業対象プロジェクト (cwd)</label>
                <div class="input-with-btn">
                  <input id="ws-cwd-input" type="text" placeholder="プロジェクトの絶対パス..." />
                  <button id="btn-ws-browse-cwd" type="button" class="subtle small">参照先にする</button>
                </div>
              </div>
              <div class="form-row full">
                <label for="ws-bothome-input">Bot ホームフォルダ (botHome、空欄は変更なし)</label>
                <div class="input-with-btn">
                  <input id="ws-bothome-input" type="text" placeholder="Bot ホームの絶対パス (任意)" />
                  <button id="btn-ws-browse-bothome" type="button" class="subtle small">参照先にする</button>
                </div>
              </div>
              <div class="form-row full">
                <label>最近使ったプロジェクト</label>
                <div id="ws-recent-list" class="pill-row"></div>
              </div>
              <div class="form-row full">
                <div class="sb-toolbar">
                  <strong id="ws-browser-target-label">フォルダブラウザ (cwd 選択中)</strong>
                  <span id="ws-browser-path" class="meta-pill">-</span>
                  <div class="spacer"></div>
                  <button id="btn-ws-browse-up" type="button" class="subtle small">親フォルダへ</button>
                  <button id="btn-ws-browse-roots" type="button" class="subtle small">ドライブ一覧</button>
                </div>
                <div id="ws-dir-browser" class="dir-browser"></div>
              </div>
              <div class="form-row full">
                <label class="checkbox-label">
                  <input id="ws-init-jj" type="checkbox" />
                  .jj が未作成のフォルダを <code>jj git init --colocate</code> で初期化して接続する
                </label>
              </div>
            </div>
            <div id="ws-dialog-error" class="dialog-error hidden"></div>
            <div class="card-actions dialog-footer">
              <button id="btn-ws-switch-submit" type="button" class="primary">切り替えて接続</button>
            </div>
          </div>
        </section>

        <!-- Section 2: Runtime Models, Approval Policy & Loop Limits -->
        <section id="spanel-runtime" class="settings-panel hidden" role="tabpanel">
          <div class="settings-panel-inner">
            <h4 class="settings-section-heading">モデル・承認・ループ上限</h4>
            <div class="form-grid">
              <div class="form-row full">
                <label for="session-model">1対1 チャット使用モデル</label>
                <div class="input-with-btn">
                  <select id="session-model"></select>
                  <span id="session-model-reason-badge" class="meta-pill model-reason-badge" title="モデル解決階層">-</span>
                </div>
              </div>
              <div class="form-row">
                <label for="session-reasoning-effort">推論強度 (Reasoning Effort)</label>
                <select id="session-reasoning-effort"></select>
              </div>
              <div class="form-row full">
                <label id="approval-policy-label">ツール実行の承認方式</label>
                <div id="approval-policy-group" class="approval-policy-group" role="radiogroup" aria-labelledby="approval-policy-label" aria-label="ツール実行の承認方式">
                  <button id="approval-mode-interactive" type="button" class="approval-policy-btn is-selected" role="radio" aria-checked="true" data-policy="interactive">手動</button>
                  <button id="approval-mode-decision" type="button" class="approval-policy-btn" role="radio" aria-checked="false" data-policy="decision" disabled aria-disabled="true">AI判定</button>
                  <button id="approval-mode-allow-once" type="button" class="approval-policy-btn" role="radio" aria-checked="false" data-policy="allow_once">全自動</button>
                </div>
                <div id="approval-mode-hint" class="muted-text approval-mode-hint">AI判定を利用するには .agent_os/models.json に "decision" を設定してください</div>
              </div>
              <div class="form-row">
                <label for="input-chat-max-steps">チャット用ループ上限 (1〜1000 / 既定 64)</label>
                <input id="input-chat-max-steps" type="number" min="1" max="1000" value="64" />
              </div>
              <div class="form-row">
                <label for="input-kanban-max-steps">カンバン用ループ上限 (1〜1000 / 既定 200)</label>
                <input id="input-kanban-max-steps" type="number" min="1" max="1000" value="200" />
              </div>
            </div>
            <div id="runtime-limits-error" class="dialog-error hidden"></div>
            <div class="card-actions dialog-footer">
              <button id="btn-save-runtime-limits" type="button" class="primary">保存</button>
            </div>
            <div class="settings-subsection">
              <h4 class="settings-section-heading">外観</h4>
              <fieldset class="theme-fieldset" aria-label="外観テーマ">
                <legend class="muted-text">テーマ（保存操作とは無関係に即時反映）</legend>
                <div class="theme-radio-group">
                  <label class="theme-radio-option">
                    <input id="theme-radio-dark" type="radio" name="theme-choice" value="dark" />
                    <span>ダーク</span>
                  </label>
                  <label class="theme-radio-option">
                    <input id="theme-radio-light" type="radio" name="theme-choice" value="light" />
                    <span>ライト</span>
                  </label>
                </div>
              </fieldset>
            </div>
          </div>
        </section>

        <!-- Section 3: Profile Management CRUD -->
        <section id="spanel-profiles" class="settings-panel hidden" role="tabpanel">
          <div class="settings-panel-inner">
            <div id="profiles-mode-a-notice" class="mode-a-notice hidden">
              <span>Bot フォルダ（<code>--bot-home</code>）を接続するとマルチプロファイルの追加・編集機能が有効になります。</span>
              <button id="btn-pf-connect-bothome" type="button" class="subtle small">Bot フォルダを接続</button>
            </div>
            <div id="profiles-content-wrap" class="profiles-wrap">
              <div class="sb-toolbar">
                <strong id="profile-editor-mode-label">プロファイル編集: default</strong>
                <label class="ctrl-label" for="pf-target-selector">対象:
                  <select id="pf-target-selector"></select>
                </label>
                <div class="spacer"></div>
                <button id="btn-profile-new-mode" type="button" class="subtle small">+ 新規作成</button>
                <button id="btn-persona-reload" type="button" class="subtle small">再読み込み</button>
                <button id="btn-profile-delete" type="button" class="danger-ghost small hidden">アーカイブ削除</button>
              </div>

              <form id="profile-editor-form" class="profile-form">
                <div class="form-grid">
                  <div class="form-row">
                    <label for="pf-persona-id">Persona ID (<code>[a-zA-Z0-9][a-zA-Z0-9_-]{0,63}</code>)</label>
                    <input id="pf-persona-id" type="text" required placeholder="例: architect" />
                  </div>
                  <div class="form-row">
                    <label for="pf-display-name">表示名 (displayName)</label>
                    <input id="pf-display-name" type="text" placeholder="例: Architect" />
                  </div>

                  <div class="form-row full">
                    <label>アイコン設定（プリセット または 64 KB 以下 PNG/JPEG/WEBP/GIF）</label>
                    <div class="icon-picker-row">
                      <span id="pf-icon-preview" class="avatar-chip large"></span>
                      <div id="pf-icon-presets" class="icon-preset-grid"></div>
                      <label class="file-upload-btn small">
                        画像選択
                        <input id="pf-icon-file" type="file" accept="image/png,image/jpeg,image/webp,image/gif" class="hidden" />
                      </label>
                      <button id="btn-pf-icon-clear" type="button" class="subtle small">クリア</button>
                    </div>
                  </div>

                  <div class="form-row">
                    <label for="pf-preferred-model">優先モデル (Preferred Model)</label>
                    <input id="pf-preferred-model" type="text" list="pf-model-datalist" placeholder="(デフォルト)" />
                    <datalist id="pf-model-datalist"></datalist>
                  </div>
                  <div class="form-row">
                    <label for="pf-fallback-model">代替モデル (Fallback Model)</label>
                    <input id="pf-fallback-model" type="text" list="pf-model-datalist" placeholder="(なし)" />
                  </div>
                  <div class="form-row">
                    <label for="pf-reasoning-effort">推論強度 (Reasoning Effort)</label>
                    <select id="pf-reasoning-effort">
                      <option value="">(デフォルト)</option>
                      <option value="default">default</option>
                      <option value="off">off</option>
                      <option value="low">low</option>
                      <option value="medium">medium</option>
                      <option value="high">high</option>
                      <option value="max">max</option>
                    </select>
                  </div>
                  <div class="form-row">
                    <label for="pf-temperature">Temperature (0.0 〜 2.0)</label>
                    <input id="pf-temperature" type="number" min="0" max="2" step="0.05" placeholder="例: 0.3" />
                  </div>
                  <div class="form-row">
                    <label for="pf-allowed-tools">許可ツール (カンマ/改行区切り、空欄=無制限)</label>
                    <textarea id="pf-allowed-tools" rows="2" placeholder="空欄は制限なし"></textarea>
                  </div>
                  <div class="form-row">
                    <label for="pf-writable-subpaths">書込許可パス (改行区切り、空欄=無制限)</label>
                    <textarea id="pf-writable-subpaths" rows="2" placeholder="空欄は制限なし"></textarea>
                  </div>
                </div>

                <div class="pf-md-section">
                  <div class="sb-toolbar">
                    <div id="pf-md-tabs" class="subtab-row">
                      <button type="button" class="small active" data-file="SOUL.md">SOUL.md</button>
                      <button type="button" class="small" data-file="AGENTS.md">AGENTS.md</button>
                      <button type="button" class="small" data-file="MEMORY.md">MEMORY.md</button>
                      <button type="button" class="small" data-file="WORKSPACE.md">共通 WORKSPACE.md</button>
                    </div>
                    <div class="spacer"></div>
                    <div class="subtab-row">
                      <button id="btn-pf-md-edit" type="button" class="small active">編集</button>
                      <button id="btn-pf-md-preview" type="button" class="small">Markdown プレビュー</button>
                    </div>
                  </div>
                  <textarea id="pf-md-editor" rows="8" placeholder="Markdown 定義..."></textarea>
                  <div id="pf-md-preview" class="md-body pf-md-preview hidden"></div>
                </div>

                <div class="card-actions dialog-footer">
                  <button id="btn-profile-save" type="submit" class="primary">保存</button>
                </div>
              </form>
            </div>
          </div>
        </section>

        <!-- Section 4: System Control -->
        <section id="spanel-system" class="settings-panel hidden" role="tabpanel">
          <div class="settings-panel-inner">
            <h4 class="settings-section-heading">システム制御</h4>
            <p class="muted-text">実行中の全エージェント子プロセスに対する一括シグナル制御およびワークベンチの終了を行います。</p>
            <div class="card-actions">
              <button id="btn-global-stop" type="button" class="subtle">全プロセス一時停止</button>
              <button id="btn-global-cont" type="button" class="subtle">全プロセス再開</button>
            </div>
            <div class="dialog-footer">
              <button id="btn-shutdown" type="button" class="danger-ghost">ワークベンチを終了</button>
            </div>
          </div>
        </section>
      </div>
    </div>
  </dialog>

  <!-- Dialog 2: Card Create / Edit / Detail Integrated Dialog -->
  <dialog id="card-editor-dialog" class="wb-dialog wide-dialog">
    <h3 id="card-editor-heading">新規タスク作成</h3>
    <form id="card-editor-form">
      <div class="form-grid">
        <div class="form-row full">
          <label for="ce-title">タイトル</label>
          <input id="ce-title" type="text" required placeholder="タスクタイトル" />
        </div>
        <div class="form-row full">
          <label for="ce-description">説明 / 指示</label>
          <textarea id="ce-description" rows="3" placeholder="詳細なタスク背景・実装指示"></textarea>
        </div>
        <div class="form-row full">
          <label for="ce-acceptance">受入条件</label>
          <textarea id="ce-acceptance" rows="2" placeholder="検証可能な完了条件"></textarea>
        </div>
        <div class="form-row">
          <label for="ce-assignee">担当プロファイル (Assignee)</label>
          <select id="ce-assignee"></select>
        </div>
        <div class="form-row">
          <label for="ce-reviewer">独立レビュアー (Reviewer)</label>
          <select id="ce-reviewer"></select>
        </div>
        <div class="form-row">
          <label for="ce-target-workspace">対象リポジトリ (targetWorkspaceDir)</label>
          <input id="ce-target-workspace" type="text" placeholder="省略時はアクティブ cwd" />
        </div>
        <div class="form-row">
          <label for="ce-parent">親カード</label>
          <select id="ce-parent"><option value="">(なし — ルートカード)</option></select>
        </div>
        <div class="form-row full" id="ce-depends-on-wrap">
          <label>先行依存カード (dependsOnCardIds — 本流統合完了まで待機)</label>
          <div id="ce-depends-on-list" class="dep-checkbox-list"></div>
        </div>
        <div class="form-row">
          <label for="ce-model">個別モデル指定</label>
          <select id="ce-model"><option value="">未指定（担当プロファイルの設定モデルを使用）</option></select>
        </div>
        <div class="form-row">
          <label for="ce-reasoning-effort">推論強度</label>
          <select id="ce-reasoning-effort"><option value="">(プロファイル / セッション既定)</option></select>
        </div>
        <div class="form-row full">
          <div id="ce-effective-models-preview" class="effective-models-preview"></div>
        </div>
        <div class="form-row">
          <label for="ce-max-reworks">差し戻し上限 (maxReworks)</label>
          <input id="ce-max-reworks" type="number" min="0" max="20" placeholder="3" />
        </div>
        <div class="form-row">
          <label for="ce-max-replans">再計画上限 (maxReplans)</label>
          <input id="ce-max-replans" type="number" min="0" max="20" placeholder="2" />
        </div>
        <div class="form-row">
          <label for="ce-budget-total">総トークン上限 (maxTotalTokens)</label>
          <input id="ce-budget-total" type="number" min="1" placeholder="例: 64000" />
        </div>
        <div class="form-row">
          <label for="ce-budget-uncached">未キャッシュ入力上限 (maxUncachedPromptTokens)</label>
          <input id="ce-budget-uncached" type="number" min="1" placeholder="例: 16000" />
        </div>
        <div class="form-row">
          <label for="ce-budget-cost">コスト上限 (maxCostMicroUsd)</label>
          <input id="ce-budget-cost" type="number" min="1" placeholder="例: 500000" />
        </div>
        <div class="form-row" id="ce-mode-wrap">
          <label for="ce-mode">Mode A 実行方式</label>
          <select id="ce-mode">
            <option value="single">単一エージェント</option>
            <option value="parallel_team">並列ワーカーチーム</option>
          </select>
        </div>
        <div class="form-row" id="ce-autostart-wrap">
          <label class="checkbox-label"><input id="ce-autostart" type="checkbox" checked /> 作成と同時に実行開始 (autoStart)</label>
        </div>
      </div>

      <div id="ce-validation-warn" class="dialog-error hidden"></div>

      <!-- Execution Status & Actions (Edit Mode Only) -->
      <div id="ce-governance-section" class="governance-section hidden">
        <div class="section-subtitle">実行状況</div>
        <div id="ce-governance-meta" class="detail-grid"></div>
        <div id="ce-budget-meters" class="budget-meter"></div>

        <div id="ce-needs-input-box" class="needs-input-box hidden">
          <div class="badge-row">
            <strong>人間の回答待ち (needs_input)</strong>
            <span id="ce-needs-input-reason" class="badge needs-input">NEEDS INPUT</span>
          </div>
          <div id="ce-needs-input-question" class="card-title"></div>
          <div id="ce-needs-input-summary" class="muted-text"></div>
          <div id="ce-needs-input-options" class="card-actions"></div>
          <textarea id="ce-needs-input-answer" rows="2" placeholder="回答または再開指示を入力..."></textarea>
          <div class="form-grid">
            <input id="ce-needs-input-budget-tokens" type="number" min="1" placeholder="任意: 新 maxTotalTokens" />
            <input id="ce-needs-input-budget-uncached" type="number" min="1" placeholder="任意: 新 maxUncachedPromptTokens" />
          </div>
          <div class="card-actions">
            <button id="btn-ce-continue-run" type="button" class="subtle small hidden">続けて再開</button>
            <button id="btn-ce-answer-resume" type="button" class="subtle small">回答して再開</button>
          </div>
        </div>

        <div id="ce-rework-wrap" class="chat-controls hidden">
          <input id="ce-rework-comment" type="text" placeholder="差し戻し理由 (必須)..." class="flex-1" />
          <button id="btn-ce-request-rework" type="button" class="subtle small">差し戻し</button>
        </div>

        <div id="ce-action-bar" class="card-actions"></div>

        <div id="ce-discussion-section" class="discussion-section">
          <div class="section-subtitle">レビュー・履歴</div>
          <div id="ce-discussion-list" class="discussion-list"></div>
        </div>
      </div>

      <div class="card-actions dialog-footer">
        <button id="btn-ce-submit" type="submit" class="primary">作成</button>
        <button id="btn-ce-decompose" type="button" class="subtle hidden">タスクに分解</button>
        <div class="spacer"></div>
        <button id="btn-ce-cancel" type="button" class="subtle">閉じる</button>
      </div>
    </form>
  </dialog>

  <!-- Dialog 3: Task Decomposition Preview Dialog -->
  <dialog id="decompose-preview-dialog" class="wb-dialog wide-dialog">
    <h3>タスク分解プレビュー</h3>
    <div id="dec-summary" class="dec-summary"></div>
    <div id="dec-items-list" class="dec-items-list"></div>
    <div class="chat-controls">
      <label class="checkbox-label"><input id="dec-link-parent" type="checkbox" /> 元カードを親カードとして関連付ける</label>
      <label class="checkbox-label"><input id="dec-auto-start" type="checkbox" /> 最初の採用カードを自動開始する</label>
    </div>
    <div id="dec-error" class="dialog-error hidden"></div>
    <div class="card-actions dialog-footer">
      <button id="btn-dec-commit" type="button" class="primary">カンバンへ一括反映</button>
      <div class="spacer"></div>
      <button id="btn-dec-cancel" type="button" class="subtle">キャンセル</button>
    </div>
  </dialog>

  <!-- Dialog 4: Diff Viewer Dialog -->
  <dialog id="diff-viewer-dialog" class="wb-dialog wide-dialog">
    <h3 id="diff-viewer-title">jj diff</h3>
    <div id="diff-viewer-conflicts" class="dialog-error hidden"></div>
    <pre id="diff-viewer-content" class="code-viewer diff-viewer-pre"></pre>
    <div class="card-actions dialog-footer">
      <button id="btn-diff-close" type="button" class="subtle">閉じる</button>
    </div>
  </dialog>

  <!-- Dialog 5: Workspace File Edit & Cascade Rebase Dialog -->
  <dialog id="edit-dialog" class="wb-dialog">
    <h3>ワークスペースファイル編集 (<span id="edit-task-id"></span>)</h3>
    <div class="form-row">
      <label for="edit-path">相対パス</label>
      <input id="edit-path" type="text" placeholder="lib/foo.dart" />
    </div>
    <div class="form-row">
      <label for="edit-content">ファイル内容</label>
      <textarea id="edit-content" rows="8"></textarea>
    </div>
    <div class="card-actions dialog-footer">
      <button id="edit-save" type="button" class="primary">保存してリベース</button>
      <div class="spacer"></div>
      <button id="edit-cancel" type="button" class="subtle">キャンセル</button>
    </div>
  </dialog>

  <!-- Dialog 6: Plan Squash Confirmation Dialog -->
  <dialog id="plan-squash-dialog" class="wb-dialog">
    <h3>プラン一括 Squash の実行確認</h3>
    <div id="squash-target-meta" class="muted-text"></div>
    <div class="form-row">
      <label for="squash-message-input">コミットメッセージ (任意・省略時は自動生成)</label>
      <input id="squash-message-input" type="text" placeholder="feat(plan): ..." />
    </div>
    <div id="squash-error" class="dialog-error hidden"></div>
    <div class="card-actions dialog-footer">
      <button id="btn-squash-submit" type="button" class="primary">一括 Squash 確認へ進む</button>
      <div class="spacer"></div>
      <button id="btn-squash-cancel" type="button" class="subtle">キャンセル</button>
    </div>
  </dialog>

  <!-- Dialog 7: Card Delete Confirmation Dialog -->
  <dialog id="card-delete-dialog" class="wb-dialog">
    <h3 id="delete-dialog-title">カード削除の確認</h3>
    <div id="delete-card-meta" class="muted-text"></div>
    <ul id="delete-card-list" class="delete-target-list hidden"></ul>
    <div id="delete-abandon-wrap" class="form-row">
      <label class="checkbox-label">
        <input id="delete-abandon-checkbox" type="checkbox" checked />
        未統合ワークスペースの変更を破棄する (abandonChange)
      </label>
    </div>
    <div id="delete-force-wrap" class="form-row">
      <label class="checkbox-label">
        <input id="delete-force-checkbox" type="checkbox" />
        強制削除 (force): 依存関係・親子参照を自動解除し、実行中タスクを停止して削除する
      </label>
    </div>
    <div id="delete-error" class="dialog-error hidden"></div>
    <div class="card-actions dialog-footer">
      <button id="btn-delete-confirm" type="button" class="danger">カードを削除</button>
      <div class="spacer"></div>
      <button id="btn-delete-cancel" type="button" class="subtle">キャンセル</button>
    </div>
  </dialog>

  <script>
(() => {
const meta = document.querySelector('meta[name="csrf-token"]');
const csrfToken = meta ? meta.getAttribute('content') : '';

let state = {
  session: {},
  cards: [],
  processes: [],
  pendingPermissions: [],
  queuedRuns: [],
  mode: 'mode_a',
  botMode: false,
  botHome: null,
  needsBootstrap: false,
  personas: [],
  growthSummary: null,
  boardStatus: null,
  recentWorkspaces: [],
  activeGroupChat: false,
  permissionPolicy: 'interactive',
  autoApprove: false,
  decisionApproval: {
    available: false,
    unavailableReason: null,
    model: null
  },
  runtimeSettings: {
    chatMaxStepsPerTurn: 64,
    kanbanMaxStepsPerTurn: 200,
    minAllowedStepsPerTurn: 1,
    maxAllowedStepsPerTurn: 1000,
    cliExplicitModel: null,
    startupFallbackModel: null,
    defaultModelId: 'local-ollama/gemma4:12b'
  }
};

let selectedPersonaId = 'default';
let activeChatMode = 'single'; // 'single' | 'group'
let activeRightTab = 'kanban'; // 'kanban' | 'shared-board' | 'growth' | 'logs'
let activeSettingsTab = 'workspace'; // 'workspace' | 'runtime' | 'profiles' | 'system'
let activePaneMode = 'all'; // 'all' | 'left' | 'center' | 'right'
let activeWorkspaceFilter = 'all'; // 'current' | 'all'
let activeExceptionFilter = 'all';

let permDrawerCollapsed = false;
let lastPendingPermCount = 0;

let inspectedPersona = null;
let loadedPersonaInspectorId = null;
let personaInspectorStale = true;
let growthTimelineStale = true;
let growthStatusStale = true;
let sharedBoardsStale = true;

let growthData = { commits: [], conflictPendingJobs: [], sharedSkillProposals: [] };
let growthStatusData = { personas: [], recentJobs: [] };

let sharedBoardsList = [];
let activeSharedBoardId = null;
let activeSharedBoard = null;
let sharedBoardViewMode = 'split'; // 'edit' | 'preview' | 'split'
let sharedBoardDirty = false;
let pendingExternalBoardUpdate = null;

let profileEditorIsNew = false;
let profileEditorIcon = '';
let profileEditorActiveFile = 'SOUL.md';
let profileEditorMdPreview = false;
let profileFileDrafts = {
  'SOUL.md': '',
  'AGENTS.md': '',
  'MEMORY.md': '',
  'WORKSPACE.md': ''
};

let editingCardId = '';
let cardEditorMode = 'create'; // 'create' | 'edit'
let editingTaskId = '';
let currentDecomposePreview = null;
let wsBrowserTarget = 'cwd'; // 'cwd' | 'botHome'
let wsBrowserCurrentPath = '';
let wsBrowserParentPath = null;

let groupTurnCurrent = 0;
let groupTurnMax = 6;
let groupChatRunning = false;

let stateOnlyRefreshTimer = null;
let stateOnlyRefreshPromise = null;

const timelinesByStreamKey = new Map();
const streamingBubbleByKey = new Map();
const activityByPersona = new Map();
const activeToolsByCardId = new Map();
const activeReviewCardIds = new Set();
const continuingCardIds = new Set();
const unifiedEventLogs = [];
const unreadRightTabs = new Set();
const VALID_RIGHT_TABS = new Set(['kanban', 'shared-board', 'growth', 'logs']);

const ICON_PRESETS = [
  { value: 'preset:lead', label: 'Lead', glyph: 'LD' },
  { value: 'preset:architect', label: 'Architect', glyph: 'AR' },
  { value: 'preset:coder', label: 'Coder', glyph: 'CD' },
  { value: 'preset:reviewer', label: 'Reviewer', glyph: 'RV' },
  { value: 'preset:tester', label: 'Tester', glyph: 'TS' },
  { value: 'preset:security', label: 'Security', glyph: 'SC' },
  { value: 'preset:docs', label: 'Docs', glyph: 'DC' }
];

// Image attachment limits mirror the daemon contract
// (`InlineImageIngestor` in packages/agent_drivers: maxImagesPerTurn = 4,
// maxDecodedBytesPerImage = 5242880, maxTotalDecodedBytesPerTurn = 12582912).
// The browser cannot import the Dart package, so the numbers are restated
// here and must stay in sync with it.
const CHAT_ATTACHMENT_MAX_COUNT = 4;
const CHAT_ATTACHMENT_MAX_BYTES = 5242880;
const CHAT_ATTACHMENT_MAX_TOTAL_BYTES = 12582912;
const CHAT_ATTACHMENT_MIME_BY_EXT = {
  png: 'image/png', jpg: 'image/jpeg', jpeg: 'image/jpeg', webp: 'image/webp'
};
// Pending (pre-send) attachments: { key, name, size, mimeType, dataUrl }.
const pendingChatAttachments = [];
// In-flight FileReader counters to enforce limits synchronously across multi-select / rapid drops.
let pendingChatAttachmentReadCount = 0;
let pendingChatAttachmentReadBytes = 0;

function resolveChatAttachmentMimeType(file) {
  const declared = String((file && file.type) || '').trim().toLowerCase();
  if (declared === 'image/png' || declared === 'image/jpeg' || declared === 'image/webp') {
    return declared;
  }
  const name = String((file && file.name) || '').toLowerCase();
  const dot = name.lastIndexOf('.');
  const ext = dot >= 0 ? name.slice(dot + 1) : '';
  return CHAT_ATTACHMENT_MIME_BY_EXT[ext] || '';
}

function escapeHtml(raw) {
  return String(raw == null ? '' : raw)
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}

function _parseValidDate(isoOrDate) {
  if (isoOrDate == null || isoOrDate === '' || typeof isoOrDate === 'boolean') {
    return null;
  }
  if (isoOrDate instanceof Date) {
    return Number.isNaN(isoOrDate.getTime()) ? null : isoOrDate;
  }
  if (typeof isoOrDate === 'string' && !isoOrDate.trim()) {
    return null;
  }
  const d = new Date(isoOrDate);
  return Number.isNaN(d.getTime()) ? null : d;
}

function _pad2(n) {
  return String(n).padStart(2, '0');
}

function formatDateTime(isoOrDate) {
  const d = _parseValidDate(isoOrDate);
  if (!d) return '-';
  return (
    d.getFullYear() + '-' +
    _pad2(d.getMonth() + 1) + '-' +
    _pad2(d.getDate()) + ' ' +
    _pad2(d.getHours()) + ':' +
    _pad2(d.getMinutes())
  );
}

function formatTime(isoOrDate) {
  const d = _parseValidDate(isoOrDate);
  if (!d) return '-';
  return (
    _pad2(d.getHours()) + ':' +
    _pad2(d.getMinutes()) + ':' +
    _pad2(d.getSeconds())
  );
}

function formatNumber(value) {
  if (value == null || value === '' || typeof value === 'boolean') {
    return '-';
  }
  if (typeof value === 'string' && !value.trim()) {
    return '-';
  }
  const num = typeof value === 'number' ? value : Number(String(value).trim());
  if (!Number.isFinite(num)) {
    return '-';
  }
  const intVal = Math.trunc(num);
  if (intVal === 0) return '0';
  const sign = intVal < 0 ? '-' : '';
  const digits = String(Math.abs(intVal)).replace(/\B(?=(\d{3})+(?!\d))/g, ',');
  return sign + digits;
}

function formatBytes(bytes) {
  if (bytes == null || bytes === '' || typeof bytes === 'boolean') {
    return '-';
  }
  if (typeof bytes === 'string' && !bytes.trim()) {
    return '-';
  }
  const b = typeof bytes === 'number' ? bytes : Number(String(bytes).trim());
  if (!Number.isFinite(b) || b < 0) {
    return '-';
  }
  if (b < 1024) {
    return formatNumber(Math.trunc(b)) + ' B';
  }
  if (b < 1048576) {
    return (b / 1024).toFixed(1).replace(/\.0$/, '') + ' KB';
  }
  return (b / 1048576).toFixed(1).replace(/\.0$/, '') + ' MB';
}

function formatRatio(current, max) {
  const curStr = formatNumber(current == null ? 0 : current);
  const maxStr = (max == null || max === '-' || max === '') ? '-' : formatNumber(max);
  return curStr + ' / ' + maxStr;
}

function showToast(message, kind = 'ok') {
  const el = document.getElementById('toast-bar');
  if (!el) return;
  el.textContent = String(message || '');
  el.className = 'toast-bar visible ' + kind;
  if (typeof el.hidePopover === 'function') {
    try { el.hidePopover(); } catch (_) {}
  }
  if (typeof el.showPopover === 'function') {
    try { el.showPopover(); } catch (_) {}
  }
  clearTimeout(showToast._timer);
  showToast._timer = setTimeout(() => {
    el.className = 'toast-bar';
    if (typeof el.hidePopover === 'function') {
      try { el.hidePopover(); } catch (_) {}
    }
  }, 4500);
}

async function api(path, method = 'GET', body = null) {
  const opts = {
    method,
    headers: { 'X-CSRF-Token': csrfToken }
  };
  if (body !== null) {
    opts.headers['Content-Type'] = 'application/json';
    opts.body = JSON.stringify(body);
  }
  const res = await fetch(path, opts);
  const text = await res.text();
  let parsed = null;
  try {
    parsed = text ? JSON.parse(text) : {};
  } catch (_) {
    parsed = { error: text };
  }
  if (!res.ok) {
    let msg =
      (parsed && (parsed.reason ? (parsed.reason + ': ' + (parsed.error || '')) : parsed.error)) ||
      ('Status ' + res.status);
    const data = parsed && parsed.data;
    if (data && Array.isArray(data.unmetDependencyCardIds) && data.unmetDependencyCardIds.length > 0) {
      msg += ' [未完了の先行カード: ' + data.unmetDependencyCardIds.join(', ') + ']';
    }
    const err = new Error(msg);
    err.status = res.status;
    err.code = parsed && parsed.code;
    err.reason = parsed && parsed.reason;
    err.data = data || null;
    throw err;
  }
  return parsed;
}

function showKanbanErrorBanner(message) {
  const el = document.getElementById('kanban-error-banner');
  if (!el) return;
  const msgEl = document.getElementById('kanban-error-msg');
  if (msgEl) {
    msgEl.textContent = String(message || '');
  } else {
    el.textContent = String(message || '');
  }
  el.classList.remove('hidden');
}

function clearKanbanErrorBanner() {
  const el = document.getElementById('kanban-error-banner');
  if (!el) return;
  const msgEl = document.getElementById('kanban-error-msg');
  if (msgEl) {
    msgEl.textContent = '';
  } else {
    el.textContent = '';
  }
  el.classList.add('hidden');
}

const BOARD_ACTION_REASON_MESSAGES = {
  UNMET_CARD_DEPENDENCIES: '依存未充足により開始できません',
  INVALID_BOARD_TRANSITION: '現在の状態からは遷移できません',
  CARD_NOT_READY: 'カードが Ready 状態ではないため開始できません',
  CARD_HAS_CONFLICTS: '未解消のコンフリクトがあるため操作できません',
  CARD_ACTIVE: 'このカードは現在実行中です',
  CARD_IS_ACTIVE: 'このカードは現在実行中です',
  MISSING_ASSIGNEE_PERSONA: '担当ペルソナが未設定のため開始できません',
  MISSING_REVIEWER_PERSONA: '独立レビュアーが未設定のため実行できません',
  SEGREGATION_OF_DUTIES_VIOLATION: '職務分掌違反のため操作できません',
  CARD_NOT_FOUND: 'カードが見つかりません',
  CARD_NOT_IN_REVIEW: 'カードが Review 状態ではありません',
  CARD_REVIEW_ALREADY_ACTIVE: 'このカードは自動レビュー実行中です',
  CARD_NOT_AWAITING_INPUT: 'このカードは回答待ちではありません',
  EMPTY_REWORK_COMMENT: '差し戻し理由を入力してください',
  EMPTY_ANSWER: '回答を入力してください',
  CARD_ALREADY_EXISTS: '同じ ID のカードが既に存在します',
  INVALID_CARD_TITLE: 'カードタイトルが不正です',
  INVALID_CARD_ID: 'カード ID が不正です',
  INVALID_CARD_STATE: 'カード状態が不正です',
  INVALID_CARD_LIMITS: 'カード上限値が不正です',
  INVALID_CARD_BUDGET: 'カード予算が不正です',
  INVALID_ARGS: '入力内容が不正です'
};

function resolveBoardActionErrorMessage(err, opts) {
  const options = opts || {};
  const reason = (err && err.reason) ? String(err.reason) : '';
  const rawMessage = (err && err.message) ? String(err.message) : String(err || 'Unknown error');
  const cid = options.cardId ? (' (' + String(options.cardId) + ')') : '';
  if (reason && Object.prototype.hasOwnProperty.call(BOARD_ACTION_REASON_MESSAGES, reason)) {
    return BOARD_ACTION_REASON_MESSAGES[reason] + cid + ': ' + rawMessage;
  }
  if (reason) {
    return 'カード操作に失敗しました' + cid + ' (' + reason + '): ' + rawMessage;
  }
  return 'カード操作に失敗しました' + cid + ': ' + rawMessage;
}

function clearBubblesForStreamPrefix(prefix) {
  if (!prefix) return;
  for (const key of Array.from(streamingBubbleByKey.keys())) {
    if (String(key).startsWith(prefix)) {
      streamingBubbleByKey.delete(key);
    }
  }
}

function cardIdOf(card) {
  return (card && (card.cardId || card.taskId)) || '';
}

function canonicalLaneForCard(card, pendingPerms) {
  const rawState = String((card && card.state) || 'backlog').toLowerCase();
  if (rawState === 'done') return 'done';
  if (
    rawState === 'needs_input' ||
    rawState === 'blocked' ||
    rawState === 'conflict' ||
    rawState === 'failed' ||
    Boolean(card && card.hasConflicts)
  ) {
    return 'blocked';
  }
  if (rawState === 'review') return 'review';
  if (rawState === 'in_progress' || rawState === 'running' || Boolean(card && card.queued)) {
    return 'in_progress';
  }
  if (rawState === 'ready' || rawState === 'todo') return 'ready';
  if (rawState === 'backlog' || rawState === 'paused' || rawState === 'stopped') {
    return 'backlog';
  }
  const cid = cardIdOf(card);
  if (cid && (pendingPerms || []).some(p => p.taskId === cid)) {
    return 'review';
  }
  return 'backlog';
}

function compareCardsByPriority(a, b) {
  const sa = typeof a.sortOrder === 'number' ? a.sortOrder : Number.MAX_SAFE_INTEGER;
  const sb = typeof b.sortOrder === 'number' ? b.sortOrder : Number.MAX_SAFE_INTEGER;
  if (sa !== sb) return sa - sb;
  const ca = String(a.createdAtUtc || '');
  const cb = String(b.createdAtUtc || '');
  if (ca !== cb) return ca < cb ? -1 : 1;
  const ia = cardIdOf(a);
  const ib = cardIdOf(b);
  return ia < ib ? -1 : (ia > ib ? 1 : 0);
}

function normalizePathForCompare(p) {
  return String(p || '').trim().replace(/\\/g, '/').replace(/\/+$/, '').toLowerCase();
}

function matchesWorkspaceFilter(card) {
  if (activeWorkspaceFilter !== 'current') return true;
  const activeCwd = normalizePathForCompare(state && state.session && state.session.cwd);
  if (!activeCwd) return true;
  const cardDir = normalizePathForCompare(card && card.targetWorkspaceDir);
  if (!cardDir) return true;
  return cardDir === activeCwd;
}

function matchesExceptionFilter(card) {
  if (activeExceptionFilter === 'all') return true;
  const st = String((card && card.state) || '').toLowerCase();
  if (activeExceptionFilter === 'blocked_group') {
    return canonicalLaneForCard(card, state.pendingPermissions) === 'blocked';
  }
  if (activeExceptionFilter === 'conflict') {
    return st === 'conflict' || Boolean(card && card.hasConflicts);
  }
  return st === activeExceptionFilter;
}

function isCompleteCardPayload(card) {
  if (!card || typeof card !== 'object') return false;
  const id = cardIdOf(card);
  return Boolean(id) && typeof card.title === 'string' && typeof card.state === 'string';
}

function upsertCardInState(card) {
  const id = cardIdOf(card);
  if (!id) return;
  if (!Array.isArray(state.cards)) state.cards = [];
  const idx = state.cards.findIndex(c => cardIdOf(c) === id);
  if (idx >= 0) {
    state.cards[idx] = Object.assign({}, state.cards[idx], card);
  } else {
    state.cards.push(card);
  }
}

function removeCardFromState(cardId) {
  const id = String(cardId || '').trim();
  if (!id || !Array.isArray(state.cards)) return;
  state.cards = state.cards.filter(c => cardIdOf(c) !== id);
}

function shortCommitId(raw) {
  const s = String(raw || '').trim();
  if (!s) return '';
  return s.length > 8 ? s.slice(0, 8) : s;
}

function isPostApprovalIntegrationEscalation(card) {
  if (!card || typeof card !== 'object') return false;
  const st = String(card.rawState || card.state || '').toLowerCase();
  const integ = String(card.integrationStatus || 'not_integrated').toLowerCase();
  const diag = String(card.diagnosticReason || '');
  if (st === 'done') {
    return integ !== 'integrated' && integ !== 'skipped_empty';
  }
  if (st === 'conflict' || st === 'needs_input' || st === 'blocked') {
    return (
      integ === 'conflict' ||
      integ === 'failed' ||
      diag === 'MAINLINE_MERGE_CONFLICT' ||
      diag === 'MAINLINE_WORKING_COPY_CONFLICT' ||
      diag === 'MAINLINE_INTEGRATION_FAILED' ||
      diag === 'PLAN_FINALIZER_FAILED' ||
      diag === 'INTEGRATION_INTERRUPTED_ON_RESTART'
    );
  }
  return false;
}

function parsePlanAcceptanceHeader(card) {
  if (!card || typeof card !== 'object') return null;
  const sources = [card.acceptanceCriteria, card.description];
  const headerRe = /^Plan:\s*([^|\r\n]+?)\s*\|\s*Kind:\s*(plan|wp|acceptance|replan)\b/i;
  for (const src of sources) {
    if (typeof src !== 'string' || !src.trim()) continue;
    const lines = src.split(/\r?\n/);
    for (const line of lines) {
      const trimmed = line.trim();
      if (!trimmed) continue;
      const m = headerRe.exec(trimmed);
      if (!m) break;
      if (m[2].toLowerCase() !== 'acceptance') return null;
      let planDir = m[1].trim().replace(/\\/g, '/');
      if (planDir.startsWith('/workspace/')) planDir = planDir.slice('/workspace/'.length);
      if (planDir.startsWith('./')) planDir = planDir.slice(2);
      planDir = planDir.replace(/\/+$/, '');
      if (!planDir || planDir.includes('..') || /^[a-zA-Z]:/.test(planDir)) {
        return null;
      }
      return { planDir, kind: 'acceptance' };
    }
  }
  return null;
}

function formatIntegrationBadgeInfo(card) {
  if (!card || typeof card !== 'object') return null;
  const integ = String(card.integrationStatus || 'not_integrated').toLowerCase();
  if (integ === 'integrating') {
    return { label: '本流統合中', cls: 'integ-running' };
  }
  if (integ === 'integrated') {
    if (card.squashedCommitId) {
      return {
        label: 'Squash済 (' + shortCommitId(card.squashedCommitId) + ')',
        cls: 'integ-squashed'
      };
    }
    const shortId = shortCommitId(card.integratedCommitId);
    return {
      label: shortId ? ('本流統合済 (' + shortId + ')') : '本流統合済',
      cls: 'integ-ok'
    };
  }
  if (integ === 'skipped_empty') {
    return { label: '変更なし統合完', cls: 'integ-empty' };
  }
  if (integ === 'conflict') {
    const cnt = Array.isArray(card.conflictedFiles) ? card.conflictedFiles.length : 0;
    return { label: '本流競合 (' + formatNumber(cnt) + '件)', cls: 'integ-conflict' };
  }
  if (integ === 'failed') {
    return { label: '統合失敗', cls: 'integ-failed' };
  }
  return null;
}

function getPersonaActivity(personaId) {
  const key = String(personaId || 'default');
  let entry = activityByPersona.get(key);
  if (!entry) {
    entry = {
      speaking: false,
      checkingIntent: false,
      reflecting: false,
      runningCardIds: new Set(),
      activeTools: new Map(),
      spawnedChildCount: 0,
      lastContextId: ''
    };
    activityByPersona.set(key, entry);
  }
  return entry;
}

function clearPersonaChatActivity(personaId) {
  const act = getPersonaActivity(personaId);
  act.speaking = false;
  act.checkingIntent = false;
  act.spawnedChildCount = 0;
  for (const [tcId, info] of Array.from(act.activeTools.entries())) {
    if (!info || !String(info.contextId || '').startsWith('card:')) {
      act.activeTools.delete(tcId);
    }
  }
}

function clearAllGroupChatActivity() {
  for (const pid of Array.from(activityByPersona.keys())) {
    clearPersonaChatActivity(pid);
  }
  groupChatRunning = false;
  state.activeGroupChat = false;
}

function formatLayerLabel(layer) {
  switch (String(layer || '').trim()) {
    case 'turn_override':
      return 'カード個別指定';
    case 'session_selected':
      return 'GUI設定';
    case 'persona_preferred_model':
      return 'Profile優先';
    case 'persona_fallback_model':
      return 'Profile代替';
    case 'cli_explicit_model':
      return '--model';
    case 'startup_fallback_model':
      return '--default-model';
    case 'default_model':
      return '既定';
    case 'policy_blocked':
      return 'ポリシー制限';
    default:
      return String(layer || '').trim() || '既定';
  }
}

function resolveDefaultFallbackModelInfo() {
  const rs = (state && state.runtimeSettings) || {};
  if (rs.cliExplicitModel) {
    return { model: rs.cliExplicitModel, reasonLabel: formatLayerLabel('cli_explicit_model') };
  }
  if (rs.startupFallbackModel) {
    return { model: rs.startupFallbackModel, reasonLabel: formatLayerLabel('startup_fallback_model') };
  }
  const sess = (state && state.session) || {};
  if (sess.currentModel && !state.botMode) {
    return {
      model: sess.currentModel,
      reasonLabel: formatLayerLabel(sess.modelResolutionLayer || 'default_model')
    };
  }
  return {
    model: rs.defaultModelId || 'local-ollama/gemma4:12b',
    reasonLabel: formatLayerLabel('default_model')
  };
}

function resolvePredictedCardModels({ assignedModel, assigneePersonaId, reviewerPersonaId }) {
  const personas = Array.isArray(state && state.personas) ? state.personas : [];
  const trimmedAssigned = String(assignedModel || '').trim();
  const trimmedAssignee = String(assigneePersonaId || '').trim();
  const trimmedReviewer = String(reviewerPersonaId || '').trim();
  const fallbackInfo = resolveDefaultFallbackModelInfo();

  let executor;
  if (trimmedAssigned) {
    executor = {
      model: trimmedAssigned,
      reasonLabel: formatLayerLabel('turn_override'),
      warning: null
    };
  } else {
    const p = personas.find(item => item.personaId === (trimmedAssignee || 'default'));
    if (p) {
      const layer = p.baseModelResolutionLayer || p.modelResolutionLayer || p.effectiveModelLayer || 'default_model';
      executor = {
        model: p.baseEffectiveModel || p.effectiveModel || fallbackInfo.model,
        reasonLabel: formatLayerLabel(layer),
        warning: p.modelPolicyWarning || null
      };
    } else {
      executor = {
        model: fallbackInfo.model,
        reasonLabel: fallbackInfo.reasonLabel,
        warning: null
      };
    }
  }

  let reviewer;
  if (trimmedReviewer) {
    const rp = personas.find(item => item.personaId === trimmedReviewer);
    if (rp) {
      const layer = rp.baseModelResolutionLayer || rp.modelResolutionLayer || rp.effectiveModelLayer || 'default_model';
      reviewer = {
        model: rp.baseEffectiveModel || rp.effectiveModel || fallbackInfo.model,
        reasonLabel: formatLayerLabel(layer),
        warning: rp.modelPolicyWarning || null
      };
    } else {
      reviewer = {
        model: fallbackInfo.model,
        reasonLabel: fallbackInfo.reasonLabel,
        warning: null
      };
    }
  } else {
    reviewer = {
      model: '人間レビュー（自動レビュアー未設定）',
      reasonLabel: '',
      warning: null
    };
  }

  return { executor, reviewer };
}

function isStepLimitPausedCard(card) {
  if (!card || typeof card !== 'object') return false;
  const st = String(card.rawState || card.state || '').toLowerCase();
  if (st !== 'needs_input') return false;
  const pi = card.pendingInput;
  return Boolean(pi && pi.escalationReason === 'STEP_LIMIT_REACHED');
}

function syncActiveReviewCardIdsFromState() {
  activeReviewCardIds.clear();
  const list = state && state.boardStatus && Array.isArray(state.boardStatus.activeReviewCardIds)
    ? state.boardStatus.activeReviewCardIds
    : [];
  for (const id of list) {
    if (id) activeReviewCardIds.add(String(id));
  }
}

async function continuePausedCard(cardId, optionalAnswerText) {
  const cid = String(cardId || '').trim();
  if (!cid || continuingCardIds.has(cid)) return;
  continuingCardIds.add(cid);
  if (typeof renderKanbanBoard === 'function') renderKanbanBoard();
  try {
    const payload = { cardId: cid, continueRun: true };
    const extra = String(optionalAnswerText || '').trim();
    if (extra) payload.answerText = extra;
    await api('/api/board/answer', 'POST', payload);
    showToast('タスクを再開しました: ' + cid, 'ok');
    scheduleStateOnlyRefresh();
  } catch (err) {
    showToast('再開エラー: ' + err.message, 'error');
  } finally {
    continuingCardIds.delete(cid);
    if (typeof renderKanbanBoard === 'function') renderKanbanBoard();
  }
}

async function triggerManualBoardReview(cardId, reviewerPersonaId) {
  const cid = String(cardId || '').trim();
  if (!cid) return;
  try {
    const payload = { cardId: cid };
    if (reviewerPersonaId) payload.reviewerPersonaId = reviewerPersonaId;
    await api('/api/board/review', 'POST', payload);
    activeReviewCardIds.add(cid);
    showToast('自動レビューを起動しました: ' + cid, 'ok');
    if (typeof renderKanbanBoard === 'function') renderKanbanBoard();
    scheduleStateOnlyRefresh();
  } catch (err) {
    showToast('自動レビュー起動エラー: ' + err.message, 'error');
  }
}

async function retryIntegrateCardApi(cardId) {
  const cid = String(cardId || '').trim();
  if (!cid) throw new Error('cardId is required');
  return api('/api/board/retry_integrate', 'POST', { cardId: cid });
}

async function archiveCardApi(cardId, abandonChange = false) {
  const cid = String(cardId || '').trim();
  if (!cid) throw new Error('cardId is required');
  return api('/api/board/archive', 'POST', {
    cardId: cid,
    abandonChange: Boolean(abandonChange)
  });
}

async function deleteCardApi(cardId, abandonChange, force) {
  const cid = String(cardId || '').trim();
  if (!cid) throw new Error('cardId is required');
  const payload = { cardId: cid };
  if (typeof abandonChange === 'boolean') {
    payload.abandonChange = abandonChange;
  }
  if (typeof force === 'boolean') {
    payload.force = force;
  }
  return api('/api/board/delete', 'POST', payload);
}

async function batchDeleteCardsApi({ cardIds, states, abandonChange, force } = {}) {
  const payload = {};
  if (Array.isArray(cardIds) && cardIds.length > 0) {
    payload.cardIds = cardIds.map(id => String(id || '').trim()).filter(Boolean);
  }
  if (Array.isArray(states) && states.length > 0) {
    payload.states = states.map(s => String(s || '').trim()).filter(Boolean);
  }
  if ((!payload.cardIds || payload.cardIds.length === 0) &&
      (!payload.states || payload.states.length === 0)) {
    throw new Error('cardIds or states is required');
  }
  if (typeof abandonChange === 'boolean') {
    payload.abandonChange = abandonChange;
  }
  if (typeof force === 'boolean') {
    payload.force = force;
  }
  return api('/api/board/batch_delete', 'POST', payload);
}

async function planSquashApi({ planDir, cardId, message }) {
  const payload = {};
  if (planDir && String(planDir).trim()) payload.planDir = String(planDir).trim();
  if (cardId && String(cardId).trim()) payload.cardId = String(cardId).trim();
  if (message && String(message).trim()) payload.message = String(message).trim();
  return api('/api/board/plan_squash', 'POST', payload);
}

function countWorkingCardsForPersona(personaId) {
  const pid = String(personaId || '');
  if (!pid || !Array.isArray(state.cards)) return 0;
  let count = 0;
  for (const c of state.cards) {
    const st = String(c.state || '').toLowerCase();
    if (st === 'in_progress' || st === 'running' || c.queued) {
      if (c.assigneePersonaId === pid || c.reviewerPersonaId === pid) {
        count += 1;
      }
    }
  }
  return count;
}

function currentChatStreamKey() {
  if (activeChatMode === 'group') return 'chat:group';
  if (!state.botMode) return 'chat:direct:mode_a';
  return 'chat:direct:' + (selectedPersonaId || 'default');
}

function renderAvatarInto(containerEl, persona) {
  if (!containerEl) return;
  containerEl.replaceChildren();
  const icon = persona && typeof persona.icon === 'string' ? persona.icon.trim() : '';
  if (icon && /^data:image\/(png|jpeg|webp|gif);base64,[A-Za-z0-9+/=]+$/i.test(icon)) {
    const img = document.createElement('img');
    img.src = icon;
    img.alt = (persona && (persona.displayName || persona.personaId)) || 'icon';
    containerEl.appendChild(img);
    return;
  }
  const preset = ICON_PRESETS.find(p => p.value === icon);
  if (preset) {
    containerEl.textContent = preset.glyph;
    return;
  }
  if (icon && /^[A-Za-z0-9]{1,4}$/.test(icon)) {
    containerEl.textContent = icon.toUpperCase();
    return;
  }
  const rawLabel = String((persona && (persona.displayName || persona.personaId)) || 'AG')
    .replace(/^@+/, '')
    .trim();
  const fallback = rawLabel ? rawLabel.slice(0, 2).toUpperCase() : 'AG';
  containerEl.textContent = fallback || 'AG';
}

function markTabUnread(tabKey) {
  if (!VALID_RIGHT_TABS.has(tabKey)) return;
  if (activeRightTab === tabKey) return;
  unreadRightTabs.add(tabKey);
  const dot = document.querySelector('.tab-unread-dot[data-dot="' + tabKey + '"]');
  if (dot) dot.classList.add('visible');
}

function clearTabUnread(tabKey) {
  unreadRightTabs.delete(tabKey);
  const dot = document.querySelector('.tab-unread-dot[data-dot="' + tabKey + '"]');
  if (dot) dot.classList.remove('visible');
}

function selectRightTab(tabKey) {
  if (tabKey === 'profiles') {
    if (typeof openSettingsDialog === 'function') {
      openSettingsDialog('profiles');
    }
    return;
  }
  const nextTab = VALID_RIGHT_TABS.has(tabKey) ? tabKey : 'kanban';
  activeRightTab = nextTab;
  clearTabUnread(nextTab);
  document.querySelectorAll('.rtab').forEach(btn => {
    const isAct = btn.getAttribute('data-rtab') === nextTab;
    btn.classList.toggle('active', isAct);
    btn.setAttribute('aria-selected', isAct ? 'true' : 'false');
  });
  document.querySelectorAll('.rtab-panel').forEach(panel => {
    const isAct = panel.id === 'rtab-panel-' + nextTab;
    panel.classList.toggle('hidden', !isAct);
    panel.classList.toggle('active', isAct);
  });

  if (nextTab === 'shared-board' && state.botMode && sharedBoardsStale) {
    refreshSharedBoards({ force: false });
  } else if (nextTab === 'growth' && state.botMode) {
    if (growthStatusStale) refreshGrowthStatus({ force: false });
    if (growthTimelineStale) refreshGrowthTimeline({ force: false });
    if (personaInspectorStale) inspectSelectedPersona({ force: false });
  }
}

function applyPaneVisibility() {
  const layout = document.getElementById('workbench-layout');
  const pLeft = document.getElementById('pane-left-bots');
  const pCenter = document.getElementById('pane-center-chat');
  const pRight = document.getElementById('pane-right-workspace');
  if (!layout || !pLeft || !pCenter || !pRight) return;

  const isAll = activePaneMode === 'all';
  layout.classList.toggle('single-pane', !isAll);
  pLeft.classList.toggle('hidden', !isAll && activePaneMode !== 'left');
  pCenter.classList.toggle('hidden', !isAll && activePaneMode !== 'center');
  pRight.classList.toggle('hidden', !isAll && activePaneMode !== 'right');

  document.querySelectorAll('#pane-tabs button').forEach(btn => {
    btn.classList.toggle('active', btn.getAttribute('data-pane') === activePaneMode);
  });
}

function getCacheState() {
  return {
    selectedPersonaId,
    loadedPersonaInspectorId,
    personaInspectorStale,
    growthTimelineStale,
    growthStatusStale,
    sharedBoardsStale,
    activeChatMode,
    activeRightTab,
    activeSettingsTab,
    permDrawerCollapsed
  };
}

function pushUnifiedLog(category, title, detail) {
  unifiedEventLogs.push({
    category,
    title: String(title || ''),
    detail: String(detail || ''),
    timestamp: formatTime(new Date())
  });
  if (unifiedEventLogs.length > 400) {
    unifiedEventLogs.shift();
  }
  if (typeof renderLogsTab === 'function') {
    renderLogsTab();
  }
}

async function openDiffViewerDialog(cardId, title) {
  const dlg = document.getElementById('diff-viewer-dialog');
  const titleEl = document.getElementById('diff-viewer-title');
  const conflictsEl = document.getElementById('diff-viewer-conflicts');
  const contentEl = document.getElementById('diff-viewer-content');
  if (!dlg || !contentEl) return;
  if (titleEl) titleEl.textContent = 'jj diff — ' + (title || cardId || 'workspace');
  if (conflictsEl) {
    conflictsEl.textContent = '';
    conflictsEl.classList.add('hidden');
  }
  contentEl.textContent = '差分を読み込み中...';
  if (typeof dlg.showModal === 'function' && !dlg.open) {
    dlg.showModal();
  }
  try {
    const res = await api('/api/diff', 'POST', cardId ? { taskId: cardId } : {});
    contentEl.textContent = (res && res.diff) ? res.diff : '(変更差分なし)';
    if (conflictsEl && res && Array.isArray(res.conflictedFiles) && res.conflictedFiles.length > 0) {
      conflictsEl.textContent = '競合ファイル: ' + res.conflictedFiles.join(', ');
      conflictsEl.classList.remove('hidden');
    }
  } catch (err) {
    contentEl.textContent = '差分読込エラー: ' + err.message;
  }
}

function renderAll() {
  if (typeof renderHeader === 'function') renderHeader();
  if (typeof renderPermissions === 'function') renderPermissions();
  if (typeof renderLeftBotList === 'function') renderLeftBotList();
  if (typeof renderCenterChat === 'function') renderCenterChat();
  if (typeof renderKanbanBoard === 'function') renderKanbanBoard();
  if (typeof renderSharedBoardTab === 'function') renderSharedBoardTab();
  if (typeof renderProfilesTab === 'function') renderProfilesTab();
  if (typeof renderGrowthTab === 'function') renderGrowthTab();
  if (typeof renderLogsTab === 'function') renderLogsTab();
  applyPaneVisibility();
}

async function refreshStateOnly() {
  try {
    state = await api('/api/state', 'GET');
    if (state.botMode && Array.isArray(state.personas) && state.personas.length > 0) {
      const exists = state.personas.some(p => p.personaId === selectedPersonaId);
      if (!exists) {
        selectedPersonaId = state.personas[0].personaId || 'default';
      }
    } else if (!state.botMode) {
      selectedPersonaId = 'mode_a';
    }
    groupChatRunning = Boolean(state.activeGroupChat);
    syncActiveReviewCardIdsFromState();
    renderAll();
  } catch (err) {
    console.error(err);
  }
}

function scheduleStateOnlyRefresh() {
  if (stateOnlyRefreshTimer !== null) {
    return stateOnlyRefreshPromise;
  }
  stateOnlyRefreshPromise = new Promise((resolve) => {
    stateOnlyRefreshTimer = setTimeout(async () => {
      stateOnlyRefreshTimer = null;
      try {
        await refreshStateOnly();
      } finally {
        resolve();
      }
    }, 0);
  });
  return stateOnlyRefreshPromise;
}

async function refresh() {
  await refreshStateOnly();
  if (typeof refreshActiveChatHistory === 'function') {
    await refreshActiveChatHistory();
  }
  if (state.botMode) {
    personaInspectorStale = true;
    growthTimelineStale = true;
    growthStatusStale = true;
    sharedBoardsStale = true;
    const tasks = [];
    if (typeof inspectSelectedPersona === 'function') {
      tasks.push(inspectSelectedPersona({ force: true }));
    }
    if (typeof refreshGrowthTimeline === 'function') {
      tasks.push(refreshGrowthTimeline({ force: true }));
    }
    if (typeof refreshGrowthStatus === 'function') {
      tasks.push(refreshGrowthStatus({ force: true }));
    }
    if (typeof refreshSharedBoards === 'function') {
      tasks.push(refreshSharedBoards({ force: true }));
    }
    await Promise.all(tasks);
  }
}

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

// Topbar, Unified Settings Dialog (4 Sections), Floating Permissions Drawer,
// and Left Pane Bot Profile List ([D-3301]..[D-3307]).

const VALID_SETTINGS_TABS = ['workspace', 'runtime', 'profiles', 'system'];
const THEME_STORAGE_KEY = 'tsuka_kanban_theme';
const VALID_THEMES = ['dark', 'light'];
let currentTheme = 'dark';

function normalizeTheme(raw) {
  return VALID_THEMES.includes(raw) ? raw : null;
}

function readStoredTheme() {
  try {
    return normalizeTheme(window.localStorage.getItem(THEME_STORAGE_KEY));
  } catch (_) {
    return null;
  }
}

function persistTheme(theme) {
  try {
    window.localStorage.setItem(THEME_STORAGE_KEY, theme);
    return true;
  } catch (_) {
    return false;
  }
}

function syncThemeRadios(theme) {
  const normalized = normalizeTheme(theme) || 'dark';
  const radios = document.querySelectorAll('input[name="theme-choice"]');
  radios.forEach(radio => {
    radio.checked = radio.value === normalized;
  });
}

function applyTheme(theme) {
  const next = normalizeTheme(theme) || 'dark';
  currentTheme = next;
  if (document.documentElement) {
    document.documentElement.setAttribute('data-theme', next);
  }
  syncThemeRadios(next);
  return next;
}

function setTheme(theme) {
  const next = applyTheme(theme);
  persistTheme(next);
  return next;
}

function initTheme() {
  const initial = readStoredTheme() || 'dark';
  return applyTheme(initial);
}

function getCurrentTheme() {
  return currentTheme;
}

function formatShortCwd(fullPath) {
  const raw = String(fullPath || '').trim();
  if (!raw) return '-';
  const parts = raw.replace(/\\/g, '/').split('/').filter(Boolean);
  if (parts.length <= 2) return raw;
  return '.../' + parts.slice(-2).join('/');
}

function renderHeader() {
  const s = state.session || {};
  const modeBadge = document.getElementById('mode-badge');
  if (modeBadge) {
    if (state.botMode) {
      modeBadge.textContent = state.needsBootstrap ? '初期設定' : 'Bot 接続中';
      modeBadge.className = 'mode-badge ' + (state.needsBootstrap ? 'bootstrap' : 'bot');
    } else {
      modeBadge.textContent = 'Mode A';
      modeBadge.className = 'mode-badge';
    }
  }

  const cwdPill = document.getElementById('cwd-display-pill');
  if (cwdPill) {
    const cwdVal = s.cwd || '-';
    cwdPill.textContent = 'cwd: ' + formatShortCwd(cwdVal);
    cwdPill.setAttribute('title', cwdVal + ' (クリックして設定を開く)');
  }

  const changePill = document.getElementById('change-pill');
  if (changePill) {
    changePill.textContent = 'change: ' + (s.jjChangeId || '-');
  }

  const botHomePill = document.getElementById('bothome-pill');
  if (botHomePill) {
    if (state.botMode && state.botHome) {
      botHomePill.textContent = 'Bot Home: ' + formatShortCwd(state.botHome);
      botHomePill.setAttribute('title', state.botHome + ' (クリックして設定を開く)');
    } else {
      botHomePill.textContent = 'Bot Home: 未接続';
      botHomePill.setAttribute('title', 'Bot Home 未接続 (クリックして設定を開く)');
    }
  }

  // Model selector inside #spanel-runtime ([D-1516], [D-3307])
  const modelSel = document.getElementById('session-model');
  const reasonBadge = document.getElementById('session-model-reason-badge');
  if (modelSel) {
    const models = Array.isArray(s.availableModels) ? s.availableModels : [];
    modelSel.replaceChildren();

    if (activeChatMode === 'group' && state.botMode) {
      modelSel.disabled = true;
      const grpOpt = document.createElement('option');
      grpOpt.value = '';
      grpOpt.textContent = 'グループチャット（各プロファイル設定モデルを使用）';
      modelSel.appendChild(grpOpt);
      modelSel.value = '';
      if (reasonBadge) {
        reasonBadge.textContent = '各プロファイル設定';
        reasonBadge.className = 'meta-pill model-reason-badge';
        reasonBadge.setAttribute('title', 'グループチャットでは各プロファイルの設定モデルを使用します');
      }
    } else {
      modelSel.disabled = false;
      const personas = Array.isArray(state.personas) ? state.personas : [];
      const activePersona = state.botMode
        ? (personas.find(p => p.personaId === selectedPersonaId) || personas[0] || null)
        : null;
      const fallbackInfo = resolveDefaultFallbackModelInfo();
      const baseModel = activePersona
        ? (activePersona.baseEffectiveModel || activePersona.effectiveModel || fallbackInfo.model)
        : fallbackInfo.model;
      const baseLayer = activePersona
        ? (activePersona.baseModelResolutionLayer || activePersona.modelResolutionLayer || activePersona.effectiveModelLayer || 'default_model')
        : ((s.modelResolutionLayer && s.modelResolutionLayer !== 'session_selected') ? s.modelResolutionLayer : 'default_model');
      const sessionSelected = activePersona
        ? (activePersona.sessionSelectedModel || null)
        : (s.sessionSelectedModel || null);
      const directLayer = activePersona
        ? (activePersona.directChatModelResolutionLayer || (sessionSelected ? 'session_selected' : baseLayer))
        : (s.modelResolutionLayer || (sessionSelected ? 'session_selected' : baseLayer));
      const policyWarn = activePersona ? (activePersona.modelPolicyWarning || null) : null;

      const autoOpt = document.createElement('option');
      autoOpt.value = 'default';
      autoOpt.textContent = '自動（プロファイル／起動設定: ' + baseModel + ' [' + formatLayerLabel(baseLayer) + ']）';
      modelSel.appendChild(autoOpt);

      const seenValues = new Set(['default']);
      for (const m of models) {
        const val = m.value || m.id || '';
        if (!val || seenValues.has(val)) continue;
        seenValues.add(val);
        const opt = document.createElement('option');
        opt.value = val;
        opt.textContent = m.name || val;
        modelSel.appendChild(opt);
      }
      if (sessionSelected && !seenValues.has(sessionSelected)) {
        const extraOpt = document.createElement('option');
        extraOpt.value = sessionSelected;
        extraOpt.textContent = sessionSelected;
        modelSel.appendChild(extraOpt);
      }
      modelSel.value = sessionSelected || 'default';

      if (reasonBadge) {
        reasonBadge.textContent = policyWarn ? 'ポリシー制限' : formatLayerLabel(directLayer);
        reasonBadge.className = 'meta-pill model-reason-badge' + (policyWarn ? ' is-warn' : '');
        reasonBadge.setAttribute('title', policyWarn || ('解決階層: ' + directLayer));
      }
    }

    // Sync profile datalist options
    const dl = document.getElementById('pf-model-datalist');
    if (dl) {
      dl.replaceChildren();
      for (const m of models) {
        const opt = document.createElement('option');
        opt.value = m.value || m.id || '';
        dl.appendChild(opt);
      }
    }
  }

  // 3-choice approval policy segmented control ([D-4205])
  const currentPolicy = normalizeApprovalPolicy(state.permissionPolicy, state.autoApprove);
  const decisionInfo = (state.decisionApproval && typeof state.decisionApproval === 'object')
    ? state.decisionApproval
    : { available: false, unavailableReason: null, model: null };
  const decisionAvailable = Boolean(decisionInfo.available);
  const policyButtons = [
    { id: 'approval-mode-interactive', policy: 'interactive' },
    { id: 'approval-mode-decision', policy: 'decision' },
    { id: 'approval-mode-allow-once', policy: 'allow_once' }
  ];
  for (const item of policyButtons) {
    const btn = document.getElementById(item.id);
    if (!btn) continue;
    const isSelected = currentPolicy === item.policy;
    btn.setAttribute('aria-checked', isSelected ? 'true' : 'false');
    btn.classList.toggle('is-selected', isSelected);
    if (item.policy === 'decision') {
      btn.disabled = !decisionAvailable;
      btn.setAttribute('aria-disabled', decisionAvailable ? 'false' : 'true');
    }
  }
  const approvalHint = document.getElementById('approval-mode-hint');
  if (approvalHint) {
    if (!decisionAvailable) {
      approvalHint.textContent = 'AI判定を利用するには .agent_os/models.json に "decision" を設定してください';
    } else if (currentPolicy === 'decision') {
      const modelLabel = decisionInfo.model ? (' (' + decisionInfo.model + ')') : '';
      approvalHint.textContent = 'AI判定承認有効' + modelLabel + ' — 判定不能・不確実時は手動承認へフォールバックします';
    } else if (currentPolicy === 'allow_once') {
      approvalHint.textContent = '全自動承認 (allow_once) — すべてのツール実行を確認なしで許可します';
    } else {
      const modelHint = decisionInfo.model ? ('（AI判定モデル利用可能: ' + decisionInfo.model + '）') : '';
      approvalHint.textContent = '手動承認 — ツール実行ごとに確認プロンプトを表示します' + modelHint;
    }
  }

  // Topbar runtime summary pill button ([D-3307].3, [D-4205]: zero layout shift)
  const limitsBtn = document.getElementById('btn-runtime-limits');
  if (limitsBtn) {
    const rs = state.runtimeSettings || {};
    const chatMax = rs.chatMaxStepsPerTurn || 64;
    const kanbanMax = rs.kanbanMaxStepsPerTurn || 200;
    const policyLabel = currentPolicy === 'decision'
      ? 'AI判定承認'
      : (currentPolicy === 'allow_once' ? '全自動承認' : '手動承認');
    limitsBtn.textContent = policyLabel + ' · 上限 ' + formatNumber(chatMax) + ' / ' + formatNumber(kanbanMax);
  }

  // Reasoning effort selector ([D-1012])
  const effortSel = document.getElementById('session-reasoning-effort');
  if (effortSel) {
    const efforts = Array.isArray(s.availableReasoningEfforts) && s.availableReasoningEfforts.length > 0
      ? s.availableReasoningEfforts
      : [
          { value: 'default', name: 'Default' },
          { value: 'off', name: 'Off' },
          { value: 'low', name: 'Low' },
          { value: 'medium', name: 'Medium' },
          { value: 'high', name: 'High' },
          { value: 'max', name: 'Max' }
        ];
    const currentEffort = s.currentReasoningEffort || 'default';
    effortSel.replaceChildren();
    for (const ef of efforts) {
      const opt = document.createElement('option');
      opt.value = ef.value || '';
      opt.textContent = ef.name || ef.value || '';
      effortSel.appendChild(opt);
    }
    effortSel.value = currentEffort;
  }

  if (typeof renderChatStreamIndicator === 'function') {
    renderChatStreamIndicator();
  }
}

function normalizeApprovalPolicy(rawPolicy, autoApproveFlag) {
  const normalized = String(rawPolicy || '').trim().toLowerCase();
  if (normalized === 'decision') return 'decision';
  if (normalized === 'allow_once' || normalized === 'allow_always') return 'allow_once';
  if (normalized === 'interactive') return 'interactive';
  return autoApproveFlag ? 'allow_once' : 'interactive';
}

async function setApprovalPolicy(nextPolicy) {
  const normalized = normalizeApprovalPolicy(nextPolicy, false);
  if (normalized === 'decision') {
    const decisionInfo = (state.decisionApproval && typeof state.decisionApproval === 'object')
      ? state.decisionApproval
      : { available: false };
    if (!decisionInfo.available) {
      showToast('AI判定を利用するには .agent_os/models.json に "decision" を設定してください', 'error');
      renderHeader();
      return;
    }
  }
  try {
    const res = await api('/api/permissions/policy', 'POST', { policy: normalized });
    state.permissionPolicy = res.permissionPolicy || normalized;
    state.autoApprove = Boolean(res.autoApprove);
    if (res.decisionApproval && typeof res.decisionApproval === 'object') {
      state.decisionApproval = res.decisionApproval;
    }
    renderHeader();
    if (state.permissionPolicy === 'allow_once') {
      const resolved = typeof res.resolvedCount === 'number' ? res.resolvedCount : 0;
      showToast(
        resolved > 0
          ? ('全自動承認に切替（保留中 ' + formatNumber(resolved) + ' 件を即時承認しました）')
          : '全自動承認に切り替えました',
        'ok'
      );
    } else if (state.permissionPolicy === 'decision') {
      showToast('AI判定承認に切り替えました（判定不能時は手動承認へフォールバック）', 'ok');
    } else {
      showToast('手動承認モードに切り替えました', 'ok');
    }
    scheduleStateOnlyRefresh();
  } catch (err) {
    showToast('承認方式切替エラー: ' + err.message, 'error');
    renderHeader();
  }
}

function _syncRuntimeLimitsInputsFromState() {
  const rs = state.runtimeSettings || {};
  const chatInput = document.getElementById('input-chat-max-steps');
  const kanbanInput = document.getElementById('input-kanban-max-steps');
  const errEl = document.getElementById('runtime-limits-error');
  if (chatInput) chatInput.value = String(rs.chatMaxStepsPerTurn || 64);
  if (kanbanInput) kanbanInput.value = String(rs.kanbanMaxStepsPerTurn || 200);
  if (errEl) {
    errEl.textContent = '';
    errEl.classList.add('hidden');
  }
}

function _syncWorkspaceInputsFromState() {
  const cwdInput = document.getElementById('ws-cwd-input');
  const homeInput = document.getElementById('ws-bothome-input');
  const initJj = document.getElementById('ws-init-jj');
  const errEl = document.getElementById('ws-dialog-error');
  const recentEl = document.getElementById('ws-recent-list');

  if (cwdInput) cwdInput.value = (state.session && state.session.cwd) || '';
  if (homeInput) homeInput.value = state.botHome || '';
  if (initJj) initJj.checked = false;
  if (errEl) {
    errEl.textContent = '';
    errEl.classList.add('hidden');
  }

  if (recentEl) {
    recentEl.replaceChildren();
    const recents = Array.isArray(state.recentWorkspaces) ? state.recentWorkspaces : [];
    if (recents.length === 0) {
      const empty = document.createElement('span');
      empty.className = 'muted-text';
      empty.textContent = '(履歴なし)';
      recentEl.appendChild(empty);
    } else {
      for (const r of recents) {
        const pill = document.createElement('button');
        pill.type = 'button';
        pill.className = 'subtle small';
        pill.textContent = formatShortCwd(r);
        pill.setAttribute('title', r);
        pill.addEventListener('click', () => {
          if (cwdInput) cwdInput.value = r;
          browseWorkspacePath(r);
        });
        recentEl.appendChild(pill);
      }
    }
  }
}

async function openSettingsDialog(tabKey = 'workspace', options = {}) {
  const opts = (options && typeof options === 'object') ? options : {};
  const normalized = VALID_SETTINGS_TABS.includes(tabKey) ? tabKey : 'workspace';
  activeSettingsTab = normalized;

  for (const key of VALID_SETTINGS_TABS) {
    const navBtn = document.getElementById('snav-' + key);
    if (navBtn) {
      const isAct = key === normalized;
      navBtn.classList.toggle('active', isAct);
      navBtn.setAttribute('aria-selected', isAct ? 'true' : 'false');
    }
    const panel = document.getElementById('spanel-' + key);
    if (panel) {
      const isAct = key === normalized;
      panel.classList.toggle('hidden', !isAct);
      panel.classList.toggle('active', isAct);
    }
  }

  const wsErr = document.getElementById('ws-dialog-error');
  if (wsErr) {
    wsErr.textContent = '';
    wsErr.classList.add('hidden');
  }
  const rtErr = document.getElementById('runtime-limits-error');
  if (rtErr) {
    rtErr.textContent = '';
    rtErr.classList.add('hidden');
  }

  const dlg = document.getElementById('settings-dialog');
  if (dlg && typeof dlg.showModal === 'function' && !dlg.open) {
    dlg.showModal();
  }

  renderPermissions();

  if (normalized === 'workspace') {
    _syncWorkspaceInputsFromState();
    const target = opts.target === 'botHome' ? 'botHome' : 'cwd';
    setWsBrowserTarget(target);
    const startPath = (target === 'botHome' && state.botHome)
      ? state.botHome
      : ((state.session && state.session.cwd) || '');
    await browseWorkspacePath(startPath);
  } else if (normalized === 'runtime') {
    renderHeader();
    _syncRuntimeLimitsInputsFromState();
    syncThemeRadios(currentTheme);
  } else if (normalized === 'profiles') {
    if (opts.personaId) {
      await selectPersona(opts.personaId);
    }
    if (opts.newProfile === true) {
      if (typeof enterProfileNewMode === 'function') {
        enterProfileNewMode();
      }
    } else {
      if (state.botMode && typeof inspectSelectedPersona === 'function') {
        await inspectSelectedPersona({ force: false });
      }
      if (typeof renderProfilesTab === 'function') {
        renderProfilesTab();
      }
    }
  }
}

function openWorkspaceSwitchDialog(initialTarget) {
  return openSettingsDialog('workspace', { target: initialTarget || 'cwd' });
}

function openRuntimeLimitsDialog() {
  return openSettingsDialog('runtime');
}

async function saveRuntimeLimitsDialog() {
  const chatRaw = (document.getElementById('input-chat-max-steps')?.value || '').trim();
  const kanbanRaw = (document.getElementById('input-kanban-max-steps')?.value || '').trim();
  const errEl = document.getElementById('runtime-limits-error');
  const chatVal = Number(chatRaw);
  const kanbanVal = Number(kanbanRaw);

  if (!Number.isInteger(chatVal) || chatVal < 1 || chatVal > 1000 ||
      !Number.isInteger(kanbanVal) || kanbanVal < 1 || kanbanVal > 1000) {
    if (errEl) {
      errEl.textContent = '1〜1,000 の整数を入力してください。';
      errEl.classList.remove('hidden');
    }
    return;
  }

  if (errEl) {
    errEl.textContent = '';
    errEl.classList.add('hidden');
  }

  try {
    const res = await api('/api/settings/runtime', 'POST', {
      chatMaxStepsPerTurn: chatVal,
      kanbanMaxStepsPerTurn: kanbanVal
    });
    state.runtimeSettings = res;
    renderHeader();
    // Keep #settings-dialog open for continuous configuration; notify via top-layer popover toast ([D-3307].2).
    showToast(
      'ループ上限を保存しました (チャット: ' + formatNumber(chatVal) + ' / カンバン: ' + formatNumber(kanbanVal) + ')',
      'ok'
    );
  } catch (err) {
    if (errEl) {
      errEl.textContent = err.message;
      errEl.classList.remove('hidden');
    }
  }
}

function buildPermissionBox(perm) {
  const box = document.createElement('div');
  box.className = 'perm-box';

  const title = document.createElement('div');
  title.className = 'perm-title';
  const tc = perm.toolCall || {};
  const meta = perm.approvalMeta || {};
  const subPidPrefix = meta.childPid != null ? ('Subprocess PID ' + meta.childPid + ' — ') : '';
  title.textContent = subPidPrefix + 'ツール実行承認待ち: ' + (tc.title || tc.name || perm.requestId);
  box.appendChild(title);

  const reason = document.createElement('div');
  reason.className = 'perm-reason';
  const metaBits = [];
  if (perm.personaId) metaBits.push('@' + perm.personaId);
  if (perm.taskId) metaBits.push('card:' + perm.taskId);
  if (perm.contextId) metaBits.push(perm.contextId);
  reason.textContent = metaBits.join(' / ') || '承認が必要です';
  box.appendChild(reason);

  const actions = document.createElement('div');
  actions.className = 'card-actions';
  const options = Array.isArray(perm.options) && perm.options.length > 0
    ? perm.options
    : [
        { optionId: 'allow_once', name: '1回許可' },
        { optionId: 'allow_always', name: '常に許可' },
        { optionId: 'reject_once', name: '拒否' }
      ];
  for (const opt of options) {
    const btn = document.createElement('button');
    btn.type = 'button';
    btn.className = opt.optionId === 'reject_once' ? 'danger-ghost small' : 'subtle small';
    btn.textContent = opt.name || opt.optionId;
    btn.addEventListener('click', async () => {
      try {
        await api('/api/permissions/respond', 'POST', {
          requestId: perm.requestId,
          optionId: opt.optionId
        });
        showToast('承認応答を送信しました: ' + opt.optionId, 'ok');
        scheduleStateOnlyRefresh();
      } catch (err) {
        showToast('承認送信エラー: ' + err.message, 'error');
      }
    });
    actions.appendChild(btn);
  }
  box.appendChild(actions);
  return box;
}

function closeOpenDialogsAndExpandPermissions() {
  document.querySelectorAll('dialog.wb-dialog[open]').forEach(dlg => {
    if (typeof dlg.close === 'function') dlg.close();
  });
  permDrawerCollapsed = false;
  renderPermissions();
  const firstBtn = document.querySelector('#global-permissions button');
  if (firstBtn && typeof firstBtn.focus === 'function') {
    firstBtn.focus();
  }
}

function renderPermissions() {
  const perms = Array.isArray(state.pendingPermissions) ? state.pendingPermissions : [];
  if (perms.length > lastPendingPermCount) {
    permDrawerCollapsed = false;
  }
  if (perms.length === 0) {
    permDrawerCollapsed = false;
  }
  lastPendingPermCount = perms.length;

  const countStr = formatNumber(perms.length);

  const topbarBtn = document.getElementById('btn-topbar-permissions');
  const topbarCount = document.getElementById('topbar-perm-count');
  if (topbarCount) topbarCount.textContent = countStr;
  if (topbarBtn) topbarBtn.classList.toggle('hidden', perms.length === 0);

  const banner = document.getElementById('permission-banner');
  const titleEl = document.getElementById('perm-floating-title');
  const collapseBtn = document.getElementById('btn-perm-collapse');
  const bodyEl = document.getElementById('global-permissions') || banner;

  if (titleEl) {
    titleEl.textContent = '承認リクエスト (' + countStr + ')';
  }
  if (collapseBtn) {
    collapseBtn.textContent = permDrawerCollapsed ? '展開' : '最小化';
  }
  if (bodyEl) {
    bodyEl.replaceChildren();
    for (const p of perms) {
      bodyEl.appendChild(buildPermissionBox(p));
    }
  }
  if (banner) {
    banner.classList.toggle('visible', perms.length > 0);
    banner.classList.toggle('is-collapsed', perms.length > 0 && permDrawerCollapsed);
  }

  // Sync modal jump button in #settings-dialog and any other open dialog.wb-dialog ([D-3306].2)
  const settingsJumpBtn = document.getElementById('btn-settings-jump-perm');
  if (settingsJumpBtn) {
    settingsJumpBtn.textContent = '承認待ち ' + countStr + ' 件 — 閉じて確認';
    settingsJumpBtn.classList.toggle('hidden', perms.length === 0);
  }

  document.querySelectorAll('dialog.wb-dialog').forEach(dlg => {
    if (dlg.id === 'settings-dialog') return;
    let jumpBar = dlg.querySelector('.dialog-perm-jump');
    if (perms.length > 0 && dlg.open) {
      if (!jumpBar) {
        jumpBar = document.createElement('div');
        jumpBar.className = 'dialog-perm-jump';
        const msgSpan = document.createElement('span');
        msgSpan.className = 'dialog-perm-jump-label';
        const jumpBtn = document.createElement('button');
        jumpBtn.type = 'button';
        jumpBtn.className = 'warn-pill small';
        jumpBtn.textContent = '閉じて承認確認';
        jumpBtn.addEventListener('click', closeOpenDialogsAndExpandPermissions);
        jumpBar.appendChild(msgSpan);
        jumpBar.appendChild(jumpBtn);
        dlg.insertBefore(jumpBar, dlg.firstChild);
      }
      const lbl = jumpBar.querySelector('.dialog-perm-jump-label');
      if (lbl) lbl.textContent = '承認待ち ' + countStr + ' 件';
    } else if (jumpBar) {
      jumpBar.remove();
    }
  });
}

function getEffectivePersonasList() {
  if (state.botMode && Array.isArray(state.personas) && state.personas.length > 0) {
    return state.personas;
  }
  return [
    {
      personaId: 'mode_a',
      displayName: 'Default Agent',
      icon: 'preset:lead',
      effectiveModel: (state.session && state.session.currentModel) || ''
    }
  ];
}

function renderLeftBotList() {
  const listEl = document.getElementById('bot-list');
  if (!listEl) return;
  listEl.replaceChildren();

  const personas = getEffectivePersonasList();
  const newBtn = document.getElementById('btn-left-new-persona');
  if (newBtn) {
    newBtn.disabled = false;
    newBtn.title = '新規プロファイルを追加';
  }

  for (const p of personas) {
    const pid = p.personaId || 'default';
    const isSelected = pid === selectedPersonaId;
    const act = getPersonaActivity(pid);
    const workingCount = countWorkingCardsForPersona(pid);

    const item = document.createElement('div');
    item.className = 'bot-list-item' + (isSelected ? ' is-selected' : '');
    item.setAttribute('data-persona-id', pid);
    item.setAttribute('role', 'option');
    item.setAttribute('aria-selected', isSelected ? 'true' : 'false');
    item.addEventListener('click', () => {
      selectPersona(pid);
    });

    const topRow = document.createElement('div');
    topRow.className = 'bot-item-top';

    const avatar = document.createElement('span');
    avatar.className = 'avatar-chip';
    renderAvatarInto(avatar, p);
    topRow.appendChild(avatar);

    const metaWrap = document.createElement('div');
    metaWrap.className = 'bot-item-meta';

    const nameEl = document.createElement('div');
    nameEl.className = 'bot-item-name';
    nameEl.textContent = p.displayName || pid;
    metaWrap.appendChild(nameEl);

    const handleEl = document.createElement('div');
    handleEl.className = 'bot-item-handle';
    handleEl.textContent = '@' + pid;
    metaWrap.appendChild(handleEl);

    const baseModelText = p.baseEffectiveModel || p.effectiveModel || p.preferredModel || '';
    if (baseModelText) {
      const modelEl = document.createElement('div');
      modelEl.className = 'bot-item-model';
      const shortModel = baseModelText.includes('/') ? baseModelText.split('/').slice(1).join('/') : baseModelText;
      const layer = p.baseModelResolutionLayer || p.modelResolutionLayer || p.effectiveModelLayer || '';
      const layerTxt = p.modelPolicyWarning ? 'ポリシー制限' : (layer ? formatLayerLabel(layer) : '');
      modelEl.textContent = layerTxt ? (shortModel + ' · ' + layerTxt) : shortModel;
      modelEl.setAttribute('title', p.modelPolicyWarning ? (baseModelText + ' (' + p.modelPolicyWarning + ')') : baseModelText);
      metaWrap.appendChild(modelEl);
    }

    topRow.appendChild(metaWrap);

    const editBtn = document.createElement('button');
    editBtn.type = 'button';
    editBtn.className = 'ghost small bot-item-edit-btn';
    editBtn.textContent = '編集';
    editBtn.title = 'プロファイルを編集';
    editBtn.addEventListener('click', (ev) => {
      ev.stopPropagation();
      openSettingsDialog('profiles', { personaId: pid });
    });
    topRow.appendChild(editBtn);

    item.appendChild(topRow);

    // Dual independent indicator row: System 1 (Selected) + System 2 (Activity) — zero emojis ([D-3301])
    const indRow = document.createElement('div');
    indRow.className = 'bot-indicators-row';

    if (isSelected) {
      const selBadge = document.createElement('span');
      selBadge.className = 'selected-badge';
      selBadge.textContent = '選択中';
      indRow.appendChild(selBadge);
    }

    const activeToolsList = act.activeTools ? Array.from(act.activeTools.values()) : [];
    const activeSubproc = activeToolsList.find(t => t && t.isSubprocess);
    const activeTool = activeToolsList.length > 0 ? activeToolsList[activeToolsList.length - 1] : null;

    if (activeSubproc || (act.spawnedChildCount && act.spawnedChildCount > 0)) {
      const subBadge = document.createElement('span');
      subBadge.className = 'activity-pill activity-subprocess';
      const dot = document.createElement('span');
      dot.className = 'pulse-dot';
      subBadge.appendChild(dot);
      const subTitle = activeSubproc
        ? (activeSubproc.title || activeSubproc.syscallName || 'subprocess')
        : ('子プロセス (' + formatNumber(act.spawnedChildCount) + ')');
      subBadge.appendChild(document.createTextNode('サブプロセス: ' + String(subTitle).slice(0, 28)));
      indRow.appendChild(subBadge);
    } else if (activeTool) {
      const toolBadge = document.createElement('span');
      toolBadge.className = 'activity-pill activity-tool';
      const dot = document.createElement('span');
      dot.className = 'pulse-dot';
      toolBadge.appendChild(dot);
      toolBadge.appendChild(document.createTextNode('ツール: ' + String(activeTool.title || activeTool.syscallName || 'tool').slice(0, 28)));
      indRow.appendChild(toolBadge);
    }

    if (act.speaking) {
      const sp = document.createElement('span');
      sp.className = 'activity-pill activity-speaking';
      const dot = document.createElement('span');
      dot.className = 'pulse-dot';
      sp.appendChild(dot);
      sp.appendChild(document.createTextNode('応答中'));
      indRow.appendChild(sp);
    }

    if (act.checkingIntent) {
      const ch = document.createElement('span');
      ch.className = 'activity-pill activity-checking';
      const dot = document.createElement('span');
      dot.className = 'pulse-dot';
      ch.appendChild(dot);
      ch.appendChild(document.createTextNode('発言確認中'));
      indRow.appendChild(ch);
    }

    if (workingCount > 0) {
      const wk = document.createElement('span');
      wk.className = 'activity-pill activity-working tabular-nums';
      wk.textContent = '作業中 (' + formatNumber(workingCount) + ')';
      indRow.appendChild(wk);
    }

    if (act.reflecting) {
      const rf = document.createElement('span');
      rf.className = 'activity-pill activity-reflecting';
      rf.textContent = '学習中';
      indRow.appendChild(rf);
    }

    if (indRow.childNodes.length > 0) {
      item.appendChild(indRow);
    }

    listEl.appendChild(item);
  }
}

async function selectPersona(personaId) {
  const nextId = String(personaId || (state.botMode ? 'default' : 'mode_a'));
  const changed = nextId !== selectedPersonaId;
  selectedPersonaId = nextId;
  profileEditorIsNew = false;
  if (changed && selectedPersonaId !== loadedPersonaInspectorId) {
    personaInspectorStale = true;
  }

  renderHeader();
  renderLeftBotList();
  if (typeof renderCenterChat === 'function') {
    renderCenterChat();
  }
  if (activeChatMode === 'single' && typeof refreshActiveChatHistory === 'function') {
    await refreshActiveChatHistory();
  }

  const settingsDlg = document.getElementById('settings-dialog');
  const isProfilesSettingOpen = Boolean(settingsDlg && settingsDlg.open && activeSettingsTab === 'profiles');
  if (state.botMode && (isProfilesSettingOpen || activeRightTab === 'growth')) {
    if (typeof inspectSelectedPersona === 'function') {
      await inspectSelectedPersona({ force: false });
    }
    if (isProfilesSettingOpen && typeof renderProfilesTab === 'function') {
      renderProfilesTab();
    }
  }
}

// Workspace & Bot Home Switcher inside #spanel-workspace ([D-3307].2)

function setWsBrowserTarget(target) {
  wsBrowserTarget = target === 'botHome' ? 'botHome' : 'cwd';
  const label = document.getElementById('ws-browser-target-label');
  if (label) {
    label.textContent =
      wsBrowserTarget === 'botHome'
        ? 'フォルダブラウザ (botHome 選択中)'
        : 'フォルダブラウザ (cwd 選択中)';
  }
}

async function browseWorkspacePath(targetPath) {
  const browserEl = document.getElementById('ws-dir-browser');
  const pathEl = document.getElementById('ws-browser-path');
  const errEl = document.getElementById('ws-dialog-error');
  if (!browserEl) return;
  if (errEl) {
    errEl.textContent = '';
    errEl.classList.add('hidden');
  }
  try {
    const query = targetPath ? ('?path=' + encodeURIComponent(targetPath)) : '';
    const res = await api('/api/workspace/browse' + query, 'GET');
    wsBrowserCurrentPath = res.currentPath || '';
    wsBrowserParentPath = res.parentPath || null;
    if (pathEl) {
      pathEl.textContent = wsBrowserCurrentPath || '(ドライブ一覧)';
      pathEl.setAttribute('title', wsBrowserCurrentPath || '');
    }
    browserEl.replaceChildren();
    const entries = Array.isArray(res.entries) ? res.entries : [];
    if (entries.length === 0) {
      const empty = document.createElement('div');
      empty.className = 'muted-text';
      empty.style.padding = '8px 10px';
      empty.textContent = '(サブフォルダがありません)';
      browserEl.appendChild(empty);
      return;
    }
    for (const entry of entries) {
      const row = document.createElement('div');
      row.className = 'dir-entry';

      const nameSpan = document.createElement('span');
      nameSpan.textContent = entry.name || entry.path;
      row.appendChild(nameSpan);

      const badges = document.createElement('span');
      badges.className = 'badge-row';
      if (entry.isJjRepo) {
        const b = document.createElement('span');
        b.className = 'badge ok';
        b.textContent = '.jj';
        badges.appendChild(b);
      }
      if (entry.hasBotSoul) {
        const b = document.createElement('span');
        b.className = 'badge accent';
        b.textContent = 'SOUL.md';
        badges.appendChild(b);
      }
      if (entry.isGitRepo && !entry.isJjRepo) {
        const b = document.createElement('span');
        b.className = 'badge';
        b.textContent = '.git';
        badges.appendChild(b);
      }
      const pickBtn = document.createElement('button');
      pickBtn.type = 'button';
      pickBtn.className = 'subtle small';
      pickBtn.textContent = '選択';
      pickBtn.addEventListener('click', (ev) => {
        ev.stopPropagation();
        if (wsBrowserTarget === 'botHome') {
          const inp = document.getElementById('ws-bothome-input');
          if (inp) inp.value = entry.path;
        } else {
          const inp = document.getElementById('ws-cwd-input');
          if (inp) inp.value = entry.path;
        }
      });
      badges.appendChild(pickBtn);
      row.appendChild(badges);

      row.addEventListener('click', () => {
        browseWorkspacePath(entry.path);
      });
      browserEl.appendChild(row);
    }
  } catch (err) {
    if (errEl) {
      errEl.textContent = 'フォルダ参照エラー: ' + err.message;
      errEl.classList.remove('hidden');
    }
  }
}

async function submitWorkspaceSwitch() {
  const dlg = document.getElementById('settings-dialog');
  const cwdVal = (document.getElementById('ws-cwd-input')?.value || '').trim();
  const homeVal = (document.getElementById('ws-bothome-input')?.value || '').trim();
  const initJj = Boolean(document.getElementById('ws-init-jj')?.checked);
  const errEl = document.getElementById('ws-dialog-error');

  if (errEl) {
    errEl.textContent = '';
    errEl.classList.add('hidden');
  }

  const payload = { initJjIfMissing: initJj };
  if (cwdVal) payload.cwd = cwdVal;
  if (homeVal) payload.botHome = homeVal;

  try {
    await api('/api/workspace/switch', 'POST', payload);
    if (dlg && dlg.open) dlg.close();
    showToast('プロジェクト / Bot フォルダを切り替えました', 'ok');
    timelinesByStreamKey.clear();
    streamingBubbleByKey.clear();
    await refresh();
  } catch (err) {
    if (errEl) {
      errEl.textContent = err.message;
      errEl.classList.remove('hidden');
    }
  }
}

// Center Pane: 1-on-1 / Group Chat, Permanent 28px Activity Status Footer,
// Stream Isolation, and Inline Task Notification Cards ([D-3301]..[D-3307]).

function setChatMode(mode) {
  activeChatMode = mode === 'group' ? 'group' : 'single';
  const pane = document.getElementById('pane-center-chat');
  if (pane) pane.setAttribute('data-chat-mode', activeChatMode);

  const tabSingle = document.getElementById('tab-chat-single');
  const tabGroup = document.getElementById('tab-chat-group');
  if (tabSingle) {
    tabSingle.classList.toggle('active', activeChatMode === 'single');
    tabSingle.setAttribute('aria-selected', activeChatMode === 'single' ? 'true' : 'false');
  }
  if (tabGroup) {
    tabGroup.classList.toggle('active', activeChatMode === 'group');
    tabGroup.setAttribute('aria-selected', activeChatMode === 'group' ? 'true' : 'false');
  }

  if (typeof renderHeader === 'function') renderHeader();
  renderCenterChat();
  refreshActiveChatHistory();
}

function getOrCreateTimeline(streamKey) {
  let list = timelinesByStreamKey.get(streamKey);
  if (!list) {
    list = [];
    timelinesByStreamKey.set(streamKey, list);
  }
  return list;
}

async function refreshActiveChatHistory() {
  if (activeChatMode === 'group' && !state.botMode) {
    renderCenterChat();
    return;
  }
  const streamKey = currentChatStreamKey();
  try {
    const query = activeChatMode === 'group'
      ? '?mode=group&limit=200'
      : ('?mode=single&personaId=' + encodeURIComponent(selectedPersonaId || 'default') + '&limit=200');
    const res = await api('/api/chat/history' + query, 'GET');
    const entries = Array.isArray(res.entries) ? res.entries : [];
    timelinesByStreamKey.set(streamKey, entries);
    if (typeof res.isGroupActive === 'boolean') {
      groupChatRunning = res.isGroupActive;
    }
    renderCenterChat();
  } catch (err) {
    console.error('Failed to load chat history:', err);
  }
}

function isNonChatContextId(contextId) {
  const ctx = String(contextId || '');
  return (
    ctx.startsWith('card:') ||
    ctx.startsWith('retro:') ||
    ctx.startsWith('consult:') ||
    ctx.startsWith('task:') ||
    ctx.startsWith('conference:')
  );
}

function resolveChatStreamKeyFromEvent(contextId, personaId) {
  const ctx = String(contextId || '');
  if (isNonChatContextId(ctx)) return null;
  if (ctx === 'chat:group') return 'chat:group';
  if (ctx.startsWith('chat:direct:')) return ctx;
  if (!state.botMode) return 'chat:direct:mode_a';
  const pid = String(personaId || selectedPersonaId || 'default');
  return 'chat:direct:' + pid;
}

function extractCardIdFromContext(contextId) {
  const ctx = String(contextId || '');
  if (!ctx.startsWith('card:')) return '';
  let rest = ctx.slice('card:'.length);
  if (rest.endsWith(':review')) {
    rest = rest.slice(0, -':review'.length);
  }
  return rest;
}

function appendSessionChatChunk(msg) {
  const update = msg && msg.params && msg.params.update;
  if (!update) return;
  const updMeta = (update._meta && typeof update._meta === 'object') ? update._meta : {};
  const actor = updMeta['fm_agent_os/actor'] || msg.actor || {};
  const toolMeta = updMeta['fm_agent_os/tool'] || {};
  const ctx = actor.contextId || msg.contextId || '';
  const pid = actor.personaId || msg.personaId || (state.botMode ? 'default' : 'mode_a');

  if (update.sessionUpdate === 'tool_call' || update.sessionUpdate === 'tool_call_update') {
    const toolCallId = String(update.toolCallId || update.id || update.title || update.name || 'tool');
    const title = String(update.title || update.name || toolMeta.syscallName || toolCallId);
    const syscallName = String(toolMeta.syscallName || '');
    const isSubprocess =
      toolMeta.isSubprocess === true ||
      syscallName === 'sys_spawn' ||
      syscallName === 'sys_wait' ||
      /^(Spawn|Wait for children)\b/i.test(title);
    const status = String(update.status || '').toLowerCase();
    const act = getPersonaActivity(pid);
    act.lastContextId = ctx;
    const cardId = extractCardIdFromContext(ctx);

    if (update.sessionUpdate === 'tool_call') {
      const toolInfo = {
        title,
        kind: String(update.kind || ''),
        syscallName,
        isSubprocess,
        contextId: ctx
      };
      act.activeTools.set(toolCallId, toolInfo);
      if (syscallName === 'sys_spawn') {
        act.spawnedChildCount = (act.spawnedChildCount || 0) + 1;
      }
      if (cardId) {
        let cardMap = activeToolsByCardId.get(cardId);
        if (!cardMap) {
          cardMap = new Map();
          activeToolsByCardId.set(cardId, cardMap);
        }
        cardMap.set(toolCallId, toolInfo);
      }
    } else if (status === 'completed' || status === 'failed') {
      act.activeTools.delete(toolCallId);
      if (syscallName === 'sys_wait' || (syscallName === 'sys_spawn' && status === 'failed')) {
        act.spawnedChildCount = 0;
      }
      if (cardId && activeToolsByCardId.has(cardId)) {
        const cardMap = activeToolsByCardId.get(cardId);
        cardMap.delete(toolCallId);
        if (cardMap.size === 0) activeToolsByCardId.delete(cardId);
      }
    } else if (status === 'in_progress' || status === 'pending') {
      const existing = act.activeTools.get(toolCallId) || {
        title,
        kind: String(update.kind || ''),
        syscallName,
        isSubprocess,
        contextId: ctx
      };
      existing.title = title || existing.title;
      act.activeTools.set(toolCallId, existing);
      if (cardId) {
        let cardMap = activeToolsByCardId.get(cardId);
        if (!cardMap) {
          cardMap = new Map();
          activeToolsByCardId.set(cardId, cardMap);
        }
        cardMap.set(toolCallId, existing);
      }
    }

    const statusLabel = status ? (' [' + status + ']') : '';
    pushUnifiedLog('tool', '@' + pid + ' ' + title + statusLabel, ctx);
    renderLeftBotList();
    renderChatStreamIndicator();
    if (cardId && typeof renderKanbanBoard === 'function') {
      renderKanbanBoard();
    }
    return;
  }

  if (update.sessionUpdate !== 'agent_message_chunk') return;
  if (isNonChatContextId(ctx)) return;

  const text = (update.content && update.content.text) || '';
  if (!text) return;

  const streamKey = resolveChatStreamKeyFromEvent(ctx, pid);
  if (!streamKey) return;

  const act = getPersonaActivity(pid);
  act.speaking = true;
  act.checkingIntent = false;
  renderLeftBotList();
  renderChatStreamIndicator();

  const list = getOrCreateTimeline(streamKey);
  const bubbleKey = streamKey + '::' + pid;
  let activeEntry = streamingBubbleByKey.get(bubbleKey);
  if (!activeEntry) {
    activeEntry = {
      entryId: 'stream_' + Date.now() + '_' + Math.random().toString(36).slice(2, 6),
      streamContextId: streamKey,
      kind: 'bot_message',
      personaId: pid,
      displayName: pid,
      text: '',
      timestampUtc: new Date().toISOString(),
      _streaming: true
    };
    list.push(activeEntry);
    streamingBubbleByKey.set(bubbleKey, activeEntry);
  }
  activeEntry.text += text;

  if (streamKey === currentChatStreamKey()) {
    renderCenterChat();
  }
}

function handleChatEvent(msg) {
  const eventKind = msg.eventKind || (msg.params && msg.params.eventKind) || '';
  const payload = msg.params || msg;

  if (eventKind === 'speaking_state') {
    const speakingState = String(payload.activity || payload.state || 'idle');
    const botTurns = typeof payload.botTurnCount === 'number'
      ? payload.botTurnCount
      : payload.botTurnsExecuted;
    const streamCtx = String(payload.streamContextId || payload.contextId || '');
    if (typeof botTurns === 'number') {
      groupTurnCurrent = botTurns;
    }
    if (typeof payload.maxBotTurns === 'number') {
      groupTurnMax = payload.maxBotTurns;
    }

    // IMPORTANT ([D-1517]): check !payload.personaId BEFORE falling back to 'default'.
    if (!payload.personaId) {
      if (speakingState === 'idle') {
        clearAllGroupChatActivity();
      } else if (streamCtx === 'chat:group') {
        groupChatRunning = true;
        state.activeGroupChat = true;
      }
      renderLeftBotList();
      renderCenterChat();
      return;
    }

    const pid = String(payload.personaId);
    const act = getPersonaActivity(pid);
    act.lastContextId = streamCtx;
    if (speakingState === 'speaking') {
      for (const other of activityByPersona.values()) {
        other.checkingIntent = false;
      }
      act.speaking = true;
      act.checkingIntent = false;
    } else if (speakingState === 'checking_intent') {
      act.checkingIntent = true;
      act.speaking = false;
    } else {
      clearPersonaChatActivity(pid);
    }
    if (streamCtx === 'chat:group') {
      groupChatRunning = speakingState !== 'idle';
      state.activeGroupChat = groupChatRunning;
    }
    renderLeftBotList();
    renderCenterChat();
    return;
  }

  if (eventKind === 'group_round_finished') {
    const botTurns = typeof payload.botTurnCount === 'number'
      ? payload.botTurnCount
      : payload.botTurnsExecuted;
    if (typeof botTurns === 'number') {
      groupTurnCurrent = botTurns;
    }
    clearAllGroupChatActivity();
    streamingBubbleByKey.clear();
    renderLeftBotList();
    renderCenterChat();
    return;
  }

  if (eventKind === 'message_appended' || eventKind === 'task_notification') {
    const entry = payload.entry || payload;
    const streamKey = entry.streamContextId || payload.streamContextId;
    if (!streamKey || isNonChatContextId(streamKey)) return;

    const pid = entry.personaId || 'default';
    const bubbleKey = streamKey + '::' + pid;
    const list = getOrCreateTimeline(streamKey);

    if (entry.kind === 'bot_message' && streamingBubbleByKey.has(bubbleKey)) {
      const streamingEntry = streamingBubbleByKey.get(bubbleKey);
      const idx = list.indexOf(streamingEntry);
      streamingBubbleByKey.delete(bubbleKey);
      if (idx >= 0) {
        list[idx] = entry;
      } else {
        list.push(entry);
      }
      clearPersonaChatActivity(pid);
      renderLeftBotList();
    } else {
      const existsIdx = entry.entryId
        ? list.findIndex(e => e.entryId === entry.entryId)
        : -1;
      if (existsIdx >= 0) {
        list[existsIdx] = entry;
      } else {
        list.push(entry);
      }
      if (entry.kind === 'bot_message') {
        clearPersonaChatActivity(pid);
        renderLeftBotList();
      }
    }

    if (streamKey === currentChatStreamKey()) {
      renderCenterChat();
    }
  }
}

function findNextReadyCard() {
  const cards = Array.isArray(state.cards) ? state.cards.slice() : [];
  cards.sort(compareCardsByPriority);
  return cards.find(c => canonicalLaneForCard(c, state.pendingPermissions) === 'ready') || null;
}

function buildTaskNotificationCardEl(entry) {
  const meta = entry.metadata || {};
  const cardId = meta.cardId || meta.taskId || '';
  const toState = String(meta.toState || meta.rawState || '').toLowerCase();
  const title = meta.cardTitle || meta.title || cardId || 'タスク通知';

  const cardEl = document.createElement('div');
  let stateCls = '';
  if (toState === 'done') stateCls = ' state-done';
  else if (toState === 'review') stateCls = ' state-review';
  else if (toState === 'failed' || toState === 'conflict') stateCls = ' state-failed';
  else if (toState === 'needs_input' || toState === 'blocked') stateCls = ' state-blocked';
  cardEl.className = 'chat-task-notify-card' + stateCls;

  const head = document.createElement('div');
  head.className = 'notify-header';

  const titleStrong = document.createElement('strong');
  titleStrong.textContent = '[' + cardId + '] ' + title;
  head.appendChild(titleStrong);

  const badge = document.createElement('span');
  badge.className = 'badge ' + (
    toState === 'done' ? 'ok' :
    toState === 'review' ? 'accent' :
    toState === 'failed' ? 'failed' :
    toState === 'conflict' ? 'conflict' : 'needs-input'
  );
  badge.textContent = toState.toUpperCase().replace('_', ' ') || 'UPDATE';
  head.appendChild(badge);
  cardEl.appendChild(head);

  const body = document.createElement('div');
  body.className = 'msg-body';
  body.textContent = entry.text || '';
  cardEl.appendChild(body);

  if (meta.reviewComment && String(meta.reviewComment).trim()) {
    const quoteEl = document.createElement('blockquote');
    quoteEl.className = 'notify-review-quote';
    quoteEl.textContent = String(meta.reviewComment);
    cardEl.appendChild(quoteEl);
  }

  const infoParts = [];
  if (meta.assigneePersonaId) infoParts.push('担当: @' + meta.assigneePersonaId);
  if (Array.isArray(meta.implementedByPersonaIds) && meta.implementedByPersonaIds.length > 0) {
    infoParts.push('実装関与: ' + meta.implementedByPersonaIds.map(id => '@' + id).join(', '));
  }
  if (infoParts.length > 0) {
    const infoEl = document.createElement('div');
    infoEl.className = 'muted-text';
    infoEl.textContent = infoParts.join(' / ');
    cardEl.appendChild(infoEl);
  }

  // Inline needs_input form inside notification card (secondary subtle buttons only, zero emojis [D-3301], [D-3304])
  if (toState === 'needs_input') {
    const liveCard = (state.cards || []).find(c => cardIdOf(c) === cardId);
    const pendingInput = meta.pendingInput || (liveCard && liveCard.pendingInput) || {};
    const escalationReason = meta.escalationReason || pendingInput.escalationReason || '';
    const isStepLimit = escalationReason === 'STEP_LIMIT_REACHED';
    const liveState = liveCard ? String(liveCard.rawState || liveCard.state || '').toLowerCase() : 'needs_input';
    const stillNeedsInput = !liveCard || liveState === 'needs_input';

    const formWrap = document.createElement('div');
    formWrap.className = 'notify-inline-form';

    if (isStepLimit && cardId) {
      const contRow = document.createElement('div');
      contRow.className = 'card-actions';
      const contBtn = document.createElement('button');
      contBtn.type = 'button';
      contBtn.className = 'subtle small btn-continue-paused';
      contBtn.textContent = stillNeedsInput ? '続けて' : '再開済み';
      contBtn.disabled = !stillNeedsInput || continuingCardIds.has(cardId);
      contBtn.addEventListener('click', async () => {
        contBtn.disabled = true;
        await continuePausedCard(cardId);
      });
      contRow.appendChild(contBtn);
      formWrap.appendChild(contRow);
    }

    if (pendingInput.question) {
      const qEl = document.createElement('div');
      qEl.className = 'card-title';
      qEl.textContent = '質問: ' + pendingInput.question;
      formWrap.appendChild(qEl);
    }

    const ansInput = document.createElement('input');
    ansInput.type = 'text';
    ansInput.placeholder = '回答を入力して再開...';
    formWrap.appendChild(ansInput);

    if (Array.isArray(pendingInput.options) && pendingInput.options.length > 0) {
      const optRow = document.createElement('div');
      optRow.className = 'card-actions';
      for (const opt of pendingInput.options) {
        const optBtn = document.createElement('button');
        optBtn.type = 'button';
        optBtn.className = 'subtle small';
        optBtn.textContent = String(opt);
        optBtn.addEventListener('click', () => {
          ansInput.value = String(opt);
        });
        optRow.appendChild(optBtn);
      }
      formWrap.appendChild(optRow);
    }

    const ansBtn = document.createElement('button');
    ansBtn.type = 'button';
    ansBtn.className = 'subtle small';
    ansBtn.textContent = '回答して再開';
    ansBtn.addEventListener('click', async () => {
      const val = ansInput.value.trim();
      if (!val) {
        showToast('回答を入力してください', 'error');
        return;
      }
      try {
        await api('/api/board/answer', 'POST', { cardId, answerText: val });
        showToast('回答を送信してタスクを再開しました', 'ok');
        scheduleStateOnlyRefresh();
      } catch (err) {
        showToast('回答送信エラー: ' + err.message, 'error');
      }
    });
    formWrap.appendChild(ansBtn);
    cardEl.appendChild(formWrap);
  }

  // Action buttons row (secondary subtle buttons only so #chat-send-btn remains the sole .primary)
  const actions = document.createElement('div');
  actions.className = 'card-actions';

  if (cardId) {
    const diffBtn = document.createElement('button');
    diffBtn.type = 'button';
    diffBtn.className = 'subtle small';
    diffBtn.textContent = '差分 (jj diff)';
    diffBtn.addEventListener('click', () => openDiffViewerDialog(cardId, title));
    actions.appendChild(diffBtn);
  }

  if (toState === 'review' && cardId) {
    const approveBtn = document.createElement('button');
    approveBtn.type = 'button';
    approveBtn.className = 'subtle small';
    approveBtn.textContent = '承認して完了';
    approveBtn.addEventListener('click', async () => {
      try {
        await api('/api/board/transition', 'POST', {
          cardId,
          toState: 'done',
          actorType: 'human'
        });
        showToast('カードを承認して完了しました', 'ok');
        scheduleStateOnlyRefresh();
      } catch (err) {
        showToast('承認エラー: ' + err.message, 'error');
      }
    });
    actions.appendChild(approveBtn);

    const reworkWrap = document.createElement('div');
    reworkWrap.className = 'chat-controls hidden';
    const rwInput = document.createElement('input');
    rwInput.type = 'text';
    rwInput.placeholder = '差し戻し理由 (必須)...';
    const rwSubmit = document.createElement('button');
    rwSubmit.type = 'button';
    rwSubmit.className = 'subtle small';
    rwSubmit.textContent = '差し戻し確定';
    rwSubmit.addEventListener('click', async () => {
      const comment = rwInput.value.trim();
      if (!comment) {
        showToast('差し戻し理由を入力してください', 'error');
        return;
      }
      try {
        await api('/api/board/transition', 'POST', {
          cardId,
          toState: 'in_progress',
          comment,
          actorType: 'human'
        });
        showToast('カードを差し戻しました', 'ok');
        reworkWrap.classList.add('hidden');
        scheduleStateOnlyRefresh();
      } catch (err) {
        showToast('差し戻しエラー: ' + err.message, 'error');
      }
    });
    reworkWrap.appendChild(rwInput);
    reworkWrap.appendChild(rwSubmit);

    const rwToggle = document.createElement('button');
    rwToggle.type = 'button';
    rwToggle.className = 'subtle small';
    rwToggle.textContent = '差し戻し';
    rwToggle.addEventListener('click', () => {
      reworkWrap.classList.toggle('hidden');
    });
    actions.appendChild(rwToggle);
    cardEl.appendChild(actions);
    cardEl.appendChild(reworkWrap);
    return cardEl;
  }

  if (toState === 'done') {
    const nextReady = findNextReadyCard();
    if (nextReady) {
      const nextBtn = document.createElement('button');
      nextBtn.type = 'button';
      nextBtn.className = 'subtle small';
      nextBtn.textContent = '次の Ready タスクを開始 (' + nextReady.title + ')';
      nextBtn.addEventListener('click', async () => {
        if (state.botMode) {
          await startOrResumeCard(nextReady);
        } else {
          try {
            await api('/api/board/transition', 'POST', {
              cardId: cardIdOf(nextReady),
              toState: 'ready',
              actorType: 'human',
              originChatContextId: currentChatStreamKey(),
              originPersonaId: selectedPersonaId
            });
            showToast('次の Ready タスクを開始しました', 'ok');
            scheduleStateOnlyRefresh();
          } catch (err) {
            const mapped = resolveBoardActionErrorMessage(err, { cardId: cardIdOf(nextReady) });
            showKanbanErrorBanner(mapped);
            showToast('タスク開始エラー: ' + mapped, 'error');
          }
        }
      });
      actions.appendChild(nextBtn);
    }
  }

  cardEl.appendChild(actions);
  return cardEl;
}

function renderCenterChat() {
  const pane = document.getElementById('pane-center-chat');
  if (pane) pane.setAttribute('data-chat-mode', activeChatMode);

  const badge = document.getElementById('chat-stream-badge');
  if (badge) {
    badge.textContent = activeChatMode === 'group' ? 'グループ' : '1対1';
    badge.classList.add('hidden');
  }

  const singleBar = document.getElementById('single-chat-header');
  const groupControls = document.getElementById('group-controls-bar');
  const modeANotice = document.getElementById('chat-mode-a-notice');
  const bootBanner = document.getElementById('bootstrap-banner');

  if (bootBanner) {
    bootBanner.classList.toggle('visible', Boolean(state.botMode && state.needsBootstrap));
  }

  const personas = getEffectivePersonasList();
  const selectedPersona = personas.find(p => p.personaId === selectedPersonaId) || personas[0];

  if (singleBar) singleBar.classList.toggle('hidden', activeChatMode !== 'single');
  if (groupControls) groupControls.classList.toggle('hidden', activeChatMode !== 'group' || !state.botMode);
  if (modeANotice) modeANotice.classList.toggle('hidden', !(activeChatMode === 'group' && !state.botMode));
  const newSessionBtn = document.getElementById('btn-chat-new-session');
  if (newSessionBtn) {
    const blocked = activeChatMode === 'group' && !state.botMode;
    newSessionBtn.disabled = blocked;
    newSessionBtn.title = blocked
      ? 'グループチャットには Bot フォルダの接続が必要です'
      : '現在の会話履歴とセッション文脈をリセットして新しいセッションを開始';
  }

  if (activeChatMode === 'single' && selectedPersona) {
    renderAvatarInto(document.getElementById('single-chat-target-avatar'), selectedPersona);
    const nameEl = document.getElementById('single-chat-target-name');
    if (nameEl) nameEl.textContent = selectedPersona.displayName || selectedPersona.personaId;
    const metaEl = document.getElementById('single-chat-target-meta');
    if (metaEl) {
      const s = state.session || {};
      const modelTxt = selectedPersona.directChatEffectiveModel || selectedPersona.effectiveModel || s.currentModel || '-';
      const layer = selectedPersona.directChatModelResolutionLayer || selectedPersona.modelResolutionLayer || selectedPersona.effectiveModelLayer || '';
      const layerLabel = selectedPersona.modelPolicyWarning ? 'ポリシー制限' : (layer ? formatLayerLabel(layer) : '');
      const layerSuffix = layerLabel ? (' [' + layerLabel + ']') : '';
      const effortTxt = s.currentReasoningEffort || 'default';
      const summary = '@' + selectedPersona.personaId + ' · ' + modelTxt + layerSuffix + ' · Effort: ' + effortTxt;
      metaEl.textContent = summary;
      metaEl.setAttribute('title', summary + ' (クリックして設定を開く)');
    }
  }

  renderChatStreamIndicator();

  const counterEl = document.getElementById('group-turn-counter');
  if (counterEl) {
    const maxInput = document.getElementById('group-max-turns');
    const maxVal = maxInput ? (parseInt(maxInput.value, 10) || groupTurnMax) : groupTurnMax;
    counterEl.textContent = '発言 ' + formatRatio(groupTurnCurrent, maxVal) + (groupChatRunning ? ' (議論中)' : '');
  }

  const streamEl = document.getElementById('chat-stream');
  if (!streamEl) return;
  streamEl.replaceChildren();

  const entries = getOrCreateTimeline(currentChatStreamKey());
  if (entries.length === 0) {
    const empty = document.createElement('div');
    empty.className = 'muted-text';
    empty.textContent = activeChatMode === 'group'
      ? 'グループチャット履歴はまだありません。@personaId メンションまたは全体への議題を送信して議論を開始してください。'
      : '会話履歴はまだありません。メッセージを送信してください。';
    streamEl.appendChild(empty);
    return;
  }

  for (const entry of entries) {
    if (entry.kind === 'task_notification') {
      streamEl.appendChild(buildTaskNotificationCardEl(entry));
      continue;
    }
    const item = document.createElement('div');
    const isUser = entry.kind === 'user_message';
    const isSys = entry.kind === 'system_notice';
    item.className = 'msg-item ' + (isUser ? 'user' : (isSys ? 'system' : 'bot'));

    const head = document.createElement('div');
    head.className = 'msg-head';
    const who = document.createElement('strong');
    who.textContent = isUser
      ? 'あなた'
      : (isSys ? 'システム' : ((entry.displayName || entry.personaId || 'Bot') + (entry.personaId ? ' (@' + entry.personaId + ')' : '')));
    head.appendChild(who);

    if (entry.timestampUtc) {
      const ts = document.createElement('span');
      ts.className = 'tabular-nums';
      ts.textContent = formatTime(entry.timestampUtc);
      ts.setAttribute('title', formatDateTime(entry.timestampUtc));
      head.appendChild(ts);
    }
    item.appendChild(head);

    const body = document.createElement('div');
    body.className = 'msg-body';
    body.textContent = entry.text || '';
    item.appendChild(body);
    if (entry.metadata && Array.isArray(entry.metadata.images) && entry.metadata.images.length > 0) {
      item.appendChild(buildChatImageMetaChips(entry.metadata.images));
    }
    streamEl.appendChild(item);
  }
  streamEl.scrollTop = streamEl.scrollHeight;
}

function renderChatStreamIndicator() {
  const bar = document.getElementById('chat-activity-bar');
  if (!bar) return;
  // Permanent 28px status footer: NEVER hide #chat-activity-bar ([D-3306].4).
  bar.classList.remove('hidden');

  let statusEl = document.getElementById('chat-activity-status');
  let modelBtn = document.getElementById('btn-chat-model-shortcut');
  if (!statusEl) {
    statusEl = document.createElement('span');
    statusEl.id = 'chat-activity-status';
    statusEl.className = 'chat-activity-status';
    bar.appendChild(statusEl);
  }
  if (!modelBtn) {
    modelBtn = document.createElement('button');
    modelBtn.id = 'btn-chat-model-shortcut';
    modelBtn.type = 'button';
    modelBtn.className = 'ghost small chat-model-shortcut tabular-nums';
    bar.appendChild(modelBtn);
  }

  const activeItems = [];
  const personas = getEffectivePersonasList();
  for (const p of personas) {
    const pid = p.personaId || 'default';
    if (activeChatMode === 'single' && pid !== (state.botMode ? selectedPersonaId : 'mode_a')) {
      continue;
    }
    const act = getPersonaActivity(pid);
    const chatTools = act.activeTools
      ? Array.from(act.activeTools.values()).filter(t => !t || !String(t.contextId || '').startsWith('card:'))
      : [];
    const subproc = chatTools.find(t => t && t.isSubprocess);
    const tool = chatTools.length > 0 ? chatTools[chatTools.length - 1] : null;

    if (subproc || (act.spawnedChildCount && act.spawnedChildCount > 0)) {
      const label = subproc ? (subproc.title || subproc.syscallName || 'subprocess') : 'subprocess';
      activeItems.push('@' + pid + ' サブプロセス実行中: ' + label);
    } else if (tool) {
      activeItems.push('@' + pid + ' ツール実行中: ' + (tool.title || tool.syscallName || 'tool'));
    } else if (act.speaking) {
      activeItems.push('@' + pid + ' 応答中');
    } else if (act.checkingIntent) {
      activeItems.push('@' + pid + ' 発言確認中');
    }
  }

  const maxInput = document.getElementById('group-max-turns');
  const maxVal = maxInput ? (parseInt(maxInput.value, 10) || groupTurnMax) : groupTurnMax;
  if (activeItems.length > 0) {
    const turnSuffix = activeChatMode === 'group'
      ? (' (発言 ' + formatRatio(groupTurnCurrent, maxVal) + ')')
      : '';
    statusEl.textContent = activeItems.join(' · ') + turnSuffix;
  } else if (activeChatMode === 'group' && groupChatRunning) {
    statusEl.textContent = '議論進行中 (発言 ' + formatRatio(groupTurnCurrent, maxVal) + ')';
  } else {
    statusEl.textContent = '待機中';
  }

  // Sync current effective model display on #btn-chat-model-shortcut
  if (activeChatMode === 'group' && state.botMode) {
    modelBtn.textContent = '各プロファイル設定';
    modelBtn.setAttribute('title', 'グループチャット（各プロファイル設定モデルを使用） — クリックして設定を開く');
  } else {
    const s = state.session || {};
    const targetPid = state.botMode ? selectedPersonaId : 'mode_a';
    const activePersona = personas.find(p => p.personaId === targetPid) || personas[0] || null;
    const fallbackInfo = typeof resolveDefaultFallbackModelInfo === 'function'
      ? resolveDefaultFallbackModelInfo()
      : { model: s.currentModel || '-', reasonLabel: '既定' };
    const rawModel = (activePersona && (
      activePersona.directChatEffectiveModel ||
      activePersona.sessionSelectedModel ||
      activePersona.baseEffectiveModel ||
      activePersona.effectiveModel
    )) || s.sessionSelectedModel || s.currentModel || fallbackInfo.model || '-';
    const shortModel = rawModel.includes('/') ? rawModel.split('/').slice(1).join('/') : rawModel;
    const rawLayer = (activePersona && (
      activePersona.directChatModelResolutionLayer ||
      (activePersona.sessionSelectedModel ? 'session_selected' : (
        activePersona.baseModelResolutionLayer ||
        activePersona.modelResolutionLayer ||
        activePersona.effectiveModelLayer
      ))
    )) || s.modelResolutionLayer || 'default_model';
    const layerLabel = (activePersona && activePersona.modelPolicyWarning)
      ? 'ポリシー制限'
      : formatLayerLabel(rawLayer);
    modelBtn.textContent = shortModel + ' · ' + layerLabel;
    modelBtn.setAttribute('title', rawModel + ' (' + layerLabel + ') — クリックして設定を開く');
  }
}

function buildChatImageMetaChips(images) {
  const row = document.createElement('div');
  row.className = 'chat-attachment-chips';
  const countChip = document.createElement('span');
  countChip.className = 'chat-attachment-chip tabular-nums';
  countChip.textContent = '画像 ' + formatNumber(images.length) + ' 枚';
  row.appendChild(countChip);
  for (const img of images) {
    const chip = document.createElement('span');
    chip.className = 'chat-attachment-chip tabular-nums';
    const parts = [];
    if (img && img.mimeType) parts.push(String(img.mimeType));
    if (img && typeof img.width === 'number' && typeof img.height === 'number') {
      parts.push(img.width + 'x' + img.height);
    }
    if (img && typeof img.byteLength === 'number') {
      parts.push('(' + formatBytes(img.byteLength) + ')');
    }
    chip.textContent = parts.join(' ');
    row.appendChild(chip);
  }
  return row;
}

function updateChatAttachmentNote() {
  const note = document.getElementById('chat-attachment-note');
  if (!note) return;
  const count = pendingChatAttachments.length;
  note.textContent = count > 0 ? (formatNumber(count) + ' 枚添付中') : '';
}

function renderChatAttachmentPreview() {
  const preview = document.getElementById('chat-attachment-preview');
  if (!preview) return;
  preview.replaceChildren();
  if (pendingChatAttachments.length === 0) {
    preview.classList.add('hidden');
    updateChatAttachmentNote();
    return;
  }
  preview.classList.remove('hidden');
  for (const attachment of pendingChatAttachments) {
    const item = document.createElement('div');
    item.className = 'chat-attachment-item';
    const dataUrl = String(attachment.dataUrl || '');
    if (/^data:image\/(png|jpeg|webp);base64,[A-Za-z0-9+/=]+$/.test(dataUrl)) {
      const thumb = document.createElement('img');
      thumb.className = 'chat-attachment-thumb';
      thumb.src = dataUrl;
      thumb.alt = attachment.name;
      item.appendChild(thumb);
    }
    const label = document.createElement('span');
    label.className = 'muted-text tabular-nums';
    label.textContent = attachment.name + ' (' + formatBytes(attachment.size) + ')';
    item.appendChild(label);
    const removeBtn = document.createElement('button');
    removeBtn.type = 'button';
    removeBtn.className = 'chat-attachment-remove';
    removeBtn.textContent = '×';
    removeBtn.addEventListener('click', () => {
      const idx = pendingChatAttachments.findIndex(a => a.key === attachment.key);
      if (idx >= 0) {
        pendingChatAttachments.splice(idx, 1);
      }
      renderChatAttachmentPreview();
    });
    item.appendChild(removeBtn);
    preview.appendChild(item);
  }
  updateChatAttachmentNote();
}

function clearChatAttachments() {
  pendingChatAttachments.length = 0;
  renderChatAttachmentPreview();
}

function addChatAttachmentFiles(fileList) {
  if (!fileList || fileList.length === 0) return;
  let keySeq = Date.now();
  for (const file of Array.from(fileList)) {
    const name = String((file && file.name) || 'image');
    if (pendingChatAttachments.length + pendingChatAttachmentReadCount >= CHAT_ATTACHMENT_MAX_COUNT) {
      showToast('画像は最大 ' + formatNumber(CHAT_ATTACHMENT_MAX_COUNT) + ' 枚まで添付できます', 'error');
      break;
    }
    const mimeType = resolveChatAttachmentMimeType(file);
    if (!mimeType) {
      showToast('未対応の画像形式です（PNG / JPEG / WebP のみ）: ' + name, 'error');
      continue;
    }
    const size = typeof file.size === 'number' ? file.size : 0;
    if (size > CHAT_ATTACHMENT_MAX_BYTES) {
      showToast('画像は 1 枚 ' + formatBytes(CHAT_ATTACHMENT_MAX_BYTES) + ' 以下にしてください: ' + name, 'error');
      continue;
    }
    if (size === 0) {
      showToast('空のファイルは添付できません: ' + name, 'error');
      continue;
    }
    const confirmedBytes = pendingChatAttachments.reduce((sum, a) => sum + a.size, 0);
    if (confirmedBytes + pendingChatAttachmentReadBytes + size > CHAT_ATTACHMENT_MAX_TOTAL_BYTES) {
      showToast('添付画像の合計は ' + formatBytes(CHAT_ATTACHMENT_MAX_TOTAL_BYTES) + ' 以下にしてください: ' + name, 'error');
      continue;
    }
    pendingChatAttachmentReadCount += 1;
    pendingChatAttachmentReadBytes += size;
    keySeq += 1;
    const key = 'att_' + keySeq;
    const reader = new FileReader();
    reader.addEventListener('load', () => {
      pendingChatAttachmentReadCount = Math.max(0, pendingChatAttachmentReadCount - 1);
      pendingChatAttachmentReadBytes = Math.max(0, pendingChatAttachmentReadBytes - size);
      const rawDataUrl = String(reader.result || '');
      const comma = rawDataUrl.indexOf(',');
      const base64 = comma >= 0 ? rawDataUrl.slice(comma + 1) : '';
      if (!/^[A-Za-z0-9+/=]+$/.test(base64)) {
        showToast('画像の読み込みに失敗しました: ' + name, 'error');
        return;
      }
      if (pendingChatAttachments.length >= CHAT_ATTACHMENT_MAX_COUNT) {
        showToast('画像は最大 ' + formatNumber(CHAT_ATTACHMENT_MAX_COUNT) + ' 枚まで添付できます', 'error');
        return;
      }
      const confirmedAfter = pendingChatAttachments.reduce((sum, a) => sum + a.size, 0);
      if (confirmedAfter + size > CHAT_ATTACHMENT_MAX_TOTAL_BYTES) {
        showToast('添付画像の合計は ' + formatBytes(CHAT_ATTACHMENT_MAX_TOTAL_BYTES) + ' 以下にしてください: ' + name, 'error');
        return;
      }
      pendingChatAttachments.push({
        key,
        name,
        size,
        mimeType,
        dataUrl: 'data:' + mimeType + ';base64,' + base64
      });
      renderChatAttachmentPreview();
    });
    reader.addEventListener('error', () => {
      pendingChatAttachmentReadCount = Math.max(0, pendingChatAttachmentReadCount - 1);
      pendingChatAttachmentReadBytes = Math.max(0, pendingChatAttachmentReadBytes - size);
      showToast('画像の読み込みに失敗しました: ' + name, 'error');
    });
    reader.readAsDataURL(file);
  }
}

async function startNewChatSession() {
  if (activeChatMode === 'group' && !state.botMode) {
    showToast('グループチャットには Bot フォルダの接続が必要です', 'error');
    return;
  }
  const ok = window.confirm(
    '現在の会話履歴とセッション文脈をリセットして新しいセッションを開始します。よろしいですか？'
  );
  if (!ok) return;

  const btn = document.getElementById('btn-chat-new-session');
  if (btn) btn.disabled = true;
  const mode = activeChatMode === 'group' ? 'group' : 'single';
  const targetPid = state.botMode ? (selectedPersonaId || 'default') : 'mode_a';
  const payload = { mode };
  if (mode === 'single' && state.botMode) payload.personaId = targetPid;
  try {
    await api('/api/chat/new_session', 'POST', payload);
    if (mode === 'group') {
      timelinesByStreamKey.delete('chat:group');
      clearBubblesForStreamPrefix('chat:group::');
      clearAllGroupChatActivity();
      groupChatRunning = false;
      groupTurnCurrent = 0;
      state.activeGroupChat = false;
    } else {
      const streamKey = currentChatStreamKey();
      timelinesByStreamKey.delete(streamKey);
      clearBubblesForStreamPrefix(streamKey + '::');
      clearPersonaChatActivity(targetPid);
    }
    renderLeftBotList();
    renderCenterChat();
    await refreshActiveChatHistory();
    scheduleStateOnlyRefresh();
    showToast('新しいセッションを開始しました', 'ok');
  } catch (err) {
    if (err && (err.reason === 'CHAT_PROMPT_ACTIVE' || err.reason === 'GROUP_CHAT_ALREADY_ACTIVE')) {
      showToast('実行中のため新しいセッションを開始できません。先にキャンセルしてください', 'error');
    } else {
      showToast('新しいセッション開始エラー: ' + ((err && err.message) || String(err)), 'error');
    }
  } finally {
    renderCenterChat();
  }
}

async function submitChatMessage() {
  const input = document.getElementById('chat-input');
  if (!input) return;
  const message = input.value.trim();
  const attachments = pendingChatAttachments.slice();
  if (!message && attachments.length === 0) return;
  const images = attachments.map(a => ({
    mimeType: a.mimeType,
    data: a.dataUrl.slice(a.dataUrl.indexOf(',') + 1)
  }));

  if (activeChatMode === 'group') {
    if (!state.botMode) {
      showToast('グループチャットには Bot フォルダの接続が必要です', 'error');
      openSettingsDialog('workspace', { target: 'botHome' });
      return;
    }
    const maxInput = document.getElementById('group-max-turns');
    const maxTurns = Math.min(30, Math.max(1, parseInt(maxInput?.value || '6', 10) || 6));
    const protocolSelect = document.getElementById('group-protocol');
    const protocol = (protocolSelect && protocolSelect.value) ? String(protocolSelect.value) : 'brainstorm';
    groupTurnMax = maxTurns;
    groupTurnCurrent = 0;
    const interrupt = groupChatRunning;
    groupChatRunning = true;
    renderCenterChat();
    try {
      const payload = {
        message,
        protocol,
        maxBotTurns: maxTurns,
        defaultResponderPersonaId: selectedPersonaId || 'default',
        interrupt
      };
      if (images.length) payload.images = images;
      const res = await api('/api/chat/group/send', 'POST', payload);
      input.value = '';
      clearChatAttachments();
      groupTurnCurrent = typeof res.botTurnsExecuted === 'number' ? res.botTurnsExecuted : groupTurnCurrent;
      const usedProtocol = res.protocol || protocol;
      showToast('グループ議論終了 [' + usedProtocol + ']: ' + (res.stopReason || 'done'), 'ok');
    } catch (err) {
      showToast('グループチャットエラー: ' + err.message, 'error');
    } finally {
      renderChatAttachmentPreview();
      groupChatRunning = false;
      await refreshActiveChatHistory();
    }
    return;
  }

  // Single chat
  const targetPid = state.botMode ? (selectedPersonaId || 'default') : 'mode_a';
  const ctxId = state.botMode ? ('chat:direct:' + targetPid) : 'chat:direct:mode_a';
  const streamKey = currentChatStreamKey();
  const list = getOrCreateTimeline(streamKey);
  const localEntryId = 'local_u_' + Date.now();
  list.push({
    entryId: localEntryId,
    streamContextId: streamKey,
    kind: 'user_message',
    text: message || ('[画像 ' + formatNumber(attachments.length) + ' 枚]'),
    timestampUtc: new Date().toISOString()
  });
  const act = getPersonaActivity(targetPid);
  act.speaking = true;
  renderLeftBotList();
  renderCenterChat();

  try {
    const payload = {
      message,
      targetPersonaId: state.botMode ? targetPid : undefined,
      contextId: ctxId
    };
    if (images.length) payload.images = images;
    await api('/api/chat/send', 'POST', payload);
    input.value = '';
    clearChatAttachments();
  } catch (err) {
    showToast('チャット送信エラー: ' + err.message, 'error');
    const idx = list.findIndex(e => e.entryId === localEntryId);
    if (idx >= 0) {
      list.splice(idx, 1);
    }
    renderChatAttachmentPreview();
    renderCenterChat();
  } finally {
    clearPersonaChatActivity(targetPid);
    streamingBubbleByKey.delete(streamKey + '::' + targetPid);
    renderLeftBotList();
    renderChatStreamIndicator();
    await refreshActiveChatHistory();
    scheduleStateOnlyRefresh();
  }
}

// Right Pane Tab 1: Horizontal 6-Column Kanban Board, Card Editor Dialog,
// Plan Squash Pre-Close Deadlock Guard, and Task Decomposition Preview ([D-3301]..[D-3307]).

let draggedCardId = '';
let pendingSquashTarget = null;
let pendingDeleteTarget = null;
let kanbanBulkMode = false;
const selectedBulkCardIds = new Set();

function getVisibleFilteredCards() {
  return (Array.isArray(state.cards) ? state.cards : [])
    .filter(matchesWorkspaceFilter)
    .filter(matchesExceptionFilter)
    .slice()
    .sort(compareCardsByPriority);
}

function updateBulkDeleteControls() {
  const bulkBtn = document.getElementById('btn-kanban-bulk-mode');
  const delSelBtn = document.getElementById('btn-kanban-delete-selected');
  const visibleIds = new Set(getVisibleFilteredCards().map(c => cardIdOf(c)));
  for (const id of Array.from(selectedBulkCardIds)) {
    if (!visibleIds.has(id)) selectedBulkCardIds.delete(id);
  }
  if (bulkBtn) {
    bulkBtn.setAttribute('aria-pressed', kanbanBulkMode ? 'true' : 'false');
    bulkBtn.textContent = kanbanBulkMode ? '一括整理を終了' : '一括整理';
    bulkBtn.className = 'subtle small';
  }
  if (delSelBtn) {
    delSelBtn.className = 'danger-ghost small tabular-nums' + (!kanbanBulkMode ? ' hidden' : '');
    delSelBtn.disabled = selectedBulkCardIds.size === 0;
    delSelBtn.textContent = '選択削除 (' + formatNumber(selectedBulkCardIds.size) + ')';
  }
}

function toggleKanbanBulkMode(forceState) {
  kanbanBulkMode = typeof forceState === 'boolean' ? forceState : !kanbanBulkMode;
  if (!kanbanBulkMode) {
    selectedBulkCardIds.clear();
  }
  updateBulkDeleteControls();
  renderKanbanBoard();
}

function populateCardEditorDropdowns(selectedDependsOnIds = []) {
  const personas = getEffectivePersonasList();
  const s = state.session || {};
  const models = Array.isArray(s.availableModels) ? s.availableModels : [];
  const efforts = Array.isArray(s.availableReasoningEfforts) && s.availableReasoningEfforts.length > 0
    ? s.availableReasoningEfforts
    : [
        { value: 'off', name: 'Off' },
        { value: 'low', name: 'Low' },
        { value: 'medium', name: 'Medium' },
        { value: 'high', name: 'High' },
        { value: 'max', name: 'Max' }
      ];

  const assigneeSel = document.getElementById('ce-assignee');
  const reviewerSel = document.getElementById('ce-reviewer');
  for (const sel of [assigneeSel, reviewerSel]) {
    if (!sel) continue;
    sel.replaceChildren();
    const blank = document.createElement('option');
    blank.value = '';
    blank.textContent = '(未指定 / 自動)';
    sel.appendChild(blank);
    for (const p of personas) {
      if (p.personaId === 'mode_a') continue;
      const opt = document.createElement('option');
      opt.value = p.personaId;
      opt.textContent = (p.displayName || p.personaId) + ' (@' + p.personaId + ')';
      sel.appendChild(opt);
    }
  }

  const parentSel = document.getElementById('ce-parent');
  if (parentSel) {
    parentSel.replaceChildren();
    const noneOpt = document.createElement('option');
    noneOpt.value = '';
    noneOpt.textContent = '(なし — ルートカード)';
    parentSel.appendChild(noneOpt);
    for (const c of (state.cards || [])) {
      const cid = cardIdOf(c);
      if (!cid || cid === editingCardId) continue;
      const opt = document.createElement('option');
      opt.value = cid;
      opt.textContent = cid + ': ' + (c.title || '');
      parentSel.appendChild(opt);
    }
  }

  const depListEl = document.getElementById('ce-depends-on-list');
  if (depListEl) {
    depListEl.replaceChildren();
    const selectedSet = new Set(
      Array.isArray(selectedDependsOnIds)
        ? selectedDependsOnIds.map(id => String(id).trim()).filter(Boolean)
        : []
    );
    const candidates = (state.cards || []).filter(c => {
      const cid = cardIdOf(c);
      return Boolean(cid) && cid !== editingCardId;
    });
    if (candidates.length === 0) {
      const empty = document.createElement('span');
      empty.className = 'muted-text';
      empty.textContent = '(選択可能な他カードがありません)';
      depListEl.appendChild(empty);
    } else {
      for (const c of candidates) {
        const cid = cardIdOf(c);
        const lbl = document.createElement('label');
        lbl.className = 'dep-checkbox-item';
        const cb = document.createElement('input');
        cb.type = 'checkbox';
        cb.value = cid;
        cb.checked = selectedSet.has(cid);
        lbl.appendChild(cb);
        lbl.appendChild(
          document.createTextNode(
            cid + ': ' + (c.title || cid) + ' [' + (c.state || 'backlog') + ']'
          )
        );
        depListEl.appendChild(lbl);
      }
    }
  }

  const modelSel = document.getElementById('ce-model');
  if (modelSel) {
    modelSel.replaceChildren();
    const defOpt = document.createElement('option');
    defOpt.value = '';
    defOpt.textContent = '未指定（担当プロファイルの設定モデルを使用）';
    modelSel.appendChild(defOpt);
    for (const m of models) {
      const opt = document.createElement('option');
      opt.value = m.value || m.id || '';
      opt.textContent = m.name || m.value || m.id || '';
      modelSel.appendChild(opt);
    }
  }

  const effortSel = document.getElementById('ce-reasoning-effort');
  if (effortSel) {
    effortSel.replaceChildren();
    const defOpt = document.createElement('option');
    defOpt.value = '';
    defOpt.textContent = '(プロファイル / セッション既定)';
    effortSel.appendChild(defOpt);
    for (const ef of efforts) {
      if (ef.value === 'default') continue;
      const opt = document.createElement('option');
      opt.value = ef.value || '';
      opt.textContent = ef.name || ef.value || '';
      effortSel.appendChild(opt);
    }
  }
}

function getBlockedReasonBadge(card) {
  const st = String((card && (card.rawState || card.state)) || '').toLowerCase();
  if (isStepLimitPausedCard(card)) {
    return { label: 'ループ上限一時停止（継続可能）', cls: 'step-limit' };
  }
  if (st === 'needs_input') return { label: 'NEEDS INPUT', cls: 'needs-input' };
  if (st === 'conflict' || (card && card.hasConflicts)) return { label: 'CONFLICT', cls: 'conflict' };
  if (st === 'failed') return { label: 'FAILED', cls: 'failed' };
  if (st === 'blocked') return { label: 'BLOCKED', cls: 'blocked' };
  return null;
}

function formatDiscussionEventKind(kind) {
  switch (String(kind || '').trim()) {
    case 'review_approved':
      return '承認';
    case 'review_rework':
      return '差し戻し';
    case 'review_findings_pending':
      return '自動レビュー所見';
    case 'review_error':
      return '自動レビューエラー';
    case 'step_limit_paused':
      return 'ループ上限一時停止';
    case 'step_limit_resumed':
      return '継続再開';
    case 'implementation_completed':
      return '実装完了';
    case 'human_comment':
      return 'コメント';
    case 'integration_started':
      return '本流統合開始';
    case 'integrated':
      return '本流統合完了';
    case 'integration_skipped_empty':
      return '変更なし統合完了';
    case 'integration_conflict':
      return '本流統合競合';
    case 'integration_failed':
      return '本流統合失敗';
    case 'plan_finalized':
      return 'プラン確定';
    case 'plan_finalizer_failed':
      return 'プラン確定失敗';
    case 'workspace_archived':
      return 'WS回収済み';
    case 'dependency_ready_promoted':
      return '依存解除→Ready昇格';
    case 'plan_squashed':
      return 'プラン一括Squash';
    default:
      return String(kind || '更新');
  }
}

function getSelectedDependsOnCardIds() {
  const depListEl = document.getElementById('ce-depends-on-list');
  if (!depListEl) return [];
  const selected = [];
  depListEl.querySelectorAll('input[type="checkbox"]').forEach(cb => {
    if (cb.checked && cb.value) selected.push(String(cb.value).trim());
  });
  return selected;
}

function getReviewStatusInfo(card) {
  const cid = cardIdOf(card);
  const st = String((card && (card.rawState || card.state)) || '').toLowerCase();
  if (st !== 'review') return null;

  const log = Array.isArray(card.discussionLog) ? card.discussionLog : [];
  const latestEntry = log.length > 0 ? log[log.length - 1] : null;
  const latestComment = latestEntry && latestEntry.message ? String(latestEntry.message).trim() : '';
  const diag = String(card.diagnosticReason || '');

  if (activeReviewCardIds.has(cid)) {
    return {
      label: '自動レビュー実行中 (@' + (card.reviewerPersonaId || 'reviewer') + ')',
      cls: 'accent',
      isRunning: true,
      hasFindings: false,
      latestComment
    };
  }
  if (!card.reviewerPersonaId) {
    return {
      label: '人間レビュー待ち',
      cls: 'subtle',
      isRunning: false,
      hasFindings: false,
      latestComment
    };
  }
  const latestKind = latestEntry ? String(latestEntry.eventKind || '') : '';
  if (diag === 'AUTO_REVIEW_ERROR' || latestKind === 'review_error') {
    return {
      label: '自動レビュー要確認',
      cls: 'failed',
      isRunning: false,
      hasFindings: true,
      latestComment
    };
  }
  if (diag.startsWith('AUTO_REVIEW_') || latestKind === 'review_findings_pending') {
    return {
      label: '自動レビュー所見あり・人間確認待ち',
      cls: 'needs-input',
      isRunning: false,
      hasFindings: true,
      latestComment
    };
  }
  return {
    label: '自動レビュー待機中 (@' + card.reviewerPersonaId + ')',
    cls: 'subtle',
    isRunning: false,
    hasFindings: false,
    latestComment
  };
}

function updateCardEditorEffectiveModelsPreview() {
  const previewEl = document.getElementById('ce-effective-models-preview');
  if (!previewEl) return;
  previewEl.replaceChildren();
  const assignedModel = (document.getElementById('ce-model')?.value || '').trim();
  const assigneePersonaId = (document.getElementById('ce-assignee')?.value || '').trim();
  const reviewerPersonaId = (document.getElementById('ce-reviewer')?.value || '').trim();
  const predicted = resolvePredictedCardModels({
    assignedModel,
    assigneePersonaId,
    reviewerPersonaId
  });

  const execRow = document.createElement('div');
  execRow.className = 'preview-model-row';
  const execLbl = document.createElement('strong');
  execLbl.textContent = '実行予定モデル: ';
  execRow.appendChild(execLbl);
  execRow.appendChild(document.createTextNode(predicted.executor.model + ' '));
  const execBadge = document.createElement('span');
  execBadge.className = 'badge' + (predicted.executor.warning ? ' failed' : ' accent');
  execBadge.textContent = predicted.executor.reasonLabel;
  execRow.appendChild(execBadge);
  previewEl.appendChild(execRow);

  const revRow = document.createElement('div');
  revRow.className = 'preview-model-row';
  const revLbl = document.createElement('strong');
  revLbl.textContent = 'レビュー予定モデル: ';
  revRow.appendChild(revLbl);
  revRow.appendChild(document.createTextNode(predicted.reviewer.model + ' '));
  if (predicted.reviewer.reasonLabel) {
    const revBadge = document.createElement('span');
    revBadge.className = 'badge' + (predicted.reviewer.warning ? ' failed' : ' subtle');
    revBadge.textContent = predicted.reviewer.reasonLabel;
    revRow.appendChild(revBadge);
  }
  previewEl.appendChild(revRow);
}

async function reorderCardAction(cardId, position, laneKey) {
  try {
    await api('/api/board/reorder', 'POST', {
      cardId,
      position,
      column: laneKey
    });
    scheduleStateOnlyRefresh();
  } catch (err) {
    showToast('順列変更エラー: ' + err.message, 'error');
  }
}

async function startOrResumeCard(card) {
  const cid = cardIdOf(card);
  if (!cid) return;
  clearKanbanErrorBanner();
  const st = String(card.rawState || card.state || '').toLowerCase();
  try {
    if (state.botMode) {
      const origin = {
        originChatContextId: currentChatStreamKey(),
        originPersonaId: selectedPersonaId
      };
      if (st === 'ready') {
        await api('/api/board/dispatch', 'POST', {
          cardId: cid,
          ...origin
        });
      } else if (st === 'paused') {
        await api('/api/board/transition', 'POST', {
          cardId: cid,
          toState: 'in_progress',
          actorType: 'human',
          ...origin,
          reasoningEffort: card.assignedReasoningEffort || undefined
        });
      } else {
        await api('/api/board/transition', 'POST', {
          cardId: cid,
          toState: 'ready',
          actorType: 'human',
          ...origin,
          reasoningEffort: card.assignedReasoningEffort || undefined
        });
      }
    } else {
      await api('/api/cards/run', 'POST', {
        taskId: cid,
        prompt: card.description || card.title,
        model: card.assignedModel || undefined,
        reasoningEffort: card.assignedReasoningEffort || undefined
      });
    }
    showToast('カードを開始しました: ' + cid, 'ok');
    scheduleStateOnlyRefresh();
  } catch (err) {
    const mapped = resolveBoardActionErrorMessage(err, { cardId: cid });
    showKanbanErrorBanner(mapped);
    showToast('カード開始エラー: ' + mapped, 'error');
  }
}

function renderKanbanBoard() {
  const laneKeys = ['backlog', 'ready', 'in_progress', 'blocked', 'review', 'done'];
  const grouped = {};
  for (const k of laneKeys) grouped[k] = [];

  const cards = getVisibleFilteredCards();

  for (const c of cards) {
    const lane = canonicalLaneForCard(c, state.pendingPermissions);
    if (grouped[lane]) grouped[lane].push(c);
    else grouped.backlog.push(c);
  }

  const clearDoneBtn = document.getElementById('btn-lane-clear-done');
  if (clearDoneBtn) {
    const doneCount = grouped.done.length;
    clearDoneBtn.disabled = doneCount === 0;
    clearDoneBtn.title = doneCount > 0
      ? ('表示中の Done カード (' + formatNumber(doneCount) + '件) を一斉削除')
      : '削除対象の Done カードはありません';
  }
  updateBulkDeleteControls();

  for (const laneKey of laneKeys) {
    const bodyEl = document.getElementById('lane-' + laneKey);
    const countEl = document.getElementById('count-' + laneKey);
    const list = grouped[laneKey];
    if (countEl) countEl.textContent = formatNumber(list.length);
    if (!bodyEl) continue;
    bodyEl.replaceChildren();
    bodyEl.ondragover = (ev) => {
      ev.preventDefault();
    };
    bodyEl.ondrop = async (ev) => {
      ev.preventDefault();
      const fromId = draggedCardId || (ev.dataTransfer && ev.dataTransfer.getData('text/plain'));
      draggedCardId = '';
      if (!fromId) return;
      const fromCard = (state.cards || []).find(item => cardIdOf(item) === fromId);
      if (!fromCard) return;
      const fromLane = canonicalLaneForCard(fromCard, state.pendingPermissions);
      if (fromLane !== laneKey && laneKey === 'ready') {
        await startOrResumeCard(fromCard);
      }
    };

    for (const card of list) {
      const cid = cardIdOf(card);
      const cardEl = document.createElement('article');
      cardEl.className = 'kanban-card';
      cardEl.setAttribute('data-card-id', cid);
      cardEl.draggable = true;

      cardEl.addEventListener('dragstart', (ev) => {
        draggedCardId = cid;
        if (ev.dataTransfer) {
          ev.dataTransfer.effectAllowed = 'move';
          ev.dataTransfer.setData('text/plain', cid);
        }
      });
      cardEl.addEventListener('dragover', (ev) => {
        ev.preventDefault();
        cardEl.classList.add('drag-over');
      });
      cardEl.addEventListener('dragleave', () => {
        cardEl.classList.remove('drag-over');
      });
      cardEl.addEventListener('drop', async (ev) => {
        ev.preventDefault();
        ev.stopPropagation();
        cardEl.classList.remove('drag-over');
        const fromId = draggedCardId || (ev.dataTransfer && ev.dataTransfer.getData('text/plain'));
        draggedCardId = '';
        if (!fromId || fromId === cid) return;
        const fromCard = (state.cards || []).find(item => cardIdOf(item) === fromId);
        const fromLane = fromCard ? canonicalLaneForCard(fromCard, state.pendingPermissions) : laneKey;
        if (fromCard && fromLane !== laneKey && laneKey === 'ready') {
          await startOrResumeCard(fromCard);
          return;
        }
        const laneIds = list.map(item => cardIdOf(item)).filter(id => id !== fromId);
        const targetIdx = laneIds.indexOf(cid);
        laneIds.splice(targetIdx >= 0 ? targetIdx : laneIds.length, 0, fromId);
        try {
          await api('/api/board/reorder', 'POST', {
            orderedCardIds: laneIds,
            column: laneKey
          });
          scheduleStateOnlyRefresh();
        } catch (err) {
          showToast('並び替えエラー: ' + err.message, 'error');
        }
      });

      cardEl.addEventListener('click', () => {
        if (kanbanBulkMode) {
          if (selectedBulkCardIds.has(cid)) selectedBulkCardIds.delete(cid);
          else selectedBulkCardIds.add(cid);
          cardEl.classList.toggle('bulk-selected', selectedBulkCardIds.has(cid));
          const cb = cardEl.querySelector('.card-bulk-check');
          if (cb) cb.checked = selectedBulkCardIds.has(cid);
          updateBulkDeleteControls();
          return;
        }
        openCardEditorDialog('edit', card);
      });

      if (kanbanBulkMode) {
        const isSel = selectedBulkCardIds.has(cid);
        if (isSel) cardEl.classList.add('bulk-selected');
        const bulkRow = document.createElement('label');
        bulkRow.className = 'card-bulk-row';
        bulkRow.addEventListener('click', (ev) => ev.stopPropagation());
        const cb = document.createElement('input');
        cb.type = 'checkbox';
        cb.className = 'card-bulk-check';
        cb.checked = isSel;
        cb.addEventListener('change', () => {
          if (cb.checked) selectedBulkCardIds.add(cid);
          else selectedBulkCardIds.delete(cid);
          cardEl.classList.toggle('bulk-selected', cb.checked);
          updateBulkDeleteControls();
        });
        const lbl = document.createElement('span');
        lbl.textContent = '削除対象に選択';
        bulkRow.appendChild(cb);
        bulkRow.appendChild(lbl);
        cardEl.appendChild(bulkRow);
      }

      const badges = document.createElement('div');
      badges.className = 'badge-row';

      const blockedBadge = getBlockedReasonBadge(card);
      if (blockedBadge) {
        const b = document.createElement('span');
        b.className = 'badge ' + blockedBadge.cls;
        b.textContent = blockedBadge.label;
        badges.appendChild(b);
      }

      const idBadge = document.createElement('span');
      idBadge.className = 'badge';
      idBadge.textContent = cid;
      badges.appendChild(idBadge);

      if (card.assigneePersonaId) {
        const ab = document.createElement('span');
        ab.className = 'badge accent';
        ab.textContent = '@' + card.assigneePersonaId;
        badges.appendChild(ab);
      }
      if (card.reviewerPersonaId) {
        const rb = document.createElement('span');
        rb.className = 'badge subtle';
        rb.textContent = 'rev:@' + card.reviewerPersonaId;
        badges.appendChild(rb);
      }
      if (card.assignedReasoningEffort) {
        const eb = document.createElement('span');
        eb.className = 'badge';
        eb.textContent = 'effort: ' + card.assignedReasoningEffort;
        badges.appendChild(eb);
      }
      if (card.queued) {
        const qb = document.createElement('span');
        qb.className = 'badge accent tabular-nums';
        qb.textContent = 'queued #' + formatNumber(card.queuePosition || 1);
        badges.appendChild(qb);
      }

      const rawCardState = String(card.rawState || card.state || '').toLowerCase();
      const unmetDeps = Array.isArray(card.unmetDependencyCardIds)
        ? card.unmetDependencyCardIds
        : [];
      if (rawCardState === 'backlog' && unmetDeps.length > 0) {
        const db = document.createElement('span');
        db.className = 'badge dep-wait tabular-nums';
        db.textContent = '依存待機 (' + formatNumber(unmetDeps.length) + ')';
        db.title = '待機中の先行カード: ' + unmetDeps.join(', ');
        badges.appendChild(db);
      }

      const integBadge = formatIntegrationBadgeInfo(card);
      if (integBadge) {
        const ib = document.createElement('span');
        ib.className = 'badge ' + integBadge.cls;
        ib.textContent = integBadge.label;
        badges.appendChild(ib);
      }

      if (card.workspaceArchived === true) {
        const wb = document.createElement('span');
        wb.className = 'badge ws-archived';
        wb.textContent = 'WS回収済';
        badges.appendChild(wb);
      }
      cardEl.appendChild(badges);

      const titleEl = document.createElement('div');
      titleEl.className = 'card-title';
      titleEl.textContent = card.title || cid;
      cardEl.appendChild(titleEl);

      if (card.description) {
        const sub = document.createElement('div');
        sub.className = 'card-sub';
        sub.textContent = String(card.description).slice(0, 90);
        cardEl.appendChild(sub);
      }

      // Live tool / subprocess indicator on active card ([D-1517], [D-3301]) — status-dot + text
      const cardToolsMap = activeToolsByCardId.get(cid);
      if (cardToolsMap && cardToolsMap.size > 0) {
        const toolsArr = Array.from(cardToolsMap.values());
        const subproc = toolsArr.find(t => t && t.isSubprocess);
        const latestTool = subproc || toolsArr[toolsArr.length - 1];
        if (latestTool) {
          const liveRow = document.createElement('div');
          liveRow.className = 'card-live-tool';
          const dot = document.createElement('span');
          dot.className = 'status-dot';
          liveRow.appendChild(dot);
          const prefix = latestTool.isSubprocess ? 'サブプロセス: ' : 'ツール: ';
          liveRow.appendChild(
            document.createTextNode(prefix + String(latestTool.title || latestTool.syscallName || 'tool').slice(0, 48))
          );
          cardEl.appendChild(liveRow);
        }
      }

      // Review 3-category badge & latest comment summary ([D-1518], [D-3301])
      const reviewInfo = getReviewStatusInfo(card);
      if (reviewInfo) {
        const revRow = document.createElement('div');
        revRow.className = 'badge-row';
        const revBadge = document.createElement('span');
        revBadge.className = 'badge ' + reviewInfo.cls;
        revBadge.textContent = reviewInfo.label;
        revRow.appendChild(revBadge);
        cardEl.appendChild(revRow);
        if (reviewInfo.latestComment) {
          const cmt = document.createElement('div');
          cmt.className = 'card-sub card-review-summary';
          cmt.textContent = reviewInfo.latestComment.slice(0, 100);
          cardEl.appendChild(cmt);
        }
      }

      // Predicted effective model badge footer ([D-1518])
      const predModels = resolvePredictedCardModels({
        assignedModel: card.assignedModel,
        assigneePersonaId: card.assigneePersonaId,
        reviewerPersonaId: card.reviewerPersonaId
      });
      const modelFoot = document.createElement('div');
      modelFoot.className = 'card-model-footer';
      const shortExec = predModels.executor.model.includes('/')
        ? predModels.executor.model.split('/').slice(1).join('/')
        : predModels.executor.model;
      let footText = 'Model: ' + shortExec + ' (' + predModels.executor.reasonLabel + ')';
      if (String(card.rawState || card.state || '').toLowerCase() === 'review' && card.reviewerPersonaId) {
        const shortRev = predModels.reviewer.model.includes('/')
          ? predModels.reviewer.model.split('/').slice(1).join('/')
          : predModels.reviewer.model;
        footText += ' | Rev: ' + shortRev;
      }
      modelFoot.textContent = footText;
      cardEl.appendChild(modelFoot);

      const reorderRow = document.createElement('div');
      reorderRow.className = 'card-reorder-row';

      const btnTop = document.createElement('button');
      btnTop.type = 'button';
      btnTop.className = 'ghost small';
      btnTop.textContent = '先頭';
      btnTop.title = '先頭へ移動';
      btnTop.addEventListener('click', (ev) => {
        ev.stopPropagation();
        reorderCardAction(cid, 'top', laneKey);
      });
      reorderRow.appendChild(btnTop);

      const btnUp = document.createElement('button');
      btnUp.type = 'button';
      btnUp.className = 'ghost small';
      btnUp.textContent = '上へ';
      btnUp.title = '上へ移動';
      btnUp.addEventListener('click', (ev) => {
        ev.stopPropagation();
        reorderCardAction(cid, 'up', laneKey);
      });
      reorderRow.appendChild(btnUp);

      const btnDown = document.createElement('button');
      btnDown.type = 'button';
      btnDown.className = 'ghost small';
      btnDown.textContent = '下へ';
      btnDown.title = '下へ移動';
      btnDown.addEventListener('click', (ev) => {
        ev.stopPropagation();
        reorderCardAction(cid, 'down', laneKey);
      });
      reorderRow.appendChild(btnDown);

      const st = String(card.rawState || card.state || '').toLowerCase();
      if (st === 'backlog' || st === 'ready' || st === 'paused' || st === 'todo') {
        const sp = document.createElement('span');
        sp.className = 'spacer';
        reorderRow.appendChild(sp);

        const startBtn = document.createElement('button');
        startBtn.type = 'button';
        startBtn.className = 'subtle small';
        startBtn.textContent = '開始';
        startBtn.addEventListener('click', (ev) => {
          ev.stopPropagation();
          startOrResumeCard(card);
        });
        reorderRow.appendChild(startBtn);
      } else if (isStepLimitPausedCard(card)) {
        const sp = document.createElement('span');
        sp.className = 'spacer';
        reorderRow.appendChild(sp);

        const contBtn = document.createElement('button');
        contBtn.type = 'button';
        contBtn.className = 'subtle small btn-continue-paused';
        contBtn.textContent = '続けて';
        contBtn.disabled = continuingCardIds.has(cid);
        contBtn.addEventListener('click', (ev) => {
          ev.stopPropagation();
          contBtn.disabled = true;
          continuePausedCard(cid);
        });
        reorderRow.appendChild(contBtn);
      } else if (st === 'review' && card.reviewerPersonaId && !activeReviewCardIds.has(cid)) {
        const sp = document.createElement('span');
        sp.className = 'spacer';
        reorderRow.appendChild(sp);

        const runRevBtn = document.createElement('button');
        runRevBtn.type = 'button';
        runRevBtn.className = 'subtle small btn-run-review';
        runRevBtn.textContent = (reviewInfo && reviewInfo.hasFindings) ? '自動レビューを再実行' : '自動レビューを実行';
        runRevBtn.addEventListener('click', (ev) => {
          ev.stopPropagation();
          triggerManualBoardReview(cid, card.reviewerPersonaId);
        });
        reorderRow.appendChild(runRevBtn);
      } else {
        const sp = document.createElement('span');
        sp.className = 'spacer';
        reorderRow.appendChild(sp);
      }

      const quickDelBtn = document.createElement('button');
      quickDelBtn.type = 'button';
      quickDelBtn.className = 'danger-ghost small card-quick-delete';
      quickDelBtn.textContent = '削除';
      quickDelBtn.title = 'このカードを削除';
      quickDelBtn.addEventListener('click', (ev) => {
        ev.stopPropagation();
        openCardDeleteDialog(card);
      });
      reorderRow.appendChild(quickDelBtn);

      cardEl.appendChild(reorderRow);
      bodyEl.appendChild(cardEl);
    }
  }
}

function validateCardEditorSegregation() {
  const assignee = (document.getElementById('ce-assignee')?.value || '').trim();
  const reviewer = (document.getElementById('ce-reviewer')?.value || '').trim();
  const warnEl = document.getElementById('ce-validation-warn');
  if (!warnEl) return true;
  if (assignee && reviewer && assignee === reviewer) {
    warnEl.textContent = '職務分掌エラー: 担当プロファイル (Assignee) と独立レビュアー (Reviewer) に同一プロファイルは指定できません。';
    warnEl.classList.remove('hidden');
    return false;
  }
  if (cardEditorMode !== 'edit' && state.botMode) {
    const autoStart = Boolean(document.getElementById('ce-autostart')?.checked);
    if (autoStart && !assignee) {
      warnEl.textContent = 'Bot モードで「作成と同時に実行開始」を使うには担当プロファイル (Assignee) を選択してください。';
      warnEl.classList.remove('hidden');
      return false;
    }
  }
  warnEl.textContent = '';
  warnEl.classList.add('hidden');
  return true;
}

function openCardEditorDialog(mode, card) {
  const dlg = document.getElementById('card-editor-dialog');
  if (!dlg) return;

  cardEditorMode = mode === 'edit' && card ? 'edit' : 'create';
  editingCardId = cardEditorMode === 'edit' ? cardIdOf(card) : '';
  const c = card || {};
  populateCardEditorDropdowns(Array.isArray(c.dependsOnCardIds) ? c.dependsOnCardIds : []);

  const heading = document.getElementById('card-editor-heading');
  const submitBtn = document.getElementById('btn-ce-submit');
  const decBtn = document.getElementById('btn-ce-decompose');
  const govSec = document.getElementById('ce-governance-section');
  const autoWrap = document.getElementById('ce-autostart-wrap');
  const modeWrap = document.getElementById('ce-mode-wrap');

  if (heading) {
    heading.textContent = cardEditorMode === 'edit'
      ? ('タスク詳細: ' + editingCardId)
      : '新規タスク作成';
  }
  if (submitBtn) submitBtn.textContent = cardEditorMode === 'edit' ? '保存' : '作成';
  if (decBtn) decBtn.classList.toggle('hidden', cardEditorMode !== 'edit');
  if (govSec) govSec.classList.toggle('hidden', cardEditorMode !== 'edit');
  if (autoWrap) autoWrap.classList.toggle('hidden', cardEditorMode === 'edit');
  if (modeWrap) modeWrap.classList.toggle('hidden', state.botMode || cardEditorMode === 'edit');

  const b = c.budget || {};
  const setVal = (id, val) => {
    const el = document.getElementById(id);
    if (el) el.value = val == null ? '' : String(val);
  };

  setVal('ce-title', c.title || '');
  setVal('ce-description', c.description || '');
  setVal('ce-acceptance', c.acceptanceCriteria || '');
  setVal('ce-assignee', c.assigneePersonaId || '');
  setVal('ce-reviewer', c.reviewerPersonaId || '');
  setVal('ce-target-workspace', c.targetWorkspaceDir || '');
  setVal('ce-parent', c.parentTaskId || '');
  setVal('ce-model', c.assignedModel || '');
  setVal('ce-reasoning-effort', c.assignedReasoningEffort || '');
  setVal('ce-max-reworks', c.maxReworks != null ? c.maxReworks : '');
  setVal('ce-max-replans', c.maxReplans != null ? c.maxReplans : '');
  setVal('ce-budget-total', b.maxTotalTokens != null ? b.maxTotalTokens : '');
  setVal('ce-budget-uncached', b.maxUncachedPromptTokens != null ? b.maxUncachedPromptTokens : '');
  setVal('ce-budget-cost', b.maxCostMicroUsd != null ? b.maxCostMicroUsd : '');

  validateCardEditorSegregation();
  updateCardEditorEffectiveModelsPreview();

  if (cardEditorMode === 'edit') {
    renderCardEditorGovernance(c);
  }

  if (typeof dlg.showModal === 'function' && !dlg.open) {
    dlg.showModal();
  }
  if (typeof renderPermissions === 'function') {
    renderPermissions();
  }
}

function renderCardEditorGovernance(card) {
  const cid = cardIdOf(card);
  const metaEl = document.getElementById('ce-governance-meta');
  const budgetEl = document.getElementById('ce-budget-meters');
  const niBox = document.getElementById('ce-needs-input-box');
  const rwWrap = document.getElementById('ce-rework-wrap');
  const actionBar = document.getElementById('ce-action-bar');

  if (metaEl) {
    metaEl.replaceChildren();
    const rows = [
      ['State', card.state || '-'],
      ['workingChangeId', card.workingChangeId || '-'],
      ['implementedByPersonaIds', Array.isArray(card.implementedByPersonaIds) && card.implementedByPersonaIds.length > 0 ? card.implementedByPersonaIds.join(', ') : '(none)'],
      ['reworkCount', formatRatio(card.reworkCount || 0, card.maxReworks != null ? card.maxReworks : 3)],
      ['sortOrder', card.sortOrder != null ? formatNumber(card.sortOrder) : '-'],
      ['originChatContextId', card.originChatContextId || '-'],
      ['dependsOnCardIds', Array.isArray(card.dependsOnCardIds) && card.dependsOnCardIds.length > 0 ? card.dependsOnCardIds.join(', ') : '(none)'],
      ['unmetDependencyCardIds', Array.isArray(card.unmetDependencyCardIds) && card.unmetDependencyCardIds.length > 0 ? card.unmetDependencyCardIds.join(', ') : '(none)'],
      ['integrationStatus', card.integrationStatus || 'not_integrated'],
      ['integratedCommitId', card.integratedCommitId || '-'],
      ['squashedCommitId', card.squashedCommitId || '-'],
      ['workspaceArchived', String(Boolean(card.workspaceArchived))]
    ];
    for (const [k, v] of rows) {
      const div = document.createElement('div');
      const strong = document.createElement('strong');
      strong.textContent = k + ': ';
      div.appendChild(strong);
      div.appendChild(document.createTextNode(v));
      metaEl.appendChild(div);
    }
  }

  if (budgetEl) {
    budgetEl.replaceChildren();
    const b = card.budget || {};
    const tUsed = b.consumedTotalTokens || 0;
    const tMax = b.maxTotalTokens != null ? b.maxTotalTokens : '-';
    const uUsed = b.consumedUncachedPromptTokens || 0;
    const uMax = b.maxUncachedPromptTokens != null ? b.maxUncachedPromptTokens : '-';
    const line = document.createElement('div');
    line.textContent =
      'Tokens: ' + formatRatio(tUsed, tMax) +
      ' | consumedUncachedPromptTokens: ' + formatRatio(uUsed, uMax);
    budgetEl.appendChild(line);
  }

  const st = String(card.rawState || card.state || '').toLowerCase();
  if (niBox) {
    const hasNi = st === 'needs_input';
    const isStepLimit = isStepLimitPausedCard(card);
    niBox.classList.toggle('hidden', !hasNi);
    if (hasNi) {
      const pi = card.pendingInput || {};
      const rEl = document.getElementById('ce-needs-input-reason');
      const qEl = document.getElementById('ce-needs-input-question');
      const sEl = document.getElementById('ce-needs-input-summary');
      const oEl = document.getElementById('ce-needs-input-options');
      const ansEl = document.getElementById('ce-needs-input-answer');
      const contBtn = document.getElementById('btn-ce-continue-run');
      if (rEl) {
        rEl.textContent = isStepLimit ? 'ループ上限一時停止（継続可能）' : 'NEEDS INPUT';
        rEl.className = 'badge ' + (isStepLimit ? 'step-limit' : 'needs-input');
      }
      if (contBtn) {
        contBtn.textContent = '続けて再開';
        contBtn.classList.toggle('hidden', !isStepLimit);
        contBtn.disabled = continuingCardIds.has(cid);
      }
      if (qEl) qEl.textContent = pi.question || (isStepLimit ? 'ループ上限に到達して一時停止しています。「続けて再開」を押して続行できます。' : '回答を入力してください');
      if (sEl) sEl.textContent = pi.contextSummary || '';
      if (ansEl) ansEl.value = '';
      if (oEl) {
        oEl.replaceChildren();
        for (const opt of (Array.isArray(pi.options) ? pi.options : [])) {
          const btn = document.createElement('button');
          btn.type = 'button';
          btn.className = 'subtle small';
          btn.textContent = String(opt);
          btn.addEventListener('click', () => {
            if (ansEl) ansEl.value = String(opt);
          });
          oEl.appendChild(btn);
        }
      }
    }
  }

  if (rwWrap) {
    rwWrap.classList.toggle('hidden', st !== 'review');
  }

  if (actionBar) {
    actionBar.replaceChildren();

    if (st === 'backlog' || st === 'ready' || st === 'paused' || st === 'todo') {
      const startBtn = document.createElement('button');
      startBtn.type = 'button';
      startBtn.className = 'subtle small';
      startBtn.textContent = '実行開始';
      startBtn.addEventListener('click', async () => {
        await startOrResumeCard(card);
        const dlg = document.getElementById('card-editor-dialog');
        if (dlg && dlg.open) dlg.close();
      });
      actionBar.appendChild(startBtn);
    }

    const diffBtn = document.createElement('button');
    diffBtn.type = 'button';
    diffBtn.className = 'subtle small';
    diffBtn.textContent = '差分 (jj diff)';
    diffBtn.addEventListener('click', () => openDiffViewerDialog(cid, card.title));
    actionBar.appendChild(diffBtn);

    if (st === 'review') {
      if (card.reviewerPersonaId && !activeReviewCardIds.has(cid)) {
        const revInfo = getReviewStatusInfo(card);
        const runRevBtn = document.createElement('button');
        runRevBtn.id = 'btn-ce-run-review';
        runRevBtn.type = 'button';
        runRevBtn.className = 'subtle small';
        runRevBtn.textContent = (revInfo && revInfo.hasFindings) ? '自動レビューを再実行' : '自動レビューを実行';
        runRevBtn.addEventListener('click', async () => {
          await triggerManualBoardReview(cid, card.reviewerPersonaId);
          const dlg = document.getElementById('card-editor-dialog');
          if (dlg && dlg.open) dlg.close();
        });
        actionBar.appendChild(runRevBtn);
      }

      const approveBtn = document.createElement('button');
      approveBtn.type = 'button';
      approveBtn.className = 'subtle small';
      approveBtn.textContent = '承認して完了';
      approveBtn.addEventListener('click', async () => {
        try {
          await api('/api/board/transition', 'POST', {
            cardId: cid,
            toState: 'done',
            actorType: 'human'
          });
          showToast('承認して完了しました', 'ok');
          const dlg = document.getElementById('card-editor-dialog');
          if (dlg && dlg.open) dlg.close();
          scheduleStateOnlyRefresh();
        } catch (err) {
          showToast('承認エラー: ' + err.message, 'error');
        }
      });
      actionBar.appendChild(approveBtn);
    }

    const editWsBtn = document.createElement('button');
    editWsBtn.type = 'button';
    editWsBtn.className = 'subtle small';
    editWsBtn.textContent = 'ワークスペースファイル編集';
    editWsBtn.addEventListener('click', () => {
      editingTaskId = cid;
      const tidEl = document.getElementById('edit-task-id');
      if (tidEl) tidEl.textContent = cid;
      const editDlg = document.getElementById('edit-dialog');
      if (editDlg && typeof editDlg.showModal === 'function') editDlg.showModal();
    });
    actionBar.appendChild(editWsBtn);

    if (isPostApprovalIntegrationEscalation(card)) {
      const retryBtn = document.createElement('button');
      retryBtn.id = 'btn-ce-retry-integrate';
      retryBtn.type = 'button';
      retryBtn.className = 'subtle small';
      retryBtn.textContent = '本流へ再統合';
      retryBtn.addEventListener('click', async () => {
        try {
          await retryIntegrateCardApi(cid);
          showToast('本流への再統合を実行しました: ' + cid, 'ok');
          const dlg = document.getElementById('card-editor-dialog');
          if (dlg && dlg.open) dlg.close();
          scheduleStateOnlyRefresh();
        } catch (err) {
          showToast('再統合エラー: ' + err.message, 'error');
        }
      });
      actionBar.appendChild(retryBtn);
    }

    if (st === 'done' && !card.workspaceArchived) {
      const archiveBtn = document.createElement('button');
      archiveBtn.id = 'btn-ce-archive-ws';
      archiveBtn.type = 'button';
      archiveBtn.className = 'subtle small';
      archiveBtn.textContent = 'WSアーカイブ';
      archiveBtn.addEventListener('click', async () => {
        try {
          const res = await archiveCardApi(cid, false);
          const count = Array.isArray(res && res.archivedCardIds) ? res.archivedCardIds.length : 1;
          showToast('WS をアーカイブしました (' + formatNumber(count) + '件)', 'ok');
          const dlg = document.getElementById('card-editor-dialog');
          if (dlg && dlg.open) dlg.close();
          scheduleStateOnlyRefresh();
        } catch (err) {
          showToast('アーカイブエラー: ' + err.message, 'error');
        }
      });
      actionBar.appendChild(archiveBtn);
    }

    const acceptanceHeader = parsePlanAcceptanceHeader(card);
    if (
      acceptanceHeader &&
      st === 'done' &&
      String(card.integrationStatus || '').toLowerCase() === 'integrated' &&
      !card.squashedCommitId
    ) {
      const squashBtn = document.createElement('button');
      squashBtn.id = 'btn-ce-plan-squash';
      squashBtn.type = 'button';
      squashBtn.className = 'subtle small';
      squashBtn.textContent = 'プラン一括 Squash';
      squashBtn.addEventListener('click', () => {
        openPlanSquashDialog(acceptanceHeader.planDir, cid);
      });
      actionBar.appendChild(squashBtn);
    }

    const deleteBtn = document.createElement('button');
    deleteBtn.id = 'btn-ce-delete-card';
    deleteBtn.type = 'button';
    deleteBtn.className = 'danger-ghost small';
    deleteBtn.textContent = 'カード削除';
    deleteBtn.addEventListener('click', () => {
      openCardDeleteDialog(card);
    });
    actionBar.appendChild(deleteBtn);
  }

  // Review results & discussionLog timeline ([D-1518], strictly DOM textContent)
  const discList = document.getElementById('ce-discussion-list');
  if (discList) {
    discList.replaceChildren();
    const entries = Array.isArray(card.discussionLog) ? card.discussionLog : [];
    if (entries.length === 0) {
      const empty = document.createElement('div');
      empty.className = 'muted-text';
      empty.style.padding = '8px 10px';
      empty.textContent = '(ディスカッション・レビュー履歴はまだありません)';
      discList.appendChild(empty);
    } else {
      for (const entry of entries) {
        const item = document.createElement('div');
        item.className = 'discussion-entry';

        const head = document.createElement('div');
        head.className = 'discussion-entry-head';

        const actorSpan = document.createElement('strong');
        const actorId = entry.actorId || entry.actorPersonaId || 'system';
        const actorType = entry.actorType ? (' (' + entry.actorType + ')') : '';
        actorSpan.textContent = '@' + actorId + actorType;
        head.appendChild(actorSpan);

        const kindBadge = document.createElement('span');
        kindBadge.className = 'badge';
        kindBadge.textContent = formatDiscussionEventKind(entry.eventKind);
        head.appendChild(kindBadge);

        if (entry.fromState || entry.toState) {
          const trans = document.createElement('span');
          trans.className = 'muted-text';
          trans.textContent = (entry.fromState || '?') + ' → ' + (entry.toState || '?');
          head.appendChild(trans);
        }

        if (entry.timestampUtc) {
          const ts = document.createElement('span');
          ts.className = 'muted-text tabular-nums';
          ts.textContent = formatDateTime(entry.timestampUtc);
          head.appendChild(ts);
        }

        item.appendChild(head);

        const body = document.createElement('div');
        body.className = 'discussion-entry-body';
        body.textContent = entry.message;
        item.appendChild(body);

        discList.appendChild(item);
      }
    }
  }
}

async function submitCardEditorForm() {
  if (!validateCardEditorSegregation()) return;

  const title = (document.getElementById('ce-title')?.value || '').trim();
  if (!title) {
    showToast('タイトルは必須です', 'error');
    return;
  }

  const numOrUndef = (id) => {
    const raw = (document.getElementById(id)?.value || '').trim();
    if (!raw) return undefined;
    const n = parseInt(raw, 10);
    return Number.isFinite(n) ? n : undefined;
  };
  const strOrUndef = (id) => {
    const raw = (document.getElementById(id)?.value || '').trim();
    return raw ? raw : undefined;
  };

  const budget = {};
  const bTotal = numOrUndef('ce-budget-total');
  const bUncached = numOrUndef('ce-budget-uncached');
  const bCost = numOrUndef('ce-budget-cost');
  if (bTotal !== undefined) budget.maxTotalTokens = bTotal;
  if (bUncached !== undefined) budget.maxUncachedPromptTokens = bUncached;
  if (bCost !== undefined) budget.maxCostMicroUsd = bCost;

  const dlg = document.getElementById('card-editor-dialog');
  const dependsOnCardIds = getSelectedDependsOnCardIds();

  try {
    if (cardEditorMode === 'edit' && editingCardId) {
      const patch = {
        cardId: editingCardId,
        title,
        description: document.getElementById('ce-description')?.value || '',
        acceptanceCriteria: document.getElementById('ce-acceptance')?.value || '',
        assigneePersonaId: strOrUndef('ce-assignee') || null,
        reviewerPersonaId: strOrUndef('ce-reviewer') || null,
        targetWorkspaceDir: strOrUndef('ce-target-workspace'),
        parentTaskId: strOrUndef('ce-parent') || null,
        dependsOnCardIds,
        assignedModel: strOrUndef('ce-model') || null,
        assignedReasoningEffort: strOrUndef('ce-reasoning-effort') || null,
        maxReworks: numOrUndef('ce-max-reworks'),
        maxReplans: numOrUndef('ce-max-replans'),
        budget: Object.keys(budget).length > 0 ? budget : undefined
      };
      await api('/api/board/update', 'POST', patch);
      showToast('タスクを更新しました: ' + editingCardId, 'ok');
    } else if (state.botMode) {
      await api('/api/board/create', 'POST', {
        title,
        description: document.getElementById('ce-description')?.value || '',
        acceptanceCriteria: document.getElementById('ce-acceptance')?.value || '',
        assigneePersonaId: strOrUndef('ce-assignee'),
        reviewerPersonaId: strOrUndef('ce-reviewer'),
        targetWorkspaceDir: strOrUndef('ce-target-workspace'),
        parentTaskId: strOrUndef('ce-parent'),
        dependsOnCardIds: dependsOnCardIds.length > 0 ? dependsOnCardIds : undefined,
        assignedModel: strOrUndef('ce-model'),
        assignedReasoningEffort: strOrUndef('ce-reasoning-effort'),
        maxReworks: numOrUndef('ce-max-reworks'),
        maxReplans: numOrUndef('ce-max-replans'),
        budget: Object.keys(budget).length > 0 ? budget : undefined,
        autoStart: Boolean(document.getElementById('ce-autostart')?.checked),
        originChatContextId: currentChatStreamKey(),
        originPersonaId: selectedPersonaId
      });
      showToast('タスクを作成しました', 'ok');
    } else {
      await api('/api/cards', 'POST', {
        title,
        description: document.getElementById('ce-description')?.value || '',
        parentTaskId: strOrUndef('ce-parent'),
        model: strOrUndef('ce-model'),
        reasoningEffort: strOrUndef('ce-reasoning-effort'),
        executionMode: document.getElementById('ce-mode')?.value || 'single',
        autoStart: Boolean(document.getElementById('ce-autostart')?.checked)
      });
      showToast('カードを作成しました', 'ok');
    }
    if (dlg && dlg.open) dlg.close();
    scheduleStateOnlyRefresh();
  } catch (err) {
    const warnEl = document.getElementById('ce-validation-warn');
    if (warnEl) {
      warnEl.textContent = err.message;
      warnEl.classList.remove('hidden');
    }
    showToast('カード保存エラー: ' + err.message, 'error');
  }
}

// Task Decomposition Preview Dialog

async function openDecomposePreview({ sourceCardId, requirementText }) {
  if (!state.botMode) {
    showToast('タスク分解には Bot フォルダの接続が必要です', 'error');
    openSettingsDialog('workspace', { target: 'botHome' });
    return;
  }
  const dlg = document.getElementById('decompose-preview-dialog');
  const sumEl = document.getElementById('dec-summary');
  const listEl = document.getElementById('dec-items-list');
  const errEl = document.getElementById('dec-error');
  if (!dlg || !listEl) return;

  if (errEl) {
    errEl.textContent = '';
    errEl.classList.add('hidden');
  }
  if (sumEl) sumEl.textContent = 'コードベースを調査し、サブタスク分解案を生成しています...';
  listEl.replaceChildren();
  currentDecomposePreview = null;
  if (typeof dlg.showModal === 'function' && !dlg.open) {
    dlg.showModal();
  }
  if (typeof renderPermissions === 'function') {
    renderPermissions();
  }

  try {
    const res = await api('/api/board/decompose', 'POST', {
      sourceCardId: sourceCardId || undefined,
      requirementText: requirementText || undefined,
      analyzerPersonaId: selectedPersonaId || 'default',
      originChatContextId: currentChatStreamKey()
    });
    const preview = res.preview || res;
    currentDecomposePreview = {
      sourceCardId: preview.sourceCardId || sourceCardId || null,
      analysisSummary: preview.analysisSummary || '',
      subtasks: (Array.isArray(preview.subtasks) ? preview.subtasks : []).map((st, idx) => ({
        included: true,
        tempId: st.tempId || ('sub_' + (idx + 1)),
        title: st.title || ('Subtask ' + (idx + 1)),
        description: st.description || '',
        acceptanceCriteria: st.acceptanceCriteria || '',
        assigneePersonaId: st.assigneePersonaId || '',
        reviewerPersonaId: st.reviewerPersonaId || '',
        stackOnTempId: st.stackOnTempId || null,
        dependsOnCardIds: Array.isArray(st.dependsOnCardIds)
          ? st.dependsOnCardIds.map(x => String(x).trim()).filter(Boolean)
          : []
      }))
    };
    renderDecomposePreviewItems();
  } catch (err) {
    if (sumEl) sumEl.textContent = '分解プレビュー生成に失敗しました。';
    if (errEl) {
      errEl.textContent = err.message;
      errEl.classList.remove('hidden');
    }
  }
}

function openPlanSquashDialog(planDir, cardId) {
  const dlg = document.getElementById('plan-squash-dialog');
  const metaEl = document.getElementById('squash-target-meta');
  const msgEl = document.getElementById('squash-message-input');
  const errEl = document.getElementById('squash-error');
  if (!dlg) return;
  pendingSquashTarget = { planDir, cardId };
  if (metaEl) metaEl.textContent = '対象プラン: ' + (planDir || '-') + ' (Acceptance: ' + (cardId || '-') + ')';
  if (msgEl) msgEl.value = '';
  if (errEl) {
    errEl.textContent = '';
    errEl.classList.add('hidden');
  }
  if (typeof dlg.showModal === 'function' && !dlg.open) {
    dlg.showModal();
  }
  if (typeof renderPermissions === 'function') {
    renderPermissions();
  }
}

async function submitPlanSquashDialog() {
  if (!pendingSquashTarget) return;
  const target = {
    planDir: pendingSquashTarget.planDir,
    cardId: pendingSquashTarget.cardId
  };
  const dlg = document.getElementById('plan-squash-dialog');
  const editorDlg = document.getElementById('card-editor-dialog');
  const msgEl = document.getElementById('squash-message-input');
  const errEl = document.getElementById('squash-error');
  const message = (msgEl && msgEl.value ? msgEl.value : '').trim();
  if (errEl) {
    errEl.textContent = '';
    errEl.classList.add('hidden');
  }
  pendingSquashTarget = null;
  // Pre-close modal dialogs BEFORE awaiting planSquashApi so modal Top-Layer inertness
  // never blocks the floating #permission-banner approval buttons (RV-001 / [D-3306].2).
  if (dlg && dlg.open) dlg.close();
  if (editorDlg && editorDlg.open) editorDlg.close();
  showToast('一括 Squash の承認リクエストを確認してください', 'ok');
  try {
    const res = await planSquashApi({
      planDir: target.planDir,
      cardId: target.cardId,
      message: message || undefined
    });
    const squashedId = (res && (res.squashedCommitId || res.squashedChangeId)) || 'ok';
    showToast('プラン一括 Squash が完了しました: ' + squashedId, 'ok');
    scheduleStateOnlyRefresh();
  } catch (err) {
    showToast('プラン一括 Squash エラー: ' + err.message, 'error');
  }
}

function renderDecomposePreviewItems() {
  const sumEl = document.getElementById('dec-summary');
  const listEl = document.getElementById('dec-items-list');
  if (!currentDecomposePreview || !listEl) return;

  if (sumEl) {
    sumEl.textContent = currentDecomposePreview.analysisSummary || '(分析サマリなし)';
  }
  listEl.replaceChildren();

  const personas = getEffectivePersonasList().filter(p => p.personaId !== 'mode_a');
  const items = currentDecomposePreview.subtasks;

  items.forEach((item, idx) => {
    const card = document.createElement('div');
    card.className = 'dec-item-card';

    const top = document.createElement('div');
    top.className = 'chat-controls';

    const incLabel = document.createElement('label');
    incLabel.className = 'checkbox-label tabular-nums';
    const cb = document.createElement('input');
    cb.type = 'checkbox';
    cb.checked = item.included;
    cb.addEventListener('change', () => {
      item.included = cb.checked;
    });
    incLabel.appendChild(cb);
    incLabel.appendChild(document.createTextNode('採用 #' + formatNumber(idx + 1)));
    top.appendChild(incLabel);

    const sp = document.createElement('span');
    sp.className = 'spacer';
    top.appendChild(sp);

    const upBtn = document.createElement('button');
    upBtn.type = 'button';
    upBtn.className = 'ghost small';
    upBtn.textContent = '上へ';
    upBtn.disabled = idx === 0;
    upBtn.addEventListener('click', () => {
      const tmp = items[idx - 1];
      items[idx - 1] = items[idx];
      items[idx] = tmp;
      renderDecomposePreviewItems();
    });
    top.appendChild(upBtn);

    const dnBtn = document.createElement('button');
    dnBtn.type = 'button';
    dnBtn.className = 'ghost small';
    dnBtn.textContent = '下へ';
    dnBtn.disabled = idx === items.length - 1;
    dnBtn.addEventListener('click', () => {
      const tmp = items[idx + 1];
      items[idx + 1] = items[idx];
      items[idx] = tmp;
      renderDecomposePreviewItems();
    });
    top.appendChild(dnBtn);
    card.appendChild(top);

    const titleInp = document.createElement('input');
    titleInp.type = 'text';
    titleInp.value = item.title;
    titleInp.placeholder = 'サブタスクタイトル';
    titleInp.addEventListener('input', () => { item.title = titleInp.value; });
    card.appendChild(titleInp);

    const descInp = document.createElement('textarea');
    descInp.rows = 2;
    descInp.value = item.description;
    descInp.placeholder = '説明';
    descInp.addEventListener('input', () => { item.description = descInp.value; });
    card.appendChild(descInp);

    const acInp = document.createElement('input');
    acInp.type = 'text';
    acInp.value = item.acceptanceCriteria;
    acInp.placeholder = '受入条件';
    acInp.addEventListener('input', () => { item.acceptanceCriteria = acInp.value; });
    card.appendChild(acInp);

    const metaRow = document.createElement('div');
    metaRow.className = 'form-grid';

    const makePersonaSelect = (labelText, currentVal, onChange) => {
      const wrap = document.createElement('div');
      wrap.className = 'form-row';
      const lbl = document.createElement('label');
      lbl.textContent = labelText;
      const sel = document.createElement('select');
      const blank = document.createElement('option');
      blank.value = '';
      blank.textContent = '(自動)';
      sel.appendChild(blank);
      for (const p of personas) {
        const opt = document.createElement('option');
        opt.value = p.personaId;
        opt.textContent = '@' + p.personaId;
        sel.appendChild(opt);
      }
      sel.value = currentVal || '';
      sel.addEventListener('change', () => onChange(sel.value));
      wrap.appendChild(lbl);
      wrap.appendChild(sel);
      return wrap;
    };

    metaRow.appendChild(makePersonaSelect('担当 (Assignee)', item.assigneePersonaId, v => { item.assigneePersonaId = v; }));
    metaRow.appendChild(makePersonaSelect('レビュアー (Reviewer)', item.reviewerPersonaId, v => { item.reviewerPersonaId = v; }));
    card.appendChild(metaRow);

    const depWrap = document.createElement('div');
    depWrap.className = 'form-row full';
    const depLbl = document.createElement('label');
    depLbl.textContent = '先行依存ステップ / カード (dependsOnCardIds)';
    depWrap.appendChild(depLbl);
    const depBox = document.createElement('div');
    depBox.className = 'dep-checkbox-list';
    const selectedDepSet = new Set(Array.isArray(item.dependsOnCardIds) ? item.dependsOnCardIds : []);
    const peerSteps = items.filter(other => other.tempId !== item.tempId);
    const existingCards = Array.isArray(state.cards) ? state.cards : [];
    for (const peer of peerSteps) {
      const lbl = document.createElement('label');
      lbl.className = 'dep-checkbox-item';
      const cb = document.createElement('input');
      cb.type = 'checkbox';
      cb.checked = selectedDepSet.has(peer.tempId);
      cb.addEventListener('change', () => {
        const next = new Set(Array.isArray(item.dependsOnCardIds) ? item.dependsOnCardIds : []);
        if (cb.checked) next.add(peer.tempId);
        else next.delete(peer.tempId);
        item.dependsOnCardIds = Array.from(next);
      });
      lbl.appendChild(cb);
      lbl.appendChild(document.createTextNode(peer.tempId + ': ' + (peer.title || peer.tempId)));
      depBox.appendChild(lbl);
    }
    for (const ec of existingCards) {
      const ecId = cardIdOf(ec);
      if (!ecId) continue;
      const lbl = document.createElement('label');
      lbl.className = 'dep-checkbox-item';
      const cb = document.createElement('input');
      cb.type = 'checkbox';
      cb.checked = selectedDepSet.has(ecId);
      cb.addEventListener('change', () => {
        const next = new Set(Array.isArray(item.dependsOnCardIds) ? item.dependsOnCardIds : []);
        if (cb.checked) next.add(ecId);
        else next.delete(ecId);
        item.dependsOnCardIds = Array.from(next);
      });
      lbl.appendChild(cb);
      lbl.appendChild(document.createTextNode(ecId + ': ' + (ec.title || ecId)));
      depBox.appendChild(lbl);
    }
    if (peerSteps.length === 0 && existingCards.length === 0) {
      const none = document.createElement('span');
      none.className = 'muted-text';
      none.textContent = '(選択可能な先行ステップなし)';
      depBox.appendChild(none);
    }
    depWrap.appendChild(depBox);
    card.appendChild(depWrap);

    listEl.appendChild(card);
  });
}

async function commitDecomposePreview() {
  const errEl = document.getElementById('dec-error');
  const dlg = document.getElementById('decompose-preview-dialog');
  if (errEl) {
    errEl.textContent = '';
    errEl.classList.add('hidden');
  }
  if (!currentDecomposePreview) return;
  const selectedItems = currentDecomposePreview.subtasks
    .filter(st => st.included && st.title.trim().length > 0)
    .map(st => ({
      tempId: st.tempId,
      title: st.title.trim(),
      description: st.description,
      acceptanceCriteria: st.acceptanceCriteria,
      assigneePersonaId: st.assigneePersonaId || undefined,
      reviewerPersonaId: st.reviewerPersonaId || undefined,
      stackOnTempId: st.stackOnTempId || undefined,
      dependsOnCardIds: Array.isArray(st.dependsOnCardIds) && st.dependsOnCardIds.length > 0
        ? st.dependsOnCardIds
        : undefined
    }));

  if (selectedItems.length === 0) {
    if (errEl) {
      errEl.textContent = '採用するサブタスクを 1 件以上選択してください。';
      errEl.classList.remove('hidden');
    }
    return;
  }

  try {
    const res = await api('/api/board/batch_create', 'POST', {
      sourceCardId: currentDecomposePreview.sourceCardId || undefined,
      linkSourceAsParent: Boolean(document.getElementById('dec-link-parent')?.checked),
      autoStartFirst: Boolean(document.getElementById('dec-auto-start')?.checked),
      originChatContextId: currentChatStreamKey(),
      originPersonaId: selectedPersonaId,
      items: selectedItems
    });
    const createdCount = Array.isArray(res.cards) ? res.cards.length : selectedItems.length;
    showToast('サブタスクを ' + formatNumber(createdCount) + ' 件カンバンへ反映しました', 'ok');
    currentDecomposePreview = null;
    if (dlg && dlg.open) dlg.close();
    selectRightTab('kanban');
    scheduleStateOnlyRefresh();
  } catch (err) {
    if (errEl) {
      errEl.textContent = err.message;
      errEl.classList.remove('hidden');
    }
  }
}

function renderDeleteTargetList(cards) {
  const listEl = document.getElementById('delete-card-list');
  if (!listEl) return;
  listEl.replaceChildren();
  if (!Array.isArray(cards) || cards.length === 0) {
    listEl.classList.add('hidden');
    return;
  }
  for (const c of cards) {
    const li = document.createElement('li');
    const cid = cardIdOf(c);
    const st = String(c.rawState || c.state || '').toLowerCase();
    li.textContent = '[' + st + '] ' + (c.title || cid) + ' (' + cid + ')';
    listEl.appendChild(li);
  }
  listEl.classList.remove('hidden');
}

function openCardDeleteDialog(card) {
  const cid = cardIdOf(card);
  const dlg = document.getElementById('card-delete-dialog');
  const titleEl = document.getElementById('delete-dialog-title');
  const metaEl = document.getElementById('delete-card-meta');
  const abandonWrap = document.getElementById('delete-abandon-wrap');
  const abandonCb = document.getElementById('delete-abandon-checkbox');
  const forceWrap = document.getElementById('delete-force-wrap');
  const forceCb = document.getElementById('delete-force-checkbox');
  const confirmBtn = document.getElementById('btn-delete-confirm');
  const errEl = document.getElementById('delete-error');
  if (!dlg || !cid) return;
  const isDone = String(card.rawState || card.state || '').toLowerCase() === 'done';
  pendingDeleteTarget = { mode: 'single', cardId: cid, isDone };
  if (titleEl) titleEl.textContent = 'カード削除の確認';
  if (metaEl) metaEl.textContent = 'カード "' + (card.title || cid) + '" (' + cid + ') を削除しますか？';
  renderDeleteTargetList([]);
  if (abandonWrap) abandonWrap.classList.toggle('hidden', isDone);
  if (abandonCb) abandonCb.checked = !isDone;
  if (forceWrap) forceWrap.classList.remove('force-highlight');
  if (forceCb) forceCb.checked = false;
  if (confirmBtn) confirmBtn.textContent = 'カードを削除';
  if (errEl) {
    errEl.textContent = '';
    errEl.classList.add('hidden');
  }
  if (typeof dlg.showModal === 'function' && !dlg.open) {
    dlg.showModal();
  }
  if (typeof renderPermissions === 'function') {
    renderPermissions();
  }
}

function openBatchDeleteDialog(cards, label) {
  const targets = (Array.isArray(cards) ? cards : []).filter(c => Boolean(cardIdOf(c)));
  if (targets.length === 0) {
    showToast('削除対象のカードがありません', 'warn');
    return;
  }
  const dlg = document.getElementById('card-delete-dialog');
  const titleEl = document.getElementById('delete-dialog-title');
  const metaEl = document.getElementById('delete-card-meta');
  const abandonWrap = document.getElementById('delete-abandon-wrap');
  const abandonCb = document.getElementById('delete-abandon-checkbox');
  const forceWrap = document.getElementById('delete-force-wrap');
  const forceCb = document.getElementById('delete-force-checkbox');
  const confirmBtn = document.getElementById('btn-delete-confirm');
  const errEl = document.getElementById('delete-error');
  if (!dlg) return;

  const allDone = targets.every(
    c => String(c.rawState || c.state || '').toLowerCase() === 'done'
  );
  const cardIds = targets.map(c => cardIdOf(c));
  pendingDeleteTarget = {
    mode: 'batch',
    cardIds,
    allDone,
    label: label || 'カード一括削除'
  };
  if (titleEl) titleEl.textContent = (label || 'カード一括削除') + 'の確認';
  if (metaEl) {
    metaEl.textContent = formatNumber(targets.length) + ' 件のカードを一括削除しますか？' +
      (allDone ? '（Done カードの統合済みコミットは保持されます）' : '');
  }
  renderDeleteTargetList(targets);
  if (abandonWrap) abandonWrap.classList.toggle('hidden', allDone);
  if (abandonCb) abandonCb.checked = !allDone;
  if (forceWrap) forceWrap.classList.remove('force-highlight');
  if (forceCb) forceCb.checked = false;
  if (confirmBtn) confirmBtn.textContent = formatNumber(targets.length) + ' 件を一括削除';
  if (errEl) {
    errEl.textContent = '';
    errEl.classList.add('hidden');
  }
  if (typeof dlg.showModal === 'function' && !dlg.open) {
    dlg.showModal();
  }
  if (typeof renderPermissions === 'function') {
    renderPermissions();
  }
}

function openDoneClearDialog() {
  const doneCards = getVisibleFilteredCards().filter(
    c => canonicalLaneForCard(c, state.pendingPermissions) === 'done'
  );
  openBatchDeleteDialog(doneCards, 'Done カード一斉削除');
}

function openSelectedBulkDeleteDialog() {
  const selected = getVisibleFilteredCards().filter(
    c => selectedBulkCardIds.has(cardIdOf(c))
  );
  openBatchDeleteDialog(selected, '選択カードの一括削除');
}

async function confirmCardDeleteDialog() {
  if (!pendingDeleteTarget) return;
  const dlg = document.getElementById('card-delete-dialog');
  const editorDlg = document.getElementById('card-editor-dialog');
  const abandonCb = document.getElementById('delete-abandon-checkbox');
  const forceWrap = document.getElementById('delete-force-wrap');
  const forceCb = document.getElementById('delete-force-checkbox');
  const errEl = document.getElementById('delete-error');
  if (errEl) {
    errEl.textContent = '';
    errEl.classList.add('hidden');
  }
  const force = Boolean(forceCb && forceCb.checked);
  try {
    if (pendingDeleteTarget.mode === 'batch') {
      const abandonChange = pendingDeleteTarget.allDone
        ? false
        : Boolean(abandonCb && abandonCb.checked);
      const res = await batchDeleteCardsApi({
        cardIds: pendingDeleteTarget.cardIds,
        abandonChange,
        force
      });
      const deletedIds = Array.isArray(res && res.deletedCardIds) ? res.deletedCardIds : [];
      const failedCards = Array.isArray(res && res.failedCards) ? res.failedCards : [];
      for (const id of deletedIds) {
        removeCardFromState(id);
        selectedBulkCardIds.delete(id);
      }
      renderKanbanBoard();
      scheduleStateOnlyRefresh();
      if (failedCards.length > 0) {
        const failedIds = failedCards.map(f => f.cardId).filter(Boolean);
        pendingDeleteTarget.cardIds = failedIds;
        const remainingCards = getVisibleFilteredCards().filter(
          c => failedIds.includes(cardIdOf(c))
        );
        renderDeleteTargetList(remainingCards);
        const detailText = failedCards
          .map(f => (f.cardId || '?') + ': ' + (f.message || f.reason || '削除失敗'))
          .join(' / ');
        const hint = force ? '' : '（「強制削除 (force)」にチェックを入れて再試行できます）';
        if (errEl) {
          errEl.textContent =
            formatNumber(deletedIds.length) + ' 件削除、' + formatNumber(failedCards.length) + ' 件失敗: ' + detailText + ' ' + hint;
          errEl.classList.remove('hidden');
        }
        if (!force && forceWrap) {
          forceWrap.classList.add('force-highlight');
        }
        const confirmBtn = document.getElementById('btn-delete-confirm');
        if (confirmBtn) confirmBtn.textContent = '残り ' + formatNumber(failedIds.length) + ' 件を削除';
        showToast(formatNumber(deletedIds.length) + ' 件削除しましたが、' + formatNumber(failedCards.length) + ' 件が失敗しました', 'warn');
        return;
      }
      showToast(formatNumber(deletedIds.length) + ' 件のカードを削除しました', 'ok');
      pendingDeleteTarget = null;
      if (kanbanBulkMode && selectedBulkCardIds.size === 0) {
        kanbanBulkMode = false;
        updateBulkDeleteControls();
      }
      if (dlg && dlg.open) dlg.close();
      if (editorDlg && editorDlg.open) editorDlg.close();
      return;
    }

    const abandonChange = pendingDeleteTarget.isDone
      ? false
      : Boolean(abandonCb && abandonCb.checked);
    const cid = pendingDeleteTarget.cardId;
    await deleteCardApi(cid, abandonChange, force);
    removeCardFromState(cid);
    selectedBulkCardIds.delete(cid);
    showToast('カードを削除しました: ' + cid, 'ok');
    pendingDeleteTarget = null;
    if (dlg && dlg.open) dlg.close();
    if (editorDlg && editorDlg.open) editorDlg.close();
    renderKanbanBoard();
    scheduleStateOnlyRefresh();
  } catch (err) {
    const msg = String((err && err.message) || err || 'Unknown error');
    const isConstraintErr = !force && (
      msg.includes('REFERENCED_BY_DEPENDENT_CARDS') ||
      msg.includes('TASK_HAS_DESCENDANTS') ||
      msg.includes('CARD_ACTIVE') ||
      (err && err.status === 409)
    );
    if (errEl) {
      errEl.textContent = isConstraintErr
        ? (msg + ' — 「強制削除 (force)」にチェックを入れて再試行できます。')
        : msg;
      errEl.classList.remove('hidden');
    }
    if (isConstraintErr && forceWrap) {
      forceWrap.classList.add('force-highlight');
    }
    showToast('カード削除エラー: ' + msg, 'error');
  }
}

// Right Pane Tab 2 (Shared Notes) & Settings Dialog Section 3 (Profile Management CRUD) ([D-1421], [D-1422], [D-3301], [D-3302], [D-3307]).

// --- Tab 2: Shared Text Board ---

function setSharedBoardViewMode(mode) {
  sharedBoardViewMode = mode === 'edit' || mode === 'preview' ? mode : 'split';
  const ws = document.getElementById('shared-board-workspace');
  if (ws) {
    ws.className = 'sb-workspace mode-' + sharedBoardViewMode;
  }
  const map = {
    edit: 'btn-sb-mode-edit',
    preview: 'btn-sb-mode-preview',
    split: 'btn-sb-mode-split'
  };
  for (const [k, id] of Object.entries(map)) {
    const btn = document.getElementById(id);
    if (btn) btn.classList.toggle('active', k === sharedBoardViewMode);
  }
  updateSharedBoardPreview();
}

function updateSharedBoardPreview() {
  const editor = document.getElementById('shared-board-editor');
  const preview = document.getElementById('shared-board-preview');
  if (!preview) return;
  renderSafeMarkdown(preview, editor ? editor.value : '');
}

function renderSharedBoardTab() {
  const notice = document.getElementById('shared-board-mode-a-notice');
  const wrap = document.getElementById('shared-board-content-wrap');
  if (notice) notice.classList.toggle('hidden', state.botMode);
  if (wrap) wrap.classList.toggle('hidden', !state.botMode);
  if (!state.botMode) return;

  const sel = document.getElementById('shared-board-selector');
  if (sel) {
    sel.replaceChildren();
    if (sharedBoardsList.length === 0) {
      const opt = document.createElement('option');
      opt.value = '';
      opt.textContent = '(保存済みボードなし)';
      sel.appendChild(opt);
    } else {
      for (const b of sharedBoardsList) {
        const opt = document.createElement('option');
        opt.value = b.boardId;
        opt.textContent = (b.title || b.boardId) + ' (' + b.boardId + ')';
        sel.appendChild(opt);
      }
      if (activeSharedBoardId) sel.value = activeSharedBoardId;
    }
  }

  const titleEl = document.getElementById('shared-board-title');
  const metaEl = document.getElementById('shared-board-meta');
  const editorEl = document.getElementById('shared-board-editor');
  if (activeSharedBoard) {
    if (titleEl && !sharedBoardDirty) titleEl.value = activeSharedBoard.title || '';
    if (editorEl && !sharedBoardDirty) editorEl.value = activeSharedBoard.contentMarkdown || '';
    if (metaEl) {
      const by = activeSharedBoard.lastEditedById
        ? ('@' + activeSharedBoard.lastEditedById)
        : (activeSharedBoard.lastEditedByActorType || '-');
      const at = formatDateTime(activeSharedBoard.updatedAtUtc);
      metaEl.textContent = '最終更新: ' + by + ' (' + at + ')';
    }
  } else if (metaEl) {
    metaEl.textContent = '最終更新: -';
  }

  const extBanner = document.getElementById('shared-board-external-banner');
  const extMsg = document.getElementById('shared-board-external-msg');
  if (extBanner) {
    extBanner.classList.toggle('hidden', !pendingExternalBoardUpdate);
    if (pendingExternalBoardUpdate && extMsg) {
      const who = pendingExternalBoardUpdate.actorId || 'Bot';
      extMsg.textContent = '@' + who + ' がボードを更新しました。';
    }
  }

  updateSharedBoardPreview();
}

async function refreshSharedBoards({ force = false } = {}) {
  if (!state.botMode) return;
  if (!force && !sharedBoardsStale) return;
  try {
    const listRes = await api('/api/shared_boards', 'GET');
    sharedBoardsList = Array.isArray(listRes.boards) ? listRes.boards : [];
    activeSharedBoardId = listRes.activeBoardId || (sharedBoardsList[0] && sharedBoardsList[0].boardId) || null;
    sharedBoardsStale = false;
    if (activeSharedBoardId) {
      await loadSharedBoard(activeSharedBoardId, { activate: false });
    } else {
      activeSharedBoard = null;
      sharedBoardDirty = false;
      renderSharedBoardTab();
    }
  } catch (err) {
    console.error('Failed to refresh shared boards:', err);
  }
}

async function loadSharedBoard(boardId, { activate = true } = {}) {
  if (!state.botMode || !boardId) return;
  try {
    const res = activate
      ? await api('/api/shared_boards/activate', 'POST', { boardId })
      : await api('/api/shared_boards/get?boardId=' + encodeURIComponent(boardId), 'GET');
    activeSharedBoardId = res.activeBoardId || boardId;
    activeSharedBoard = res.board || null;
    sharedBoardDirty = false;
    pendingExternalBoardUpdate = null;
    renderSharedBoardTab();
  } catch (err) {
    showToast('共有ボード読込エラー: ' + err.message, 'error');
  }
}

async function saveSharedBoard(mode = 'overwrite') {
  if (!state.botMode) return;
  const title = (document.getElementById('shared-board-title')?.value || '').trim();
  const contentMarkdown = document.getElementById('shared-board-editor')?.value || '';
  try {
    const res = await api('/api/shared_boards/save', 'POST', {
      boardId: activeSharedBoardId || undefined,
      title: title || 'Shared Notes',
      contentMarkdown: mode === 'clear' ? '' : contentMarkdown,
      mode,
      setActive: true
    });
    activeSharedBoardId = res.activeBoardId || (res.board && res.board.boardId) || activeSharedBoardId;
    activeSharedBoard = res.board || activeSharedBoard;
    sharedBoardDirty = false;
    pendingExternalBoardUpdate = null;
    sharedBoardsStale = true;
    await refreshSharedBoards({ force: true });
    showToast(mode === 'clear' ? '共有ボード本文をクリアしました' : '共有ボードを保存しました', 'ok');
  } catch (err) {
    showToast('共有ボード保存エラー: ' + err.message, 'error');
  }
}

async function createNewSharedBoard() {
  if (!state.botMode) return;
  const title = 'Notes ' + new Date().toISOString().slice(0, 10);
  const boardId = 'board_' + Date.now();
  try {
    const res = await api('/api/shared_boards/save', 'POST', {
      boardId,
      title,
      contentMarkdown: '# ' + title + '\n\n',
      mode: 'overwrite',
      setActive: true
    });
    activeSharedBoardId = res.activeBoardId || boardId;
    activeSharedBoard = res.board || null;
    sharedBoardDirty = false;
    pendingExternalBoardUpdate = null;
    sharedBoardsStale = true;
    await refreshSharedBoards({ force: true });
    showToast('新規共有ボードを作成しました', 'ok');
  } catch (err) {
    showToast('新規ボード作成エラー: ' + err.message, 'error');
  }
}

async function deleteCurrentSharedBoard() {
  if (!state.botMode || !activeSharedBoardId) return;
  try {
    await api('/api/shared_boards/delete', 'POST', { boardId: activeSharedBoardId });
    activeSharedBoardId = null;
    activeSharedBoard = null;
    sharedBoardDirty = false;
    pendingExternalBoardUpdate = null;
    sharedBoardsStale = true;
    await refreshSharedBoards({ force: true });
    showToast('共有ボードを削除しました', 'ok');
  } catch (err) {
    showToast('共有ボード削除エラー: ' + err.message, 'error');
  }
}

function handleSharedBoardEvent(msg) {
  const payload = msg.params || msg;
  const board = payload.board || null;
  const eventKind = payload.eventKind || '';
  const actorId = payload.actorId || (board && board.lastEditedById) || 'bot';

  if (board && board.boardId) {
    const idx = sharedBoardsList.findIndex(b => b.boardId === board.boardId);
    const summary = {
      boardId: board.boardId,
      title: board.title,
      createdAtUtc: board.createdAtUtc,
      updatedAtUtc: board.updatedAtUtc,
      lastEditedByActorType: board.lastEditedByActorType,
      lastEditedById: board.lastEditedById
    };
    if (idx >= 0) sharedBoardsList[idx] = summary;
    else sharedBoardsList.unshift(summary);

    if (!activeSharedBoardId || activeSharedBoardId === board.boardId || eventKind === 'board_activated') {
      if (sharedBoardDirty && activeSharedBoardId === board.boardId) {
        pendingExternalBoardUpdate = { actorId, board };
      } else {
        activeSharedBoardId = board.boardId;
        activeSharedBoard = board;
        pendingExternalBoardUpdate = null;
      }
    }
  } else if (eventKind === 'board_deleted' && payload.boardId) {
    sharedBoardsList = sharedBoardsList.filter(b => b.boardId !== payload.boardId);
    if (activeSharedBoardId === payload.boardId) {
      activeSharedBoardId = payload.activeBoardId || null;
      activeSharedBoard = null;
    }
  }

  markTabUnread('shared-board');
  pushUnifiedLog('shared_board', eventKind || 'shared_board_event', (board && board.boardId) || payload.boardId || '');
  renderSharedBoardTab();
}

// --- Tab 3: Profile Settings CRUD ([D-1422]) ---

function renderProfileIconPresets() {
  const grid = document.getElementById('pf-icon-presets');
  const prev = document.getElementById('pf-icon-preview');
  if (prev) {
    renderAvatarInto(prev, {
      personaId: document.getElementById('pf-persona-id')?.value || 'new',
      displayName: document.getElementById('pf-display-name')?.value || 'Bot',
      icon: profileEditorIcon
    });
  }
  if (!grid) return;
  grid.replaceChildren();
  for (const preset of ICON_PRESETS) {
    const btn = document.createElement('button');
    btn.type = 'button';
    btn.className = 'icon-preset-btn' + (profileEditorIcon === preset.value ? ' active' : '');
    btn.textContent = preset.glyph + ' ' + preset.label;
    btn.addEventListener('click', () => {
      profileEditorIcon = preset.value;
      renderProfileIconPresets();
    });
    grid.appendChild(btn);
  }
}

function renderProfileMdArea() {
  const editor = document.getElementById('pf-md-editor');
  const preview = document.getElementById('pf-md-preview');
  const editBtn = document.getElementById('btn-pf-md-edit');
  const prevBtn = document.getElementById('btn-pf-md-preview');

  if (editor) {
    editor.value = profileFileDrafts[profileEditorActiveFile] || '';
    editor.classList.toggle('hidden', profileEditorMdPreview);
  }
  if (preview) {
    preview.classList.toggle('hidden', !profileEditorMdPreview);
    if (profileEditorMdPreview) {
      renderSafeMarkdown(preview, profileFileDrafts[profileEditorActiveFile] || '');
    }
  }
  if (editBtn) editBtn.classList.toggle('active', !profileEditorMdPreview);
  if (prevBtn) prevBtn.classList.toggle('active', profileEditorMdPreview);

  document.querySelectorAll('#pf-md-tabs button').forEach(btn => {
    btn.classList.toggle('active', btn.getAttribute('data-file') === profileEditorActiveFile);
  });
}

function enterProfileNewMode() {
  profileEditorIsNew = true;
  profileEditorIcon = 'preset:coder';
  profileFileDrafts = {
    'SOUL.md': '# New Persona\n\n役割と性格を記述してください。\n',
    'AGENTS.md': '専門領域の行動ルールを記述してください。\n',
    'MEMORY.md': '',
    'WORKSPACE.md': (inspectedPersona && inspectedPersona.files && inspectedPersona.files['WORKSPACE.md'] && inspectedPersona.files['WORKSPACE.md'].content) || ''
  };
  const setVal = (id, val) => {
    const el = document.getElementById(id);
    if (el) el.value = val == null ? '' : String(val);
  };
  setVal('pf-persona-id', '');
  setVal('pf-display-name', '');
  setVal('pf-preferred-model', '');
  setVal('pf-fallback-model', '');
  setVal('pf-reasoning-effort', '');
  setVal('pf-temperature', '');
  setVal('pf-allowed-tools', '');
  setVal('pf-writable-subpaths', '');
  renderProfilesTab();
}

function populateProfileFormFromInspected(data) {
  if (!data) return;
  const manifest = data.manifest || {};
  const setVal = (id, val) => {
    const el = document.getElementById(id);
    if (el) el.value = val == null ? '' : String(val);
  };
  setVal('pf-persona-id', data.personaId || selectedPersonaId || 'default');
  setVal('pf-display-name', data.displayName || manifest.displayName || '');
  setVal('pf-preferred-model', manifest.preferredModel || data.preferredModel || '');
  setVal('pf-fallback-model', manifest.fallbackModel || '');
  setVal('pf-reasoning-effort', manifest.preferredReasoningEffort || '');
  setVal('pf-temperature', manifest.temperature != null ? manifest.temperature : '');
  setVal('pf-allowed-tools', Array.isArray(manifest.allowedTools) ? manifest.allowedTools.join('\n') : '');
  setVal('pf-writable-subpaths', Array.isArray(manifest.writableSubpaths) ? manifest.writableSubpaths.join('\n') : '');

  const rawIcon = String(data.icon || manifest.icon || '').trim();
  const isValidIcon =
    ICON_PRESETS.some(p => p.value === rawIcon) ||
    /^data:image\/(png|jpeg|webp|gif);base64,[A-Za-z0-9+/=]+$/i.test(rawIcon) ||
    /^[A-Za-z0-9]{1,4}$/.test(rawIcon);
  profileEditorIcon = isValidIcon ? rawIcon : '';
  const files = data.files || {};
  profileFileDrafts = {
    'SOUL.md': (files['SOUL.md'] && files['SOUL.md'].content) || '',
    'AGENTS.md': (files['AGENTS.md'] && files['AGENTS.md'].content) || '',
    'MEMORY.md': (files['MEMORY.md'] && files['MEMORY.md'].content) || '',
    'WORKSPACE.md': (files['WORKSPACE.md'] && files['WORKSPACE.md'].content) || ''
  };
}

function renderProfilesTab() {
  const notice = document.getElementById('profiles-mode-a-notice');
  const wrap = document.getElementById('profiles-content-wrap');
  if (notice) notice.classList.toggle('hidden', state.botMode);
  if (wrap) wrap.classList.toggle('hidden', !state.botMode);
  if (!state.botMode) return;

  const targetSel = document.getElementById('pf-target-selector');
  if (targetSel) {
    targetSel.replaceChildren();
    if (profileEditorIsNew) {
      const newOpt = document.createElement('option');
      newOpt.value = '__new__';
      newOpt.textContent = '(新規プロファイル作成中)';
      newOpt.selected = true;
      targetSel.appendChild(newOpt);
    }
    const personasList = Array.isArray(state.personas) && state.personas.length > 0
      ? state.personas
      : [{ personaId: selectedPersonaId || 'default', displayName: selectedPersonaId || 'default' }];
    const seenPids = new Set();
    for (const p of personasList) {
      const pid = String((p && p.personaId) || '').trim();
      if (!pid || pid === 'mode_a' || seenPids.has(pid)) continue;
      seenPids.add(pid);
      const opt = document.createElement('option');
      opt.value = pid;
      opt.textContent = p.displayName
        ? (p.displayName + ' (@' + pid + ')')
        : ('@' + pid);
      targetSel.appendChild(opt);
    }
    const activePid = selectedPersonaId || 'default';
    if (!profileEditorIsNew && !seenPids.has(activePid)) {
      const fallbackOpt = document.createElement('option');
      fallbackOpt.value = activePid;
      fallbackOpt.textContent = '@' + activePid;
      targetSel.appendChild(fallbackOpt);
    }
    targetSel.value = profileEditorIsNew ? '__new__' : activePid;
  }

  const modeLabel = document.getElementById('profile-editor-mode-label');
  const idInput = document.getElementById('pf-persona-id');
  const delBtn = document.getElementById('btn-profile-delete');

  if (modeLabel) {
    modeLabel.textContent = profileEditorIsNew
      ? '新規プロファイル作成'
      : ('プロファイル編集: ' + (selectedPersonaId || 'default'));
  }
  if (idInput) {
    idInput.readOnly = !profileEditorIsNew;
  }
  if (delBtn) {
    const canDelete = !profileEditorIsNew && selectedPersonaId && selectedPersonaId !== 'default';
    delBtn.classList.toggle('hidden', !canDelete);
  }

  renderProfileIconPresets();
  renderProfileMdArea();
}

async function inspectSelectedPersona({ force = false } = {}) {
  if (!state.botMode) return;
  if (!force && !personaInspectorStale && loadedPersonaInspectorId === selectedPersonaId && inspectedPersona !== null) {
    return;
  }
  const targetId = selectedPersonaId || 'default';
  try {
    const res = await api('/api/personas/inspect?personaId=' + encodeURIComponent(targetId), 'GET');
    inspectedPersona = res;
    loadedPersonaInspectorId = targetId;
    personaInspectorStale = false;
    if (!profileEditorIsNew) {
      populateProfileFormFromInspected(res);
    }
    renderProfilesTab();
    if (typeof renderGrowthTab === 'function') renderGrowthTab();
  } catch (err) {
    console.error('Failed to inspect persona:', err);
  }
}

async function submitProfileForm() {
  if (!state.botMode) return;
  const pid = (document.getElementById('pf-persona-id')?.value || '').trim();
  if (!pid) {
    showToast('Persona ID を入力してください', 'error');
    return;
  }
  const parseList = (raw) => {
    const items = String(raw || '').split(/[\n,]/).map(s => s.trim()).filter(Boolean);
    return items.length > 0 ? items : null;
  };
  const tempRaw = (document.getElementById('pf-temperature')?.value || '').trim();
  const temperature = tempRaw !== '' ? parseFloat(tempRaw) : null;

  const payload = {
    personaId: pid,
    displayName: (document.getElementById('pf-display-name')?.value || '').trim() || undefined,
    icon: profileEditorIcon || null,
    preferredModel: (document.getElementById('pf-preferred-model')?.value || '').trim() || null,
    fallbackModel: (document.getElementById('pf-fallback-model')?.value || '').trim() || null,
    preferredReasoningEffort: (document.getElementById('pf-reasoning-effort')?.value || '').trim() || null,
    temperature: Number.isFinite(temperature) ? temperature : null,
    allowedTools: parseList(document.getElementById('pf-allowed-tools')?.value),
    writableSubpaths: parseList(document.getElementById('pf-writable-subpaths')?.value),
    soulMd: profileFileDrafts['SOUL.md'],
    agentsMd: profileFileDrafts['AGENTS.md'],
    memoryMd: profileFileDrafts['MEMORY.md'],
    workspaceMd: profileFileDrafts['WORKSPACE.md']
  };

  try {
    if (profileEditorIsNew) {
      await api('/api/personas/create', 'POST', payload);
      selectedPersonaId = pid;
      profileEditorIsNew = false;
      showToast('プロファイルを作成しました: @' + pid, 'ok');
    } else {
      await api('/api/personas/update', 'POST', payload);
      showToast('プロファイルを保存しました: @' + pid, 'ok');
    }
    personaInspectorStale = true;
    await refreshStateOnly();
    await inspectSelectedPersona({ force: true });
  } catch (err) {
    showToast('プロファイル保存エラー: ' + err.message, 'error');
  }
}

async function deleteSelectedPersona() {
  if (!state.botMode || !selectedPersonaId || selectedPersonaId === 'default') return;
  try {
    await api('/api/personas/delete', 'POST', { personaId: selectedPersonaId });
    showToast('プロファイルをアーカイブ削除しました: @' + selectedPersonaId, 'ok');
    selectedPersonaId = 'default';
    personaInspectorStale = true;
    await refreshStateOnly();
    await inspectSelectedPersona({ force: true });
  } catch (err) {
    showToast('プロファイル削除エラー: ' + err.message, 'error');
  }
}

// Right Pane Tab 3 (Skills & Learning History) & Tab 4 (Logs & Processes) ([D-1423], [D-3302]..[D-3304]).

async function refreshGrowthStatus({ force = false } = {}) {
  if (!state.botMode) return;
  if (!force && !growthStatusStale) return;
  try {
    const res = await api('/api/growth/status?limit=30', 'GET');
    growthStatusData = {
      personas: Array.isArray(res.personas) ? res.personas : [],
      recentJobs: Array.isArray(res.recentJobs) ? res.recentJobs : []
    };
    growthStatusStale = false;

    for (const p of growthStatusData.personas) {
      const act = getPersonaActivity(p.personaId);
      act.reflecting = Boolean(p.isReflecting);
    }
    renderLeftBotList();
    renderGrowthTab();
  } catch (err) {
    console.error('Failed to refresh growth status:', err);
  }
}

async function refreshGrowthTimeline({ force = false } = {}) {
  if (!state.botMode) return;
  if (!force && !growthTimelineStale) return;
  try {
    const res = await api('/api/growth/timeline', 'GET');
    growthData = {
      commits: Array.isArray(res.commits) ? res.commits : [],
      conflictPendingJobs: Array.isArray(res.conflictPendingJobs) ? res.conflictPendingJobs : [],
      sharedSkillProposals: Array.isArray(res.sharedSkillProposals) ? res.sharedSkillProposals : []
    };
    growthTimelineStale = false;
    renderGrowthTab();
  } catch (err) {
    console.error('Failed to refresh growth timeline:', err);
  }
}

async function triggerReflectNow() {
  if (!state.botMode) return;
  const sel = document.getElementById('growth-reflect-persona');
  const personaId = (sel && sel.value) || selectedPersonaId || 'default';
  try {
    await api('/api/growth/reflect', 'POST', { personaId, wait: false });
    showToast('学習ジョブを起動しました: @' + personaId, 'ok');
    growthStatusStale = true;
    await refreshGrowthStatus({ force: true });
  } catch (err) {
    showToast('学習実行エラー: ' + err.message, 'error');
  }
}

async function promoteSkill(personaId, skillName) {
  try {
    await api('/api/skills/promote', 'POST', { personaId, skillName });
    showToast('共有スキルへ昇格しました: ' + skillName, 'ok');
    personaInspectorStale = true;
    growthTimelineStale = true;
    await Promise.all([
      inspectSelectedPersona({ force: true }),
      refreshGrowthTimeline({ force: true })
    ]);
  } catch (err) {
    showToast('スキル昇格エラー: ' + err.message, 'error');
  }
}

async function revertGrowthItem({ changeId, jobId }) {
  try {
    await api('/api/growth/revert', 'POST', {
      changeId: changeId || undefined,
      jobId: jobId || undefined
    });
    showToast('変更を取り消しました', 'ok');
    personaInspectorStale = true;
    growthTimelineStale = true;
    growthStatusStale = true;
    await Promise.all([
      inspectSelectedPersona({ force: true }),
      refreshGrowthTimeline({ force: true }),
      refreshGrowthStatus({ force: true })
    ]);
  } catch (err) {
    showToast('取り消しエラー: ' + err.message, 'error');
  }
}

function renderGrowthTab() {
  const notice = document.getElementById('growth-mode-a-notice');
  const wrap = document.getElementById('growth-content-wrap');
  if (notice) notice.classList.toggle('hidden', state.botMode);
  if (wrap) wrap.classList.toggle('hidden', !state.botMode);
  if (!state.botMode) return;

  // Reflect target persona select
  const sel = document.getElementById('growth-reflect-persona');
  if (sel) {
    const prev = sel.value;
    sel.replaceChildren();
    for (const p of getEffectivePersonasList()) {
      if (p.personaId === 'mode_a') continue;
      const opt = document.createElement('option');
      opt.value = p.personaId;
      opt.textContent = '@' + p.personaId;
      sel.appendChild(opt);
    }
    if (prev && Array.from(sel.options).some(o => o.value === prev)) {
      sel.value = prev;
    } else if (selectedPersonaId) {
      sel.value = selectedPersonaId;
    }
  }

  // Section A1: Buffers & Timers Table
  const tableWrap = document.getElementById('growth-buffers-table');
  if (tableWrap) {
    tableWrap.replaceChildren();
    const pList = growthStatusData.personas || [];
    if (pList.length === 0) {
      const empty = document.createElement('div');
      empty.className = 'muted-text';
      empty.textContent = '学習ジョブの状態データがありません。「状態更新」を押して取得してください。';
      tableWrap.appendChild(empty);
    } else {
      const table = document.createElement('table');
      table.className = 'growth-table';
      const thead = document.createElement('thead');
      const hr = document.createElement('tr');
      const cols = ['Persona', '状態', '未蒸留ターン', '摩擦', '残り時間', '直近結果'];
      cols.forEach((col, idx) => {
        const th = document.createElement('th');
        if (idx === 2 || idx === 3 || idx === 4) {
          th.className = 'col-num';
        }
        th.textContent = col;
        hr.appendChild(th);
      });
      thead.appendChild(hr);
      table.appendChild(thead);

      const tbody = document.createElement('tbody');
      for (const p of pList) {
        const tr = document.createElement('tr');
        const buf = p.pendingBuffer || {};
        const timer = p.idleTimer || {};
        const last = p.lastCompletedOrTerminalJob || null;

        const statusLabel = p.isReflecting
          ? '学習中'
          : (timer.active ? '待機タイマー' : '待機中');
        const remSec = timer.active
          ? (formatNumber(Math.ceil((timer.remainingMs || 0) / 1000)) + 's')
          : '-';
        const lastSummary = last
          ? (last.status + (last.noopReason ? (' (' + last.noopReason + ')') : (last.errorMessage ? (' (' + last.errorMessage + ')') : '')))
          : '-';

        const rowVals = [
          '@' + p.personaId,
          statusLabel,
          formatNumber(buf.bufferedTurnCount || 0),
          formatNumber(buf.bufferedFrictionCount || 0),
          remSec,
          lastSummary
        ];
        rowVals.forEach((val, idx) => {
          const td = document.createElement('td');
          if (idx === 2 || idx === 3 || idx === 4) {
            td.className = 'col-num';
          }
          td.textContent = val;
          tr.appendChild(td);
        });
        tbody.appendChild(tr);
      }
      table.appendChild(tbody);
      tableWrap.appendChild(table);
    }
  }

  // Section A2: Recent Jobs List
  const jobsEl = document.getElementById('growth-jobs-list');
  if (jobsEl) {
    jobsEl.replaceChildren();
    const jobs = growthStatusData.recentJobs || [];
    if (jobs.length === 0) {
      const empty = document.createElement('div');
      empty.className = 'muted-text';
      empty.textContent = 'ジョブ履歴はまだありません。';
      jobsEl.appendChild(empty);
    } else {
      for (const job of jobs) {
        const item = document.createElement('div');
        item.className = 'msg-item event';

        const head = document.createElement('div');
        head.className = 'badge-row';
        const stBadge = document.createElement('span');
        const st = String(job.status || '');
        stBadge.className = 'badge ' + (
          st === 'running' ? 'purple' :
          st === 'completed' ? 'ok' :
          st === 'conflict_pending' ? 'conflict' :
          st === 'failed' ? 'failed' : 'accent'
        );
        stBadge.textContent = st.toUpperCase();
        head.appendChild(stBadge);

        const idSpan = document.createElement('strong');
        idSpan.textContent = job.jobId + ' (@' + job.personaId + ')';
        head.appendChild(idSpan);

        if (job.triggerReason) {
          const trBadge = document.createElement('span');
          trBadge.className = 'badge';
          trBadge.textContent = job.triggerReason;
          head.appendChild(trBadge);
        }
        if (st === 'running') {
          const wsBadge = document.createElement('span');
          wsBadge.className = 'badge purple';
          wsBadge.textContent = 'ws-retro-' + job.jobId;
          head.appendChild(wsBadge);
        }
        item.appendChild(head);

        const details = [];
        if (Array.isArray(job.mutatedSkills) && job.mutatedSkills.length > 0) {
          details.push('更新スキル: ' + job.mutatedSkills.join(', '));
        }
        if (job.noopReason) details.push('noopReason: ' + job.noopReason);
        if (job.errorMessage) details.push('error: ' + job.errorMessage);
        if (Array.isArray(job.conflictedFiles) && job.conflictedFiles.length > 0) {
          details.push('conflictedFiles: ' + job.conflictedFiles.join(', '));
        }
        if (details.length > 0) {
          const body = document.createElement('div');
          body.className = 'card-sub';
          body.textContent = details.join(' | ');
          item.appendChild(body);
        }

        if (st === 'conflict_pending') {
          const actions = document.createElement('div');
          actions.className = 'card-actions';
          const discardBtn = document.createElement('button');
          discardBtn.type = 'button';
          discardBtn.className = 'danger-ghost small';
          discardBtn.textContent = '競合ジョブを破棄';
          discardBtn.addEventListener('click', () => revertGrowthItem({ jobId: job.jobId }));
          actions.appendChild(discardBtn);
          item.appendChild(actions);
        }

        jobsEl.appendChild(item);
      }
    }
  }

  // Section B: Skills & Shared Promotion
  const skillsEl = document.getElementById('persona-skills-list');
  if (skillsEl) {
    skillsEl.replaceChildren();
    const personal = (inspectedPersona && Array.isArray(inspectedPersona.personalSkills)) ? inspectedPersona.personalSkills : [];
    const shared = (inspectedPersona && Array.isArray(inspectedPersona.sharedSkills)) ? inspectedPersona.sharedSkills : [];
    const allSkills = [
      ...personal.map(s => Object.assign({}, s, { _scope: 'personal' })),
      ...shared.map(s => Object.assign({}, s, { _scope: 'shared' }))
    ];
    if (allSkills.length === 0) {
      const empty = document.createElement('div');
      empty.className = 'muted-text';
      empty.textContent = '登録済みスキルはまだありません。';
      skillsEl.appendChild(empty);
    } else {
      for (const sk of allSkills) {
        const card = document.createElement('div');
        card.className = 'msg-item';

        const head = document.createElement('div');
        head.className = 'badge-row';
        const nameEl = document.createElement('strong');
        nameEl.textContent = sk.name || '(unnamed)';
        head.appendChild(nameEl);

        const matBadge = document.createElement('span');
        matBadge.className = 'badge ' + (sk._scope === 'shared' ? 'ok' : 'accent');
        matBadge.textContent = sk._scope === 'shared' ? 'SHARED' : String(sk.maturity || 'tentative').toUpperCase();
        head.appendChild(matBadge);

        const stats = sk.stats || {};
        const statSpan = document.createElement('span');
        statSpan.className = 'muted-text tabular-nums';
        statSpan.textContent =
          'act:' + formatNumber(stats.activated_count || 0) +
          ' ok:' + formatNumber(stats.success_count || 0) +
          ' rw:' + formatNumber(stats.rework_count || 0);
        head.appendChild(statSpan);
        card.appendChild(head);

        if (sk.description) {
          const desc = document.createElement('div');
          desc.className = 'card-sub';
          desc.textContent = sk.description;
          card.appendChild(desc);
        }

        if (sk.bodyMarkdown) {
          const det = document.createElement('details');
          const sum = document.createElement('summary');
          sum.className = 'muted-text';
          sum.textContent = 'SKILL.md プレビュー';
          det.appendChild(sum);
          const mdDiv = document.createElement('div');
          mdDiv.className = 'md-body';
          renderSafeMarkdown(mdDiv, sk.bodyMarkdown);
          det.appendChild(mdDiv);
          card.appendChild(det);
        }

        if (sk._scope === 'personal' && (sk.maturity === 'verified' || sk.maturity === 'core')) {
          const actions = document.createElement('div');
          actions.className = 'card-actions';
          const promBtn = document.createElement('button');
          promBtn.type = 'button';
          promBtn.className = 'subtle small';
          promBtn.textContent = '共有スキルへ昇格';
          promBtn.addEventListener('click', () => {
            promoteSkill(selectedPersonaId || 'default', sk.name);
          });
          actions.appendChild(promBtn);
          card.appendChild(actions);
        }

        skillsEl.appendChild(card);
      }
    }
  }

  // Section C: Growth Timeline & Safe Revert
  const tlEl = document.getElementById('growth-timeline-list');
  if (tlEl) {
    tlEl.replaceChildren();
    const commits = growthData.commits || [];
    if (commits.length === 0) {
      const empty = document.createElement('div');
      empty.className = 'muted-text';
      empty.textContent = '[growth:*] / [genesis:*] コミット履歴はまだありません。';
      tlEl.appendChild(empty);
    } else {
      for (const c of commits) {
        const item = document.createElement('div');
        item.className = 'msg-item';

        const head = document.createElement('div');
        head.className = 'badge-row';
        const cid = document.createElement('span');
        cid.className = 'badge purple';
        cid.textContent = c.changeId || '-';
        head.appendChild(cid);
        const pid = document.createElement('strong');
        pid.textContent = '@' + (c.personaId || 'default');
        head.appendChild(pid);
        const ts = document.createElement('span');
        ts.className = 'muted-text tabular-nums';
        const formattedTs = formatDateTime(c.timestamp);
        ts.textContent = formattedTs !== '-' ? formattedTs : (c.timestamp || '-');
        head.appendChild(ts);
        item.appendChild(head);

        const desc = document.createElement('div');
        desc.className = 'msg-body';
        desc.textContent = c.description || '';
        item.appendChild(desc);

        if (Array.isArray(c.changedFiles) && c.changedFiles.length > 0) {
          const files = document.createElement('div');
          files.className = 'card-sub';
          files.textContent = 'Files: ' + c.changedFiles.join(', ');
          item.appendChild(files);
        }

        if (c.changeId) {
          const actions = document.createElement('div');
          actions.className = 'card-actions';
          const revBtn = document.createElement('button');
          revBtn.type = 'button';
          revBtn.className = 'danger-ghost small';
          revBtn.textContent = '変更を取り消す';
          revBtn.addEventListener('click', () => revertGrowthItem({ changeId: c.changeId }));
          actions.appendChild(revBtn);
          item.appendChild(actions);
        }

        tlEl.appendChild(item);
      }
    }
  }
}

// --- Tab 5: Logs & Processes ---

function renderLogsTab() {
  const procEl = document.getElementById('processes-list');
  if (procEl) {
    procEl.replaceChildren();
    const procs = Array.isArray(state.processes) ? state.processes : [];
    if (procs.length === 0) {
      const empty = document.createElement('div');
      empty.className = 'muted-text';
      empty.textContent = 'アクティブな子プロセスはありません (Lead PID 1 待機中)。';
      procEl.appendChild(empty);
    } else {
      for (const pr of procs) {
        const item = document.createElement('div');
        item.className = 'msg-item';

        const head = document.createElement('div');
        head.className = 'badge-row';
        const pidBadge = document.createElement('span');
        pidBadge.className = 'badge accent tabular-nums';
        pidBadge.textContent = 'PID ' + (pr.pid != null ? formatNumber(pr.pid) : '-');
        head.appendChild(pidBadge);
        const nameEl = document.createElement('strong');
        nameEl.textContent = (pr.profile || pr.name || 'process') + ' [' + (pr.state || 'unknown') + ']';
        head.appendChild(nameEl);
        if (pr.step != null) {
          const stepSpan = document.createElement('span');
          stepSpan.className = 'muted-text tabular-nums';
          stepSpan.textContent = 'step ' + formatNumber(pr.step);
          head.appendChild(stepSpan);
        }
        item.appendChild(head);

        const actions = document.createElement('div');
        actions.className = 'card-actions';
        for (const [sig, cls] of [['SIGSTOP', 'subtle'], ['SIGCONT', 'subtle'], ['SIGKILL', 'danger-ghost']]) {
          const btn = document.createElement('button');
          btn.type = 'button';
          btn.className = cls + ' small';
          btn.textContent = sig;
          btn.addEventListener('click', async () => {
            try {
              await api('/api/signal', 'POST', { signal: sig, pid: pr.pid });
              showToast('シグナル送信: ' + sig + ' (PID ' + formatNumber(pr.pid) + ')', 'ok');
              scheduleStateOnlyRefresh();
            } catch (err) {
              showToast('シグナルエラー: ' + err.message, 'error');
            }
          });
          actions.appendChild(btn);
        }
        item.appendChild(actions);
        procEl.appendChild(item);
      }
    }
  }

  const logEl = document.getElementById('event-log-list');
  if (logEl) {
    const filter = document.getElementById('log-type-filter')?.value || 'all';
    logEl.replaceChildren();
    const filtered = filter === 'all'
      ? unifiedEventLogs
      : unifiedEventLogs.filter(e => e.category === filter);
    if (filtered.length === 0) {
      const empty = document.createElement('div');
      empty.className = 'muted-text';
      empty.textContent = 'イベントログはまだありません。';
      logEl.appendChild(empty);
    } else {
      for (let i = filtered.length - 1; i >= 0; i -= 1) {
        const ev = filtered[i];
        const row = document.createElement('div');
        row.className = 'msg-item event';
        const head = document.createElement('div');
        head.className = 'msg-head';
        const cat = document.createElement('span');
        cat.className = 'badge';
        cat.textContent = ev.category;
        head.appendChild(cat);
        const title = document.createElement('strong');
        title.textContent = ev.title;
        head.appendChild(title);
        const ts = document.createElement('span');
        ts.textContent = ev.timestamp;
        head.appendChild(ts);
        row.appendChild(head);
        if (ev.detail) {
          const det = document.createElement('div');
          det.className = 'card-sub';
          det.textContent = ev.detail;
          row.appendChild(det);
        }
        logEl.appendChild(row);
      }
    }
  }
}

// WebSocket Event-Scoped Refresh, DOM Event Wiring, Initialization, and Test Helpers ([D-1424]).

function handleWsMessage(msg) {
  if (!msg || typeof msg !== 'object') return;

  // 1. snapshot (initial connect / WS reconnect)
  if (msg.type === 'snapshot') {
    state = msg;
    if (state.botMode && Array.isArray(state.personas) && state.personas.length > 0) {
      if (!state.personas.some(p => p.personaId === selectedPersonaId)) {
        selectedPersonaId = state.personas[0].personaId || 'default';
      }
    } else if (!state.botMode) {
      selectedPersonaId = 'mode_a';
    }
    groupChatRunning = Boolean(state.activeGroupChat);
    syncActiveReviewCardIdsFromState();
    renderAll();
    refreshActiveChatHistory();
    if (state.botMode) {
      personaInspectorStale = true;
      growthTimelineStale = true;
      growthStatusStale = true;
      sharedBoardsStale = true;
      inspectSelectedPersona({ force: true });
      refreshGrowthTimeline({ force: true });
      refreshGrowthStatus({ force: true });
      refreshSharedBoards({ force: true });
    }
    return;
  }

  // 2. session_update (ZERO HTTP API calls)
  if (msg.type === 'session_update') {
    if (msg.method === '_fm_agent_os/auto_approval_event') {
      const p = (msg.params && typeof msg.params === 'object') ? msg.params : msg;
      const syscallName = p.syscallName || p.title || 'tool';
      const detail = p.resolvedModel ? (p.resolvedModel + (p.probability != null ? (' p=' + p.probability) : '')) : '';
      pushUnifiedLog('tool', '[AI判定 自動承認] ' + syscallName, detail);
      markTabUnread('logs');
      return;
    }
    appendSessionChatChunk(msg);
    return;
  }

  // 3. chat_event (ZERO HTTP API calls)
  if (msg.type === 'chat_event') {
    handleChatEvent(msg);
    return;
  }

  // 4. team_event (ZERO HTTP API calls)
  if (msg.type === 'team_event') {
    const payload = msg.params || msg;
    pushUnifiedLog('team', payload.eventKind || 'team_event', JSON.stringify(payload).slice(0, 180));
    markTabUnread('logs');
    return;
  }

  // 5. board_event (in-place upsert; NEVER calls inspectSelectedPersona or refreshGrowthTimeline)
  if (msg.type === 'board_event') {
    const params = (msg.params && typeof msg.params === 'object') ? msg.params : msg;
    const card = msg.card || params.card;
    const cardsList = Array.isArray(msg.cards) ? msg.cards : (Array.isArray(params.cards) ? params.cards : null);
    const kind = msg.eventKind || msg.kind || params.eventKind || params.kind || '';
    const cid = (card ? cardIdOf(card) : '') || msg.cardId || params.cardId || '';
    if (cid) {
      if (kind === 'card_review_started') {
        activeReviewCardIds.add(cid);
      } else if (kind === 'card_review_finished' || kind === 'card_run_finished') {
        activeReviewCardIds.delete(cid);
        activeToolsByCardId.delete(cid);
        for (const act of activityByPersona.values()) {
          if (act.runningCardIds) act.runningCardIds.delete(cid);
        }
      }
    }
    pushUnifiedLog('board', kind || 'board_event', cid || (msg.planDir || params.planDir || ''));

    let appliedDifferentialUpdate = false;
    if (isCompleteCardPayload(card)) {
      upsertCardInState(card);
      appliedDifferentialUpdate = true;
    } else if (card && typeof card === 'object' && cid) {
      const existing = (state.cards || []).find(c => cardIdOf(c) === cid);
      if (existing) {
        upsertCardInState(Object.assign({ cardId: cid }, card));
        appliedDifferentialUpdate = true;
      }
    }

    if (kind === 'card_integration_started' && cid && !appliedDifferentialUpdate) {
      const existing = (state.cards || []).find(c => cardIdOf(c) === cid);
      if (existing) {
        upsertCardInState({ cardId: cid, integrationStatus: 'integrating' });
        appliedDifferentialUpdate = true;
      }
    } else if (kind === 'card_integrated' && cid && !appliedDifferentialUpdate) {
      const existing = (state.cards || []).find(c => cardIdOf(c) === cid);
      if (existing) {
        upsertCardInState({
          cardId: cid,
          state: msg.state || params.state || 'done',
          integrationStatus: 'integrated',
          integratedCommitId: msg.integratedCommitId || params.integratedCommitId || existing.integratedCommitId
        });
        appliedDifferentialUpdate = true;
      }
    } else if (kind === 'card_integration_failed' && cid && !appliedDifferentialUpdate) {
      const existing = (state.cards || []).find(c => cardIdOf(c) === cid);
      if (existing) {
        const nextState = msg.state || params.state || existing.state;
        upsertCardInState({
          cardId: cid,
          state: nextState,
          integrationStatus: nextState === 'conflict' ? 'conflict' : 'failed'
        });
        appliedDifferentialUpdate = true;
      }
    } else if (kind === 'card_workspace_archived') {
      const archivedIds = Array.isArray(msg.archivedCardIds || params.archivedCardIds)
        ? (msg.archivedCardIds || params.archivedCardIds)
        : (cid ? [cid] : []);
      for (const aid of archivedIds) {
        const existing = (state.cards || []).find(c => cardIdOf(c) === aid);
        if (existing) {
          upsertCardInState({ cardId: aid, workspaceArchived: true });
          appliedDifferentialUpdate = true;
        }
      }
    } else if (kind === 'plan_squashed') {
      if (cardsList && cardsList.length > 0) {
        for (const sc of cardsList) {
          if (sc && typeof sc === 'object' && cardIdOf(sc)) {
            upsertCardInState(sc);
            appliedDifferentialUpdate = true;
          }
        }
      } else {
        const squashedIds = Array.isArray(msg.squashedCardIds || params.squashedCardIds)
          ? (msg.squashedCardIds || params.squashedCardIds)
          : [];
        const sqChangeId = msg.squashedChangeId || params.squashedChangeId || null;
        const sqCommitId = msg.squashedCommitId || params.squashedCommitId || null;
        for (const sid of squashedIds) {
          const existing = (state.cards || []).find(c => cardIdOf(c) === sid);
          if (existing) {
            upsertCardInState({
              cardId: sid,
              squashedChangeId: sqChangeId || existing.squashedChangeId,
              squashedCommitId: sqCommitId || existing.squashedCommitId,
              integratedCommitId: sqCommitId || existing.integratedCommitId
            });
            appliedDifferentialUpdate = true;
          }
        }
      }
    } else if (kind === 'card_deleted' && cid) {
      removeCardFromState(cid);
      appliedDifferentialUpdate = true;
    }

    if (appliedDifferentialUpdate) {
      renderLeftBotList();
      renderKanbanBoard();
      markTabUnread('kanban');
    }
    if (kind === 'cards_reordered' || !appliedDifferentialUpdate) {
      scheduleStateOnlyRefresh();
    }
    return;
  }

  // 6. shared_board_event (ZERO HTTP API calls)
  if (msg.type === 'shared_board_event') {
    handleSharedBoardEvent(msg);
    return;
  }

  // 7. persona_event
  if (msg.type === 'persona_event') {
    personaInspectorStale = true;
    scheduleStateOnlyRefresh();
    const evPid = msg.personaId || (msg.params && msg.params.personaId);
    if (!evPid || evPid === selectedPersonaId) {
      inspectSelectedPersona({ force: true });
    }
    return;
  }

  // 8. growth_event
  if (msg.type === 'growth_event') {
    const kind = msg.kind || (msg.params && msg.params.kind) || '';
    const pid = msg.personaId || (msg.params && msg.params.personaId) || '';
    pushUnifiedLog('growth', kind || 'growth_event', pid ? ('@' + pid) : '');

    if (kind === 'job_started') {
      if (pid) {
        getPersonaActivity(pid).reflecting = true;
        renderLeftBotList();
      }
      growthStatusStale = true;
      refreshGrowthStatus({ force: true });
      return;
    }

    if (pid) {
      getPersonaActivity(pid).reflecting = false;
      renderLeftBotList();
    }
    growthStatusStale = true;
    growthTimelineStale = true;
    refreshGrowthStatus({ force: true });
    refreshGrowthTimeline({ force: true });
    if (
      kind === 'persona_bootstrapped' ||
      pid === 'shared' ||
      pid === selectedPersonaId
    ) {
      personaInspectorStale = true;
      inspectSelectedPersona({ force: true });
    }
    scheduleStateOnlyRefresh();
    markTabUnread('growth');
    return;
  }

  // 9. workspace_event / workspace_switched
  if (msg.type === 'workspace_event' || msg.type === 'workspace_switched') {
    pushUnifiedLog('workspace', msg.type, msg.cwd || '');
    timelinesByStreamKey.clear();
    streamingBubbleByKey.clear();
    refresh();
    return;
  }

  // 10. permission_policy_updated / permission_auto_approved / runtime_settings_updated / model_changed ([D-1516], [D-4205])
  if (msg.type === 'permission_policy_updated') {
    state.permissionPolicy = msg.permissionPolicy || state.permissionPolicy;
    state.autoApprove = Boolean(msg.autoApprove);
    if (msg.decisionApproval && typeof msg.decisionApproval === 'object') {
      state.decisionApproval = msg.decisionApproval;
    }
    if (state.autoApprove) {
      state.pendingPermissions = [];
      renderPermissions();
    }
    renderHeader();
    pushUnifiedLog(
      'tool',
      'permission_policy_updated: ' + state.permissionPolicy,
      'resolvedCount=' + (msg.resolvedCount || 0)
    );
    return;
  }

  if (msg.type === 'permission_auto_approved') {
    const tc = msg.toolCall || {};
    const toolTitle = tc.title || tc.name || tc.toolCallId || 'tool';
    const actorStr = msg.personaId ? ('@' + msg.personaId) : 'agent';
    const prefix = msg.source === 'decision'
      ? '[AI判定 自動承認] '
      : ('[自動承認 ' + (msg.optionId || 'allow_once') + '] ');
    pushUnifiedLog(
      'tool',
      prefix + actorStr + ' ' + toolTitle,
      msg.contextId || msg.taskId || ''
    );
    markTabUnread('logs');
    return;
  }

  if (msg.type === 'runtime_settings_updated') {
    if (msg.runtimeSettings && typeof msg.runtimeSettings === 'object') {
      state.runtimeSettings = msg.runtimeSettings;
    }
    renderHeader();
    pushUnifiedLog(
      'workspace',
      'runtime_settings_updated',
      'chat=' + (state.runtimeSettings && state.runtimeSettings.chatMaxStepsPerTurn) +
      ' kanban=' + (state.runtimeSettings && state.runtimeSettings.kanbanMaxStepsPerTurn)
    );
    return;
  }

  if (msg.type === 'model_changed') {
    scheduleStateOnlyRefresh();
    return;
  }

  // permission_requested / permission_resolved / queue_changed / signal_sent
  scheduleStateOnlyRefresh();
}

function connectWs() {
  const proto = location.protocol === 'https:' ? 'wss:' : 'ws:';
  const ws = new WebSocket(proto + '//' + location.host + '/ws?token=' + encodeURIComponent(csrfToken));
  ws.addEventListener('message', (ev) => {
    try {
      const parsed = JSON.parse(ev.data);
      handleWsMessage(parsed);
    } catch (err) {
      console.error('WS parse error:', err);
    }
  });
  ws.addEventListener('close', () => {
    setTimeout(connectWs, 1500);
  });
}

function bindWorkbenchEvents() {
  // Copy cwd
  document.getElementById('btn-copy-cwd')?.addEventListener('click', async () => {
    const cwd = (state.session && state.session.cwd) || '';
    if (!cwd) return;
    try {
      if (navigator.clipboard && navigator.clipboard.writeText) {
        await navigator.clipboard.writeText(cwd);
        showToast('cwd パスをコピーしました', 'ok');
      }
    } catch (_) {
      showToast(cwd, 'ok');
    }
  });

  // Unified Settings Dialog (#settings-dialog) controls ([D-3307], RV-001, RV-005)
  document.querySelectorAll('.settings-nav-btn').forEach(btn => {
    btn.addEventListener('click', () => {
      const stab = btn.getAttribute('data-stab') || 'workspace';
      openSettingsDialog(stab);
    });
  });
  document.getElementById('btn-settings-close')?.addEventListener('click', () => {
    const dlg = document.getElementById('settings-dialog');
    if (dlg && dlg.open) dlg.close();
  });
  document.getElementById('btn-settings-jump-perm')?.addEventListener('click', () => {
    document.querySelectorAll('dialog[open]').forEach(d => d.close());
    permDrawerCollapsed = false;
    if (typeof renderPermissions === 'function') renderPermissions();
    const banner = document.getElementById('permission-banner');
    const firstBtn = banner ? banner.querySelector('.perm-floating-body button') : null;
    if (firstBtn && typeof firstBtn.focus === 'function') {
      firstBtn.focus();
    } else {
      banner?.focus?.();
    }
  });
  document.getElementById('pf-target-selector')?.addEventListener('change', async (ev) => {
    const val = ev.target.value;
    if (val && val !== '__new__') {
      profileEditorIsNew = false;
      await selectPersona(val);
    }
  });

  // 5 entry points for openSettingsDialog ([D-3307].3)
  document.getElementById('btn-open-settings')?.addEventListener('click', () => {
    openSettingsDialog(activeSettingsTab || 'workspace');
  });
  document.getElementById('btn-open-workspace-dialog')?.addEventListener('click', () => {
    openSettingsDialog('workspace', { target: 'cwd' });
  });
  document.getElementById('cwd-display-pill')?.addEventListener('click', () => {
    openSettingsDialog('workspace', { target: 'cwd' });
  });
  document.getElementById('bothome-pill')?.addEventListener('click', () => {
    openSettingsDialog('workspace', { target: 'botHome' });
  });
  document.getElementById('btn-connect-bothome')?.addEventListener('click', () => {
    openSettingsDialog('workspace', { target: 'botHome' });
  });
  document.getElementById('btn-chat-model-shortcut')?.addEventListener('click', () => {
    openSettingsDialog('runtime');
  });
  const singleTargetMetaEl = document.getElementById('single-chat-target-meta');
  if (singleTargetMetaEl) {
    singleTargetMetaEl.addEventListener('click', () => {
      openSettingsDialog('runtime');
    });
    singleTargetMetaEl.addEventListener('keydown', (ev) => {
      if (ev.key === 'Enter' || ev.key === ' ') {
        ev.preventDefault();
        openSettingsDialog('runtime');
      }
    });
  }
  document.getElementById('btn-runtime-limits')?.addEventListener('click', () => {
    openSettingsDialog('runtime');
  });
  document.getElementById('btn-left-new-persona')?.addEventListener('click', () => {
    openSettingsDialog('profiles', { newProfile: true });
  });
  document.getElementById('btn-chat-connect-bothome')?.addEventListener('click', () => {
    openSettingsDialog('workspace', { target: 'botHome' });
  });
  document.getElementById('btn-sb-connect-bothome')?.addEventListener('click', () => {
    openSettingsDialog('workspace', { target: 'botHome' });
  });
  document.getElementById('btn-pf-connect-bothome')?.addEventListener('click', () => {
    openSettingsDialog('workspace', { target: 'botHome' });
  });
  document.getElementById('btn-growth-connect-bothome')?.addEventListener('click', () => {
    openSettingsDialog('workspace', { target: 'botHome' });
  });

  // Floating permission drawer & overlay notification banners ([D-3306], RV-003, RV-004)
  document.getElementById('btn-perm-collapse')?.addEventListener('click', () => {
    permDrawerCollapsed = !permDrawerCollapsed;
    if (typeof renderPermissions === 'function') renderPermissions();
  });
  document.getElementById('btn-topbar-permissions')?.addEventListener('click', () => {
    permDrawerCollapsed = false;
    if (typeof renderPermissions === 'function') renderPermissions();
    const banner = document.getElementById('permission-banner');
    const firstBtn = banner ? banner.querySelector('.perm-floating-body button') : null;
    if (firstBtn && typeof firstBtn.focus === 'function') {
      firstBtn.focus();
    } else {
      banner?.focus?.();
    }
  });
  document.getElementById('btn-kanban-error-close')?.addEventListener('click', () => {
    clearKanbanErrorBanner();
  });
  document.getElementById('btn-sb-external-dismiss')?.addEventListener('click', () => {
    pendingExternalBoardUpdate = null;
    renderSharedBoardTab();
  });

  // Workspace browser & switch controls
  document.getElementById('btn-ws-browse-cwd')?.addEventListener('click', () => setWsBrowserTarget('cwd'));
  document.getElementById('btn-ws-browse-bothome')?.addEventListener('click', () => setWsBrowserTarget('botHome'));
  document.getElementById('btn-ws-browse-up')?.addEventListener('click', () => {
    if (wsBrowserParentPath) browseWorkspacePath(wsBrowserParentPath);
  });
  document.getElementById('btn-ws-browse-roots')?.addEventListener('click', () => browseWorkspacePath('__roots__'));
  document.getElementById('btn-ws-switch-submit')?.addEventListener('click', submitWorkspaceSwitch);

  // 3-Choice Approval Policy Switch & Runtime Limits Save ([D-1516], [D-3307], [D-4205])
  document.querySelectorAll('#approval-policy-group [data-policy]').forEach(btn => {
    btn.addEventListener('click', () => {
      if (btn.disabled) return;
      const nextPolicy = btn.getAttribute('data-policy');
      if (nextPolicy) {
        setApprovalPolicy(nextPolicy);
      }
    });
  });
  document.getElementById('btn-save-runtime-limits')?.addEventListener('click', saveRuntimeLimitsDialog);
  document.querySelectorAll('input[name="theme-choice"]').forEach(radio => {
    radio.addEventListener('change', (ev) => {
      if (ev.target && ev.target.checked) {
        setTheme(ev.target.value);
      }
    });
  });

  // Model & Reasoning Effort
  document.getElementById('session-model')?.addEventListener('change', async (ev) => {
    const val = ev.target.value;
    if (!val) return;
    const isReset = val === 'default';
    try {
      await api('/api/model', 'POST', {
        personaId: state.botMode ? selectedPersonaId : undefined,
        model: isReset ? null : val,
        resetToAuto: isReset
      });
      showToast(isReset ? 'モデル設定を自動（プロファイル／起動設定）へリセットしました' : ('モデルを変更しました: ' + val), 'ok');
      await refreshStateOnly();
    } catch (err) {
      showToast('モデル変更エラー: ' + err.message, 'error');
      renderHeader();
    }
  });

  document.getElementById('session-reasoning-effort')?.addEventListener('change', async (ev) => {
    const reasoningEffort = ev.target.value;
    if (!reasoningEffort) return;
    try {
      await api('/api/reasoning_effort', 'POST', { reasoningEffort });
      showToast('推論強度を変更しました: ' + reasoningEffort, 'ok');
      scheduleStateOnlyRefresh();
    } catch (err) {
      showToast('推論強度変更エラー: ' + err.message, 'error');
    }
  });

  // Pane visibility tabs
  document.querySelectorAll('#pane-tabs button').forEach(btn => {
    btn.addEventListener('click', () => {
      activePaneMode = btn.getAttribute('data-pane') || 'all';
      applyPaneVisibility();
    });
  });

  // Global signals & shutdown
  document.getElementById('btn-global-stop')?.addEventListener('click', async () => {
    try {
      await api('/api/signal', 'POST', { signal: 'SIGSTOP' });
      showToast('全プロセスを一時停止しました (SIGSTOP)', 'ok');
      scheduleStateOnlyRefresh();
    } catch (err) {
      showToast('SIGSTOP エラー: ' + err.message, 'error');
    }
  });
  document.getElementById('btn-global-cont')?.addEventListener('click', async () => {
    try {
      await api('/api/signal', 'POST', { signal: 'SIGCONT' });
      showToast('全プロセスを再開しました (SIGCONT)', 'ok');
      scheduleStateOnlyRefresh();
    } catch (err) {
      showToast('SIGCONT エラー: ' + err.message, 'error');
    }
  });
  document.getElementById('btn-shutdown')?.addEventListener('click', async () => {
    if (typeof window.confirm === 'function' && !window.confirm('ワークベンチを終了しますか？')) {
      return;
    }
    try {
      await api('/api/shutdown', 'POST', {});
      showToast('ワークベンチを終了しています...', 'ok');
    } catch (err) {
      showToast('終了エラー: ' + err.message, 'error');
    }
  });

  // Center pane chat mode & controls
  document.getElementById('tab-chat-single')?.addEventListener('click', () => setChatMode('single'));
  document.getElementById('tab-chat-group')?.addEventListener('click', () => setChatMode('group'));
  document.getElementById('chat-form')?.addEventListener('submit', (ev) => {
    ev.preventDefault();
    submitChatMessage();
  });
  document.getElementById('chat-input')?.addEventListener('keydown', (ev) => {
    if ((ev.ctrlKey || ev.metaKey) && ev.key === 'Enter') {
      ev.preventDefault();
      submitChatMessage();
    }
  });
  const chatFormEl = document.getElementById('chat-form');
  if (chatFormEl) {
    chatFormEl.addEventListener('dragover', (ev) => {
      ev.preventDefault();
      chatFormEl.classList.add('is-dragover');
    });
    chatFormEl.addEventListener('dragleave', () => {
      chatFormEl.classList.remove('is-dragover');
    });
    chatFormEl.addEventListener('drop', (ev) => {
      ev.preventDefault();
      chatFormEl.classList.remove('is-dragover');
      addChatAttachmentFiles(ev.dataTransfer && ev.dataTransfer.files);
    });
  }
  document.getElementById('btn-chat-attach')?.addEventListener('click', () => {
    document.getElementById('chat-attach-input')?.click();
  });
  document.getElementById('chat-attach-input')?.addEventListener('change', (ev) => {
    addChatAttachmentFiles(ev.target.files);
    ev.target.value = '';
  });
  document.getElementById('btn-chat-new-session')?.addEventListener('click', () => {
    startNewChatSession();
  });
  document.getElementById('chat-cancel-btn')?.addEventListener('click', async () => {
    try {
      if (activeChatMode === 'group') {
        await api('/api/chat/group/cancel', 'POST', {});
        clearAllGroupChatActivity();
      } else {
        await api('/api/chat/cancel', 'POST', {
          personaId: state.botMode ? selectedPersonaId : undefined,
          contextId: currentChatStreamKey()
        });
        clearPersonaChatActivity(state.botMode ? selectedPersonaId : 'mode_a');
      }
      renderLeftBotList();
      renderCenterChat();
      showToast('キャンセル要求を送信しました', 'ok');
    } catch (err) {
      showToast('キャンセルエラー: ' + err.message, 'error');
    }
  });
  document.getElementById('btn-group-stop')?.addEventListener('click', async () => {
    try {
      await api('/api/chat/group/cancel', 'POST', {});
      clearAllGroupChatActivity();
      showToast('グループ議論を停止しました', 'ok');
      renderLeftBotList();
      renderCenterChat();
    } catch (err) {
      showToast('グループ議論停止エラー: ' + err.message, 'error');
    }
  });
  document.getElementById('btn-chat-decompose')?.addEventListener('click', () => {
    const reqText = (document.getElementById('chat-input')?.value || '').trim();
    openDecomposePreview({ requirementText: reqText || '現在の会話・要件をサブタスクへ分解してください' });
  });

  // Right pane 4 tabs
  document.querySelectorAll('.rtab').forEach(btn => {
    btn.addEventListener('click', () => {
      const tabKey = btn.getAttribute('data-rtab') || 'kanban';
      selectRightTab(tabKey);
    });
  });

  // Kanban toolbar & dialogs
  document.getElementById('btn-new-card')?.addEventListener('click', () => openCardEditorDialog('create', null));
  document.getElementById('btn-board-decompose')?.addEventListener('click', () => {
    openDecomposePreview({ requirementText: 'プロジェクトの要件を調査してサブタスクへ分解してください' });
  });
  document.getElementById('board-workspace-filter')?.addEventListener('change', (ev) => {
    activeWorkspaceFilter = ev.target.value || 'all';
    renderKanbanBoard();
  });
  document.getElementById('board-exception-filter')?.addEventListener('change', (ev) => {
    activeExceptionFilter = ev.target.value || 'all';
    renderKanbanBoard();
  });

  document.getElementById('ce-assignee')?.addEventListener('change', () => {
    validateCardEditorSegregation();
    updateCardEditorEffectiveModelsPreview();
  });
  document.getElementById('ce-reviewer')?.addEventListener('change', () => {
    validateCardEditorSegregation();
    updateCardEditorEffectiveModelsPreview();
  });
  document.getElementById('ce-autostart')?.addEventListener('change', () => {
    validateCardEditorSegregation();
  });
  document.getElementById('ce-model')?.addEventListener('change', updateCardEditorEffectiveModelsPreview);
  document.getElementById('btn-ce-continue-run')?.addEventListener('click', async () => {
    if (!editingCardId) return;
    const extraText = (document.getElementById('ce-needs-input-answer')?.value || '').trim();
    await continuePausedCard(editingCardId, extraText);
    const dlg = document.getElementById('card-editor-dialog');
    if (dlg && dlg.open) dlg.close();
  });
  document.getElementById('card-editor-form')?.addEventListener('submit', (ev) => {
    ev.preventDefault();
    submitCardEditorForm();
  });
  document.getElementById('btn-ce-cancel')?.addEventListener('click', () => {
    const dlg = document.getElementById('card-editor-dialog');
    if (dlg && dlg.open) dlg.close();
  });
  document.getElementById('btn-ce-decompose')?.addEventListener('click', () => {
    const dlg = document.getElementById('card-editor-dialog');
    if (dlg && dlg.open) dlg.close();
    openDecomposePreview({ sourceCardId: editingCardId });
  });
  document.getElementById('btn-ce-answer-resume')?.addEventListener('click', async () => {
    const ans = (document.getElementById('ce-needs-input-answer')?.value || '').trim();
    if (!ans || !editingCardId) {
      showToast('回答を入力してください', 'error');
      return;
    }
    const updBudget = {};
    const tVal = parseInt(document.getElementById('ce-needs-input-budget-tokens')?.value || '', 10);
    const uVal = parseInt(document.getElementById('ce-needs-input-budget-uncached')?.value || '', 10);
    if (Number.isFinite(tVal) && tVal > 0) updBudget.maxTotalTokens = tVal;
    if (Number.isFinite(uVal) && uVal > 0) updBudget.maxUncachedPromptTokens = uVal;
    try {
      await api('/api/board/answer', 'POST', {
        cardId: editingCardId,
        answerText: ans,
        updatedBudget: Object.keys(updBudget).length > 0 ? updBudget : undefined
      });
      showToast('回答を送信してタスクを再開しました', 'ok');
      const dlg = document.getElementById('card-editor-dialog');
      if (dlg && dlg.open) dlg.close();
      scheduleStateOnlyRefresh();
    } catch (err) {
      showToast('回答エラー: ' + err.message, 'error');
    }
  });
  document.getElementById('btn-ce-request-rework')?.addEventListener('click', async () => {
    const comment = (document.getElementById('ce-rework-comment')?.value || '').trim();
    if (!comment || !editingCardId) {
      showToast('差し戻し理由を入力してください', 'error');
      return;
    }
    try {
      await api('/api/board/transition', 'POST', {
        cardId: editingCardId,
        toState: 'in_progress',
        comment,
        actorType: 'human'
      });
      showToast('カードを差し戻しました', 'ok');
      const dlg = document.getElementById('card-editor-dialog');
      if (dlg && dlg.open) dlg.close();
      scheduleStateOnlyRefresh();
    } catch (err) {
      showToast('差し戻しエラー: ' + err.message, 'error');
    }
  });

  // Decompose preview dialog
  document.getElementById('btn-dec-commit')?.addEventListener('click', commitDecomposePreview);
  document.getElementById('btn-dec-cancel')?.addEventListener('click', () => {
    currentDecomposePreview = null;
    const dlg = document.getElementById('decompose-preview-dialog');
    if (dlg && dlg.open) dlg.close();
  });

  // Plan Squash & Card Delete confirmation dialogs ([D-1820])
  document.getElementById('btn-squash-submit')?.addEventListener('click', submitPlanSquashDialog);
  document.getElementById('btn-squash-cancel')?.addEventListener('click', () => {
    pendingSquashTarget = null;
    const dlg = document.getElementById('plan-squash-dialog');
    if (dlg && dlg.open) dlg.close();
  });
  document.getElementById('btn-delete-confirm')?.addEventListener('click', confirmCardDeleteDialog);
  document.getElementById('btn-delete-cancel')?.addEventListener('click', () => {
    pendingDeleteTarget = null;
    const dlg = document.getElementById('card-delete-dialog');
    if (dlg && dlg.open) dlg.close();
  });
  document.getElementById('btn-lane-clear-done')?.addEventListener('click', openDoneClearDialog);
  document.getElementById('btn-kanban-bulk-mode')?.addEventListener('click', () => toggleKanbanBulkMode());
  document.getElementById('btn-kanban-delete-selected')?.addEventListener('click', openSelectedBulkDeleteDialog);

  // Diff viewer & Edit dialog
  document.getElementById('btn-diff-close')?.addEventListener('click', () => {
    const dlg = document.getElementById('diff-viewer-dialog');
    if (dlg && dlg.open) dlg.close();
  });
  document.getElementById('edit-cancel')?.addEventListener('click', () => {
    const dlg = document.getElementById('edit-dialog');
    if (dlg && dlg.open) dlg.close();
  });
  document.getElementById('edit-save')?.addEventListener('click', async () => {
    const relPath = (document.getElementById('edit-path')?.value || '').trim();
    const content = document.getElementById('edit-content')?.value || '';
    if (!editingTaskId || !relPath) {
      showToast('相対パスを入力してください', 'error');
      return;
    }
    try {
      await api('/api/cards/edit', 'POST', {
        taskId: editingTaskId,
        relativePath: relPath,
        content
      });
      showToast('ファイルを保存しスタックをリベースしました', 'ok');
      const dlg = document.getElementById('edit-dialog');
      if (dlg && dlg.open) dlg.close();
      scheduleStateOnlyRefresh();
    } catch (err) {
      showToast('ファイル編集エラー: ' + err.message, 'error');
    }
  });

  // Shared board tab controls
  document.getElementById('shared-board-selector')?.addEventListener('change', (ev) => {
    if (ev.target.value) loadSharedBoard(ev.target.value, { activate: true });
  });
  document.getElementById('btn-shared-board-new')?.addEventListener('click', createNewSharedBoard);
  document.getElementById('btn-sb-mode-edit')?.addEventListener('click', () => setSharedBoardViewMode('edit'));
  document.getElementById('btn-sb-mode-preview')?.addEventListener('click', () => setSharedBoardViewMode('preview'));
  document.getElementById('btn-sb-mode-split')?.addEventListener('click', () => setSharedBoardViewMode('split'));
  document.getElementById('shared-board-editor')?.addEventListener('input', () => {
    sharedBoardDirty = true;
    updateSharedBoardPreview();
  });
  document.getElementById('shared-board-title')?.addEventListener('input', () => {
    sharedBoardDirty = true;
  });
  document.getElementById('btn-sb-save')?.addEventListener('click', () => saveSharedBoard('overwrite'));
  document.getElementById('btn-sb-clear')?.addEventListener('click', () => saveSharedBoard('clear'));
  document.getElementById('btn-sb-delete')?.addEventListener('click', deleteCurrentSharedBoard);
  document.getElementById('btn-sb-reload-latest')?.addEventListener('click', () => {
    if (pendingExternalBoardUpdate && pendingExternalBoardUpdate.board) {
      activeSharedBoard = pendingExternalBoardUpdate.board;
      sharedBoardDirty = false;
      pendingExternalBoardUpdate = null;
      renderSharedBoardTab();
    } else if (activeSharedBoardId) {
      loadSharedBoard(activeSharedBoardId, { activate: false });
    }
  });

  // Profile Management controls (#spanel-profiles)
  document.getElementById('btn-profile-new-mode')?.addEventListener('click', enterProfileNewMode);
  document.getElementById('btn-persona-reload')?.addEventListener('click', async () => {
    try {
      await api('/api/personas/reload', 'POST', { personaId: selectedPersonaId || 'default' });
      personaInspectorStale = true;
      await inspectSelectedPersona({ force: true });
      showToast('コンテキストを再読み込みしました', 'ok');
    } catch (err) {
      showToast('再読み込みエラー: ' + err.message, 'error');
    }
  });
  document.getElementById('btn-profile-delete')?.addEventListener('click', deleteSelectedPersona);
  document.getElementById('profile-editor-form')?.addEventListener('submit', (ev) => {
    ev.preventDefault();
    submitProfileForm();
  });
  document.getElementById('btn-pf-icon-clear')?.addEventListener('click', () => {
    profileEditorIcon = '';
    renderProfileIconPresets();
  });
  document.getElementById('pf-icon-file')?.addEventListener('change', (ev) => {
    const file = ev.target.files && ev.target.files[0];
    if (!file) return;
    if (file.size > 65536) {
      showToast('アイコン画像は 64 KB 以下にしてください', 'error');
      ev.target.value = '';
      return;
    }
    const reader = new FileReader();
    reader.addEventListener('load', () => {
      if (typeof reader.result === 'string') {
        profileEditorIcon = reader.result;
        renderProfileIconPresets();
      }
    });
    reader.readAsDataURL(file);
  });
  document.querySelectorAll('#pf-md-tabs button').forEach(btn => {
    btn.addEventListener('click', () => {
      const editor = document.getElementById('pf-md-editor');
      if (editor) profileFileDrafts[profileEditorActiveFile] = editor.value;
      profileEditorActiveFile = btn.getAttribute('data-file') || 'SOUL.md';
      renderProfileMdArea();
    });
  });
  document.getElementById('pf-md-editor')?.addEventListener('input', (ev) => {
    profileFileDrafts[profileEditorActiveFile] = ev.target.value;
  });
  document.getElementById('btn-pf-md-edit')?.addEventListener('click', () => {
    profileEditorMdPreview = false;
    renderProfileMdArea();
  });
  document.getElementById('btn-pf-md-preview')?.addEventListener('click', () => {
    const editor = document.getElementById('pf-md-editor');
    if (editor) profileFileDrafts[profileEditorActiveFile] = editor.value;
    profileEditorMdPreview = true;
    renderProfileMdArea();
  });

  // Growth & Logs tab controls
  document.getElementById('btn-reflect-now')?.addEventListener('click', triggerReflectNow);
  document.getElementById('btn-growth-refresh')?.addEventListener('click', async () => {
    growthStatusStale = true;
    growthTimelineStale = true;
    await Promise.all([
      refreshGrowthStatus({ force: true }),
      refreshGrowthTimeline({ force: true })
    ]);
  });
  document.getElementById('log-type-filter')?.addEventListener('change', renderLogsTab);
  document.getElementById('btn-log-clear')?.addEventListener('click', () => {
    unifiedEventLogs.length = 0;
    renderLogsTab();
  });
}

// Expose deterministic helpers for automated UI & purity tests ([D-1424], [D-1516]..[D-1518], [D-3302], [D-3307]).
window.__fmWorkbenchHelpers = {
  escapeHtml,
  renderSafeMarkdown,
  sanitizeLinkHref,
  canonicalLaneForCard,
  handleWsMessage,
  selectPersona,
  getCacheState,
  formatLayerLabel,
  resolvePredictedCardModels,
  isStepLimitPausedCard,
  getPersonaActivity,
  activeToolsByCardId,
  activeReviewCardIds,
  clearAllGroupChatActivity,
  isPostApprovalIntegrationEscalation,
  parsePlanAcceptanceHeader,
  formatIntegrationBadgeInfo,
  retryIntegrateCardApi,
  archiveCardApi,
  deleteCardApi,
  batchDeleteCardsApi,
  planSquashApi,
  openDoneClearDialog,
  openBatchDeleteDialog,
  toggleKanbanBulkMode,
  formatDateTime,
  formatTime,
  formatNumber,
  formatBytes,
  formatRatio,
  openSettingsDialog,
  THEME_STORAGE_KEY,
  readStoredTheme,
  persistTheme,
  applyTheme,
  setTheme,
  initTheme,
  getCurrentTheme
};

initTheme();
bindWorkbenchEvents();
connectWs();
refresh();
})();
  </script>
</body>
</html>
''';
