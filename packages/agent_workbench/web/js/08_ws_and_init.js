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
