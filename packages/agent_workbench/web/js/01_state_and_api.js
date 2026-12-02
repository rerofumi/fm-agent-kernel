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
  growthSummary: null
};

let selectedCardId = '';
let selectedPersonaId = 'default';
let selectedPersonaFile = 'SOUL.md';
let inspectedPersona = null;
let loadedPersonaInspectorId = null;
let personaInspectorStale = true;
let growthTimelineStale = true;
let growthData = { commits: [], conflictPendingJobs: [], sharedSkillProposals: [] };
let activeChatSubtab = 'chat';
let activeExceptionFilter = 'all';
let activePaneMode = 'all';
let editingTaskId = '';

let stateOnlyRefreshTimer = null;
let stateOnlyRefreshPromise = null;

const chatMessages = [];
const activeStreamByKey = new Map();
const teamRoomEvents = [];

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
    const msg = (parsed && (parsed.reason ? (parsed.reason + ': ' + (parsed.error || '')) : parsed.error)) || ('Status ' + res.status);
    throw new Error(msg);
  }
  return parsed;
}

function cardIdOf(card) {
  return (card && (card.cardId || card.taskId)) || '';
}

function canonicalLaneForCard(card, pendingPerms) {
  const cid = cardIdOf(card);
  const rawState = String((card && card.state) || 'backlog').toLowerCase();
  if (rawState === 'needs_input') return 'needs_input';
  if (rawState === 'done') return 'done';
  if (rawState === 'review' || rawState === 'conflict' || (card && card.hasConflicts)) {
    return 'review';
  }
  const hasPerm = (pendingPerms || []).some(p => p.taskId === cid);
  if (hasPerm) return 'review';
  if (rawState === 'in_progress' || rawState === 'running' || (card && card.queued)) {
    return 'in_progress';
  }
  if (rawState === 'ready') return 'ready';
  if (rawState === 'paused' || rawState === 'stopped' || rawState === 'blocked' || rawState === 'failed') {
    return 'backlog';
  }
  if (rawState === 'todo') return 'ready';
  return 'backlog';
}

function matchesExceptionFilter(card) {
  if (activeExceptionFilter === 'all') return true;
  const st = String(card.state || '').toLowerCase();
  if (activeExceptionFilter === 'conflict') {
    return st === 'conflict' || Boolean(card.hasConflicts);
  }
  return st === activeExceptionFilter;
}

function renderAll() {
  renderHeader();
  renderPermissions();
  renderPane1Chat();
  renderPane2Board();
  renderPane3PersonaAndGrowth();
  applyPaneVisibility();
}

async function refreshStateOnly() {
  try {
    state = await api('/api/state', 'GET');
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
  if (state.botMode) {
    personaInspectorStale = true;
    growthTimelineStale = true;
    await Promise.all([
      inspectSelectedPersona({ force: true }),
      refreshGrowthTimeline({ force: true })
    ]);
  }
}
