"""Integration tests for `scripts/setup-mac.sh`.

Feature: devbox provisioning on macOS — Homebrew installs every tool it carries, and is
itself installed on first use, instead of a vendor installer per tool.

Every scenario runs the real script inside the PATH sandbox from `conftest.py`, with
`uname`, `xcode-select` and `brew` replaced by stubs, so the suite installs nothing and
runs on a Linux CI runner too.
"""

from __future__ import annotations

import pytest
from conftest import REPO_ROOT, Sandbox

SCRIPT = REPO_ROOT / "scripts" / "setup-mac.sh"

#: Every formula the script may ask Homebrew for, and the tool each one provides.
FORMULAE = {
    "wget": "wget",
    "bun": "oven-sh/bun/bun",
    "uv": "uv",
    "python3": "python",
    "go": "go",
    "gh": "gh",
    "podman": "podman",
    "shellcheck": "shellcheck",
    "tmux": "tmux",
    "ttyd": "ttyd",
    "codex": "--cask codex",
    "vscode": "--cask visual-studio-code",
}


@pytest.fixture
def mac(sandbox: Sandbox) -> Sandbox:
    """An Apple Silicon Mac with the Command Line Tools and a Homebrew that logs calls."""
    sandbox.script_stub(
        "uname", '#!/bin/sh\ncase "$1" in -m) echo arm64 ;; *) echo Darwin ;; esac\n'
    )
    sandbox.stub("xcode-select", stdout="/Library/Developer/CommandLineTools")
    log = sandbox.root / "brew.log"
    sandbox.script_stub("brew", f'#!/bin/sh\nprintf "%s\\n" "$*" >> {log}\n')
    return sandbox


def brew_calls(sandbox: Sandbox) -> list[str]:
    log = sandbox.root / "brew.log"
    return log.read_text().splitlines() if log.exists() else []


def test_fails_closed_on_linux(sandbox: Sandbox) -> None:
    sandbox.script_stub(
        "uname", '#!/bin/sh\ncase "$1" in -m) echo x86_64 ;; *) echo Linux ;; esac\n'
    )
    result = sandbox.run("--dry-run", script=SCRIPT)
    assert result.returncode == 1
    assert "macOS edition" in result.stderr


def test_refuses_to_run_as_root(mac: Sandbox) -> None:
    """
    Scenario: Homebrew refuses root, so the script does too — before touching anything
        Given a Mac where the script is run with sudo
        When it starts
        Then it exits 1 and says to run it as yourself
    """
    mac.stub("id", stdout="0")
    result = mac.run(script=SCRIPT)
    assert result.returncode == 1
    assert "do not run this as root" in result.stderr
    assert brew_calls(mac) == []


def test_dry_run_calls_no_package_manager(mac: Sandbox) -> None:
    result = mac.run("--dry-run", script=SCRIPT)
    assert result.returncode == 0, result.stderr
    assert "would install" in result.stdout
    # Reporting the installed Homebrew's version is the only call a plan may make.
    assert [call for call in brew_calls(mac) if call != "--version"] == []
    assert mac.home_tree() == set()


@pytest.mark.parametrize(("tool", "formula"), sorted(FORMULAE.items()))
def test_each_tool_maps_to_its_formula(mac: Sandbox, tool: str, formula: str) -> None:
    """
    Scenario: A missing tool is installed with `brew install <formula>`
        Given a Mac without <tool>, and the dependencies an install needs
        When the script is run with --only <tool>
        Then Homebrew is asked for exactly <formula>
    """
    result = mac.run("--only", tool, script=SCRIPT)
    # The brew stub installs nothing, so verification fails — or, for an optional tool,
    # is reported. Either way the request is what this test is about.
    assert f"install {formula}" in brew_calls(mac), result.stderr


def test_missing_command_line_tools_starts_their_installer(mac: Sandbox) -> None:
    """
    Scenario: The CLT install is a macOS dialog the script cannot drive
        Given a Mac without the Command Line Tools
        When the script is run with --only build-tools
        Then it starts `xcode-select --install` and stops with what to do next
    """
    log = mac.root / "xcode-select.log"
    mac.script_stub(
        "xcode-select", f'#!/bin/sh\nprintf "%s\\n" "$*" >> {log}\nexit 2\n'
    )
    result = mac.run("--only", "build-tools", script=SCRIPT)
    assert result.returncode == 1
    assert "--install" in log.read_text().splitlines()
    assert "re-run" in result.stderr


def test_homebrew_is_installed_on_first_use(sandbox: Sandbox) -> None:
    """
    Scenario: A fresh Mac with no Homebrew
        Given a Mac where brew is not installed
        When a tool Homebrew provides is installed
        Then the Homebrew installer is downloaded over HTTPS and run first
    """
    sandbox.script_stub(
        "uname", '#!/bin/sh\ncase "$1" in -m) echo arm64 ;; *) echo Darwin ;; esac\n'
    )
    log = sandbox.root / "curl.log"
    sandbox.script_stub("curl", f'#!/bin/sh\nprintf "%s\\n" "$*" >> {log}\nexit 22\n')
    result = sandbox.run("--only", "wget", script=SCRIPT)
    assert result.returncode == 1
    assert "Homebrew is not installed" in result.stdout
    assert "https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh" in (
        log.read_text()
    )


def test_managed_block_loads_homebrew_first(mac: Sandbox) -> None:
    mac.stub_all_tools()
    result = mac.run(script=SCRIPT)
    assert result.returncode == 0, result.stderr
    text = (mac.home / ".zshrc").read_text()
    block = text.split("# >>> devbox setup.sh managed block >>>\n", 1)[1]
    assert block.splitlines()[0].endswith('/bin/brew shellenv)"')


def test_homebrew_is_the_first_tool_and_is_planned_when_missing(
    sandbox: Sandbox,
) -> None:
    """
    Scenario: A fresh Mac with no Homebrew plans its install before anything else
        Given a Mac where brew is not installed
        When the script is run with --dry-run
        Then homebrew is the first tool, and it is planned rather than fetched
    """
    sandbox.script_stub(
        "uname", '#!/bin/sh\ncase "$1" in -m) echo arm64 ;; *) echo Darwin ;; esac\n'
    )
    result = sandbox.run("--dry-run", script=SCRIPT)
    assert result.returncode == 0, result.stderr
    rows = [line for line in result.stdout.splitlines() if line.endswith("planned")]
    assert rows[0].split()[0] == "homebrew", result.stdout


def test_only_homebrew_installs_homebrew(sandbox: Sandbox) -> None:
    """
    Scenario: Homebrew can be installed on its own
        Given a Mac where brew is not installed
        When the script is run with --only homebrew
        Then the Homebrew installer is downloaded over HTTPS
    """
    sandbox.script_stub(
        "uname", '#!/bin/sh\ncase "$1" in -m) echo arm64 ;; *) echo Darwin ;; esac\n'
    )
    log = sandbox.root / "curl.log"
    sandbox.script_stub("curl", f'#!/bin/sh\nprintf "%s\\n" "$*" >> {log}\nexit 22\n')
    result = sandbox.run("--only", "homebrew", script=SCRIPT)
    assert result.returncode == 1
    assert "https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh" in (
        log.read_text()
    )


def test_existing_homebrew_is_reported_with_its_version(mac: Sandbox) -> None:
    mac.script_stub("brew", '#!/bin/sh\necho "Homebrew 4.6.3"\n')
    result = mac.run("--dry-run", "--only", "homebrew", script=SCRIPT)
    assert result.returncode == 0, result.stderr
    assert "homebrew" in result.stdout and "4.6.3" in result.stdout
