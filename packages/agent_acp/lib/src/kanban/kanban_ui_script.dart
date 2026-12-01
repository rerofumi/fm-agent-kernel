/// Embedded Vanilla ES2022 JS for the self-contained 3-pane Bot & Kanban Workbench UI ([D-918]).
/// Strictly contains zero external network URLs and enforces safe DOM rendering / XSS escaping.
const String kanbanUiScript = r'''
    (() => {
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
        growthSummary: null
      };

      let selectedCardId = '';
      let selectedPersonaId = 'default';
      let selectedPersonaFile = 'SOUL.md';
      let inspectedPersona = null;
      let growthData = { commits: [], conflictPendingJobs: [], sharedSkillProposals: [] };
      let activeChatSubtab = 'chat';
      let activeExceptionFilter = 'all';
      let activePaneMode = 'all';
      let editingTaskId = '';

      const chatMessages = [];
      const activeStreamByKey = new Map();
      const teamRoomEvents = [];

      function escapeHtml(raw) {
        return String(raw == null ? '' : raw)
          .replace(/&/g, '&amp;')
          .replace(/</g, '&lt;')
          .replace(/>/g, '&gt;')
          .replace(/"/g, '&quot;')
          .replace(/'/g, '&#39;');
      }

      function showToast(message, kind = 'ok') {
        const el = document.getElementById('toast-bar');
        if (!el) return;
        el.textContent = String(message || '');
        el.className = 'toast-bar visible ' + kind;
        clearTimeout(showToast._timer);
        showToast._timer = setTimeout(() => {
          el.className = 'toast-bar';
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
          const msg = (parsed && (parsed.reason ? (parsed.reason + ': ' + (parsed.error || '')) : parsed.error)) || ('Status ' + res.status);
          throw new Error(msg);
        }
        return parsed;
      }

      function cardIdOf(card) {
        return (card && (card.cardId || card.taskId)) || '';
      }

      function canonicalLaneForCard(card, pendingPerms) {
        const cid = cardIdOf(card);
        const rawState = String((card && card.state) || 'backlog').toLowerCase();
        if (rawState === 'needs_input') return 'needs_input';
        if (rawState === 'done') return 'done';
        if (rawState === 'review' || rawState === 'conflict' || (card && card.hasConflicts)) {
          return 'review';
        }
        const hasPerm = (pendingPerms || []).some(p => p.taskId === cid);
        if (hasPerm) return 'review';
        if (rawState === 'in_progress' || rawState === 'running' || (card && card.queued)) {
          return 'in_progress';
        }
        if (rawState === 'ready') return 'ready';
        if (rawState === 'paused' || rawState === 'stopped' || rawState === 'blocked' || rawState === 'failed') {
          return 'backlog';
        }
        if (rawState === 'todo') return 'ready';
        return 'backlog';
      }

      function matchesExceptionFilter(card) {
        if (activeExceptionFilter === 'all') return true;
        const st = String(card.state || '').toLowerCase();
        if (activeExceptionFilter === 'conflict') {
          return st === 'conflict' || Boolean(card.hasConflicts);
        }
        return st === activeExceptionFilter;
      }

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
            }).then(refresh).catch(err => showToast(err.message, 'error'));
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
                .then(() => { showToast('Card transitioned to ' + target); return refresh(); })
                .catch(err => showToast(err.message, 'error'));
            } else {
              api('/api/cards/run', 'POST', {
                taskId: cid,
                prompt: card.description || card.title,
                model: card.assignedModel || undefined,
                reasoningEffort: card.assignedReasoningEffort || undefined
              }).then(refresh).catch(err => showToast(err.message, 'error'));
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
            }).then(refresh).catch(err => showToast(err.message, 'error'));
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
            }).then(() => { showToast('Approved: ' + cid); return refresh(); })
              .catch(err => showToast(err.message, 'error'));
          });
          actionsEl.appendChild(approveBtn);

          const sqBtn = document.createElement('button');
          sqBtn.className = 'subtle small';
          sqBtn.textContent = 'Squash';
          sqBtn.addEventListener('click', () => {
            api('/api/squash', 'POST', { taskId: cid })
              .then(refresh).catch(err => showToast(err.message, 'error'));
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
              .then(refresh).catch(err => showToast(err.message, 'error'));
          });
          actionsEl.appendChild(pauseBtn);

          const killBtn = document.createElement('button');
          killBtn.className = 'danger small';
          killBtn.textContent = 'Kill (SIGKILL)';
          killBtn.addEventListener('click', () => {
            api('/api/signal', 'POST', { signal: 'SIGKILL', taskId: cid })
              .then(refresh).catch(err => showToast(err.message, 'error'));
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

      function renderPane3PersonaAndGrowth() {
        const pillsEl = document.getElementById('persona-pills');
        pillsEl.textContent = '';
        const personas = state.personas || [];
        if (!state.botMode) {
          const note = document.createElement('div');
          note.className = 'card-sub';
          note.textContent = 'Start with --bot-home <repo> to inspect personas, skills, and growth timeline.';
          pillsEl.appendChild(note);
        } else {
          for (const p of personas) {
            const btn = document.createElement('button');
            btn.type = 'button';
            btn.className = 'pill-btn small' + (p.personaId === selectedPersonaId ? ' active' : '');
            btn.textContent = '@' + p.personaId + ' (' + (p.personalSkillCount ?? 0) + ')';
            btn.addEventListener('click', () => {
              selectedPersonaId = p.personaId;
              inspectSelectedPersona();
            });
            pillsEl.appendChild(btn);
          }
        }

        const modelEl = document.getElementById('persona-model-meta');
        const manifestEl = document.getElementById('persona-manifest-meta');
        const fileContentEl = document.getElementById('persona-file-content');
        const fileMetaEl = document.getElementById('persona-file-meta');
        const skillsEl = document.getElementById('persona-skills-list');

        if (inspectedPersona) {
          modelEl.textContent = 'Effective Model: ' + (inspectedPersona.effectiveModel || '-') +
            (inspectedPersona.modelResolutionReason ? (' (' + inspectedPersona.modelResolutionReason + ')') : '');
          const manifest = inspectedPersona.manifest || {};
          manifestEl.textContent = 'Writable: ' + JSON.stringify(manifest.writableSubpaths || []) +
            ' | Disallowed: ' + JSON.stringify(manifest.disallowedTools || []);

          const files = inspectedPersona.files || {};
          const fileInfo = files[selectedPersonaFile] || null;
          if (fileInfo && fileInfo.exists) {
            fileMetaEl.textContent = selectedPersonaFile + ' | chars: ' + (fileInfo.charCount ?? 0) +
              (fileInfo.sha256 ? (' | sha256: ' + String(fileInfo.sha256).slice(0, 12)) : '');
            fileContentEl.textContent = fileInfo.content || '';
          } else {
            fileMetaEl.textContent = selectedPersonaFile + ' (not created yet)';
            fileContentEl.textContent = '';
          }

          skillsEl.textContent = '';
          const personalSkills = Array.isArray(inspectedPersona.personalSkills) ? inspectedPersona.personalSkills : [];
          const sharedSkills = Array.isArray(inspectedPersona.sharedSkills) ? inspectedPersona.sharedSkills : [];
          const proposals = Array.isArray(inspectedPersona.proposals) ? inspectedPersona.proposals : [];

          if (personalSkills.length === 0 && sharedSkills.length === 0) {
            const empty = document.createElement('div');
            empty.className = 'card-sub';
            empty.textContent = 'No skills registered yet.';
            skillsEl.appendChild(empty);
          }

          for (const sk of personalSkills) {
            skillsEl.appendChild(buildSkillItem(sk, false, inspectedPersona.personaId));
          }
          for (const sk of sharedSkills) {
            skillsEl.appendChild(buildSkillItem(sk, true, 'shared'));
          }
          for (const prop of proposals) {
            if ((prop.status || 'proposed') === 'proposed') {
              const item = document.createElement('div');
              item.className = 'skill-item';
              const title = document.createElement('div');
              title.className = 'card-title';
              title.textContent = 'Proposal: ' + (prop.skillName || '');
              item.appendChild(title);
              const btn = document.createElement('button');
              btn.className = 'ok small';
              btn.textContent = 'Promote to Shared';
              btn.addEventListener('click', () => {
                promoteSkill(prop.personaId || inspectedPersona.personaId, prop.skillName);
              });
              item.appendChild(btn);
              skillsEl.appendChild(item);
            }
          }
        } else {
          modelEl.textContent = 'Effective Model: -';
          manifestEl.textContent = '';
          fileMetaEl.textContent = selectedPersonaFile;
          fileContentEl.textContent = '';
          skillsEl.textContent = '';
        }

        renderGrowthTimeline();
      }

      function buildSkillItem(sk, isShared, ownerPersonaId) {
        const item = document.createElement('div');
        item.className = 'skill-item';

        const head = document.createElement('div');
        head.className = 'badge-row';
        const nameEl = document.createElement('strong');
        nameEl.textContent = sk.name || '(unnamed)';
        head.appendChild(nameEl);

        const mat = isShared ? 'shared' : String(sk.maturity || 'tentative');
        const matBadge = document.createElement('span');
        matBadge.className = 'badge ' + mat;
        matBadge.textContent = mat;
        head.appendChild(matBadge);

        const stats = sk.stats || {};
        const statsEl = document.createElement('span');
        statsEl.className = 'card-sub';
        statsEl.textContent =
          'act:' + (stats.activatedCount ?? stats.activated_count ?? 0) +
          ' ok:' + (stats.successCount ?? stats.success_count ?? 0) +
          ' rw:' + (stats.reworkCount ?? stats.rework_count ?? 0);
        head.appendChild(statsEl);
        item.appendChild(head);

        if (sk.description) {
          const desc = document.createElement('div');
          desc.className = 'card-sub';
          desc.textContent = sk.description;
          item.appendChild(desc);
        }

        if (sk.bodyMarkdown) {
          const det = document.createElement('details');
          const sum = document.createElement('summary');
          sum.textContent = 'Inspect SKILL.md';
          const pre = document.createElement('div');
          pre.className = 'code-viewer';
          pre.textContent = sk.bodyMarkdown;
          det.appendChild(sum);
          det.appendChild(pre);
          item.appendChild(det);
        }

        if (!isShared && (mat === 'verified' || mat === 'core')) {
          const btnRow = document.createElement('div');
          btnRow.className = 'card-actions';
          const btn = document.createElement('button');
          btn.className = 'ok small';
          btn.textContent = 'Promote to Shared';
          btn.addEventListener('click', () => promoteSkill(ownerPersonaId, sk.name));
          btnRow.appendChild(btn);
          item.appendChild(btnRow);
        }

        return item;
      }

      function renderGrowthTimeline() {
        const listEl = document.getElementById('growth-timeline-list');
        listEl.textContent = '';

        const conflicts = Array.isArray(growthData.conflictPendingJobs) ? growthData.conflictPendingJobs : [];
        for (const job of conflicts) {
          const box = document.createElement('div');
          box.className = 'perm-box';
          const title = document.createElement('div');
          title.className = 'perm-title';
          title.textContent = 'Conflict Pending Job: ' + (job.jobId || '');
          box.appendChild(title);
          const btn = document.createElement('button');
          btn.className = 'danger small';
          btn.textContent = 'Discard Conflicted Patch';
          btn.addEventListener('click', () => revertGrowthItem({ jobId: job.jobId }));
          box.appendChild(btn);
          listEl.appendChild(box);
        }

        const commits = Array.isArray(growthData.commits) ? growthData.commits : [];
        if (commits.length === 0 && conflicts.length === 0) {
          const empty = document.createElement('div');
          empty.className = 'card-sub';
          empty.textContent = 'No growth or genesis commits yet.';
          listEl.appendChild(empty);
          return;
        }

        for (const c of commits) {
          const item = document.createElement('div');
          item.className = 'growth-item';

          const head = document.createElement('div');
          head.className = 'badge-row';
          const cidBadge = document.createElement('span');
          cidBadge.className = 'badge';
          cidBadge.textContent = String(c.changeId || '').slice(0, 12);
          head.appendChild(cidBadge);

          if (c.personaId) {
            const pb = document.createElement('span');
            pb.className = 'badge persona';
            pb.textContent = '@' + c.personaId;
            head.appendChild(pb);
          }
          item.appendChild(head);

          const desc = document.createElement('div');
          desc.className = 'card-title';
          desc.textContent = c.description || '';
          item.appendChild(desc);

          if (Array.isArray(c.changedFiles) && c.changedFiles.length > 0) {
            const files = document.createElement('div');
            files.className = 'card-sub';
            files.textContent = 'Files: ' + c.changedFiles.join(', ');
            item.appendChild(files);
          }

          if (String(c.description || '').includes('[growth:')) {
            const act = document.createElement('div');
            act.className = 'card-actions';
            const btn = document.createElement('button');
            btn.className = 'danger small';
            btn.textContent = 'Revert Growth';
            btn.addEventListener('click', () => revertGrowthItem({ changeId: c.changeId }));
            act.appendChild(btn);
            item.appendChild(act);
          }

          listEl.appendChild(item);
        }
      }

      async function promoteSkill(personaId, skillName) {
        try {
          await api('/api/skills/promote', 'POST', { personaId, skillName });
          showToast('Promoted ' + skillName + ' to shared skills.');
          await Promise.all([inspectSelectedPersona(), refreshGrowthTimeline(), refresh()]);
        } catch (err) {
          showToast(err.message, 'error');
        }
      }

      async function revertGrowthItem(payload) {
        try {
          await api('/api/growth/revert', 'POST', payload);
          showToast('Growth reverted cleanly.');
          await Promise.all([refreshGrowthTimeline(), inspectSelectedPersona(), refresh()]);
        } catch (err) {
          showToast(err.message, 'error');
        }
      }

      async function inspectSelectedPersona() {
        if (!state.botMode) {
          inspectedPersona = null;
          renderPane3PersonaAndGrowth();
          return;
        }
        try {
          inspectedPersona = await api(
            '/api/personas/inspect?personaId=' + encodeURIComponent(selectedPersonaId),
            'GET'
          );
          renderPane3PersonaAndGrowth();
        } catch (err) {
          showToast(err.message, 'error');
        }
      }

      async function refreshGrowthTimeline() {
        if (!state.botMode) {
          growthData = { commits: [], conflictPendingJobs: [], sharedSkillProposals: [] };
          renderGrowthTimeline();
          return;
        }
        try {
          growthData = await api('/api/growth/timeline', 'GET');
          renderGrowthTimeline();
        } catch (_) {}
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

      function renderAll() {
        renderHeader();
        renderPermissions();
        renderPane1Chat();
        renderPane2Board();
        renderPane3PersonaAndGrowth();
        applyPaneVisibility();
      }

      async function refresh() {
        try {
          state = await api('/api/state', 'GET');
          renderAll();
          if (state.botMode) {
            await Promise.all([inspectSelectedPersona(), refreshGrowthTimeline()]);
          }
        } catch (err) {
          console.error(err);
        }
      }

      function handleWsMessage(msg) {
        if (!msg || typeof msg !== 'object') return;
        if (msg.type === 'snapshot') {
          state = msg;
          renderAll();
          if (state.botMode) {
            inspectSelectedPersona();
            refreshGrowthTimeline();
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
          refresh();
          return;
        }

        if (msg.type === 'growth_event') {
          teamRoomEvents.push({
            personaId: msg.personaId || 'growth',
            contextId: msg.contextId || 'growth',
            kind: msg.kind || 'growth_event',
            summary: Array.isArray(msg.skills) ? msg.skills.join(', ') : (msg.jjChangeId || '')
          });
          refresh();
          return;
        }

        refresh();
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
          await refresh();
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
          await refresh();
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
          await refresh();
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
          await inspectSelectedPersona();
        } catch (err) {
          showToast(err.message, 'error');
        }
      });

      document.getElementById('session-model').addEventListener('change', (e) => {
        api('/api/model', 'POST', { model: e.target.value })
          .then(refresh).catch(err => showToast(err.message, 'error'));
      });

      document.getElementById('session-reasoning-effort').addEventListener('change', (e) => {
        api('/api/reasoning_effort', 'POST', { reasoningEffort: e.target.value })
          .then(refresh).catch(err => showToast(err.message, 'error'));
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
          await refresh();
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
          await refresh();
        } catch (err) {
          showToast(err.message, 'error');
        }
      });

      document.getElementById('btn-global-stop').addEventListener('click', () => {
        api('/api/signal', 'POST', { signal: 'SIGSTOP', pid: 1 })
          .then(refresh).catch(err => showToast(err.message, 'error'));
      });
      document.getElementById('btn-global-cont').addEventListener('click', () => {
        api('/api/signal', 'POST', { signal: 'SIGCONT', pid: 1 })
          .then(refresh).catch(err => showToast(err.message, 'error'));
      });
      document.getElementById('btn-shutdown').addEventListener('click', () => {
        api('/api/shutdown', 'POST', {}).catch(() => {});
      });

      window.__fmWorkbenchHelpers = { escapeHtml };

      refresh();
      connectWs();
    })();
''';
