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
  recentWorkspaces: [],
  activeGroupChat: false
};

let selectedPersonaId = 'default';
let activeChatMode = 'single'; // 'single' | 'group'
let activeRightTab = 'kanban'; // 'kanban' | 'shared-board' | 'profiles' | 'growth' | 'logs'
let activePaneMode = 'all'; // 'all' | 'left' | 'center' | 'right'
let activeWorkspaceFilter = 'all'; // 'current' | 'all'
let activeExceptionFilter = 'all';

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
const unifiedEventLogs = [];
const unreadRightTabs = new Set();

const ICON_PRESETS = [
  { value: 'preset:lead', label: 'Lead', glyph: 'LD' },
  { value: 'preset:architect', label: 'Architect', glyph: 'AR' },
  { value: 'preset:coder', label: 'Coder', glyph: 'CD' },
  { value: 'preset:reviewer', label: 'Reviewer', glyph: 'RV' },
  { value: 'preset:tester', label: 'Tester', glyph: 'TS' },
  { value: 'preset:security', label: 'Security', glyph: 'SC' },
  { value: 'preset:docs', label: 'Docs', glyph: 'DC' },
  { value: 'preset:spark', label: 'Spark', glyph: 'SP' }
];

function escapeHtml(raw) {
  return String(raw == null ? '' : raw)
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}

function showToast(message, kind = 'ok') {
  const el = document.getElementById('toast-bar');
  if (!el) return;
  el.textContent = String(message || '');
  el.className = 'toast-bar visible ' + kind;
  clearTimeout(showToast._timer);
  showToast._timer = setTimeout(() => {
    el.className = 'toast-bar';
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
    const msg =
      (parsed && (parsed.reason ? (parsed.reason + ': ' + (parsed.error || '')) : parsed.error)) ||
      ('Status ' + res.status);
    throw new Error(msg);
  }
  return parsed;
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

function getPersonaActivity(personaId) {
  const key = String(personaId || 'default');
  let entry = activityByPersona.get(key);
  if (!entry) {
    entry = { speaking: false, checkingIntent: false, reflecting: false };
    activityByPersona.set(key, entry);
  }
  return entry;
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
  if (icon && icon.length <= 4 && !icon.includes(':')) {
    containerEl.textContent = icon;
    return;
  }
  const label = (persona && (persona.displayName || persona.personaId)) || 'A';
  containerEl.textContent = label.slice(0, 2).toUpperCase();
}

function markTabUnread(tabKey) {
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
  activeRightTab = tabKey;
  clearTabUnread(tabKey);
  document.querySelectorAll('.rtab').forEach(btn => {
    const isAct = btn.getAttribute('data-rtab') === tabKey;
    btn.classList.toggle('active', isAct);
    btn.setAttribute('aria-selected', isAct ? 'true' : 'false');
  });
  document.querySelectorAll('.rtab-panel').forEach(panel => {
    const isAct = panel.id === 'rtab-panel-' + tabKey;
    panel.classList.toggle('hidden', !isAct);
    panel.classList.toggle('active', isAct);
  });

  if (tabKey === 'shared-board' && state.botMode && sharedBoardsStale) {
    refreshSharedBoards({ force: false });
  } else if (tabKey === 'profiles' && state.botMode && personaInspectorStale) {
    inspectSelectedPersona({ force: false });
  } else if (tabKey === 'growth' && state.botMode) {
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
    activeRightTab
  };
}

function pushUnifiedLog(category, title, detail) {
  unifiedEventLogs.push({
    category,
    title: String(title || ''),
    detail: String(detail || ''),
    timestamp: new Date().toLocaleTimeString()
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
  contentEl.textContent = 'Loading diff...';
  if (typeof dlg.showModal === 'function' && !dlg.open) {
    dlg.showModal();
  }
  try {
    const res = await api('/api/diff', 'POST', cardId ? { taskId: cardId } : {});
    contentEl.textContent = (res && res.diff) ? res.diff : '(No diff changes)';
    if (conflictsEl && res && Array.isArray(res.conflictedFiles) && res.conflictedFiles.length > 0) {
      conflictsEl.textContent = 'Conflicted files: ' + res.conflictedFiles.join(', ');
      conflictsEl.classList.remove('hidden');
    }
  } catch (err) {
    contentEl.textContent = 'Error loading diff: ' + err.message;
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
