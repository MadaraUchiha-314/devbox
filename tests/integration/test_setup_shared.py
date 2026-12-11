"""Integration tests for behaviour `scripts/setup.sh` and `scripts/setup-arch.sh` share.

Feature: beyond installing tools, both scripts configure the box the same way — a
managed block in ~/.zshrc, ~/.vimrc, the /workspace clone layout — and can be sourced
for their helpers (clone_repo) without provisioning anything.

Every scenario runs in the PATH sandbox from `conftest.py`; `/workspace` is redirected
into it through DEVBOX_WORKSPACE.
"""

from __future__ import annotations

import json
import re
import shlex
import shutil
import subprocess
from pathlib import Path

import pytest
from conftest import (
    BASH,
    CAVEMAN_CLI_VERSION,
    CHROME_DEVTOOLS_MCP_VERSION,
    REPO_ROOT,
    SKILLS_CLI_VERSION,
    THE_LOOP_VERSION,
    Sandbox,
    install_caveman_cli,
)

SETUP = REPO_ROOT / "scripts" / "setup.sh"
SETUP_ARCH = REPO_ROOT / "scripts" / "setup-arch.sh"
SETUP_MAC = REPO_ROOT / "scripts" / "setup-mac.sh"

BEGIN = "# >>> devbox setup.sh managed block >>>"

by_script = pytest.mark.parametrize(
    "script", (SETUP, SETUP_ARCH, SETUP_MAC), ids=lambda p: p.name
)


def run(sandbox: Sandbox, script: Path, *args: str) -> subprocess.CompletedProcess[str]:
    """Run any script; Arch gets a fake os-release and pacman, macOS a fake Mac."""
    env: dict[str, str] = {}
    if script == SETUP_MAC:
        fake_mac(sandbox)
    if script == SETUP_ARCH:
        os_release = sandbox.root / "os-release"
        os_release.write_text("ID=arch\n")
        env["DEVBOX_OS_RELEASE"] = str(os_release)
        sandbox.script_stub(
            "uname",
            '#!/bin/sh\ncase "$1" in -m) echo x86_64 ;; *) echo Linux ;; esac\n',
        )
        if not (sandbox.bin / "pacman").exists():
            sandbox.stub("pacman")
    return sandbox.run(*args, env=env, script=script)


def fake_mac(sandbox: Sandbox) -> None:
    """Make the sandbox look like an Apple Silicon Mac with Homebrew and the CLT."""
    sandbox.script_stub(
        "uname",
        '#!/bin/sh\ncase "$1" in -m) echo arm64 ;; *) echo Darwin ;; esac\n',
    )
    sandbox.stub("xcode-select", stdout="/Library/Developer/CommandLineTools")
    if not (sandbox.bin / "brew").exists():
        sandbox.stub("brew")


def source(
    sandbox: Sandbox, script: Path, snippet: str
) -> subprocess.CompletedProcess[str]:
    """Source `script` in the sandbox, then run `snippet` against its helpers."""
    return subprocess.run(
        [BASH, "-c", f". {shlex.quote(str(script))}\n{snippet}"],
        env={"PATH": str(sandbox.bin), "HOME": str(sandbox.home)},
        capture_output=True,
        text=True,
        timeout=60,
        check=False,
    )


def main_steps(script: Path) -> list[str]:
    body = script.read_text().split("\nmain() {\n", 1)[1].split("\n}\n", 1)[0]
    return [line.strip() for line in body.splitlines() if line.strip()]


# --------------------------------------------------------------------------------------
# Parity
# --------------------------------------------------------------------------------------


@pytest.mark.parametrize("edition", (SETUP_ARCH, SETUP_MAC), ids=lambda p: p.name)
def test_editions_provision_the_same_tools_in_the_same_order(edition: Path) -> None:
    """
    Scenario: An edition differs in where tools come from, never in which
        Given setup.sh and an edition (Arch, macOS)
        When their TOOLS lists and main() bodies are compared
        Then they are identical, except that macOS installs Homebrew first
    """
    tools = re.compile(r'^TOOLS="([^"]+)"', re.MULTILINE)
    expected = tools.findall(SETUP.read_text())[0].split()
    actual = tools.findall(edition.read_text())[0].split()
    if edition == SETUP_MAC:
        assert actual[0] == "homebrew"
        actual = actual[1:]
    assert actual == expected
    assert main_steps(SETUP) == main_steps(edition)


def code(script: Path) -> str:
    """The script without its comment lines."""
    lines = script.read_text().splitlines()
    return "\n".join(line for line in lines if not line.lstrip().startswith("#"))


def test_setup_never_calls_pacman_and_arch_never_calls_apt() -> None:
    assert "pacman" not in code(SETUP)
    assert "apt-get" in code(SETUP)
    assert not re.search(r"\b(apt-get|dpkg|brew)\b", code(SETUP_ARCH))
    assert not re.search(r"\b(apt-get|dpkg|pacman)\b", code(SETUP_MAC))


# --------------------------------------------------------------------------------------
# A full run configures the box
# --------------------------------------------------------------------------------------


@by_script
def test_full_run_writes_dotfiles_and_one_managed_block(
    sandbox: Sandbox, script: Path
) -> None:
    """
    Scenario: Re-running replaces the managed block instead of stacking it
        Given a provisioned machine whose ~/.zshrc already has the operator's own lines
        When the script is run twice
        Then ~/.vimrc is written, the operator's lines survive
        And ~/.zshrc holds exactly one managed block with each PATH entry once
    """
    sandbox.stub_all_tools()
    zshrc = sandbox.home / ".zshrc"
    zshrc.write_text("# mine\nalias ll='ls -l'\n")

    for _ in range(2):
        result = run(sandbox, script)
        assert result.returncode == 0, result.stderr

    text = zshrc.read_text()
    assert text.startswith("# mine\nalias ll='ls -l'\n")
    assert text.count(BEGIN) == 1
    assert text.count('export PATH="' + str(sandbox.home) + '/.local/bin:$PATH"') == 1
    assert "oh-my-zsh.sh" in text
    assert (sandbox.home / ".vimrc").read_text() == "set nu\nsy on\n"
    assert (sandbox.root / "workspace").is_dir()


@by_script
def test_only_run_skips_the_box_wide_steps(sandbox: Sandbox, script: Path) -> None:
    """
    Scenario: --only installs one tool and refreshes the block, nothing else
        Given a provisioned machine
        When the script is run with --only uv
        Then the managed block is written, but /workspace is not created
    """
    sandbox.stub_all_tools()
    result = run(sandbox, script, "--only", "uv")
    assert result.returncode == 0, result.stderr
    assert BEGIN in (sandbox.home / ".zshrc").read_text()
    assert not (sandbox.root / "workspace").exists()
    assert not (sandbox.home / ".claude" / "settings.json").exists()


@by_script
def test_optional_tool_failure_does_not_abort(sandbox: Sandbox, script: Path) -> None:
    """
    Scenario: A nice-to-have that fails to install is reported, not fatal
        Given a machine with no claude, so the-loop's claude plugin cannot install
        When the script is run with --only the-loop-plugin
        Then it exits zero and the summary marks the plugin as failed (optional)
    """
    result = run(sandbox, script, "--only", "the-loop-plugin")
    assert result.returncode == 0, result.stderr
    assert "failed (optional)" in result.stdout


@by_script
def test_full_run_points_claude_temp_dir_at_disk(
    sandbox: Sandbox, script: Path
) -> None:
    """
    Scenario: Claude Code's temp dir moves off the RAM-backed /tmp
        Given a provisioned machine whose ~/.claude/settings.json has other settings
        When the script is run
        Then settings.json sets env.CLAUDE_CODE_TMPDIR to ~/.cache/claude-tmp
        And that directory exists, and the other settings survive
    """
    sandbox.stub_all_tools()
    settings = sandbox.home / ".claude" / "settings.json"
    # Already accepted, so the trust seeder (a separate step) leaves the file alone.
    accepted = {"skipDangerousModePermissionPrompt": True}
    settings.write_text(json.dumps({"theme": "dark", "env": {"FOO": "1"}, **accepted}))

    result = run(sandbox, script)
    assert result.returncode == 0, result.stderr

    tmpdir = sandbox.home / ".cache" / "claude-tmp"
    assert json.loads(settings.read_text()) == {
        "theme": "dark",
        "env": {"FOO": "1", "CLAUDE_CODE_TMPDIR": str(tmpdir)},
        **accepted,
    }
    assert tmpdir.is_dir()


@by_script
def test_operator_claude_temp_dir_is_kept(sandbox: Sandbox, script: Path) -> None:
    """
    Scenario: A temp dir the operator chose is not overwritten
        Given settings.json already sets env.CLAUDE_CODE_TMPDIR
        When the script is run
        Then settings.json is unchanged and the operator's directory is created
    """
    sandbox.stub_all_tools()
    mine = sandbox.root / "scratch"
    settings = sandbox.home / ".claude" / "settings.json"
    original = json.dumps(
        {
            "env": {"CLAUDE_CODE_TMPDIR": str(mine)},
            "skipDangerousModePermissionPrompt": True,  # the trust seeder's key
        }
    )
    settings.write_text(original)

    result = run(sandbox, script)
    assert result.returncode == 0, result.stderr
    assert settings.read_text() == original
    assert mine.is_dir()
    assert not (sandbox.home / ".cache" / "claude-tmp").exists()


@by_script
def test_full_run_creates_an_empty_private_the_loop_env(
    sandbox: Sandbox, script: Path
) -> None:
    """
    Scenario: the-loop's env file exists after a full run
        Given a provisioned machine with no ~/.the-loop
        When the script is run
        Then ~/.the-loop/the-loop.env exists, empty and readable by its owner only
    """
    sandbox.stub_all_tools()
    result = run(sandbox, script)
    assert result.returncode == 0, result.stderr
    env_file = sandbox.home / ".the-loop" / "the-loop.env"
    assert env_file.read_text() == ""
    assert env_file.stat().st_mode & 0o077 == 0
    assert env_file.parent.stat().st_mode & 0o077 == 0


@by_script
def test_existing_the_loop_env_is_kept(sandbox: Sandbox, script: Path) -> None:
    """
    Scenario: A re-run never empties the operator's secrets
        Given ~/.the-loop/the-loop.env already holds a token
        When the script is run
        Then the file is unchanged
    """
    sandbox.stub_all_tools()
    env_file = sandbox.home / ".the-loop" / "the-loop.env"
    env_file.parent.mkdir()
    env_file.write_text("GH_TOKEN=secret\n")
    result = run(sandbox, script)
    assert result.returncode == 0, result.stderr
    assert env_file.read_text() == "GH_TOKEN=secret\n"


@by_script
def test_unreadable_claude_settings_are_left_alone(
    sandbox: Sandbox, script: Path
) -> None:
    """
    Scenario: settings.json that is not valid JSON is reported, never clobbered
        Given a settings.json that does not parse
        When the script is run
        Then it still exits zero, warns, and leaves the file as it was
    """
    sandbox.stub_all_tools()
    settings = sandbox.home / ".claude" / "settings.json"
    settings.write_text("{ not json")

    result = run(sandbox, script)
    assert result.returncode == 0, result.stderr
    assert "could not set the claude temp dir" in result.stderr
    assert settings.read_text() == "{ not json"


@by_script
@pytest.mark.parametrize("tool", ("yarn", "pnpm"))
def test_corepack_is_installed_when_node_no_longer_bundles_it(
    sandbox: Sandbox, script: Path, tool: str
) -> None:
    """
    Scenario: Node 25+ ships without corepack
        Given node and npm, but no corepack
        When the script is run with --only yarn (or pnpm)
        Then npm installs corepack, it is linked into ~/.local/bin
        And corepack enables the tool there
    """
    npm_log = sandbox.root / "npm.log"
    corepack_log = sandbox.root / "corepack.log"
    prefix = sandbox.root / "npm-global"
    chmod = shutil.which("chmod")  # resolved outside the sandbox, which has none
    sandbox.script_stub(
        "npm",
        "#!/bin/sh\n"
        f'printf "%s\\n" "$*" >> {npm_log}\n'
        f'if [ "$1" = prefix ]; then echo {prefix}; exit 0; fi\n'
        f"mkdir -p {prefix}/bin\n"
        f"cat > {prefix}/bin/corepack <<'EOF'\n"
        "#!/bin/sh\n"
        f'printf "%s\\n" "$*" >> {corepack_log}\n'
        f'if [ "$1" = enable ]; then printf "#!/bin/sh\\n" > "$3/$4"; {chmod} +x "$3/$4"; fi\n'
        "EOF\n"
        f"{chmod} +x {prefix}/bin/corepack\n",
    )

    result = run(sandbox, script, "--only", tool)

    assert result.returncode == 0, result.stderr
    assert "install -g corepack" in npm_log.read_text().splitlines()
    linked = sandbox.home / ".local" / "bin" / "corepack"
    assert linked.resolve() == (prefix / "bin" / "corepack").resolve()
    enable = f"enable --install-directory {sandbox.home / '.local' / 'bin'} {tool}"
    assert enable in corepack_log.read_text().splitlines()
    assert f"{tool} " in result.stdout and "installed" in result.stdout
    assert "failed (optional)" not in result.stdout


@by_script
@pytest.mark.parametrize("tool", ("yarn", "pnpm"))
def test_a_corepack_shim_on_path_does_not_count_as_installed(
    sandbox: Sandbox, script: Path, tool: str
) -> None:
    """
    Scenario: npm-installed corepack leaves yarn/pnpm shims in nvm's bin
        Given <tool> on PATH, but not linked into ~/.local/bin
        When the script is dry-run with --only <tool>
        Then it plans to install <tool>, so non-interactive shells get it too
    """
    sandbox.stub(tool, stdout="1.0.0")
    result = run(sandbox, script, "--dry-run", "--only", tool)
    assert result.returncode == 0, result.stderr
    assert f"{tool}: not found — would install" in result.stdout


@by_script
def test_the_loop_version_comes_only_from_the_manifest(script: Path) -> None:
    """
    Scenario: .the-loop/manifest.yaml is the one place the-loop's version is set
        Given the script source
        Then it names no the-loop version of its own
        And it reads theLoopVersion from .the-loop/manifest.yaml
    """
    source_text = script.read_text()
    assert THE_LOOP_VERSION not in source_text
    assert not re.search(r'(?m)^THE_LOOP_VERSION="[0-9]', source_text)
    assert "/.the-loop/manifest.yaml" in source_text
    assert "theLoopVersion" in source_text


@by_script
def test_the_loop_at_another_version_is_reinstalled(
    sandbox: Sandbox, script: Path
) -> None:
    """
    Scenario: A box on an older the-loop is moved to the manifest's version
        Given the-loop installed at a version other than the manifest's
        When the script is dry-run with --only the-loop
        Then it plans to install the-loop
    """
    sandbox.stub_all_tools()
    receipt = sandbox.root / "uv-tools" / "the-loopy-one" / "uv-receipt.toml"
    receipt.write_text(
        'requirements = [{ name = "the-loopy-one", specifier = "==0.0.1" }]\n'
    )
    result = run(sandbox, script, "--dry-run", "--only", "the-loop")
    assert result.returncode == 0, result.stderr
    assert "the-loop: not found — would install" in result.stdout


@by_script
def test_full_run_seeds_claude_trust_and_upgrades_the_agents(
    sandbox: Sandbox, script: Path
) -> None:
    """
    Scenario: A full run pre-answers claude's dialogs and updates the agent CLIs
        Given a provisioned machine
        When the script is run
        Then ~/.claude.json trusts the workspace and bypass-permissions is accepted
        And cursor-agent is updated, and no keepalive is looked for
    """
    sandbox.stub_all_tools()
    cursor_log = sandbox.root / "cursor-agent.log"
    sandbox.script_stub(
        "cursor-agent", f'#!/bin/sh\nprintf "%s\\n" "$*" >> {cursor_log}\n'
    )

    result = run(sandbox, script)

    assert result.returncode == 0, result.stderr
    workspace = str(sandbox.root / "workspace")
    config = json.loads((sandbox.home / ".claude.json").read_text())
    assert config["projects"][workspace]["hasTrustDialogAccepted"] is True
    settings = json.loads((sandbox.home / ".claude" / "settings.json").read_text())
    assert settings["skipDangerousModePermissionPrompt"] is True
    assert "update" in cursor_log.read_text().splitlines()
    assert "keepalive" not in result.stdout + result.stderr


@by_script
def test_claude_plugins_are_installed_at_user_scope(
    sandbox: Sandbox, script: Path
) -> None:
    """
    Scenario: Third-party plugins are installed for every claude session
        Given a box with claude where caveman is installed and ponytail is not
        When the script is run with --only claude-plugins
        Then only ponytail is installed, from its marketplace, at user scope
    """
    registry = sandbox.home / ".claude" / "plugins" / "installed_plugins.json"
    registry.parent.mkdir(parents=True)
    registry.write_text('{"plugins": {"caveman@caveman": []}}\n')
    installed = sandbox.root / "installed.json"
    installed.write_text(
        '{"plugins": {"caveman@caveman": [], "ponytail@ponytail": []}}\n'
    )
    log = sandbox.root / "claude.log"
    sandbox.script_stub(
        "claude",
        "#!/bin/sh\n"
        f'printf "%s\\n" "$*" >> {log}\n'
        f'if [ "$1 $2" = "plugin install" ]; then cat {installed} > {registry}; fi\n',
    )
    result = run(sandbox, script, "--only", "claude-plugins")
    assert result.returncode == 0, result.stderr
    assert log.read_text().splitlines() == [
        "plugin marketplace add DietrichGebert/ponytail",
        "plugin install ponytail@ponytail --scope user",
    ]
    assert re.search(
        r"^claude-plugins\s+caveman, ponytail\s+installed", result.stdout, re.MULTILINE
    ), result.stdout


@by_script
def test_caveman_cli_is_installed_from_npm_at_the_pin_and_linked(
    sandbox: Sandbox, script: Path
) -> None:
    """
    Scenario: caveman's command-line tool is installed where every shell finds it
        Given node and npm, but no caveman command
        When the script is run with --only caveman-cli
        Then npm installs @caveman-ai/cli at the pin, and caveman is linked into ~/.local/bin
    """
    npm_log = sandbox.root / "npm.log"
    prefix = sandbox.root / "npm-global"
    package = prefix / "lib" / "node_modules" / "@caveman-ai" / "cli"
    chmod = shutil.which("chmod")  # resolved outside the sandbox, which has none
    sandbox.script_stub(
        "npm",
        "#!/bin/sh\n"
        f'printf "%s\\n" "$*" >> {npm_log}\n'
        f'if [ "$1" = prefix ]; then echo {prefix}; exit 0; fi\n'
        f"mkdir -p {prefix}/bin {package}\n"
        f"printf '#!/bin/sh\\n' > {prefix}/bin/caveman\n"
        f"{chmod} +x {prefix}/bin/caveman\n"
        f'printf \'{{"version": "{CAVEMAN_CLI_VERSION}"}}\\n\' > {package}/package.json\n',
    )
    result = run(sandbox, script, "--only", "caveman-cli")
    assert result.returncode == 0, result.stderr
    assert f"install -g @caveman-ai/cli@{CAVEMAN_CLI_VERSION}" in (
        npm_log.read_text().splitlines()
    )
    linked = sandbox.home / ".local" / "bin" / "caveman"
    assert linked.resolve() == (prefix / "bin" / "caveman").resolve()
    assert re.search(
        rf"^caveman-cli\s+{re.escape(CAVEMAN_CLI_VERSION)}\s+installed",
        result.stdout,
        re.MULTILINE,
    ), result.stdout


@by_script
def test_caveman_cli_at_another_version_is_reinstalled(
    sandbox: Sandbox, script: Path
) -> None:
    install_caveman_cli(
        sandbox.root / "npm-global", sandbox.home / ".local" / "bin", "0.0.1"
    )
    result = run(sandbox, script, "--dry-run", "--only", "caveman-cli")
    assert result.returncode == 0, result.stderr
    assert re.search(r"^caveman-cli\s+-\s+planned", result.stdout, re.MULTILINE)


@by_script
def test_archify_skills_are_installed_for_the_user(
    sandbox: Sandbox, script: Path
) -> None:
    """
    Scenario: archify's skills go into Claude Code's user skills directory
        Given a box with npx and no archify skills
        When the script is run with --only archify
        Then the pinned skills CLI copies archify and archify-pr globally, for claude-code
    """
    log = sandbox.root / "npx.log"
    skills = sandbox.home / ".claude" / "skills"
    sandbox.script_stub(
        "npx",
        "#!/bin/sh\n"
        f'printf "%s\\n" "$*" >> {log}\n'
        f"mkdir -p {skills}/archify {skills}/archify-pr\n"
        f"touch {skills}/archify/SKILL.md {skills}/archify-pr/SKILL.md\n",
    )
    result = run(sandbox, script, "--only", "archify")
    assert result.returncode == 0, result.stderr
    assert log.read_text().splitlines() == [
        (
            f"-y skills@{SKILLS_CLI_VERSION} add https://archify.si --skill archify "
            "--skill archify-pr --agent claude-code --global --copy --yes"
        )
    ]


@by_script
def test_chrome_devtools_mcp_is_registered_at_the_pin(
    sandbox: Sandbox, script: Path
) -> None:
    """
    Scenario: The Chrome DevTools MCP server is registered for every claude session
        Given a box with claude and npx but no chrome-devtools MCP server
        When the script is run with --only chrome-devtools-mcp
        Then any older registration is removed
        And the server is added at user scope, running the pinned package through npx
    """
    log = sandbox.root / "claude.log"
    registered = sandbox.root / "registered.json"
    registered.write_text(
        '{"mcpServers": {"chrome-devtools": {"args": '
        f'["-y", "chrome-devtools-mcp@{CHROME_DEVTOOLS_MCP_VERSION}"]}}}}\n'
    )
    config = sandbox.home / ".claude.json"
    sandbox.script_stub(
        "claude",
        "#!/bin/sh\n"
        f'printf "%s\\n" "$*" >> {log}\n'
        f'if [ "$1 $2" = "mcp add" ]; then cat {registered} > {config}; fi\n',
    )
    sandbox.stub("npx")
    result = run(sandbox, script, "--only", "chrome-devtools-mcp")
    assert result.returncode == 0, result.stderr
    assert log.read_text().splitlines() == [
        "mcp remove --scope user chrome-devtools",
        (
            "mcp add --scope user chrome-devtools -- npx -y "
            f"chrome-devtools-mcp@{CHROME_DEVTOOLS_MCP_VERSION}"
        ),
    ]
    assert re.search(
        rf"^chrome-devtools-mcp\s+{re.escape(CHROME_DEVTOOLS_MCP_VERSION)}\s+installed",
        result.stdout,
        re.MULTILINE,
    ), result.stdout


@by_script
def test_chrome_devtools_mcp_at_another_version_is_re_registered(
    sandbox: Sandbox, script: Path
) -> None:
    """
    Scenario: A registration at an older version is moved to the pin
        Given a box whose chrome-devtools MCP server runs chrome-devtools-mcp@0.0.1
        When the script plans chrome-devtools-mcp
        Then it plans to register it again
    """
    (sandbox.home / ".claude.json").write_text(
        '{"mcpServers": {"chrome-devtools": {"args": ["-y", "chrome-devtools-mcp@0.0.1"]}}}\n'
    )
    result = run(sandbox, script, "--dry-run", "--only", "chrome-devtools-mcp")
    assert result.returncode == 0, result.stderr
    assert re.search(r"^chrome-devtools-mcp\s+-\s+planned", result.stdout, re.MULTILINE)


@pytest.mark.parametrize("script", (SETUP, SETUP_ARCH), ids=lambda p: p.name)
def test_codex_is_installed_from_npm_and_linked(sandbox: Sandbox, script: Path) -> None:
    """
    Scenario: On Linux, codex comes from its npm package
        Given node and npm, but no codex
        When the script is run with --only codex
        Then npm installs @openai/codex and codex is linked into ~/.local/bin
    """
    npm_log = sandbox.root / "npm.log"
    prefix = sandbox.root / "npm-global"
    chmod = shutil.which("chmod")  # resolved outside the sandbox, which has none
    sandbox.script_stub(
        "npm",
        "#!/bin/sh\n"
        f'printf "%s\\n" "$*" >> {npm_log}\n'
        f'if [ "$1" = prefix ]; then echo {prefix}; exit 0; fi\n'
        f"mkdir -p {prefix}/bin\n"
        f"printf '#!/bin/sh\\n' > {prefix}/bin/codex\n"
        f"{chmod} +x {prefix}/bin/codex\n",
    )

    result = run(sandbox, script, "--only", "codex")

    assert result.returncode == 0, result.stderr
    assert "install -g @openai/codex" in npm_log.read_text().splitlines()
    linked = sandbox.home / ".local" / "bin" / "codex"
    assert linked.resolve() == (prefix / "bin" / "codex").resolve()
    assert "failed (optional)" not in result.stdout


# --------------------------------------------------------------------------------------
# Sourcing and clone_repo
# --------------------------------------------------------------------------------------


@by_script
def test_sourcing_defines_helpers_without_provisioning(
    sandbox: Sandbox, script: Path
) -> None:
    result = source(sandbox, script, "type clone_repo >/dev/null && echo sourced")
    assert result.returncode == 0, result.stderr
    assert result.stdout == "sourced\n"
    assert list(sandbox.home.iterdir()) == []


@by_script
@pytest.mark.parametrize(
    ("url", "layout"),
    [
        ("https://github.com/acme/widget.git", "github.com/acme/widget"),
        ("https://github.com/acme/widget", "github.com/acme/widget"),
        ("git@gitlab.example.com:acme/widget.git", "gitlab.example.com/acme/widget"),
    ],
)
def test_clone_repo_uses_host_org_repo_layout(
    sandbox: Sandbox, script: Path, url: str, layout: str
) -> None:
    """
    Scenario: Repos land at /workspace/<host>/<org>/<repo>
        Given an https or ssh git URL
        When clone_repo is called
        Then git clones it into the host/org/repo path under the workspace
    """
    transcript = sandbox.root / "git.log"
    sandbox.script_stub("git", f'#!/bin/sh\nprintf "%s\\n" "$*" >> {transcript}\n')
    workspace = sandbox.root / "workspace"
    result = source(sandbox, script, f"WORKSPACE={workspace}; clone_repo {url}")
    assert result.returncode == 0, result.stderr
    assert transcript.read_text().splitlines() == [f"clone {url} {workspace / layout}"]


@by_script
def test_clone_repo_skips_an_existing_checkout(sandbox: Sandbox, script: Path) -> None:
    sandbox.stub("git", exit_code=1)
    workspace = sandbox.root / "workspace"
    (workspace / "github.com/acme/widget/.git").mkdir(parents=True)
    result = source(
        sandbox,
        script,
        f"WORKSPACE={workspace}; clone_repo https://github.com/acme/widget",
    )
    assert result.returncode == 0, result.stderr


@by_script
def test_script_passes_shellcheck(script: Path) -> None:
    """
    Scenario: The scripts stay lint-clean
        Given either script
        When shellcheck (from the shellcheck-py dev dependency) inspects it
        Then it reports nothing
    """
    shellcheck = shutil.which("shellcheck")
    assert shellcheck is not None, "shellcheck missing — run `uv sync`"
    result = subprocess.run(
        [shellcheck, str(script)], capture_output=True, text=True, check=False
    )
    assert result.returncode == 0, result.stdout
