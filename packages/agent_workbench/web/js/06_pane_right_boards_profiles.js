// Right Pane Tab 2 (Shared Notes) & Settings Dialog Section 3 (Profile Management CRUD) ([D-1421], [D-1422], [D-3301], [D-3302], [D-3307]).

// --- Tab 2: Shared Text Board ---

function setSharedBoardViewMode(mode) {
  sharedBoardViewMode = mode === 'edit' || mode === 'preview' ? mode : 'split';
  const ws = document.getElementById('shared-board-workspace');
  if (ws) {
    ws.className = 'sb-workspace mode-' + sharedBoardViewMode;
  }
  const map = {
    edit: 'btn-sb-mode-edit',
    preview: 'btn-sb-mode-preview',
    split: 'btn-sb-mode-split'
  };
  for (const [k, id] of Object.entries(map)) {
    const btn = document.getElementById(id);
    if (btn) btn.classList.toggle('active', k === sharedBoardViewMode);
  }
  updateSharedBoardPreview();
}

function updateSharedBoardPreview() {
  const editor = document.getElementById('shared-board-editor');
  const preview = document.getElementById('shared-board-preview');
  if (!preview) return;
  renderSafeMarkdown(preview, editor ? editor.value : '');
}

function renderSharedBoardTab() {
  const notice = document.getElementById('shared-board-mode-a-notice');
  const wrap = document.getElementById('shared-board-content-wrap');
  if (notice) notice.classList.toggle('hidden', state.botMode);
  if (wrap) wrap.classList.toggle('hidden', !state.botMode);
  if (!state.botMode) return;

  const sel = document.getElementById('shared-board-selector');
  if (sel) {
    sel.replaceChildren();
    if (sharedBoardsList.length === 0) {
      const opt = document.createElement('option');
      opt.value = '';
      opt.textContent = '(保存済みボードなし)';
      sel.appendChild(opt);
    } else {
      for (const b of sharedBoardsList) {
        const opt = document.createElement('option');
        opt.value = b.boardId;
        opt.textContent = (b.title || b.boardId) + ' (' + b.boardId + ')';
        sel.appendChild(opt);
      }
      if (activeSharedBoardId) sel.value = activeSharedBoardId;
    }
  }

  const titleEl = document.getElementById('shared-board-title');
  const metaEl = document.getElementById('shared-board-meta');
  const editorEl = document.getElementById('shared-board-editor');
  if (activeSharedBoard) {
    if (titleEl && !sharedBoardDirty) titleEl.value = activeSharedBoard.title || '';
    if (editorEl && !sharedBoardDirty) editorEl.value = activeSharedBoard.contentMarkdown || '';
    if (metaEl) {
      const by = activeSharedBoard.lastEditedById
        ? ('@' + activeSharedBoard.lastEditedById)
        : (activeSharedBoard.lastEditedByActorType || '-');
      const at = formatDateTime(activeSharedBoard.updatedAtUtc);
      metaEl.textContent = '最終更新: ' + by + ' (' + at + ')';
    }
  } else if (metaEl) {
    metaEl.textContent = '最終更新: -';
  }

  const extBanner = document.getElementById('shared-board-external-banner');
  const extMsg = document.getElementById('shared-board-external-msg');
  if (extBanner) {
    extBanner.classList.toggle('hidden', !pendingExternalBoardUpdate);
    if (pendingExternalBoardUpdate && extMsg) {
      const who = pendingExternalBoardUpdate.actorId || 'Bot';
      extMsg.textContent = '@' + who + ' がボードを更新しました。';
    }
  }

  updateSharedBoardPreview();
}

async function refreshSharedBoards({ force = false } = {}) {
  if (!state.botMode) return;
  if (!force && !sharedBoardsStale) return;
  try {
    const listRes = await api('/api/shared_boards', 'GET');
    sharedBoardsList = Array.isArray(listRes.boards) ? listRes.boards : [];
    activeSharedBoardId = listRes.activeBoardId || (sharedBoardsList[0] && sharedBoardsList[0].boardId) || null;
    sharedBoardsStale = false;
    if (activeSharedBoardId) {
      await loadSharedBoard(activeSharedBoardId, { activate: false });
    } else {
      activeSharedBoard = null;
      sharedBoardDirty = false;
      renderSharedBoardTab();
    }
  } catch (err) {
    console.error('Failed to refresh shared boards:', err);
  }
}

async function loadSharedBoard(boardId, { activate = true } = {}) {
  if (!state.botMode || !boardId) return;
  try {
    const res = activate
      ? await api('/api/shared_boards/activate', 'POST', { boardId })
      : await api('/api/shared_boards/get?boardId=' + encodeURIComponent(boardId), 'GET');
    activeSharedBoardId = res.activeBoardId || boardId;
    activeSharedBoard = res.board || null;
    sharedBoardDirty = false;
    pendingExternalBoardUpdate = null;
    renderSharedBoardTab();
  } catch (err) {
    showToast('共有ボード読込エラー: ' + err.message, 'error');
  }
}

async function saveSharedBoard(mode = 'overwrite') {
  if (!state.botMode) return;
  const title = (document.getElementById('shared-board-title')?.value || '').trim();
  const contentMarkdown = document.getElementById('shared-board-editor')?.value || '';
  try {
    const res = await api('/api/shared_boards/save', 'POST', {
      boardId: activeSharedBoardId || undefined,
      title: title || 'Shared Notes',
      contentMarkdown: mode === 'clear' ? '' : contentMarkdown,
      mode,
      setActive: true
    });
    activeSharedBoardId = res.activeBoardId || (res.board && res.board.boardId) || activeSharedBoardId;
    activeSharedBoard = res.board || activeSharedBoard;
    sharedBoardDirty = false;
    pendingExternalBoardUpdate = null;
    sharedBoardsStale = true;
    await refreshSharedBoards({ force: true });
    showToast(mode === 'clear' ? '共有ボード本文をクリアしました' : '共有ボードを保存しました', 'ok');
  } catch (err) {
    showToast('共有ボード保存エラー: ' + err.message, 'error');
  }
}

async function createNewSharedBoard() {
  if (!state.botMode) return;
  const title = 'Notes ' + new Date().toISOString().slice(0, 10);
  const boardId = 'board_' + Date.now();
  try {
    const res = await api('/api/shared_boards/save', 'POST', {
      boardId,
      title,
      contentMarkdown: '# ' + title + '\n\n',
      mode: 'overwrite',
      setActive: true
    });
    activeSharedBoardId = res.activeBoardId || boardId;
    activeSharedBoard = res.board || null;
    sharedBoardDirty = false;
    pendingExternalBoardUpdate = null;
    sharedBoardsStale = true;
    await refreshSharedBoards({ force: true });
    showToast('新規共有ボードを作成しました', 'ok');
  } catch (err) {
    showToast('新規ボード作成エラー: ' + err.message, 'error');
  }
}

async function deleteCurrentSharedBoard() {
  if (!state.botMode || !activeSharedBoardId) return;
  try {
    await api('/api/shared_boards/delete', 'POST', { boardId: activeSharedBoardId });
    activeSharedBoardId = null;
    activeSharedBoard = null;
    sharedBoardDirty = false;
    pendingExternalBoardUpdate = null;
    sharedBoardsStale = true;
    await refreshSharedBoards({ force: true });
    showToast('共有ボードを削除しました', 'ok');
  } catch (err) {
    showToast('共有ボード削除エラー: ' + err.message, 'error');
  }
}

function handleSharedBoardEvent(msg) {
  const payload = msg.params || msg;
  const board = payload.board || null;
  const eventKind = payload.eventKind || '';
  const actorId = payload.actorId || (board && board.lastEditedById) || 'bot';

  if (board && board.boardId) {
    const idx = sharedBoardsList.findIndex(b => b.boardId === board.boardId);
    const summary = {
      boardId: board.boardId,
      title: board.title,
      createdAtUtc: board.createdAtUtc,
      updatedAtUtc: board.updatedAtUtc,
      lastEditedByActorType: board.lastEditedByActorType,
      lastEditedById: board.lastEditedById
    };
    if (idx >= 0) sharedBoardsList[idx] = summary;
    else sharedBoardsList.unshift(summary);

    if (!activeSharedBoardId || activeSharedBoardId === board.boardId || eventKind === 'board_activated') {
      if (sharedBoardDirty && activeSharedBoardId === board.boardId) {
        pendingExternalBoardUpdate = { actorId, board };
      } else {
        activeSharedBoardId = board.boardId;
        activeSharedBoard = board;
        pendingExternalBoardUpdate = null;
      }
    }
  } else if (eventKind === 'board_deleted' && payload.boardId) {
    sharedBoardsList = sharedBoardsList.filter(b => b.boardId !== payload.boardId);
    if (activeSharedBoardId === payload.boardId) {
      activeSharedBoardId = payload.activeBoardId || null;
      activeSharedBoard = null;
    }
  }

  markTabUnread('shared-board');
  pushUnifiedLog('shared_board', eventKind || 'shared_board_event', (board && board.boardId) || payload.boardId || '');
  renderSharedBoardTab();
}

// --- Tab 3: Profile Settings CRUD ([D-1422]) ---

function renderProfileIconPresets() {
  const grid = document.getElementById('pf-icon-presets');
  const prev = document.getElementById('pf-icon-preview');
  if (prev) {
    renderAvatarInto(prev, {
      personaId: document.getElementById('pf-persona-id')?.value || 'new',
      displayName: document.getElementById('pf-display-name')?.value || 'Bot',
      icon: profileEditorIcon
    });
  }
  if (!grid) return;
  grid.replaceChildren();
  for (const preset of ICON_PRESETS) {
    const btn = document.createElement('button');
    btn.type = 'button';
    btn.className = 'icon-preset-btn' + (profileEditorIcon === preset.value ? ' active' : '');
    btn.textContent = preset.glyph + ' ' + preset.label;
    btn.addEventListener('click', () => {
      profileEditorIcon = preset.value;
      renderProfileIconPresets();
    });
    grid.appendChild(btn);
  }
}

function renderProfileMdArea() {
  const editor = document.getElementById('pf-md-editor');
  const preview = document.getElementById('pf-md-preview');
  const editBtn = document.getElementById('btn-pf-md-edit');
  const prevBtn = document.getElementById('btn-pf-md-preview');

  if (editor) {
    editor.value = profileFileDrafts[profileEditorActiveFile] || '';
    editor.classList.toggle('hidden', profileEditorMdPreview);
  }
  if (preview) {
    preview.classList.toggle('hidden', !profileEditorMdPreview);
    if (profileEditorMdPreview) {
      renderSafeMarkdown(preview, profileFileDrafts[profileEditorActiveFile] || '');
    }
  }
  if (editBtn) editBtn.classList.toggle('active', !profileEditorMdPreview);
  if (prevBtn) prevBtn.classList.toggle('active', profileEditorMdPreview);

  document.querySelectorAll('#pf-md-tabs button').forEach(btn => {
    btn.classList.toggle('active', btn.getAttribute('data-file') === profileEditorActiveFile);
  });
}

function enterProfileNewMode() {
  profileEditorIsNew = true;
  profileEditorIcon = 'preset:coder';
  profileFileDrafts = {
    'SOUL.md': '# New Persona\n\n役割と性格を記述してください。\n',
    'AGENTS.md': '専門領域の行動ルールを記述してください。\n',
    'MEMORY.md': '',
    'WORKSPACE.md': (inspectedPersona && inspectedPersona.files && inspectedPersona.files['WORKSPACE.md'] && inspectedPersona.files['WORKSPACE.md'].content) || ''
  };
  const setVal = (id, val) => {
    const el = document.getElementById(id);
    if (el) el.value = val == null ? '' : String(val);
  };
  setVal('pf-persona-id', '');
  setVal('pf-display-name', '');
  setVal('pf-preferred-model', '');
  setVal('pf-fallback-model', '');
  setVal('pf-reasoning-effort', '');
  setVal('pf-temperature', '');
  setVal('pf-allowed-tools', '');
  setVal('pf-writable-subpaths', '');
  renderProfilesTab();
}

function populateProfileFormFromInspected(data) {
  if (!data) return;
  const manifest = data.manifest || {};
  const setVal = (id, val) => {
    const el = document.getElementById(id);
    if (el) el.value = val == null ? '' : String(val);
  };
  setVal('pf-persona-id', data.personaId || selectedPersonaId || 'default');
  setVal('pf-display-name', data.displayName || manifest.displayName || '');
  setVal('pf-preferred-model', manifest.preferredModel || data.preferredModel || '');
  setVal('pf-fallback-model', manifest.fallbackModel || '');
  setVal('pf-reasoning-effort', manifest.preferredReasoningEffort || '');
  setVal('pf-temperature', manifest.temperature != null ? manifest.temperature : '');
  setVal('pf-allowed-tools', Array.isArray(manifest.allowedTools) ? manifest.allowedTools.join('\n') : '');
  setVal('pf-writable-subpaths', Array.isArray(manifest.writableSubpaths) ? manifest.writableSubpaths.join('\n') : '');

  const rawIcon = String(data.icon || manifest.icon || '').trim();
  const isValidIcon =
    ICON_PRESETS.some(p => p.value === rawIcon) ||
    /^data:image\/(png|jpeg|webp|gif);base64,[A-Za-z0-9+/=]+$/i.test(rawIcon) ||
    /^[A-Za-z0-9]{1,4}$/.test(rawIcon);
  profileEditorIcon = isValidIcon ? rawIcon : '';
  const files = data.files || {};
  profileFileDrafts = {
    'SOUL.md': (files['SOUL.md'] && files['SOUL.md'].content) || '',
    'AGENTS.md': (files['AGENTS.md'] && files['AGENTS.md'].content) || '',
    'MEMORY.md': (files['MEMORY.md'] && files['MEMORY.md'].content) || '',
    'WORKSPACE.md': (files['WORKSPACE.md'] && files['WORKSPACE.md'].content) || ''
  };
}

function renderProfilesTab() {
  const notice = document.getElementById('profiles-mode-a-notice');
  const wrap = document.getElementById('profiles-content-wrap');
  if (notice) notice.classList.toggle('hidden', state.botMode);
  if (wrap) wrap.classList.toggle('hidden', !state.botMode);
  if (!state.botMode) return;

  const targetSel = document.getElementById('pf-target-selector');
  if (targetSel) {
    targetSel.replaceChildren();
    if (profileEditorIsNew) {
      const newOpt = document.createElement('option');
      newOpt.value = '__new__';
      newOpt.textContent = '(新規プロファイル作成中)';
      newOpt.selected = true;
      targetSel.appendChild(newOpt);
    }
    const personasList = Array.isArray(state.personas) && state.personas.length > 0
      ? state.personas
      : [{ personaId: selectedPersonaId || 'default', displayName: selectedPersonaId || 'default' }];
    const seenPids = new Set();
    for (const p of personasList) {
      const pid = String((p && p.personaId) || '').trim();
      if (!pid || pid === 'mode_a' || seenPids.has(pid)) continue;
      seenPids.add(pid);
      const opt = document.createElement('option');
      opt.value = pid;
      opt.textContent = p.displayName
        ? (p.displayName + ' (@' + pid + ')')
        : ('@' + pid);
      targetSel.appendChild(opt);
    }
    const activePid = selectedPersonaId || 'default';
    if (!profileEditorIsNew && !seenPids.has(activePid)) {
      const fallbackOpt = document.createElement('option');
      fallbackOpt.value = activePid;
      fallbackOpt.textContent = '@' + activePid;
      targetSel.appendChild(fallbackOpt);
    }
    targetSel.value = profileEditorIsNew ? '__new__' : activePid;
  }

  const modeLabel = document.getElementById('profile-editor-mode-label');
  const idInput = document.getElementById('pf-persona-id');
  const delBtn = document.getElementById('btn-profile-delete');

  if (modeLabel) {
    modeLabel.textContent = profileEditorIsNew
      ? '新規プロファイル作成'
      : ('プロファイル編集: ' + (selectedPersonaId || 'default'));
  }
  if (idInput) {
    idInput.readOnly = !profileEditorIsNew;
  }
  if (delBtn) {
    const canDelete = !profileEditorIsNew && selectedPersonaId && selectedPersonaId !== 'default';
    delBtn.classList.toggle('hidden', !canDelete);
  }

  renderProfileIconPresets();
  renderProfileMdArea();
}

async function inspectSelectedPersona({ force = false } = {}) {
  if (!state.botMode) return;
  if (!force && !personaInspectorStale && loadedPersonaInspectorId === selectedPersonaId && inspectedPersona !== null) {
    return;
  }
  const targetId = selectedPersonaId || 'default';
  try {
    const res = await api('/api/personas/inspect?personaId=' + encodeURIComponent(targetId), 'GET');
    inspectedPersona = res;
    loadedPersonaInspectorId = targetId;
    personaInspectorStale = false;
    if (!profileEditorIsNew) {
      populateProfileFormFromInspected(res);
    }
    renderProfilesTab();
    if (typeof renderGrowthTab === 'function') renderGrowthTab();
  } catch (err) {
    console.error('Failed to inspect persona:', err);
  }
}

async function submitProfileForm() {
  if (!state.botMode) return;
  const pid = (document.getElementById('pf-persona-id')?.value || '').trim();
  if (!pid) {
    showToast('Persona ID を入力してください', 'error');
    return;
  }
  const parseList = (raw) => {
    const items = String(raw || '').split(/[\n,]/).map(s => s.trim()).filter(Boolean);
    return items.length > 0 ? items : null;
  };
  const tempRaw = (document.getElementById('pf-temperature')?.value || '').trim();
  const temperature = tempRaw !== '' ? parseFloat(tempRaw) : null;

  const payload = {
    personaId: pid,
    displayName: (document.getElementById('pf-display-name')?.value || '').trim() || undefined,
    icon: profileEditorIcon || null,
    preferredModel: (document.getElementById('pf-preferred-model')?.value || '').trim() || null,
    fallbackModel: (document.getElementById('pf-fallback-model')?.value || '').trim() || null,
    preferredReasoningEffort: (document.getElementById('pf-reasoning-effort')?.value || '').trim() || null,
    temperature: Number.isFinite(temperature) ? temperature : null,
    allowedTools: parseList(document.getElementById('pf-allowed-tools')?.value),
    writableSubpaths: parseList(document.getElementById('pf-writable-subpaths')?.value),
    soulMd: profileFileDrafts['SOUL.md'],
    agentsMd: profileFileDrafts['AGENTS.md'],
    memoryMd: profileFileDrafts['MEMORY.md'],
    workspaceMd: profileFileDrafts['WORKSPACE.md']
  };

  try {
    if (profileEditorIsNew) {
      await api('/api/personas/create', 'POST', payload);
      selectedPersonaId = pid;
      profileEditorIsNew = false;
      showToast('プロファイルを作成しました: @' + pid, 'ok');
    } else {
      await api('/api/personas/update', 'POST', payload);
      showToast('プロファイルを保存しました: @' + pid, 'ok');
    }
    personaInspectorStale = true;
    await refreshStateOnly();
    await inspectSelectedPersona({ force: true });
  } catch (err) {
    showToast('プロファイル保存エラー: ' + err.message, 'error');
  }
}

async function deleteSelectedPersona() {
  if (!state.botMode || !selectedPersonaId || selectedPersonaId === 'default') return;
  try {
    await api('/api/personas/delete', 'POST', { personaId: selectedPersonaId });
    showToast('プロファイルをアーカイブ削除しました: @' + selectedPersonaId, 'ok');
    selectedPersonaId = 'default';
    personaInspectorStale = true;
    await refreshStateOnly();
    await inspectSelectedPersona({ force: true });
  } catch (err) {
    showToast('プロファイル削除エラー: ' + err.message, 'error');
  }
}
