#!/usr/bin/env bash
# Install one Signal Box demo target: an HTTP listener that answers every
# request with its own name, on the one port that target serves. The name is
# what makes a dial's outcome unambiguous - two listeners that answered alike
# could not be told apart.
#
#   sudo ./install/target.sh --name build-registry --port 5000
#
# IT RUNS ON ANY LINUX, AND THAT IS A CONSTRAINT RATHER THAN AN ASPIRATION.
# This script names no distribution's packaging, fetches nothing, and needs
# nothing but python3 3.6 or newer - a floor that comes from the f-strings in
# the listener's reply and has been met by every mainstream distribution since
# 2017. The payload is forty lines of standard library; a kit that refused to
# serve it on a host whose packaging it did not recognise would be refusing
# for no reason. This file is read for a distribution dependency before the kit
# is published, so adding one has to be a deliberate decision rather than a
# quiet narrowing of "any Linux" to "the ones we tried".
#
# systemd IS USED WHEN PRESENT AND IS NOT REQUIRED. On a container or any
# non-systemd init the script still renders both files, prints the one command
# that runs the listener by hand, and exits 0 - a non-zero exit there reads as
# "the kit does not work on this machine", which is false.
#
# Everything it writes goes under SIGNALBOX_ROOT (default "/"), and --dry-run
# renders the same files and stops before the effects: no user is created, no
# unit is enabled. That is one code path with its effects switched off, not a
# second implementation, which is what makes a dry run worth reading.
set -euo pipefail

# No dirname: the lookup below needs nothing from PATH, which matters because
# the commands this script may require are a handful, and it is the handful
# named in the header above rather than whatever a host happens to carry.
case "${BASH_SOURCE[0]}" in
  */*) HERE="$(cd "${BASH_SOURCE[0]%/*}" && pwd)" ;;
  *)   HERE="$PWD" ;;
esac
# shellcheck source=lib/common.sh
. "${HERE}/lib/common.sh"

#: The listener, taken from the estate unchanged and not this script's to
#: edit. It has no shebang and reads both of its settings from the
#: environment, which is why the unit below names an interpreter explicitly
#: and sets SERVICE_NAME as well as SERVICE_PORT: an unset SERVICE_NAME raises
#: a bare KeyError at import, and a service that dies at every start is a
#: worse failure than one that refused to install.
LISTENER_SOURCE="${HERE}/../targets/listener.py"
#: Where it lands on the real host. Several targets on one machine share this
#: copy; each gets its own unit, named after the target.
INSTALL_DIR="/opt/signalbox-target"
UNIT_DIR="/etc/systemd/system"
#: The unprivileged account the listener runs as for the normal case of a port
#: at or above 1024. Serving a demo listener as root is needless privilege and
#: the first thing a security review raises, so it is not what happens unless
#: the port forces it.
#:
#: AND BELOW 1024 IT IS ROOT RATHER THAN A BIND CAPABILITY. The console's own
#: unit takes the other route - install/agent-box.sh adds
#: AmbientCapabilities=CAP_NET_BIND_SERVICE and stays unprivileged - and that
#: directive is systemd's. This script installs on hosts with no systemd too:
#: it renders the same two files and prints the command to run the listener
#: directly. A capability granted only inside the unit would make one
#: documented port work under systemd and fail to bind anywhere else, which is
#: a worse thing to hand a customer than a privilege the installer states out
#: loud at the moment it applies it.
DEFAULT_USER="signalbox-target"
#: Below this, only root can bind.
PRIVILEGED_PORT_CEILING=1024

USAGE="usage: ${BASH_SOURCE[0]##*/} --name <name> --port <port> [--user <user>] [--dry-run]"

NAME=""
PORT=""
RUN_USER="${DEFAULT_USER}"
USER_GIVEN=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --name) [[ $# -ge 2 ]] || die "--name needs a value; ${USAGE}"
            NAME="$2"; shift 2 ;;
    --port) [[ $# -ge 2 ]] || die "--port needs a value; ${USAGE}"
            PORT="$2"; shift 2 ;;
    --user) [[ $# -ge 2 ]] || die "--user needs a value; ${USAGE}"
            RUN_USER="$2"; USER_GIVEN=1; shift 2 ;;
    --dry-run) DRY_RUN=1; shift ;;
    -h|--help) echo "${USAGE}"; exit 0 ;;
    *) die "unknown argument '$1' (${USAGE})" ;;
  esac
done

[[ -n "${NAME}" ]] || die "--name is required; ${USAGE}"
[[ -n "${PORT}" ]] || die "--port is required; ${USAGE}"

# The name reaches three places - the listener's reply, the unit's file name
# and an Environment= line - so it is checked once, here, rather than trusted
# by all three. Refusing an odd name is cheap; a unit file named after a value
# with a slash or a space in it is not.
[[ "${NAME}" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || die \
  "--name '${NAME}' must start with a letter or digit and hold only letters, digits, dot, dash or underscore"
# Leading zeros are refused rather than stripped: bash reads 080 in an
# arithmetic comparison as octal, so "--port 080" would be tested as 64 and
# installed as 080.
[[ "${PORT}" =~ ^[1-9][0-9]*$ ]] || die "--port '${PORT}' must be a number from 1 to 65535"
[[ "${PORT}" -le 65535 ]] || die "--port ${PORT} is above 65535"
[[ "${RUN_USER}" =~ ^[a-z_][a-z0-9_-]*$ ]] || die "--user '${RUN_USER}' is not a usable account name"

# WHERE THIS IS ALLOWED TO WRITE, settled before anything is written.
#
# A dry run into the real root is refused outright. "Dry run" reads as
# "touches nothing", and SIGNALBOX_ROOT defaults to "/", so without this
# `sudo ./install/target.sh --dry-run ...` would render /opt/signalbox-target
# and leave a unit behind for a target the operator may have decided against.
# Refusing costs testing nothing, because anything that wants a render sets the
# variable. A real install into "/" is the normal case and needs root; that is
# checked here too, rather than left to mkdir, so the message names the fix.
if [[ "${SIGNALBOX_ROOT}" == "/" ]]; then
  if [[ "${DRY_RUN}" == 1 ]]; then
    die "--dry-run writes under SIGNALBOX_ROOT, which is still the real root: set SIGNALBOX_ROOT to a scratch directory to render there, or drop --dry-run to install for real"
  fi
  [[ "${EUID}" -eq 0 ]] || die "writing to ${INSTALL_DIR} and ${UNIT_DIR} needs root; re-run with sudo, or set SIGNALBOX_ROOT to a directory you can write to"
fi

# The privilege decision, made once and said out loud. A unit that runs
# unprivileged on a port below 1024 installs cleanly and then fails to bind at
# every start, which is the failure this exists to prevent; running as root
# where it is genuinely needed is a decision, and a decision nobody was told
# about is indistinguishable from the bug.
if [[ "${PORT}" -lt "${PRIVILEGED_PORT_CEILING}" ]]; then
  say "Port ${PORT} is below ${PRIVILEGED_PORT_CEILING}, so the unit runs as root: nothing else can bind a privileged port. A port at or above ${PRIVILEGED_PORT_CEILING} runs as the unprivileged '${DEFAULT_USER}' account, which is the normal case."
  if [[ "${USER_GIVEN}" -eq 1 && "${RUN_USER}" != "root" ]]; then
    say "--user ${RUN_USER} is ignored for a port below ${PRIVILEGED_PORT_CEILING}."
  fi
  RUN_USER="root"
fi

[[ -f "${LISTENER_SOURCE}" ]] || die "cannot find the listener at ${LISTENER_SOURCE}; run this script from inside the kit"

PYTHON3="$(resolve_python3)" || exit 1
"${PYTHON3}" -c 'import sys; raise SystemExit(0 if sys.version_info >= (3, 6) else 1)' \
  || die "${PYTHON3} is older than 3.6, which the listener's f-strings need"

UNIT_NAME="signalbox-target-${NAME}.service"
LISTENER_DEST="$(rooted "${INSTALL_DIR}/listener.py")"
UNIT_DEST="$(rooted "${UNIT_DIR}/${UNIT_NAME}")"

mkdir -p "${LISTENER_DEST%/*}" "${UNIT_DEST%/*}"
cp "${LISTENER_SOURCE}" "${LISTENER_DEST}"
# No executable bit on purpose: the listener has no shebang, so it is never
# run as a program - the unit and the by-hand command below both name the
# interpreter.
chmod 0644 "${LISTENER_DEST}"

# The unit is rendered whether or not this host runs systemd. It costs
# nothing, it records the exact command and environment the listener needs
# where someone will look for them, and it means a host that later gains
# systemd needs one `systemctl enable` rather than a second install. Every
# path in it is a real path: this file is read on the host, not under
# SIGNALBOX_ROOT.
cat > "${UNIT_DEST}" <<UNIT
[Unit]
Description=Signal Box demo target ${NAME}
After=network.target

[Service]
Environment=SERVICE_NAME=${NAME}
Environment=SERVICE_PORT=${PORT}
ExecStart=${PYTHON3} ${INSTALL_DIR}/listener.py
Restart=always
User=${RUN_USER}

[Install]
WantedBy=multi-user.target
UNIT
chmod 0644 "${UNIT_DEST}"

say "target '${NAME}' answers on port ${PORT}"
say "  listener: ${LISTENER_DEST}"
say "  unit:     ${UNIT_DEST}"

if ! command -v systemctl >/dev/null 2>&1; then
  say ""
  say "This host has no systemctl, so nothing was enabled. That is not a failure:"
  say "the listener needs no init system and no packages. Run it directly with"
  say ""
  say "  SERVICE_NAME=${NAME} SERVICE_PORT=${PORT} ${PYTHON3} ${LISTENER_DEST}"
  say ""
  say "or under whatever init this host uses, with SERVICE_NAME and SERVICE_PORT"
  say "set in the service's environment. It answers every request with its own"
  say "name, so you can tell two targets apart."
  exit 0
fi

# A string comparison, not an arithmetic one: lib/common.sh has already
# refused any value but 0 or 1, and `-eq` would evaluate a word as a variable
# name.
if [[ "${DRY_RUN}" == 1 ]]; then
  say ""
  say "Dry run: rendered under ${SIGNALBOX_ROOT} and stopped there."
  if [[ "${RUN_USER}" != "root" ]]; then
    say "A real run would create the system account '${RUN_USER}' if it is absent, then:"
  else
    say "A real run would then:"
  fi
  say "  systemctl daemon-reload && systemctl enable ${UNIT_NAME} && systemctl restart ${UNIT_NAME}"
  exit 0
fi

# An unprivileged account with no home, no password and no shell. Two tools
# are tried because the smaller distributions ship only the second, and
# neither is a distribution's installer - this creates an account, it does not
# fetch anything. If a host has neither, say so and name both ways out rather
# than quietly falling back to root, which would hand the demo a privilege it
# was just told not to take.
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
    die "this host has no way to create an account: create '${RUN_USER}' by hand, or re-run with --user root"
  fi
fi

# restart rather than `enable --now`: this script is re-runnable, and a second
# run with a different port - or on a host whose python3 has moved - rewrites
# the unit, which `--now` would then leave running on the version it replaced.
# The dry run prints these same three commands.
systemctl daemon-reload
systemctl enable "${UNIT_NAME}"
systemctl restart "${UNIT_NAME}"
say ""
say "enabled ${UNIT_NAME}"
say "  check it:  systemctl status ${UNIT_NAME}"
say "  dial it:   curl -sD - http://127.0.0.1:${PORT}/ -o /dev/null"
