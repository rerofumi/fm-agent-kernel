# Tsuka-Ishi (束石) — FM Agent OS

[日本語](./README.md) | [English](./README.en.md)

The agent foundation system **Tsuka-Ishi (束石)** (`fm-agent-kernel` / FM Agent OS) is a **breakwater-kernel-powered, Jujutsu (`jj`)-native, multi-process & multi-workspace coding agent OS** for Windows.

- **Tsuka-Ishi (束石)**: Project name and nickname for this kernel and agent foundation system
- **`fm-agent-kernel`**: Repository name (the custom agent foundation)
- **Agent OS (FM Agent OS)**: Collective name for the system running on `agent_kernel` / `agent_os_daemon`, its configuration files (`.agent_os/`, etc.), and the environment where the CLI and Web Workbench run

---

## What Is This Project? (Dialogue with Nel & Sol)

<table>
  <tr>
    <td width="80" align="center" valign="top">
      <img src="./misc/profile/profiles/sol/icon_sol_1.png" width="64" alt="Sol" /><br />
      <strong>Sol</strong>
    </td>
    <td valign="middle">
      Hey, hey, Nel~ With <strong>Tsuka-Ishi</strong> (<code>fm-agent-kernel</code>), AIs can freely write code together and turn all kinds of fun ideas into reality, right~? That sounds so exciting~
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
      Hehe, knowing you'll review it makes me feel super safe~ And in the background after a turn finishes, we even reflect and grow our own skills and memory, right? It works with <strong>8 LLM providers (plus dynamic <code>openai-compat</code> plugins)</strong> from local <strong>Ollama</strong> to cloud models, plus CLI, a <strong>3-pane Web Kanban Workbench</strong>, and <strong>ACP v1 clients</strong> like Zed~ Come on, Nel, let's build it and try it out~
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

# Run static analysis, Web asset sync check, and all 17 package test suites
mise run check
```

> The compiled `build/*.exe` binaries run standalone on Windows even without `dart` or `mise` in `PATH` (only `jj` is required for repository operations).

---

## Built Files

Running `mise run build` produces **3 executables** in `build/`:

| Executable | Description |
| :--- | :--- |
| **`build/agent_os_daemon.exe`** | The FM Agent OS kernel daemon (ACP v1 `stdio` server). Mounts 10 Ring 1 services (`kanban`, `shared_board`, `observer`, `growth`, `conference`, `mcp_hub`, `decision`, `tool_assist`, `auto_approval`, `verification`) configurable via `--profile full\|coding\|core` (default `full`: 10, `coding`: 8, `core`: 0) and `--enable-service`/`--disable-service` (`--profile core` exposes 43 core syscalls only). Supports ACP v1 multimodal image input (inline base64 PNG/JPEG/WebP, pure-Dart lossless EXIF stripping, context-scoped virtual memory & `sys_mem_pagein` re-projection). Automatically launched by the CLI and Web Workbench, or usable directly from external ACP v1 clients such as Zed. |
| **`build/acp_cli_client.exe`** | Interactive terminal REPL, deterministic batch runner, and offline `context inspect` diagnostic CLI client. Supports two modes: **Single Agent mode (Mode A)** for standard repositories and **Multi-Persona Bot mode (Mode B/C)** via Bot Home auto-detection or `--bot-home` (`--mode` override, `/use` group/1:1 switching, `/kanban`, `/board`, `/personas`, `/history`, `/workspace`, and generic `/rpc`). |
| **`build/acp_kanban_app.exe`** | Loopback-only (`127.0.0.1`) **3-pane local Web Workbench** providing Single/Group Bot Chat, 6-column Kanban (with dedicated `Blocked`), Shared Text Boards, Profile CRUD, Growth Monitor, Logs/Processes, dynamic project/Bot-Home switching, 3-way approval switch (Manual / AI Decision / Full Auto), and Dark/Light theme toggle (`Settings -> Runtime/Approval -> Appearance` / 「設定 → 実行・承認 → 外観」; default `dark`, applied immediately independent of the Save button, persisted in `localStorage` key `tsuka_kanban_theme` shared across workspaces/profiles within the same origin and not carried over across port changes; OS preference tracking, persistent topbar button, and server-side persistence are out of scope). |

---

## Quick Start

Point a client at a Jujutsu (`.jj`) repository. To use cloud LLM providers in addition to local Ollama, configure API keys in `.agent_os/.env` (see [docs/reference.md](./docs/reference.md)).

```powershell
# 1. Launch as a standalone coding agent in the CLI (Single Agent mode: Mode A)
build\acp_cli_client.exe --cwd <target_jj_repo> --model local-ollama/gemma4:12b

# 2. Launch the CLI in Multi-Persona Bot mode (Mode B/C: auto-detected inside a Bot Home, or via --bot-home)
build\acp_cli_client.exe --bot-home <bot_home_jj_repo> --cwd <target_jj_repo> --default-model local-ollama/gemma4:12b
#    Defaults to group chat (/use @<id> switches to 1:1; /kanban, /board, /personas, and /rpc are available)
#    Pass --mode single to force Single Agent mode inside a Bot Home directory

# 3. Launch the 3-pane Web Kanban & Bot Workbench (Mode B/C: with Bot Home)
build\acp_kanban_app.exe --bot-home <bot_home_jj_repo> --cwd <target_jj_repo> --port 8765 --default-model local-ollama/gemma4:12b

# 4. Run an offline context, skill, and model diagnostic (zero LLM calls; supports Bot Home auto-detection)
build\acp_cli_client.exe context inspect --bot-home <bot_home_jj_repo> --cwd <target_jj_repo>
```

### Operational Notes

- **Do not run multiple `agent_os_daemon` instances against the same Bot Home**: Write serialization for shared text boards and related Bot Home state is enforced only by an in-process mutex inside a single `agent_os_daemon` process. Do not launch multiple `agent_os_daemon` instances (such as multiple `acp_cli_client`, `acp_kanban_app`, or external ACP client processes) pointing at the same Bot Home simultaneously. Multi-daemon shared Bot Home configurations are neither consistency-guaranteed nor supported.
- **Be careful with `/board read` output and log exposure**: `/board read` writes the raw shared text board body directly to standard output. If you do not want sensitive board content captured in CI logs or shared terminal transcripts, manage output redirection and log handling carefully (note that `/board append` responses, error messages, and event notifications do not output board body text).
- **Non-auditability of `human/human` actor records**: For CLI-driven shared board and Kanban operations, `actorType` / `actorId` are currently fixed to `human` / `human` and do not authenticate or prove the identity of the executing user. Do not use these fields as audit evidence or identity proof.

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
- **Image input (ACP v1)**: `agent_os_daemon.exe` advertises `promptCapabilities.image: true` and supports inline base64 image input from ACP v1 clients such as Zed (PNG/JPEG/WebP, pure-Dart lossless EXIF stripping, context-scoped blob storage, and `sys_mem_pagein` past-image re-projection; also supported via `/attach` in `acp_cli_client.exe` and the image attachment UI in `acp_kanban_app.exe`).

---

## Detailed Documentation

*(Currently written in Japanese)*

- [Features (`docs/feature.md`)](./docs/feature.md) — Protection rings, `jj` parallel workspaces, multi-persona modes, autonomous growth, and Kanban features
- [Architecture (`docs/architect.md`)](./docs/architect.md) — 17-package dependency graph (5 core + 10 Ring 1 services + ACP + Workbench), 43 core syscalls + Ring 1 `ServiceManifest` (68 RPCs), context/cache/reasoning design, and system boundaries
- [Reference & Configuration (`docs/reference.md`)](./docs/reference.md) — Tool comparison, `.env` / `models.json` / `exec_policy.json` / skill setup, and audit logs
- [`agent_os_daemon` Details (`docs/ref_kernel.md`)](./docs/ref_kernel.md) — Daemon CLI flags, ACP v1 & `_fm_agent_os/*` RPC methods, and event notifications
- [`acp_cli_client` Details (`docs/ref_cli.md`)](./docs/ref_cli.md) — CLI flags, REPL slash commands, approval policies, and `context inspect`
- [`acp_kanban_app` Details (`docs/ref_app.md`)](./docs/ref_app.md) — Web Workbench launch options, 3-pane UI (4-tab right workspace + unified settings dialog), dynamic workspace switching, local HTTP/WS API, and asset embedding
- [Sample Profiles (`misc/profile/README.md`)](./misc/profile/README.md) — Sample Bot persona profiles for Nel & Sol

---

## License

[MIT License](./LICENSE)

## Author

rerofumi
