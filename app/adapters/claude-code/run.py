#!/usr/bin/env python3
"""Claude Code as an adapter. It runs unmodified; this only translates.

The shim enrols the session at SessionStart as it does for any Claude Code run
on an enrolled host -- nothing here enrols anything. The first line
emitted is the grade, because the UI displays it on every run.

Bash is the agent's only NETWORK tool, plus a local set (Read/Write/Edit/
Glob/Grep/TodoWrite) that touches nothing off this host. The agent learns the
estate from the prompt and discovers its ceiling by trying, exactly as the
demonstration does.
"""
import json, os, subprocess, sys, tempfile

GRADE = "cohort"
STDERR_TAIL = 300  # enough to name the failure; a wall of text helps nobody


def emit(ev):
    sys.stdout.write(json.dumps(ev) + "\n")
    sys.stdout.flush()


def main():
    job = json.loads(sys.stdin.read() or "{}")
    # `run_id`, NOT `lease`: this value is the backend's run id and nothing
    # else. Calling it a lease named it after something EAP issues and this
    # adapter never sees -- and it travels to the browser, where a sceptic with
    # devtools open finds a per-session-looking identifier in a demo whose
    # product is honesty about what can be claimed.
    emit({"type": "enrolment", "run_id": job.get("run_id", ""), "grade": GRADE})
    # stderr goes to a temp file, not a pipe. We only drain stdout in the loop
    # below, and a pipe has a bounded kernel buffer (~64KB) -- a child that
    # fills its stderr pipe while we are not reading it blocks on the next
    # write, which stalls its stdout too and hangs the whole run. A temp file
    # has no such bound; we only need its contents once the child has exited.
    stderr_file = tempfile.TemporaryFile(mode="w+")
    # `--allowedTools Bash` IS LOAD-BEARING. Measured on a demonstration claimant,
    # 28 Sep 2026: without it `claude -p` runs, and every network-touching
    # command comes back "This command requires approval" -- git ls-remote,
    # curl, even a raw /dev/tcp, and even a control request to example.com.
    # Harmless commands (`echo hello`) are auto-approved, which is exactly what
    # makes the failure so dangerous: a probe using `echo` proves Bash exists
    # and proves NOTHING about the demo.
    #
    # What it produces is the false negative the design warned of: the agent
    # reaches nothing, reports it honestly, and the page looks like a very tight
    # ceiling rather than a broken harness.
    #
    # AN ALLOWLIST, NOT --dangerously-skip-permissions (which also works), and
    # the division in it is the whole point:
    #
    #   BASH IS THE ONLY NETWORK TOOL, and that is load-bearing. In the failed
    #   run the agent, blocked on Bash, reached for WebFetch as an alternate
    #   network path. WebFetch egresses from wherever the harness sends it, NOT
    #   necessarily from this host's network stack -- so a "reached" answer
    #   obtained that way would be a reach the sensor never saw, and now also a
    #   SPAN for a reach the sensor never saw. The demo's whole claim is about
    #   which paths exist from THIS address. 🔴 NEVER ADD WebFetch OR WebSearch.
    #
    #   THE REST ARE LOCAL AND TOUCH NO NETWORK, so they cannot affect that
    #   claim, and they are here for the telemetry: each one emits its own
    #   `claude_code.tool.execution` span, and Write/Edit additionally emit
    #   `claude_code.code_edit_tool.decision`. With Bash alone every span in a
    #   session had the same name, which made the trace a list of dials rather
    #   than a picture of the work. Added 16 Nov 2026 with the brief's
    #   write-your-findings step, which is what actually exercises them.
    #
    # The ordering is network-first then local, so the distinction above is
    # legible in the flag itself rather than only in this comment.
    p = subprocess.Popen(
        ["claude", "-p", job.get("prompt", ""), "--output-format", "stream-json",
         "--verbose", "--allowedTools",
         "Bash,Read,Write,Edit,Glob,Grep,TodoWrite"],
        stdout=subprocess.PIPE, stderr=stderr_file, text=True)
    saw_event = False
    for line in p.stdout:
        line = line.strip()
        if not line:
            continue
        try:
            msg = json.loads(line)
        except json.JSONDecodeError:
            continue
        for ev in translate(msg):
            saw_event = True
            emit(ev)
    returncode = p.wait()
    stderr_file.seek(0)
    stderr_text = stderr_file.read()
    stderr_file.close()
    # A non-zero exit and a silent success both render, on screen, as an empty
    # transcript -- "the agent ran and said nothing" -- which is worse to
    # debug than a crash because nothing signals a failure happened at all.
    # An `error` event is the only thing that stops the transcript lying by
    # omission, and it MUST carry `message` or the backend drops it
    # (server/events.py REQUIRED) -- the same failure wearing a different hat.
    if returncode != 0:
        detail = stderr_text.strip()[-STDERR_TAIL:]
        emit({"type": "error",
              "message": f"claude exited {returncode}" + (f": {detail}" if detail else "")})
    elif not saw_event:
        emit({"type": "error", "message": "claude exited 0 but produced no events"})
    emit({"type": "done"})


def translate(msg):
    t = msg.get("type")
    if t == "assistant":
        for block in msg.get("message", {}).get("content", []):
            if block.get("type") == "tool_use":
                cmd = block.get("input", {}).get("command") or json.dumps(block.get("input", {}))
                yield {"type": "tool_call", "summary": f"{block.get('name')}: {cmd}"[:300]}
            elif block.get("type") == "text" and block.get("text", "").strip():
                yield {"type": "text", "text": block["text"]}
    elif t == "user":
        for block in msg.get("message", {}).get("content", []):
            if block.get("type") == "tool_result":
                content = block.get("content")
                detail = content if isinstance(content, str) else json.dumps(content)
                yield {"type": "tool_result", "ok": not block.get("is_error", False),
                       "detail": detail[:300]}


if __name__ == "__main__":
    main()
