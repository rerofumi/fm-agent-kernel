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
