#!/usr/bin/env bash
# What to run when the Signal Box demonstration shows nothing.
#
#   ./install/doctor.sh
#
# It is the only diagnostic in the kit and it changes nothing: no file is
# written, no unit is started, no package is installed. It can be run as an
# ordinary user, and it says so when something it wanted to read needed root
# rather than refusing to start.
#
# IT REPORTS SEVEN THINGS, ONE LINE EACH, and the sixth is the reason the
# script exists:
#
#   unit        the console's unit is installed, and systemd's view of it
#   port        something answers on the console's own port
#   credential  a model credential is PRESENT - never which value
#   claude      the CLI's version, against the floor, ON THE UNIT'S PATH
#   enrolment   EVA's enrolment paste has written its environment file
#   restart     A RESTART IS OUTSTANDING: the file is newer than the console
#   exposure    the console answers on a public address
#
# THE SIXTH CHECK, AND WHY IT IS WORTH A SCRIPT. After installing the kit the
# customer pastes an enrolment script from the EVA console. That paste writes
# /etc/eva/shim-agent.env, which this console's unit reads with
# `EnvironmentFile=-`. SYSTEMD READS AN EnvironmentFile ONLY AT UNIT START. So
# a console left running from before the paste holds no proxy and no telemetry
# configuration WHILE APPEARING COMPLETELY HEALTHY - every page renders, every
# prompt runs, and the agent's egress quietly goes direct, around the sensor,
# which is the one thing the whole demonstration exists to show. It is the
# single most likely way for a customer to reach the end of the setup and see
# nothing. So this script compares that file's modification time against the
# unit's own ActiveEnterTimestamp and says plainly, with the command, that a
# restart is outstanding.
#
# A CREDENTIAL VALUE IS NEVER PRINTED - not in a report line, not in an error,
# not in the dry run's text. Presence and which variable holds it, and nothing
# more. A diagnostic's output is the thing a customer pastes into an email.
#
# FOUR STATES, AND THE FOURTH IS WHY THE THIRD CHECK IS NOT A FAILURE ON A NEW
# BOX. `[ ok ]` passed; `[FAIL]` something that ought to be working is not;
# `[ ?? ]` an answer this host would not give up; and `[next]` A STEP OF THE
# SETUP THAT HAS NOT BEEN REACHED YET - no credential in the file the installer
# deliberately creates empty, no enrolment paste run. A recorded decision, and
# the reason for it: a tag the line itself has to call "not a fault" teaches the
# reader that `[FAIL]` does not mean broken, and `A RESTART IS OUTSTANDING` then
# arrives in the same typeface as the lines they have been told to ignore. That
# is this script's whole purpose diluted by its own classification. So a step
# not yet reached gets its own tag, and every check applies the distinction the
# same way as its neighbours.
#
# SO THE EXIT STATUS ANSWERS "IS ANYTHING BROKEN?" AND NOT "HAS SETUP
# FINISHED?" - 0 when nothing failed, 1 when something did. A `[next]` and a
# `[ ?? ]` fail nothing: off EC2 the exposure check can never be answered, and
# the two legitimate states before enrolment are states this kit's own design
# calls normal, so a correct box must be able to reach 0 in all three. The two
# questions are never carried by one code: `--require-enrolled` is the opt-in
# that makes "demo-ready" the question instead, and it promotes every
# outstanding step to a failure. What an exit status cannot say, the report
# does: the outstanding steps are re-listed in order, and the unknowns under a
# line saying an unknown is not a check that passed.
#
# AND IT SAYS WHERE THE BOX IS BEFORE IT SAYS ANYTHING ELSE. One derived line
# at the top names the checkpoint this box has reached and the next thing to
# do, because "where am I?" is a stuck customer's first question and every fact
# it needs was already gathered. That is also why the seven lines are collected
# and printed together rather than streamed: the summary of a report belongs
# above it.
#
# THE EXPOSURE CHECK CAN ONLY EVER PROVE THE BAD CASE. It asks the instance
# metadata service for a public address and probes the console's port on it. An
# answer proves the console is reachable from the internet, where it has no
# authentication at all. SILENCE PROVES NOTHING: the probe leaves this host and
# comes back through the internet gateway, so it fails on a network that will
# not hairpin even when the port is wide open. That case is reported unknown.
# The security group is the authority, and this check never claims otherwise.
#
# EVERY PATH IT READS GOES THROUGH `rooted`, so a whole box - unit, credential,
# enrolment file, `claude` - can be staged under SIGNALBOX_ROOT and the
# diagnostic exercised for real on any machine, including one with no systemd.
# --dry-run means the one thing a script that writes nothing can still be asked
# not to do: open no socket. It is refused against the real root for the same
# reason the installers refuse it there - a diagnosis with two of its seven
# checks silently not performed reads as "I looked, and it is fine".
set -euo pipefail

# No dirname: nothing here needs PATH, which matters because the commands this
# script may require are a short list - bash and python3, with systemctl and
# curl optional and their absence an answer.
case "${BASH_SOURCE[0]}" in
  */*) HERE="$(cd "${BASH_SOURCE[0]%/*}" && pwd)" ;;
  *)   HERE="$PWD" ;;
esac
# shellcheck source=lib/common.sh
. "${HERE}/lib/common.sh"

#: Everything install/agent-box.sh puts on the box, named here rather than
#: discovered: a diagnostic that searched for the console it was meant to check
#: could report a different installation's health, or none.
INSTALL_DIR="/opt/signalbox"
VENV_DIR="${INSTALL_DIR}/venv"
CONF_DIR="/etc/signalbox"
MODEL_ENV="${CONF_DIR}/model.env"
#: The file EVA's enrolment paste writes. This script reads its timestamp and
#: nothing else: not its contents, which are the paste's business, and never
#: its values, which are the paste's secrets.
PASTE_ENV="/etc/eva/shim-agent.env"
UNIT_DIR="/etc/systemd/system"
UNIT_NAME="signalbox.service"
SERVICE="signalbox"
#: The command the operator types when the sixth check fails. One constant,
#: because it appears in a report line, in the summary and in the help text.
RESTART_CMD="systemctl restart ${SERVICE}"

#: Used only when there is no unit to read them out of, and said out loud when
#: that happens: a report that quietly checked the kit's defaults on a box
#: installed with --port would be checking the wrong port.
DEFAULT_PORT=8080
DEFAULT_UNIT_PATH="${VENV_DIR}/bin:/usr/local/bin:/usr/bin:/bin"

#: THE SAME FLOOR install/agent-box.sh ENFORCES, for the same reason: below it
#: the CLI silently ignores the hooks EVA's paste installs, so the console
#: enrols nothing and no path is ever granted.
CLAUDE_CODE_MIN="2.1.302"

#: The instance metadata service, and a second's patience with it. A host that
#: is not EC2 has nothing at this address, so the timeout is the normal path
#: here rather than an error case and it must not cost a customer a minute.
IMDS_HOST="169.254.169.254"
IMDS_TIMEOUT=1
#: Long enough for a loopback connection and a listener that is busy, short
#: enough that an unroutable address does not hold the report up.
PROBE_TIMEOUT=2

USAGE="usage: ${BASH_SOURCE[0]##*/} [--dry-run] [--require-enrolled]"

#: OPT-IN, AND OPT-IN IS THE POINT. Without it the exit status answers "is
#: anything broken?", which is what a customer with a dead demonstration is
#: asking and what makes 0 reachable at every legitimate stage of the setup.
#: With it the question becomes "is this box ready to demonstrate?", so a
#: credential nobody has supplied and an enrolment nobody has pasted are
#: failures. Two different questions, never carried by one code without being
#: asked for - a watchdog or an acceptance run wants the second, and the
#: customer's first ever run wants the first.
REQUIRE_ENROLLED=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run) DRY_RUN=1; shift ;;
    --require-enrolled) REQUIRE_ENROLLED=1; shift ;;
    -h|--help) echo "${USAGE}"; exit 0 ;;
    *) die "unknown argument '$1' (${USAGE})" ;;
  esac
done

if [[ "${SIGNALBOX_ROOT}" == "/" && "${DRY_RUN}" == 1 ]]; then
  die "--dry-run makes this diagnostic skip both of its probes, so against the real root it would report five checks out of seven and read like a clean bill of health. Drop --dry-run to diagnose this host, or set SIGNALBOX_ROOT to a staged directory to exercise the script against that"
fi

# `|| exit 1` IS LOAD-BEARING on every one of these, here and below: die inside
# a command substitution exits the subshell, so a bare assignment turns a
# missing interpreter or an empty path into an empty string that travels on
# into a check that then reports something untrue.
PYTHON3="$(resolve_python3)" || exit 1

# --- The four states ----------------------------------------------------------
#
# A four-character tag so all four line up in a column and each is findable
# without matching prose: `[FAIL]` and `[next]` are substrings of nothing this
# script says in passing.
#
# `pending` COUNTS TOWARDS NEITHER FAILURES NOR UNKNOWNS, which is the whole of
# the ruling in one line - and `--require-enrolled` turns it into a failure
# here, once, rather than in each of the branches that reports one.
PASSES=0
FAILURES=0
UNKNOWNS=0
PENDINGS=0
FAILED_LINES=()
UNKNOWN_LINES=()
PENDING_LINES=()
REPORT_LINES=()

check() {   # check <ok|fail|unknown|pending> <label> <text...>
  local status="$1" label="$2"
  shift 2
  local tag
  if [[ "${status}" == "pending" && "${REQUIRE_ENROLLED}" == 1 ]]; then
    status=fail
  fi
  case "${status}" in
    ok)      tag="[ ok ]"; PASSES=$((PASSES + 1)) ;;
    fail)    tag="[FAIL]"; FAILURES=$((FAILURES + 1)); FAILED_LINES+=("${label}: $*") ;;
    unknown) tag="[ ?? ]"; UNKNOWNS=$((UNKNOWNS + 1)); UNKNOWN_LINES+=("${label}: $*") ;;
    pending) tag="[next]"; PENDINGS=$((PENDINGS + 1)); PENDING_LINES+=("${label}: $*") ;;
    *) die "check called with the status '${status}', which is not one of the four" ;;
  esac
  # COLLECTED, NOT PRINTED. The derived line that says which checkpoint this
  # box has reached is itself made of these answers, and it belongs above them.
  REPORT_LINES+=("$(printf '%s %-10s %s' "${tag}" "${label}" "$*")")
}

# --- Reading times and versions ------------------------------------------------
#
# In python because neither can be done portably in shell: `date -d` is GNU's
# and absent on some of the hosts this kit is run from, and a string compare
# reads "2.1.197" as newer than "2.1.302".

#: A file's modification time as a whole number of seconds, or nothing.
epoch_of_file() {
  "${PYTHON3}" -c '
import os, sys
try:
    print(int(os.stat(sys.argv[1]).st_mtime))
except OSError:
    raise SystemExit(1)
' "$1" 2>/dev/null
}

#: SYSTEMD RENDERS A TIMESTAMP TWO WAYS and this reads both. `--timestamp=unix`
#: gives `@1765270272` and is what is asked for; a systemd too old for that
#: option ignores it and answers `Tue 2026-12-09 10:11:12 UTC`, and a restart
#: check that gave up on the second form would be a check that silently stopped
#: checking on the older of the two distributions.
epoch_of_timestamp() {
  "${PYTHON3}" -c '
import calendar, re, sys, time
raw = sys.argv[1].strip()
if not raw or raw in ("0", "n/a"):
    raise SystemExit(1)
unix = re.fullmatch(r"@(\d+)(?:\.\d+)?", raw)
if unix:
    print(unix.group(1))
    raise SystemExit(0)
human = re.search(r"(\d{4})-(\d{2})-(\d{2}) (\d{2}):(\d{2}):(\d{2})", raw)
if not human:
    raise SystemExit(1)
year, month, day, hour, minute, second = (int(p) for p in human.groups())
parts = (year, month, day, hour, minute, second, 0, 0, -1)
zone = raw[human.end():].strip()
# Anything that is not plainly UTC is read as this host local time, which is
# what systemd printed it in.
print(int(calendar.timegm(parts) if zone in ("UTC", "GMT", "Z")
          else time.mktime(parts)))
' "$1" 2>/dev/null
}

version_at_least() {   # version_at_least <have> <floor>
  "${PYTHON3}" -c '
import sys
def parse(raw):
    out = []
    for part in raw.strip().split(".")[:3]:
        digits = "".join(c for c in part if c.isdigit())
        if not digits:
            raise ValueError(raw)
        out.append(int(digits))
    return tuple(out)
try:
    sys.exit(0 if parse(sys.argv[1]) >= parse(sys.argv[2]) else 1)
except ValueError:
    sys.exit(1)   # unreadable counts as below the floor
' "$1" "$2" >/dev/null 2>&1
}

#: Connect to a port and describe what answered, on stdout; non-zero when
#: nothing did. An HTTP line rather than a bare connection, because "a socket
#: is open" and "the console is answering" are different findings and the
#: second is the one being asked for.
probe() {   # probe <host> <port>
  "${PYTHON3}" -c '
import socket, sys
host, port, timeout = sys.argv[1], int(sys.argv[2]), float(sys.argv[3])
sock = socket.socket()
sock.settimeout(timeout)
try:
    sock.connect((host, port))
except OSError as failure:
    print(failure.strerror or type(failure).__name__)
    raise SystemExit(1)
head = ""
try:
    sock.sendall(b"GET / HTTP/1.0\r\nHost: " + host.encode() +
                 b"\r\nConnection: close\r\n\r\n")
    head = sock.recv(64).decode("latin-1", "replace")
except OSError:
    pass
finally:
    sock.close()
first = head.splitlines()[0].strip() if head.strip() else ""
print(first if first.startswith("HTTP/") else "it accepted the connection but answered no HTTP")
' "$1" "$2" "${PROBE_TIMEOUT}"
}

#: This host's public IPv4 from the instance metadata service, or nothing.
#:
#: Through curl rather than the interpreter above: asking IMDS is an HTTP
#: question, curl is on both distributions agent-box.sh supports, and when it is
#: absent this is a check that says so instead of guessing. The token request
#: first (IMDSv2, which is the default on new instances) and the plain GET as a
#: fallback for an instance that still allows v1. The answer is checked against
#: the shape of an address, which is what stops a 401 page being reported as
#: one.
imds_public_ipv4() {
  local token body
  token="$(curl -sS -m "${IMDS_TIMEOUT}" -X PUT "http://${IMDS_HOST}/latest/api/token" \
            -H 'X-aws-ec2-metadata-token-ttl-seconds: 60' 2>/dev/null || true)"
  if [[ -n "${token}" ]]; then
    body="$(curl -sS -m "${IMDS_TIMEOUT}" -H "X-aws-ec2-metadata-token: ${token}" \
             "http://${IMDS_HOST}/latest/meta-data/public-ipv4" 2>/dev/null || true)"
  else
    body="$(curl -sS -m "${IMDS_TIMEOUT}" \
             "http://${IMDS_HOST}/latest/meta-data/public-ipv4" 2>/dev/null || true)"
  fi
  body="${body%%$'\n'*}"
  body="${body%$'\r'}"
  [[ "${body}" =~ ^[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}$ ]] || return 1
  printf '%s\n' "${body}"
}

say "Signal Box doctor"
if [[ "${SIGNALBOX_ROOT}" != "/" ]]; then
  say "  reading a staged root at ${SIGNALBOX_ROOT}, not this host"
fi
say ""

# --- 1. The unit ----------------------------------------------------------------
#
# The unit file is read for three facts rather than assumed, because each one
# can differ from the kit's default on a box installed with a flag or edited by
# hand, and a check against the wrong port or the wrong PATH is worse than no
# check: the port the console was told to bind, the PATH the service will have,
# and whether it reads the paste's file at all.
UNIT_FILE="$(rooted "${UNIT_DIR}/${UNIT_NAME}")" || exit 1
PORT="${DEFAULT_PORT}"
PORT_SOURCE="the kit's default"
UNIT_PATH_VALUE="${DEFAULT_UNIT_PATH}"
UNIT_PATH_SOURCE="the kit's default"
UNIT_READS_PASTE=0
if [[ -f "${UNIT_FILE}" && -r "${UNIT_FILE}" ]]; then
  while IFS= read -r line || [[ -n "${line}" ]]; do
    case "${line}" in
      ExecStart=*)
        if [[ "${line}" =~ --port[[:space:]]+([0-9]+) ]]; then
          PORT="${BASH_REMATCH[1]}"
          PORT_SOURCE="${UNIT_DIR}/${UNIT_NAME}"
        fi ;;
      Environment=PATH=*)
        UNIT_PATH_VALUE="${line#Environment=PATH=}"
        UNIT_PATH_SOURCE="${UNIT_DIR}/${UNIT_NAME}" ;;
      "EnvironmentFile=-${PASTE_ENV}"|"EnvironmentFile=${PASTE_ENV}")
        UNIT_READS_PASTE=1 ;;
    esac
  done < "${UNIT_FILE}"
fi

#: Empty unless the unit's own start time is known, which is what the restart
#: check needs; UNIT_START_WHY carries the reason it is not, so that check can
#: report an unknown that says which of the several reasons it was.
UNIT_START=""
UNIT_START_WHY=""
if [[ ! -f "${UNIT_FILE}" ]]; then
  check fail unit "no ${UNIT_FILE}: the console is not installed here. Run install/agent-box.sh"
  UNIT_START_WHY="there is no unit file, so the console has never started"
elif [[ ! -r "${UNIT_FILE}" ]]; then
  check unknown unit "${UNIT_FILE} is there but this account cannot read it; re-run as root to have it checked"
  UNIT_START_WHY="the unit file could not be read"
elif ! command -v systemctl >/dev/null 2>&1; then
  check unknown unit "${UNIT_FILE} is installed, but this host has no systemctl, so I cannot tell whether the console is running"
  UNIT_START_WHY="this host has no systemctl"
else
  # One call, four properties. `--timestamp=unix` is asked for because an epoch
  # needs no parsing; a systemd too old for the option fails the call, so the
  # same request goes again without it and the human form is parsed instead.
  SHOW="$(systemctl show "${SERVICE}" --timestamp=unix \
           --property=LoadState --property=ActiveState --property=SubState \
           --property=ActiveEnterTimestamp 2>/dev/null || true)"
  if [[ -z "${SHOW}" ]]; then
    SHOW="$(systemctl show "${SERVICE}" \
             --property=LoadState --property=ActiveState --property=SubState \
             --property=ActiveEnterTimestamp 2>/dev/null || true)"
  fi
  load=""; active=""; sub=""; stamp=""
  while IFS= read -r line || [[ -n "${line}" ]]; do
    case "${line}" in
      LoadState=*)            load="${line#*=}" ;;
      ActiveState=*)          active="${line#*=}" ;;
      SubState=*)             sub="${line#*=}" ;;
      ActiveEnterTimestamp=*) stamp="${line#*=}" ;;
    esac
  done <<<"${SHOW}"

  if [[ -z "${active}" ]]; then
    check unknown unit "${UNIT_FILE} is installed, but systemctl reported no state for ${SERVICE}, so I cannot tell whether the console is running"
    UNIT_START_WHY="systemctl reported no state for ${SERVICE}"
  elif [[ "${active}" == "active" ]]; then
    check ok unit "${UNIT_NAME} is ${load} and ${active} (${sub})"
  else
    check fail unit "${UNIT_NAME} is ${load} but ${active} (${sub}): start it with 'systemctl start ${SERVICE}' and read 'journalctl -u ${SERVICE}' for why it stopped"
  fi

  if [[ -n "${stamp}" ]]; then
    UNIT_START="$(epoch_of_timestamp "${stamp}")" || UNIT_START=""
    if [[ -z "${UNIT_START}" ]]; then
      UNIT_START_WHY="systemd reported the console's start time as '${stamp}', which I could not read"
    fi
  else
    UNIT_START_WHY="systemd reports no start time for ${SERVICE}, so it has not started since this host booted"
  fi
fi

# --- 2. The console's own port --------------------------------------------------
#
# CONSOLE_ANSWERS, CREDENTIAL_READY and ENROLLED below are the three facts the
# derived checkpoint line is made of. They are recorded where they are learnt
# rather than re-derived at the end, so the line and the check it came from
# cannot disagree.
CONSOLE_ANSWERS=unknown
if [[ "${DRY_RUN}" == 1 ]]; then
  check unknown port "not checked: --dry-run opens no socket. A real run connects to 127.0.0.1:${PORT} (port from ${PORT_SOURCE})"
elif port_answer="$(probe 127.0.0.1 "${PORT}")"; then
  CONSOLE_ANSWERS=yes
  check ok port "127.0.0.1:${PORT} answered: ${port_answer}"
else
  CONSOLE_ANSWERS=no
  check fail port "nothing answered on 127.0.0.1:${PORT} (${port_answer}; port from ${PORT_SOURCE}). Read 'journalctl -u ${SERVICE} -n 50': a console that cannot import its application or cannot bind restarts in a loop"
fi

# --- 3. The model credential ----------------------------------------------------
#
# PARSED, NEVER SOURCED, AND NEVER PRINTED. Sourcing a file a customer edits
# would run whatever is in it; printing what it holds would put a live
# credential in the output of the one command a customer is most likely to send
# somebody else. Both values stay in locals that are cleared below, and what is
# reported is which variable has one.
#
# Read with the shell rather than sed and tail, so this check costs the
# diagnostic no command it might not have on a broken box.
MODEL_PATH="$(rooted "${MODEL_ENV}")" || exit 1
strip_value() {   # sets STRIPPED to the value of a KEY=value line
  local value="${1#*=}"
  value="${value#"${value%%[![:space:]]*}"}"
  value="${value%"${value##*[![:space:]]}"}"
  value="${value%\"}"; value="${value#\"}"
  value="${value%\'}"; value="${value#\'}"
  STRIPPED="${value}"
}
CREDENTIAL_READY=unknown
if [[ ! -e "${MODEL_PATH}" ]]; then
  CREDENTIAL_READY=no
  check pending credential "no ${MODEL_PATH} at all: the console cannot run a prompt without a credential. Re-run install/agent-box.sh, which creates the file for you to put exactly one value in"
elif [[ ! -r "${MODEL_PATH}" ]]; then
  check unknown credential "${MODEL_PATH} is there but this account cannot read it - which is correct, it is 0600 and root-owned by design. Re-run this as root to have the credential checked; it is still never printed"
else
  API_SET=0
  OAUTH_SET=0
  API_LOOKS_OAUTH=0
  STRIPPED=""
  while IFS= read -r line || [[ -n "${line}" ]]; do
    line="${line#"${line%%[![:space:]]*}"}"
    line="${line%$'\r'}"
    [[ -n "${line}" && "${line}" != \#* ]] || continue
    line="${line#export }"
    case "${line}" in
      ANTHROPIC_API_KEY=*)
        strip_value "${line}"
        if [[ -n "${STRIPPED}" ]]; then
          API_SET=1
          if [[ "${STRIPPED}" == sk-ant-oat* ]]; then API_LOOKS_OAUTH=1; fi
        fi ;;
      CLAUDE_CODE_OAUTH_TOKEN=*)
        strip_value "${line}"
        if [[ -n "${STRIPPED}" ]]; then OAUTH_SET=1; fi ;;
    esac
  done < "${MODEL_PATH}"
  STRIPPED=""
  if [[ "${API_SET}" -eq 1 && "${OAUTH_SET}" -eq 1 ]]; then
    check fail credential "${MODEL_PATH} gives BOTH ANTHROPIC_API_KEY and CLAUDE_CODE_OAUTH_TOKEN a value; set exactly one. They are not interchangeable - the API key is for Anthropic's HTTP API, the token for the claude CLI - and carrying both hides which one a run used. No value is shown here or anywhere"
  elif [[ "${API_LOOKS_OAUTH}" -eq 1 ]]; then
    check fail credential "ANTHROPIC_API_KEY in ${MODEL_PATH} holds what looks like a Claude Code OAuth token rather than an API key. Move the value to CLAUDE_CODE_OAUTH_TOKEN: left where it is, Anthropic's API refuses it with a message that reads like a quota or billing problem"
  elif [[ "${API_SET}" -eq 1 ]]; then
    CREDENTIAL_READY=yes
    check ok credential "ANTHROPIC_API_KEY has a value in ${MODEL_PATH} (the value itself is never shown)"
  elif [[ "${OAUTH_SET}" -eq 1 ]]; then
    CREDENTIAL_READY=yes
    check ok credential "CLAUDE_CODE_OAUTH_TOKEN has a value in ${MODEL_PATH} (the value itself is never shown)"
  else
    # A STEP, NOT A FAULT, and this is the branch the ruling turned on: the
    # installer CREATES this file with both names commented out and no value,
    # and says so in its own closing summary. A box in exactly the state the
    # installer deliberately leaves it in cannot be reported as broken.
    CREDENTIAL_READY=no
    check pending credential "neither ANTHROPIC_API_KEY nor CLAUDE_CODE_OAUTH_TOKEN has a value in ${MODEL_PATH} yet, so a prompt would fail. Give exactly one of them a value, then: ${RESTART_CMD}"
  fi
fi

# --- 4. The claude CLI, ON THE UNIT'S PATH --------------------------------------
#
# THIS IS CHECKED AGAINST THE UNIT'S PATH AND NOT AGAINST THIS SHELL'S, and the
# difference is a real failure rather than a nicety. The unit pins
# PATH=/opt/signalbox/venv/bin:/usr/local/bin:/usr/bin:/bin; an operator's own
# PATH routinely adds nvm or a custom npm prefix. On such a box `claude --version`
# answers perfectly for the person running the installer, the floor passes, and
# the service - which has none of those directories - cannot find the CLI at
# all. The console then looks healthy and every prompt fails. The estate's own
# bootstrap checked with the unit's PATH for exactly this reason.
#
# Each directory of that PATH is read through `rooted`, so a staged root can
# hold the whole arrangement; with the real root it is the unit's PATH
# unchanged.
CLAUDE_FOUND=""
IFS=':' read -r -a UNIT_PATH_DIRS <<<"${UNIT_PATH_VALUE}"
for dir in ${UNIT_PATH_DIRS[@]+"${UNIT_PATH_DIRS[@]}"}; do
  [[ -n "${dir}" ]] || continue
  candidate="$(rooted "${dir}/claude")" || exit 1
  if [[ -f "${candidate}" && -x "${candidate}" ]]; then
    CLAUDE_FOUND="${candidate}"
    break
  fi
done
if [[ -z "${CLAUDE_FOUND}" ]]; then
  elsewhere="$(command -v claude 2>/dev/null || true)"
  if [[ -n "${elsewhere}" ]]; then
    elsewhere_version="$("${elsewhere}" --version 2>/dev/null | { read -r first _ || true; printf '%s' "${first:-}"; } || true)"
    check fail claude "claude ${elsewhere_version:-(version unknown)} is on YOUR path at ${elsewhere}, and on NONE of the unit's (${UNIT_PATH_VALUE}, from ${UNIT_PATH_SOURCE}) - so the console cannot run it, however well it works for you. Install it where the service can see it, or link it into /usr/local/bin"
  else
    check fail claude "no claude on the unit's path (${UNIT_PATH_VALUE}, from ${UNIT_PATH_SOURCE}), so the console cannot run a prompt at all. Install it with: npm install -g @anthropic-ai/claude-code@${CLAUDE_CODE_MIN}"
  fi
else
  # `|| true` inside the substitution: a half-installed CLI exits non-zero, and
  # under pipefail that would take this script down with no report at all -
  # which is the one case this check exists for.
  CLAUDE_HAVE="$("${CLAUDE_FOUND}" --version 2>/dev/null | { read -r first _ || true; printf '%s' "${first:-}"; } || true)"
  if [[ -z "${CLAUDE_HAVE}" ]]; then
    check unknown claude "${CLAUDE_FOUND} is on the unit's path but answered nothing to --version, so I cannot tell what version the console would run"
  elif version_at_least "${CLAUDE_HAVE}" "${CLAUDE_CODE_MIN}"; then
    check ok claude "${CLAUDE_HAVE} at ${CLAUDE_FOUND}, on the unit's path and at or above the floor ${CLAUDE_CODE_MIN}"
  else
    check fail claude "claude ${CLAUDE_HAVE} at ${CLAUDE_FOUND} is below the floor ${CLAUDE_CODE_MIN}. Below that version the CLI silently ignores the hooks EVA's enrolment script installs, so the console enrols nothing and no path is ever granted - which shows up only when you demonstrate it. Install @anthropic-ai/claude-code@${CLAUDE_CODE_MIN} or later"
  fi
fi

# --- 5. The enrolment file ------------------------------------------------------
PASTE_PATH="$(rooted "${PASTE_ENV}")" || exit 1
PASTE_MTIME=""
ENROLLED=no
if [[ -e "${PASTE_PATH}" ]]; then
  PASTE_MTIME="$(epoch_of_file "${PASTE_PATH}")" || PASTE_MTIME=""
  if [[ -n "${PASTE_MTIME}" ]]; then
    ENROLLED=yes
    check ok enrolment "${PASTE_PATH} is here, so the enrolment script from the EVA console has run on this box"
  else
    ENROLLED=unknown
    check unknown enrolment "${PASTE_PATH} exists but I could not read its modification time, so I cannot tell when it was written"
  fi
else
  # THE LAST STEP OF THE SETUP, NOT A FAULT - and it is `[next]` rather than
  # `[FAIL]` because a line that retracts itself in its own text teaches the
  # reader that a FAIL here need not mean broken. The restart check below says
  # `ok` in this same state, so the two agree.
  check pending enrolment "no ${PASTE_PATH} yet: until EVA's enrolment script has run here, the agent's egress does not go through a sensor and the demonstration has nothing to show. Paste it from the EVA console, then: ${RESTART_CMD}"
fi

# --- 6. THE RESTART NOBODY REMEMBERS -------------------------------------------
#
# The comparison this script exists for. Four answers, and only one of them is
# "nothing to do":
#
#   the unit does not read the file at all   no restart will ever help
#   the file is newer than the start         A RESTART IS OUTSTANDING
#   the start time is not knowable           unknown, with the remedy anyway
#   the console started after the file        running with what it holds
#
# THE FIRST OF THOSE IS TESTED FIRST, AND THE ORDER IS THE WHOLE POINT. Asked
# after "there is no paste file yet", a unit missing its `EnvironmentFile=-`
# line reports as `[ ok ] nothing to restart for` on every box that has not been
# enrolled yet - which is every box at the two stages where the defect can still
# be fixed cheaply. That is the one latent install fault which guarantees
# "enrol, demonstrate, see nothing", and it does not depend on the paste
# existing, so it is not asked after it.
#: no | yes | unknown | never - the fourth being a unit that cannot read the
#: file at all, which no restart answers. The checkpoint line below treats
#: anything but "no" as not yet carrying what the paste wrote.
RESTART_DUE=no
if [[ -f "${UNIT_FILE}" && -r "${UNIT_FILE}" && "${UNIT_READS_PASTE}" -eq 0 ]]; then
  RESTART_DUE=never
  check fail restart "${UNIT_FILE} has no 'EnvironmentFile=-${PASTE_ENV}' line, so this console will NEVER read what EVA's enrolment paste writes and RESTARTING IT WILL NOT HELP - before or after enrolling. Re-run install/agent-box.sh, which renders that line on every run"
elif [[ -z "${PASTE_MTIME}" && ! -e "${PASTE_PATH}" ]]; then
  check ok restart "nothing to restart for: the unit reads ${PASTE_ENV}, and there is no such file yet"
elif [[ -z "${PASTE_MTIME}" ]]; then
  RESTART_DUE=unknown
  check unknown restart "${PASTE_PATH} is here but its modification time could not be read, so I cannot tell whether the console has started since. If you have not restarted it since enrolling: ${RESTART_CMD}"
elif [[ -z "${UNIT_START}" ]]; then
  RESTART_DUE=unknown
  check unknown restart "${PASTE_PATH} is here, but ${UNIT_START_WHY} - so I cannot compare the two times. systemd reads an environment file only when a unit STARTS, so if you have not restarted the console since enrolling, do it now: ${RESTART_CMD}"
elif [[ "${PASTE_MTIME}" -gt "${UNIT_START}" ]]; then
  RESTART_DUE=yes
  gap=$((PASTE_MTIME - UNIT_START))
  if [[ "${gap}" -lt 120 ]]; then gap_text="${gap} seconds"; else gap_text="$((gap / 60)) minutes"; fi
  check fail restart "A RESTART IS OUTSTANDING: ${PASTE_PATH} was written ${gap_text} AFTER the console started. systemd reads an EnvironmentFile only when a unit starts, so this console is running without anything that file holds - no sensor proxy, no telemetry - while looking entirely healthy. Run: ${RESTART_CMD}"
else
  gap=$((UNIT_START - PASTE_MTIME))
  if [[ "${gap}" -lt 120 ]]; then gap_text="${gap} seconds"; else gap_text="$((gap / 60)) minutes"; fi
  check ok restart "the console started ${gap_text} after ${PASTE_PATH} was last written, so it is running with what that file holds"
fi

# --- 7. Exposure ----------------------------------------------------------------
#
# The console binds every interface and has no authentication, by decision: the
# security group or the host firewall is the control. This check looks for the
# case where neither is doing the job - and it can only ever prove that case.
if [[ "${DRY_RUN}" == 1 ]]; then
  check unknown exposure "not checked: --dry-run opens no socket, so this host's instance metadata service was never asked for a public address"
elif ! command -v curl >/dev/null 2>&1; then
  check unknown exposure "I CANNOT TELL whether this console is reachable from the internet: there is no curl here to ask the instance metadata service for a public address. That is not the same as 'not exposed' - the console has no authentication at all, so check your security group or host firewall yourself"
else
  PUBLIC_IP="$(imds_public_ipv4 || true)"
  if [[ -z "${PUBLIC_IP}" ]]; then
    check unknown exposure "I CANNOT TELL whether this console is reachable from the internet: this host gave no public address to the instance metadata service at ${IMDS_HOST}, which is what a machine that is not EC2 does. The console has no authentication, so whatever is in front of port ${PORT} - a security group, a firewall, a NAT - is the only control, and only you can check it"
  elif exposure_answer="$(probe "${PUBLIC_IP}" "${PORT}")"; then
    check fail exposure "the console ANSWERED on ${PUBLIC_IP}:${PORT}, a public address, and it has NO AUTHENTICATION (${exposure_answer}). Anyone who can reach that port can run an agent that executes shell commands on this host. Restrict it in the security group, or with install/agent-box.sh --allow-cidr <your network>"
  else
    check unknown exposure "this host's public address is ${PUBLIC_IP} and port ${PORT} did not answer when I tried it from here (${exposure_answer}) - but that probe leaves and returns through the internet gateway, so it fails on a network that will not hairpin even when the port is open to the world. I CANNOT PROVE this console is unreachable; your security group is the authority"
  fi
fi

# --- WHERE THIS BOX IS, which is a stuck customer's first question -------------
#
# Derived from the three facts the checks above recorded as they learnt them -
# CONSOLE_ANSWERS, CREDENTIAL_READY, ENROLLED (with RESTART_DUE, because a
# console that has not read what the paste wrote is not enrolled in any sense
# that matters). Nothing is read again here, so this line and the seven below
# it cannot disagree.
#
# IT IS PRINTED EVEN WHEN SOMETHING FAILED, with the failure acknowledged: a
# box at the last step with a dead console is at neither one place nor the
# other, and the honest answer names both.
# The outer split is on the enrolment file, NOT on the restart check: a box
# whose paste has run is past checkpoint 2 whatever the console has read, and
# saying "not enrolled yet" there would contradict the enrolment line three
# lines below.
if [[ "${RESTART_DUE}" == "never" ]]; then
  # BEFORE THE CHECKPOINTS, because this one blocks the last of them whatever
  # else is in place, and telling the operator to paste an enrolment script
  # into a console that cannot read what it writes would waste the step.
  WHERE="not able to reach checkpoint 3 as it stands - this console's unit does not read what EVA's enrolment paste writes"
  NEXT="re-run install/agent-box.sh to repair the unit, then: ${RESTART_CMD}"
elif [[ "${ENROLLED}" == "no" ]]; then
  if [[ "${CREDENTIAL_READY}" == "yes" ]]; then
    WHERE="checkpoint 2 of 3 - the console has a model credential, so it can run a prompt, and EVA's enrolment script has not run here yet"
    NEXT="paste the enrolment script from the EVA console, then: ${RESTART_CMD}"
  elif [[ "${CONSOLE_ANSWERS}" == "yes" ]]; then
    WHERE="checkpoint 1 of 3 - the console is installed and answering, with no model credential yet"
    NEXT="put exactly one credential in ${MODEL_ENV}, then: ${RESTART_CMD}"
  else
    WHERE="not at checkpoint 1 yet - this console is not answering on its own port"
    NEXT="get it running: read 'journalctl -u ${SERVICE} -n 50', and re-run install/agent-box.sh if the unit or the console tree is missing"
  fi
else
  case "${RESTART_DUE}" in
    no)
      WHERE="checkpoint 3 of 3 - enrolled, and the console is running with what EVA's paste wrote"
      NEXT="nothing: demonstrate it. If a path you expect is not granted, that is the EVA console's answer rather than this box's" ;;
    yes)
      WHERE="checkpoint 3 of 3 - enrolled, but the console has not started since EVA's paste wrote its file, so it holds none of it"
      NEXT="${RESTART_CMD}" ;;
    *)
      WHERE="checkpoint 3 of 3 - enrolled, but I cannot confirm the console is running with what EVA's paste wrote"
      NEXT="${RESTART_CMD} if you have not restarted it since enrolling - it costs a restart, and not knowing costs the demonstration" ;;
  esac
fi
# Said on the same line rather than left to the reader to notice further down.
if [[ "${PENDINGS}" -gt 0 ]]; then
  WHERE="${WHERE}; ${PENDINGS} step(s) of the setup still to do"
fi
if [[ "${FAILURES}" -gt 0 ]]; then
  WHERE="${WHERE}; ${FAILURES} check(s) below FAILED, and those come first"
fi
say "Where this box is: ${WHERE}"
say "Next: ${NEXT}"
say ""

for line in ${REPORT_LINES[@]+"${REPORT_LINES[@]}"}; do
  say "${line}"
done

# --- What that adds up to -------------------------------------------------------
say ""
say "$(printf '%d passed, %d failed, %d still to do, %d could not be determined' \
          "${PASSES}" "${FAILURES}" "${PENDINGS}" "${UNKNOWNS}")"
if [[ "${FAILURES}" -gt 0 ]]; then
  say ""
  say "What failed:"
  for line in "${FAILED_LINES[@]}"; do
    say "  - ${line}"
  done
  if [[ "${REQUIRE_ENROLLED}" == 1 ]]; then
    say ""
    say "(--require-enrolled was given, so a step of the setup that has not been"
    say "reached counts as a failure here. Without it those are reported as [next].)"
  fi
fi
if [[ "${PENDINGS}" -gt 0 ]]; then
  say ""
  # THE ORDER MATTERS AND IT IS THE ORDER THE CHECKS RAN IN: credential before
  # enrolment, which is the order the setup happens in, because a console with
  # no credential cannot be shown to be enrolled.
  say "What is left to do, in order - these are steps of the setup, not faults:"
  for line in "${PENDING_LINES[@]}"; do
    say "  - ${line}"
  done
fi
if [[ "${UNKNOWNS}" -gt 0 ]]; then
  say ""
  # SAID IN WORDS, because an exit status cannot carry it: 0 here means nothing
  # failed, not that everything was checked.
  say "What could not be determined - which is NOT the same as a check that passed:"
  for line in "${UNKNOWN_LINES[@]}"; do
    say "  - ${line}"
  done
fi
if [[ "${DRY_RUN}" == 1 ]]; then
  say ""
  say "Dry run: no socket was opened, so the two probes above were not performed."
  say "Run without --dry-run against this host to have them done."
fi
say ""
if [[ "${FAILURES}" -gt 0 ]]; then
  say "Exit 1: ${FAILURES} check(s) failed."
  exit 1
fi
if [[ "${PENDINGS}" -gt 0 ]]; then
  # EXIT 0 WITH WORK OUTSTANDING, SAID OUT LOUD. The status answers "is
  # anything broken?"; --require-enrolled is how to ask the other question.
  say "Exit 0: nothing is broken. ${PENDINGS} step(s) of the setup are still to do"
  say "(--require-enrolled makes those an exit 1 instead)."
  exit 0
fi
say "Exit 0: nothing failed."
exit 0
