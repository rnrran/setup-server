#!/usr/bin/env bash
# setup-monitoring.sh - Netdata agent for one server: CPU, RAM, disk, network, and
# per-user / per-process consumption. The dashboard listens on the Tailscale IP and
# localhost only. No Netdata Cloud, no claim, no account.
#
# Install source: the official Netdata apt repository (signed packages), not a
# remote install script. Anonymous telemetry is opted out by default.
set -euo pipefail

BEGIN_MARK="# BEGIN monitoring (setup-monitoring.sh)"
END_MARK="# END monitoring"
CONF_DIR="${NETDATA_CONF_DIR:-/etc/netdata}"
CONF_FILE="$CONF_DIR/netdata.conf"
OPT_OUT_FILE="$CONF_DIR/.opt-out-from-anonymous-statistics"
REPO_BASE="https://repository.netdata.cloud/repos/repoconfig/ubuntu"
REPO_URI="http://repository.netdata.cloud/repos/stable/ubuntu/"
KEY_URL="https://repository.netdata.cloud/netdatabot.gpg.key"
KEY_FPR="6E155DC153906B73765A74A99DD4A74CECFA8F4F"   # Netdatabot signing key, from the Netdata docs
KEYRING="${NETDATA_KEYRING:-/usr/share/keyrings/netdata-archive-keyring.gpg}"
SOURCES_FILE="${NETDATA_SOURCES_FILE:-/etc/apt/sources.list.d/netdata.sources}"

BIND=""
PORT=19999
SERVE=0
TELEMETRY=0          # 0 = opt out of anonymous telemetry (default), 1 = allow
DRY=0
YES=0
MODE=""              # install | status | uninstall | menu
CHANGED=0
CODENAME=""

usage() {
cat <<'EOF'
setup-monitoring.sh - Netdata dashboard for CPU, RAM, disk, network, users and processes

USAGE
  ./setup-monitoring.sh [options]              (as root, or as a regular user: sudo is automatic)
  ./setup-monitoring.sh --status               show what is running and listening
  ./setup-monitoring.sh --uninstall            remove Netdata and the managed config block

WITHOUT OPTIONS in a terminal -> small menu (install, status, uninstall).

WHAT IT DOES (install)
  1. Adds the official Netdata apt repository (signed) and installs the 'netdata' package.
  2. Opts out of anonymous telemetry (creates .opt-out-from-anonymous-statistics), unless --allow-telemetry.
  3. Writes a managed block into netdata.conf:
       [web] bind to = 127.0.0.1=dashboard <BIND>=dashboard
       [web] default port = <PORT>
     Only that block is touched. The original file is backed up once as netdata.conf.bak-setup-monitoring.
  4. Enables and starts the netdata service (restarts it when the config changed).
  5. With --serve, publishes the dashboard on the tailnet through 'tailscale serve' (HTTPS 443).

OPTIONS
  -h, --help          Show this help
  --bind ADDR         Tailscale/IPv4 address to listen on. Default: 'tailscale ip -4' (first address).
                      With no Tailscale IP, the dashboard listens on 127.0.0.1 only.
  --port N            Dashboard port (default 19999)
  --serve             Publish through 'tailscale serve' (https://<machine>.<tailnet>.ts.net)
  --allow-telemetry   Do not opt out of anonymous telemetry (default: opt out)
  --update            If Netdata is already installed, update without asking
  --skip-installed    If Netdata is already installed, show the current setup and do nothing
  --status            Show service, listening sockets, API check, telemetry and serve state
  --uninstall         Stop and purge netdata, remove the managed block and the tailscale serve entry.
                      Data in /var/lib/netdata is kept.
  --dry-run           Show the steps without changing anything
  -y, --yes           Do not ask for confirmation

NOT IN THIS VERSION
  Per-user app groups (apps_groups.conf), retention size and email alerts are not configured yet:
  their config keys were not verified against the current docs.

EXAMPLES
  ./setup-monitoring.sh                       menu
  ./setup-monitoring.sh -y --bind 100.64.237.6 --serve
  ./setup-monitoring.sh --dry-run
  ./setup-monitoring.sh --status
EOF
}

# ---------------------------------------------------------------- helpers

log()  { printf '%s\n' "$*"; }
step() { printf '\n==> %s\n' "$*"; }
warn() { printf 'WARN: %s\n' "$*" >&2; }
die()  { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
EXIST_MODE=""; CFG_OPT=0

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

# Run a command, or only print it in dry-run mode.
run() {
  if [ "$DRY" = 1 ]; then
    printf '  [dry-run] %s\n' "$*"
  else
    "$@"
  fi
}

require_root() {
  [ "$DRY" = 1 ] && return 0
  [ "$(id -u)" -eq 0 ] || die "root is required. Run with sudo, or via ./setup.sh monitoring."
}

os_check() {
  # shellcheck disable=SC1091
  . /etc/os-release
  [ "${ID:-}" = ubuntu ] || die "this script supports Ubuntu only (found: ${ID:-unknown})"
  CODENAME="${VERSION_CODENAME:-}"
  [ -n "$CODENAME" ] || die "VERSION_CODENAME is missing from /etc/os-release"
}

valid_ipv4() {
  local ip="$1" o
  [[ "$ip" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] || return 1
  IFS=. read -ra o <<<"$ip"
  for n in "${o[@]}"; do [ "$n" -le 255 ] || return 1; done
}

resolve_bind() {
  if [ -n "$BIND" ]; then
    valid_ipv4 "$BIND" || die "invalid --bind address: $BIND"
    return
  fi
  BIND="$(command -v tailscale >/dev/null 2>&1 && tailscale ip -4 2>/dev/null | head -n1 || true)"
  if [ -z "$BIND" ]; then
    local msg
    if command -v tailscale >/dev/null 2>&1; then msg="Tailscale is installed but not logged in. Run: sudo tailscale up (or pass --bind ADDR)"
    else msg="Tailscale is not installed. Run first: ./setup.sh tailscale  (or pass --bind ADDR)"; fi
    if [ "$DRY" = 1 ]; then warn "(dry-run) $msg"; else die "$msg"; fi
  fi
}

# Print the config with the managed block set to BLOCK (or removed when REMOVE=1).
# Reads $1 (may be missing). Writes the result to stdout.
render_conf() {
  CONF_IN="$1" BLOCK="${2:-}" REMOVE="${REMOVE:-0}" \
  BEGIN_MARK="$BEGIN_MARK" END_MARK="$END_MARK" python3 - <<'PY'
import os, re

path = os.environ["CONF_IN"]
begin = os.environ["BEGIN_MARK"]
end = os.environ["END_MARK"]
block = os.environ["BLOCK"].rstrip("\n")
remove = os.environ["REMOVE"] == "1"

text = open(path).read() if os.path.exists(path) else ""
text = re.sub(r"^" + re.escape(begin) + r".*?^" + re.escape(end) + r"\n?", "", text,
              flags=re.M | re.S)

if remove:
    out = text
else:
    managed = [begin] + block.split("\n") + [end]
    lines = text.splitlines()
    idx = next((i for i, l in enumerate(lines) if l.strip() == "[web]"), None)
    if idx is None:
        base = text if (not text or text.endswith("\n")) else text + "\n"
        out = base + ("\n" if text else "") + "[web]\n" + "\n".join(managed) + "\n"
    else:
        out = "\n".join(lines[:idx + 1] + managed + lines[idx + 1:]) + "\n"

print(out, end="")
PY
}

managed_block() {
  local bind_line="127.0.0.1=dashboard"
  if [ -n "$BIND" ] && [ "$BIND" != "127.0.0.1" ]; then
    bind_line="127.0.0.1=dashboard ${BIND}=dashboard"
  fi
  printf '    bind to = %s\n    default port = %s\n' "$bind_line" "$PORT"
}

# ---------------------------------------------------------------- install steps

install_package() {
  if dpkg -s netdata >/dev/null 2>&1; then
    log "  netdata package already installed"
    return
  fi

  local repoconfig="https://repository.netdata.cloud/repos/repoconfig/ubuntu/${CODENAME}/netdata-repo_latest.${CODENAME}_all.deb"

  if [ "$DRY" = 1 ]; then
    printf '  [dry-run] use the Netdata apt repository for %s (repoconfig package if published, otherwise manual signed repo)\n' "$CODENAME"
  elif dpkg -s netdata-repo >/dev/null 2>&1; then
    log "  netdata repository config already present"
  elif curl -fsI "$repoconfig" >/dev/null 2>&1; then
    local tmp; tmp="$(mktemp -d)"
    curl -fsSL -o "$tmp/netdata-repo.deb" "$repoconfig"
    DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=600 install -y "$tmp/netdata-repo.deb"
    rm -rf "$tmp"
    log "  repository added from repoconfig package"
  else
    add_manual_repo
  fi

  run apt-get -o DPkg::Lock::Timeout=600 update
  run env DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=600 install -y netdata
  CHANGED=1
}

# Manual signed repository (documented fallback for releases without a repoconfig package).
# The suite must exist at REPO_URI; the key fingerprint is checked before it is trusted.
add_manual_repo() {
  local suite_url="${REPO_URI}${CODENAME}/Release"
  curl -fsI "$suite_url" >/dev/null 2>&1 || die "Netdata repository has no suite '${CODENAME}' at ${REPO_URI}"

  local tmp; tmp="$(mktemp -d)"
  curl -fsSL -o "$tmp/netdata.key" "$KEY_URL"
  command -v gpg >/dev/null 2>&1 || DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=600 install -y gnupg
  local fpr
  fpr="$(gpg --batch --show-keys --with-colons "$tmp/netdata.key" | awk -F: '$1=="fpr"{print $10; exit}')"
  [ "$fpr" = "$KEY_FPR" ] || { rm -rf "$tmp"; die "Netdata key fingerprint mismatch: got '${fpr}', expected '${KEY_FPR}'"; }
  gpg --batch --yes --dearmor -o "$KEYRING" "$tmp/netdata.key"
  chmod 0644 "$KEYRING"

  cat > "$tmp/netdata.sources" <<SRC
Types: deb
URIs: ${REPO_URI}
Suites: ${CODENAME}/
Signed-By: ${KEYRING}
By-Hash: Yes
Enabled: Yes
SRC
  install -m 0644 "$tmp/netdata.sources" "$SOURCES_FILE"
  rm -rf "$tmp"
  log "  repository added (manual signed source, suite ${CODENAME}/, key ${KEY_FPR})"
}

apply_telemetry() {
  if [ "$TELEMETRY" = 1 ]; then
    if [ -f "$OPT_OUT_FILE" ]; then
      run rm -f "$OPT_OUT_FILE"; CHANGED=1
    else
      log "  anonymous telemetry: allowed (--allow-telemetry)"
    fi
    return
  fi
  if [ -f "$OPT_OUT_FILE" ]; then
    log "  anonymous telemetry: already opted out"
    return
  fi
  run install -d -m 0755 "$CONF_DIR"
  run touch "$OPT_OUT_FILE"
  CHANGED=1
  if [ "$DRY" = 1 ]; then
    log "  anonymous telemetry: would opt out"
  else
    log "  anonymous telemetry: opted out"
  fi
}

apply_config() {
  local block tmp
  block="$(managed_block)"
  tmp="$(mktemp)"
  render_conf "$CONF_FILE" "$block" > "$tmp"

  if [ -f "$CONF_FILE" ] && cmp -s "$tmp" "$CONF_FILE"; then
    log "  netdata.conf managed block already up to date"
    rm -f "$tmp"
    return
  fi

  if [ "$DRY" = 1 ]; then
    printf '  [dry-run] write managed block to %s (bind: 127.0.0.1 %s, port: %s)\n' \
      "$CONF_FILE" "${BIND:-}" "$PORT"
    rm -f "$tmp"
    CHANGED=1
    return
  fi

  install -d -m 0755 "$CONF_DIR"
  if [ -f "$CONF_FILE" ] && [ ! -f "$CONF_FILE.bak-setup-monitoring" ]; then
    cp -p "$CONF_FILE" "$CONF_FILE.bak-setup-monitoring"
  fi
  install -m 0644 "$tmp" "$CONF_FILE"
  rm -f "$tmp"
  CHANGED=1
  log "  netdata.conf managed block written"
}

apply_service() {
  run systemctl enable --now netdata
  if [ "$CHANGED" = 1 ]; then
    run systemctl restart netdata
  fi
}

apply_serve() {
  if [ "$SERVE" != 1 ]; then
    log "  tailscale serve: not requested (use --serve)"
    return
  fi
  command -v tailscale >/dev/null 2>&1 || die "tailscale is not installed; --serve needs it"
  run tailscale serve --bg --https=443 "http://127.0.0.1:${PORT}"
}

# ---------------------------------------------------------------- status

show_status() {
  step "Status"
  if systemctl is-active --quiet netdata 2>/dev/null; then
    log "  service: active"
  else
    log "  service: NOT active"
  fi
  if systemctl is-enabled --quiet netdata 2>/dev/null; then
    log "  enabled at boot: yes"
  else
    log "  enabled at boot: no"
  fi

  local listen
  listen="$(ss -ltn 2>/dev/null | awk '{print $4}' | grep -E ":${PORT}\$" || true)"
  log "  listening on port ${PORT}:"
  if [ -n "$listen" ]; then
    printf '    %s\n' $listen
    if printf '%s\n' "$listen" | grep -E '^(0\.0\.0\.0|\*|\[::\]):' >/dev/null; then
      warn "dashboard is listening on all addresses; expected only the Tailscale IP and 127.0.0.1"
    fi
  else
    log "    (nothing)"
  fi

  if curl -fsS "http://127.0.0.1:${PORT}/api/v1/info" >/dev/null 2>&1; then
    log "  API on 127.0.0.1: ok"
  else
    log "  API on 127.0.0.1: not reachable"
  fi
  if [ -n "$BIND" ]; then
    if curl -fsS "http://${BIND}:${PORT}/api/v1/info" >/dev/null 2>&1; then
      log "  API on ${BIND}: ok"
    else
      log "  API on ${BIND}: not reachable"
    fi
  fi

  if [ -f "$OPT_OUT_FILE" ]; then
    log "  anonymous telemetry: opted out"
  else
    log "  anonymous telemetry: NOT opted out"
  fi
  if grep -qF "$BEGIN_MARK" "$CONF_FILE" 2>/dev/null; then
    log "  managed config block: present"
  else
    log "  managed config block: missing"
  fi
  if command -v tailscale >/dev/null 2>&1; then
    log "  tailscale serve:"
    tailscale serve status 2>/dev/null | sed 's/^/    /' || log "    (unavailable)"
  fi
}

# ---------------------------------------------------------------- uninstall

uninstall() {
  require_root
  step "Uninstall"
  if command -v tailscale >/dev/null 2>&1; then
    run tailscale serve --https=443 "http://127.0.0.1:${PORT}" off || true
  fi
  if dpkg -s netdata >/dev/null 2>&1; then
    run systemctl disable --now netdata || true
  else
    log "  netdata package not installed"
  fi
  if [ -f "$CONF_FILE" ] && grep -qF "$BEGIN_MARK" "$CONF_FILE"; then
    if [ "$DRY" = 1 ]; then
      log "  [dry-run] remove managed block from $CONF_FILE"
    else
      local tmp; tmp="$(mktemp)"
      REMOVE=1 render_conf "$CONF_FILE" "" > "$tmp"
      install -m 0644 "$tmp" "$CONF_FILE"
      rm -f "$tmp"
      log "  managed block removed from $CONF_FILE"
    fi
  fi
  if dpkg -s netdata >/dev/null 2>&1; then
    run env DEBIAN_FRONTEND=noninteractive apt-get purge -y netdata
  fi
  log "  data kept in /var/lib/netdata (delete manually if you do not need the history)"
}

# ---------------------------------------------------------------- install

install_all() {
  require_root
  os_check

  if dpkg -s netdata >/dev/null 2>&1; then
    step "Netdata is already installed (current setup)"
    log "  version: $(netdata -v 2>/dev/null | head -n1 || echo '?')"
    show_status
    decide_existing "Netdata"
  fi

  resolve_bind

  step "1. Netdata package (apt, Ubuntu ${CODENAME})"
  install_package

  step "2. Anonymous telemetry"
  apply_telemetry

  step "3. netdata.conf managed block (bind: 127.0.0.1 ${BIND:-}, port: ${PORT})"
  apply_config

  step "4. Service"
  apply_service

  step "5. tailscale serve"
  apply_serve

  if [ "$DRY" = 0 ]; then
    step "6. Verify"
    show_status
  fi

  printf '\nDone. Dashboard: http://%s:%s/' "${BIND:-127.0.0.1}" "$PORT"
  [ "$SERVE" = 1 ] && printf '  (and the tailscale serve HTTPS URL)'
  printf '\n'
}

menu() {
  printf '\nMonitoring (Netdata)\n'
  printf '  1) Install or update\n'
  printf '  2) Status\n'
  printf '  3) Uninstall\n'
  printf '  q) Quit\n'
  local c
  read -rp "Choose: " c
  case "$c" in
    1) MODE=install ;;
    2) MODE=status ;;
    3) MODE=uninstall ;;
    *) exit 0 ;;
  esac
}

# ---------------------------------------------------------------- options

# Tests source this file with SETUP_MONITORING_SOURCE_ONLY=1 to use the functions alone.
if [ "${SETUP_MONITORING_SOURCE_ONLY:-0}" != 1 ]; then

HAS_OPT=0
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --bind) shift; BIND="${1:?--bind needs an address}"; HAS_OPT=1; CFG_OPT=1 ;;
    --port) shift; PORT="${1:?--port needs a number}"; HAS_OPT=1; CFG_OPT=1 ;;
    --serve) SERVE=1; HAS_OPT=1; CFG_OPT=1 ;;
    --allow-telemetry) TELEMETRY=1; HAS_OPT=1; CFG_OPT=1 ;;
    --update) EXIST_MODE=update; HAS_OPT=1 ;;
    --skip-installed) EXIST_MODE=skip; HAS_OPT=1 ;;
    --status) MODE=status ;;
    --uninstall) MODE=uninstall ;;
    --dry-run) DRY=1; HAS_OPT=1 ;;
    -y|--yes) YES=1; HAS_OPT=1 ;;
    *) printf 'Unknown option: %s\n\n' "$1"; usage; exit 1 ;;
  esac
  shift
done

# explicit config options mean the user wants to (re)configure
[ -n "$EXIST_MODE" ] || [ "$CFG_OPT" = 0 ] || EXIST_MODE=update

[[ "$PORT" =~ ^[0-9]+$ ]] && [ "$PORT" -ge 1 ] && [ "$PORT" -le 65535 ] || die "invalid --port: $PORT"

if [ -z "$MODE" ]; then
  if [ "$HAS_OPT" = 1 ]; then
    MODE=install
  elif [ -t 0 ] && [ -t 1 ]; then
    MODE=menu
  else
    usage; exit 0
  fi
fi

if [ "$MODE" = menu ]; then menu; fi

case "$MODE" in
  status)
    resolve_bind
    show_status
    ;;
  uninstall)
    if [ "$YES" = 0 ] && [ "$DRY" = 0 ] && [ -t 0 ]; then
      read -rp "Remove Netdata and the managed config? [y/N] " ans
      case "${ans:-n}" in y|Y|yes|YES) ;; *) echo "Cancelled."; exit 1 ;; esac
    fi
    uninstall
    ;;
  install)
    if [ "$YES" = 0 ] && [ "$DRY" = 0 ] && [ -t 0 ] && ! dpkg -s netdata >/dev/null 2>&1; then
      read -rp "Install or update Netdata on this server? [Y/n] " ans
      case "${ans:-y}" in y|Y|yes|YES) ;; *) echo "Cancelled."; exit 1 ;; esac
    fi
    install_all
    ;;
esac

fi
