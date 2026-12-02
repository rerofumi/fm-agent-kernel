function handleWsMessage(msg) {
  if (!msg || typeof msg !== 'object') return;

  if (msg.type === 'snapshot') {
    state = msg;
    renderAll();
    personaInspectorStale = true;
    growthTimelineStale = true;
    if (state.botMode) {
      inspectSelectedPersona({ force: true });
      refreshGrowthTimeline({ force: true });
    }
    return;
  }

  if (msg.type === 'session_update') {
    const params = msg.params || {};
    const update = params.update || {};
    const meta = update._meta || {};
    const actor = msg.actor || meta['fm_agent_os/actor'] || {
      personaId: msg.personaId || 'default',
      contextId: msg.contextId || 'chat:main',
      runPhase: msg.runPhase || 'task'
    };
    const uType = update.sessionUpdate;
    if (uType === 'agent_message_chunk' && update.content && typeof update.content.text === 'string') {
      const key = (actor.personaId || 'default') + '::' + (actor.contextId || 'chat:main');
      let entry = activeStreamByKey.get(key);
      if (!entry) {
        entry = {
          role: 'bot',
          personaId: actor.personaId || 'default',
          contextId: actor.contextId || 'chat:main',
          runPhase: actor.runPhase || 'task',
          text: ''
        };
        activeStreamByKey.set(key, entry);
        chatMessages.push(entry);
      }
      entry.text += update.content.text;
      renderPane1Chat();
    } else if (uType === 'tool_call' || uType === 'tool_call_update') {
      teamRoomEvents.push({
        personaId: actor.personaId || 'default',
        contextId: actor.contextId || '',
        kind: uType,
        summary: (update.title || update.kind || 'tool') + (update.status ? (' [' + update.status + ']') : '')
      });
      renderPane1Chat();
    }
    return;
  }

  if (msg.type === 'team_event') {
    teamRoomEvents.push({
      personaId: msg.personaId || 'default',
      contextId: msg.contextId || '',
      kind: msg.eventKind || 'team_event',
      summary: msg.summary || (msg.targetPersonaId ? ('@' + msg.targetPersonaId) : '')
    });
    renderPane1Chat();
    return;
  }

  if (msg.type === 'board_event') {
    const card = msg.card || {};
    teamRoomEvents.push({
      personaId: msg.personaId || card.assigneePersonaId || 'board',
      contextId: msg.contextId || ('card:' + cardIdOf(card)),
      kind: 'board:' + (msg.eventKind || 'updated'),
      summary: cardIdOf(card) + ' -> ' + (card.state || '')
    });
    renderPane1Chat();
    if (isCompleteCardPayload(card)) {
      upsertCardInState(card);
      renderPane2Board();
      const needsHeaderOrPermSync =
        msg.refreshState === true ||
        (Array.isArray(state.pendingPermissions) && state.pendingPermissions.length > 0) ||
        card.state === 'review' ||
        card.state === 'conflict' ||
        card.state === 'done';
      if (needsHeaderOrPermSync) {
        scheduleStateOnlyRefresh();
      }
    } else {
      scheduleStateOnlyRefresh();
    }
    return;
  }

  if (msg.type === 'growth_event') {
    teamRoomEvents.push({
      personaId: msg.personaId || 'growth',
      contextId: msg.contextId || 'growth',
      kind: msg.kind || 'growth_event',
      summary: Array.isArray(msg.skills) ? msg.skills.join(', ') : (msg.jjChangeId || '')
    });
    renderPane1Chat();
    growthTimelineStale = true;
    const isBootstrap = msg.kind === 'persona_bootstrapped';
    const affectsSelectedPersona =
      isBootstrap ||
      msg.personaId === 'shared' ||
      (Boolean(msg.personaId) && msg.personaId === selectedPersonaId);
    if (affectsSelectedPersona) {
      personaInspectorStale = true;
    }
    if (state.botMode) {
      refreshGrowthTimeline({ force: true });
      if (affectsSelectedPersona) {
        inspectSelectedPersona({ force: true });
      }
    }
    if (isBootstrap) {
      scheduleStateOnlyRefresh();
    }
    return;
  }

  // permission_requested / permission_request / permission_cancelled / queue_changed / other control notices:
  // refresh ONLY /api/state (never Pane 3 persona inspector or growth timeline).
  scheduleStateOnlyRefresh();
}

function connectWs() {
  const wsProto = location.protocol === 'https:' ? 'wss://' : 'ws://';
  const ws = new WebSocket(wsProto + location.host + '/ws?token=' + encodeURIComponent(csrfToken));
  ws.onmessage = (ev) => {
    try {
      handleWsMessage(JSON.parse(ev.data));
    } catch (_) {}
  };
  ws.onclose = () => setTimeout(connectWs, 1500);
}

// Wire DOM event listeners (CSP compliant — zero inline handlers).
document.getElementById('pane-tabs').addEventListener('click', (e) => {
  const btn = e.target.closest('button[data-pane]');
  if (!btn) return;
  activePaneMode = btn.dataset.pane;
  applyPaneVisibility();
});

document.getElementById('tab-chat').addEventListener('click', () => {
  activeChatSubtab = 'chat';
  renderPane1Chat();
});
document.getElementById('tab-team-room').addEventListener('click', () => {
  activeChatSubtab = 'team';
  renderPane1Chat();
});

document.getElementById('chat-form').addEventListener('submit', async (e) => {
  e.preventDefault();
  const inputEl = document.getElementById('chat-input');
  const message = inputEl.value.trim();
  if (!message) return;
  const targetPersonaId = document.getElementById('chat-target-persona').value || undefined;
  const wasBootstrapping = Boolean(state.needsBootstrap);
  chatMessages.push({
    role: 'user',
    personaId: targetPersonaId || 'default',
    contextId: 'chat:main',
    runPhase: 'task',
    text: message
  });
  activeStreamByKey.clear();
  inputEl.value = '';
  renderPane1Chat();
  try {
    const res = await api('/api/chat/send', 'POST', { message, targetPersonaId });
    if (res && typeof res.needsBootstrap === 'boolean') {
      state.needsBootstrap = res.needsBootstrap;
    }
    if (wasBootstrapping && !state.needsBootstrap) {
      await refresh();
    } else {
      await refreshStateOnly();
    }
  } catch (err) {
    showToast(err.message, 'error');
  }
});

document.getElementById('chat-cancel-btn').addEventListener('click', () => {
  const personaId = document.getElementById('chat-target-persona').value || undefined;
  api('/api/chat/cancel', 'POST', { personaId })
    .then(() => showToast('Chat turn cancelled.'))
    .catch(err => showToast(err.message, 'error'));
});

document.getElementById('board-exception-filter').addEventListener('change', (e) => {
  activeExceptionFilter = e.target.value;
  renderPane2Board();
});

document.getElementById('btn-answer-resume').addEventListener('click', async () => {
  if (!selectedCardId) return;
  const answerText = document.getElementById('needs-input-answer').value.trim();
  if (!answerText) {
    showToast('Please enter an answer before resuming.', 'error');
    return;
  }
  const extraTotal = parseInt(document.getElementById('needs-input-budget-tokens').value, 10);
  const extraUncached = parseInt(document.getElementById('needs-input-budget-uncached').value, 10);
  const updatedBudget = {};
  if (!Number.isNaN(extraTotal) && extraTotal > 0) updatedBudget.maxTotalTokens = extraTotal;
  if (!Number.isNaN(extraUncached) && extraUncached > 0) updatedBudget.maxUncachedPromptTokens = extraUncached;

  try {
    await api('/api/board/answer', 'POST', {
      cardId: selectedCardId,
      answerText,
      updatedBudget: Object.keys(updatedBudget).length > 0 ? updatedBudget : undefined
    });
    document.getElementById('needs-input-answer').value = '';
    showToast('Answer submitted; card resumed.');
    await refreshStateOnly();
  } catch (err) {
    showToast(err.message, 'error');
  }
});

document.getElementById('btn-request-rework').addEventListener('click', async () => {
  if (!selectedCardId) return;
  const comment = document.getElementById('rework-comment-input').value.trim();
  if (!comment) {
    showToast('Rework comment is required.', 'error');
    return;
  }
  try {
    await api('/api/board/transition', 'POST', {
      cardId: selectedCardId,
      toState: 'in_progress',
      comment,
      actorType: 'human'
    });
    document.getElementById('rework-comment-input').value = '';
    showToast('Rework requested.');
    await refreshStateOnly();
  } catch (err) {
    showToast(err.message, 'error');
  }
});

document.getElementById('persona-file-tabs').addEventListener('click', (e) => {
  const btn = e.target.closest('button[data-file]');
  if (!btn) return;
  selectedPersonaFile = btn.dataset.file;
  for (const b of document.querySelectorAll('#persona-file-tabs button')) {
    b.classList.toggle('active', b.dataset.file === selectedPersonaFile);
  }
  renderPane3PersonaAndGrowth();
});

document.getElementById('btn-persona-reload').addEventListener('click', async () => {
  try {
    await api('/api/personas/reload', 'POST', { personaId: selectedPersonaId });
    showToast('Context reloaded for @' + selectedPersonaId);
    personaInspectorStale = true;
    await inspectSelectedPersona({ force: true });
  } catch (err) {
    showToast(err.message, 'error');
  }
});

document.getElementById('session-model').addEventListener('change', (e) => {
  api('/api/model', 'POST', { model: e.target.value })
    .then(refreshStateOnly).catch(err => showToast(err.message, 'error'));
});

document.getElementById('session-reasoning-effort').addEventListener('change', (e) => {
  api('/api/reasoning_effort', 'POST', { reasoningEffort: e.target.value })
    .then(refreshStateOnly).catch(err => showToast(err.message, 'error'));
});

document.getElementById('btn-new-card').addEventListener('click', () => {
  document.getElementById('new-card-dialog').showModal();
});
document.getElementById('nc-cancel').addEventListener('click', () => {
  document.getElementById('new-card-dialog').close();
});

document.getElementById('board-create-form').addEventListener('submit', async (e) => {
  e.preventDefault();
  const title = document.getElementById('nc-title').value.trim();
  if (!title) return;
  const description = document.getElementById('nc-description').value.trim();
  const acceptanceCriteria = document.getElementById('nc-acceptance').value.trim();
  const assigneePersonaId = document.getElementById('nc-assignee').value || undefined;
  const reviewerPersonaId = document.getElementById('nc-reviewer').value || undefined;
  const targetWorkspaceDir = document.getElementById('nc-target-workspace').value.trim() || undefined;
  const parentTaskId = document.getElementById('nc-parent').value || undefined;
  const assignedModel = document.getElementById('nc-model').value || undefined;
  const assignedReasoningEffort = document.getElementById('nc-reasoning-effort').value || undefined;
  const executionMode = document.getElementById('nc-mode').value || 'single';
  const autoStart = document.getElementById('nc-autostart').checked;

  const maxTotal = parseInt(document.getElementById('nc-budget-total').value, 10);
  const maxUncached = parseInt(document.getElementById('nc-budget-uncached').value, 10);
  const maxCost = parseInt(document.getElementById('nc-budget-cost').value, 10);
  const budget = {};
  if (!Number.isNaN(maxTotal) && maxTotal > 0) budget.maxTotalTokens = maxTotal;
  if (!Number.isNaN(maxUncached) && maxUncached > 0) budget.maxUncachedPromptTokens = maxUncached;
  if (!Number.isNaN(maxCost) && maxCost > 0) budget.maxCostMicroUsd = maxCost;

  try {
    if (state.botMode) {
      await api('/api/board/create', 'POST', {
        title,
        description: description || title,
        acceptanceCriteria: acceptanceCriteria || description || title,
        assigneePersonaId,
        reviewerPersonaId,
        targetWorkspaceDir,
        parentTaskId,
        assignedModel,
        assignedReasoningEffort,
        autoStart,
        budget: Object.keys(budget).length > 0 ? budget : undefined
      });
    } else {
      await api('/api/cards', 'POST', {
        title,
        description: description || title,
        prompt: description || title,
        executionMode,
        parentTaskId,
        model: assignedModel,
        reasoningEffort: assignedReasoningEffort,
        autoStart
      });
    }
    document.getElementById('new-card-dialog').close();
    document.getElementById('board-create-form').reset();
    showToast('Card created.');
    await refreshStateOnly();
  } catch (err) {
    showToast(err.message, 'error');
  }
});

document.getElementById('edit-cancel').addEventListener('click', () => {
  document.getElementById('edit-dialog').close();
});
document.getElementById('edit-save').addEventListener('click', async () => {
  const relativePath = document.getElementById('edit-path').value.trim();
  const content = document.getElementById('edit-content').value;
  if (!editingTaskId || !relativePath) return;
  try {
    await api('/api/cards/edit', 'POST', { taskId: editingTaskId, relativePath, content });
    document.getElementById('edit-dialog').close();
    showToast('Saved & cascaded rebase.');
    await refreshStateOnly();
  } catch (err) {
    showToast(err.message, 'error');
  }
});

document.getElementById('btn-global-stop').addEventListener('click', () => {
  api('/api/signal', 'POST', { signal: 'SIGSTOP', pid: 1 })
    .then(refreshStateOnly).catch(err => showToast(err.message, 'error'));
});
document.getElementById('btn-global-cont').addEventListener('click', () => {
  api('/api/signal', 'POST', { signal: 'SIGCONT', pid: 1 })
    .then(refreshStateOnly).catch(err => showToast(err.message, 'error'));
});
document.getElementById('btn-shutdown').addEventListener('click', () => {
  api('/api/shutdown', 'POST', {}).catch(() => {});
});

window.__fmWorkbenchHelpers = {
  escapeHtml,
  handleWsMessage,
  selectPersona: (personaId) => {
    selectedPersonaId = personaId;
    if (selectedPersonaId !== loadedPersonaInspectorId) {
      personaInspectorStale = true;
    }
    return inspectSelectedPersona();
  },
  getCacheState: () => ({
    selectedPersonaId,
    loadedPersonaInspectorId,
    personaInspectorStale,
    growthTimelineStale,
    cards: state.cards
  })
};

refresh();
connectWs();
