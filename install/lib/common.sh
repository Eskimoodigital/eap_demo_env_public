#!/usr/bin/env bash
# Helpers shared by the Signal Box kit's installers - target.sh, agent-box.sh
# and doctor.sh.
#
# SOURCED, NEVER EXECUTED, AND IT SETS NO SHELL OPTIONS. A library that turned
# on errexit would silently change the behaviour of every script that sourced
# it, including the parts that check a command's status by hand; each
# installer declares its own `set` line.
#
# It is deliberately small. The kit ships standalone - a customer clones it and
# runs it, with nothing else from this organisation on the machine - so
# anything in here has to earn its place by being needed by more than one
# installer.
#
# ONE WARNING THAT HAS BITTEN BEFORE: `die` inside a command substitution exits
# the subshell, not the caller. Write `py="$(resolve_python3)" || exit 1` and
# not a bare assignment, or a missing interpreter becomes an empty string that
# travels on into a unit file.

# Progress and instructions, on stdout: this is what the operator reads, and
# several of these lines are commands they are expected to copy. printf rather
# than echo, which would swallow a line beginning with -n or -e instead of
# printing it.
say() {
  printf '%s\n' "$*"
}

die() {
  echo "ERROR: $*" >&2
  exit 1
}

#: 1 when the caller was given --dry-run. Each installer parses its own flags -
#: there is no shared parser - so the library establishes only the default and
#: the meaning: in dry run a script validates its arguments and writes every
#: file it would install, under SIGNALBOX_ROOT, and performs no install, no
#: systemctl call, no user creation and no firewall change. The real path is
#: this same code with those effects enabled; there is no second
#: implementation to keep in step, which is the point.
#:
#: 0 OR 1 AND NOTHING ELSE, refused here rather than compared later. Compared
#: arithmetically, an inherited `DRY_RUN=true` dies under `set -u` - and dies
#: halfway, after files have been written. Compared as a string it reads as
#: "not 1", so an operator who meant "change nothing" gets a real install.
#: Both are worse than refusing before anything has happened.
DRY_RUN="${DRY_RUN:-0}"
case "${DRY_RUN}" in
  0|1) ;;
  *) die "DRY_RUN must be 0 or 1, not '${DRY_RUN}'; pass --dry-run rather than setting it" ;;
esac

#: Where installed files go. "/" - the real root - is the default and the
#: normal case. A test, or an operator who wants to read what an install would
#: write before trusting it with a machine, points this at an empty directory
#: and gets the whole tree without any of the effects.
SIGNALBOX_ROOT="${SIGNALBOX_ROOT:-/}"

# Prefix an absolute installation path with SIGNALBOX_ROOT.
#
# Every path an installer WRITES goes through here. A path it puts INSIDE a
# rendered file does not: a systemd unit is read on the real host, so its
# ExecStart names /opt/..., never the directory a dry run happened to render
# into - otherwise the render is not a preview of anything.
rooted() {
  local path="${1:-}"
  [[ -n "$path" ]] || die "rooted needs a path"
  local root="${SIGNALBOX_ROOT%/}"
  printf '%s/%s\n' "$root" "${path#/}"
}

# al2023 | ubuntu | other, on stdout. Always succeeds: an unrecognised
# distribution is an answer, not an error, and target.sh runs on all three.
#
# Read from os-release under SIGNALBOX_ROOT, so a render into a prepared
# directory can be checked for either supported distribution on one machine.
# Parsed rather than sourced: the file is a list of shell assignments from a
# host we know nothing about, and sourcing it would run whatever is in it in
# the installer's own shell.
detect_os() {
  local release id="" version_id="" key value
  release="$(rooted /etc/os-release)"
  if [[ ! -r "$release" ]]; then
    echo other
    return 0
  fi
  # `|| [[ -n "$key" ]]` so that a file whose last line has no newline still
  # has that line read, which is the one a hand-edited os-release loses.
  while IFS='=' read -r key value || [[ -n "$key" ]]; do
    value="${value%\"}"; value="${value#\"}"
    value="${value%\'}"; value="${value#\'}"
    case "$key" in
      ID) id="$value" ;;
      VERSION_ID) version_id="$value" ;;
    esac
  done < "$release"
  case "${id}:${version_id}" in
    amzn:2023*) echo al2023 ;;
    ubuntu:*)   echo ubuntu ;;
    *)          echo other ;;
  esac
}

# The absolute path of this host's python3, on stdout; fails if there is none.
#
# It exists so that nothing writes /usr/bin/python3 into a unit file. On the
# distributions the kit was built against that path is right; on "any Linux"
# it is usual but not guaranteed, and a unit naming an interpreter that is not
# there fails at every start with nothing in the install's output to explain
# it. A floor on the version is the caller's business: the listener needs 3.6
# and the console needs 3.11, and this cannot know which one is asking.
resolve_python3() {
  local py
  py="$(command -v python3 2>/dev/null || true)"
  [[ -n "$py" ]] || die "no python3 on PATH; the Signal Box kit needs python3"
  # PATH may hold a relative entry, and a relative interpreter in a unit file
  # resolves against whatever directory systemd happens to start in.
  [[ "$py" == /* ]] || py="${PWD}/${py#./}"
  [[ -x "$py" ]] || die "python3 resolved to '${py}', which is not executable"
  printf '%s\n' "$py"
}
