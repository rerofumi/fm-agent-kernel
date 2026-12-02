function renderHeader() {
  const s = state.session || {};
  const modeBadge = document.getElementById('mode-badge');
  const isBot = Boolean(state.botMode);
  modeBadge.textContent = isBot ? 'Bot Workbench' : 'Mode A';
  modeBadge.className = 'mode-badge' + (isBot ? ' bot' : '');

  document.getElementById('workbench-layout').className =
    'workbench' + (isBot ? '' : ' mode-a');

  document.getElementById('repo-pill').textContent =
    (isBot && state.botHome ? ('bot: ' + state.botHome + ' | ') : '') +
    'cwd: ' + (s.cwd || '-');
  document.getElementById('change-pill').textContent =
    'change: ' + (s.jjChangeId || '-') +
    (state.daemonPid ? (' | pid: ' + state.daemonPid) : '');
  document.getElementById('ctx-pill').textContent =
    'swap: ' + (s.swappedDirtyPagesTotal || 0);

  const models = s.availableModels || [];
  const modelSel = document.getElementById('session-model');
  const ncModelSel = document.getElementById('nc-model');
  if (modelSel.options.length === 0 && models.length > 0) {
    for (const m of models) {
      const opt1 = document.createElement('option');
      opt1.value = m.value;
      opt1.textContent = m.name || m.value;
      modelSel.appendChild(opt1);
      const opt2 = document.createElement('option');
      opt2.value = m.value;
      opt2.textContent = m.name || m.value;
      ncModelSel.appendChild(opt2);
    }
  }
  if (s.currentModel) {
    modelSel.value = s.currentModel;
  }

  const efforts = s.availableReasoningEfforts || [];
  const effortSel = document.getElementById('session-reasoning-effort');
  const ncEffortSel = document.getElementById('nc-reasoning-effort');
  if (effortSel && efforts.length > 0) {
    effortSel.textContent = '';
    for (const ef of efforts) {
      const opt1 = document.createElement('option');
      opt1.value = ef.value;
      opt1.textContent = ef.name || ef.value;
      effortSel.appendChild(opt1);
    }
    effortSel.value = s.currentReasoningEffort || 'default';
  }
  if (ncEffortSel && efforts.length > 0) {
    const prevNcEffort = ncEffortSel.value;
    ncEffortSel.textContent = '';
    const defaultOpt = document.createElement('option');
    defaultOpt.value = '';
    defaultOpt.textContent = '(Persona / Session Default)';
    ncEffortSel.appendChild(defaultOpt);
    for (const ef of efforts) {
      if (ef.value === 'default') continue;
      const opt2 = document.createElement('option');
      opt2.value = ef.value;
      opt2.textContent = ef.name || ef.value;
      ncEffortSel.appendChild(opt2);
    }
    ncEffortSel.value = prevNcEffort;
  }
}

function renderPermissions() {
  const banner = document.getElementById('permission-banner');
  const globalEl = document.getElementById('global-permissions');
  const perms = state.pendingPermissions || [];
  banner.textContent = '';
  globalEl.textContent = '';
  if (perms.length > 0) {
    banner.classList.add('visible');
    for (const perm of perms) {
      banner.appendChild(buildPermissionBox(perm));
    }
  } else {
    banner.classList.remove('visible');
  }
}

function buildPermissionBox(perm) {
  const box = document.createElement('div');
  box.className = 'perm-box';
  box.dataset.requestId = perm.requestId || '';

  const titleEl = document.createElement('div');
  titleEl.className = 'perm-title';
  titleEl.textContent = (perm.toolCall && perm.toolCall.title) || 'Approval Required';
  box.appendChild(titleEl);

  const badgeRow = document.createElement('div');
  badgeRow.className = 'badge-row';
  if (perm.personaId) {
    const pb = document.createElement('span');
    pb.className = 'badge persona';
    pb.textContent = '@' + perm.personaId;
    badgeRow.appendChild(pb);
  }
  if (perm.taskId) {
    const tb = document.createElement('span');
    tb.className = 'badge';
    tb.textContent = 'card: ' + perm.taskId;
    badgeRow.appendChild(tb);
  }
  const meta = perm.approvalMeta || {};
  if (meta.pid !== undefined && meta.pid !== null && meta.pid !== 1) {
    const b = document.createElement('span');
    b.className = 'badge subprocess';
    b.textContent = 'Subprocess PID ' + meta.pid + (meta.profile ? ' (' + meta.profile + ')' : '');
    badgeRow.appendChild(b);
  }
  if (badgeRow.childNodes.length > 0) {
    box.appendChild(badgeRow);
  }

  if (meta.reason) {
    const reasonEl = document.createElement('div');
    reasonEl.className = 'perm-reason';
    reasonEl.textContent = 'Reason: ' + meta.reason;
    box.appendChild(reasonEl);
  }

  const previewParts = [];
  const rawContent = perm.toolCall && Array.isArray(perm.toolCall.content)
    ? perm.toolCall.content
    : [];
  for (const item of rawContent) {
    if (!item || typeof item !== 'object') continue;
    if (item.type === 'content' && item.content && typeof item.content.text === 'string' && item.content.text.trim()) {
      previewParts.push(item.content.text.trim());
    } else if (item.type === 'diff') {
      previewParts.push('diff: ' + (item.path || '(file)'));
    }
  }
  if (previewParts.length > 0) {
    const previewBox = document.createElement('div');
    previewBox.className = 'stream-box';
    previewBox.textContent = previewParts.join('\n');
    box.appendChild(previewBox);
  }

  const btnRow = document.createElement('div');
  btnRow.className = 'card-actions';
  const opts = (Array.isArray(perm.options) && perm.options.length > 0)
    ? perm.options
    : [
        { optionId: 'allow_once', name: 'Allow Once' },
        { optionId: 'allow_always', name: 'Allow Always' },
        { optionId: 'reject_once', name: 'Reject' }
      ];
  for (const opt of opts) {
    const btn = document.createElement('button');
    if (opt.optionId === 'reject_once') {
      btn.className = 'danger small';
    } else if (opt.optionId === 'allow_always') {
      btn.className = 'primary small';
    } else {
      btn.className = 'ok small';
    }
    btn.textContent = opt.name || opt.optionId;
    btn.addEventListener('click', () => {
      api('/api/permissions/respond', 'POST', {
        requestId: perm.requestId,
        optionId: opt.optionId
      }).then(refreshStateOnly).catch(err => showToast(err.message, 'error'));
    });
    btnRow.appendChild(btn);
  }
  box.appendChild(btnRow);
  return box;
}

function renderPane1Chat() {
  const banner = document.getElementById('bootstrap-banner');
  if (state.botMode && state.needsBootstrap) {
    banner.classList.add('visible');
  } else {
    banner.classList.remove('visible');
  }

  const targetSel = document.getElementById('chat-target-persona');
  const prevVal = targetSel.value;
  targetSel.textContent = '';
  const personas = state.personas || [];
  if (personas.length === 0) {
    const opt = document.createElement('option');
    opt.value = '';
    opt.textContent = state.botMode ? 'default (Partner)' : 'Session Lead (Mode A)';
    targetSel.appendChild(opt);
  } else {
    const autoOpt = document.createElement('option');
    autoOpt.value = '';
    autoOpt.textContent = 'Auto (@mention or default)';
    targetSel.appendChild(autoOpt);
    for (const p of personas) {
      const opt = document.createElement('option');
      opt.value = p.personaId;
      opt.textContent = '@' + p.personaId + (p.displayName ? (' — ' + p.displayName) : '');
      targetSel.appendChild(opt);
    }
  }
  if (prevVal) targetSel.value = prevVal;

  const chatStream = document.getElementById('chat-stream');
  const teamStream = document.getElementById('team-room-stream');
  const tabChat = document.getElementById('tab-chat');
  const tabTeam = document.getElementById('tab-team-room');

  tabChat.classList.toggle('active', activeChatSubtab === 'chat');
  tabTeam.classList.toggle('active', activeChatSubtab === 'team');
  chatStream.style.display = activeChatSubtab === 'chat' ? 'flex' : 'none';
  teamStream.style.display = activeChatSubtab === 'team' ? 'flex' : 'none';

  chatStream.textContent = '';
  if (chatMessages.length === 0) {
    const empty = document.createElement('div');
    empty.className = 'card-sub';
    empty.textContent = state.botMode
      ? 'Send a message to default Partner or mention @architect / @implementer.'
      : 'Mode A: single-repo Kanban session. You can still send a prompt or manage cards in Pane 2.';
    chatStream.appendChild(empty);
  } else {
    for (const m of chatMessages) {
      const item = document.createElement('div');
      item.className = 'msg-item ' + (m.role === 'user' ? 'user' : 'bot');

      const head = document.createElement('div');
      head.className = 'msg-head';
      const actorBadge = document.createElement('span');
      actorBadge.className = 'badge persona';
      actorBadge.textContent = m.role === 'user' ? 'You' : ('@' + (m.personaId || 'default'));
      head.appendChild(actorBadge);

      if (m.contextId) {
        const ctxB = document.createElement('span');
        ctxB.className = 'badge';
        ctxB.textContent = m.contextId;
        head.appendChild(ctxB);
      }
      if (m.runPhase && m.runPhase !== 'task') {
        const phB = document.createElement('span');
        phB.className = 'badge warn';
        phB.textContent = '[' + m.runPhase + ']';
        head.appendChild(phB);
      }
      item.appendChild(head);

      const body = document.createElement('div');
      body.className = 'msg-body';
      body.textContent = m.text || '';
      item.appendChild(body);
      chatStream.appendChild(item);
    }
  }

  teamStream.textContent = '';
  if (teamRoomEvents.length === 0) {
    const empty = document.createElement('div');
    empty.className = 'card-sub';
    empty.textContent = 'No team room activity yet.';
    teamStream.appendChild(empty);
  } else {
    for (const ev of teamRoomEvents.slice(-80)) {
      const item = document.createElement('div');
      item.className = 'msg-item event';

      const head = document.createElement('div');
      head.className = 'msg-head';
      const pb = document.createElement('span');
      pb.className = 'badge persona';
      pb.textContent = '@' + (ev.personaId || 'system');
      head.appendChild(pb);

      const kb = document.createElement('span');
      kb.className = 'badge';
      kb.textContent = ev.kind || 'event';
      head.appendChild(kb);

      if (ev.contextId) {
        const cb = document.createElement('span');
        cb.className = 'badge';
        cb.textContent = ev.contextId;
        head.appendChild(cb);
      }
      item.appendChild(head);

      const body = document.createElement('div');
      body.className = 'msg-body';
      body.textContent = ev.summary || '';
      item.appendChild(body);
      teamStream.appendChild(item);
    }
  }
}

function applyPaneVisibility() {
  const p1 = document.getElementById('pane-chat-team');
  const p2 = document.getElementById('pane-kanban-board');
  const p3 = document.getElementById('pane-persona-growth');
  p1.classList.toggle('hidden', activePaneMode !== 'all' && activePaneMode !== 'chat');
  p2.classList.toggle('hidden', activePaneMode !== 'all' && activePaneMode !== 'board');
  p3.classList.toggle('hidden', activePaneMode !== 'all' && activePaneMode !== 'persona');
  for (const btn of document.querySelectorAll('#pane-tabs button')) {
    btn.classList.toggle('active', btn.dataset.pane === activePaneMode);
  }
}
