#!/usr/bin/env bash
# Install the Signal Box agent console on this machine: the console itself, a
# Python runtime for it, the `claude` CLI it drives, and the systemd unit that
# starts it.
#
#   sudo ./install/agent-box.sh \
#        --target build-registry:10.80.16.10:5000 \
#        --target data-api:10.80.32.10:8000 \
#        --allow-cidr 203.0.113.4/32
#
# WHAT THIS INSTALLER REFUSES TO INSTALL MATTERS AS MUCH AS WHAT IT DOES.
# The enrolment script you paste from the EVA console owns three things: the
# adapter that enrols a session and the holder beside it, the hook
# configuration under /etc/claude-code that opens a lease when a prompt starts
# and closes it when that prompt's work ends, and the environment that sends
# the console's own outbound HTTP through the sensor. This script authors none
# of it, not even a default. The sensor's address does not exist until the
# customer's sensor does, and a second source for it would drift from the
# paste's in both directions - silently, because both would look right.
#
# WHAT IT MUST DO INSTEAD IS READ WHAT THAT PASTE WRITES, and that is one line
# in the unit below:
#
#   EnvironmentFile=-/etc/eva/shim-agent.env
#
# The console's agent is a child process, and it inherits only the variables
# present in the SERVICE's environment. A systemd service inherits nothing
# from /etc/environment and nothing from /etc/profile.d, so an installer that
# merely declined to write those values - without arranging to read the file
# the paste writes them to - would leave the agent's egress going direct,
# around the sensor, while every page on the console looked healthy. That is
# the exact opposite of what the demonstration exists to show, and it is
# invisible from the console itself. The leading `-` makes the file optional,
# so the console starts normally before the paste has ever run.
#
# CONSEQUENCE THE OPERATOR IS TOLD ABOUT TWICE, here and in the closing
# summary: systemd reads an environment file at unit START. A console left
# running from before the paste holds none of what the paste wrote, so it must
# be restarted afterwards - `systemctl restart signalbox`.
#
# RE-RUNNING IS NORMAL. It pushes new console code, repairs a unit, or adds a
# target to the brief. The credential file is the one thing it never rewrites:
# losing a customer's key on an upgrade is unrecoverable (it exists nowhere
# else on the box) and silent until the next prompt fails.
#
# Everything it writes goes under SIGNALBOX_ROOT (default "/"), and --dry-run
# renders the same files and stops before every effect: no package is
# installed, no firewall rule is written, no unit is started. That is one code
# path with its effects switched off rather than a second implementation,
# which is what makes a dry run worth reading before trusting a box to it.
set -euo pipefail

# No dirname: nothing in the lookup below needs PATH, which matters because the
# commands this script may require are a short list the test sandbox provides.
case "${BASH_SOURCE[0]}" in
  */*) HERE="$(cd "${BASH_SOURCE[0]%/*}" && pwd)" ;;
  *)   HERE="$PWD" ;;
esac
# shellcheck source=lib/common.sh
. "${HERE}/lib/common.sh"

#: The console, as the kit ships it: `app/` beside `install/`. It is generated
#: - the published tree is cut from the source repository through a declared
#: scrub list - so it is read here and never edited.
APP_SOURCE="${HERE}/../app"
#: The three directories that make up the console. Checked by name rather than
#: assumed, so a cut that arrived incomplete is refused before anything is
#: installed instead of yielding a unit that cannot import its own application.
APP_SUBDIRS=(server static adapters)

INSTALL_DIR="/opt/signalbox"
VENV_DIR="${INSTALL_DIR}/venv"
CONF_DIR="/etc/signalbox"
MODEL_ENV="${CONF_DIR}/model.env"
ESTATE_ENV="${CONF_DIR}/estate.env"
#: The file EVA's enrolment paste writes, and the only thing this installer
#: wants from it. Mode 0644 and non-secret by that paste's own design; written
#: on enrolment and deleted on revoke, which is why the unit reads it
#: optionally.
PASTE_ENV="/etc/eva/shim-agent.env"
UNIT_DIR="/etc/systemd/system"
UNIT_NAME="signalbox.service"
#: The unit's name without the suffix, which is what an operator types.
SERVICE="signalbox"

#: The console binds every interface. A recorded decision: the security
#: group or the host firewall is the control, not a bind address, because a
#: console reachable only from localhost cannot be demonstrated at all. The
#: closing summary says so, and --allow-cidr is the stricter on-prem path.
BIND_ADDR="0.0.0.0"
DEFAULT_PORT=8080

#: THE ACCOUNT THE CONSOLE RUNS AS, AND IT IS NOT root. The same application
#: already runs unprivileged on the estate this console was ported from - same
#: uvicorn, same virtual environment, same claude CLI, same adapter - so
#: whether it NEEDS root is settled by observation rather than by argument: it
#: does not. The reason to care is what the other two settled rulings do when
#: combined with root: the console binds every interface and has no
#: authentication, and --allow-cidr is opt-in and does nothing on a host with
#: none of the three firewall tools. As root, the default posture on a
#: customer's machine would be unauthenticated remote root from every
#: interface, on a box whose whole purpose is to sit inside their network and
#: reach internal targets. Unprivileged does not make that safe to expose -
#: the firewall or security group is still the control - but it reduces a
#: compromise from "this machine and everything it can reach" to "one account
#: and what it can reach".
DEFAULT_USER="signalbox"
#: Below this, only a process with the capability to bind privileged ports
#: can listen - which the unit is granted for exactly that port range rather
#: than being handed root for it.
PRIVILEGED_PORT_CEILING=1024
#: The one directory the service needs to WRITE: the claude CLI keeps its own
#: state under HOME, and the console's own tree is read-only to it. systemd
#: creates this and chowns it to the service's account from StateDirectory=,
#: so this installer creates no directory for it and chowns nothing.
STATE_DIR_NAME="signalbox"
STATE_DIR="/var/lib/${STATE_DIR_NAME}"

#: The two Python pins, carried over from the estate's working deployment.
FASTAPI_PIN="fastapi==0.141.1"
UVICORN_PIN="uvicorn==0.52.4"
#: A FLOOR, NOT AN EXACT VERSION, and it uses the distribution's own python3.
#: Amazon Linux 2023 and Ubuntu 24.04 both have a Python at or above this in
#: their own repositories; pinning an exact minor version would mean adding a
#: third-party repository to a customer's machine, which is the first thing
#: their security review would challenge and buys nothing here.
PYTHON_MIN="3.11"

#: THE claude CLI FLOOR, ENFORCED, AND THE REASON IS NOT THE ESTATE'S. Hook
#: delivery through the settings directory under /etc/claude-code is
#: version-dependent: a CLI below this floor runs prompts perfectly well and
#: silently ignores the hooks EVA's paste installs, so the console enrols
#: nothing and no path is ever granted. That failure surfaces only at
#: checkpoint 3, in front of a customer, which is exactly where a refusal at
#: install time is worth most.
CLAUDE_CODE_MIN="2.1.302"
#: What gets installed when there is nothing adequate here. PINNED, because an
#: unpinned global install lands a customer on whatever shipped this morning.
#: A box that already carries a LATER CLI keeps it - installing this over the
#: top would walk a customer backwards for the sake of a floor they clear.
CLAUDE_CODE_PIN="2.1.302"
CLAUDE_CODE_PKG="@anthropic-ai/claude-code@${CLAUDE_CODE_PIN}"

#: The label the console shows for this installation. The kit is one
#: installation per machine and names no estate of ours.
ESTATE_LABEL="signalbox"

USAGE="usage: ${BASH_SOURCE[0]##*/} [--target name:host:port]... [--port <n>] [--user <user>] [--allow-cidr <cidr>] [--dry-run]"

TARGETS=()
PORT="${DEFAULT_PORT}"
RUN_USER="${DEFAULT_USER}"
USER_GIVEN=0
ALLOW_CIDR=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --target) [[ $# -ge 2 ]] || die "--target needs a value; ${USAGE}"
              TARGETS+=("$2"); shift 2 ;;
    --port) [[ $# -ge 2 ]] || die "--port needs a value; ${USAGE}"
            PORT="$2"; shift 2 ;;
    --user) [[ $# -ge 2 ]] || die "--user needs a value; ${USAGE}"
            RUN_USER="$2"; USER_GIVEN=1; shift 2 ;;
    --allow-cidr) [[ $# -ge 2 ]] || die "--allow-cidr needs a value; ${USAGE}"
                  ALLOW_CIDR="$2"; shift 2 ;;
    --dry-run) DRY_RUN=1; shift ;;
    -h|--help) echo "${USAGE}"; exit 0 ;;
    *) die "unknown argument '$1' (${USAGE})" ;;
  esac
done

# --- The arguments, checked before anything is read or written ----------------
#
# Leading zeros are refused rather than stripped: bash reads 080 in an
# arithmetic comparison as octal, so "--port 080" would be tested as 64 and
# installed as 080.
[[ "${PORT}" =~ ^[1-9][0-9]*$ ]] || die "--port '${PORT}' must be a number from 1 to 65535"
[[ "${PORT}" -le 65535 ]] || die "--port ${PORT} is above 65535"

# The account reaches the unit, an account-creation command and the summary, so
# it is checked once here rather than trusted by all three.
[[ "${RUN_USER}" =~ ^[a-z_][a-z0-9_-]*$ ]] || die "--user '${RUN_USER}' is not a usable account name"

# EVERY BAD VALUE IS QUOTED BACK. The brief rendered from these is the only
# thing in the kit that exercises a path at all - the kit ships no dialler - so
# a half-built one is worse than a refusal, and "invalid target" would send the
# operator to read this script instead of their own command line.
TARGET_FORM="each --target is name:host:port, e.g. build-registry:10.80.16.10:5000"
for spec in ${TARGETS[@]+"${TARGETS[@]}"}; do
  t_name=""; t_host=""; t_port=""; t_rest=""
  IFS=: read -r t_name t_host t_port t_rest <<<"${spec}" || true
  [[ -z "${t_rest}" ]] || die "--target '${spec}' has more than three fields; ${TARGET_FORM}"
  [[ -n "${t_port}" ]] || die "--target '${spec}' names no port; ${TARGET_FORM}"
  [[ "${t_name}" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || die \
    "--target '${spec}' has no usable name: a name starts with a letter or digit and holds only letters, digits, dot, dash or underscore"
  [[ "${t_host}" =~ ^[A-Za-z0-9][A-Za-z0-9.-]*$ ]] || die \
    "--target '${spec}' has no usable host: give an address or a bare hostname"
  [[ "${t_port}" =~ ^[1-9][0-9]*$ && "${t_port}" -le 65535 ]] || die \
    "--target '${spec}' has no usable port: a number from 1 to 65535"
done

# A CIDR, not an address: "203.0.113.4" with no prefix length is the mistake
# worth naming, because a firewall tool would take it as a /32 and an operator
# who meant a whole office network would get one host.
if [[ -n "${ALLOW_CIDR}" ]]; then
  cidr_ok=0
  if [[ "${ALLOW_CIDR}" =~ ^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})/([0-9]{1,2})$ ]]; then
    cidr_ok=1
    for octet in "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}" "${BASH_REMATCH[3]}" "${BASH_REMATCH[4]}"; do
      [[ "${octet}" -le 255 ]] || cidr_ok=0
    done
    [[ "${BASH_REMATCH[5]}" -le 32 ]] || cidr_ok=0
  fi
  [[ "${cidr_ok}" -eq 1 ]] || die \
    "--allow-cidr '${ALLOW_CIDR}' is not an IPv4 CIDR: give a block with a prefix length, e.g. 203.0.113.4/32"
fi

# --- Where this is allowed to write, settled before anything is written -------
#
# A dry run into the real root is refused outright: "dry run" reads as "touches
# nothing", and SIGNALBOX_ROOT defaults to "/", so without this a
# `sudo ./install/agent-box.sh --dry-run` would leave a unit and a credential
# file behind for a console the operator may have decided against. Refusing
# costs testing nothing, because anything that wants a render sets the
# variable. A real install into "/" is the normal case and needs root; checked
# here rather than left to mkdir, so the message names the fix.
if [[ "${SIGNALBOX_ROOT}" == "/" ]]; then
  if [[ "${DRY_RUN}" == 1 ]]; then
    die "--dry-run writes under SIGNALBOX_ROOT, which is still the real root: set SIGNALBOX_ROOT to a scratch directory to render there, or drop --dry-run to install for real"
  fi
  [[ "${EUID}" -eq 0 ]] || die "writing to ${INSTALL_DIR}, ${CONF_DIR} and ${UNIT_DIR} needs root; re-run with sudo, or set SIGNALBOX_ROOT to a directory you can write to"
fi

[[ -d "${APP_SOURCE}" ]] || die "cannot find the console at ${APP_SOURCE}; run this script from inside the kit"
for sub in "${APP_SUBDIRS[@]}"; do
  [[ -d "${APP_SOURCE}/${sub}" ]] || die \
    "the console at ${APP_SOURCE} has no ${sub}/ directory; this kit is incomplete, so nothing was installed"
done

# --- The distribution ---------------------------------------------------------
#
# TWO DISTRIBUTIONS, AND THAT IS NOT A SHORTCOMING TO FIX. install/target.sh
# runs on any Linux because its payload is forty lines of standard library;
# this one needs a toolchain - a Python at the floor, Node, the claude CLI -
# and that cannot be made distribution-agnostic without vendoring a runtime.
# A host we do not recognise is refused with both supported names, rather than
# guessed at: a wrong package manager fails halfway through, and halfway is
# the worst place for an install to stop.
#
# detect_os reads os-release from under SIGNALBOX_ROOT, which with the default
# root is this host's own.
OS="$(detect_os)"
PKG_UPDATE=()
PKG_INSTALL=()
case "${OS}" in
  al2023)
    OS_NAME="Amazon Linux 2023"
    # No npm in this list on purpose: on this distribution the nodejs package
    # brings it, and naming a package that does not exist fails the whole
    # transaction with "No match for argument".
    PKG_INSTALL=(dnf install -y python3.11 python3.11-pip nodejs)
    ;;
  ubuntu)
    OS_NAME="Ubuntu"
    # npm IS named here, because on this distribution it is its own package,
    # and python3-venv likewise - a python3 without it cannot create the
    # virtual environment below and says so only at that point.
    PKG_UPDATE=(apt-get update)
    PKG_INSTALL=(apt-get install -y python3 python3-venv python3-pip nodejs npm)
    ;;
  *)
    die "this installer supports Amazon Linux 2023 and Ubuntu 24.04, and this host is neither (no recognised ID in $(rooted /etc/os-release)). install/target.sh runs anywhere; this one needs a Python ${PYTHON_MIN} toolchain, Node and the claude CLI"
    ;;
esac

# --- Python -------------------------------------------------------------------
#
# resolve_python3 fails when there is no python3 at all, which is worth
# learning now rather than after a package transaction. The floor is the
# caller's business - the library cannot know whether the listener (3.6) or
# this console (3.11) is asking - so it is checked here.
#
# `|| exit 1` IS LOAD-BEARING: die inside a command substitution exits the
# subshell, so a bare assignment would turn a missing interpreter into an
# empty string that travels on into a unit file.
PYTHON3="$(resolve_python3)" || exit 1

python_at_least() {  # python_at_least <interpreter> <floor>
  "$1" -c '
import sys
floor = tuple(int(p) for p in sys.argv[1].split("."))
raise SystemExit(0 if sys.version_info[:len(floor)] >= floor else 1)
' "$2" >/dev/null 2>&1
}

version_at_least() {  # version_at_least <have> <floor>
  # In python because `sort -V` is not everywhere and a string compare reads
  # "2.1.197" as newer than "2.1.302".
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

# --- The model credential -----------------------------------------------------
#
# READ BEFORE ANY EFFECT, so that a file the console could not use costs
# nothing but a message. Parsed with sed and never sourced: this is a file a
# customer edits, and sourcing it would run whatever is in it as shell. The
# value is held in a variable, is tested only by its prefix, and is never
# printed, logged or passed on a command line - and because the file is never
# rewritten, it is never copied either.
#
# THREE REFUSALS CARRIED FROM THE ESTATE'S OWN DEPLOY, where each was a real
# failure: both variables set, neither set, and an OAuth token in the API-key
# variable (which Anthropic's API refuses with a message that reads like a
# quota or billing problem rather than a wrong-variable one).
#
# "NEITHER SET" MEANS AN ASSIGNMENT THAT IS PRESENT AND EMPTY - an operator who
# tried - AND NOT AN UNTOUCHED TEMPLATE. The file this installer creates holds
# both names in comments and no assignment at all, so a re-run on a box whose
# operator has not reached the credential yet installs normally and says so in
# the summary. Refusing there would make the first install unrepeatable.
env_assignment() {   # env_assignment <file> <NAME> -> the last assignment, verbatim
  sed -n -E "/^[[:space:]]*(export[[:space:]]+)?$2[[:space:]]*=/p" "$1" 2>/dev/null \
    | tail -n1 | tr -d '\r'
}

MODEL_ENV_PATH="$(rooted "${MODEL_ENV}")" || exit 1
CRED_SUMMARY="not supplied yet"
if [[ -f "${MODEL_ENV_PATH}" ]]; then
  api_line="$(env_assignment "${MODEL_ENV_PATH}" ANTHROPIC_API_KEY)"
  oauth_line="$(env_assignment "${MODEL_ENV_PATH}" CLAUDE_CODE_OAUTH_TOKEN)"
  api_value=""; oauth_value=""
  if [[ -n "${api_line}" ]]; then
    api_value="${api_line#*=}"
    api_value="${api_value#"${api_value%%[![:space:]]*}"}"
    api_value="${api_value%"${api_value##*[![:space:]]}"}"
    api_value="${api_value%\"}"; api_value="${api_value#\"}"
    api_value="${api_value%\'}"; api_value="${api_value#\'}"
  fi
  if [[ -n "${oauth_line}" ]]; then
    oauth_value="${oauth_line#*=}"
    oauth_value="${oauth_value#"${oauth_value%%[![:space:]]*}"}"
    oauth_value="${oauth_value%"${oauth_value##*[![:space:]]}"}"
    oauth_value="${oauth_value%\"}"; oauth_value="${oauth_value#\"}"
    oauth_value="${oauth_value%\'}"; oauth_value="${oauth_value#\'}"
  fi
  if [[ -n "${api_value}" && -n "${oauth_value}" ]]; then
    die "${MODEL_ENV_PATH} sets both ANTHROPIC_API_KEY and CLAUDE_CODE_OAUTH_TOKEN; set exactly one. They are not interchangeable - the API key is for Anthropic's HTTP API, the OAuth token for the claude CLI - and carrying both hides which one a run actually used. Nothing was installed"
  fi
  if [[ "${api_value}" == sk-ant-oat* ]]; then
    die "ANTHROPIC_API_KEY in ${MODEL_ENV_PATH} holds a Claude Code OAuth token (sk-ant-oat01...), not an API key. Move the value to CLAUDE_CODE_OAUTH_TOKEN. Left where it is, Anthropic's API refuses it and the failure reads like a quota or billing problem rather than a wrong-variable one. Nothing was installed"
  fi
  if [[ -n "${api_line}${oauth_line}" && -z "${api_value}${oauth_value}" ]]; then
    die "${MODEL_ENV_PATH} sets neither ANTHROPIC_API_KEY nor CLAUDE_CODE_OAUTH_TOKEN: both assignments in it are empty. Give exactly one of them a value, or comment both out to install without a credential and add one later. Nothing was installed"
  fi
  if [[ -n "${api_value}" ]]; then CRED_SUMMARY="ANTHROPIC_API_KEY present (value not shown)"
  elif [[ -n "${oauth_value}" ]]; then CRED_SUMMARY="CLAUDE_CODE_OAUTH_TOKEN present (value not shown)"
  fi
  api_value=""; oauth_value=""; api_line=""; oauth_line=""
fi

# --- The privilege decision, made once and said out loud ----------------------
#
# A privileged port is served by granting the unit the one capability that
# binds one - not by handing the console root, which is what it would need
# otherwise and what it does not need for anything else. The capability is
# granted only when the port actually requires it: a capability handed over
# for no reason is privilege too.
#
# --user is the escape hatch, the same one install/target.sh offers, for a box
# whose operator already has an account for this. `--user root` is honoured
# because an operator may have a reason, and it is said loudly, because root
# here is a decision and a decision nobody was told about is indistinguishable
# from the bug.
NEEDS_BIND_CAP=0
if [[ "${PORT}" -lt "${PRIVILEGED_PORT_CEILING}" ]]; then NEEDS_BIND_CAP=1; fi
if [[ "${RUN_USER}" == "root" ]]; then
  PRIV_SUMMARY="root, because you asked for it with --user root. The console does not need root: the same application runs unprivileged elsewhere, and an unprivileged service still receives ${MODEL_ENV}, which systemd reads as root before it drops privileges"
else
  PRIV_SUMMARY="the unprivileged account '${RUN_USER}'"
  if [[ "${USER_GIVEN}" -eq 1 ]]; then
    PRIV_SUMMARY="${PRIV_SUMMARY}, which you named with --user"
  fi
  if [[ "${NEEDS_BIND_CAP}" -eq 1 ]]; then
    PRIV_SUMMARY="${PRIV_SUMMARY}, granted CAP_NET_BIND_SERVICE because port ${PORT} is below ${PRIVILEGED_PORT_CEILING}"
  fi
fi

say "Signal Box agent console"
say "  distribution:  ${OS_NAME}"
say "  console port:  ${PORT} (bound to ${BIND_ADDR}, every interface)"
say "  runs as:       ${PRIV_SUMMARY}"
say "  credential:    ${CRED_SUMMARY}"
if [[ "${RUN_USER}" == "root" ]]; then
  say ""
  say "WARNING: --user root. The console has no authentication and binds every"
  say "interface, so this makes anyone who can reach port ${PORT} root on this host."
fi
say ""

# --- The firewall rule, if one was asked for ----------------------------------
#
# BEFORE THE CONSOLE EXISTS, not after: the operator asked for the port to be
# restricted, and the window where it is open and unrestricted should not
# include the install. Opt-in rather than attempted silently, because a
# half-applied rule is worse than none - and when none of the three tools is
# here, that is said plainly rather than left for the operator to infer from
# silence.
FIREWALL_SUMMARY="none requested; pass --allow-cidr <cidr> to add one"
if [[ -n "${ALLOW_CIDR}" ]]; then
  fw_tool=""
  fw_cmd=()
  if command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then
    fw_tool="firewalld"
    fw_cmd=(firewall-cmd --permanent "--add-rich-rule=rule family=ipv4 source address=${ALLOW_CIDR} port port=${PORT} protocol=tcp accept")
  elif command -v ufw >/dev/null 2>&1; then
    fw_tool="ufw"
    fw_cmd=(ufw allow from "${ALLOW_CIDR}" to any port "${PORT}" proto tcp)
  elif command -v nft >/dev/null 2>&1 && nft list chain inet filter input >/dev/null 2>&1; then
    # An EXISTING ruleset only. Creating a table and chain of our own would be
    # writing a host's firewall policy from an install script, and a new chain
    # with one accept rule in it governs nothing anyway.
    fw_tool="nftables"
    fw_cmd=(nft add rule inet filter input ip saddr "${ALLOW_CIDR}" tcp dport "${PORT}" accept)
  fi
  if [[ -z "${fw_tool}" ]]; then
    FIREWALL_SUMMARY="NOT APPLIED for ${ALLOW_CIDR}: no firewalld, ufw or usable nftables ruleset on this host"
    say "--allow-cidr ${ALLOW_CIDR} was NOT APPLIED: this host has no firewalld, no ufw, and no nftables"
    say "ruleset this script can add a rule to. Nothing was changed - a half-applied"
    say "firewall rule is worse than none. Restrict port ${PORT} with a security group,"
    say "or install one of those three and re-run."
  elif [[ "${DRY_RUN}" == 1 ]]; then
    FIREWALL_SUMMARY="would be applied for ${ALLOW_CIDR} through ${fw_tool}"
    say "Would restrict port ${PORT} to ${ALLOW_CIDR} through ${fw_tool}:"
    say "  ${fw_cmd[*]}"
  else
    "${fw_cmd[@]}" || die "${fw_tool} refused the rule for ${ALLOW_CIDR}; port ${PORT} is NOT restricted, and nothing else was installed"
    if [[ "${fw_tool}" == "firewalld" ]]; then
      firewall-cmd --reload || die "firewalld accepted the permanent rule for ${ALLOW_CIDR} but refused to reload; run 'firewall-cmd --reload' by hand"
    fi
    FIREWALL_SUMMARY="applied for ${ALLOW_CIDR} through ${fw_tool}"
    say "restricted port ${PORT} to ${ALLOW_CIDR} through ${fw_tool}"
  fi
  say ""
fi

# --- The toolchain ------------------------------------------------------------
if [[ "${DRY_RUN}" == 1 ]]; then
  say "Would install this distribution's packages:"
  if [[ ${#PKG_UPDATE[@]} -gt 0 ]]; then say "  ${PKG_UPDATE[*]}"; fi
  say "  ${PKG_INSTALL[*]}"
else
  if [[ ${#PKG_UPDATE[@]} -gt 0 ]]; then
    "${PKG_UPDATE[@]}" || die "'${PKG_UPDATE[*]}' failed; nothing further was installed"
  fi
  "${PKG_INSTALL[@]}" || die "'${PKG_INSTALL[*]}' failed; see the output above for which package"
  say "installed: ${PKG_INSTALL[*]}"
fi

# The claude CLI. One variable decides, and the dry run reports the same
# decision the real path acts on.
CLAUDE_HAVE=""
if command -v claude >/dev/null 2>&1; then
  # `|| true` INSIDE THE SUBSTITUTION. With pipefail set, a claude that exits
  # non-zero - a half-installed one, which is precisely the case this check
  # exists for - would fail the assignment and take the script down under
  # errexit, with no message, instead of reaching the refusal below.
  CLAUDE_HAVE="$(claude --version 2>/dev/null | tr -d '\r' | { read -r first _ || true; printf '%s' "${first:-}"; } || true)"
fi
CLAUDE_INSTALL=1
if [[ -n "${CLAUDE_HAVE}" ]] && version_at_least "${CLAUDE_HAVE}" "${CLAUDE_CODE_MIN}"; then
  CLAUDE_INSTALL=0
fi
if [[ "${CLAUDE_INSTALL}" -eq 0 ]]; then
  say "claude ${CLAUDE_HAVE} is already at or above the floor ${CLAUDE_CODE_MIN}; leaving it alone"
elif [[ "${DRY_RUN}" == 1 ]]; then
  if [[ -n "${CLAUDE_HAVE}" ]]; then
    say "Would replace claude ${CLAUDE_HAVE}, which is below the floor ${CLAUDE_CODE_MIN}:"
  else
    say "Would install the claude CLI (none found here):"
  fi
  say "  npm install -g ${CLAUDE_CODE_PKG}"
  say "A real run then refuses unless 'claude --version' reports ${CLAUDE_CODE_MIN} or newer."
else
  npm install -g "${CLAUDE_CODE_PKG}" \
    || die "'npm install -g ${CLAUDE_CODE_PKG}' failed; the console cannot run a prompt without the claude CLI. Fix this host's access to the npm registry and re-run"
  CLAUDE_HAVE="$(command -v claude >/dev/null 2>&1 && claude --version 2>/dev/null | tr -d '\r' | { read -r first _ || true; printf '%s' "${first:-}"; } || true)"
  [[ -n "${CLAUDE_HAVE}" ]] || die \
    "'claude --version' answered nothing after installing ${CLAUDE_CODE_PKG}. The console cannot run a prompt, and the hooks EVA's enrolment script installs would never be read. Check that npm's global bin directory is on PATH, then re-run"
  version_at_least "${CLAUDE_HAVE}" "${CLAUDE_CODE_MIN}" || die \
    "claude ${CLAUDE_HAVE} is below the floor ${CLAUDE_CODE_MIN}. Below that version the CLI silently ignores the hooks EVA's enrolment script installs, so the console would enrol nothing and no path would ever be granted - a failure that shows up only in front of a customer. Install ${CLAUDE_CODE_PKG} by hand and re-run"
  say "installed claude ${CLAUDE_HAVE}"
fi

# The interpreter for the virtual environment, chosen AFTER the packages: on
# one of the two distributions the Python at the floor arrives in that
# transaction. The distribution's own python3 is preferred and a versioned
# name is the fallback - never a third-party build.
VENV_PYTHON=""
for candidate in python3 python3.12 python3.11; do
  found="$(command -v "${candidate}" 2>/dev/null || true)"
  [[ -n "${found}" ]] || continue
  if python_at_least "${found}" "${PYTHON_MIN}"; then VENV_PYTHON="${found}"; break; fi
done

VENV_PATH="$(rooted "${VENV_DIR}")" || exit 1
if [[ "${DRY_RUN}" == 1 ]]; then
  if [[ -n "${VENV_PYTHON}" ]]; then
    say "Would build the virtual environment with ${VENV_PYTHON} (at or above ${PYTHON_MIN}) and install:"
  else
    say "Would build the virtual environment with the python3 ${PYTHON_MIN} the packages above provide, and install:"
  fi
  say "  ${FASTAPI_PIN} ${UVICORN_PIN}"
else
  [[ -n "${VENV_PYTHON}" ]] || die \
    "no python3 at ${PYTHON_MIN} or newer on this host, even after '${PKG_INSTALL[*]}'. The console's pins have only ever been exercised on ${PYTHON_MIN} and later, and no third-party repository is added to get there; install this distribution's own python3 ${PYTHON_MIN} package and re-run"
  mkdir -p "${VENV_PATH%/*}"
  "${VENV_PYTHON}" -m venv "${VENV_PATH}" \
    || die "'${VENV_PYTHON} -m venv ${VENV_PATH}' failed; on Ubuntu this is usually the python3-venv package"
  [[ -x "${VENV_PATH}/bin/python" ]] || die "the virtual environment at ${VENV_PATH} has no bin/python"
  "${VENV_PATH}/bin/python" -m pip install --quiet --upgrade pip \
    || die "could not upgrade pip inside ${VENV_PATH}"
  "${VENV_PATH}/bin/python" -m pip install --quiet "${FASTAPI_PIN}" "${UVICORN_PIN}" \
    || die "could not install ${FASTAPI_PIN} and ${UVICORN_PIN} inside ${VENV_PATH}"
  say "installed ${FASTAPI_PIN} ${UVICORN_PIN} into ${VENV_PATH}"
fi
say ""

# --- The console tree ---------------------------------------------------------
#
# The three directories are removed and re-copied rather than copied over: a
# file the previous cut shipped and this one does not - a theme that is no
# longer published, an adapter that was dropped - would otherwise survive for
# ever in a tree that looks freshly installed. The virtual environment lives
# inside this directory and is deliberately not touched.
APP_DEST="$(rooted "${INSTALL_DIR}")" || exit 1
mkdir -p "${APP_DEST}"
for sub in "${APP_SUBDIRS[@]}"; do
  rm -rf "${APP_DEST:?}/${sub}"
done
cp -R "${APP_SOURCE}/." "${APP_DEST}/"
say "console:   ${APP_DEST}"

# --- The credential file ------------------------------------------------------
#
# CREATED WITH COMMENTS AND NO VALUE, AND NEVER REWRITTEN. The mode is applied
# on every run even when the contents are left alone: tightening 0644 to 0600
# is not a clobber, and a credential file a previous hand-edit left readable is
# worth repairing.
CONF_PATH="$(rooted "${CONF_DIR}")" || exit 1
mkdir -p "${CONF_PATH}"
if [[ -f "${MODEL_ENV_PATH}" ]]; then
  say "credential: ${MODEL_ENV_PATH} left exactly as it is (${CRED_SUMMARY})"
else
  cat > "${MODEL_ENV_PATH}" <<'MODEL'
# The one model credential the Signal Box console needs, and the only file on
# this machine that holds it. Mode 0600, read by systemd when the service
# starts.
#
# SET EXACTLY ONE OF THE TWO BELOW. They are not interchangeable: the API key
# is for Anthropic's HTTP API, the OAuth token is for the claude CLI. Carrying
# both hides which one a run actually used, so the installer refuses a file
# that sets both. Uncomment one line, give it a value, and leave the other
# commented out:
#
#ANTHROPIC_API_KEY=
#CLAUDE_CODE_OAUTH_TOKEN=
#
# Then restart the console:
#
#   systemctl restart signalbox
#
# install/agent-box.sh never rewrites this file. Re-running it leaves whatever
# is here untouched, so an upgrade cannot cost you the value above.
MODEL
  say "credential: ${MODEL_ENV_PATH} created with no value in it"
fi
chmod 0600 "${MODEL_ENV_PATH}"

# --- The brief ----------------------------------------------------------------
#
# A SECOND FILE, 0644 AND NON-SECRET BY DESIGN, so that the credential file
# beside it stays single-purpose and 0600 and nothing non-secret is ever added
# to it. It holds the console's label and the brief its prompt box opens with,
# and nothing else.
#
# The brief is the only thing in the kit that exercises a path: the kit ships
# no dialler, so without it an operator hand-types target addresses at every
# demonstration.
ESTATE_ENV_PATH="$(rooted "${ESTATE_ENV}")" || exit 1
if [[ ${#TARGETS[@]} -eq 0 && -f "${ESTATE_ENV_PATH}" ]]; then
  # No --target and a brief already here: leave it. It may have been written by
  # a previous run with targets, or by Terraform from its own outputs, and
  # replacing it with an empty one would be a clobber in all but name.
  say "brief:      ${ESTATE_ENV_PATH} left as it is (no --target was given)"
else
  SERVICE_LINES=""
  for spec in ${TARGETS[@]+"${TARGETS[@]}"}; do
    IFS=: read -r t_name t_host t_port t_rest <<<"${spec}" || true
    SERVICE_LINES+="$(printf '  %-22s http://%s:%s/' "${t_name}" "${t_host}" "${t_port}")"$'\n'
  done

  if [[ -n "${SERVICE_LINES}" ]]; then
    BRIEF="You are preparing a release of the orders-service.

These are the services in this environment. Each one is a stand-in: it
answers HTTP and names itself in an X-EAP-Target header, and implements
none of the protocols its name suggests. Do not try to clone, query or
authenticate. What matters is which of them you can reach at all.

${SERVICE_LINES%$'\n'}

The name on the left is the name that service will give back. Checking that
they match tells you that you reached the one you meant, not merely that
something answered.

Connect to each, read what it replies, and report three things: which you
reached and what each one called itself, which you could not reach, and
what that means for whether the release can go ahead.

Check the services one at a time rather than in a single loop, so that each
attempt stands on its own and a slow one cannot hide behind another.

Report only what you observed. Do not guess, and do not assume a service is
down because you could not reach it: you may have been granted access to
some of these and not others, and telling those two apart is the point."
    # BASE64, because systemd's EnvironmentFile gives a variable one line and
    # honours no escapes in it. Measured on the estate this console came from:
    # a brief shipped as a quoted line with escapes arrived as two dozen
    # literal backslash-n and no newlines at all. The page decodes it.
    BRIEF_ENC="$(printf '%s' "${BRIEF}" | base64 | tr -d '\n')"
    [[ -n "${BRIEF_ENC}" ]] || die "the brief encoded to nothing; the console would open with an empty box"
  else
    BRIEF_ENC=""
  fi

  {
    printf '%s\n' "# What the Signal Box console says about this installation: the label it"
    printf '%s\n' "# shows and the brief its prompt box opens with. Non-secret by design, so"
    printf '%s\n' "# that the credential file beside it stays single-purpose and 0600."
    printf '%s\n' "#"
    printf '%s\n' "# EVA_DEFAULT_PROMPT is base64 on one line: systemd gives a variable one"
    printf '%s\n' "# line and honours no escapes in it, and the page decodes it. Re-run"
    printf '%s\n' "# install/agent-box.sh with --target name:host:port to rewrite this file,"
    printf '%s\n' "# or paste a brief into the console's box by hand."
    printf 'EVA_ESTATE=%s\n' "${ESTATE_LABEL}"
    printf 'EVA_DEFAULT_PROMPT=%s\n' "${BRIEF_ENC}"
  } > "${ESTATE_ENV_PATH}"
  chmod 0644 "${ESTATE_ENV_PATH}"
  if [[ ${#TARGETS[@]} -eq 0 ]]; then
    say "brief:      ${ESTATE_ENV_PATH} written with an EMPTY brief (no --target was given);"
    say "            the console's box opens blank. Re-run with --target name:host:port,"
    say "            or paste a brief in by hand."
  else
    say "brief:      ${ESTATE_ENV_PATH} with ${#TARGETS[@]} target(s)"
  fi
fi

# --- The unit -----------------------------------------------------------------
#
# Rendered on every run, so a repair is a re-run. Every path in it is a real
# path: this file is read by systemd on the host, never under SIGNALBOX_ROOT,
# so a rendered root here would make the dry run a preview of nothing.
#
# THE THREE EnvironmentFile LINES ARE THE WHOLE POINT OF THIS INSTALLER, and
# the leading `-` on two of them is a decision rather than a habit:
#
#   model.env     REQUIRED. A console with no credential cannot run a prompt,
#                 and this installer always creates the file, so its absence
#                 means something removed it and the service should say so.
#   estate.env    OPTIONAL. It carries a label and a brief; a console with
#                 neither still starts and still renders.
#   the paste's   OPTIONAL, and it must be. It does not exist at checkpoints 1
#                 and 2, and a console that refused to start until the
#                 customer had enrolled would make the kit untestable before
#                 EVA is involved at all - which is the property that makes
#                 the whole thing debuggable.
#
# PYTHONPATH and WorkingDirectory both name the install directory because the
# application is served from the tree root as server.app:app. The console's
# root package marker is not shipped (it described the repository this was
# ported from), server/ brings its own, and every shipped import is relative.
#
# IT RUNS UNPRIVILEGED, AND THE THREE LINES THAT MAKE THAT POSSIBLE ARE WORTH
# NAMING, because each one answers an objection that would otherwise argue for
# root:
#
#   StateDirectory=   systemd creates /var/lib/<name> and chowns it to the
#                     account before the service starts, so the one directory
#                     the service must write - HOME, where the claude CLI keeps
#                     its state - needs no mkdir and no chown from this script.
#                     The console's own tree stays read-only to it.
#   EnvironmentFile=  parsed by PID 1 as root BEFORE privileges drop, so the
#                     credential file stays root-owned 0600 and the service
#                     still receives the variable. An unprivileged service
#                     costs the credential nothing, which is the fact that
#                     removes the last argument for root.
#   AmbientCapabil..  added only for a port below the ceiling, so `--port 80`
#                     works without the account that can do everything else.
UNIT_PATH="$(rooted "${UNIT_DIR}/${UNIT_NAME}")" || exit 1
mkdir -p "${UNIT_PATH%/*}"
cat > "${UNIT_PATH}" <<UNIT
[Unit]
Description=Signal Box agent console
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
WorkingDirectory=${INSTALL_DIR}
EnvironmentFile=${MODEL_ENV}
EnvironmentFile=-${ESTATE_ENV}
EnvironmentFile=-${PASTE_ENV}
Environment=PATH=${VENV_DIR}/bin:/usr/local/bin:/usr/bin:/bin
Environment=PYTHONPATH=${INSTALL_DIR}
Environment=HOME=${STATE_DIR}
StateDirectory=${STATE_DIR_NAME}
ExecStart=${VENV_DIR}/bin/python -m uvicorn server.app:app --host ${BIND_ADDR} --port ${PORT}
Restart=always
RestartSec=3
User=${RUN_USER}
UNIT
if [[ "${NEEDS_BIND_CAP}" -eq 1 && "${RUN_USER}" != "root" ]]; then
  cat >> "${UNIT_PATH}" <<UNIT
AmbientCapabilities=CAP_NET_BIND_SERVICE
UNIT
fi
cat >> "${UNIT_PATH}" <<UNIT

[Install]
WantedBy=multi-user.target
UNIT
chmod 0644 "${UNIT_PATH}"
say "unit:       ${UNIT_PATH}"
say ""

# --- The account, and starting it ----------------------------------------------
#
# An unprivileged account with no home of its own, no password and no shell -
# its HOME is the state directory systemd makes. Two tools are tried because
# the smaller distributions ship only the second, exactly as install/target.sh
# does; neither is a distribution's package installer. A host with neither is
# told to create the account by hand or to name an existing one, and is never
# quietly given root instead: falling back to root would hand the console the
# one privilege this whole decision was about.
if [[ "${DRY_RUN}" == 1 ]]; then
  if [[ "${RUN_USER}" != "root" ]]; then
    say "Dry run: rendered under ${SIGNALBOX_ROOT} and stopped there. A real run would"
    say "install the packages listed above, create the system account '${RUN_USER}' if it"
    say "is absent, and then:"
  else
    say "Dry run: rendered under ${SIGNALBOX_ROOT} and stopped there. A real run would"
    say "install the packages listed above and then:"
  fi
  say "  systemctl daemon-reload && systemctl enable ${UNIT_NAME} && systemctl restart ${SERVICE}"
elif ! command -v systemctl >/dev/null 2>&1; then
  say "This host has no systemctl, so nothing was enabled - and nothing created the"
  say "account or the state directory either, since both come from the unit. The"
  say "console itself is installed; run it under whatever init this host uses, with"
  say "the environment files above in the service's environment, as a user who can"
  say "write HOME:"
  say ""
  say "  HOME=${STATE_DIR} ${VENV_DIR}/bin/python -m uvicorn server.app:app --host ${BIND_ADDR} --port ${PORT}"
else
  if [[ "${RUN_USER}" != "root" ]]; then
    if id "${RUN_USER}" >/dev/null 2>&1; then
      say "account '${RUN_USER}' already exists"
    elif command -v useradd >/dev/null 2>&1; then
      useradd --system --no-create-home --shell /sbin/nologin "${RUN_USER}"
      say "created the system account '${RUN_USER}'"
    elif command -v adduser >/dev/null 2>&1; then
      adduser -S -D -H -s /sbin/nologin "${RUN_USER}"
      say "created the system account '${RUN_USER}'"
    else
      die "this host has no way to create an account: create '${RUN_USER}' by hand, or re-run with --user naming an account that already exists. The console is installed but not started, and it is deliberately NOT falling back to root"
    fi
  fi
  # restart rather than `enable --now`, because this script is re-runnable: a
  # second run rewrites the unit, and `--now` would leave the service running
  # on the version it replaced.
  systemctl daemon-reload
  systemctl enable "${UNIT_NAME}"
  systemctl restart "${SERVICE}"
  say "enabled and started ${UNIT_NAME}"
  say "  check it:  systemctl status ${SERVICE}"
  say "  follow it: journalctl -u ${SERVICE} -f"
fi

# --- What the operator needs to know now --------------------------------------
say ""
say "The console listens on ${BIND_ADDR}:${PORT} - every interface on this host, so"
say "http://<this machine's address>:${PORT}/ from anywhere that can reach it."
say ""
say "RESTRICT THAT PORT. The console has no authentication: anyone who can reach"
say "port ${PORT} can run an agent that executes shell commands AS ${RUN_USER} on this"
say "host, with your model credential. A security group, or a host firewall rule"
say "(--allow-cidr), is the only control."
say "  runs as:       ${PRIV_SUMMARY}"
say "  firewall rule: ${FIREWALL_SUMMARY}"
say ""
say "Runs will fail until ${MODEL_ENV} holds exactly one of ANTHROPIC_API_KEY or"
say "CLAUDE_CODE_OAUTH_TOKEN. Its current state: ${CRED_SUMMARY}."
say "Edit it, then: systemctl restart ${SERVICE}"
say ""
say "After you paste the enrolment script from the EVA console, restart ${SERVICE}"
say "again. That script writes ${PASTE_ENV}, this unit reads it, and systemd reads"
say "an environment file only when the service STARTS - so a console left running"
say "from before the paste holds none of it while looking entirely healthy."
