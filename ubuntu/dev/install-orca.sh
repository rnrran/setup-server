#!/usr/bin/env bash
# install-orca.sh - install the Orca server (orca-ide) on this server: systemd user service, paired from the Orca app on the Mac over Tailscale
# Run after install-agents.sh so the agents are already installed. Run as root or a regular user (sudo is used automatically).
set -euo pipefail

usage() {
cat <<'EOF'
install-orca.sh - install the Orca server on a headless server

USAGE
  ./install-orca.sh [options]            (as root, or as a regular user: sudo is automatic)

WHAT IT DOES
  Orca server   server-only build (GitHub tarball, sha256 verified) -> /opt/orca-server
                runs as a systemd user service owned by the target user;
                paired from the Orca app on the Mac over Tailscale.

OPTIONS
  -h, --help            Show this help
  --user NAME           Target user (default: SUDO_USER, then the current user). Must not be root.
  --orca-version VER    Install a specific Orca version (e.g. 1.2.3). Default: latest
  --orca-port PORT      Orca service port (default 6768)
  --orca-address ADDR   Address for the pairing link (default: this server's Tailscale IP; Tailscale must be up)
  --pair                Create an Orca pairing link for the Mac app at the end (the link is an access key, do not share it)
  --pair-mobile         Also create a pairing link for a phone (orca-ide pair --mobile) at the end
  --pair-only           Only create pairing link(s) on an existing install (no install/update); combine with
                        --pair and/or --pair-mobile (default: Mac link)
  --dry-run             Show the steps without changing anything
  -y, --yes             Do not ask for confirmation
  --status              Show the Orca version and service status
  --update              If Orca is already installed, update without asking
  --skip-installed      If Orca is already installed, show the current setup and do nothing

EXAMPLES
  ./install-orca.sh -y
  ./install-orca.sh --orca-address 100.64.237.6 --pair --pair-mobile
  ./install-orca.sh --pair-only --pair-mobile       # new phone link, nothing is reinstalled
  ./install-orca.sh --status

NOTES
  - Orca runs as a systemd user service of the target user (starts at boot, no login needed). Run orca-ide as that
    user, or use --pair-only from root: plain 'orca-ide' as root looks in /root/.config/orca and finds nothing.
  - Orca runs the agents on the server, so install them first (./setup.sh agents).
  - If Orca is already installed, the current setup is shown and you choose skip or update (-y updates).
  - Running again = updating (/opt/orca-server is replaced and the service is reinstalled).
EOF
}

ORIG_ARGS=("$@")
TARGET=""; DRY=0; YES=0; STATUS=0; PAIR=0; PAIR_MOBILE=0; PAIR_ONLY=0; ASK_OPTS=1; EXIST_MODE=""
ORCA_VERSION=""; ORCA_PORT=6768; ORCA_ADDR=""
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --user) shift; TARGET="${1:?--user needs a value}" ;;
    --orca-version) shift; ORCA_VERSION="${1:?--orca-version needs a value}"; ORCA_VERSION="${ORCA_VERSION#v}"; ASK_OPTS=0 ;;
    --orca-port) shift; ORCA_PORT="${1:?--orca-port needs a value}"; ASK_OPTS=0 ;;
    --orca-address) shift; ORCA_ADDR="${1:?--orca-address needs a value}"; ASK_OPTS=0 ;;
    --pair) PAIR=1; ASK_OPTS=0 ;;
    --pair-mobile) PAIR_MOBILE=1; ASK_OPTS=0 ;;
    --pair-only) PAIR_ONLY=1; ASK_OPTS=0 ;;
    --dry-run) DRY=1 ;;
    -y|--yes) YES=1 ;;
    --status) STATUS=1 ;;
    --update) EXIST_MODE=update ;;
    --skip-installed) EXIST_MODE=skip ;;
    *) echo "Unknown option: $1"; echo; usage; exit 1 ;;
  esac
  shift
done

# explicit install options mean the user wants to (re)install
[ -n "$EXIST_MODE" ] || [ "$ASK_OPTS" = 1 ] || EXIST_MODE=update

[[ "$ORCA_PORT" =~ ^[0-9]{1,5}$ ]] && [ "$ORCA_PORT" -ge 1 ] && [ "$ORCA_PORT" -le 65535 ] || { echo "--orca-port is invalid"; exit 1; }
[ -z "$ORCA_VERSION" ] || [[ "$ORCA_VERSION" =~ ^[0-9A-Za-z._-]+$ ]] || { echo "--orca-version is invalid"; exit 1; }
[ -z "$ORCA_ADDR" ] || [[ "$ORCA_ADDR" =~ ^[A-Za-z0-9._:-]+$ ]] || { echo "--orca-address is invalid"; exit 1; }
[ -z "$TARGET" ] || [[ "$TARGET" =~ ^[a-z_][a-z0-9_-]{0,31}$ ]] || { echo "Invalid user name: $TARGET"; exit 1; }

if [ "$(id -u)" -ne 0 ] && [ "$DRY" = 0 ]; then
  command -v sudo >/dev/null || { echo "Requires root or sudo."; exit 1; }
  exec sudo -E bash "$0" ${ORIG_ARGS[@]+"${ORIG_ARGS[@]}"}
fi

say()  { printf '\033[1;32m==> %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m!!  %s\033[0m\n' "$*"; }
die()  { printf '\033[1;31mERR %s\033[0m\n' "$*" >&2; exit 1; }

# Already installed? EXIST_MODE comes from --update / --skip-installed.
decide_existing() {  # decide_existing NAME  -> returns to update, or exits 0 when skipping
  local name="$1" a
  case "${EXIST_MODE:-}" in
    skip) echo "Skipped: $name is already installed (--skip-installed)."; exit 0 ;;
    update) return 0 ;;
  esac
  if [ "$DRY" = 1 ]; then echo "(dry-run) $name is already installed; a real run asks: skip or update."; return 0; fi
  if [ "$YES" = 1 ]; then echo "$name is already installed: updating (-y)."; return 0; fi
  [ -t 0 ] || return 0
  read -rp "$name is already installed. [S]kip or [U]pdate? [S/u] " a
  case "${a:-s}" in u|U|update|UPDATE) return 0 ;; *) echo "Skipped."; exit 0 ;; esac
}

# ---------------------------------------------------------------- target user
if [ -z "$TARGET" ]; then
  if [ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != root ]; then TARGET="$SUDO_USER"
  elif [ "$(id -un)" != root ]; then TARGET="$(id -un)"
  else TARGET="$(getent passwd | awk -F: '$3>=1000 && $3<60000 && $7 !~ /(nologin|false)$/ {print $1; exit}')"
  fi
fi
[ -n "$TARGET" ] || die "No regular user found. Create one first: adduser NAME, or use --user."
[ "$TARGET" != root ] || die "Do not run the Orca service on the root account. Use --user NAME."
if ! id "$TARGET" >/dev/null 2>&1; then
  [ "$DRY" = 1 ] && warn "(dry-run) user '$TARGET' does not exist on this machine" || die "User '$TARGET' does not exist."
fi
THOME="$(getent passwd "$TARGET" | cut -d: -f6 || true)"; THOME="${THOME:-/home/$TARGET}"
TUID="$(id -u "$TARGET" 2>/dev/null || echo 1000)"

ts_ip() { command -v tailscale >/dev/null && tailscale ip -4 2>/dev/null | head -n1 || true; }
addr_default() { local a="${ORCA_ADDR:-$(ts_ip)}"; echo "${a:-$(hostname)}"; }

make_pair() {  # make_pair [--mobile] -> prints the pairing link; retries while Orca is still starting
  local i
  for i in 1 2 3 4 5 6; do
    if runuser -u "$TARGET" -- env HOME="$THOME" XDG_RUNTIME_DIR="/run/user/$TUID" /opt/orca-server/bin/orca-ide pair "$@" --address "$(addr_default)"; then return 0; fi
    [ "$i" -lt 6 ] && { echo "  Orca is not ready yet, retrying in 5 s ($i/6)..."; sleep 5; }
  done
  return 1
}

autostart_report() {  # autostart_report -> shows whether Orca starts at boot (systemd user service + linger)
  local en lg
  en="$(runuser -u "$TARGET" -- env HOME="$THOME" XDG_RUNTIME_DIR="/run/user/$TUID" DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$TUID/bus" systemctl --user is-enabled orca-serve.service 2>&1 | head -n1 || true)"
  lg="$(loginctl show-user "$TARGET" -p Linger --value 2>/dev/null || true)"
  echo "  auto-start at boot : ${en:-unknown} (service orca-serve.service, user $TARGET)"
  echo "  runs without login : $([ "$lg" = yes ] && echo 'yes (linger on)' || echo "NO (linger off; fix: sudo loginctl enable-linger $TARGET)")"
}

# ---------------------------------------------------------------- status
if [ "$STATUS" = 1 ]; then
  if [ -x /opt/orca-server/bin/orca-ide ]; then
    printf '%-14s %-34s %s\n' orca-ide "$(/opt/orca-server/bin/orca-ide --version 2>&1 | head -n1 || echo ?)" /opt/orca-server/bin/orca-ide
    echo; echo "== Orca service =="
    runuser -u "$TARGET" -- env HOME="$THOME" XDG_RUNTIME_DIR="/run/user/$TUID" DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$TUID/bus" \
      /opt/orca-server/bin/orca-ide serve service status 2>&1 || true
    ss -ltnp 2>/dev/null | grep -E ":$ORCA_PORT\b" || echo "(port $ORCA_PORT is not listening)"
    autostart_report
  else
    printf '%-14s %-34s %s\n' orca-ide "-" "(not installed)"
  fi
  exit 0
fi

# ---------------------------------------------------------------- pair only (no install)
if [ "$PAIR_ONLY" = 1 ]; then
  [ -x /opt/orca-server/bin/orca-ide ] || die "Orca is not installed yet. Run without --pair-only."
  [ "$PAIR" = 1 ] || [ "$PAIR_MOBILE" = 1 ] || PAIR=1
  if [ -z "$ORCA_ADDR" ] && [ -z "$(ts_ip)" ]; then die "Tailscale is not up (no address for the link). Run: ./setup.sh tailscale (or pass --orca-address)"; fi
  if [ "$DRY" = 1 ]; then
    [ "$PAIR" = 1 ] && echo "[dry-run] orca-ide pair --address $(addr_default)"
    [ "$PAIR_MOBILE" = 1 ] && echo "[dry-run] orca-ide pair --mobile --address $(addr_default)"
    exit 0
  fi
  if [ "$PAIR" = 1 ]; then say "Orca pairing link: Mac (secret: anyone with this link can access the server)"; make_pair || die "Failed to create the link. Check: sudo $0 --status"; fi
  if [ "$PAIR_MOBILE" = 1 ]; then say "Orca pairing link: phone (secret: anyone with this link can access the server)"; make_pair --mobile || die "Failed to create the mobile link. Check: orca-ide pair --help"; fi
  exit 0
fi

# ---------------------------------------------------------------- already installed?
if [ -x /opt/orca-server/bin/orca-ide ]; then
  say "Orca is already installed (current setup)"
  echo "  version : $(/opt/orca-server/bin/orca-ide --version 2>&1 | head -n1 || echo ?)"
  echo "  service : $(runuser -u "$TARGET" -- env HOME="$THOME" XDG_RUNTIME_DIR="/run/user/$TUID" /opt/orca-server/bin/orca-ide serve service status 2>&1 | head -n1 || echo unknown)"
  echo "  port    : $(ss -ltnp 2>/dev/null | grep -i orca | awk '{print $4}' | paste -sd' ' - || true)"
  echo "  address : $(addr_default)"
  decide_existing "Orca"
fi

# ---------------------------------------------------------------- confirm
echo
echo "Target user : $TARGET ($THOME)"
echo "Orca        : ${ORCA_VERSION:-latest}, port $ORCA_PORT, pairing address $(addr_default)"
if [ -z "$ORCA_ADDR" ] && [ -z "$(ts_ip)" ]; then
  # Orca is reached over Tailscale (the Mac and this server stay on the same private network)
  if command -v tailscale >/dev/null 2>&1; then msg="Tailscale is installed but not logged in. Run: sudo tailscale up (or pass --orca-address)"
  else msg="Tailscale is not installed. Run first: ./setup.sh tailscale  (or: curl -fsSL https://tailscale.com/install.sh | sh && sudo tailscale up; or pass --orca-address)"; fi
  if [ "$DRY" = 1 ]; then warn "(dry-run) $msg"; else die "$msg"; fi
fi
if [ "$YES" = 0 ] && [ "$DRY" = 0 ]; then
  [ -t 0 ] || die "Non-interactive mode requires --yes."
  if [ "$ASK_OPTS" = 1 ]; then
    # menu-style questions (press Enter to keep the default in brackets)
    echo
    echo "Options (Enter = keep the default in brackets)"
    read -rp "  1) Orca version [${ORCA_VERSION:-latest}]: " v; v="${v:-${ORCA_VERSION:-latest}}"
    if [ "$v" = latest ]; then ORCA_VERSION=""; else ORCA_VERSION="${v#v}"; fi
    [[ -z "$ORCA_VERSION" || "$ORCA_VERSION" =~ ^[0-9A-Za-z._-]+$ ]] || die "Invalid version: $v"
    read -rp "  2) Port [$ORCA_PORT]: " v; ORCA_PORT="${v:-$ORCA_PORT}"
    [[ "$ORCA_PORT" =~ ^[0-9]{1,5}$ ]] && [ "$ORCA_PORT" -ge 1 ] && [ "$ORCA_PORT" -le 65535 ] || die "Invalid port: $ORCA_PORT"
    read -rp "  3) Create a pairing link for the Mac app at the end? [y/N]: " v; [ "${v:-n}" = y ] && PAIR=1 || PAIR=0
    read -rp "  4) Also create a pairing link for a phone (orca-ide pair --mobile)? [y/N]: " v; [ "${v:-n}" = y ] && PAIR_MOBILE=1 || PAIR_MOBILE=0
    echo "Orca        : ${ORCA_VERSION:-latest}, port $ORCA_PORT, pairing address $(addr_default), Mac link $([ "$PAIR" = 1 ] && echo yes || echo no), phone link $([ "$PAIR_MOBILE" = 1 ] && echo yes || echo no)"
  fi
  read -rp "Continue? [y/N] " a; [ "${a:-n}" = y ] || { echo "Cancelled."; exit 1; }
fi

# ---------------------------------------------------------------- prerequisites
need=()
for t in curl tar sha256sum; do command -v "$t" >/dev/null 2>&1 || need+=("$t"); done
if [ "${#need[@]}" -gt 0 ]; then
  say "Missing prerequisites: ${need[*]}"
  if [ "$DRY" = 1 ]; then echo "    [dry-run] apt-get install -y curl ca-certificates tar coreutils"
  elif command -v apt-get >/dev/null; then
    export DEBIAN_FRONTEND=noninteractive
    for i in 1 2 3; do apt-get -o DPkg::Lock::Timeout=600 install -y --fix-missing curl ca-certificates tar coreutils && break
      echo "apt failed ($i/3), running apt update and retrying..."; apt-get update -y || true; sleep 3; done
  else die "Install manually: ${need[*]}"; fi
fi

# ---------------------------------------------------------------- install
install_orca() {
  local arch base tmp ok
  arch=$(uname -m | sed 's/x86_64/x64/; s/aarch64/arm64/')
  case "$arch" in x64|arm64) ;; *) die "Architecture '$arch' is not supported by the Orca server build." ;; esac
  if [ -n "$ORCA_VERSION" ]; then base="https://github.com/stablyai/orca/releases/download/v$ORCA_VERSION"
  else base="https://github.com/stablyai/orca/releases/latest/download"; fi
  say "Orca server-only ($arch, ${ORCA_VERSION:-latest}) -> /opt/orca-server"
  if [ "$DRY" = 1 ]; then
    echo "    [dry-run] download $base/orca-server-linux-$arch.tar.gz + orca-server-sha256sums.txt"
    echo "    [dry-run] sha256sum --check, extract to /opt/orca-server, symlink /usr/local/bin/orca-ide"
    echo "    [dry-run] loginctl enable-linger $TARGET; orca-ide serve service install --port $ORCA_PORT"
    return 0
  fi
  tmp=$(mktemp -d)
  ( cd "$tmp"
    curl -fsSLO "$base/orca-server-linux-$arch.tar.gz" -O "$base/orca-server-sha256sums.txt" \
      || die "Orca download failed (check the version/network)."
    ok=$(sha256sum --check --ignore-missing orca-server-sha256sums.txt 2>&1) || { echo "$ok"; die "Orca checksum does NOT match. Aborted."; }
    echo "$ok" | grep -q ': OK' || die "The Orca checksum did not verify any file. Aborted."
    echo "  checksum OK"
    mkdir -p new && tar -xzf "orca-server-linux-$arch.tar.gz" -C new --strip-components=1
    [ -x new/bin/orca-ide ] || die "The tarball does not contain bin/orca-ide."
  )
  if [ -d /opt/orca-server ]; then rm -rf /opt/orca-server.old; mv /opt/orca-server /opt/orca-server.old; fi
  mv "$tmp/new" /opt/orca-server
  rm -rf "$tmp" /opt/orca-server.old
  chmod -R go-w /opt/orca-server
  ln -sf /opt/orca-server/bin/orca-ide /usr/local/bin/orca-ide
  say "Orca service (systemd user, port $ORCA_PORT)"
  loginctl enable-linger "$TARGET" || warn "enable-linger failed; the service stops when the user logs out."
  for _ in $(seq 1 15); do [ -S "/run/user/$TUID/bus" ] && break; sleep 1; done
  local env_u="XDG_RUNTIME_DIR=/run/user/$TUID DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/$TUID/bus"
  runuser -u "$TARGET" -- env HOME="$THOME" $env_u /opt/orca-server/bin/orca-ide serve service uninstall >/dev/null 2>&1 || true
  if runuser -u "$TARGET" -- env HOME="$THOME" $env_u /opt/orca-server/bin/orca-ide serve service install --port "$ORCA_PORT" --command /opt/orca-server/bin/orca-ide; then
    # make sure it starts now and on every boot (user service + linger)
    runuser -u "$TARGET" -- env HOME="$THOME" $env_u systemctl --user enable --now orca-serve.service >/dev/null 2>&1 || true
    # Orca takes a while to start: wait for the port (up to 60 s) instead of a fixed sleep
    for _ in $(seq 1 60); do ss -ltn 2>/dev/null | grep -qE ":$ORCA_PORT\b" && break; sleep 1; done
    runuser -u "$TARGET" -- env HOME="$THOME" $env_u /opt/orca-server/bin/orca-ide serve service status || true
    if ss -ltn 2>/dev/null | grep -qE ":$ORCA_PORT\b"; then
      echo "Check: Orca is listening on port $ORCA_PORT. OK"
      autostart_report
    else
      warn "Port $ORCA_PORT is not listening yet. Check: sudo -u $TARGET XDG_RUNTIME_DIR=/run/user/$TUID journalctl --user -n 30 --no-pager"
      warn "or run manually as $TARGET: orca-ide serve --pairing-address $(addr_default)"
    fi
  else
    warn "Service installation failed (is the systemd user session not ready?). SSH in as $TARGET and run:"
    warn "  orca-ide serve service install --port $ORCA_PORT --command /opt/orca-server/bin/orca-ide"
  fi
}
install_orca

# ---------------------------------------------------------------- summary
ADDR="$(addr_default)"
if [ "$PAIR" = 1 ] && [ "$DRY" = 0 ]; then
  say "Orca pairing link: Mac (secret: anyone with this link can access the server)"
  make_pair || warn "Failed to create the link; try manually (below)."
fi
if [ "$PAIR_MOBILE" = 1 ] && [ "$DRY" = 0 ]; then
  say "Orca pairing link: phone (secret: anyone with this link can access the server)"
  make_pair --mobile || warn "Failed to create the mobile link; try manually (below)."
fi

cat <<EOF

ORCA (agents run on the server, UI on the Mac)
  1. Mac and server on the same tailnet. Install the Orca app on the Mac.
  2. On the server create a link:  orca-ide pair --address $ADDR
  3. Mac: Settings -> Remote Orca Servers -> Add server -> paste the link -> Connect
     Phone: create a phone link with  orca-ide pair --mobile --address $ADDR  (the phone must be on the same tailnet)
  4. Log the agents in on the SERVER (a laptop login does not carry over): claude / codex (see ./setup.sh agents),
     or an Orca account: orca-ide account add --agent claude  |  --agent codex
  Pair commands : Mac    orca-ide pair --address $ADDR
                  Phone  orca-ide pair --mobile --address $ADDR   (more options: orca-ide pair --help)
                  Later  sudo $0 --pair-only [--pair] [--pair-mobile]   (does not reinstall)
  Revoke access : orca-ide pair devices --environment local ; orca-ide pair revoke ID --environment local
  Status        : sudo $0 --status

UPDATE : run this script again (/opt/orca-server is replaced and the service is reinstalled).
EOF
