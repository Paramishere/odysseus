"""Tests for server-owned companion goal runs."""

from companion.goal_runs import (
    build_continue_goal_prompt,
    build_initial_goal_prompt,
    goal_session_name,
    parse_goal_status,
)


def test_goal_status_parser_requires_line_marker():
    assert parse_goal_status("done\nGOAL_STATUS: complete") == "complete"
    assert parse_goal_status("GOAL_STATUS: continue\nmore") == "continue"
    assert parse_goal_status("notes\nGOAL_STATUS: blocked") == "blocked"
    assert parse_goal_status("This is not a marker: GOAL_STATUS: complete") is None
    assert parse_goal_status("GOAL_STATUS: maybe") is None


def test_goal_prompts_pin_autonomous_loop_contract():
    initial = build_initial_goal_prompt("  Ship TestFlight build  ")
    followup = build_continue_goal_prompt(
        goal="Ship TestFlight build",
        round=3,
        previous_status_missing=True,
    )

    assert "until it is 100% complete" in initial
    assert "Goal: Ship TestFlight build" in initial
    assert "GOAL_STATUS: complete" in initial
    assert "server goal loop turn 3" in followup
    assert "previous turn did not include" in followup
    assert "GOAL_STATUS: blocked" in followup


def test_goal_session_name_compacts_long_goals():
    title = goal_session_name("  " + ("ship " * 40))

    assert title.startswith("Goal: ship ship")
    assert len(title) <= 78
