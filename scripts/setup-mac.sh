#!/usr/bin/env bash
#
# devbox setup, macOS edition — clone this laptop's settings and installations onto a
# Mac (a fresh MacBook, Apple Silicon or Intel):
#
#     brew       Homebrew (installed first when missing)
#     shell      zsh · oh-my-zsh · wget · curl · vim · build tools (Xcode CLT)
#     node       nvm · node · npm · bun · yarn · pnpm
#     python     uv · python3 (+ pip, venv) · the-loop · poetry
#     system     go · gh · podman · shellcheck · tmux · ttyd
#     agents     claude · the-loop (claude plugin) · claude plugins (caveman, ponytail) ·
#                caveman-cli · chrome-devtools-mcp · archify (skill) · codex · cursor
#     editor     vscode (VS Code; optional)
#
# and then configures it: ~/.vimrc and ~/.zshrc, a managed PATH/env block in ~/.zshrc,
# ~/workspace with the <host>/<org>/<repo> clone layout, claude's temp dir
# (~/.cache/claude-tmp), and the startup commands (claude --upgrade, cursor-agent update).
#
# Same steps, same order, same flags and same ~/.zshrc managed block as the sibling
# scripts/setup.sh. The difference is where things come from: every tool Homebrew
# carries is installed with `brew install` (codex as a cask) — one source of truth for
# what is on the box, one `brew upgrade` to move it forward. Homebrew itself is the first
# tool: installed when this Mac has none, so everything after it can use it. Only what Homebrew does not carry well (oh-my-zsh, nvm,
# poetry, claude, cursor, the-loop, and node via nvm) comes from its vendor; yarn and
# pnpm come from corepack, as in setup.sh, because Homebrew's yarn is the old Yarn 1.
#
#     scripts/setup-mac.sh --dry-run     # show the plan, change nothing
#     scripts/setup-mac.sh               # provision
#     scripts/setup-mac.sh --only uv     # one tool
#
# Run it as yourself, not with sudo: Homebrew refuses to run as root, and the few steps
# that need root (installing Homebrew, changing the login shell) ask for it themselves.
#
# Sourcing this file (`. scripts/setup-mac.sh`) defines clone_repo and the other helpers
# without provisioning anything.
#
# Written for bash 3.2 — the version macOS still ships as /bin/bash. No associative
# arrays, no mapfile, no ${var,,}.
#
# Spec: docs/specs/issue-2/  ·  siblings: scripts/setup.sh, scripts/setup-arch.sh

set -euo pipefail

# --- Packages and pins ----------------------------------------------------------------
#
# Homebrew formulae are not pinned: `brew upgrade` decides the version, like pacman does
# for setup-arch.sh. The one thing this script asserts is a floor for python3, matching
# this repo's pyproject.toml.
#
#   wget, vim, uv, go, gh, podman, shellcheck,         homebrew/core, same name
#   tmux, ttyd
#   python3                                            homebrew/core `python`
#   bun                                                the oven-sh/bun tap (bun's own)
#   codex                                              homebrew/cask `codex`
#   vscode                                             homebrew/cask `visual-studio-code`
#
# zsh and curl ship with macOS and are not replaced. nvm is not taken from Homebrew: nvm
# upstream does not support that install, so it comes from its pinned installer.
#
#   nvm       https://github.com/nvm-sh/nvm/releases
#
# the-loop's version is not set here: see THE_LOOP_VERSION below.
#
# The Homebrew, poetry, claude, cursor and oh-my-zsh installers are not versioned. node is
# deliberately unpinned (--lts).

NVM_TAG="v0.40.6"
PYTHON_MIN_MINOR=11
# chrome-devtools-mcp: https://www.npmjs.com/package/chrome-devtools-mcp
CHROME_DEVTOOLS_MCP_VERSION="1.16.0"

# Third-party Claude Code plugins, installed at user scope: <plugin>@<marketplace>=<repo>,
# where <repo> is the marketplace's GitHub owner/repo. Each plugin installs at whatever
# its repository holds; nothing here pins it. To add one, add an entry.
CLAUDE_PLUGINS="caveman@caveman=JuliusBrussee/caveman ponytail@ponytail=DietrichGebert/ponytail"

# archify is an Agent Skill, not a plugin: the vendor's `skills` CLI (pinned here) copies
# its two skills, archify and archify-pr, into Claude Code's user skills directory. The
# skills themselves come from the vendor's current release.
#   skills    https://www.npmjs.com/package/skills
#   archify   https://github.com/tt-a1i/archify
SKILLS_CLI_VERSION="1.10.1"
ARCHIFY_SOURCE="https://archify.si"
readonly CLAUDE_PLUGINS SKILLS_CLI_VERSION ARCHIFY_SOURCE

# The `caveman` command (npm @caveman-ai/cli). caveman's plugin lists it as a dependency,
# but plugin installs skip a pnpm-locked plugin's packages, and its cloud, learn, setup
# and discover skills call `caveman` from PATH. Keep this at the installed plugin's
# version: https://www.npmjs.com/package/@caveman-ai/cli
CAVEMAN_CLI_VERSION="5.1.0"
readonly CAVEMAN_CLI_VERSION

NVM_INSTALLER_URL="https://raw.githubusercontent.com/nvm-sh/nvm/${NVM_TAG}/install.sh"
HOMEBREW_INSTALLER_URL="https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh"
POETRY_INSTALLER_URL="https://install.python-poetry.org"
CLAUDE_INSTALLER_URL="https://claude.ai/install.sh"
CURSOR_INSTALLER_URL="https://cursor.com/install"
OH_MY_ZSH_INSTALLER_URL="https://raw.githubusercontent.com/ohmyzsh/ohmyzsh/master/tools/install.sh"

# Dependency order: Homebrew installs most of what follows, so it comes first. This is
# the one entry the other editions do not have: they get system packages from apt or
# pacman. nvm provides node, node brings npm; uv
# installs the-loop; poetry's installer needs python3; the-loop's claude plugin needs
# claude.
TOOLS="homebrew zsh wget curl vim build-tools oh-my-zsh nvm node npm bun yarn pnpm uv python3 the-loop poetry go gh podman shellcheck tmux ttyd claude the-loop-plugin claude-plugins caveman-cli chrome-devtools-mcp archify codex cursor vscode"

# Nice-to-haves: a failed install is reported in the summary and the run goes on, rather
# than aborting a provision that is otherwise fine.
OPTIONAL_TOOLS="yarn pnpm the-loop-plugin claude-plugins caveman-cli chrome-devtools-mcp archify codex cursor vscode"

readonly NVM_TAG PYTHON_MIN_MINOR CHROME_DEVTOOLS_MCP_VERSION
readonly NVM_INSTALLER_URL HOMEBREW_INSTALLER_URL POETRY_INSTALLER_URL
readonly CLAUDE_INSTALLER_URL CURSOR_INSTALLER_URL OH_MY_ZSH_INSTALLER_URL
readonly TOOLS OPTIONAL_TOOLS

# --- Environment ----------------------------------------------------------------------
#
# Where the vendors install to. Exported because their installers read these, and
# prepended to *this script's* PATH so a freshly installed tool can be verified — and
# used by the next tool — in the same run. Homebrew's bin is prepended by preflight,
# not here, so sourcing this file for clone_repo leaves PATH's order alone.

: "${HOME:?HOME is not set — this script installs into your home directory}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# the-loop's version is set in one place only: theLoopVersion in .the-loop/manifest.yaml,
# which /the-loop:upgrade-the-loop moves in step with the config it migrates. Empty when
# this script runs outside the repo; the-loop's latest release is installed then.
THE_LOOP_MANIFEST="${SCRIPT_DIR}/../.the-loop/manifest.yaml"
THE_LOOP_VERSION="$(sed -n 's/^theLoopVersion:[[:space:]]*"\{0,1\}\([0-9][0-9A-Za-z.+-]*\)"\{0,1\}[[:space:]]*$/\1/p' \
    "${THE_LOOP_MANIFEST}" 2>/dev/null | head -n 1 || true)"
readonly THE_LOOP_MANIFEST THE_LOOP_VERSION
ZSHRC="${HOME}/.zshrc"
VIMRC="${HOME}/.vimrc"
# Not /workspace: the macOS root filesystem is read-only.
WORKSPACE="${DEVBOX_WORKSPACE:-${HOME}/workspace}"
CLAUDE_SETTINGS="${HOME}/.claude/settings.json"
CLAUDE_TMPDIR="${HOME}/.cache/claude-tmp"
THE_LOOP_ENV="${HOME}/.the-loop/the-loop.env"

# Where Homebrew lives: /opt/homebrew on Apple Silicon, /usr/local on Intel. Overridable
# for one reason only: the test suite must not find the host's own Homebrew.
if [ -n "${DEVBOX_BREW_PREFIX:-}" ]; then
    BREW_PREFIX="${DEVBOX_BREW_PREFIX}"
elif [ "$(uname -m)" = "arm64" ]; then
    BREW_PREFIX="/opt/homebrew"
else
    BREW_PREFIX="/usr/local"
fi
readonly BREW_PREFIX

export NVM_DIR="${NVM_DIR:-${HOME}/.nvm}"
USER_PATH="${HOME}/.local/bin:${HOME}/.bun/bin:${HOME}/go/bin"
readonly USER_PATH
PATH="${USER_PATH}:${PATH}"

# Markers delimiting the block this script manages inside ~/.zshrc, so re-runs replace
# rather than duplicate. Shared with scripts/setup.sh and setup-arch.sh on purpose.
ZSHRC_BEGIN="# >>> devbox setup.sh managed block >>>"
ZSHRC_END="# <<< devbox setup.sh managed block <<<"

DRY_RUN=0
SELECTED="${TOOLS}"
SUMMARY=""
WORKDIR=""
INSTALLED_ANY=0
ZSHRC_BODY=""

# --- Output ---------------------------------------------------------------------------

log() { printf '==> %s\n' "$*"; }
ok() { printf '  ✓ %s\n' "$*"; }
warn() { printf '  ! %s\n' "$*" >&2; }

die() {
    printf 'error: %s\n' "$*" >&2
    exit 1
}

usage() {
    printf '%s\n' \
        "Usage: scripts/setup-mac.sh [--dry-run] [--only <tool>] [--help]" \
        "" \
        "Provision this Mac with: ${TOOLS}" \
        "then write ~/.vimrc, ~/.zshrc and its managed block, create ~/workspace and run the" \
        "startup commands." \
        "" \
        "  --dry-run        Print the planned action for every tool; change nothing." \
        "  --only <tool>    Act on one tool only (and refresh the ~/.zshrc block)." \
        "                   One of: ${TOOLS}" \
        "  --help           Print this usage and exit." \
        "" \
        "Exit codes: 0 success  1 runtime failure  2 usage error"
}

usage_error() {
    printf 'error: %s\n' "$*" >&2
    usage >&2
    exit 2
}

record() { SUMMARY="${SUMMARY}${1}|${2}|${3}"$'\n'; }

have() { command -v "$1" >/dev/null 2>&1; }

is_optional() {
    case " ${OPTIONAL_TOOLS} " in
        *" $1 "*) return 0 ;;
    esac
    return 1
}

# --- The privilege chokepoint ---------------------------------------------------------
#
# Every command this script runs with root privileges passes through here: today that
# is only the login shell (the Homebrew installer asks for sudo itself, and brew must
# never run as root). Nothing under $HOME ever does.

# preflight has already refused root, so this always goes through sudo.
maybe_sudo() {
    if have sudo; then
        sudo "$@"
    else
        die "need root to run: $* (no sudo on PATH)"
    fi
}

# --- Temp directory -------------------------------------------------------------------
#
# Created lazily, so --dry-run really does touch nothing. mktemp -d gives a fresh
# 0700 directory owned by this user, which is what stops a pre-planted symlink in a
# shared /tmp from being followed.

cleanup() {
    if [ -n "${WORKDIR}" ] && [ -d "${WORKDIR}" ]; then
        rm -rf "${WORKDIR}"
    fi
}

ensure_workdir() {
    if [ -z "${WORKDIR}" ]; then
        WORKDIR="$(mktemp -d)"
    fi
}

# --- The network chokepoint -----------------------------------------------------------
#
# Every byte of third-party code this script downloads passes through `fetch`, so the
# hardening lives in exactly one place:
#
#   --fail          a 404's HTML body is an error, not a shell script to execute
#   --proto         the request itself may only be HTTPS
#   --proto-redir   ...and so may every hop it is redirected through. --proto alone
#                   does NOT cover redirects; curl's default allows http there, and
#                   installer URLs can be redirectors.
#   -o then run     the download COMPLETES before anything runs, so a dropped
#                   connection cannot execute half an installer — no `curl | sh`
#   "${BASH}"       the interpreter already running this script, not whatever a
#                   poisoned PATH resolves `bash` to

# fetch <url> <name> — download into the private temp dir; prints the local path.
fetch() {
    local url="$1" name="$2" dest
    ensure_workdir
    dest="${WORKDIR}/${name}"
    log "downloading ${url}" >&2
    # Explicit `|| return`: callers run this in $(...), where bash does not carry
    # `set -e`, so a failed download would otherwise still hand back a path to run.
    curl --fail --location --proto '=https' --proto-redir '=https' --tlsv1.2 \
        --silent --show-error "${url}" -o "${dest}" >&2 || return 1
    printf '%s' "${dest}"
}

fetch_and_run() {
    local url="$1"
    shift
    local installer
    installer="$(fetch "${url}" installer.sh)" || die "download failed: ${url}"

    log "running installer from ${installer}"
    "${BASH}" "${installer}" "$@"
}

# --- System packages ------------------------------------------------------------------
#
# Every Homebrew call goes through here. A full run installs Homebrew as its first tool;
# brew_install also installs it on first use, so an --only run of any tool works on a Mac
# that has none. A --dry-run never fetches its installer. The installer asks for the sudo password itself (it creates the prefix
# directory), and installs the Xcode Command Line Tools when they are missing.

# Put Homebrew on this run's PATH in the order the ~/.zshrc block gives later shells:
# ahead of the macOS originals (so a Homebrew python3 counts as installed), behind the
# per-user directories (so the nvm node linked into ~/.local/bin wins over any Homebrew
# node, here as in a new shell).
use_homebrew_path() {
    export PATH="${USER_PATH}:${BREW_PREFIX}/bin:${BREW_PREFIX}/sbin:${PATH}"
}

ensure_homebrew() {
    have brew && return 0
    if [ -x "${BREW_PREFIX}/bin/brew" ]; then
        use_homebrew_path
        return 0
    fi
    log "Homebrew is not installed — installing it into ${BREW_PREFIX}"
    fetch_and_run "${HOMEBREW_INSTALLER_URL}"
    use_homebrew_path
    have brew || die "the Homebrew installer finished but ${BREW_PREFIX}/bin/brew is not there"
}

# brew_install <formula...>
brew_install() {
    ensure_homebrew
    log "brew install $*"
    brew install "$@" || die "brew could not install '$*' — read brew's message above, run 'brew doctor', and re-run"
}

# --- ~/.zshrc managed block -----------------------------------------------------------
#
# All PATH / env additions that tools require go through this. The block is built in
# memory (register_env, for every tool, whether or not this run installs it — so an
# --only run never drops another tool's lines), then written between the markers,
# replacing any previous copy. Re-runs never stack duplicate PATH entries, and nothing
# outside the markers is touched.

# Append a line to the managed block, skipping exact duplicates so tools that share a
# PATH entry (e.g. ~/.local/bin) don't stack it.
add_zshrc_line() {
    case $'\n'"${ZSHRC_BODY}" in
        *$'\n'"$1"$'\n'*) return 0 ;;
    esac
    ZSHRC_BODY="${ZSHRC_BODY}$1"$'\n'
}

# Add a directory to PATH for BOTH the running process and future shells.
add_path() {
    local dir="$1"
    add_zshrc_line "export PATH=\"${dir}:\$PATH\""
    case ":${PATH}:" in
        *":${dir}:"*) ;;
        *) export PATH="${dir}:${PATH}" ;;
    esac
}

write_zshrc_block() {
    touch "${ZSHRC}"
    if grep -qF "${ZSHRC_BEGIN}" "${ZSHRC}"; then
        local tmp
        tmp="$(mktemp)"
        sed "/^${ZSHRC_BEGIN}\$/,/^${ZSHRC_END}\$/d" "${ZSHRC}" >"${tmp}"
        mv "${tmp}" "${ZSHRC}"
    fi
    {
        printf '%s\n' "${ZSHRC_BEGIN}"
        printf '%s' "${ZSHRC_BODY}"
        printf '%s\n' "${ZSHRC_END}"
    } >>"${ZSHRC}"
    ok "updated ~/.zshrc managed block"
}

# Literal text for ~/.zshrc: it expands at login, not here.
# shellcheck disable=SC2016
register_env() {
    # First, so every PATH line below lands in front of Homebrew's. The Homebrew
    # installer only *suggests* this line; it writes no profile itself.
    add_zshrc_line "[ -x \"${BREW_PREFIX}/bin/brew\" ] && eval \"\$(${BREW_PREFIX}/bin/brew shellenv)\""

    # oh-my-zsh is installed with KEEP_ZSHRC=yes, so its own bootstrap lines are ours.
    add_zshrc_line 'export ZSH="$HOME/.oh-my-zsh"'
    add_zshrc_line 'ZSH_THEME="robbyrussell"'
    add_zshrc_line 'plugins=(git)'
    add_zshrc_line '[ -s "$ZSH/oh-my-zsh.sh" ] && source "$ZSH/oh-my-zsh.sh"'

    add_zshrc_line 'export NVM_DIR="$HOME/.nvm"'
    add_zshrc_line '[ -s "$NVM_DIR/nvm.sh" ] && \. "$NVM_DIR/nvm.sh"'
    add_zshrc_line '[ -s "$NVM_DIR/bash_completion" ] && \. "$NVM_DIR/bash_completion"'

    # bun itself is Homebrew's; `bun add -g` puts globals here.
    add_zshrc_line 'export BUN_INSTALL="$HOME/.bun"'
    add_path "${HOME}/.bun/bin"

    # the-loop, poetry, claude, cursor and the node symlinks all live here.
    add_path "${HOME}/.local/bin"

    # `go install` targets; go itself is Homebrew's.
    add_path "${HOME}/go/bin"
}

# --- Preflight ------------------------------------------------------------------------

preflight() {
    case "$(uname -s)" in
        Darwin) ;;
        *) die "this is the macOS edition and this machine runs $(uname -s) — use scripts/setup.sh (Debian/Ubuntu) or scripts/setup-arch.sh (Arch) instead" ;;
    esac

    case "$(uname -m)" in
        arm64 | x86_64) ;;
        *) die "unsupported architecture: $(uname -m) (supported: arm64, x86_64)" ;;
    esac

    if [ "$(id -u)" -eq 0 ]; then
        die "do not run this as root (or with sudo): Homebrew refuses to, and everything else installs into your home directory. Run it as yourself; it asks for sudo where it needs it."
    fi

    # macOS ships curl; it is how every vendor installer arrives.
    have curl || die "curl is required but was not found on PATH"

    # An existing Homebrew is used for the rest of the run (see use_homebrew_path).
    if [ -x "${BREW_PREFIX}/bin/brew" ]; then
        use_homebrew_path
    fi
}

# --- Tool registry --------------------------------------------------------------------
#
# Each tool <t> (hyphens become underscores in function names) has:
#   detect_<t>   side-effect free; true when already installed
#   version_<t>  prints the installed version (or 'unknown')
#   install_<t>  installs it; the driver re-runs detect_<t> afterwards to verify

# On PATH, or at its prefix (a fresh install is not on PATH until a new shell).
detect_homebrew() { have brew || [ -x "${BREW_PREFIX}/bin/brew" ]; }
detect_zsh() { have zsh; }
detect_wget() { have wget; }
detect_curl() { have curl; }
detect_vim() { have vim; }
# Without the Command Line Tools, /usr/bin/cc, make and git still exist — as shims that
# pop up an install dialog — so ask xcode-select where the tools are, too.
detect_build_tools() { xcode-select -p >/dev/null 2>&1 && have cc && have make && have git; }
detect_oh_my_zsh() { [ -d "${HOME}/.oh-my-zsh" ]; }
detect_uv() { have uv; }
detect_bun() { have bun; }
detect_node() { have node; }
detect_npm() { have npm; }
# yarn and pnpm count only where install_corepack_tool links them: npm-installed
# corepack also puts yarn/pnpm shims in nvm's bin, which interactive shells see but
# non-interactive ones (hooks, cron, ssh commands) do not.
detect_yarn() { [ -x "${HOME}/.local/bin/yarn" ]; }
detect_pnpm() { [ -x "${HOME}/.local/bin/pnpm" ]; }
detect_poetry() { have poetry; }
detect_go() { have go; }
detect_gh() { have gh; }
detect_podman() { have podman; }
detect_shellcheck() { have shellcheck; }
detect_tmux() { have tmux; }
detect_ttyd() { have ttyd; }
detect_claude() { have claude; }
detect_cursor() { have cursor-agent; }
detect_codex() { have codex; }
detect_vscode() { have code; }

# nvm is a shell function, not a binary — it is never on PATH, so look for its script.
detect_nvm() { [ -s "${NVM_DIR}/nvm.sh" ]; }

# macOS ships an Xcode /usr/bin/python3 (3.9), so "is python3 on PATH" is not the
# question. The floor matches this repo's pyproject.toml.
detect_python3() {
    have python3 || return 1

    local reported major rest minor
    reported="$(python3 -V 2>&1)" || return 1
    reported="${reported#Python }"
    major="${reported%%.*}"
    rest="${reported#*.}"
    minor="${rest%%.*}"

    case "${major}" in '' | *[!0-9]*) return 1 ;; esac
    case "${minor}" in '' | *[!0-9]*) return 1 ;; esac

    if [ "${major}" -gt 3 ]; then
        return 0
    fi
    [ "${major}" -eq 3 ] && [ "${minor}" -ge "${PYTHON_MIN_MINOR}" ]
}

# The pin is checked against the uv tool venv's receipt, where the requested specifier
# is recorded — so a box on another version counts as "not installed" and is moved to
# the pin.
detect_the_loop() {
    have the-loop && have uv || return 1
    [ -n "${THE_LOOP_VERSION}" ] || return 0
    local receipt
    receipt="$(uv tool dir 2>/dev/null)/the-loopy-one/uv-receipt.toml"
    grep -q "name = \"the-loopy-one\", specifier = \"==${THE_LOOP_VERSION}\"" "${receipt}" 2>/dev/null
}

# Registered at the pinned version: a box on another version counts as missing, and is
# re-registered at the pin.
detect_chrome_devtools_mcp() {
    grep -qF "chrome-devtools-mcp@${CHROME_DEVTOOLS_MCP_VERSION}" "${HOME}/.claude.json" 2>/dev/null
}

# Every plugin in CLAUDE_PLUGINS is installed (the installed-plugins registry names it).
detect_claude_plugins() {
    local entry
    for entry in ${CLAUDE_PLUGINS}; do
        grep -qF "\"${entry%%=*}\"" "${HOME}/.claude/plugins/installed_plugins.json" 2>/dev/null || return 1
    done
}

# Linked into ~/.local/bin, at the pinned version: the link points at npm's global bin,
# and the package's manifest sits beside it under lib/node_modules.
detect_caveman_cli() {
    local link="${HOME}/.local/bin/caveman" target
    [ -x "${link}" ] || return 1
    target="$(readlink "${link}")" || return 1
    grep -qF "\"version\": \"${CAVEMAN_CLI_VERSION}\"" \
        "$(dirname "${target}")/../lib/node_modules/@caveman-ai/cli/package.json" 2>/dev/null
}

# Where the skills CLI puts a global Claude Code skill: $CLAUDE_CONFIG_DIR, else ~/.claude.
claude_skills_dir() { printf '%s/skills' "${CLAUDE_CONFIG_DIR:-${HOME}/.claude}"; }

detect_archify() {
    [ -f "$(claude_skills_dir)/archify/SKILL.md" ] && [ -f "$(claude_skills_dir)/archify-pr/SKILL.md" ]
}

detect_the_loop_plugin() {
    grep -qF '"the-loop@the-loop"' "${HOME}/.claude/plugins/installed_plugins.json" 2>/dev/null
}

# The first dotted version number a tool prints, so the summary column holds a version
# rather than a banner.
version_of() {
    local reported
    reported="$("$@" 2>/dev/null | grep -oE '[0-9]+(\.[0-9]+)+' | head -n 1)" || true
    printf '%s' "${reported:-unknown}"
}

version_homebrew() {
    if have brew; then
        version_of brew --version
    else
        version_of "${BREW_PREFIX}/bin/brew" --version
    fi
}
version_zsh() { version_of zsh --version; }
version_wget() { version_of wget --version; }
version_curl() { version_of curl --version; }
version_vim() { version_of vim --version; }
version_build_tools() { version_of cc --version; }
version_oh_my_zsh() { printf 'installed'; }
version_bun() { bun --version 2>/dev/null || printf 'unknown'; }
version_node() { node -v 2>/dev/null || printf 'unknown'; }
version_npm() { npm -v 2>/dev/null || printf 'unknown'; }
version_yarn() { yarn --version 2>/dev/null || printf 'unknown'; }
version_pnpm() { pnpm --version 2>/dev/null || printf 'unknown'; }
version_the_loop() { version_of the-loop --version; }
version_the_loop_plugin() { printf 'user scope'; }
version_claude_plugins() {
    local entry names=""
    for entry in ${CLAUDE_PLUGINS}; do
        names="${names:+${names}, }${entry%%@*}"
    done
    printf '%s' "${names}"
}
version_caveman_cli() { printf '%s' "${CAVEMAN_CLI_VERSION}"; }
# The skill's own frontmatter carries no version, so report where it lives.
version_archify() { printf 'user skills'; }
version_chrome_devtools_mcp() { printf '%s' "${CHROME_DEVTOOLS_MCP_VERSION}"; }
version_poetry() { version_of poetry --version; }
# Never `go version`: any go command writes telemetry under ~/.config/go, and detection
# must leave the disk alone. Homebrew knows the version it installed.
version_go() {
    if have brew; then
        version_of brew list --versions go
    else
        printf 'installed'
    fi
}
version_gh() { version_of gh --version; }
version_podman() { version_of podman --version; }
version_shellcheck() { version_of shellcheck --version; }
version_tmux() { version_of tmux -V; }
version_ttyd() { version_of ttyd --version; }
version_claude() { version_of claude --version; }
version_cursor() { version_of cursor-agent --version; }
version_codex() { version_of codex --version; }
# `code --version` prints the version, then the commit and the architecture.
version_vscode() { version_of code --version; }

# `uv --version` prints "uv 0.12.0", and older builds append a commit and date —
# report just the number, like every other tool.
version_uv() {
    local reported
    reported="$(uv --version 2>/dev/null)" || {
        printf 'unknown'
        return 0
    }
    reported="${reported#uv }"
    printf '%s' "${reported%% *}"
}

# `python3 -V` prints "Python 3.13.1"; report just the number.
version_python3() {
    local reported
    reported="$(python3 -V 2>&1)" || {
        printf 'unknown'
        return 0
    }
    printf '%s' "${reported#Python }"
}

version_nvm() {
    if [ ! -s "${NVM_DIR}/nvm.sh" ]; then
        printf 'unknown'
        return 0
    fi
    # nvm.sh is not written against `set -u`; it is sourced in this subshell only.
    set +u
    # shellcheck disable=SC1091
    . "${NVM_DIR}/nvm.sh"
    set -u
    nvm --version 2>/dev/null || printf 'unknown'
}

# --- Tool registry: install -----------------------------------------------------------

# The installer asks for the sudo password itself, and installs the Xcode Command Line
# Tools when they are missing.
install_homebrew() { ensure_homebrew; }

# macOS ships zsh, curl and vim, so these normally only run on a stripped-down box.
install_zsh() { brew_install zsh; }
install_wget() { brew_install wget; }
install_curl() { brew_install curl; }
install_vim() { brew_install vim; }

# The Command Line Tools install through a macOS dialog this script cannot drive: start
# it, then stop, so nothing below builds against a half-installed toolchain.
install_build_tools() {
    xcode-select --install >/dev/null 2>&1 || true
    die "build tools (cc, make, git) are missing — finish the 'Command Line Developer Tools' installer that just opened (or run 'xcode-select --install'), then re-run"
}

# The upstream installer, run bare, is interactive and would overwrite the ~/.zshrc this
# script manages, so it is driven non-interactively:
#   RUNZSH=no       don't drop into a zsh subshell when done
#   KEEP_ZSHRC=yes  don't touch/replace ~/.zshrc (register_env adds its bootstrap lines)
#   CHSH=no         set_login_shell changes the login shell, idempotently
install_oh_my_zsh() {
    RUNZSH=no KEEP_ZSHRC=yes CHSH=no fetch_and_run "${OH_MY_ZSH_INSTALLER_URL}"
}

# PROFILE=/dev/null: the nvm lines live in the managed ~/.zshrc block, not wherever the
# nvm installer would append its own.
install_nvm() { PROFILE=/dev/null fetch_and_run "${NVM_INSTALLER_URL}"; }

install_node() {
    detect_nvm || die "cannot install node: nvm is not available at ${NVM_DIR} (it is node's installer)"
    log "installing the current Node.js LTS via nvm"
    set +u
    # shellcheck disable=SC1091
    . "${NVM_DIR}/nvm.sh"
    nvm install --lts
    nvm alias default 'lts/*'

    # nvm only loads in interactive zsh; non-interactive shells (Claude Code hooks, cron,
    # ssh commands) get no node. Symlink the default node into ~/.local/bin, which is on
    # the base PATH.
    local node_bin bin
    node_bin="$(dirname "$(nvm which default)")"
    set -u
    mkdir -p "${HOME}/.local/bin"
    for bin in node npm npx corepack; do
        if [ -e "${node_bin}/${bin}" ]; then
            ln -sfn "${node_bin}/${bin}" "${HOME}/.local/bin/${bin}"
        fi
    done
    ok "node symlinked into ~/.local/bin for non-interactive shells"
}

# npm has no installer of its own: every Node.js distribution bundles it. Reaching here
# means node is installed but npm is not, which is an anomaly worth reporting rather
# than papering over.
install_npm() {
    die "npm is missing even though node is installed — a Node.js distribution should bundle npm; reinstall node (nvm install --lts --reinstall-packages-from=current)"
}

install_bun() { brew_install oven-sh/bun/bun; }

# yarn & pnpm via corepack, as in setup.sh, so every box gets the same majors (Homebrew's
# `yarn` is Yarn 1, while corepack's yarn@stable is the current major). Node bundled
# corepack up to 24; from 25 on it does not, so on a current LTS it is installed once
# with npm and linked into ~/.local/bin, next to the node symlinks, so later shells and
# --only runs find it.
# npm_install_global <package> <bin> — npm's global bin is nvm's, which only interactive
# shells put on PATH, so the binary is also linked into ~/.local/bin.
npm_install_global() {
    have npm || die "cannot install $1: npm is not available"
    npm install -g "$1"
    local prefix
    prefix="$(npm prefix -g)" || die "cannot find npm's global prefix"
    [ -x "${prefix}/bin/$2" ] || die "npm installed $1, but ${prefix}/bin/$2 is not there"
    mkdir -p "${HOME}/.local/bin"
    ln -sfn "${prefix}/bin/$2" "${HOME}/.local/bin/$2"
}

ensure_corepack() {
    have corepack && return 0
    have npm || die "cannot install corepack: npm is not available"
    log "corepack is not bundled with this node — installing it with npm"
    npm install -g corepack
    local prefix
    prefix="$(npm prefix -g)" || die "cannot find npm's global prefix"
    [ -x "${prefix}/bin/corepack" ] || die "npm installed corepack, but ${prefix}/bin/corepack is not there"
    mkdir -p "${HOME}/.local/bin"
    ln -sfn "${prefix}/bin/corepack" "${HOME}/.local/bin/corepack"
}

install_corepack_tool() {
    ensure_corepack
    corepack enable --install-directory "${HOME}/.local/bin" "$1"
    corepack prepare "$2" --activate
}

install_yarn() { install_corepack_tool yarn yarn@stable; }
install_pnpm() { install_corepack_tool pnpm pnpm@latest; }

install_uv() { brew_install uv; }

# Homebrew's `python` is its current python3, with pip and venv, linked as `python3` in
# ${BREW_PREFIX}/bin — ahead of the macOS /usr/bin/python3 on PATH.
install_python3() { brew_install python; }

# the-loop CLI (gh-webhook/poll/sessions/events), PyPI package `the-loopy-one`, as a uv
# tool. uv brings its own CPython, so this works even with no system python.
# --reinstall self-heals an orphaned venv (e.g. after a `brew upgrade` that moves python).
install_the_loop() {
    detect_uv || die "cannot install the-loop: uv is not available (it is the-loop's installer)"
    local spec="the-loopy-one"
    if [ -n "${THE_LOOP_VERSION}" ]; then
        spec="${spec}==${THE_LOOP_VERSION}"
    else
        warn "no theLoopVersion in ${THE_LOOP_MANIFEST}; installing the latest the-loop"
    fi
    uv tool install "${spec}" --reinstall
}

install_poetry() {
    detect_python3 || die "cannot install poetry: python3 is not available (it runs poetry's installer)"
    local installer
    installer="$(fetch "${POETRY_INSTALLER_URL}" install-poetry.py)" || die "download failed"
    python3 "${installer}"
}

install_go() { brew_install go; }
install_gh() { brew_install gh; }

# On macOS podman runs containers in a VM: `podman machine init` once, after this.
install_podman() { brew_install podman; }

# Lints scripts/*.sh per CLAUDE.md.
install_shellcheck() { brew_install shellcheck; }

# tmux — the-loop's only session runner: its poller will not start without it.
install_tmux() { brew_install tmux; }

# ttyd — share a terminal over the web.
install_ttyd() { brew_install ttyd; }

install_claude() { fetch_and_run "${CLAUDE_INSTALLER_URL}"; }

# the-loop Claude Code PLUGIN (skills/hooks), distinct from the CLI above. User scope,
# so every claude session on this box loads it — including the tmux sessions the poller
# spawns from any cwd. `marketplace add` is a no-op when the marketplace is known.
install_the_loop_plugin() {
    have claude || die "cannot install the-loop plugin: claude is not available"
    claude plugin marketplace add MadaraUchiha-314/the-loop >/dev/null 2>&1 || true
    claude plugin install the-loop@the-loop --scope user
}

# Third-party plugins (CLAUDE_PLUGINS), at user scope so every claude session on this box
# loads them, like the-loop's plugin above. Each one already installed is left alone;
# `marketplace add` is a no-op when the marketplace is known.
install_claude_plugins() {
    have claude || die "cannot install claude plugins: claude is not available"
    local entry id repo failed=""
    for entry in ${CLAUDE_PLUGINS}; do
        id="${entry%%=*}"
        repo="${entry#*=}"
        if grep -qF "\"${id}\"" "${HOME}/.claude/plugins/installed_plugins.json" 2>/dev/null; then
            continue
        fi
        claude plugin marketplace add "${repo}" >/dev/null 2>&1 || true
        claude plugin install "${id}" --scope user || failed="${failed} ${id}"
    done
    [ -z "${failed}" ] || die "could not install claude plugins:${failed}"
}

# caveman's command-line tool, from npm at the pin and linked into ~/.local/bin, so hooks,
# the-loop's sessions and other non-interactive shells find it too.
install_caveman_cli() { npm_install_global "@caveman-ai/cli@${CAVEMAN_CLI_VERSION}" caveman; }

# archify's skills, copied (not symlinked) into the user skills directory for Claude Code
# alone, with the install the vendor documents for an unattended run.
install_archify() {
    have npx || die "cannot install archify: npx (node) is not available"
    npx -y "skills@${SKILLS_CLI_VERSION}" add "${ARCHIFY_SOURCE}" \
        --skill archify --skill archify-pr --agent claude-code --global --copy --yes
}

# Chrome DevTools MCP server, registered for every claude session on this box (user
# scope). npx fetches the pinned package when a session first starts the server; it
# drives a Chrome or Chromium that is already installed and does not install one.
# Removing first replaces a registration at another version.
install_chrome_devtools_mcp() {
    have claude || die "cannot register chrome-devtools-mcp: claude is not available"
    have npx || die "cannot register chrome-devtools-mcp: npx (node) is not available"
    claude mcp remove --scope user chrome-devtools >/dev/null 2>&1 || true
    claude mcp add --scope user chrome-devtools -- npx -y "chrome-devtools-mcp@${CHROME_DEVTOOLS_MCP_VERSION}"
}

# OpenAI's Codex CLI. Homebrew ships it as a cask (a prebuilt binary), not a formula.
install_codex() { brew_install --cask codex; }

install_cursor() { fetch_and_run "${CURSOR_INSTALLER_URL}"; }

# VS Code, as a cask; the cask also links the `code` command into Homebrew's bin.
install_vscode() { brew_install --cask visual-studio-code; }

# --- Configuration --------------------------------------------------------------------

write_dotfiles() {
    log "dotfiles"
    cat >"${VIMRC}" <<'EOF'
set nu
sy on
EOF
    ok "wrote ~/.vimrc"

    # The managed block (PATH/env) is appended separately by write_zshrc_block. Written
    # before oh-my-zsh is installed, so its installer finds a ~/.zshrc to keep.
    if [ ! -f "${ZSHRC}" ]; then
        cat >"${ZSHRC}" <<'EOF'
# ~/.zshrc — generated by devbox setup.sh
export EDITOR=vim
setopt AUTO_CD
HISTSIZE=10000
SAVEHIST=10000
HISTFILE="$HOME/.zsh_history"
EOF
        ok "created ~/.zshrc"
    else
        ok "\$HOME/.zshrc exists; managed block will be refreshed"
    fi
}

login_shell() {
    if have dscl; then
        dscl . -read "/Users/$(id -un)" UserShell 2>/dev/null | cut -d' ' -f2
    fi
}

set_login_shell() {
    local zsh_bin
    zsh_bin="$(command -v zsh || true)"
    if [ -z "${zsh_bin}" ]; then
        warn "zsh not found; login shell unchanged"
    elif [ "$(login_shell)" = "${zsh_bin}" ]; then
        ok "login shell is already ${zsh_bin}"
    elif maybe_sudo chsh -s "${zsh_bin}" "$(id -un)"; then
        ok "login shell set to ${zsh_bin}"
    else
        warn "could not change login shell; run: chsh -s ${zsh_bin}"
    fi
}

# Repos are cloned as ~/workspace/<git-host>/<org>/<repo> (see clone_repo).
setup_workspace() {
    log "workspace"
    if [ -d "${WORKSPACE}" ]; then
        ok "${WORKSPACE} exists"
    elif mkdir -p "${WORKSPACE}"; then
        ok "created ${WORKSPACE}"
    else
        # e.g. DEVBOX_WORKSPACE=/workspace: the macOS root filesystem is read-only.
        warn "could not create ${WORKSPACE}; skipping the workspace steps"
        return 0
    fi

    # Pre-trust the workspace for Claude Code so headless the-loop spawns don't stall
    # on the workspace-trust dialog.
    local seeder="${SCRIPT_DIR}/seed-claude-trust.py"
    if [ ! -f "${seeder}" ]; then
        warn "${seeder} not found; skipping claude trust seed for ${WORKSPACE}"
    elif ! have python3; then
        warn "python3 missing; skipping claude trust seed for ${WORKSPACE}"
    elif python3 "${seeder}" "${WORKSPACE}"; then
        ok "trusted ${WORKSPACE} for claude"
    else
        warn "could not seed claude trust"
    fi
}

# the-loop's CLI loads ~/.the-loop/the-loop.env (its credentials) on every run and
# complains when the file is missing. It is created empty and private (umask 077: it
# will hold tokens); an existing file is never touched, so a re-run keeps its secrets.
create_the_loop_env() {
    if [ -e "${THE_LOOP_ENV}" ]; then
        ok "${THE_LOOP_ENV} exists"
    elif (umask 077 && mkdir -p "$(dirname "${THE_LOOP_ENV}")" && touch "${THE_LOOP_ENV}"); then
        ok "created ${THE_LOOP_ENV}"
    else
        warn "could not create ${THE_LOOP_ENV}"
    fi
}

# Claude Code keeps per-session scratchpads (often hundreds of MB of node_modules) under
# its temp dir, /tmp by default. Where /tmp is a RAM-backed tmpfs with a per-user quota
# (systemd's default), a few long sessions fill it and every later write fails with
# EDQUOT — the-loop's comment delivery included. Point it at disk, through the user
# settings so every claude process sees it however it was launched. A value the
# operator already set is kept.
configure_claude_tmpdir() {
    if ! have python3; then
        warn "python3 missing; skipping the claude temp dir setting"
        return 0
    fi
    local effective
    if effective="$(python3 - "${CLAUDE_SETTINGS}" "${CLAUDE_TMPDIR}" <<'EOF'
import json, sys
from pathlib import Path

path, tmpdir = Path(sys.argv[1]), sys.argv[2]
settings = json.loads(path.read_text()) if path.exists() else {}
env = settings.setdefault("env", {})
if not env.get("CLAUDE_CODE_TMPDIR"):
    env["CLAUDE_CODE_TMPDIR"] = tmpdir
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(settings, indent=2) + "\n")
print(env["CLAUDE_CODE_TMPDIR"])
EOF
    )" && mkdir -p "${effective}"; then
        ok "claude temp dir is ${effective}"
    else
        warn "could not set the claude temp dir in ${CLAUDE_SETTINGS}"
    fi
}

# clone_repo <repo-url>
#   Parses host/org/repo from an https or ssh git URL and clones into
#   ~/workspace/<host>/<org>/<repo>. Skips if the repo already exists.
clone_repo() {
    local url="$1" host org repo path rest stripped
    case "${url}" in
        git@*) # git@host:org/repo(.git)
            host="${url#git@}"
            host="${host%%:*}"
            rest="${url#*:}"
            org="${rest%%/*}"
            repo="${rest#*/}"
            repo="${repo%.git}"
            ;;
        http*://*) # https URL: host/org/repo(.git)
            stripped="${url#*://}"
            host="${stripped%%/*}"
            rest="${stripped#*/}"
            org="${rest%%/*}"
            repo="${rest#"${org}"/}"
            repo="${repo%.git}"
            repo="${repo%%/*}"
            ;;
        *)
            warn "unrecognized git URL: ${url}"
            return 1
            ;;
    esac
    path="${WORKSPACE}/${host}/${org}/${repo}"
    if [ -d "${path}/.git" ]; then
        ok "${host}/${org}/${repo} already cloned"
        return 0
    fi
    log "cloning ${host}/${org}/${repo}"
    mkdir -p "${WORKSPACE}/${host}/${org}"
    git clone "${url}" "${path}" && ok "cloned into ${path}"
}

run_startup_commands() {
    log "startup commands"
    if have claude; then
        if claude --upgrade >/dev/null 2>&1; then ok "claude --upgrade"; else warn "claude --upgrade failed"; fi
    fi
    if have cursor-agent; then
        if cursor-agent update >/dev/null 2>&1; then ok "cursor-agent update"; else warn "cursor-agent update failed"; fi
    fi
}

# --- Driver ---------------------------------------------------------------------------

validate_tool() {
    local candidate="$1" known
    for known in ${TOOLS}; do
        if [ "${candidate}" = "${known}" ]; then
            return 0
        fi
    done
    usage_error "unknown tool: ${candidate} (expected one of: ${TOOLS})"
}

parse_args() {
    while [ $# -gt 0 ]; do
        case "$1" in
            --dry-run) DRY_RUN=1 ;;
            --only)
                [ $# -ge 2 ] || usage_error "--only requires a tool name"
                validate_tool "$2"
                SELECTED="$2"
                shift
                ;;
            -h | --help)
                usage
                exit 0
                ;;
            *) usage_error "unknown argument: $1" ;;
        esac
        shift
    done
}

provision() {
    local tool fn
    for tool in ${SELECTED}; do
        fn="${tool//-/_}"
        if "detect_${fn}"; then
            record "${tool}" "$("version_${fn}")" "already present"
            log "${tool}: already present"
            continue
        fi

        if [ "${DRY_RUN}" -eq 1 ]; then
            record "${tool}" "-" "planned"
            log "${tool}: not found — would install"
            continue
        fi

        log "${tool}: not found — installing"
        if is_optional "${tool}"; then
            # A subshell, so an optional tool's die() reports instead of aborting.
            if ! ("install_${fn}") || ! "detect_${fn}"; then
                warn "${tool}: install failed (optional — continuing)"
                record "${tool}" "-" "failed (optional)"
                continue
            fi
        else
            "install_${fn}"
            if ! "detect_${fn}"; then
                die "${tool}: installation reported success but ${tool} is still not available"
            fi
        fi
        record "${tool}" "$("version_${fn}")" "installed"
        INSTALLED_ANY=1
    done
}

configure() {
    if [ "${DRY_RUN}" -eq 1 ]; then
        log "would write ~/.vimrc, ~/.zshrc and its managed block, set the login shell, create ${WORKSPACE}, point claude's temp dir at ${CLAUDE_TMPDIR}, create ${THE_LOOP_ENV} and run the startup commands"
        return 0
    fi
    write_zshrc_block
    # An --only run installs one tool; the box-wide steps are for a full provision.
    if [ "${SELECTED}" = "${TOOLS}" ]; then
        set_login_shell
        setup_workspace
        configure_claude_tmpdir
        create_the_loop_env
        run_startup_commands
    fi
}

print_summary() {
    printf '\n%-20s %-32s %s\n' "TOOL" "VERSION" "STATUS"
    printf '%s' "${SUMMARY}" | while IFS='|' read -r tool version status; do
        [ -n "${tool}" ] || continue
        printf '%-20s %-32s %s\n' "${tool}" "${version}" "${status}"
    done
}

print_next_steps() {
    if [ "${DRY_RUN}" -eq 1 ]; then
        printf '\n%s\n' "Dry run — nothing was downloaded, installed or written."
        return 0
    fi
    # Only ask for a new shell when there is actually something new to pick up:
    # a re-run on a provisioned box should say so, not hand out busywork.
    if [ "${INSTALLED_ANY}" -eq 0 ]; then
        printf '\n%s\n' "Nothing to do — this box is already provisioned."
        return 0
    fi
    printf '\n%s\n%s\n%s\n%s\n' \
        "Open a new shell so the freshly installed tools are on your PATH:" \
        "    exec zsh -l" \
        "Clone repos with:  . scripts/setup-mac.sh && clone_repo <git-url>" \
        "Containers on macOS run in a VM, once:  podman machine init && podman machine start"
}

main() {
    parse_args "$@"
    preflight
    trap cleanup EXIT
    register_env
    if [ "${DRY_RUN}" -eq 0 ]; then
        write_dotfiles
    fi
    provision
    configure
    print_summary
    print_next_steps
}

# Run main only when executed, not when sourced — sourcing exposes clone_repo and the
# other helpers to the calling shell without provisioning anything.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    main "$@"
fi
