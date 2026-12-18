// Right Pane Tab 1: Horizontal 6-Column Kanban Board, Card Editor Dialog,
// and Task Decomposition Preview Dialog ([D-1420]).

let draggedCardId = '';
let pendingSquashTarget = null;
let pendingDeleteTarget = null;
let kanbanBulkMode = false;
const selectedBulkCardIds = new Set();

function getVisibleFilteredCards() {
  return (Array.isArray(state.cards) ? state.cards : [])
    .filter(matchesWorkspaceFilter)
    .filter(matchesExceptionFilter)
    .slice()
    .sort(compareCardsByPriority);
}

function updateBulkDeleteControls() {
  const bulkBtn = document.getElementById('btn-kanban-bulk-mode');
  const delSelBtn = document.getElementById('btn-kanban-delete-selected');
  const visibleIds = new Set(getVisibleFilteredCards().map(c => cardIdOf(c)));
  for (const id of Array.from(selectedBulkCardIds)) {
    if (!visibleIds.has(id)) selectedBulkCardIds.delete(id);
  }
  if (bulkBtn) {
    bulkBtn.setAttribute('aria-pressed', kanbanBulkMode ? 'true' : 'false');
    bulkBtn.textContent = kanbanBulkMode ? '一括整理を終了' : '一括整理';
    bulkBtn.className = kanbanBulkMode ? 'warn small' : 'subtle small';
  }
  if (delSelBtn) {
    delSelBtn.classList.toggle('hidden', !kanbanBulkMode);
    delSelBtn.disabled = selectedBulkCardIds.size === 0;
    delSelBtn.textContent = '選択削除 (' + selectedBulkCardIds.size + ')';
  }
}

function toggleKanbanBulkMode(forceState) {
  kanbanBulkMode = typeof forceState === 'boolean' ? forceState : !kanbanBulkMode;
  if (!kanbanBulkMode) {
    selectedBulkCardIds.clear();
  }
  updateBulkDeleteControls();
  renderKanbanBoard();
}

function populateCardEditorDropdowns(selectedDependsOnIds = []) {
  const personas = getEffectivePersonasList();
  const s = state.session || {};
  const models = Array.isArray(s.availableModels) ? s.availableModels : [];
  const efforts = Array.isArray(s.availableReasoningEfforts) && s.availableReasoningEfforts.length > 0
    ? s.availableReasoningEfforts
    : [
        { value: 'off', name: 'Off' },
        { value: 'low', name: 'Low' },
        { value: 'medium', name: 'Medium' },
        { value: 'high', name: 'High' },
        { value: 'max', name: 'Max' }
      ];

  const assigneeSel = document.getElementById('ce-assignee');
  const reviewerSel = document.getElementById('ce-reviewer');
  for (const sel of [assigneeSel, reviewerSel]) {
    if (!sel) continue;
    sel.replaceChildren();
    const blank = document.createElement('option');
    blank.value = '';
    blank.textContent = '(未指定 / 自動)';
    sel.appendChild(blank);
    for (const p of personas) {
      if (p.personaId === 'mode_a') continue;
      const opt = document.createElement('option');
      opt.value = p.personaId;
      opt.textContent = (p.displayName || p.personaId) + ' (@' + p.personaId + ')';
      sel.appendChild(opt);
    }
  }

  const parentSel = document.getElementById('ce-parent');
  if (parentSel) {
    parentSel.replaceChildren();
    const noneOpt = document.createElement('option');
    noneOpt.value = '';
    noneOpt.textContent = '(なし — ルートカード)';
    parentSel.appendChild(noneOpt);
    for (const c of (state.cards || [])) {
      const cid = cardIdOf(c);
      if (!cid || cid === editingCardId) continue;
      const opt = document.createElement('option');
      opt.value = cid;
      opt.textContent = cid + ': ' + (c.title || '');
      parentSel.appendChild(opt);
    }
  }

  const depListEl = document.getElementById('ce-depends-on-list');
  if (depListEl) {
    depListEl.replaceChildren();
    const selectedSet = new Set(
      Array.isArray(selectedDependsOnIds)
        ? selectedDependsOnIds.map(id => String(id).trim()).filter(Boolean)
        : []
    );
    const candidates = (state.cards || []).filter(c => {
      const cid = cardIdOf(c);
      return Boolean(cid) && cid !== editingCardId;
    });
    if (candidates.length === 0) {
      const empty = document.createElement('span');
      empty.className = 'muted-text';
      empty.textContent = '(選択可能な他カードがありません)';
      depListEl.appendChild(empty);
    } else {
      for (const c of candidates) {
        const cid = cardIdOf(c);
        const lbl = document.createElement('label');
        lbl.className = 'dep-checkbox-item';
        const cb = document.createElement('input');
        cb.type = 'checkbox';
        cb.value = cid;
        cb.checked = selectedSet.has(cid);
        lbl.appendChild(cb);
        lbl.appendChild(
          document.createTextNode(
            cid + ': ' + (c.title || cid) + ' [' + (c.state || 'backlog') + ']'
          )
        );
        depListEl.appendChild(lbl);
      }
    }
  }

  const modelSel = document.getElementById('ce-model');
  if (modelSel) {
    modelSel.replaceChildren();
    const defOpt = document.createElement('option');
    defOpt.value = '';
    defOpt.textContent = '未指定（担当プロファイルの設定モデルを使用）';
    modelSel.appendChild(defOpt);
    for (const m of models) {
      const opt = document.createElement('option');
      opt.value = m.value || m.id || '';
      opt.textContent = m.name || m.value || m.id || '';
      modelSel.appendChild(opt);
    }
  }

  const effortSel = document.getElementById('ce-reasoning-effort');
  if (effortSel) {
    effortSel.replaceChildren();
    const defOpt = document.createElement('option');
    defOpt.value = '';
    defOpt.textContent = '(プロファイル / セッション既定)';
    effortSel.appendChild(defOpt);
    for (const ef of efforts) {
      if (ef.value === 'default') continue;
      const opt = document.createElement('option');
      opt.value = ef.value || '';
      opt.textContent = ef.name || ef.value || '';
      effortSel.appendChild(opt);
    }
  }
}

function getBlockedReasonBadge(card) {
  const st = String((card && (card.rawState || card.state)) || '').toLowerCase();
  if (isStepLimitPausedCard(card)) {
    return { label: '⏸ ループ上限一時停止（継続可能）', cls: 'step-limit' };
  }
  if (st === 'needs_input') return { label: 'NEEDS INPUT', cls: 'needs-input' };
  if (st === 'conflict' || (card && card.hasConflicts)) return { label: 'CONFLICT', cls: 'conflict' };
  if (st === 'failed') return { label: 'FAILED', cls: 'failed' };
  if (st === 'blocked') return { label: 'BLOCKED', cls: 'blocked' };
  return null;
}

function formatDiscussionEventKind(kind) {
  switch (String(kind || '').trim()) {
    case 'review_approved':
      return '承認';
    case 'review_rework':
      return '差し戻し';
    case 'review_findings_pending':
      return '自動レビュー所見';
    case 'review_error':
      return '自動レビューエラー';
    case 'step_limit_paused':
      return 'ループ上限一時停止';
    case 'step_limit_resumed':
      return '継続再開';
    case 'implementation_completed':
      return '実装完了';
    case 'human_comment':
      return 'コメント';
    case 'integration_started':
      return '本流統合開始';
    case 'integrated':
      return '本流統合完了';
    case 'integration_skipped_empty':
      return '変更なし統合完了';
    case 'integration_conflict':
      return '本流統合競合';
    case 'integration_failed':
      return '本流統合失敗';
    case 'plan_finalized':
      return 'プラン確定';
    case 'plan_finalizer_failed':
      return 'プラン確定失敗';
    case 'workspace_archived':
      return 'WS回収済み';
    case 'dependency_ready_promoted':
      return '依存解除→Ready昇格';
    case 'plan_squashed':
      return 'プラン一括Squash';
    default:
      return String(kind || '更新');
  }
}

function getSelectedDependsOnCardIds() {
  const depListEl = document.getElementById('ce-depends-on-list');
  if (!depListEl) return [];
  const selected = [];
  depListEl.querySelectorAll('input[type="checkbox"]').forEach(cb => {
    if (cb.checked && cb.value) selected.push(String(cb.value).trim());
  });
  return selected;
}

function getReviewStatusInfo(card) {
  const cid = cardIdOf(card);
  const st = String((card && (card.rawState || card.state)) || '').toLowerCase();
  if (st !== 'review') return null;

  const log = Array.isArray(card.discussionLog) ? card.discussionLog : [];
  const latestEntry = log.length > 0 ? log[log.length - 1] : null;
  const latestComment = latestEntry && latestEntry.message ? String(latestEntry.message).trim() : '';
  const diag = String(card.diagnosticReason || '');

  if (activeReviewCardIds.has(cid)) {
    return {
      label: '🔄 自動レビュー実行中 (@' + (card.reviewerPersonaId || 'reviewer') + ')',
      cls: 'accent',
      isRunning: true,
      hasFindings: false,
      latestComment
    };
  }
  if (!card.reviewerPersonaId) {
    return {
      label: '👤 人間レビュー待ち',
      cls: 'subtle',
      isRunning: false,
      hasFindings: false,
      latestComment
    };
  }
  const latestKind = latestEntry ? String(latestEntry.eventKind || '') : '';
  if (diag === 'AUTO_REVIEW_ERROR' || latestKind === 'review_error') {
    return {
      label: '⚠ 自動レビュー要確認',
      cls: 'failed',
      isRunning: false,
      hasFindings: true,
      latestComment
    };
  }
  if (diag.startsWith('AUTO_REVIEW_') || latestKind === 'review_findings_pending') {
    return {
      label: '📋 自動レビュー所見あり・人間確認待ち',
      cls: 'needs-input',
      isRunning: false,
      hasFindings: true,
      latestComment
    };
  }
  return {
    label: '⏳ 自動レビュー待機中 (@' + card.reviewerPersonaId + ')',
    cls: 'purple',
    isRunning: false,
    hasFindings: false,
    latestComment
  };
}

function updateCardEditorEffectiveModelsPreview() {
  const previewEl = document.getElementById('ce-effective-models-preview');
  if (!previewEl) return;
  previewEl.replaceChildren();
  const assignedModel = (document.getElementById('ce-model')?.value || '').trim();
  const assigneePersonaId = (document.getElementById('ce-assignee')?.value || '').trim();
  const reviewerPersonaId = (document.getElementById('ce-reviewer')?.value || '').trim();
  const predicted = resolvePredictedCardModels({
    assignedModel,
    assigneePersonaId,
    reviewerPersonaId
  });

  const execRow = document.createElement('div');
  execRow.className = 'preview-model-row';
  const execLbl = document.createElement('strong');
  execLbl.textContent = '実行予定モデル: ';
  execRow.appendChild(execLbl);
  execRow.appendChild(document.createTextNode(predicted.executor.model + ' '));
  const execBadge = document.createElement('span');
  execBadge.className = 'badge' + (predicted.executor.warning ? ' failed' : ' accent');
  execBadge.textContent = predicted.executor.reasonLabel;
  execRow.appendChild(execBadge);
  previewEl.appendChild(execRow);

  const revRow = document.createElement('div');
  revRow.className = 'preview-model-row';
  const revLbl = document.createElement('strong');
  revLbl.textContent = 'レビュー予定モデル: ';
  revRow.appendChild(revLbl);
  revRow.appendChild(document.createTextNode(predicted.reviewer.model + ' '));
  if (predicted.reviewer.reasonLabel) {
    const revBadge = document.createElement('span');
    revBadge.className = 'badge' + (predicted.reviewer.warning ? ' failed' : ' purple');
    revBadge.textContent = predicted.reviewer.reasonLabel;
    revRow.appendChild(revBadge);
  }
  previewEl.appendChild(revRow);
}

async function reorderCardAction(cardId, position, laneKey) {
  try {
    await api('/api/board/reorder', 'POST', {
      cardId,
      position,
      column: laneKey
    });
    scheduleStateOnlyRefresh();
  } catch (err) {
    showToast('順列変更エラー: ' + err.message, 'error');
  }
}

async function startOrResumeCard(card) {
  const cid = cardIdOf(card);
  if (!cid) return;
  clearKanbanErrorBanner();
  const st = String(card.rawState || card.state || '').toLowerCase();
  try {
    if (state.botMode) {
      const origin = {
        originChatContextId: currentChatStreamKey(),
        originPersonaId: selectedPersonaId
      };
      if (st === 'ready') {
        await api('/api/board/dispatch', 'POST', {
          cardId: cid,
          ...origin
        });
      } else if (st === 'paused') {
        await api('/api/board/transition', 'POST', {
          cardId: cid,
          toState: 'in_progress',
          actorType: 'human',
          ...origin,
          reasoningEffort: card.assignedReasoningEffort || undefined
        });
      } else {
        await api('/api/board/transition', 'POST', {
          cardId: cid,
          toState: 'ready',
          actorType: 'human',
          ...origin,
          reasoningEffort: card.assignedReasoningEffort || undefined
        });
      }
    } else {
      await api('/api/cards/run', 'POST', {
        taskId: cid,
        prompt: card.description || card.title,
        model: card.assignedModel || undefined,
        reasoningEffort: card.assignedReasoningEffort || undefined
      });
    }
    showToast('カードを開始しました: ' + cid, 'ok');
    scheduleStateOnlyRefresh();
  } catch (err) {
    const mapped = resolveBoardActionErrorMessage(err, { cardId: cid });
    showKanbanErrorBanner(mapped);
    showToast('カード開始エラー: ' + mapped, 'error');
  }
}

function renderKanbanBoard() {
  const laneKeys = ['backlog', 'ready', 'in_progress', 'blocked', 'review', 'done'];
  const grouped = {};
  for (const k of laneKeys) grouped[k] = [];

  const cards = getVisibleFilteredCards();

  for (const c of cards) {
    const lane = canonicalLaneForCard(c, state.pendingPermissions);
    if (grouped[lane]) grouped[lane].push(c);
    else grouped.backlog.push(c);
  }

  const clearDoneBtn = document.getElementById('btn-lane-clear-done');
  if (clearDoneBtn) {
    const doneCount = grouped.done.length;
    clearDoneBtn.disabled = doneCount === 0;
    clearDoneBtn.title = doneCount > 0
      ? ('表示中の Done カード (' + doneCount + '件) を一斉削除')
      : '削除対象の Done カードはありません';
  }
  updateBulkDeleteControls();

  for (const laneKey of laneKeys) {
    const bodyEl = document.getElementById('lane-' + laneKey);
    const countEl = document.getElementById('count-' + laneKey);
    const list = grouped[laneKey];
    if (countEl) countEl.textContent = String(list.length);
    if (!bodyEl) continue;
    bodyEl.replaceChildren();
    bodyEl.ondragover = (ev) => {
      ev.preventDefault();
    };
    bodyEl.ondrop = async (ev) => {
      ev.preventDefault();
      const fromId = draggedCardId || (ev.dataTransfer && ev.dataTransfer.getData('text/plain'));
      draggedCardId = '';
      if (!fromId) return;
      const fromCard = (state.cards || []).find(item => cardIdOf(item) === fromId);
      if (!fromCard) return;
      const fromLane = canonicalLaneForCard(fromCard, state.pendingPermissions);
      if (fromLane !== laneKey && laneKey === 'ready') {
        await startOrResumeCard(fromCard);
      }
    };

    for (const card of list) {
      const cid = cardIdOf(card);
      const cardEl = document.createElement('article');
      cardEl.className = 'kanban-card';
      cardEl.setAttribute('data-card-id', cid);
      cardEl.draggable = true;

      cardEl.addEventListener('dragstart', (ev) => {
        draggedCardId = cid;
        if (ev.dataTransfer) {
          ev.dataTransfer.effectAllowed = 'move';
          ev.dataTransfer.setData('text/plain', cid);
        }
      });
      cardEl.addEventListener('dragover', (ev) => {
        ev.preventDefault();
        cardEl.classList.add('drag-over');
      });
      cardEl.addEventListener('dragleave', () => {
        cardEl.classList.remove('drag-over');
      });
      cardEl.addEventListener('drop', async (ev) => {
        ev.preventDefault();
        ev.stopPropagation();
        cardEl.classList.remove('drag-over');
        const fromId = draggedCardId || (ev.dataTransfer && ev.dataTransfer.getData('text/plain'));
        draggedCardId = '';
        if (!fromId || fromId === cid) return;
        const fromCard = (state.cards || []).find(item => cardIdOf(item) === fromId);
        const fromLane = fromCard ? canonicalLaneForCard(fromCard, state.pendingPermissions) : laneKey;
        if (fromCard && fromLane !== laneKey && laneKey === 'ready') {
          await startOrResumeCard(fromCard);
          return;
        }
        const laneIds = list.map(item => cardIdOf(item)).filter(id => id !== fromId);
        const targetIdx = laneIds.indexOf(cid);
        laneIds.splice(targetIdx >= 0 ? targetIdx : laneIds.length, 0, fromId);
        try {
          await api('/api/board/reorder', 'POST', {
            orderedCardIds: laneIds,
            column: laneKey
          });
          scheduleStateOnlyRefresh();
        } catch (err) {
          showToast('並び替えエラー: ' + err.message, 'error');
        }
      });

      cardEl.addEventListener('click', () => {
        if (kanbanBulkMode) {
          if (selectedBulkCardIds.has(cid)) selectedBulkCardIds.delete(cid);
          else selectedBulkCardIds.add(cid);
          cardEl.classList.toggle('bulk-selected', selectedBulkCardIds.has(cid));
          const cb = cardEl.querySelector('.card-bulk-check');
          if (cb) cb.checked = selectedBulkCardIds.has(cid);
          updateBulkDeleteControls();
          return;
        }
        openCardEditorDialog('edit', card);
      });

      if (kanbanBulkMode) {
        const isSel = selectedBulkCardIds.has(cid);
        if (isSel) cardEl.classList.add('bulk-selected');
        const bulkRow = document.createElement('label');
        bulkRow.className = 'card-bulk-row';
        bulkRow.addEventListener('click', (ev) => ev.stopPropagation());
        const cb = document.createElement('input');
        cb.type = 'checkbox';
        cb.className = 'card-bulk-check';
        cb.checked = isSel;
        cb.addEventListener('change', () => {
          if (cb.checked) selectedBulkCardIds.add(cid);
          else selectedBulkCardIds.delete(cid);
          cardEl.classList.toggle('bulk-selected', cb.checked);
          updateBulkDeleteControls();
        });
        const lbl = document.createElement('span');
        lbl.textContent = '削除対象に選択';
        bulkRow.appendChild(cb);
        bulkRow.appendChild(lbl);
        cardEl.appendChild(bulkRow);
      }

      const badges = document.createElement('div');
      badges.className = 'badge-row';

      const blockedBadge = getBlockedReasonBadge(card);
      if (blockedBadge) {
        const b = document.createElement('span');
        b.className = 'badge ' + blockedBadge.cls;
        b.textContent = blockedBadge.label;
        badges.appendChild(b);
      }

      const idBadge = document.createElement('span');
      idBadge.className = 'badge';
      idBadge.textContent = cid;
      badges.appendChild(idBadge);

      if (card.assigneePersonaId) {
        const ab = document.createElement('span');
        ab.className = 'badge accent';
        ab.textContent = '@' + card.assigneePersonaId;
        badges.appendChild(ab);
      }
      if (card.reviewerPersonaId) {
        const rb = document.createElement('span');
        rb.className = 'badge purple';
        rb.textContent = 'rev:@' + card.reviewerPersonaId;
        badges.appendChild(rb);
      }
      if (card.assignedReasoningEffort) {
        const eb = document.createElement('span');
        eb.className = 'badge';
        eb.textContent = 'effort: ' + card.assignedReasoningEffort;
        badges.appendChild(eb);
      }
      if (card.queued) {
        const qb = document.createElement('span');
        qb.className = 'badge accent';
        qb.textContent = 'queued #' + (card.queuePosition || 1);
        badges.appendChild(qb);
      }

      const rawCardState = String(card.rawState || card.state || '').toLowerCase();
      const unmetDeps = Array.isArray(card.unmetDependencyCardIds)
        ? card.unmetDependencyCardIds
        : [];
      if (rawCardState === 'backlog' && unmetDeps.length > 0) {
        const db = document.createElement('span');
        db.className = 'badge dep-wait';
        db.textContent = '⏳ 依存待機 (' + unmetDeps.length + ')';
        db.title = '待機中の先行カード: ' + unmetDeps.join(', ');
        badges.appendChild(db);
      }

      const integBadge = formatIntegrationBadgeInfo(card);
      if (integBadge) {
        const ib = document.createElement('span');
        ib.className = 'badge ' + integBadge.cls;
        ib.textContent = integBadge.label;
        badges.appendChild(ib);
      }

      if (card.workspaceArchived === true) {
        const wb = document.createElement('span');
        wb.className = 'badge ws-archived';
        wb.textContent = '🗄 WS回収済';
        badges.appendChild(wb);
      }
      cardEl.appendChild(badges);

      const titleEl = document.createElement('div');
      titleEl.className = 'card-title';
      titleEl.textContent = card.title || cid;
      cardEl.appendChild(titleEl);

      if (card.description) {
        const sub = document.createElement('div');
        sub.className = 'card-sub';
        sub.textContent = String(card.description).slice(0, 90);
        cardEl.appendChild(sub);
      }

      // Live tool / subprocess indicator on active card ([D-1517])
      const cardToolsMap = activeToolsByCardId.get(cid);
      if (cardToolsMap && cardToolsMap.size > 0) {
        const toolsArr = Array.from(cardToolsMap.values());
        const subproc = toolsArr.find(t => t && t.isSubprocess);
        const latestTool = subproc || toolsArr[toolsArr.length - 1];
        if (latestTool) {
          const liveRow = document.createElement('div');
          liveRow.className = 'card-live-tool';
          const prefix = latestTool.isSubprocess ? '⚙ ' : '🔧 ';
          liveRow.textContent = prefix + String(latestTool.title || latestTool.syscallName || 'tool').slice(0, 48);
          cardEl.appendChild(liveRow);
        }
      }

      // Review 3-category badge & latest comment summary ([D-1518] §4.6)
      const reviewInfo = getReviewStatusInfo(card);
      if (reviewInfo) {
        const revRow = document.createElement('div');
        revRow.className = 'badge-row';
        const revBadge = document.createElement('span');
        revBadge.className = 'badge ' + reviewInfo.cls;
        revBadge.textContent = reviewInfo.label;
        revRow.appendChild(revBadge);
        cardEl.appendChild(revRow);
        if (reviewInfo.latestComment) {
          const cmt = document.createElement('div');
          cmt.className = 'card-sub card-review-summary';
          cmt.textContent = reviewInfo.latestComment.slice(0, 100);
          cardEl.appendChild(cmt);
        }
      }

      // Predicted effective model badge footer ([D-1518] §4.4)
      const predModels = resolvePredictedCardModels({
        assignedModel: card.assignedModel,
        assigneePersonaId: card.assigneePersonaId,
        reviewerPersonaId: card.reviewerPersonaId
      });
      const modelFoot = document.createElement('div');
      modelFoot.className = 'card-model-footer';
      const shortExec = predModels.executor.model.includes('/')
        ? predModels.executor.model.split('/').slice(1).join('/')
        : predModels.executor.model;
      let footText = 'Model: ' + shortExec + ' (' + predModels.executor.reasonLabel + ')';
      if (String(card.rawState || card.state || '').toLowerCase() === 'review' && card.reviewerPersonaId) {
        const shortRev = predModels.reviewer.model.includes('/')
          ? predModels.reviewer.model.split('/').slice(1).join('/')
          : predModels.reviewer.model;
        footText += ' | Rev: ' + shortRev;
      }
      modelFoot.textContent = footText;
      cardEl.appendChild(modelFoot);

      const reorderRow = document.createElement('div');
      reorderRow.className = 'card-reorder-row';

      const btnTop = document.createElement('button');
      btnTop.type = 'button';
      btnTop.className = 'subtle small';
      btnTop.textContent = 'Top';
      btnTop.title = '先頭へ移動';
      btnTop.addEventListener('click', (ev) => {
        ev.stopPropagation();
        reorderCardAction(cid, 'top', laneKey);
      });
      reorderRow.appendChild(btnTop);

      const btnUp = document.createElement('button');
      btnUp.type = 'button';
      btnUp.className = 'subtle small';
      btnUp.textContent = 'Up';
      btnUp.title = '上へ移動';
      btnUp.addEventListener('click', (ev) => {
        ev.stopPropagation();
        reorderCardAction(cid, 'up', laneKey);
      });
      reorderRow.appendChild(btnUp);

      const btnDown = document.createElement('button');
      btnDown.type = 'button';
      btnDown.className = 'subtle small';
      btnDown.textContent = 'Dn';
      btnDown.title = '下へ移動';
      btnDown.addEventListener('click', (ev) => {
        ev.stopPropagation();
        reorderCardAction(cid, 'down', laneKey);
      });
      reorderRow.appendChild(btnDown);

      const st = String(card.rawState || card.state || '').toLowerCase();
      if (st === 'backlog' || st === 'ready' || st === 'paused' || st === 'todo') {
        const sp = document.createElement('span');
        sp.className = 'spacer';
        reorderRow.appendChild(sp);

        const startBtn = document.createElement('button');
        startBtn.type = 'button';
        startBtn.className = 'ok small';
        startBtn.textContent = '開始';
        startBtn.addEventListener('click', (ev) => {
          ev.stopPropagation();
          startOrResumeCard(card);
        });
        reorderRow.appendChild(startBtn);
      } else if (isStepLimitPausedCard(card)) {
        const sp = document.createElement('span');
        sp.className = 'spacer';
        reorderRow.appendChild(sp);

        const contBtn = document.createElement('button');
        contBtn.type = 'button';
        contBtn.className = 'primary small btn-continue-paused';
        contBtn.textContent = '▶ 続けて';
        contBtn.disabled = continuingCardIds.has(cid);
        contBtn.addEventListener('click', (ev) => {
          ev.stopPropagation();
          contBtn.disabled = true;
          continuePausedCard(cid);
        });
        reorderRow.appendChild(contBtn);
      } else if (st === 'review' && card.reviewerPersonaId && !activeReviewCardIds.has(cid)) {
        const sp = document.createElement('span');
        sp.className = 'spacer';
        reorderRow.appendChild(sp);

        const runRevBtn = document.createElement('button');
        runRevBtn.type = 'button';
        runRevBtn.className = 'primary small btn-run-review';
        runRevBtn.textContent = (reviewInfo && reviewInfo.hasFindings) ? '自動レビューを再実行' : '自動レビューを実行';
        runRevBtn.addEventListener('click', (ev) => {
          ev.stopPropagation();
          triggerManualBoardReview(cid, card.reviewerPersonaId);
        });
        reorderRow.appendChild(runRevBtn);
      } else {
        const sp = document.createElement('span');
        sp.className = 'spacer';
        reorderRow.appendChild(sp);
      }

      const quickDelBtn = document.createElement('button');
      quickDelBtn.type = 'button';
      quickDelBtn.className = 'danger small card-quick-delete';
      quickDelBtn.textContent = '削除';
      quickDelBtn.title = 'このカードを削除';
      quickDelBtn.addEventListener('click', (ev) => {
        ev.stopPropagation();
        openCardDeleteDialog(card);
      });
      reorderRow.appendChild(quickDelBtn);

      cardEl.appendChild(reorderRow);
      bodyEl.appendChild(cardEl);
    }
  }
}

function validateCardEditorSegregation() {
  const assignee = (document.getElementById('ce-assignee')?.value || '').trim();
  const reviewer = (document.getElementById('ce-reviewer')?.value || '').trim();
  const warnEl = document.getElementById('ce-validation-warn');
  if (!warnEl) return true;
  if (assignee && reviewer && assignee === reviewer) {
    warnEl.textContent = '職務分掌エラー: 担当プロファイル (Assignee) と独立レビュアー (Reviewer) に同一プロファイルは指定できません。';
    warnEl.classList.remove('hidden');
    return false;
  }
  if (cardEditorMode !== 'edit' && state.botMode) {
    const autoStart = Boolean(document.getElementById('ce-autostart')?.checked);
    if (autoStart && !assignee) {
      warnEl.textContent = 'Bot モードで「作成と同時に実行開始」を使うには担当プロファイル (Assignee) を選択してください。';
      warnEl.classList.remove('hidden');
      return false;
    }
  }
  warnEl.textContent = '';
  warnEl.classList.add('hidden');
  return true;
}

function openCardEditorDialog(mode, card) {
  const dlg = document.getElementById('card-editor-dialog');
  if (!dlg) return;

  cardEditorMode = mode === 'edit' && card ? 'edit' : 'create';
  editingCardId = cardEditorMode === 'edit' ? cardIdOf(card) : '';
  const c = card || {};
  populateCardEditorDropdowns(Array.isArray(c.dependsOnCardIds) ? c.dependsOnCardIds : []);

  const heading = document.getElementById('card-editor-heading');
  const submitBtn = document.getElementById('btn-ce-submit');
  const decBtn = document.getElementById('btn-ce-decompose');
  const govSec = document.getElementById('ce-governance-section');
  const autoWrap = document.getElementById('ce-autostart-wrap');
  const modeWrap = document.getElementById('ce-mode-wrap');

  if (heading) {
    heading.textContent = cardEditorMode === 'edit'
      ? ('タスク詳細・常時編集: ' + editingCardId)
      : '新規タスク作成';
  }
  if (submitBtn) submitBtn.textContent = cardEditorMode === 'edit' ? '保存 (Update)' : '作成 (Create)';
  if (decBtn) decBtn.classList.toggle('hidden', cardEditorMode !== 'edit');
  if (govSec) govSec.classList.toggle('hidden', cardEditorMode !== 'edit');
  if (autoWrap) autoWrap.classList.toggle('hidden', cardEditorMode === 'edit');
  if (modeWrap) modeWrap.classList.toggle('hidden', state.botMode || cardEditorMode === 'edit');

  const b = c.budget || {};
  const setVal = (id, val) => {
    const el = document.getElementById(id);
    if (el) el.value = val == null ? '' : String(val);
  };

  setVal('ce-title', c.title || '');
  setVal('ce-description', c.description || '');
  setVal('ce-acceptance', c.acceptanceCriteria || '');
  setVal('ce-assignee', c.assigneePersonaId || '');
  setVal('ce-reviewer', c.reviewerPersonaId || '');
  setVal('ce-target-workspace', c.targetWorkspaceDir || '');
  setVal('ce-parent', c.parentTaskId || '');
  setVal('ce-model', c.assignedModel || '');
  setVal('ce-reasoning-effort', c.assignedReasoningEffort || '');
  setVal('ce-max-reworks', c.maxReworks != null ? c.maxReworks : '');
  setVal('ce-max-replans', c.maxReplans != null ? c.maxReplans : '');
  setVal('ce-budget-total', b.maxTotalTokens != null ? b.maxTotalTokens : '');
  setVal('ce-budget-uncached', b.maxUncachedPromptTokens != null ? b.maxUncachedPromptTokens : '');
  setVal('ce-budget-cost', b.maxCostMicroUsd != null ? b.maxCostMicroUsd : '');

  validateCardEditorSegregation();
  updateCardEditorEffectiveModelsPreview();

  if (cardEditorMode === 'edit') {
    renderCardEditorGovernance(c);
  }

  if (typeof dlg.showModal === 'function' && !dlg.open) {
    dlg.showModal();
  }
}

function renderCardEditorGovernance(card) {
  const cid = cardIdOf(card);
  const metaEl = document.getElementById('ce-governance-meta');
  const budgetEl = document.getElementById('ce-budget-meters');
  const niBox = document.getElementById('ce-needs-input-box');
  const rwWrap = document.getElementById('ce-rework-wrap');
  const actionBar = document.getElementById('ce-action-bar');

  if (metaEl) {
    metaEl.replaceChildren();
    const rows = [
      ['State', card.state || '-'],
      ['workingChangeId', card.workingChangeId || '-'],
      ['implementedByPersonaIds', Array.isArray(card.implementedByPersonaIds) && card.implementedByPersonaIds.length > 0 ? card.implementedByPersonaIds.join(', ') : '(none)'],
      ['reworkCount', String(card.reworkCount || 0) + ' / ' + String(card.maxReworks != null ? card.maxReworks : 3)],
      ['sortOrder', card.sortOrder != null ? String(card.sortOrder) : '-'],
      ['originChatContextId', card.originChatContextId || '-'],
      ['dependsOnCardIds', Array.isArray(card.dependsOnCardIds) && card.dependsOnCardIds.length > 0 ? card.dependsOnCardIds.join(', ') : '(none)'],
      ['unmetDependencyCardIds', Array.isArray(card.unmetDependencyCardIds) && card.unmetDependencyCardIds.length > 0 ? card.unmetDependencyCardIds.join(', ') : '(none)'],
      ['integrationStatus', card.integrationStatus || 'not_integrated'],
      ['integratedCommitId', card.integratedCommitId || '-'],
      ['squashedCommitId', card.squashedCommitId || '-'],
      ['workspaceArchived', String(Boolean(card.workspaceArchived))]
    ];
    for (const [k, v] of rows) {
      const div = document.createElement('div');
      const strong = document.createElement('strong');
      strong.textContent = k + ': ';
      div.appendChild(strong);
      div.appendChild(document.createTextNode(v));
      metaEl.appendChild(div);
    }
  }

  if (budgetEl) {
    budgetEl.replaceChildren();
    const b = card.budget || {};
    const tUsed = b.consumedTotalTokens || 0;
    const tMax = b.maxTotalTokens || '-';
    const uUsed = b.consumedUncachedPromptTokens || 0;
    const uMax = b.maxUncachedPromptTokens || '-';
    const line = document.createElement('div');
    line.textContent =
      'Tokens: ' + tUsed + ' / ' + tMax +
      ' | consumedUncachedPromptTokens: ' + uUsed + ' / ' + uMax;
    budgetEl.appendChild(line);
  }

  const st = String(card.rawState || card.state || '').toLowerCase();
  if (niBox) {
    const hasNi = st === 'needs_input';
    const isStepLimit = isStepLimitPausedCard(card);
    niBox.classList.toggle('hidden', !hasNi);
    if (hasNi) {
      const pi = card.pendingInput || {};
      const rEl = document.getElementById('ce-needs-input-reason');
      const qEl = document.getElementById('ce-needs-input-question');
      const sEl = document.getElementById('ce-needs-input-summary');
      const oEl = document.getElementById('ce-needs-input-options');
      const ansEl = document.getElementById('ce-needs-input-answer');
      const contBtn = document.getElementById('btn-ce-continue-run');
      if (rEl) {
        rEl.textContent = isStepLimit ? '⏸ ループ上限一時停止（継続可能）' : 'NEEDS INPUT';
        rEl.className = 'badge ' + (isStepLimit ? 'step-limit' : 'needs-input');
      }
      if (contBtn) {
        contBtn.classList.toggle('hidden', !isStepLimit);
        contBtn.disabled = continuingCardIds.has(cid);
      }
      if (qEl) qEl.textContent = pi.question || (isStepLimit ? 'ループ上限に到達して一時停止しています。「続けて」を押して再開できます。' : '回答を入力してください');
      if (sEl) sEl.textContent = pi.contextSummary || '';
      if (ansEl) ansEl.value = '';
      if (oEl) {
        oEl.replaceChildren();
        for (const opt of (Array.isArray(pi.options) ? pi.options : [])) {
          const btn = document.createElement('button');
          btn.type = 'button';
          btn.className = 'subtle small';
          btn.textContent = String(opt);
          btn.addEventListener('click', () => {
            if (ansEl) ansEl.value = String(opt);
          });
          oEl.appendChild(btn);
        }
      }
    }
  }

  if (rwWrap) {
    rwWrap.classList.toggle('hidden', st !== 'review');
  }

  if (actionBar) {
    actionBar.replaceChildren();

    if (st === 'backlog' || st === 'ready' || st === 'paused' || st === 'todo') {
      const startBtn = document.createElement('button');
      startBtn.type = 'button';
      startBtn.className = 'ok small';
      startBtn.textContent = '実行開始';
      startBtn.addEventListener('click', async () => {
        await startOrResumeCard(card);
        const dlg = document.getElementById('card-editor-dialog');
        if (dlg && dlg.open) dlg.close();
      });
      actionBar.appendChild(startBtn);
    }

    const diffBtn = document.createElement('button');
    diffBtn.type = 'button';
    diffBtn.className = 'subtle small';
    diffBtn.textContent = '差分 (jj diff)';
    diffBtn.addEventListener('click', () => openDiffViewerDialog(cid, card.title));
    actionBar.appendChild(diffBtn);

    if (st === 'review') {
      if (card.reviewerPersonaId && !activeReviewCardIds.has(cid)) {
        const revInfo = getReviewStatusInfo(card);
        const runRevBtn = document.createElement('button');
        runRevBtn.id = 'btn-ce-run-review';
        runRevBtn.type = 'button';
        runRevBtn.className = 'primary small';
        runRevBtn.textContent = (revInfo && revInfo.hasFindings) ? '自動レビューを再実行' : '自動レビューを実行';
        runRevBtn.addEventListener('click', async () => {
          await triggerManualBoardReview(cid, card.reviewerPersonaId);
          const dlg = document.getElementById('card-editor-dialog');
          if (dlg && dlg.open) dlg.close();
        });
        actionBar.appendChild(runRevBtn);
      }

      const approveBtn = document.createElement('button');
      approveBtn.type = 'button';
      approveBtn.className = 'ok small';
      approveBtn.textContent = 'Approve -> Done';
      approveBtn.addEventListener('click', async () => {
        try {
          await api('/api/board/transition', 'POST', {
            cardId: cid,
            toState: 'done',
            actorType: 'human'
          });
          showToast('Approve -> Done 完了', 'ok');
          const dlg = document.getElementById('card-editor-dialog');
          if (dlg && dlg.open) dlg.close();
          scheduleStateOnlyRefresh();
        } catch (err) {
          showToast('Approve エラー: ' + err.message, 'error');
        }
      });
      actionBar.appendChild(approveBtn);
    }

    const editWsBtn = document.createElement('button');
    editWsBtn.type = 'button';
    editWsBtn.className = 'subtle small';
    editWsBtn.textContent = 'ワークスペースファイル編集';
    editWsBtn.addEventListener('click', () => {
      editingTaskId = cid;
      const tidEl = document.getElementById('edit-task-id');
      if (tidEl) tidEl.textContent = cid;
      const editDlg = document.getElementById('edit-dialog');
      if (editDlg && typeof editDlg.showModal === 'function') editDlg.showModal();
    });
    actionBar.appendChild(editWsBtn);

    if (isPostApprovalIntegrationEscalation(card)) {
      const retryBtn = document.createElement('button');
      retryBtn.id = 'btn-ce-retry-integrate';
      retryBtn.type = 'button';
      retryBtn.className = 'primary small';
      retryBtn.textContent = '本流へ再統合';
      retryBtn.addEventListener('click', async () => {
        try {
          await retryIntegrateCardApi(cid);
          showToast('本流への再統合を実行しました: ' + cid, 'ok');
          const dlg = document.getElementById('card-editor-dialog');
          if (dlg && dlg.open) dlg.close();
          scheduleStateOnlyRefresh();
        } catch (err) {
          showToast('再統合エラー: ' + err.message, 'error');
        }
      });
      actionBar.appendChild(retryBtn);
    }

    if (st === 'done' && !card.workspaceArchived) {
      const archiveBtn = document.createElement('button');
      archiveBtn.id = 'btn-ce-archive-ws';
      archiveBtn.type = 'button';
      archiveBtn.className = 'subtle small';
      archiveBtn.textContent = 'WSアーカイブ';
      archiveBtn.addEventListener('click', async () => {
        try {
          const res = await archiveCardApi(cid, false);
          const count = Array.isArray(res && res.archivedCardIds) ? res.archivedCardIds.length : 1;
          showToast('WS をアーカイブしました (' + count + '件)', 'ok');
          const dlg = document.getElementById('card-editor-dialog');
          if (dlg && dlg.open) dlg.close();
          scheduleStateOnlyRefresh();
        } catch (err) {
          showToast('アーカイブエラー: ' + err.message, 'error');
        }
      });
      actionBar.appendChild(archiveBtn);
    }

    const acceptanceHeader = parsePlanAcceptanceHeader(card);
    if (
      acceptanceHeader &&
      st === 'done' &&
      String(card.integrationStatus || '').toLowerCase() === 'integrated' &&
      !card.squashedCommitId
    ) {
      const squashBtn = document.createElement('button');
      squashBtn.id = 'btn-ce-plan-squash';
      squashBtn.type = 'button';
      squashBtn.className = 'warn small';
      squashBtn.textContent = 'プラン一括 Squash';
      squashBtn.addEventListener('click', () => {
        openPlanSquashDialog(acceptanceHeader.planDir, cid);
      });
      actionBar.appendChild(squashBtn);
    }

    const deleteBtn = document.createElement('button');
    deleteBtn.id = 'btn-ce-delete-card';
    deleteBtn.type = 'button';
    deleteBtn.className = 'danger small';
    deleteBtn.textContent = 'カード削除';
    deleteBtn.addEventListener('click', () => {
      openCardDeleteDialog(card);
    });
    actionBar.appendChild(deleteBtn);
  }

  // Review results & discussionLog timeline ([D-1518] §4.6, strictly DOM textContent)
  const discList = document.getElementById('ce-discussion-list');
  if (discList) {
    discList.replaceChildren();
    const entries = Array.isArray(card.discussionLog) ? card.discussionLog : [];
    if (entries.length === 0) {
      const empty = document.createElement('div');
      empty.className = 'muted-text';
      empty.textContent = '(ディスカッション・レビュー履歴はまだありません)';
      discList.appendChild(empty);
    } else {
      for (const entry of entries) {
        const item = document.createElement('div');
        item.className = 'discussion-entry';

        const head = document.createElement('div');
        head.className = 'discussion-entry-head';

        const actorSpan = document.createElement('strong');
        const actorId = entry.actorId || entry.actorPersonaId || 'system';
        const actorType = entry.actorType ? (' (' + entry.actorType + ')') : '';
        actorSpan.textContent = '@' + actorId + actorType;
        head.appendChild(actorSpan);

        const kindBadge = document.createElement('span');
        kindBadge.className = 'badge';
        kindBadge.textContent = formatDiscussionEventKind(entry.eventKind);
        head.appendChild(kindBadge);

        if (entry.fromState || entry.toState) {
          const trans = document.createElement('span');
          trans.className = 'muted-text';
          trans.textContent = (entry.fromState || '?') + ' → ' + (entry.toState || '?');
          head.appendChild(trans);
        }

        if (entry.timestampUtc) {
          const ts = document.createElement('span');
          ts.className = 'muted-text';
          ts.textContent = String(entry.timestampUtc).replace('T', ' ').slice(0, 19);
          head.appendChild(ts);
        }

        item.appendChild(head);

        const body = document.createElement('div');
        body.className = 'discussion-entry-body';
        body.textContent = entry.message || '';
        item.appendChild(body);

        discList.appendChild(item);
      }
    }
  }
}

async function submitCardEditorForm() {
  if (!validateCardEditorSegregation()) return;

  const title = (document.getElementById('ce-title')?.value || '').trim();
  if (!title) {
    showToast('タイトルは必須です', 'error');
    return;
  }

  const numOrUndef = (id) => {
    const raw = (document.getElementById(id)?.value || '').trim();
    if (!raw) return undefined;
    const n = parseInt(raw, 10);
    return Number.isFinite(n) ? n : undefined;
  };
  const strOrUndef = (id) => {
    const raw = (document.getElementById(id)?.value || '').trim();
    return raw ? raw : undefined;
  };

  const budget = {};
  const bTotal = numOrUndef('ce-budget-total');
  const bUncached = numOrUndef('ce-budget-uncached');
  const bCost = numOrUndef('ce-budget-cost');
  if (bTotal !== undefined) budget.maxTotalTokens = bTotal;
  if (bUncached !== undefined) budget.maxUncachedPromptTokens = bUncached;
  if (bCost !== undefined) budget.maxCostMicroUsd = bCost;

  const dlg = document.getElementById('card-editor-dialog');
  const dependsOnCardIds = getSelectedDependsOnCardIds();

  try {
    if (cardEditorMode === 'edit' && editingCardId) {
      const patch = {
        cardId: editingCardId,
        title,
        description: document.getElementById('ce-description')?.value || '',
        acceptanceCriteria: document.getElementById('ce-acceptance')?.value || '',
        assigneePersonaId: strOrUndef('ce-assignee') || null,
        reviewerPersonaId: strOrUndef('ce-reviewer') || null,
        targetWorkspaceDir: strOrUndef('ce-target-workspace'),
        parentTaskId: strOrUndef('ce-parent') || null,
        dependsOnCardIds,
        assignedModel: strOrUndef('ce-model') || null,
        assignedReasoningEffort: strOrUndef('ce-reasoning-effort') || null,
        maxReworks: numOrUndef('ce-max-reworks'),
        maxReplans: numOrUndef('ce-max-replans'),
        budget: Object.keys(budget).length > 0 ? budget : undefined
      };
      await api('/api/board/update', 'POST', patch);
      showToast('タスクを更新しました: ' + editingCardId, 'ok');
    } else if (state.botMode) {
      await api('/api/board/create', 'POST', {
        title,
        description: document.getElementById('ce-description')?.value || '',
        acceptanceCriteria: document.getElementById('ce-acceptance')?.value || '',
        assigneePersonaId: strOrUndef('ce-assignee'),
        reviewerPersonaId: strOrUndef('ce-reviewer'),
        targetWorkspaceDir: strOrUndef('ce-target-workspace'),
        parentTaskId: strOrUndef('ce-parent'),
        dependsOnCardIds: dependsOnCardIds.length > 0 ? dependsOnCardIds : undefined,
        assignedModel: strOrUndef('ce-model'),
        assignedReasoningEffort: strOrUndef('ce-reasoning-effort'),
        maxReworks: numOrUndef('ce-max-reworks'),
        maxReplans: numOrUndef('ce-max-replans'),
        budget: Object.keys(budget).length > 0 ? budget : undefined,
        autoStart: Boolean(document.getElementById('ce-autostart')?.checked),
        originChatContextId: currentChatStreamKey(),
        originPersonaId: selectedPersonaId
      });
      showToast('タスクを作成しました', 'ok');
    } else {
      await api('/api/cards', 'POST', {
        title,
        description: document.getElementById('ce-description')?.value || '',
        parentTaskId: strOrUndef('ce-parent'),
        model: strOrUndef('ce-model'),
        reasoningEffort: strOrUndef('ce-reasoning-effort'),
        executionMode: document.getElementById('ce-mode')?.value || 'single',
        autoStart: Boolean(document.getElementById('ce-autostart')?.checked)
      });
      showToast('カードを作成しました', 'ok');
    }
    if (dlg && dlg.open) dlg.close();
    scheduleStateOnlyRefresh();
  } catch (err) {
    const warnEl = document.getElementById('ce-validation-warn');
    if (warnEl) {
      warnEl.textContent = err.message;
      warnEl.classList.remove('hidden');
    }
    showToast('カード保存エラー: ' + err.message, 'error');
  }
}

// Task Decomposition Preview Dialog (U-02, [D-1420])

async function openDecomposePreview({ sourceCardId, requirementText }) {
  if (!state.botMode) {
    showToast('要件分析＆タスク分解には Bot フォルダの接続が必要です', 'error');
    openWorkspaceSwitchDialog('botHome');
    return;
  }
  const dlg = document.getElementById('decompose-preview-dialog');
  const sumEl = document.getElementById('dec-summary');
  const listEl = document.getElementById('dec-items-list');
  const errEl = document.getElementById('dec-error');
  if (!dlg || !listEl) return;

  if (errEl) {
    errEl.textContent = '';
    errEl.classList.add('hidden');
  }
  if (sumEl) sumEl.textContent = 'コードベースを Read-Only 調査し、サブタスク分解案を生成しています...';
  listEl.replaceChildren();
  currentDecomposePreview = null;
  if (typeof dlg.showModal === 'function' && !dlg.open) {
    dlg.showModal();
  }

  try {
    const res = await api('/api/board/decompose', 'POST', {
      sourceCardId: sourceCardId || undefined,
      requirementText: requirementText || undefined,
      analyzerPersonaId: selectedPersonaId || 'default',
      originChatContextId: currentChatStreamKey()
    });
    const preview = res.preview || res;
    currentDecomposePreview = {
      sourceCardId: preview.sourceCardId || sourceCardId || null,
      analysisSummary: preview.analysisSummary || '',
      subtasks: (Array.isArray(preview.subtasks) ? preview.subtasks : []).map((st, idx) => ({
        included: true,
        tempId: st.tempId || ('sub_' + (idx + 1)),
        title: st.title || ('Subtask ' + (idx + 1)),
        description: st.description || '',
        acceptanceCriteria: st.acceptanceCriteria || '',
        assigneePersonaId: st.assigneePersonaId || '',
        reviewerPersonaId: st.reviewerPersonaId || '',
        stackOnTempId: st.stackOnTempId || null,
        dependsOnCardIds: Array.isArray(st.dependsOnCardIds)
          ? st.dependsOnCardIds.map(x => String(x).trim()).filter(Boolean)
          : []
      }))
    };
    renderDecomposePreviewItems();
  } catch (err) {
    if (sumEl) sumEl.textContent = '分解プレビュー生成に失敗しました。';
    if (errEl) {
      errEl.textContent = err.message;
      errEl.classList.remove('hidden');
    }
  }
}

function openPlanSquashDialog(planDir, cardId) {
  const dlg = document.getElementById('plan-squash-dialog');
  const metaEl = document.getElementById('squash-target-meta');
  const msgEl = document.getElementById('squash-message-input');
  const errEl = document.getElementById('squash-error');
  if (!dlg) return;
  pendingSquashTarget = { planDir, cardId };
  if (metaEl) metaEl.textContent = '対象プラン: ' + (planDir || '-') + ' (Acceptance: ' + (cardId || '-') + ')';
  if (msgEl) msgEl.value = '';
  if (errEl) {
    errEl.textContent = '';
    errEl.classList.add('hidden');
  }
  if (typeof dlg.showModal === 'function' && !dlg.open) {
    dlg.showModal();
  }
}

async function submitPlanSquashDialog() {
  if (!pendingSquashTarget) return;
  const dlg = document.getElementById('plan-squash-dialog');
  const editorDlg = document.getElementById('card-editor-dialog');
  const msgEl = document.getElementById('squash-message-input');
  const errEl = document.getElementById('squash-error');
  if (errEl) {
    errEl.textContent = '';
    errEl.classList.add('hidden');
  }
  try {
    const message = (msgEl && msgEl.value ? msgEl.value : '').trim();
    const res = await planSquashApi({
      planDir: pendingSquashTarget.planDir,
      cardId: pendingSquashTarget.cardId,
      message: message || undefined
    });
    const squashedId = (res && (res.squashedCommitId || res.squashedChangeId)) || 'ok';
    showToast('プラン一括 Squash が完了しました: ' + squashedId, 'ok');
    pendingSquashTarget = null;
    if (dlg && dlg.open) dlg.close();
    if (editorDlg && editorDlg.open) editorDlg.close();
    scheduleStateOnlyRefresh();
  } catch (err) {
    if (errEl) {
      errEl.textContent = err.message;
      errEl.classList.remove('hidden');
    }
    showToast('プラン一括 Squash エラー: ' + err.message, 'error');
  }
}

function renderDecomposePreviewItems() {
  const sumEl = document.getElementById('dec-summary');
  const listEl = document.getElementById('dec-items-list');
  if (!currentDecomposePreview || !listEl) return;

  if (sumEl) {
    sumEl.textContent = currentDecomposePreview.analysisSummary || '(分析サマリなし)';
  }
  listEl.replaceChildren();

  const personas = getEffectivePersonasList().filter(p => p.personaId !== 'mode_a');
  const items = currentDecomposePreview.subtasks;

  items.forEach((item, idx) => {
    const card = document.createElement('div');
    card.className = 'dec-item-card';

    const top = document.createElement('div');
    top.className = 'chat-controls';

    const incLabel = document.createElement('label');
    incLabel.className = 'checkbox-label';
    const cb = document.createElement('input');
    cb.type = 'checkbox';
    cb.checked = item.included;
    cb.addEventListener('change', () => {
      item.included = cb.checked;
    });
    incLabel.appendChild(cb);
    incLabel.appendChild(document.createTextNode('採用 #' + (idx + 1)));
    top.appendChild(incLabel);

    const sp = document.createElement('span');
    sp.className = 'spacer';
    top.appendChild(sp);

    const upBtn = document.createElement('button');
    upBtn.type = 'button';
    upBtn.className = 'subtle small';
    upBtn.textContent = 'Up';
    upBtn.disabled = idx === 0;
    upBtn.addEventListener('click', () => {
      const tmp = items[idx - 1];
      items[idx - 1] = items[idx];
      items[idx] = tmp;
      renderDecomposePreviewItems();
    });
    top.appendChild(upBtn);

    const dnBtn = document.createElement('button');
    dnBtn.type = 'button';
    dnBtn.className = 'subtle small';
    dnBtn.textContent = 'Dn';
    dnBtn.disabled = idx === items.length - 1;
    dnBtn.addEventListener('click', () => {
      const tmp = items[idx + 1];
      items[idx + 1] = items[idx];
      items[idx] = tmp;
      renderDecomposePreviewItems();
    });
    top.appendChild(dnBtn);
    card.appendChild(top);

    const titleInp = document.createElement('input');
    titleInp.type = 'text';
    titleInp.value = item.title;
    titleInp.placeholder = 'サブタスクタイトル';
    titleInp.addEventListener('input', () => { item.title = titleInp.value; });
    card.appendChild(titleInp);

    const descInp = document.createElement('textarea');
    descInp.rows = 2;
    descInp.value = item.description;
    descInp.placeholder = '説明';
    descInp.addEventListener('input', () => { item.description = descInp.value; });
    card.appendChild(descInp);

    const acInp = document.createElement('input');
    acInp.type = 'text';
    acInp.value = item.acceptanceCriteria;
    acInp.placeholder = '受入条件';
    acInp.addEventListener('input', () => { item.acceptanceCriteria = acInp.value; });
    card.appendChild(acInp);

    const metaRow = document.createElement('div');
    metaRow.className = 'form-grid';

    const makePersonaSelect = (labelText, currentVal, onChange) => {
      const wrap = document.createElement('div');
      wrap.className = 'form-row';
      const lbl = document.createElement('label');
      lbl.textContent = labelText;
      const sel = document.createElement('select');
      const blank = document.createElement('option');
      blank.value = '';
      blank.textContent = '(自動)';
      sel.appendChild(blank);
      for (const p of personas) {
        const opt = document.createElement('option');
        opt.value = p.personaId;
        opt.textContent = '@' + p.personaId;
        sel.appendChild(opt);
      }
      sel.value = currentVal || '';
      sel.addEventListener('change', () => onChange(sel.value));
      wrap.appendChild(lbl);
      wrap.appendChild(sel);
      return wrap;
    };

    metaRow.appendChild(makePersonaSelect('Assignee', item.assigneePersonaId, v => { item.assigneePersonaId = v; }));
    metaRow.appendChild(makePersonaSelect('Reviewer', item.reviewerPersonaId, v => { item.reviewerPersonaId = v; }));
    card.appendChild(metaRow);

    const depWrap = document.createElement('div');
    depWrap.className = 'form-row full';
    const depLbl = document.createElement('label');
    depLbl.textContent = '先行依存ステップ / カード (dependsOnCardIds)';
    depWrap.appendChild(depLbl);
    const depBox = document.createElement('div');
    depBox.className = 'dep-checkbox-list';
    const selectedDepSet = new Set(Array.isArray(item.dependsOnCardIds) ? item.dependsOnCardIds : []);
    const peerSteps = items.filter(other => other.tempId !== item.tempId);
    const existingCards = Array.isArray(state.cards) ? state.cards : [];
    for (const peer of peerSteps) {
      const lbl = document.createElement('label');
      lbl.className = 'dep-checkbox-item';
      const cb = document.createElement('input');
      cb.type = 'checkbox';
      cb.checked = selectedDepSet.has(peer.tempId);
      cb.addEventListener('change', () => {
        const next = new Set(Array.isArray(item.dependsOnCardIds) ? item.dependsOnCardIds : []);
        if (cb.checked) next.add(peer.tempId);
        else next.delete(peer.tempId);
        item.dependsOnCardIds = Array.from(next);
      });
      lbl.appendChild(cb);
      lbl.appendChild(document.createTextNode(peer.tempId + ': ' + (peer.title || peer.tempId)));
      depBox.appendChild(lbl);
    }
    for (const ec of existingCards) {
      const ecId = cardIdOf(ec);
      if (!ecId) continue;
      const lbl = document.createElement('label');
      lbl.className = 'dep-checkbox-item';
      const cb = document.createElement('input');
      cb.type = 'checkbox';
      cb.checked = selectedDepSet.has(ecId);
      cb.addEventListener('change', () => {
        const next = new Set(Array.isArray(item.dependsOnCardIds) ? item.dependsOnCardIds : []);
        if (cb.checked) next.add(ecId);
        else next.delete(ecId);
        item.dependsOnCardIds = Array.from(next);
      });
      lbl.appendChild(cb);
      lbl.appendChild(document.createTextNode(ecId + ': ' + (ec.title || ecId)));
      depBox.appendChild(lbl);
    }
    if (peerSteps.length === 0 && existingCards.length === 0) {
      const none = document.createElement('span');
      none.className = 'muted-text';
      none.textContent = '(選択可能な先行ステップなし)';
      depBox.appendChild(none);
    }
    depWrap.appendChild(depBox);
    card.appendChild(depWrap);

    listEl.appendChild(card);
  });
}

async function commitDecomposePreview() {
  const errEl = document.getElementById('dec-error');
  const dlg = document.getElementById('decompose-preview-dialog');
  if (errEl) {
    errEl.textContent = '';
    errEl.classList.add('hidden');
  }
  if (!currentDecomposePreview) return;
  const selectedItems = currentDecomposePreview.subtasks
    .filter(st => st.included && st.title.trim().length > 0)
    .map(st => ({
      tempId: st.tempId,
      title: st.title.trim(),
      description: st.description,
      acceptanceCriteria: st.acceptanceCriteria,
      assigneePersonaId: st.assigneePersonaId || undefined,
      reviewerPersonaId: st.reviewerPersonaId || undefined,
      stackOnTempId: st.stackOnTempId || undefined,
      dependsOnCardIds: Array.isArray(st.dependsOnCardIds) && st.dependsOnCardIds.length > 0
        ? st.dependsOnCardIds
        : undefined
    }));

  if (selectedItems.length === 0) {
    if (errEl) {
      errEl.textContent = '採用するサブタスクを 1 件以上選択してください。';
      errEl.classList.remove('hidden');
    }
    return;
  }

  try {
    const res = await api('/api/board/batch_create', 'POST', {
      sourceCardId: currentDecomposePreview.sourceCardId || undefined,
      linkSourceAsParent: Boolean(document.getElementById('dec-link-parent')?.checked),
      autoStartFirst: Boolean(document.getElementById('dec-auto-start')?.checked),
      originChatContextId: currentChatStreamKey(),
      originPersonaId: selectedPersonaId,
      items: selectedItems
    });
    const createdCount = Array.isArray(res.cards) ? res.cards.length : selectedItems.length;
    showToast('サブタスクを ' + createdCount + ' 件カンバンへ反映しました', 'ok');
    currentDecomposePreview = null;
    if (dlg && dlg.open) dlg.close();
    selectRightTab('kanban');
    scheduleStateOnlyRefresh();
  } catch (err) {
    if (errEl) {
      errEl.textContent = err.message;
      errEl.classList.remove('hidden');
    }
  }
}

function openPlanSquashDialog(planDir, cardId) {
  const dlg = document.getElementById('plan-squash-dialog');
  const metaEl = document.getElementById('squash-target-meta');
  const msgEl = document.getElementById('squash-message-input');
  const errEl = document.getElementById('squash-error');
  if (!dlg) return;
  pendingSquashTarget = { planDir, cardId };
  if (metaEl) metaEl.textContent = '対象プラン: ' + (planDir || '-') + ' (Acceptance: ' + (cardId || '-') + ')';
  if (msgEl) msgEl.value = '';
  if (errEl) {
    errEl.textContent = '';
    errEl.classList.add('hidden');
  }
  if (typeof dlg.showModal === 'function' && !dlg.open) {
    dlg.showModal();
  }
}

async function submitPlanSquashDialog() {
  if (!pendingSquashTarget) return;
  const dlg = document.getElementById('plan-squash-dialog');
  const editorDlg = document.getElementById('card-editor-dialog');
  const msgEl = document.getElementById('squash-message-input');
  const errEl = document.getElementById('squash-error');
  if (errEl) {
    errEl.textContent = '';
    errEl.classList.add('hidden');
  }
  try {
    const message = (msgEl && msgEl.value ? msgEl.value : '').trim();
    const res = await planSquashApi({
      planDir: pendingSquashTarget.planDir,
      cardId: pendingSquashTarget.cardId,
      message: message || undefined
    });
    const squashedId = (res && (res.squashedCommitId || res.squashedChangeId)) || 'ok';
    showToast('プラン一括 Squash が完了しました: ' + squashedId, 'ok');
    pendingSquashTarget = null;
    if (dlg && dlg.open) dlg.close();
    if (editorDlg && editorDlg.open) editorDlg.close();
    scheduleStateOnlyRefresh();
  } catch (err) {
    if (errEl) {
      errEl.textContent = err.message;
      errEl.classList.remove('hidden');
    }
    showToast('プラン一括 Squash エラー: ' + err.message, 'error');
  }
}

function renderDeleteTargetList(cards) {
  const listEl = document.getElementById('delete-card-list');
  if (!listEl) return;
  listEl.replaceChildren();
  if (!Array.isArray(cards) || cards.length === 0) {
    listEl.classList.add('hidden');
    return;
  }
  for (const c of cards) {
    const li = document.createElement('li');
    const cid = cardIdOf(c);
    const st = String(c.rawState || c.state || '').toLowerCase();
    li.textContent = '[' + st + '] ' + (c.title || cid) + ' (' + cid + ')';
    listEl.appendChild(li);
  }
  listEl.classList.remove('hidden');
}

function openCardDeleteDialog(card) {
  const cid = cardIdOf(card);
  const dlg = document.getElementById('card-delete-dialog');
  const titleEl = document.getElementById('delete-dialog-title');
  const metaEl = document.getElementById('delete-card-meta');
  const abandonWrap = document.getElementById('delete-abandon-wrap');
  const abandonCb = document.getElementById('delete-abandon-checkbox');
  const forceWrap = document.getElementById('delete-force-wrap');
  const forceCb = document.getElementById('delete-force-checkbox');
  const confirmBtn = document.getElementById('btn-delete-confirm');
  const errEl = document.getElementById('delete-error');
  if (!dlg || !cid) return;
  const isDone = String(card.rawState || card.state || '').toLowerCase() === 'done';
  pendingDeleteTarget = { mode: 'single', cardId: cid, isDone };
  if (titleEl) titleEl.textContent = 'カード削除の確認';
  if (metaEl) metaEl.textContent = 'カード "' + (card.title || cid) + '" (' + cid + ') を削除しますか？';
  renderDeleteTargetList([]);
  if (abandonWrap) abandonWrap.classList.toggle('hidden', isDone);
  if (abandonCb) abandonCb.checked = !isDone;
  if (forceWrap) forceWrap.classList.remove('force-highlight');
  if (forceCb) forceCb.checked = false;
  if (confirmBtn) confirmBtn.textContent = 'カードを削除';
  if (errEl) {
    errEl.textContent = '';
    errEl.classList.add('hidden');
  }
  if (typeof dlg.showModal === 'function' && !dlg.open) {
    dlg.showModal();
  }
}

function openBatchDeleteDialog(cards, label) {
  const targets = (Array.isArray(cards) ? cards : []).filter(c => Boolean(cardIdOf(c)));
  if (targets.length === 0) {
    showToast('削除対象のカードがありません', 'warn');
    return;
  }
  const dlg = document.getElementById('card-delete-dialog');
  const titleEl = document.getElementById('delete-dialog-title');
  const metaEl = document.getElementById('delete-card-meta');
  const abandonWrap = document.getElementById('delete-abandon-wrap');
  const abandonCb = document.getElementById('delete-abandon-checkbox');
  const forceWrap = document.getElementById('delete-force-wrap');
  const forceCb = document.getElementById('delete-force-checkbox');
  const confirmBtn = document.getElementById('btn-delete-confirm');
  const errEl = document.getElementById('delete-error');
  if (!dlg) return;

  const allDone = targets.every(
    c => String(c.rawState || c.state || '').toLowerCase() === 'done'
  );
  const cardIds = targets.map(c => cardIdOf(c));
  pendingDeleteTarget = {
    mode: 'batch',
    cardIds,
    allDone,
    label: label || 'カード一括削除'
  };
  if (titleEl) titleEl.textContent = (label || 'カード一括削除') + 'の確認';
  if (metaEl) {
    metaEl.textContent = targets.length + ' 件のカードを一括削除しますか？' +
      (allDone ? '（Done カードの統合済みコミットは保持されます）' : '');
  }
  renderDeleteTargetList(targets);
  if (abandonWrap) abandonWrap.classList.toggle('hidden', allDone);
  if (abandonCb) abandonCb.checked = !allDone;
  if (forceWrap) forceWrap.classList.remove('force-highlight');
  if (forceCb) forceCb.checked = false;
  if (confirmBtn) confirmBtn.textContent = targets.length + ' 件を一括削除';
  if (errEl) {
    errEl.textContent = '';
    errEl.classList.add('hidden');
  }
  if (typeof dlg.showModal === 'function' && !dlg.open) {
    dlg.showModal();
  }
}

function openDoneClearDialog() {
  const doneCards = getVisibleFilteredCards().filter(
    c => canonicalLaneForCard(c, state.pendingPermissions) === 'done'
  );
  openBatchDeleteDialog(doneCards, 'Done カード一斉削除');
}

function openSelectedBulkDeleteDialog() {
  const selected = getVisibleFilteredCards().filter(
    c => selectedBulkCardIds.has(cardIdOf(c))
  );
  openBatchDeleteDialog(selected, '選択カードの一括削除');
}

async function confirmCardDeleteDialog() {
  if (!pendingDeleteTarget) return;
  const dlg = document.getElementById('card-delete-dialog');
  const editorDlg = document.getElementById('card-editor-dialog');
  const abandonCb = document.getElementById('delete-abandon-checkbox');
  const forceWrap = document.getElementById('delete-force-wrap');
  const forceCb = document.getElementById('delete-force-checkbox');
  const errEl = document.getElementById('delete-error');
  if (errEl) {
    errEl.textContent = '';
    errEl.classList.add('hidden');
  }
  const force = Boolean(forceCb && forceCb.checked);
  try {
    if (pendingDeleteTarget.mode === 'batch') {
      const abandonChange = pendingDeleteTarget.allDone
        ? false
        : Boolean(abandonCb && abandonCb.checked);
      const res = await batchDeleteCardsApi({
        cardIds: pendingDeleteTarget.cardIds,
        abandonChange,
        force
      });
      const deletedIds = Array.isArray(res && res.deletedCardIds) ? res.deletedCardIds : [];
      const failedCards = Array.isArray(res && res.failedCards) ? res.failedCards : [];
      for (const id of deletedIds) {
        removeCardFromState(id);
        selectedBulkCardIds.delete(id);
      }
      renderKanbanBoard();
      scheduleStateOnlyRefresh();
      if (failedCards.length > 0) {
        const failedIds = failedCards.map(f => f.cardId).filter(Boolean);
        pendingDeleteTarget.cardIds = failedIds;
        const remainingCards = getVisibleFilteredCards().filter(
          c => failedIds.includes(cardIdOf(c))
        );
        renderDeleteTargetList(remainingCards);
        const detailText = failedCards
          .map(f => (f.cardId || '?') + ': ' + (f.message || f.reason || '削除失敗'))
          .join(' / ');
        const hint = force ? '' : '（「強制削除 (force)」にチェックを入れて再試行できます）';
        if (errEl) {
          errEl.textContent =
            deletedIds.length + ' 件削除、' + failedCards.length + ' 件失敗: ' + detailText + ' ' + hint;
          errEl.classList.remove('hidden');
        }
        if (!force && forceWrap) {
          forceWrap.classList.add('force-highlight');
        }
        const confirmBtn = document.getElementById('btn-delete-confirm');
        if (confirmBtn) confirmBtn.textContent = '残り ' + failedIds.length + ' 件を削除';
        showToast(deletedIds.length + ' 件削除しましたが、' + failedCards.length + ' 件が失敗しました', 'warn');
        return;
      }
      showToast(deletedIds.length + ' 件のカードを削除しました', 'ok');
      pendingDeleteTarget = null;
      if (kanbanBulkMode && selectedBulkCardIds.size === 0) {
        kanbanBulkMode = false;
        updateBulkDeleteControls();
      }
      if (dlg && dlg.open) dlg.close();
      if (editorDlg && editorDlg.open) editorDlg.close();
      return;
    }

    const abandonChange = pendingDeleteTarget.isDone
      ? false
      : Boolean(abandonCb && abandonCb.checked);
    const cid = pendingDeleteTarget.cardId;
    await deleteCardApi(cid, abandonChange, force);
    removeCardFromState(cid);
    selectedBulkCardIds.delete(cid);
    showToast('カードを削除しました: ' + cid, 'ok');
    pendingDeleteTarget = null;
    if (dlg && dlg.open) dlg.close();
    if (editorDlg && editorDlg.open) editorDlg.close();
    renderKanbanBoard();
    scheduleStateOnlyRefresh();
  } catch (err) {
    const msg = String((err && err.message) || err || 'Unknown error');
    const isConstraintErr = !force && (
      msg.includes('REFERENCED_BY_DEPENDENT_CARDS') ||
      msg.includes('TASK_HAS_DESCENDANTS') ||
      msg.includes('CARD_ACTIVE') ||
      (err && err.status === 409)
    );
    if (errEl) {
      errEl.textContent = isConstraintErr
        ? (msg + ' — 「強制削除 (force)」にチェックを入れて再試行できます。')
        : msg;
      errEl.classList.remove('hidden');
    }
    if (isConstraintErr && forceWrap) {
      forceWrap.classList.add('force-highlight');
    }
    showToast('カード削除エラー: ' + msg, 'error');
  }
}
