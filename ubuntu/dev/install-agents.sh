#!/usr/bin/env bash
# install-agents.sh - install coding agent harnesses on a server: Claude Code, Codex CLI, Antigravity CLI (agy), OpenCode, Orca (server)
# Run as root or a regular user (sudo is used automatically). OAuth login stays manual (see end of output).
set -euo pipefail

usage() {
cat <<'EOF'
install-agents.sh - install coding agent harnesses on a headless server

USAGE
  ./install-agents.sh [options]          (as root, or as a regular user: sudo is automatic)

WITHOUT OPTIONS in a terminal -> checklist (arrows, space = select, Enter = continue).

COMPONENTS
  claude   Claude Code      official installer (https://claude.ai/install.sh) -> ~/.local/bin/claude
  codex    Codex CLI        official installer (https://chatgpt.com/codex/install.sh)
  agy      Antigravity CLI  official installer (https://antigravity.google/cli/install.sh) -> ~/.local/bin/agy
  opencode OpenCode         official installer (https://opencode.ai/install) -> ~/.local/bin/opencode
  orca     Orca server      server-only build (GitHub tarball, sha256 verified) -> /opt/orca-server,
                            runs as a systemd service owned by the user; paired from Orca on the Mac over Tailscale

OPTIONS
  -h, --help            Show this help
  --user NAME           Target user (default: SUDO_USER, then the current user). Must not be root.
  --only LIST           Only these components, comma-separated (e.g. --only claude,codex)
  --skip-claude | --skip-codex | --skip-agy | --skip-opencode | --skip-orca
  --orca-version VER    Install a specific Orca version (e.g. 1.2.3). Default: latest
  --orca-port PORT      Orca service port (default 6768)
  --orca-address ADDR   Address for the pairing link (default: Tailscale IP, then hostname)
  --pair                Create an Orca pairing link at the end (the link is an access key, do not share it)
  --no-tui              Disable the checklist
  --dry-run             Show the steps without changing anything
  -y, --yes             Do not ask for confirmation
  --status              Show the version/location of each component and the Orca service status

EXAMPLES
  ./install-agents.sh
  ./install-agents.sh --only claude,codex,agy -y
  ./install-agents.sh --only orca --orca-address 100.64.237.6 --pair
  ./install-agents.sh --user rnrran --dry-run

NOTES
  - Everything is installed AS the target user (not root), so config and logins live in that user's home.
  - Running again = updating to the latest version (the official installers are idempotent).
  - This script does not log in. See the headless login guide at the end of the output.
EOF
}

ORIG_ARGS=("$@")
TARGET=""; ONLY=""; DRY=0; YES=0; NO_TUI=0; STATUS=0; PAIR=0
DO_CLAUDE=1; DO_CODEX=1; DO_AGY=1; DO_OPENCODE=1; DO_ORCA=1
ORCA_VERSION=""; ORCA_PORT=6768; ORCA_ADDR=""
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --user) shift; TARGET="${1:?--user needs a value}" ;;
    --only) shift; ONLY="${1:?--only needs a value}" ;;
    --skip-claude) DO_CLAUDE=0 ;;
    --skip-codex) DO_CODEX=0 ;;
    --skip-agy) DO_AGY=0 ;;
    --skip-opencode) DO_OPENCODE=0 ;;
    --skip-orca) DO_ORCA=0 ;;
    --orca-version) shift; ORCA_VERSION="${1:?--orca-version needs a value}"; ORCA_VERSION="${ORCA_VERSION#v}" ;;
    --orca-port) shift; ORCA_PORT="${1:?--orca-port needs a value}" ;;
    --orca-address) shift; ORCA_ADDR="${1:?--orca-address needs a value}" ;;
    --pair) PAIR=1 ;;
    --no-tui) NO_TUI=1 ;;
    --dry-run) DRY=1 ;;
    -y|--yes) YES=1 ;;
    --status) STATUS=1 ;;
    *) echo "Unknown option: $1"; echo; usage; exit 1 ;;
  esac
  shift
done

[[ "$ORCA_PORT" =~ ^[0-9]{1,5}$ ]] && [ "$ORCA_PORT" -ge 1 ] && [ "$ORCA_PORT" -le 65535 ] || { echo "--orca-port is invalid"; exit 1; }
[ -z "$ORCA_VERSION" ] || [[ "$ORCA_VERSION" =~ ^[0-9A-Za-z._-]+$ ]] || { echo "--orca-version is invalid"; exit 1; }
[ -z "$ORCA_ADDR" ] || [[ "$ORCA_ADDR" =~ ^[A-Za-z0-9._:-]+$ ]] || { echo "--orca-address is invalid"; exit 1; }
[ -z "$TARGET" ] || [[ "$TARGET" =~ ^[a-z_][a-z0-9_-]{0,31}$ ]] || { echo "Invalid user name: $TARGET"; exit 1; }

ONLY_GIVEN=0
if [ -n "$ONLY" ]; then
  ONLY_GIVEN=1; DO_CLAUDE=0; DO_CODEX=0; DO_AGY=0; DO_OPENCODE=0; DO_ORCA=0
  IFS=, read -ra _o <<<"$ONLY"
  for c in "${_o[@]}"; do
    case "$c" in
      claude) DO_CLAUDE=1 ;; codex) DO_CODEX=1 ;; agy) DO_AGY=1 ;; opencode) DO_OPENCODE=1 ;; orca) DO_ORCA=1 ;;
      *) echo "Unknown component in --only: $c (claude|codex|agy|opencode|orca)"; exit 1 ;;
    esac
  done
fi

if [ "$(id -u)" -ne 0 ] && [ "$DRY" = 0 ]; then
  command -v sudo >/dev/null || { echo "Requires root or sudo."; exit 1; }
  exec sudo -E bash "$0" ${ORIG_ARGS[@]+"${ORIG_ARGS[@]}"}
fi

say()  { printf '\033[1;32m==> %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m!!  %s\033[0m\n' "$*"; }
die()  { printf '\033[1;31mERR %s\033[0m\n' "$*" >&2; exit 1; }
trap 'printf "\033[?25h"' EXIT

# ---------------------------------------------------------------- target user
if [ -z "$TARGET" ]; then
  if [ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != root ]; then TARGET="$SUDO_USER"
  elif [ "$(id -un)" != root ]; then TARGET="$(id -un)"
  else TARGET="$(getent passwd | awk -F: '$3>=1000 && $3<60000 && $7 !~ /(nologin|false)$/ {print $1; exit}')"
  fi
fi
[ -n "$TARGET" ] || die "No regular user found. Create one first: adduser NAME, or use --user."
[ "$TARGET" != root ] || die "Do not install the harnesses on the root account. Use --user NAME."
if ! id "$TARGET" >/dev/null 2>&1; then
  [ "$DRY" = 1 ] && warn "(dry-run) user '$TARGET' does not exist on this machine" || die "User '$TARGET' does not exist."
fi
THOME="$(getent passwd "$TARGET" | cut -d: -f6 || true)"; THOME="${THOME:-/home/$TARGET}"
TUID="$(id -u "$TARGET" 2>/dev/null || echo 1000)"

as_user() {  # as_user 'command'  -> run as the target user in a login shell
  if [ "$(id -u)" -eq 0 ]; then
    runuser -u "$TARGET" -- env HOME="$THOME" bash -lc "$1"
  else
    bash -lc "$1"
  fi
}
step() { # step "Title" 'command-as-user'
  say "$1"
  if [ "$DRY" = 1 ]; then echo "    [dry-run] ($TARGET) $2"; return 0; fi
  as_user "$2"
}

ver_of() {  # ver_of command -> version line or "-"
  as_user "export PATH=\"\$HOME/.local/bin:\$PATH\"; command -v $1 >/dev/null 2>&1 && { $1 --version 2>&1 | head -n1; } || echo '-'" 2>/dev/null || echo '-'
}
path_of() {
  as_user "export PATH=\"\$HOME/.local/bin:\$PATH\"; command -v $1 2>/dev/null || true" 2>/dev/null || true
}

ts_ip() { command -v tailscale >/dev/null && tailscale ip -4 2>/dev/null | head -n1 || true; }
addr_default() { local a="${ORCA_ADDR:-$(ts_ip)}"; echo "${a:-$(hostname)}"; }

# ---------------------------------------------------------------- status
if [ "$STATUS" = 1 ]; then
  printf '%-14s %-34s %s\n' COMPONENT VERSION LOCATION
  for c in claude codex agy opencode; do printf '%-14s %-34s %s\n' "$c" "$(ver_of "$c")" "$(path_of "$c")"; done
  if [ -x /opt/orca-server/bin/orca-ide ]; then
    printf '%-14s %-34s %s\n' orca-ide "$(/opt/orca-server/bin/orca-ide --version 2>&1 | head -n1 || echo ?)" /opt/orca-server/bin/orca-ide
    echo; echo "== Orca service =="
    runuser -u "$TARGET" -- env HOME="$THOME" XDG_RUNTIME_DIR="/run/user/$TUID" DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$TUID/bus" \
      /opt/orca-server/bin/orca-ide serve service status 2>&1 || true
    ss -ltnp 2>/dev/null | grep -E ":$ORCA_PORT\b" || echo "(port $ORCA_PORT is not listening)"
  else
    printf '%-14s %-34s %s\n' orca-ide "-" "(not installed)"
  fi
  exit 0
fi

# ---------------------------------------------------------------- checklist
TUI=0
if [ "$NO_TUI" = 0 ] && [ "$YES" = 0 ] && [ "$ONLY_GIVEN" = 0 ] && [ -t 0 ] && [ -t 1 ]; then TUI=1; fi

checklist() {  # checklist "Title" ; uses C_LABEL[] and C_ON[] ; returns 1 if cancelled
  local title="$1" n=${#C_LABEL[@]} sel=0 i key rest
  printf '\n\033[1m%s\033[0m\n\033[2m(up/down move, space select/deselect, a all, Enter continue, q cancel)\033[0m\n' "$title"
  printf '\033[?25l'
  while true; do
    for i in "${!C_LABEL[@]}"; do
      local mark="[ ]"; [ "${C_ON[$i]}" = 1 ] && mark="[x]"
      if [ "$i" -eq "$sel" ]; then printf '\033[2K\033[7m ❯ %s %s \033[0m\n' "$mark" "${C_LABEL[$i]}"
      else printf '\033[2K    %s %s\n' "$mark" "${C_LABEL[$i]}"; fi
    done
    IFS= read -rsn1 key || key=q
    if [ "$key" = $'\e' ]; then rest=""; IFS= read -rsn2 -t 0.05 rest || true; key="$key$rest"; fi
    case "$key" in
      $'\e[A'|k) sel=$(( (sel - 1 + n) % n )) ;;
      $'\e[B'|j) sel=$(( (sel + 1) % n )) ;;
      ' ') if [ "${C_ON[$sel]}" = 1 ]; then C_ON[$sel]=0; else C_ON[$sel]=1; fi ;;
      a|A) local all=1; for i in "${!C_ON[@]}"; do [ "${C_ON[$i]}" = 1 ] || all=0; done
           for i in "${!C_ON[@]}"; do C_ON[$i]=$((1 - all)); done ;;
      '') break ;;
      q|Q|$'\e') printf '\033[?25h'; return 1 ;;
    esac
    printf '\033[%dA' "$n"
  done
  printf '\033[?25h'
}

if [ "$TUI" = 1 ]; then
  C_LABEL=("Claude Code      (claude)" "Codex CLI        (codex)" "Antigravity CLI  (agy)" "OpenCode         (opencode)" "Orca server       (orca-ide, systemd service + Tailscale)")
  C_ON=("$DO_CLAUDE" "$DO_CODEX" "$DO_AGY" "$DO_OPENCODE" "$DO_ORCA")
  checklist "Choose the harnesses to install for user '$TARGET'" || { echo "Cancelled."; exit 1; }
  DO_CLAUDE=${C_ON[0]}; DO_CODEX=${C_ON[1]}; DO_AGY=${C_ON[2]}; DO_OPENCODE=${C_ON[3]}; DO_ORCA=${C_ON[4]}
fi
[ $((DO_CLAUDE + DO_CODEX + DO_AGY + DO_OPENCODE + DO_ORCA)) -gt 0 ] || die "No component selected."

pick() { [ "$1" = 1 ] && echo yes || echo -; }
echo
echo "Target user : $TARGET ($THOME)"
echo "Components : claude=$(pick $DO_CLAUDE) codex=$(pick $DO_CODEX) agy=$(pick $DO_AGY) opencode=$(pick $DO_OPENCODE) orca=$(pick $DO_ORCA)"
[ "$DO_ORCA" = 1 ] && echo "Orca       : ${ORCA_VERSION:-latest}, port $ORCA_PORT, pairing address $(addr_default)"
if [ "$YES" = 0 ] && [ "$DRY" = 0 ]; then
  [ -t 0 ] || die "Non-interactive mode requires --yes."
  read -rp "Continue? [y/N] " a; [ "${a:-n}" = y ] || { echo "Cancelled."; exit 1; }
fi

# ---------------------------------------------------------------- prerequisites
need=()
for t in curl git tar sha256sum; do command -v "$t" >/dev/null 2>&1 || need+=("$t"); done
if [ "${#need[@]}" -gt 0 ]; then
  say "Missing prerequisites: ${need[*]}"
  if [ "$DRY" = 1 ]; then echo "    [dry-run] apt-get install -y curl git ca-certificates tar coreutils"
  elif command -v apt-get >/dev/null; then
    export DEBIAN_FRONTEND=noninteractive
    for i in 1 2 3; do apt-get install -y --fix-missing curl git ca-certificates tar coreutils && break
      echo "apt failed ($i/3), running apt update and retrying..."; apt-get update -y || true; sleep 3; done
  else die "Install manually: ${need[*]}"; fi
fi

# PATH ~/.local/bin for login shells and non-interactive SSH (ssh host claude ...)
ensure_path() {
  say "Making sure ~/.local/bin is in PATH ($TARGET)"
  if [ "$DRY" = 1 ]; then echo "    [dry-run] PATH block in $THOME/.bashrc (at the top) and $THOME/.profile"; return 0; fi
  local B='# BEGIN agents-path (install-agents.sh)
case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *) export PATH="$HOME/.local/bin:$PATH" ;; esac
# END agents-path'
  local f tmp
  for f in "$THOME/.bashrc" "$THOME/.profile"; do
    [ -e "$f" ] || { : > "$f"; chown "$TARGET:" "$f" 2>/dev/null || true; }
    grep -q 'BEGIN agents-path' "$f" && continue
    tmp=$(mktemp)
    if [ "$f" = "$THOME/.bashrc" ]; then { printf '%s\n\n' "$B"; cat "$f"; } > "$tmp"   # before Ubuntu's default non-interactive 'return'
    else { cat "$f"; printf '\n%s\n' "$B"; } > "$tmp"; fi
    cat "$tmp" > "$f"; rm -f "$tmp"
  done
}
ensure_path

# ---------------------------------------------------------------- components
if [ "$DO_CLAUDE" = 1 ]; then
  step "Claude Code (official installer)" 'curl -fsSL https://claude.ai/install.sh | bash'
fi
if [ "$DO_CODEX" = 1 ]; then
  step "Codex CLI (official installer)" 'curl -fsSL https://chatgpt.com/codex/install.sh | sh'
fi
if [ "$DO_AGY" = 1 ]; then
  step "Antigravity CLI / agy (official installer)" 'curl -fsSL https://antigravity.google/cli/install.sh | bash'
fi

if [ "$DO_OPENCODE" = 1 ]; then
  # XDG_BIN_DIR makes the installer put the binary in ~/.local/bin (not ~/.opencode/bin)
  step "OpenCode (official installer)" 'mkdir -p "$HOME/.local/bin"; XDG_BIN_DIR="$HOME/.local/bin" curl -fsSL https://opencode.ai/install | XDG_BIN_DIR="$HOME/.local/bin" bash'
fi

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
    sleep 3
    runuser -u "$TARGET" -- env HOME="$THOME" $env_u /opt/orca-server/bin/orca-ide serve service status || true
    if ss -ltn 2>/dev/null | grep -qE ":$ORCA_PORT\b"; then
      echo "Check: Orca is listening on port $ORCA_PORT. OK"
    else
      warn "Port $ORCA_PORT is not listening yet. Check: sudo -u $TARGET XDG_RUNTIME_DIR=/run/user/$TUID journalctl --user -n 30 --no-pager"
      warn "or run manually as $TARGET: orca-ide serve --pairing-address $(addr_default)"
    fi
  else
    warn "Service installation failed (is the systemd user session not ready?). SSH in as $TARGET and run:"
    warn "  orca-ide serve service install --port $ORCA_PORT --command /opt/orca-server/bin/orca-ide"
  fi
}
if [ "$DO_ORCA" = 1 ]; then install_orca; fi

# ---------------------------------------------------------------- summary
echo
say "Result"
if [ "$DRY" = 1 ]; then
  echo "(dry-run: nothing was installed)"
else
  printf '%-14s %s\n' claude "$(ver_of claude)" codex "$(ver_of codex)" agy "$(ver_of agy)" opencode "$(ver_of opencode)"
  [ "$DO_ORCA" = 1 ] && printf '%-14s %s\n' orca-ide "$(/opt/orca-server/bin/orca-ide --version 2>&1 | head -n1 || echo '-')"
  for c in claude codex agy opencode; do
    eval "d=\$DO_$(echo "$c" | tr a-z A-Z)"
    [ "${d:-0}" = 1 ] && [ "$(ver_of "$c")" = "-" ] && warn "$c not found in PATH. Open a new SSH session (or: source ~/.bashrc) and check again."
  done
fi

ADDR="$(addr_default)"
if [ "$PAIR" = 1 ] && [ "$DO_ORCA" = 1 ] && [ "$DRY" = 0 ]; then
  say "Orca pairing link (secret: anyone with this link can access the server)"
  runuser -u "$TARGET" -- env HOME="$THOME" XDG_RUNTIME_DIR="/run/user/$TUID" /opt/orca-server/bin/orca-ide pair --address "$ADDR" || warn "Failed to create the link; try manually (below)."
fi

cat <<EOF

LOGIN (once per tool, as '$TARGET' in an SSH session; the server has no browser)
  Claude Code : claude              -> choose login, open the URL in the Mac browser, paste the code into the terminal
  Codex       : codex login --device-auth   -> open the URL on the Mac, enter the device code
  agy         : agy                 -> detects SSH, prints a URL; paste the code from the browser
                (without keyring/desktop: use GEMINI_API_KEY + "modelProvider": "gemini" in
                 ~/.gemini/antigravity-cli/settings.json, or AGY_ADC_AUTH=true)
  OpenCode    : opencode auth login   -> pick a provider, follow the steps (or enter an API key)
  Git/GitHub  : run github-ssh-setup.sh if you have not yet

ORCA (agents run on the server, UI on the Mac)
  1. Mac and server on the same tailnet. Install the Orca app on the Mac.
  2. On the server create a link:  orca-ide pair --address $ADDR
  3. Mac: Settings -> Remote Orca Servers -> Add server -> paste the link -> Connect
  4. Log the agents in on the SERVER (a laptop login does not carry over): claude / codex above,
     or an Orca account: orca-ide account add --agent claude  |  --agent codex
  Revoke access : orca-ide pair devices --environment local ; orca-ide pair revoke ID --environment local
  Status        : sudo $0 --status

UPDATE : run this script again (Orca: /opt/orca-server is replaced and the service is reinstalled).
EOF
