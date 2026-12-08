// Topbar, Workspace Switcher Dialog, Permissions Banner, and Left Pane Bot List ([D-1418]).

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
      modeBadge.textContent = state.needsBootstrap ? 'Bootstrap' : 'Bot Workbench';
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
    cwdPill.setAttribute('title', cwdVal);
  }

  const changePill = document.getElementById('change-pill');
  if (changePill) {
    changePill.textContent = 'change: ' + (s.jjChangeId || '-');
  }

  const botHomePill = document.getElementById('bothome-pill');
  if (botHomePill) {
    if (state.botMode && state.botHome) {
      botHomePill.textContent = 'Bot Home: ' + formatShortCwd(state.botHome);
      botHomePill.setAttribute('title', state.botHome);
    } else {
      botHomePill.textContent = 'Bot Home: 未接続';
      botHomePill.setAttribute('title', 'Bot Home 未接続 (Mode A)');
    }
  }

  // Model selector
  const modelSel = document.getElementById('session-model');
  if (modelSel) {
    const models = Array.isArray(s.availableModels) ? s.availableModels : [];
    const current = s.currentModel || '';
    const prevVal = modelSel.value;
    modelSel.replaceChildren();
    if (models.length === 0 && current) {
      const opt = document.createElement('option');
      opt.value = current;
      opt.textContent = current;
      modelSel.appendChild(opt);
    } else {
      for (const m of models) {
        const opt = document.createElement('option');
        opt.value = m.value || m.id || '';
        opt.textContent = m.name || m.value || m.id || '';
        modelSel.appendChild(opt);
      }
    }
    if (current) modelSel.value = current;
    else if (prevVal) modelSel.value = prevVal;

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
  reason.textContent = metaBits.join(' / ') || 'Approval required';
  box.appendChild(reason);

  const actions = document.createElement('div');
  actions.className = 'card-actions';
  const options = Array.isArray(perm.options) && perm.options.length > 0
    ? perm.options
    : [
        { optionId: 'allow_once', name: 'Allow Once' },
        { optionId: 'allow_always', name: 'Allow Always' },
        { optionId: 'reject_once', name: 'Reject' }
      ];
  for (const opt of options) {
    const btn = document.createElement('button');
    btn.type = 'button';
    btn.className = opt.optionId === 'reject_once' ? 'danger small' : 'ok small';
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

function renderPermissions() {
  const banner = document.getElementById('permission-banner');
  if (!banner) return;
  const perms = Array.isArray(state.pendingPermissions) ? state.pendingPermissions : [];
  banner.replaceChildren();
  banner.classList.toggle('visible', perms.length > 0);

  for (const p of perms) {
    banner.appendChild(buildPermissionBox(p));
  }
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
    newBtn.disabled = !state.botMode;
    newBtn.title = state.botMode ? '新規プロファイルを追加' : 'Bot フォルダ接続後に利用可能';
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

    if (p.effectiveModel || p.preferredModel) {
      const modelEl = document.createElement('div');
      modelEl.className = 'bot-item-model';
      modelEl.textContent = p.effectiveModel || p.preferredModel;
      metaWrap.appendChild(modelEl);
    }

    topRow.appendChild(metaWrap);
    item.appendChild(topRow);

    // Dual independent indicator row: System 1 (Selected) + System 2 (Activity)
    const indRow = document.createElement('div');
    indRow.className = 'bot-indicators-row';

    if (isSelected) {
      const selBadge = document.createElement('span');
      selBadge.className = 'selected-badge';
      selBadge.textContent = '選択中';
      indRow.appendChild(selBadge);
    }

    if (act.speaking) {
      const sp = document.createElement('span');
      sp.className = 'activity-pill activity-speaking';
      const dot = document.createElement('span');
      dot.className = 'pulse-dot';
      sp.appendChild(dot);
      sp.appendChild(document.createTextNode('発言中'));
      indRow.appendChild(sp);
    }

    if (act.checkingIntent) {
      const ch = document.createElement('span');
      ch.className = 'activity-pill activity-checking';
      const dot = document.createElement('span');
      dot.className = 'pulse-dot';
      ch.appendChild(dot);
      ch.appendChild(document.createTextNode('確認中'));
      indRow.appendChild(ch);
    }

    if (workingCount > 0) {
      const wk = document.createElement('span');
      wk.className = 'activity-pill activity-working';
      wk.textContent = '作業中 (' + workingCount + ')';
      indRow.appendChild(wk);
    }

    if (act.reflecting) {
      const rf = document.createElement('span');
      rf.className = 'activity-pill activity-reflecting';
      rf.textContent = '内省中';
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

  renderLeftBotList();
  if (typeof renderCenterChat === 'function') {
    renderCenterChat();
  }
  if (activeChatMode === 'single' && typeof refreshActiveChatHistory === 'function') {
    await refreshActiveChatHistory();
  }
  if (state.botMode && (activeRightTab === 'profiles' || activeRightTab === 'growth')) {
    if (typeof inspectSelectedPersona === 'function') {
      await inspectSelectedPersona({ force: false });
    }
  }
}

// Workspace & Bot Home Switcher Dialog ([D-1418])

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
      pathEl.textContent = wsBrowserCurrentPath || '(roots)';
      pathEl.setAttribute('title', wsBrowserCurrentPath || '');
    }
    browserEl.replaceChildren();
    const entries = Array.isArray(res.entries) ? res.entries : [];
    if (entries.length === 0) {
      const empty = document.createElement('div');
      empty.className = 'muted-text';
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
        b.textContent = '[.jj]';
        badges.appendChild(b);
      }
      if (entry.hasBotSoul) {
        const b = document.createElement('span');
        b.className = 'badge purple';
        b.textContent = '[SOUL.md]';
        badges.appendChild(b);
      }
      if (entry.isGitRepo && !entry.isJjRepo) {
        const b = document.createElement('span');
        b.className = 'badge';
        b.textContent = '[.git]';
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

async function openWorkspaceSwitchDialog(initialTarget) {
  const dlg = document.getElementById('workspace-switch-dialog');
  if (!dlg) return;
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

  setWsBrowserTarget(initialTarget || 'cwd');
  if (typeof dlg.showModal === 'function' && !dlg.open) {
    dlg.showModal();
  }
  const startPath = (initialTarget === 'botHome' && state.botHome)
    ? state.botHome
    : ((state.session && state.session.cwd) || '');
  await browseWorkspacePath(startPath);
}

async function submitWorkspaceSwitch() {
  const dlg = document.getElementById('workspace-switch-dialog');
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
