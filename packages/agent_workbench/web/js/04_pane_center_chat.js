// Center Pane: Single / Group Chat with Distinct Theme, maxBotTurns, Stream Isolation,
// and Inline Task Notification Cards ([D-1419]).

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
    ctx.startsWith('task:')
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

function appendSessionChatChunk(msg) {
  const update = msg && msg.params && msg.params.update;
  if (!update) return;
  const actor = msg.actor || {};
  const ctx = msg.contextId || actor.contextId || '';
  const pid = msg.personaId || actor.personaId || (state.botMode ? 'default' : 'mode_a');

  if (update.sessionUpdate === 'tool_call' || update.sessionUpdate === 'tool_call_update') {
    const title = update.title || update.name || update.toolCallId || 'tool';
    const status = update.status ? (' [' + update.status + ']') : '';
    pushUnifiedLog('tool', '@' + pid + ' ' + title + status, ctx);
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
    const pid = payload.personaId || 'default';
    const speakingState = String(payload.state || 'idle');
    const act = getPersonaActivity(pid);
    act.speaking = speakingState === 'speaking';
    act.checkingIntent = speakingState === 'checking_intent';
    if (typeof payload.botTurnsExecuted === 'number') {
      groupTurnCurrent = payload.botTurnsExecuted;
    }
    if (typeof payload.maxBotTurns === 'number') {
      groupTurnMax = payload.maxBotTurns;
    }
    if (payload.contextId === 'chat:group') {
      groupChatRunning = speakingState !== 'idle';
    }
    renderLeftBotList();
    renderCenterChat();
    return;
  }

  if (eventKind === 'group_round_finished') {
    groupChatRunning = false;
    if (typeof payload.botTurnsExecuted === 'number') {
      groupTurnCurrent = payload.botTurnsExecuted;
    }
    for (const act of activityByPersona.values()) {
      act.speaking = false;
      act.checkingIntent = false;
    }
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

    // Replace active streaming bubble if matching bot_message arrives
    if (entry.kind === 'bot_message' && streamingBubbleByKey.has(bubbleKey)) {
      const streamingEntry = streamingBubbleByKey.get(bubbleKey);
      const idx = list.indexOf(streamingEntry);
      streamingBubbleByKey.delete(bubbleKey);
      if (idx >= 0) {
        list[idx] = entry;
      } else {
        list.push(entry);
      }
      const act = getPersonaActivity(pid);
      act.speaking = false;
      act.checkingIntent = false;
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
  const cardId = meta.cardId || '';
  const toState = String(meta.toState || '').toLowerCase();
  const title = meta.title || cardId || 'タスク通知';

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

  // Inline needs_input form inside notification card
  if (toState === 'needs_input') {
    const liveCard = (state.cards || []).find(c => cardIdOf(c) === cardId);
    const pendingInput = meta.pendingInput || (liveCard && liveCard.pendingInput) || {};
    const formWrap = document.createElement('div');
    formWrap.className = 'notify-inline-form';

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
    ansBtn.className = 'ok small';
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

  // Action buttons row
  const actions = document.createElement('div');
  actions.className = 'card-actions';

  if (cardId) {
    const diffBtn = document.createElement('button');
    diffBtn.type = 'button';
    diffBtn.className = 'subtle small';
    diffBtn.textContent = '差分 (jj diff) を確認';
    diffBtn.addEventListener('click', () => openDiffViewerDialog(cardId, title));
    actions.appendChild(diffBtn);
  }

  if (toState === 'review' && cardId) {
    const approveBtn = document.createElement('button');
    approveBtn.type = 'button';
    approveBtn.className = 'ok small';
    approveBtn.textContent = '承認して Done へ';
    approveBtn.addEventListener('click', async () => {
      try {
        await api('/api/board/transition', 'POST', {
          cardId,
          toState: 'done',
          actorType: 'human'
        });
        showToast('カードを Done へ承認しました', 'ok');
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
    rwSubmit.className = 'warn small';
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
        showToast('カードを Rework 差し戻ししました', 'ok');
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
    rwToggle.className = 'warn small';
    rwToggle.textContent = '差し戻し (Rework)';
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
      nextBtn.className = 'primary small';
      nextBtn.textContent = '次の Ready タスクを開始 (' + nextReady.title + ')';
      nextBtn.addEventListener('click', async () => {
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
          showToast('タスク開始エラー: ' + err.message, 'error');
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
    badge.textContent = activeChatMode === 'group' ? '全員参加ルーム' : '1対1 対話';
  }

  // Single header vs Group participants bar
  const singleBar = document.getElementById('single-chat-header');
  const groupBar = document.getElementById('group-participants-bar');
  const groupControls = document.getElementById('group-controls-bar');
  const modeANotice = document.getElementById('chat-mode-a-notice');
  const bootBanner = document.getElementById('bootstrap-banner');

  if (bootBanner) {
    bootBanner.classList.toggle('visible', Boolean(state.botMode && state.needsBootstrap));
  }

  const personas = getEffectivePersonasList();
  const selectedPersona = personas.find(p => p.personaId === selectedPersonaId) || personas[0];

  if (singleBar) singleBar.classList.toggle('hidden', activeChatMode !== 'single');
  if (groupBar) groupBar.classList.toggle('hidden', activeChatMode !== 'group');
  if (groupControls) groupControls.classList.toggle('hidden', activeChatMode !== 'group' || !state.botMode);
  if (modeANotice) modeANotice.classList.toggle('hidden', !(activeChatMode === 'group' && !state.botMode));

  if (activeChatMode === 'single' && selectedPersona) {
    renderAvatarInto(document.getElementById('single-chat-target-avatar'), selectedPersona);
    const nameEl = document.getElementById('single-chat-target-name');
    if (nameEl) nameEl.textContent = '1対1 対話相手: ' + (selectedPersona.displayName || selectedPersona.personaId);
    const metaEl = document.getElementById('single-chat-target-meta');
    if (metaEl) {
      const modelTxt = selectedPersona.effectiveModel || (state.session && state.session.currentModel) || '-';
      const effortTxt = (state.session && state.session.currentReasoningEffort) || 'default';
      metaEl.textContent = '@' + selectedPersona.personaId + ' | Model: ' + modelTxt + ' | Effort: ' + effortTxt;
    }
  }

  if (activeChatMode === 'group' && groupBar) {
    groupBar.replaceChildren();
    for (const p of personas) {
      const chip = document.createElement('span');
      const act = getPersonaActivity(p.personaId);
      chip.className = 'group-participant-chip' + (act.speaking ? ' is-speaking' : '');
      const av = document.createElement('span');
      av.className = 'avatar-chip small';
      renderAvatarInto(av, p);
      chip.appendChild(av);
      chip.appendChild(document.createTextNode('@' + p.personaId));
      groupBar.appendChild(chip);
    }
  }

  const counterEl = document.getElementById('group-turn-counter');
  if (counterEl) {
    const maxInput = document.getElementById('group-max-turns');
    const maxVal = maxInput ? (parseInt(maxInput.value, 10) || groupTurnMax) : groupTurnMax;
    counterEl.textContent = '発言 ' + groupTurnCurrent + ' / ' + maxVal + (groupChatRunning ? ' (議論中)' : '');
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
      ? 'You'
      : (isSys ? 'System' : ((entry.displayName || entry.personaId || 'Bot') + (entry.personaId ? ' (@' + entry.personaId + ')' : '')));
    head.appendChild(who);

    if (entry.timestampUtc) {
      const ts = document.createElement('span');
      ts.textContent = String(entry.timestampUtc).slice(11, 19);
      head.appendChild(ts);
    }
    item.appendChild(head);

    const body = document.createElement('div');
    body.className = 'msg-body';
    body.textContent = entry.text || '';
    item.appendChild(body);
    streamEl.appendChild(item);
  }
  streamEl.scrollTop = streamEl.scrollHeight;
}

async function submitChatMessage() {
  const input = document.getElementById('chat-input');
  if (!input) return;
  const message = input.value.trim();
  if (!message) return;

  if (activeChatMode === 'group') {
    if (!state.botMode) {
      showToast('グループチャットには Bot フォルダの接続が必要です', 'error');
      openWorkspaceSwitchDialog('botHome');
      return;
    }
    const maxInput = document.getElementById('group-max-turns');
    const maxTurns = Math.min(30, Math.max(1, parseInt(maxInput?.value || '6', 10) || 6));
    groupTurnMax = maxTurns;
    groupTurnCurrent = 0;
    const interrupt = groupChatRunning;
    groupChatRunning = true;
    input.value = '';
    renderCenterChat();
    try {
      const res = await api('/api/chat/group/send', 'POST', {
        message,
        maxBotTurns: maxTurns,
        defaultResponderPersonaId: selectedPersonaId || 'default',
        interrupt
      });
      groupTurnCurrent = typeof res.botTurnsExecuted === 'number' ? res.botTurnsExecuted : groupTurnCurrent;
      showToast('グループ議論終了: ' + (res.stopReason || 'done'), 'ok');
    } catch (err) {
      showToast('グループチャットエラー: ' + err.message, 'error');
    } finally {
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
  list.push({
    entryId: 'local_u_' + Date.now(),
    streamContextId: streamKey,
    kind: 'user_message',
    text: message,
    timestampUtc: new Date().toISOString()
  });
  input.value = '';
  const act = getPersonaActivity(targetPid);
  act.speaking = true;
  renderLeftBotList();
  renderCenterChat();

  try {
    await api('/api/chat/send', 'POST', {
      message,
      targetPersonaId: state.botMode ? targetPid : undefined,
      contextId: ctxId
    });
  } catch (err) {
    showToast('チャット送信エラー: ' + err.message, 'error');
  } finally {
    act.speaking = false;
    streamingBubbleByKey.delete(streamKey + '::' + targetPid);
    renderLeftBotList();
    await refreshActiveChatHistory();
    scheduleStateOnlyRefresh();
  }
}
