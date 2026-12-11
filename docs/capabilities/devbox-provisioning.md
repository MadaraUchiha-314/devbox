# Capability: devbox provisioning

> Turning a bare machine into a working devbox with one command.

## What it is

Two scripts clone the owner's laptop setup onto a machine — a remote cloud workspace or
a fresh laptop — in one command. They install the toolchain:

| Group  | Tools                                                                                                                          |
|--------|--------------------------------------------------------------------------------------------------------------------------------|
| brew   | Homebrew (`setup-mac.sh` only, first)                                                                                          |
| shell  | zsh, oh-my-zsh, wget, curl, build tools                                                                                        |
| node   | nvm, node, npm, bun, yarn, pnpm                                                                                                |
| python | uv, python3 (+ pip), the-loop (CLI), poetry                                                                                    |
| system | go, gh, podman, shellcheck, tmux, ttyd                                                                                         |
| agents | claude, the-loop (claude plugin), claude plugins (caveman, ponytail), caveman-cli, chrome-devtools-mcp, archify, codex, cursor |
| editor | vscode                                                                                                                         |

and then configure the box: `~/.vimrc`, `~/.zshrc` with a managed PATH/env block, zsh as
the login shell, `/workspace` with the `<host>/<org>/<repo>` clone layout (`clone_repo`),
and the startup commands (`claude --upgrade`, `cursor-agent update`).

| Script                  | For                      | System packages from | Vendor installers for                                                                          |
|-------------------------|--------------------------|----------------------|------------------------------------------------------------------------------------------------|
| `scripts/setup.sh`      | Debian/Ubuntu, macOS     | apt / Homebrew       | nvm, bun, uv, go, gh (apt repo), ttyd, vscode (.deb), oh-my-zsh, poetry, claude, codex, cursor |
| `scripts/setup-arch.sh` | Arch and its derivatives | pacman               | oh-my-zsh, poetry, claude, codex, cursor                                                       |
| `scripts/setup-mac.sh`  | macOS                    | Homebrew             | Homebrew itself, nvm, oh-my-zsh, poetry, claude, cursor                                        |

On macOS, `setup-mac.sh` is the script to use. `setup.sh` also runs there, but takes
only system packages from an existing Homebrew. All three install yarn and pnpm with
corepack, so every box gets the same major versions, and count them as installed only
once they are linked into `~/.local/bin`. codex comes from npm (`@openai/codex`) on
Linux and from the Homebrew cask on macOS.

tmux is required: it is the only runner the-loop's poller spawns sessions in, and the
poller exits at startup without it. VS Code (`code`) is optional. It comes from
Microsoft's pinned `.deb` on Debian/Ubuntu, whose setup also adds Microsoft's apt
repository for updates. On Arch it is the `code` package (the open-source build) and on
macOS the `visual-studio-code` cask.

chrome-devtools-mcp is optional. It registers the Chrome DevTools MCP server for every
claude session on the box (`claude mcp add --scope user chrome-devtools -- npx -y
chrome-devtools-mcp@<pin>`), so the `mcp__chrome-devtools__*` tools a repository
pre-approves are actually there. It counts as installed only at the pinned version, and
a registration at another version is replaced. It drives a Chrome that is already
installed; no script installs Chrome.

claude-plugins and archify are optional and install for the user, so every claude
session on the box loads them. claude-plugins installs each plugin in `CLAUDE_PLUGINS`
(`<plugin>@<marketplace>=<GitHub owner/repo>`; today caveman and ponytail) with `claude
plugin install --scope user`, adding its marketplace first, and leaves an installed one
alone. archify is an Agent Skill rather than a plugin: the vendor's `skills` CLI, pinned
as `SKILLS_CLI_VERSION`, copies its `archify` and `archify-pr` skills into
`${CLAUDE_CONFIG_DIR:-~/.claude}/skills` (`--agent claude-code --global --copy`). Neither
the plugins nor the archify skills are pinned: each installs its source's current
release.

caveman-cli is optional. Plugin installs skip the packages of a plugin locked with pnpm
or yarn, so caveman's only dependency, `@caveman-ai/cli`, never arrives with the plugin,
and the skills that call `caveman` (cloud, learn, setup, discover) fail. The scripts
install it with npm at `CAVEMAN_CLI_VERSION` (kept at the plugin's version) and link
`caveman` into `~/.local/bin`; it counts as installed only at that version.

They share a user interface, a tool registry (`TOOLS`, in the same order, except that
`setup-mac.sh` puts `homebrew` first), the same
`main`, the same `~/.zshrc` markers and a summary table; they differ only in where a tool
comes from. Both walk the tools in dependency order, detect each one before touching it,
and verify it after installing.

The tool list and the configuration steps come from the owner's provisioning gist; the
framework around them (flags, detection, verification, pinned and hardened downloads)
is the one introduced in issue-2.

## Current behaviour

### Shared by both scripts

- The system SHALL install every tool in `TOOLS` when it is absent.
- WHEN a tool is already present THEN the system SHALL skip it and report it as
  `already present` — re-running the script is safe.
- WHEN the run finishes THEN the system SHALL print one summary line per tool: name,
  resolved version, and status (`installed` · `already present` · `planned` ·
  `failed (optional)`).
- WHEN invoked with `--dry-run` THEN the system SHALL print the plan and perform no
  download, installation or filesystem write.
- WHEN invoked with `--only <tool>` THEN the system SHALL act on that tool alone (and
  refresh the `~/.zshrc` block); the value is matched against a fixed allow-list.
- WHEN invoked with an unrecognised flag or `--only` value THEN the system SHALL print
  usage to stderr and exit `2` without installing anything.
- WHEN a required tool is missing after its installer reported success THEN the system
  SHALL exit non-zero naming that tool. yarn, pnpm, the-loop plugin, claude-plugins,
  caveman-cli, chrome-devtools-mcp, archify, codex, cursor and vscode are optional: a failure is reported in the summary and the run continues.
- WHEN nothing was installed THEN the system SHALL say the box is already provisioned
  rather than asking the operator to open a new shell.
- The system SHALL write `~/.vimrc`, create `~/.zshrc` if absent, and keep every PATH/env
  line it needs inside one marked block in `~/.zshrc` that a re-run replaces, never
  duplicates. Lines outside the markers are never touched; no other profile is written.
- On a full run (not `--only`, not `--dry-run`) the system SHALL set zsh as the login
  shell, create `/workspace`, pre-answer Claude Code's startup dialogs with
  `scripts/seed-claude-trust.py` (workspace trust in `~/.claude.json`, bypass-permissions
  acceptance in `~/.claude/settings.json`), create an empty, owner-only
  `~/.the-loop/the-loop.env` when it does not exist (an existing one is never touched),
  and run the startup commands.
- On a full run the system SHALL set `env.CLAUDE_CODE_TMPDIR` in
  `~/.claude/settings.json` to `~/.cache/claude-tmp` and create it, so Claude Code's
  session scratchpads live on disk instead of the RAM-backed `/tmp` tmpfs and its
  per-user quota. A value already set is kept; a settings file that does not parse is
  reported and left untouched.
- Root-privileged commands SHALL go through `maybe_sudo` alone: run directly as root (a
  cloud container), via `sudo` otherwise. Vendor installers never run as root.
- WHEN a download fails, returns a non-success status, or cannot use HTTPS THEN the
  system SHALL abort without executing the payload. Every download goes through one
  `curl` call (`fetch`) that pins HTTPS on every redirect hop and writes to a private
  temp directory before anything runs; nothing is piped to a shell.
- WHEN sourced (`. scripts/setup.sh`) THEN the system SHALL define `clone_repo` and its
  other helpers without provisioning anything.

### `scripts/setup.sh` only

- System packages SHALL come from apt (one `apt-get update` per run) or, on macOS,
  Homebrew. go comes from the go.dev tarball into `/usr/local/go`, gh from GitHub's apt
  repository, ttyd from its release binary, VS Code from Microsoft's `.deb` — the
  distro versions lag or are absent.
- python3 SHALL come from apt when that one meets the 3.11 floor, otherwise from uv's
  managed CPython.

### `scripts/setup-arch.sh` only

- Every tool the official Arch repositories carry (zsh, wget, curl, base-devel, uv,
  python + python-pip, nvm, bun, go, github-cli, podman, shellcheck, tmux, ttyd, code)
  SHALL come
  from pacman. `node` SHALL come from nvm rather than `extra/nodejs` — a pacman-owned
  `/usr/bin/node` would shadow every version nvm manages.
- The system SHALL invoke pacman only as `pacman -S --needed [--noconfirm] -- <pkgs>`,
  and SHALL NOT refresh the package database: `pacman -Sy <pkg>` leaves the box in a
  partial-upgrade state, and a full `pacman -Syu` is the operator's call. WHEN pacman
  fails THEN the system SHALL say so and name `-Syu` as the likely remedy.
- WHEN `pacman` is absent, or `/etc/os-release` reports neither `ID` nor `ID_LIKE` in the
  arch family, THEN the system SHALL refuse to run and point at `scripts/setup.sh`.
- WHEN invoked with `--noconfirm` THEN the system SHALL pass it to pacman; otherwise
  pacman prompts. Pass it for an unattended run.
- The managed `~/.zshrc` block SHALL load a user-installed nvm when present, otherwise
  the packaged `/usr/share/nvm/init-nvm.sh`.

### Supported platforms

| Script                  | Targets                                      | Elsewhere           |
|-------------------------|----------------------------------------------|---------------------|
| `scripts/setup.sh`      | Debian/Ubuntu (x86-64, arm64), macOS         | fails closed, named |
| `scripts/setup-arch.sh` | Arch, Omarchy, EndeavourOS, CachyOS, Manjaro | fails closed, named |
| `scripts/setup-mac.sh`  | macOS (Apple Silicon, Intel), never as root  | fails closed, named |

`setup.sh` and `setup-mac.sh` target **bash 3.2**, the version macOS ships as `/bin/bash`.

### Pinned versions

pacman packages are not pinned: the repositories decide the version and `pacman -Syu`
moves it forward. The pins below are `setup.sh`'s. the-loop has no pin in any script:
every script reads `theLoopVersion` from `.the-loop/manifest.yaml`, the one place that
version is set, and moves a box on another version to it. Outside the repo, with no
manifest, the latest the-loop is installed.

| Constant                      | Value         | Notes                                                            |
|-------------------------------|---------------|------------------------------------------------------------------|
| `NVM_TAG`                     | `v0.40.6`     | tag-versioned installer URL                                      |
| `UV_VERSION`                  | `0.12.0`      | version-scoped installer URL                                     |
| `BUN_VERSION`                 | `bun-v1.3.14` | pins the bun installed; `bun.sh/install` is not itself versioned |
| `GO_VERSION`                  | `1.22.5`      | go.dev release tarball                                           |
| `TTYD_VERSION`                | `1.7.7`       | GitHub release binary                                            |
| `VSCODE_VERSION`              | `1.150.0`     | Microsoft `.deb` (`update.code.visualstudio.com`), Debian only   |
| `CHROME_DEVTOOLS_MCP_VERSION` | `1.16.0`      | npm package `npx` runs; every script                             |
| `SKILLS_CLI_VERSION`          | `1.10.1`      | the `skills` CLI that installs archify; every script             |
| `CAVEMAN_CLI_VERSION`         | `5.1.0`       | npm `@caveman-ai/cli`, kept at the caveman plugin's version      |
| `PYTHON_VERSION`              | `3.13`        | uv fallback only; pinned minor, patch floats                     |
| node                          | —             | deliberately unpinned (`nvm install --lts`)                      |

The oh-my-zsh, poetry, claude and cursor installers, and codex's npm package, are not
versioned. Bump a pin by
editing the block at the top of the script; the tests assert the constants stay
version-shaped and the URLs stay HTTPS on an approved vendor host.

## Design

Pointers, not copies:

- [`docs/specs/issue-2/design.md`](../specs/issue-2/design.md) — architecture, the
  `fetch_and_run` chokepoint, security design, testing strategy.
- [`docs/specs/issue-2/requirements.md`](../specs/issue-2/requirements.md) — EARS
  acceptance criteria and the threat model.
- `tests/integration/test_setup_script.py` + `conftest.py` — the PATH sandbox that lets
  the suite exercise an installer offline, without installing anything.
- `tests/integration/test_setup_shared.py` — what both scripts share: parity, the
  managed `~/.zshrc` block, `clone_repo`, shellcheck. The sandbox redirects
  `/workspace` and `/usr/local/go` through `$DEVBOX_WORKSPACE` and `$DEVBOX_GO_ROOT`.
- `tests/integration/test_setup_arch_script.py` — the same sandbox with `pacman` and
  `sudo` stubbed. `setup-arch.sh` reads `$DEVBOX_OS_RELEASE` instead of `/etc/os-release`
  when it is set, which exists for one reason: CI runs on Ubuntu and still has to
  exercise the distribution guard.

## History

| Work item | What changed                                                                                                                                                                                                                                                                                                                                            | Links                                                                                      |
|-----------|---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|--------------------------------------------------------------------------------------------|
| issue-2   | Introduced `scripts/setup.sh`: installs nvm/node/npm/bun/python3/uv, idempotent, `--dry-run`/`--only`, root refusal, pinned HTTPS-only vendor installers downloaded before execution                                                                                                                                                                    | [spec](../specs/issue-2/), [issue #2](https://github.com/MadaraUchiha-314/devbox/issues/2) |
| —         | Added `scripts/setup-arch.sh`: the same contract on Arch and its derivatives, installing uv/python/nvm/bun with `sudo pacman -S --needed` and no downloads at all; node still from nvm                                                                                                                                                                  | —                                                                                          |
| —         | Merged in the provisioning gist: zsh/oh-my-zsh, wget, build tools, yarn, pnpm, the-loop (CLI + plugin), poetry, go, gh, podman, shellcheck, ttyd, claude, cursor; dotfiles, managed `~/.zshrc` block, login shell, `/workspace` + `clone_repo`, startup commands. Root is now allowed (cloud containers) and system steps escalate through `maybe_sudo` | —                                                                                          |
| —         | Claude Code's temp dir moves to `~/.cache/claude-tmp` via `~/.claude/settings.json`: its scratchpads had filled the per-user quota on systemd's tmpfs `/tmp`, failing every later write (the-loop's comment delivery included) with EDQUOT                                                                                                              | —                                                                                          |
| —         | Added tmux (required: the-loop's poller exits without it, and it had been missing since the gist merge), VS Code (optional) to every script, and Homebrew as `setup-mac.sh`'s first, explicit tool                                                                                                                                                      | —                                                                                          |
| —         | Added chrome-devtools-mcp (optional): the Chrome DevTools MCP server, registered at user scope at a pinned version, in every script                                                                                                                                                                                                                     | —                                                                                          |
| —         | Added claude-plugins (caveman and ponytail, user scope) and archify (Agent Skill, user skills directory), both optional, in every script                                                                                                                                                                                                                | —                                                                                          |
| —         | Added caveman-cli (optional): caveman's `caveman` command from npm at a pinned version, linked into `~/.local/bin`, because plugin installs skip a pnpm-locked plugin's packages                                                                                                                                                                        | —                                                                                          |
