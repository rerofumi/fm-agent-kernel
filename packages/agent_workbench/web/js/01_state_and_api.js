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
