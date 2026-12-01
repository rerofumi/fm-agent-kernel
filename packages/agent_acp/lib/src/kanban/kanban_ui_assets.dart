import 'kanban_ui_script.dart';
import 'kanban_ui_styles.dart';

/// Self-contained embedded HTML/CSS/Vanilla ES2022 JS for the local 3-pane
/// Bot & Kanban Workbench UI ([D-323], [D-918], [D-919]).
/// Strictly contains ZERO external network URLs or CDN references (`TA-P4-06`).
const String kanbanIndexHtml = '''<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <meta name="csrf-token" content="__CSRF_TOKEN__" />
  <title>FM Agent OS — Bot &amp; Kanban Workbench</title>
  <style>
$kanbanUiStyles
  </style>
</head>
<body>
  <header class="topbar">
    <span class="brand">
      <svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" stroke-width="2" aria-hidden="true">
        <rect x="3" y="4" width="7" height="16" rx="1"></rect>
        <rect x="14" y="4" width="7" height="7" rx="1"></rect>
        <rect x="14" y="13" width="7" height="7" rx="1"></rect>
      </svg>
      FM Agent OS Workbench
    </span>
    <span id="mode-badge" class="mode-badge">Mode A</span>
    <span id="repo-pill" class="meta-pill">cwd: -</span>
    <span id="change-pill" class="meta-pill">change: -</span>
    <span id="ctx-pill" class="meta-pill">swap: 0</span>
    <label>Model:
      <select id="session-model"></select>
    </label>
    <label>Effort:
      <select id="session-reasoning-effort"></select>
    </label>
    <div id="pane-tabs" class="pane-tabs" role="tablist" aria-label="Workspace Panes">
      <button type="button" data-pane="all" class="active">3-Pane</button>
      <button type="button" data-pane="chat">Chat &amp; Team</button>
      <button type="button" data-pane="board">Kanban</button>
      <button type="button" data-pane="persona">Persona &amp; Growth</button>
    </div>
    <div class="spacer"></div>
    <button id="btn-new-card" class="primary">+ New Card</button>
    <button id="btn-global-stop" class="warn">Pause All</button>
    <button id="btn-global-cont" class="ok">Resume All</button>
    <button id="btn-shutdown" class="danger">Shutdown</button>
  </header>

  <div id="toast-bar" class="toast-bar" role="status" aria-live="polite"></div>
  <section id="permission-banner" class="perm-banner" aria-label="Tool Permission Requests"></section>
  <section id="global-permissions" class="perm-banner"></section>

  <main id="workbench-layout" class="workbench">
    <!-- Pane 1: Bot Chat & Team Room -->
    <section id="pane-chat-team" class="pane" aria-label="Bot Chat and Team Room">
      <div class="pane-header">
        <span class="pane-title">1. Bot Chat &amp; Team Room</span>
        <div class="subtab-row">
          <button id="tab-chat" type="button" class="small active">Chat</button>
          <button id="tab-team-room" type="button" class="small">Team Room</button>
        </div>
      </div>
      <div class="pane-body">
        <div id="bootstrap-banner" class="bootstrap-banner" role="alert">
          <strong>Bootstrap Mode:</strong> SOUL.md has not been created yet. Describe your desired partner name, personality, tone, and focus areas in chat below to initialize this Bot home.
        </div>
        <div id="chat-stream" class="stream-list" aria-live="polite"></div>
        <div id="team-room-stream" class="stream-list" style="display:none;" aria-live="polite"></div>
        <form id="chat-form" class="chat-form">
          <div class="chat-controls">
            <label for="chat-target-persona">Target:</label>
            <select id="chat-target-persona"></select>
          </div>
          <textarea id="chat-input" rows="3" placeholder="Ask Partner or mention @architect / @implementer..."></textarea>
          <div class="chat-controls">
            <button id="chat-send-btn" type="submit" class="primary">Send</button>
            <button id="chat-cancel-btn" type="button" class="warn">Cancel Turn</button>
          </div>
        </form>
      </div>
    </section>

    <!-- Pane 2: Kanban Task Board -->
    <section id="pane-kanban-board" class="pane" aria-label="Kanban Task Board">
      <div class="pane-header">
        <span class="pane-title">2. Kanban Task Board</span>
        <div class="filter-bar">
          <label for="board-exception-filter">Filter:</label>
          <select id="board-exception-filter">
            <option value="all">All Cards</option>
            <option value="needs_input">needs_input</option>
            <option value="paused">paused</option>
            <option value="blocked">blocked</option>
            <option value="conflict">conflict</option>
            <option value="failed">failed</option>
          </select>
        </div>
      </div>
      <div class="pane-body">
        <div id="kanban-lanes" class="kanban-lanes">
          <section class="lane" data-lane="backlog">
            <div class="lane-header"><span>Backlog / Paused</span><span id="count-backlog">0</span></div>
            <div class="lane-body" id="lane-backlog"></div>
          </section>
          <section class="lane" data-lane="ready">
            <div class="lane-header"><span>Ready / Todo</span><span id="count-ready">0</span></div>
            <div class="lane-body" id="lane-ready"></div>
          </section>
          <section class="lane" data-lane="in_progress">
            <div class="lane-header"><span>In Progress</span><span id="count-in_progress">0</span></div>
            <div class="lane-body" id="lane-in_progress"></div>
          </section>
          <section class="lane" data-lane="needs_input">
            <div class="lane-header"><span>Needs Input</span><span id="count-needs_input">0</span></div>
            <div class="lane-body" id="lane-needs_input"></div>
          </section>
          <section class="lane" data-lane="review">
            <div class="lane-header"><span>Review / Conflict</span><span id="count-review">0</span></div>
            <div class="lane-body" id="lane-review"></div>
          </section>
          <section class="lane" data-lane="done">
            <div class="lane-header"><span>Done</span><span id="count-done">0</span></div>
            <div class="lane-body" id="lane-done"></div>
          </section>
        </div>

        <section id="card-detail-panel" class="detail-panel" aria-label="Card Detail and Governance">
          <div id="detail-card-title" class="card-title">Select a card to inspect governance, budget, and actions.</div>
          <div id="detail-governance-meta" class="detail-grid"></div>
          <div id="detail-budget-meters" class="budget-meter"></div>

          <div id="needs-input-box" class="needs-input-box">
            <div class="badge-row">
              <strong>Awaiting Human Input</strong>
              <span id="needs-input-reason" class="badge needs-input">NEEDS_INPUT</span>
            </div>
            <div id="needs-input-question" class="card-title"></div>
            <div id="needs-input-summary" class="card-sub"></div>
            <div id="needs-input-options" class="card-actions"></div>
            <textarea id="needs-input-answer" rows="2" placeholder="Enter your answer or decision to resume..."></textarea>
            <div class="form-grid">
              <input id="needs-input-budget-tokens" type="number" min="1" placeholder="Optional new maxTotalTokens" />
              <input id="needs-input-budget-uncached" type="number" min="1" placeholder="Optional new maxUncachedPromptTokens" />
            </div>
            <div class="card-actions">
              <button id="btn-answer-resume" type="button" class="ok small">Answer &amp; Resume</button>
            </div>
          </div>

          <div id="detail-card-actions" class="card-actions"></div>

          <div id="detail-rework-wrap" class="chat-controls" style="display:none;">
            <input id="rework-comment-input" type="text" placeholder="Rework comment (required)..." style="flex:1;" />
            <button id="btn-request-rework" type="button" class="warn small">Request Rework</button>
          </div>

          <pre id="card-diff-viewer" class="code-viewer"></pre>
        </section>
      </div>
    </section>

    <!-- Pane 3: Persona & Growth Timeline -->
    <section id="pane-persona-growth" class="pane" aria-label="Persona and Growth Timeline">
      <div class="pane-header">
        <span class="pane-title">3. Persona &amp; Growth Timeline</span>
        <button id="btn-persona-reload" type="button" class="subtle small">Reload Context</button>
      </div>
      <div class="pane-body">
        <div id="persona-inspector" class="section-box">
          <div class="section-title"><span>Personas &amp; Definition Files</span></div>
          <div id="persona-pills" class="pill-row"></div>
          <div id="persona-model-meta" class="card-sub">Effective Model: -</div>
          <div id="persona-manifest-meta" class="card-sub"></div>
          <div id="persona-file-tabs" class="subtab-row">
            <button type="button" class="small" data-file="WORKSPACE.md">WORKSPACE.md</button>
            <button type="button" class="small active" data-file="SOUL.md">SOUL.md</button>
            <button type="button" class="small" data-file="AGENTS.md">AGENTS.md</button>
            <button type="button" class="small" data-file="MEMORY.md">MEMORY.md</button>
          </div>
          <div id="persona-file-meta" class="card-sub">SOUL.md</div>
          <pre id="persona-file-content" class="code-viewer"></pre>
        </div>

        <div class="section-box">
          <div class="section-title"><span>Skills &amp; Shared Promotion</span></div>
          <div id="persona-skills-list" class="stream-list" style="max-height:220px;"></div>
        </div>

        <div class="section-box">
          <div class="section-title"><span>Growth Timeline &amp; Safe Revert</span></div>
          <div id="growth-timeline-list" class="stream-list" style="max-height:240px;"></div>
        </div>
      </div>
    </section>
  </main>

  <dialog id="new-card-dialog">
    <h3>Create Workbench Card</h3>
    <form id="board-create-form">
      <div class="form-grid">
        <div class="form-row full">
          <label for="nc-title">Title</label>
          <input id="nc-title" type="text" required placeholder="Card title" />
        </div>
        <div class="form-row full">
          <label for="nc-description">Description / Instruction</label>
          <textarea id="nc-description" rows="2" placeholder="Task details and background"></textarea>
        </div>
        <div class="form-row full">
          <label for="nc-acceptance">Acceptance Criteria</label>
          <textarea id="nc-acceptance" rows="2" placeholder="Verifiable acceptance criteria"></textarea>
        </div>
        <div class="form-row">
          <label for="nc-assignee">Assignee Persona</label>
          <select id="nc-assignee"></select>
        </div>
        <div class="form-row">
          <label for="nc-reviewer">Independent Reviewer Persona</label>
          <select id="nc-reviewer"></select>
        </div>
        <div class="form-row">
          <label for="nc-target-workspace">Target Workspace Dir (optional)</label>
          <input id="nc-target-workspace" type="text" placeholder="Defaults to bot-home or cwd" />
        </div>
        <div class="form-row">
          <label for="nc-parent">Stacked Parent Card (optional)</label>
          <select id="nc-parent"><option value="">(None — Root Card)</option></select>
        </div>
        <div class="form-row">
          <label for="nc-model">Assigned Model (optional)</label>
          <select id="nc-model"><option value="">(Persona / Session Default)</option></select>
        </div>
        <div class="form-row">
          <label for="nc-reasoning-effort">Reasoning Effort (optional)</label>
          <select id="nc-reasoning-effort"><option value="">(Persona / Session Default)</option></select>
        </div>
        <div class="form-row">
          <label for="nc-mode">Mode A Execution Mode</label>
          <select id="nc-mode">
            <option value="single">Single Agent</option>
            <option value="parallel_team">Parallel WorkspaceWorker Team</option>
          </select>
        </div>
        <div class="form-row">
          <label for="nc-budget-total">CardBudget maxTotalTokens</label>
          <input id="nc-budget-total" type="number" min="1" placeholder="e.g. 64000" />
        </div>
        <div class="form-row">
          <label for="nc-budget-uncached">CardBudget maxUncachedPromptTokens</label>
          <input id="nc-budget-uncached" type="number" min="1" placeholder="e.g. 16000" />
        </div>
        <div class="form-row">
          <label for="nc-budget-cost">CardBudget maxCostMicroUsd</label>
          <input id="nc-budget-cost" type="number" min="1" placeholder="e.g. 500000" />
        </div>
        <div class="form-row">
          <label><input id="nc-autostart" type="checkbox" checked /> Auto-start on creation</label>
        </div>
      </div>
      <div class="card-actions">
        <button id="nc-submit" type="submit" class="primary">Create Card</button>
        <button id="nc-cancel" type="button">Cancel</button>
      </div>
    </form>
  </dialog>

  <dialog id="edit-dialog">
    <h3>Edit File &amp; Auto-Rebase Stack (<span id="edit-task-id"></span>)</h3>
    <div class="form-row">
      <label for="edit-path">Relative Path</label>
      <input id="edit-path" type="text" placeholder="lib/foo.dart" />
    </div>
    <div class="form-row">
      <label for="edit-content">New Content</label>
      <textarea id="edit-content" rows="8"></textarea>
    </div>
    <div class="card-actions">
      <button id="edit-save" class="primary">Save &amp; Cascade Rebase</button>
      <button id="edit-cancel">Cancel</button>
    </div>
  </dialog>

  <script>
$kanbanUiScript
  </script>
</body>
</html>
''';
