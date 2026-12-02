function isCompleteCardPayload(card) {
  return Boolean(
    card &&
    typeof card === 'object' &&
    cardIdOf(card) &&
    typeof card.state === 'string' &&
    typeof card.title === 'string'
  );
}

function upsertCardInState(card) {
  const cid = cardIdOf(card);
  if (!cid) return false;
  if (!Array.isArray(state.cards)) {
    state.cards = [];
  }
  const idx = state.cards.findIndex(c => cardIdOf(c) === cid);
  if (idx >= 0) {
    state.cards[idx] = { ...state.cards[idx], ...card };
  } else {
    state.cards.push(card);
  }
  return true;
}

function renderPane2Board() {
  const lanes = {
    backlog: [],
    ready: [],
    in_progress: [],
    needs_input: [],
    review: [],
    done: []
  };
  const cards = (state.cards || []).filter(matchesExceptionFilter);
  for (const card of cards) {
    const laneKey = canonicalLaneForCard(card, state.pendingPermissions || []);
    lanes[laneKey].push(card);
  }

  for (const key of Object.keys(lanes)) {
    const el = document.getElementById('lane-' + key);
    const countEl = document.getElementById('count-' + key);
    if (!el || !countEl) continue;
    countEl.textContent = String(lanes[key].length);
    el.textContent = '';
    for (const card of lanes[key]) {
      el.appendChild(buildCardElement(card));
    }
  }

  const parentSel = document.getElementById('nc-parent');
  const prevParent = parentSel.value;
  parentSel.textContent = '';
  const rootOpt = document.createElement('option');
  rootOpt.value = '';
  rootOpt.textContent = '(None — Root Card)';
  parentSel.appendChild(rootOpt);
  for (const c of (state.cards || [])) {
    const cid = cardIdOf(c);
    const opt = document.createElement('option');
    opt.value = cid;
    opt.textContent = cid + ': ' + (c.title || '');
    parentSel.appendChild(opt);
  }
  parentSel.value = prevParent;

  populatePersonaSelect(document.getElementById('nc-assignee'), '(Unassigned / Default)');
  populatePersonaSelect(document.getElementById('nc-reviewer'), '(None — Human Review)');

  renderCardDetailPanel();
}

function populatePersonaSelect(selectEl, emptyLabel) {
  if (!selectEl) return;
  const prev = selectEl.value;
  selectEl.textContent = '';
  const noneOpt = document.createElement('option');
  noneOpt.value = '';
  noneOpt.textContent = emptyLabel;
  selectEl.appendChild(noneOpt);
  for (const p of (state.personas || [])) {
    const opt = document.createElement('option');
    opt.value = p.personaId;
    opt.textContent = '@' + p.personaId + (p.displayName ? (' — ' + p.displayName) : '');
    selectEl.appendChild(opt);
  }
  selectEl.value = prev;
}

function buildCardElement(card) {
  const cid = cardIdOf(card);
  const div = document.createElement('div');
  div.className = 'card' +
    (cid === selectedCardId ? ' selected' : '') +
    (card.state === 'needs_input' ? ' needs-input-card' : '');
  div.dataset.cardId = cid;
  div.addEventListener('click', () => {
    selectedCardId = cid;
    renderPane2Board();
  });

  const title = document.createElement('div');
  title.className = 'card-title';
  title.textContent = card.title || cid;
  div.appendChild(title);

  const sub = document.createElement('div');
  sub.className = 'card-sub';
  sub.textContent = cid + (card.workingChangeId ? (' | ' + card.workingChangeId.slice(0, 8)) : '');
  div.appendChild(sub);

  const badges = document.createElement('div');
  badges.className = 'badge-row';

  const stateB = document.createElement('span');
  stateB.className = 'badge ' + (
    card.state === 'needs_input' ? 'needs-input' :
    card.state === 'conflict' || card.state === 'failed' ? 'conflict' :
    card.state === 'paused' || card.state === 'blocked' ? 'paused' :
    card.state === 'done' ? 'ok' : ''
  );
  stateB.textContent = card.state || 'backlog';
  badges.appendChild(stateB);

  if (card.assigneePersonaId) {
    const ab = document.createElement('span');
    ab.className = 'badge persona';
    ab.textContent = '@' + card.assigneePersonaId;
    badges.appendChild(ab);
  }
  if (card.parentTaskId) {
    const pb = document.createElement('span');
    pb.className = 'badge';
    pb.textContent = 'stack:' + card.parentTaskId;
    badges.appendChild(pb);
  }
  if (card.queued) {
    const qb = document.createElement('span');
    qb.className = 'badge queued';
    qb.textContent = 'Queued #' + card.queuePosition;
    badges.appendChild(qb);
  }
  if (card.hasConflicts) {
    const cb = document.createElement('span');
    cb.className = 'badge conflict';
    cb.textContent = 'Conflicts: ' + ((card.conflictedFiles || []).length);
    badges.appendChild(cb);
  }
  if (card.reworkCount && card.reworkCount > 0) {
    const rb = document.createElement('span');
    rb.className = 'badge warn';
    rb.textContent = 'rework ' + card.reworkCount + '/' + (card.maxReworks ?? 3);
    badges.appendChild(rb);
  }
  if (card.assignedReasoningEffort) {
    const eb = document.createElement('span');
    eb.className = 'badge';
    eb.textContent = 'effort: ' + card.assignedReasoningEffort;
    badges.appendChild(eb);
  }
  div.appendChild(badges);

  return div;
}

function renderCardDetailPanel() {
  const panel = document.getElementById('card-detail-panel');
  const needsBox = document.getElementById('needs-input-box');
  const diffViewer = document.getElementById('card-diff-viewer');
  const cards = state.cards || [];
  let card = cards.find(c => cardIdOf(c) === selectedCardId) || null;
  if (!card && cards.length > 0) {
    card = cards[0];
    selectedCardId = cardIdOf(card);
  }

  const headerEl = document.getElementById('detail-card-title');
  const metaEl = document.getElementById('detail-governance-meta');
  const budgetEl = document.getElementById('detail-budget-meters');
  const actionsEl = document.getElementById('detail-card-actions');
  const reworkWrap = document.getElementById('detail-rework-wrap');

  if (!card) {
    headerEl.textContent = 'Select a card to inspect governance, budget, and actions.';
    metaEl.textContent = '';
    budgetEl.textContent = '';
    actionsEl.textContent = '';
    reworkWrap.style.display = 'none';
    needsBox.classList.remove('visible');
    diffViewer.textContent = '';
    return;
  }

  const cid = cardIdOf(card);
  headerEl.textContent = (card.title || cid) + ' (' + cid + ')';

  metaEl.textContent = '';
  const implList = Array.isArray(card.implementedByPersonaIds) ? card.implementedByPersonaIds : [];
  const metaRows = [
    ['State', card.state || '-'],
    ['Assignee', card.assigneePersonaId ? ('@' + card.assigneePersonaId) : '-'],
    ['Reviewer', card.reviewerPersonaId ? ('@' + card.reviewerPersonaId) : 'Human'],
    ['Implemented By', implList.length > 0 ? implList.map(x => '@' + x).join(', ') : '(none)'],
    ['Reworks', String(card.reworkCount ?? 0) + ' / ' + String(card.maxReworks ?? 3)],
    ['Replans', String(card.replanCount ?? 0) + ' / ' + String(card.maxReplans ?? 2)]
  ];
  for (const [label, val] of metaRows) {
    const row = document.createElement('div');
    const b = document.createElement('strong');
    b.textContent = label + ': ';
    const s = document.createElement('span');
    s.textContent = val;
    row.appendChild(b);
    row.appendChild(s);
    metaEl.appendChild(row);
  }
  if (card.description) {
    const desc = document.createElement('div');
    desc.className = 'card-sub';
    desc.style.gridColumn = '1 / -1';
    desc.textContent = 'Description: ' + card.description;
    metaEl.appendChild(desc);
  }
  if (card.acceptanceCriteria) {
    const ac = document.createElement('div');
    ac.className = 'card-sub';
    ac.style.gridColumn = '1 / -1';
    ac.textContent = 'Acceptance: ' + card.acceptanceCriteria;
    metaEl.appendChild(ac);
  }

  budgetEl.textContent = '';
  const b = card.budget || {};
  renderBudgetBar(budgetEl, 'Total Tokens', b.consumedTotalTokens ?? 0, b.maxTotalTokens);
  renderBudgetBar(budgetEl, 'Uncached Prompt Tokens', b.consumedUncachedPromptTokens ?? 0, b.maxUncachedPromptTokens);
  renderBudgetBar(budgetEl, 'Cost (micro-USD)', b.consumedCostMicroUsd ?? 0, b.maxCostMicroUsd);

  if (card.state === 'needs_input') {
    needsBox.classList.add('visible');
    const pi = card.pendingInput || {};
    document.getElementById('needs-input-reason').textContent =
      pi.escalationReason || card.escalationReason || 'NEEDS_INPUT';
    document.getElementById('needs-input-question').textContent =
      pi.question || 'Input required to resume this card.';
    document.getElementById('needs-input-summary').textContent =
      pi.contextSummary || '';

    const optsWrap = document.getElementById('needs-input-options');
    optsWrap.textContent = '';
    const options = Array.isArray(pi.options) ? pi.options : [];
    for (const opt of options) {
      const btn = document.createElement('button');
      btn.type = 'button';
      btn.className = 'subtle small';
      btn.textContent = String(opt);
      btn.addEventListener('click', () => {
        document.getElementById('needs-input-answer').value = String(opt);
      });
      optsWrap.appendChild(btn);
    }
  } else {
    needsBox.classList.remove('visible');
  }

  actionsEl.textContent = '';
  if (card.state === 'backlog' || card.state === 'paused') {
    const startBtn = document.createElement('button');
    startBtn.className = 'primary small';
    startBtn.textContent = card.state === 'paused' ? 'Resume Card' : 'Start Card';
    startBtn.addEventListener('click', () => {
      if (state.botMode) {
        const target = card.state === 'paused' ? 'in_progress' : 'ready';
        api('/api/board/transition', 'POST', { cardId: cid, toState: target })
          .then(() => { showToast('Card transitioned to ' + target); return refreshStateOnly(); })
          .catch(err => showToast(err.message, 'error'));
      } else {
        api('/api/cards/run', 'POST', {
          taskId: cid,
          prompt: card.description || card.title,
          model: card.assignedModel || undefined,
          reasoningEffort: card.assignedReasoningEffort || undefined
        }).then(refreshStateOnly).catch(err => showToast(err.message, 'error'));
      }
    });
    actionsEl.appendChild(startBtn);
  }

  if ((card.state === 'todo' || card.state === 'ready') && !card.queued && !state.botMode) {
    const runBtn = document.createElement('button');
    runBtn.className = 'primary small';
    runBtn.textContent = 'Run';
    runBtn.addEventListener('click', () => {
      api('/api/cards/run', 'POST', {
        taskId: cid,
        prompt: card.description || card.title,
        executionMode: card.executionMode || 'single',
        model: card.assignedModel || undefined,
        reasoningEffort: card.assignedReasoningEffort || undefined
      }).then(refreshStateOnly).catch(err => showToast(err.message, 'error'));
    });
    actionsEl.appendChild(runBtn);
  }

  if (card.state === 'review') {
    const approveBtn = document.createElement('button');
    approveBtn.id = 'btn-approve-done';
    approveBtn.className = 'ok small';
    approveBtn.textContent = 'Approve -> Done';
    approveBtn.addEventListener('click', () => {
      api('/api/board/transition', 'POST', {
        cardId: cid,
        toState: 'done',
        actorType: 'human'
      }).then(() => { showToast('Approved: ' + cid); return refreshStateOnly(); })
        .catch(err => showToast(err.message, 'error'));
    });
    actionsEl.appendChild(approveBtn);

    const sqBtn = document.createElement('button');
    sqBtn.className = 'subtle small';
    sqBtn.textContent = 'Squash';
    sqBtn.addEventListener('click', () => {
      api('/api/squash', 'POST', { taskId: cid })
        .then(refreshStateOnly).catch(err => showToast(err.message, 'error'));
    });
    actionsEl.appendChild(sqBtn);
    reworkWrap.style.display = 'flex';
  } else {
    reworkWrap.style.display = 'none';
  }

  if (card.state === 'running' || card.state === 'in_progress' || card.queued) {
    const pauseBtn = document.createElement('button');
    pauseBtn.className = 'warn small';
    pauseBtn.textContent = 'Pause (SIGSTOP)';
    pauseBtn.addEventListener('click', () => {
      api('/api/signal', 'POST', { signal: 'SIGSTOP', taskId: cid })
        .then(refreshStateOnly).catch(err => showToast(err.message, 'error'));
    });
    actionsEl.appendChild(pauseBtn);

    const killBtn = document.createElement('button');
    killBtn.className = 'danger small';
    killBtn.textContent = 'Kill (SIGKILL)';
    killBtn.addEventListener('click', () => {
      api('/api/signal', 'POST', { signal: 'SIGKILL', taskId: cid })
        .then(refreshStateOnly).catch(err => showToast(err.message, 'error'));
    });
    actionsEl.appendChild(killBtn);
  }

  const diffBtn = document.createElement('button');
  diffBtn.className = 'subtle small';
  diffBtn.textContent = 'View jj diff';
  diffBtn.addEventListener('click', () => loadCardDiff(cid));
  actionsEl.appendChild(diffBtn);

  const editBtn = document.createElement('button');
  editBtn.className = 'subtle small';
  editBtn.textContent = 'Edit File & Auto-Rebase';
  editBtn.addEventListener('click', () => {
    editingTaskId = cid;
    document.getElementById('edit-task-id').textContent = cid;
    document.getElementById('edit-dialog').showModal();
  });
  actionsEl.appendChild(editBtn);

  if (panel) {
    panel.dataset.selectedCardId = cid;
  }
}

function renderBudgetBar(container, label, consumed, maxVal) {
  const wrap = document.createElement('div');
  wrap.className = 'budget-meter';
  const row = document.createElement('div');
  row.textContent = label + ': ' + consumed + (maxVal != null ? (' / ' + maxVal) : ' (unbounded)');
  wrap.appendChild(row);
  if (maxVal != null && maxVal > 0) {
    const pct = Math.min(100, Math.round((consumed / maxVal) * 100));
    const track = document.createElement('div');
    track.className = 'meter-track';
    const fill = document.createElement('div');
    fill.className = 'meter-fill' + (pct >= 95 ? ' danger' : pct >= 75 ? ' warn' : '');
    fill.style.width = pct + '%';
    track.appendChild(fill);
    wrap.appendChild(track);
  }
  container.appendChild(wrap);
}

async function loadCardDiff(cid) {
  try {
    const res = await api('/api/diff', 'POST', { taskId: cid });
    const viewer = document.getElementById('card-diff-viewer');
    const conflicts = Array.isArray(res.conflictedFiles) ? res.conflictedFiles : [];
    const prefix = conflicts.length > 0 ? ('CONFLICTS: ' + conflicts.join(', ') + '\n\n') : '';
    viewer.textContent = prefix + (res.diff || '(no diff)');
  } catch (err) {
    showToast(err.message, 'error');
  }
}
