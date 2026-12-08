# FM Agent OS

[日本語](./README.md) | [English](./README.en.md)

A **breakwater-kernel-powered, Jujutsu (`jj`)-native, multi-process & multi-workspace coding agent OS** for Windows.

---

## What Is This Project? (Dialogue with Nel & Sol)

<table>
  <tr>
    <td width="80" align="center" valign="top">
      <img src="./misc/profile/profiles/sol/icon_sol_1.png" width="64" alt="Sol" /><br />
      <strong>Sol</strong>
    </td>
    <td valign="middle">
      Hey, hey, Nel~ With <code>fm-agent-kernel</code>, AIs can freely write code together and turn all kinds of fun ideas into reality, right~? That sounds so exciting~
    </td>
  </tr>
  <tr>
    <td width="80" align="center" valign="top">
      <img src="./misc/profile/profiles/nel/icon_nel_1.png" width="64" alt="Nel" /><br />
      <strong>Nel</strong>
    </td>
    <td valign="middle">
      ...Yes. Strictly inside the <strong>Ring 0 breakwater</strong><sup>*</sup>.
    </td>
  </tr>
  <tr>
    <td width="80" align="center" valign="top">
      <img src="./misc/profile/profiles/sol/icon_sol_1.png" width="64" alt="Sol" /><br />
      <strong>Sol</strong>
    </td>
    <td valign="middle">
      Hehe, always so strict~ Can't we just ask the AI nicely in the prompt not to do anything weird~?
    </td>
  </tr>
  <tr>
    <td width="80" align="center" valign="top">
      <img src="./misc/profile/profiles/nel/icon_nel_1.png" width="64" alt="Nel" /><br />
      <strong>Nel</strong>
    </td>
    <td valign="middle">
      ...Naive. One hallucination breaks a prompt. So every action passes through a syscall checkpoint. Files stay inside VFS boundaries, external commands run boxed in Windows <strong>Win32 Job Objects</strong>, risky operations hit a human approval gate, and web-research subagents have zero access to local files.
    </td>
  </tr>
  <tr>
    <td width="80" align="center" valign="top">
      <img src="./misc/profile/profiles/sol/icon_sol_1.png" width="64" alt="Sol" /><br />
      <strong>Sol</strong>
    </td>
    <td valign="middle">
      Whoa... so even if I experiment boldly and accidentally try something messy, everything stays safe! Can I run several tasks in parallel too~? Oh, and if I break something, could you rewind it nicely for me, Nel~?
    </td>
  </tr>
  <tr>
    <td width="80" align="center" valign="top">
      <img src="./misc/profile/profiles/nel/icon_nel_1.png" width="64" alt="Nel" /><br />
      <strong>Nel</strong>
    </td>
    <td valign="middle">
      ...Fine. Everything runs on <strong>Jujutsu (<code>jj</code>)</strong> transactions. One command rolls it back cleanly, and each worker gets its own isolated <code>jj workspace</code> for parallel edits or Stacked Changes. ...Call me anytime if you get stuck.
    </td>
  </tr>
  <tr>
    <td width="80" align="center" valign="top">
      <img src="./misc/profile/profiles/sol/icon_sol_1.png" width="64" alt="Sol" /><br />
      <strong>Sol</strong>
    </td>
    <td valign="middle">
      Yay! Asking you really makes anything possible, Nel~ Then I'll line up cards on the Kanban board, write the code, and mark my own card "Done!" right away~
    </td>
  </tr>
  <tr>
    <td width="80" align="center" valign="top">
      <img src="./misc/profile/profiles/nel/icon_nel_1.png" width="64" alt="Nel" /><br />
      <strong>Nel</strong>
    </td>
    <td valign="middle">
      ...Denied. <code>EPERM</code>. Segregation-of-duties guard forbids self-approval. ...I'll handle the review, so hand it over when you're done.
    </td>
  </tr>
  <tr>
    <td width="80" align="center" valign="top">
      <img src="./misc/profile/profiles/sol/icon_sol_1.png" width="64" alt="Sol" /><br />
      <strong>Sol</strong>
    </td>
    <td valign="middle">
      Hehe, knowing you'll review it makes me feel super safe~ And in the background after a turn finishes, we even reflect and grow our own skills and memory, right? It works with <strong>7 LLM providers</strong> from local <strong>Ollama</strong> to cloud models, plus CLI, a <strong>3-pane Web Kanban Workbench</strong>, and <strong>ACP v1 clients</strong> like Zed~ Come on, Nel, let's build it and try it out~
    </td>
  </tr>
  <tr>
    <td width="80" align="center" valign="top">
      <img src="./misc/profile/profiles/nel/icon_nel_1.png" width="64" alt="Nel" /><br />
      <strong>Nel</strong>
    </td>
    <td valign="middle">
      ...Understood. Instructions below. Leave it to me.
    </td>
  </tr>
</table>

> [!NOTE]
> **\*Note on "Ring 0"**: In this project, "Ring 0" (and the protection rings) is an **architectural privilege-layer metaphor inside FM Agent OS**, not Windows kernel mode (CPU Ring 0) or a kernel driver. All processes run as standard Windows user-mode applications, and external command isolation uses standard user-mode APIs such as Win32 Job Objects (no administrator privileges or driver installation required).

---

## How to Build

### Prerequisites

- **OS**: Windows 11 (64-bit)
- **`mise`** + **Dart SDK** (`dart = "3.14.1"` configured in [mise.toml](./mise.toml))
- **Jujutsu (`jj`)** (`0.47.1` / `0.46.0` compatible)

### Build & Verification Commands

Run via `mise` from the repository root:

```powershell
# 1. Resolve workspace dependencies (first time or after changes)
mise run pub:get

# 2. Build all 3 native AOT executables (.exe)
mise run build
```

For individual builds or full verification:

```powershell
# Individual builds
mise run build:daemon   # agent_os_daemon.exe only
mise run build:cli      # acp_cli_client.exe only
mise run build:kanban   # acp_kanban_app.exe only (automatically embeds Web UI assets)

# Run static analysis, Web asset sync check, and all 7 package test suites
mise run check
```

> The compiled `build/*.exe` binaries run standalone on Windows even without `dart` or `mise` in `PATH` (only `jj` is required for repository operations).

---

## Built Files

Running `mise run build` produces **3 executables** in `build/`:

| Executable | Description |
| :--- | :--- |
| **`build/agent_os_daemon.exe`** | The FM Agent OS kernel daemon (ACP v1 `stdio` server). Automatically launched by the CLI and Web Workbench, or usable directly from external ACP v1 clients such as Zed. |
| **`build/acp_cli_client.exe`** | Interactive terminal REPL, deterministic batch runner, and offline `context inspect` diagnostic CLI client. |
| **`build/acp_kanban_app.exe`** | Loopback-only (`127.0.0.1`) **3-pane local Web Workbench** providing Single/Group Bot Chat, 6-column Kanban (with dedicated `Blocked`), Shared Text Boards, Profile CRUD, Growth Monitor, Logs/Processes, and dynamic project/Bot-Home switching in your browser. |

---

## Quick Start

Point a client at a Jujutsu (`.jj`) repository. To use cloud LLM providers in addition to local Ollama, configure API keys in `.agent_os/.env` (see [docs/reference.md](./docs/reference.md)).

```powershell
# 1. Launch as a standalone coding agent in the CLI (Mode A)
build\acp_cli_client.exe --cwd <target_jj_repo> --model local-ollama/gemma4:12b

# 2. Launch the 3-pane Web Kanban & Bot Workbench (Mode B: with Bot Home)
build\acp_kanban_app.exe --bot-home <bot_home_jj_repo> --cwd <target_jj_repo> --port 8765 --default-model local-ollama/gemma4:12b

# 3. Run an offline context, skill, and model diagnostic (zero LLM calls)
build\acp_cli_client.exe context inspect --bot-home <bot_home_jj_repo> --cwd <target_jj_repo>
```

### Using as an ACP Agent from Zed

`build/agent_os_daemon.exe` runs as a standard **ACP v1 (`stdio`) server**, so you can use it from Zed by registering it under `agent_servers` in your Zed settings file (`%APPDATA%\Zed\settings.json` on Windows, or via `zed: open settings file` in the command palette):

```json
{
  "agent_servers": {
    "FM Agent OS": {
      "type": "custom",
      "command": "C:\\path\\to\\fm-agent-kernel\\build\\agent_os_daemon.exe",
      "args": [
        "--default-model",
        "local-ollama/gemma4:12b"
      ],
      "env": {}
    }
  }
}
```

- **Applying changes**: After saving `settings.json`, `FM Agent OS` appears in Zed's Agent Panel (`Ctrl+?`) without restarting. Zed automatically passes the active project directory as `cwd`.
- **Prerequisites**: The project opened in Zed must be a Jujutsu (`.jj`) repository, and `jj` must be available in `PATH`.
- **API keys & options**: Provide cloud LLM API keys either in `env` above, in `<target_jj_repo>/.agent_os/.env`, or as OS environment variables. For multi-persona Mode B, append `"--bot-home", "C:\\path\\to\\bot_home"` to `args`. See [docs/ref_kernel.md](./docs/ref_kernel.md) for all daemon CLI flags.

---

## Detailed Documentation

*(Currently written in Japanese)*

- [Features (`docs/feature.md`)](./docs/feature.md) — Protection rings, `jj` parallel workspaces, multi-persona modes, autonomous growth, and Kanban features
- [Architecture (`docs/architect.md`)](./docs/architect.md) — 7-package dependency graph, all 51 syscalls, context/cache/reasoning design, and system boundaries
- [Reference & Configuration (`docs/reference.md`)](./docs/reference.md) — Tool comparison, `.env` / `models.json` / `exec_policy.json` / skill setup, and audit logs
- [`agent_os_daemon` Details (`docs/ref_kernel.md`)](./docs/ref_kernel.md) — Daemon CLI flags, ACP v1 & `_fm_agent_os/*` RPC methods, and event notifications
- [`acp_cli_client` Details (`docs/ref_cli.md`)](./docs/ref_cli.md) — CLI flags, REPL slash commands, approval policies, and `context inspect`
- [`acp_kanban_app` Details (`docs/ref_app.md`)](./docs/ref_app.md) — Web Workbench launch options, 3-pane UI & 5-tab workspace, dynamic workspace switching, local HTTP/WS API, and asset embedding
- [Sample Profiles (`misc/profile/README.md`)](./misc/profile/README.md) — Sample Bot persona profiles for Nel & Sol

---

## License

[MIT License](./LICENSE)

## Author

rerofumi
