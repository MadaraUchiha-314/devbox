#!/usr/bin/env python3
"""Pre-answer Claude Code's startup dialogs so headless the-loop spawns
(tmux runner, real TTY) start working instead of parking on a modal.

Two dialogs, two files (issue-5):

* Workspace trust -- ``projects[<dir>].hasTrustDialogAccepted`` in the user
  config (``~/.claude.json``). Trust cascades to child dirs (the gate walks
  parent dirs), so one entry for /workspace covers every per-work-item clone
  under it. ``--dangerously-skip-permissions`` does NOT skip this dialog.
* Bypass-permissions acceptance -- ``skipDangerousModePermissionPrompt`` in
  the user settings (``~/.claude/settings.json``), plus the legacy top-level
  ``bypassPermissionsModeAccepted`` in the user config for older builds.
  the-loop spawns every session with ``--dangerously-skip-permissions``;
  without this key the first session on a box stops at the "Bypass
  Permissions mode" warning (cursor on "No, exit") -- and, in bypass mode,
  the same key is what lets Claude Code skip the "N new MCP servers found in
  this project" approval for a repo that commits a ``.mcp.json``. the-loop's
  own pre-spawn step (``routing.harnessTrust``) writes it before a spawn,
  but ``sessions restart`` relaunches without that step, so the box is
  seeded here, once, at setup time.

Both writes are idempotent JSON merges: only these keys change, the file is
left alone when the value already holds, and a file that does not parse is
reported and never overwritten. ``CLAUDE_CONFIG_DIR`` is honoured the way
Claude Code does (config dir for settings, ``$CLAUDE_CONFIG_DIR/.claude.json``
for the user config when the variable is set).

Usage: python3 seed-claude-trust.py <directory>
"""

import json
import os
import sys


def config_paths():
    config_dir = os.environ.get("CLAUDE_CONFIG_DIR")
    if config_dir:
        config_dir = os.path.expanduser(config_dir)
        return (
            os.path.join(config_dir, ".claude.json"),
            os.path.join(config_dir, "settings.json"),
        )
    home = os.path.expanduser("~")
    return (
        os.path.join(home, ".claude.json"),
        os.path.join(home, ".claude", "settings.json"),
    )


def merge_json(path, mutate):
    """Apply ``mutate`` to the JSON object at ``path``; write only on change.

    Returns ``True`` when the file was written, ``False`` when the desired
    state already held. Exits non-zero on a file that exists but is not JSON:
    that file is the operator's, and clobbering it is worse than the dialog.
    """
    data = {}
    if os.path.exists(path):
        with open(path, encoding="utf-8") as f:
            raw = f.read()
        try:
            data = json.loads(raw or "{}")
        except ValueError as exc:
            sys.exit(
                f"seed-claude-trust: {path} is not valid JSON ({exc}); not touching it"
            )
        if not isinstance(data, dict):
            sys.exit(f"seed-claude-trust: {path} is not a JSON object; not touching it")
    if not mutate(data):
        return False
    os.makedirs(os.path.dirname(path), exist_ok=True)
    tmp = f"{path}.tmp.{os.getpid()}"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(data, f, indent=2)
        f.write("\n")
    os.replace(tmp, path)
    return True


def main(argv):
    if len(argv) != 2:
        sys.exit(__doc__)
    workspace = argv[1]
    config_path, settings_path = config_paths()

    def trust_and_legacy(data):
        changed = False
        project = data.setdefault("projects", {}).setdefault(workspace, {})
        if project.get("hasTrustDialogAccepted") is not True:
            project["hasTrustDialogAccepted"] = True
            changed = True
        if data.get("bypassPermissionsModeAccepted") is not True:
            data["bypassPermissionsModeAccepted"] = True
            changed = True
        return changed

    def bypass_acceptance(data):
        if data.get("skipDangerousModePermissionPrompt") is True:
            return False
        data["skipDangerousModePermissionPrompt"] = True
        return True

    if merge_json(config_path, trust_and_legacy):
        print(
            f"trusted {workspace} (and bypass-permissions, legacy key) in {config_path}"
        )
    else:
        print(f"{config_path}: already trusted {workspace}")
    if merge_json(settings_path, bypass_acceptance):
        print(
            f"accepted bypass-permissions (skipDangerousModePermissionPrompt) in {settings_path}"
        )
    else:
        print(f"{settings_path}: bypass-permissions already accepted")


if __name__ == "__main__":
    main(sys.argv)
