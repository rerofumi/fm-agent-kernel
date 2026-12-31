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
