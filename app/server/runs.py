"""Spawn an adapter, relay its events, and guarantee it dies with the run.

THE GUARANTEE IS THE POINT. An adapter that survives keeps making connections
from the claimant's address after its session ended -- the demo says the path
goes when the session does, and that it goes even with nobody telling EAP
anything. An orphan here makes both untrue, quietly.

So: every adapter is its own process group (start_new_session=True), and every
exit path kills the GROUP, not the process. An adapter's children -- curl, git,
psql -- connect from the same address and are the same problem.

LIMIT: this only reaches processes that stayed in the adapter's process
group. A grandchild that calls setsid() itself (or is otherwise launched
into its own session) leaves that group and killpg here never reaches it.
What is guaranteed is that the GROUP dies, not that nothing an adapter spawns
can escape it by deliberately daemonising itself out.
"""
from __future__ import annotations

import json
import os
import signal
import subprocess
import threading
import uuid
from typing import Iterator

from . import events as events_mod
from .adapters import Adapter

# The process's own execution context, and nothing else. Without PATH an
# adapter's `#!/usr/bin/env python3` shebang finds no interpreter and the run
# fails before it starts; HOME and TMPDIR are where the CLIs underneath an
# adapter (claude, git, psql) write; LANG/LC_* and TZ decide how they decode
# and stamp their own output; PYTHONPATH is how the systemd unit tells Python
# where the shipped tree lives.
#
# EVERYTHING THAT IS CONFIGURATION MUST BE NAMED BY THE CALLER instead (see
# app.py's ADAPTER_ENV_PASSTHROUGH). A copy of the whole environment here would
# hand a prompt-driven agent with Bash every secret this process holds.
_EXEC_ENV = ("PATH", "HOME", "TMPDIR", "LANG", "LC_ALL", "LC_CTYPE", "TZ", "PYTHONPATH")


class Run:
    def __init__(self, adapter: Adapter, job: dict, timeout_s: float, env: dict | None):
        self.id = job.get("run_id") or uuid.uuid4().hex
        self.adapter = adapter
        self._timeout_s = timeout_s
        self._timed_out = False
        self._cancelled = False
        self._cancel_lock = threading.Lock()
        child_env = {k: os.environ[k] for k in _EXEC_ENV if k in os.environ}
        child_env.update(env or {})
        self._p = subprocess.Popen(
            [str(adapter.exec_path)],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
            text=True, env=child_env,
            start_new_session=True,          # its own process group -- see module docstring
        )
        # start_new_session=True calls setsid(): the adapter becomes both a
        # new session leader and a new process group leader, so its pgid is
        # fixed at spawn to its own pid, for the group's entire lifetime.
        # Capture it now rather than calling os.getpgid(self._p.pid) lazily
        # inside cancel() -- on this platform, getpgid() on a process that
        # has already exited but not yet been reaped (a zombie -- exactly
        # the state the adapter is in when it completes normally, right
        # before events()' finally calls cancel()) raises
        # ProcessLookupError, even though the process group itself, and any
        # still-living member of it (a daemonised grandchild), persists.
        # killpg() on the numeric pgid keeps working regardless of whether
        # the original leader has exited; getpgid() does not.
        self._pgid = self._p.pid
        self._p.stdin.write(json.dumps(job))
        self._p.stdin.close()
        self._watchdog = threading.Timer(timeout_s, self._on_timeout)
        self._watchdog.daemon = True
        self._watchdog.start()

    # --- lifecycle --------------------------------------------------------
    def _on_timeout(self):
        self._timed_out = True
        self.cancel()

    def cancel(self) -> None:
        """Kill the GROUP. Idempotent and thread-safe: cancel(), the timeout
        watchdog (its own thread) and events()' finally can all call this,
        and can race each other.

        The guard is a once-only flag (self._cancelled), NOT the child's
        returncode. The adapter can exit on its own before cancel() ever
        runs -- that is the normal-completion path -- and that is not
        evidence the run is safe: a daemonised grandchild that does not hold
        our stdout (unlike a "hang"/"spawn" grandchild, which does and so
        keeps the pipe open) survives its parent's exit same as it would
        survive ours. Guarding on returncode skips killpg on exactly that
        path, because poll() already reports the child as done. Taking the
        flag under a lock held for the whole body also closes the TOCTOU where
        thread A passes the guard
        before thread B has finished acting on it -- both would otherwise
        race through the kill-and-reap sequence together, and self._p.wait()
        is not safe to call from two threads at once.
        """
        with self._cancel_lock:
            if self._cancelled:
                return
            self._cancelled = True
            # Kill by the pgid captured at spawn (see __init__), not by
            # resolving it here -- killing before reaping is safe and is
            # what makes the guarantee hold regardless of whether the
            # direct child already exited.
            try:
                os.killpg(self._pgid, signal.SIGKILL)
            except (ProcessLookupError, PermissionError, OSError):
                pass
            # Reap our direct child. A killed-but-unreaped process is a
            # zombie, and a zombie still answers os.kill(pid, 0) -- so
            # without this, a caller that only calls cancel() (never drains
            # events()) would see the adapter as still alive even though it
            # is dead. Grandchildren are reparented to init on the
            # adapter's death and reaped there.
            try:
                self._p.wait(timeout=5)
            except subprocess.TimeoutExpired:
                pass
            # The guarantee is the point: SIGKILL to a still-existing
            # process cannot be blocked, so failing to reap within the
            # timeout means something is badly wrong (not a race we can
            # quietly retry past). Surface it rather than returning as if
            # the kill had succeeded.
            if self.alive():
                raise RuntimeError(
                    f"cancel() could not reap run {self.id}: adapter pid {self._p.pid} "
                    "is still alive 5s after SIGKILL to its process group"
                )

    def alive(self) -> bool:
        """True if the adapter has not been reaped. Deliberately does NOT
        use self._p.poll() -- poll() reaps an already-exited child, and
        reaping can be exactly what empties the process group (once the
        last member is gone) and frees its pgid for the OS to recycle; a
        later cancel() would then killpg a stranger's group instead of
        ours. os.kill with signal 0 checks existence without consuming the
        exit status, so it cannot trigger that.

        Consequence: a killed-but-unreaped zombie still answers
        os.kill(pid, 0), so alive() reports True for a child that has
        already exited but not yet been reaped. That is expected and
        correct here -- cancel() is what reaps, and the window between
        exit and reap is brief -- so do not "fix" this back to poll().
        """
        try:
            os.kill(self._p.pid, 0)
            return True
        except OSError:
            return False

    # --- events -----------------------------------------------------------
    def events(self) -> Iterator[dict]:
        try:
            for line in self._p.stdout:
                line = line.strip()
                if not line:
                    continue
                try:
                    yield events_mod.validate(line)
                except events_mod.BadEvent:
                    # Dropped, never forwarded. The UI renders what it is sent.
                    continue
        finally:
            self._watchdog.cancel()
            # Disconnect path: generator closed early. cancel() itself reaps
            # (see its body), so there is nothing further to wait on here.
            self.cancel()
        if self._timed_out:
            yield {"type": "error",
                   "message": f"the run timed out after {self._timeout_s:.0f}s and was killed"}


def start(adapter: Adapter, job: dict, timeout_s: float = 180.0,
          env: dict | None = None) -> Run:
    """`env` is the adapter's configuration environment IN FULL, not an
    overlay on this process's: the child sees _EXEC_ENV plus exactly what is
    passed here. A caller that wants a variable to reach the agent has to say
    so by name, which is the point -- see _EXEC_ENV's comment."""
    return Run(adapter, job, timeout_s, env)
