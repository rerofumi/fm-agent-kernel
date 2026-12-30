// Right Pane Tab 3 (Skills & Learning History) & Tab 4 (Logs & Processes) ([D-1423], [D-3302]..[D-3304]).

async function refreshGrowthStatus({ force = false } = {}) {
  if (!state.botMode) return;
  if (!force && !growthStatusStale) return;
  try {
    const res = await api('/api/growth/status?limit=30', 'GET');
    growthStatusData = {
      personas: Array.isArray(res.personas) ? res.personas : [],
      recentJobs: Array.isArray(res.recentJobs) ? res.recentJobs : []
    };
    growthStatusStale = false;

    for (const p of growthStatusData.personas) {
      const act = getPersonaActivity(p.personaId);
      act.reflecting = Boolean(p.isReflecting);
    }
    renderLeftBotList();
    renderGrowthTab();
  } catch (err) {
    console.error('Failed to refresh growth status:', err);
  }
}

async function refreshGrowthTimeline({ force = false } = {}) {
  if (!state.botMode) return;
  if (!force && !growthTimelineStale) return;
  try {
    const res = await api('/api/growth/timeline', 'GET');
    growthData = {
      commits: Array.isArray(res.commits) ? res.commits : [],
      conflictPendingJobs: Array.isArray(res.conflictPendingJobs) ? res.conflictPendingJobs : [],
      sharedSkillProposals: Array.isArray(res.sharedSkillProposals) ? res.sharedSkillProposals : []
    };
    growthTimelineStale = false;
    renderGrowthTab();
  } catch (err) {
    console.error('Failed to refresh growth timeline:', err);
  }
}

async function triggerReflectNow() {
  if (!state.botMode) return;
  const sel = document.getElementById('growth-reflect-persona');
  const personaId = (sel && sel.value) || selectedPersonaId || 'default';
  try {
    await api('/api/growth/reflect', 'POST', { personaId, wait: false });
    showToast('学習ジョブを起動しました: @' + personaId, 'ok');
    growthStatusStale = true;
    await refreshGrowthStatus({ force: true });
  } catch (err) {
    showToast('学習実行エラー: ' + err.message, 'error');
  }
}

async function promoteSkill(personaId, skillName) {
  try {
    await api('/api/skills/promote', 'POST', { personaId, skillName });
    showToast('共有スキルへ昇格しました: ' + skillName, 'ok');
    personaInspectorStale = true;
    growthTimelineStale = true;
    await Promise.all([
      inspectSelectedPersona({ force: true }),
      refreshGrowthTimeline({ force: true })
    ]);
  } catch (err) {
    showToast('スキル昇格エラー: ' + err.message, 'error');
  }
}

async function revertGrowthItem({ changeId, jobId }) {
  try {
    await api('/api/growth/revert', 'POST', {
      changeId: changeId || undefined,
      jobId: jobId || undefined
    });
    showToast('変更を取り消しました', 'ok');
    personaInspectorStale = true;
    growthTimelineStale = true;
    growthStatusStale = true;
    await Promise.all([
      inspectSelectedPersona({ force: true }),
      refreshGrowthTimeline({ force: true }),
      refreshGrowthStatus({ force: true })
    ]);
  } catch (err) {
    showToast('取り消しエラー: ' + err.message, 'error');
  }
}

function renderGrowthTab() {
  const notice = document.getElementById('growth-mode-a-notice');
  const wrap = document.getElementById('growth-content-wrap');
  if (notice) notice.classList.toggle('hidden', state.botMode);
  if (wrap) wrap.classList.toggle('hidden', !state.botMode);
  if (!state.botMode) return;

  // Reflect target persona select
  const sel = document.getElementById('growth-reflect-persona');
  if (sel) {
    const prev = sel.value;
    sel.replaceChildren();
    for (const p of getEffectivePersonasList()) {
      if (p.personaId === 'mode_a') continue;
      const opt = document.createElement('option');
      opt.value = p.personaId;
      opt.textContent = '@' + p.personaId;
      sel.appendChild(opt);
    }
    if (prev && Array.from(sel.options).some(o => o.value === prev)) {
      sel.value = prev;
    } else if (selectedPersonaId) {
      sel.value = selectedPersonaId;
    }
  }

  // Section A1: Buffers & Timers Table
  const tableWrap = document.getElementById('growth-buffers-table');
  if (tableWrap) {
    tableWrap.replaceChildren();
    const pList = growthStatusData.personas || [];
    if (pList.length === 0) {
      const empty = document.createElement('div');
      empty.className = 'muted-text';
      empty.textContent = '学習ジョブの状態データがありません。「状態更新」を押して取得してください。';
      tableWrap.appendChild(empty);
    } else {
      const table = document.createElement('table');
      table.className = 'growth-table';
      const thead = document.createElement('thead');
      const hr = document.createElement('tr');
      const cols = ['Persona', '状態', '未蒸留ターン', '摩擦', '残り時間', '直近結果'];
      cols.forEach((col, idx) => {
        const th = document.createElement('th');
        if (idx === 2 || idx === 3 || idx === 4) {
          th.className = 'col-num';
        }
        th.textContent = col;
        hr.appendChild(th);
      });
      thead.appendChild(hr);
      table.appendChild(thead);

      const tbody = document.createElement('tbody');
      for (const p of pList) {
        const tr = document.createElement('tr');
        const buf = p.pendingBuffer || {};
        const timer = p.idleTimer || {};
        const last = p.lastCompletedOrTerminalJob || null;

        const statusLabel = p.isReflecting
          ? '学習中'
          : (timer.active ? '待機タイマー' : '待機中');
        const remSec = timer.active
          ? (formatNumber(Math.ceil((timer.remainingMs || 0) / 1000)) + 's')
          : '-';
        const lastSummary = last
          ? (last.status + (last.noopReason ? (' (' + last.noopReason + ')') : (last.errorMessage ? (' (' + last.errorMessage + ')') : '')))
          : '-';

        const rowVals = [
          '@' + p.personaId,
          statusLabel,
          formatNumber(buf.bufferedTurnCount || 0),
          formatNumber(buf.bufferedFrictionCount || 0),
          remSec,
          lastSummary
        ];
        rowVals.forEach((val, idx) => {
          const td = document.createElement('td');
          if (idx === 2 || idx === 3 || idx === 4) {
            td.className = 'col-num';
          }
          td.textContent = val;
          tr.appendChild(td);
        });
        tbody.appendChild(tr);
      }
      table.appendChild(tbody);
      tableWrap.appendChild(table);
    }
  }

  // Section A2: Recent Jobs List
  const jobsEl = document.getElementById('growth-jobs-list');
  if (jobsEl) {
    jobsEl.replaceChildren();
    const jobs = growthStatusData.recentJobs || [];
    if (jobs.length === 0) {
      const empty = document.createElement('div');
      empty.className = 'muted-text';
      empty.textContent = 'ジョブ履歴はまだありません。';
      jobsEl.appendChild(empty);
    } else {
      for (const job of jobs) {
        const item = document.createElement('div');
        item.className = 'msg-item event';

        const head = document.createElement('div');
        head.className = 'badge-row';
        const stBadge = document.createElement('span');
        const st = String(job.status || '');
        stBadge.className = 'badge ' + (
          st === 'running' ? 'purple' :
          st === 'completed' ? 'ok' :
          st === 'conflict_pending' ? 'conflict' :
          st === 'failed' ? 'failed' : 'accent'
        );
        stBadge.textContent = st.toUpperCase();
        head.appendChild(stBadge);

        const idSpan = document.createElement('strong');
        idSpan.textContent = job.jobId + ' (@' + job.personaId + ')';
        head.appendChild(idSpan);

        if (job.triggerReason) {
          const trBadge = document.createElement('span');
          trBadge.className = 'badge';
          trBadge.textContent = job.triggerReason;
          head.appendChild(trBadge);
        }
        if (st === 'running') {
          const wsBadge = document.createElement('span');
          wsBadge.className = 'badge purple';
          wsBadge.textContent = 'ws-retro-' + job.jobId;
          head.appendChild(wsBadge);
        }
        item.appendChild(head);

        const details = [];
        if (Array.isArray(job.mutatedSkills) && job.mutatedSkills.length > 0) {
          details.push('更新スキル: ' + job.mutatedSkills.join(', '));
        }
        if (job.noopReason) details.push('noopReason: ' + job.noopReason);
        if (job.errorMessage) details.push('error: ' + job.errorMessage);
        if (Array.isArray(job.conflictedFiles) && job.conflictedFiles.length > 0) {
          details.push('conflictedFiles: ' + job.conflictedFiles.join(', '));
        }
        if (details.length > 0) {
          const body = document.createElement('div');
          body.className = 'card-sub';
          body.textContent = details.join(' | ');
          item.appendChild(body);
        }

        if (st === 'conflict_pending') {
          const actions = document.createElement('div');
          actions.className = 'card-actions';
          const discardBtn = document.createElement('button');
          discardBtn.type = 'button';
          discardBtn.className = 'danger-ghost small';
          discardBtn.textContent = '競合ジョブを破棄';
          discardBtn.addEventListener('click', () => revertGrowthItem({ jobId: job.jobId }));
          actions.appendChild(discardBtn);
          item.appendChild(actions);
        }

        jobsEl.appendChild(item);
      }
    }
  }

  // Section B: Skills & Shared Promotion
  const skillsEl = document.getElementById('persona-skills-list');
  if (skillsEl) {
    skillsEl.replaceChildren();
    const personal = (inspectedPersona && Array.isArray(inspectedPersona.personalSkills)) ? inspectedPersona.personalSkills : [];
    const shared = (inspectedPersona && Array.isArray(inspectedPersona.sharedSkills)) ? inspectedPersona.sharedSkills : [];
    const allSkills = [
      ...personal.map(s => Object.assign({}, s, { _scope: 'personal' })),
      ...shared.map(s => Object.assign({}, s, { _scope: 'shared' }))
    ];
    if (allSkills.length === 0) {
      const empty = document.createElement('div');
      empty.className = 'muted-text';
      empty.textContent = '登録済みスキルはまだありません。';
      skillsEl.appendChild(empty);
    } else {
      for (const sk of allSkills) {
        const card = document.createElement('div');
        card.className = 'msg-item';

        const head = document.createElement('div');
        head.className = 'badge-row';
        const nameEl = document.createElement('strong');
        nameEl.textContent = sk.name || '(unnamed)';
        head.appendChild(nameEl);

        const matBadge = document.createElement('span');
        matBadge.className = 'badge ' + (sk._scope === 'shared' ? 'ok' : 'accent');
        matBadge.textContent = sk._scope === 'shared' ? 'SHARED' : String(sk.maturity || 'tentative').toUpperCase();
        head.appendChild(matBadge);

        const stats = sk.stats || {};
        const statSpan = document.createElement('span');
        statSpan.className = 'muted-text tabular-nums';
        statSpan.textContent =
          'act:' + formatNumber(stats.activated_count || 0) +
          ' ok:' + formatNumber(stats.success_count || 0) +
          ' rw:' + formatNumber(stats.rework_count || 0);
        head.appendChild(statSpan);
        card.appendChild(head);

        if (sk.description) {
          const desc = document.createElement('div');
          desc.className = 'card-sub';
          desc.textContent = sk.description;
          card.appendChild(desc);
        }

        if (sk.bodyMarkdown) {
          const det = document.createElement('details');
          const sum = document.createElement('summary');
          sum.className = 'muted-text';
          sum.textContent = 'SKILL.md プレビュー';
          det.appendChild(sum);
          const mdDiv = document.createElement('div');
          mdDiv.className = 'md-body';
          renderSafeMarkdown(mdDiv, sk.bodyMarkdown);
          det.appendChild(mdDiv);
          card.appendChild(det);
        }

        if (sk._scope === 'personal' && (sk.maturity === 'verified' || sk.maturity === 'core')) {
          const actions = document.createElement('div');
          actions.className = 'card-actions';
          const promBtn = document.createElement('button');
          promBtn.type = 'button';
          promBtn.className = 'subtle small';
          promBtn.textContent = '共有スキルへ昇格';
          promBtn.addEventListener('click', () => {
            promoteSkill(selectedPersonaId || 'default', sk.name);
          });
          actions.appendChild(promBtn);
          card.appendChild(actions);
        }

        skillsEl.appendChild(card);
      }
    }
  }

  // Section C: Growth Timeline & Safe Revert
  const tlEl = document.getElementById('growth-timeline-list');
  if (tlEl) {
    tlEl.replaceChildren();
    const commits = growthData.commits || [];
    if (commits.length === 0) {
      const empty = document.createElement('div');
      empty.className = 'muted-text';
      empty.textContent = '[growth:*] / [genesis:*] コミット履歴はまだありません。';
      tlEl.appendChild(empty);
    } else {
      for (const c of commits) {
        const item = document.createElement('div');
        item.className = 'msg-item';

        const head = document.createElement('div');
        head.className = 'badge-row';
        const cid = document.createElement('span');
        cid.className = 'badge purple';
        cid.textContent = c.changeId || '-';
        head.appendChild(cid);
        const pid = document.createElement('strong');
        pid.textContent = '@' + (c.personaId || 'default');
        head.appendChild(pid);
        const ts = document.createElement('span');
        ts.className = 'muted-text tabular-nums';
        const formattedTs = formatDateTime(c.timestamp);
        ts.textContent = formattedTs !== '-' ? formattedTs : (c.timestamp || '-');
        head.appendChild(ts);
        item.appendChild(head);

        const desc = document.createElement('div');
        desc.className = 'msg-body';
        desc.textContent = c.description || '';
        item.appendChild(desc);

        if (Array.isArray(c.changedFiles) && c.changedFiles.length > 0) {
          const files = document.createElement('div');
          files.className = 'card-sub';
          files.textContent = 'Files: ' + c.changedFiles.join(', ');
          item.appendChild(files);
        }

        if (c.changeId) {
          const actions = document.createElement('div');
          actions.className = 'card-actions';
          const revBtn = document.createElement('button');
          revBtn.type = 'button';
          revBtn.className = 'danger-ghost small';
          revBtn.textContent = '変更を取り消す';
          revBtn.addEventListener('click', () => revertGrowthItem({ changeId: c.changeId }));
          actions.appendChild(revBtn);
          item.appendChild(actions);
        }

        tlEl.appendChild(item);
      }
    }
  }
}

// --- Tab 5: Logs & Processes ---

function renderLogsTab() {
  const procEl = document.getElementById('processes-list');
  if (procEl) {
    procEl.replaceChildren();
    const procs = Array.isArray(state.processes) ? state.processes : [];
    if (procs.length === 0) {
      const empty = document.createElement('div');
      empty.className = 'muted-text';
      empty.textContent = 'アクティブな子プロセスはありません (Lead PID 1 待機中)。';
      procEl.appendChild(empty);
    } else {
      for (const pr of procs) {
        const item = document.createElement('div');
        item.className = 'msg-item';

        const head = document.createElement('div');
        head.className = 'badge-row';
        const pidBadge = document.createElement('span');
        pidBadge.className = 'badge accent tabular-nums';
        pidBadge.textContent = 'PID ' + (pr.pid != null ? formatNumber(pr.pid) : '-');
        head.appendChild(pidBadge);
        const nameEl = document.createElement('strong');
        nameEl.textContent = (pr.profile || pr.name || 'process') + ' [' + (pr.state || 'unknown') + ']';
        head.appendChild(nameEl);
        if (pr.step != null) {
          const stepSpan = document.createElement('span');
          stepSpan.className = 'muted-text tabular-nums';
          stepSpan.textContent = 'step ' + formatNumber(pr.step);
          head.appendChild(stepSpan);
        }
        item.appendChild(head);

        const actions = document.createElement('div');
        actions.className = 'card-actions';
        for (const [sig, cls] of [['SIGSTOP', 'subtle'], ['SIGCONT', 'subtle'], ['SIGKILL', 'danger-ghost']]) {
          const btn = document.createElement('button');
          btn.type = 'button';
          btn.className = cls + ' small';
          btn.textContent = sig;
          btn.addEventListener('click', async () => {
            try {
              await api('/api/signal', 'POST', { signal: sig, pid: pr.pid });
              showToast('シグナル送信: ' + sig + ' (PID ' + formatNumber(pr.pid) + ')', 'ok');
              scheduleStateOnlyRefresh();
            } catch (err) {
              showToast('シグナルエラー: ' + err.message, 'error');
            }
          });
          actions.appendChild(btn);
        }
        item.appendChild(actions);
        procEl.appendChild(item);
      }
    }
  }

  const logEl = document.getElementById('event-log-list');
  if (logEl) {
    const filter = document.getElementById('log-type-filter')?.value || 'all';
    logEl.replaceChildren();
    const filtered = filter === 'all'
      ? unifiedEventLogs
      : unifiedEventLogs.filter(e => e.category === filter);
    if (filtered.length === 0) {
      const empty = document.createElement('div');
      empty.className = 'muted-text';
      empty.textContent = 'イベントログはまだありません。';
      logEl.appendChild(empty);
    } else {
      for (let i = filtered.length - 1; i >= 0; i -= 1) {
        const ev = filtered[i];
        const row = document.createElement('div');
        row.className = 'msg-item event';
        const head = document.createElement('div');
        head.className = 'msg-head';
        const cat = document.createElement('span');
        cat.className = 'badge';
        cat.textContent = ev.category;
        head.appendChild(cat);
        const title = document.createElement('strong');
        title.textContent = ev.title;
        head.appendChild(title);
        const ts = document.createElement('span');
        ts.textContent = ev.timestamp;
        head.appendChild(ts);
        row.appendChild(head);
        if (ev.detail) {
          const det = document.createElement('div');
          det.className = 'card-sub';
          det.textContent = ev.detail;
          row.appendChild(det);
        }
        logEl.appendChild(row);
      }
    }
  }
}
