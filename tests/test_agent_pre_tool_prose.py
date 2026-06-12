"""Issue #3992 — the agent must not persist pre-tool prose as a final answer.

When a single assistant round emits prose AND an executable tool call, the
prose precedes the real tool result, so it is *ungrounded*: the grounded answer
only arrives in a later round after the tool output is fed back. `stream_agent_loop`
used to append that pre-tool prose to `round_texts` unconditionally
(`src/agent_loop.py`), and `round_texts` is exactly what `chatRenderer.js`'s
agentic multi-bubble reconstruction replays on reload — so a guessed/fabricated
answer rendered as its own bubble right next to the real, tool-grounded answer.

The fix quarantines the visible pre-tool prose for any round that resolved to an
executable tool call, while preserving `<think>` blocks (so the thinking section
still renders on reload). Rounds with no tool call keep their prose unchanged.

These tests drive the real `stream_agent_loop` end-to-end with a mocked LLM
stream (mirroring tests/test_fenced_example_not_executed_for_native_models.py)
and assert on the `round_texts` carried in the final metrics event — the same
artifact the reporter's fake-stream probe inspected.
"""
import asyncio
import json

import src.agent_loop as al


def _collect(gen):
    async def _run():
        return [c async for c in gen]
    return asyncio.run(_run())


def _events(chunks):
    out = []
    for c in chunks:
        if c.startswith("data: ") and not c.startswith("data: [DONE]"):
            try:
                out.append(json.loads(c[6:]))
            except Exception:
                pass
    return out


def _round_texts(events):
    for e in events:
        if e.get("type") == "metrics":
            return e.get("data", {}).get("round_texts")
    return None


def _patch_common(monkeypatch, exec_calls):
    monkeypatch.setattr(al, "get_setting", lambda key, default=None: default, raising=False)
    monkeypatch.setattr(al, "get_mcp_manager", lambda: None, raising=False)
    monkeypatch.setattr(al, "estimate_tokens", lambda *a, **k: 10, raising=False)

    async def _fake_exec(block, *a, **k):
        exec_calls.append(block)
        return ("bash", {"output": "Real A and Real B", "exit_code": 0})
    monkeypatch.setattr(al, "execute_tool_block", _fake_exec, raising=False)


def _run_loop(monkeypatch, model, round1_deltas, round2_text="The real inbox has 2 emails: Real A and Real B.",
              max_rounds=3, endpoint_url="http://192.168.1.50:8000/v1"):
    """Drive stream_agent_loop: round 1 streams `round1_deltas`, round 2 (and
    later) streams a plain grounded answer with no tool call so the loop ends.
    Defaults to a non-native model/host so the fenced tool channel is active."""
    call_count = {"n": 0}

    async def _fake_stream(_candidates, messages, **kwargs):
        call_count["n"] += 1
        if call_count["n"] == 1:
            for d in round1_deltas:
                yield f'data: {json.dumps({"delta": d})}\n\n'
            yield "data: [DONE]\n\n"
        else:
            yield f'data: {json.dumps({"delta": round2_text})}\n\n'
            yield "data: [DONE]\n\n"

    monkeypatch.setattr(al, "stream_llm_with_fallback", _fake_stream, raising=False)

    gen = al.stream_agent_loop(
        endpoint_url, model,
        [{"role": "user", "content": "List my latest emails."}],
        max_rounds=max_rounds,
        relevant_tools={"bash"},
    )
    return _events(_collect(gen))


# ---------------------------------------------------------------------------
# 1. Pre-tool prose (a fabricated answer) emitted in the same round as an
#    executable tool call must NOT survive in round_texts; the later
#    tool-grounded answer must.
# ---------------------------------------------------------------------------
def test_pre_tool_prose_not_persisted_when_round_has_tool_call(monkeypatch):
    exec_calls = []
    _patch_common(monkeypatch, exec_calls)
    round1 = (
        "Here are your latest emails:\n\n"
        "| From | Subject |\n|---|---|\n| Alice | FAKE-GUESSED-ROW |\n\n"
        "```bash\necho fetch-inbox\n```"
    )
    events = _run_loop(monkeypatch, "llama-2-7b-chat", [round1])

    assert len(exec_calls) == 1, f"the fenced tool call should have executed: {exec_calls}"
    rt = _round_texts(events)
    assert rt is not None, "metrics should carry round_texts when tools ran"
    # The fabricated pre-tool answer must not be persisted in any round slot.
    assert all("FAKE-GUESSED-ROW" not in t for t in rt), rt
    # The real, tool-grounded answer survives.
    assert any("Real A and Real B" in t for t in rt), rt


# ---------------------------------------------------------------------------
# 2. <think> reasoning in a quarantined tool round is preserved (so the
#    thinking section still renders on reload), but the ungrounded prose is not.
# ---------------------------------------------------------------------------
def test_think_blocks_preserved_in_quarantined_tool_round(monkeypatch):
    exec_calls = []
    _patch_common(monkeypatch, exec_calls)
    round1 = (
        "<think>I should fetch the inbox before answering.</think>"
        "Your inbox has FAKE-GUESSED-ANSWER.\n\n"
        "```bash\necho fetch-inbox\n```"
    )
    events = _run_loop(monkeypatch, "llama-2-7b-chat", [round1])

    assert len(exec_calls) == 1, exec_calls
    rt = _round_texts(events)
    assert rt is not None and rt, rt
    first = rt[0]
    assert "I should fetch the inbox" in first, f"think block should be kept: {first!r}"
    assert "FAKE-GUESSED-ANSWER" not in first, f"ungrounded prose should be dropped: {first!r}"


# ---------------------------------------------------------------------------
# 3. A round with no tool call keeps its prose verbatim (regression): the
#    grounded answer that arrives after the tool result is preserved in full.
# ---------------------------------------------------------------------------
def test_prose_kept_in_round_without_tool_call(monkeypatch):
    exec_calls = []
    _patch_common(monkeypatch, exec_calls)
    round1 = "Let me look that up.\n\n```bash\necho fetch-inbox\n```"
    events = _run_loop(
        monkeypatch, "llama-2-7b-chat", [round1],
        round2_text="Grounded answer: KEEP-THIS-FULL-TEXT from the real result.",
    )

    assert len(exec_calls) == 1, exec_calls
    rt = _round_texts(events)
    assert rt is not None, rt
    assert any("KEEP-THIS-FULL-TEXT" in t for t in rt), rt
