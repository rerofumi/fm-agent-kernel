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
        if (selectedPersonaId !== loadedPersonaInspectorId) {
          personaInspectorStale = true;
        }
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
    personaInspectorStale = true;
    growthTimelineStale = true;
    await Promise.all([
      inspectSelectedPersona({ force: true }),
      refreshGrowthTimeline({ force: true }),
      refreshStateOnly()
    ]);
  } catch (err) {
    showToast(err.message, 'error');
  }
}

async function revertGrowthItem(payload) {
  try {
    await api('/api/growth/revert', 'POST', payload);
    showToast('Growth reverted cleanly.');
    personaInspectorStale = true;
    growthTimelineStale = true;
    await Promise.all([
      refreshGrowthTimeline({ force: true }),
      inspectSelectedPersona({ force: true }),
      refreshStateOnly()
    ]);
  } catch (err) {
    showToast(err.message, 'error');
  }
}

async function inspectSelectedPersona(opts = {}) {
  if (!state.botMode) {
    inspectedPersona = null;
    loadedPersonaInspectorId = null;
    personaInspectorStale = false;
    renderPane3PersonaAndGrowth();
    return;
  }
  const force = Boolean(opts && opts.force);
  if (!force && !personaInspectorStale && loadedPersonaInspectorId === selectedPersonaId && inspectedPersona !== null) {
    renderPane3PersonaAndGrowth();
    return;
  }
  try {
    const requestedPersonaId = selectedPersonaId;
    inspectedPersona = await api(
      '/api/personas/inspect?personaId=' + encodeURIComponent(requestedPersonaId),
      'GET'
    );
    loadedPersonaInspectorId = requestedPersonaId;
    personaInspectorStale = false;
    renderPane3PersonaAndGrowth();
  } catch (err) {
    showToast(err.message, 'error');
  }
}

async function refreshGrowthTimeline(opts = {}) {
  if (!state.botMode) {
    growthData = { commits: [], conflictPendingJobs: [], sharedSkillProposals: [] };
    growthTimelineStale = false;
    renderGrowthTimeline();
    return;
  }
  const force = Boolean(opts && opts.force);
  if (!force && !growthTimelineStale) {
    renderGrowthTimeline();
    return;
  }
  try {
    growthData = await api('/api/growth/timeline', 'GET');
    growthTimelineStale = false;
    renderGrowthTimeline();
  } catch (_) {}
}
