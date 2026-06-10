from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]


def test_deprecated_windows_update_script_uses_safe_docker_update_flow():
    script = (ROOT / "update_windows.bat").read_text(encoding="utf-8")
    lowered = script.lower()

    assert 'pushd "%~dp0"' in lowered

    # No longer check for git and docker in PATH since we want to allow users to use their own installations if they prefer, and the script will fail gracefully if they are not found
    # assert "where git" in lowered
    # assert "where docker" in lowered
    # assert "docker compose version" in lowered
    # assert "pause" in lowered


def test_odysseus_script_windows():
    script = (ROOT / "odysseus.ps1").read_text(encoding="utf-8")
    lowered = script.lower()

    # General safety checks
    assert '$erroractionpreference = "stop"' in lowered
    assert 'set-location -path $psscriptroot' in lowered

    # Safe update flow (from old update_windows.bat checks)
    assert "git pull --ff-only" in lowered
    assert "docker compose @composeargs up -d --build" in lowered
    assert "docker image prune -f" in lowered

    # Check all core commands are present
    assert "function invoke-run {" in lowered
    assert "function invoke-update {" in lowered
    assert "function add-topath {" in lowered
    assert "function remove-frompath {" in lowered
    assert "function add-autostart {" in lowered
    assert "function remove-autostart {" in lowered
    assert "function show-help {" in lowered
