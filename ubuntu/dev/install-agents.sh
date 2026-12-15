#!/usr/bin/env bash
# install-agents.sh - install coding agent harnesses on a server: Claude Code, Codex CLI, Antigravity CLI (agy), OpenCode
# Run as root or a regular user (sudo is used automatically). OAuth login stays manual (see end of output).
# The Orca server is a separate setup: ubuntu/dev/install-orca.sh (run it after this one).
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

  The Orca server is not part of this script: ./setup.sh orca (ubuntu/dev/install-orca.sh).

OPTIONS
  -h, --help            Show this help
  --user NAME           Target user (default: SUDO_USER, then the current user). Must not be root.
  --only LIST           Only these components, comma-separated (e.g. --only claude,codex)
  --skip-claude | --skip-codex | --skip-agy | --skip-opencode
  --no-tui              Disable the checklist
  --dry-run             Show the steps without changing anything
  -y, --yes             Do not ask for confirmation
  --status              Show the version/location of each component
  --update              Update components that are already installed without asking
  --skip-installed      Leave components that are already installed alone (install only the missing ones)

EXAMPLES
  ./install-agents.sh
  ./install-agents.sh --only claude,codex,agy -y
  ./install-agents.sh --user rnrran --dry-run

NOTES
  - Everything is installed AS the target user (not root), so config and logins live in that user's home.
  - Components that are already installed are listed with their version; you choose skip or update (-y updates).
  - Running again = updating to the latest version (the official installers are idempotent).
  - This script does not log in. See the headless login guide at the end of the output.
EOF
}

ORIG_ARGS=("$@")
EXIST_MODE=""; TARGET=""; ONLY=""; DRY=0; YES=0; NO_TUI=0; STATUS=0
DO_CLAUDE=1; DO_CODEX=1; DO_AGY=1; DO_OPENCODE=1
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --user) shift; TARGET="${1:?--user needs a value}" ;;
    --only) shift; ONLY="${1:?--only needs a value}" ;;
    --skip-claude) DO_CLAUDE=0 ;;
    --skip-codex) DO_CODEX=0 ;;
    --skip-agy) DO_AGY=0 ;;
    --skip-opencode) DO_OPENCODE=0 ;;
    --no-tui) NO_TUI=1 ;;
    --dry-run) DRY=1 ;;
    -y|--yes) YES=1 ;;
    --status) STATUS=1 ;;
    --update) EXIST_MODE=update ;;
    --skip-installed) EXIST_MODE=skip ;;
    *) echo "Unknown option: $1"; echo; usage; exit 1 ;;
  esac
  shift
done

[ -z "$TARGET" ] || [[ "$TARGET" =~ ^[a-z_][a-z0-9_-]{0,31}$ ]] || { echo "Invalid user name: $TARGET"; exit 1; }

ONLY_GIVEN=0
if [ -n "$ONLY" ]; then
  ONLY_GIVEN=1; DO_CLAUDE=0; DO_CODEX=0; DO_AGY=0; DO_OPENCODE=0
  IFS=, read -ra _o <<<"$ONLY"
  for c in "${_o[@]}"; do
    case "$c" in
      claude) DO_CLAUDE=1 ;; codex) DO_CODEX=1 ;; agy) DO_AGY=1 ;; opencode) DO_OPENCODE=1 ;;
      *) echo "Unknown component in --only: $c (claude|codex|agy|opencode)"; exit 1 ;;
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
trap 'printf "\033[?25h\033[?7h"' EXIT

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

# ---------------------------------------------------------------- status
if [ "$STATUS" = 1 ]; then
  printf '%-14s %-34s %s\n' COMPONENT VERSION LOCATION
  for c in claude codex agy opencode; do printf '%-14s %-34s %s\n' "$c" "$(ver_of "$c")" "$(path_of "$c")"; done
  exit 0
fi

# ---------------------------------------------------------------- checklist
TUI=0
if [ "$NO_TUI" = 0 ] && [ "$YES" = 0 ] && [ "$ONLY_GIVEN" = 0 ] && [ -t 0 ] && [ -t 1 ]; then TUI=1; fi

checklist() {  # returns 1 if cancelled
  # Draws on the alternate screen and repaints from the top-left each time, so terminal scrolling
  # (mouse wheel, a list taller than the window) cannot leave duplicated lines behind.
  local title="$1" n=${#C_LABEL[@]} sel=0 top=0 i key rest rows vis rc=0
  printf '\033[?1049h\033[?25l\033[?7l'
  trap 'printf "\033[?25h\033[?7h\033[?1049l"' EXIT; trap 'exit 130' INT TERM
  while true; do
    rows=$(tput lines 2>/dev/null || echo 24); vis=$((rows - 4)); [ "$vis" -ge 3 ] || vis=3; [ "$vis" -le "$n" ] || vis=$n
    [ "$sel" -ge "$top" ] || top=$sel
    [ "$sel" -lt $((top + vis)) ] || top=$((sel - vis + 1))
    printf '\033[H\033[J\033[1m%s\033[0m\n\033[2m(up/down move, space select/deselect, a all, Enter continue, q cancel)\033[0m\n' "$title"
    for ((i = top; i < top + vis; i++)); do
      local mark="[ ]"; [ "${C_ON[$i]}" = 1 ] && mark="[x]"
      if [ "$i" -eq "$sel" ]; then printf '\033[7m ❯ %s %s \033[0m\n' "$mark" "${C_LABEL[$i]}"
      else printf '    %s %s\n' "$mark" "${C_LABEL[$i]}"; fi
    done
    [ "$vis" -ge "$n" ] || printf '\033[2m  (%d-%d of %d)\033[0m\n' $((top + 1)) $((top + vis)) "$n"
    IFS= read -rsn1 key || key=q
    if [ "$key" = $'\e' ]; then rest=""; IFS= read -rsn2 -t 0.05 rest || true; key="$key$rest"; fi
    case "$key" in
      $'\e[A'|k) sel=$(( (sel - 1 + n) % n )) ;;
      $'\e[B'|j) sel=$(( (sel + 1) % n )) ;;
      ' ') if [ "${C_ON[$sel]}" = 1 ]; then C_ON[$sel]=0; else C_ON[$sel]=1; fi ;;
      a|A) local all=1; for i in "${!C_ON[@]}"; do [ "${C_ON[$i]}" = 1 ] || all=0; done
           for i in "${!C_ON[@]}"; do C_ON[$i]=$((1 - all)); done ;;
      '') break ;;
      q|Q|$'\e') rc=1; break ;;
    esac
  done
  printf '\033[?25h\033[?7h\033[?1049l'; trap - EXIT INT TERM
  return $rc
}

if [ "$TUI" = 1 ]; then
  C_LABEL=("Claude Code      (claude)" "Codex CLI        (codex)" "Antigravity CLI  (agy)" "OpenCode         (opencode)")
  C_ON=("$DO_CLAUDE" "$DO_CODEX" "$DO_AGY" "$DO_OPENCODE")
  checklist "Choose the harnesses to install for user '$TARGET'" || { echo "Cancelled."; exit 1; }
  DO_CLAUDE=${C_ON[0]}; DO_CODEX=${C_ON[1]}; DO_AGY=${C_ON[2]}; DO_OPENCODE=${C_ON[3]}
fi
[ $((DO_CLAUDE + DO_CODEX + DO_AGY + DO_OPENCODE)) -gt 0 ] || die "No component selected."

# ---------------------------------------------------------------- already installed?
EXISTING=()
for c in claude codex agy opencode; do
  eval "d=\$DO_$(echo "$c" | tr a-z A-Z)"
  [ "${d:-0}" = 1 ] || continue
  v="$(ver_of "$c")"; [ "$v" = "-" ] || EXISTING+=("$c")
done
if [ ${#EXISTING[@]} -gt 0 ]; then
  say "Already installed for '$TARGET' (current setup)"
  for c in "${EXISTING[@]}"; do printf '  %-10s %-34s %s\n' "$c" "$(ver_of "$c")" "$(path_of "$c")"; done
  keep=0
  case "$EXIST_MODE" in
    update) keep=1 ;;
    skip) keep=0 ;;
    *) if [ "$DRY" = 1 ] || [ "$YES" = 1 ] || [ ! -t 0 ]; then keep=1
       else read -rp "[S]kip these or [U]pdate them? [S/u] " a; case "${a:-s}" in u|U|update) keep=1 ;; esac; fi ;;
  esac
  if [ "$keep" = 0 ]; then
    for c in "${EXISTING[@]}"; do
      case "$c" in claude) DO_CLAUDE=0 ;; codex) DO_CODEX=0 ;; agy) DO_AGY=0 ;; opencode) DO_OPENCODE=0 ;; esac
    done
    echo "Skipping: ${EXISTING[*]}"
    [ $((DO_CLAUDE + DO_CODEX + DO_AGY + DO_OPENCODE)) -gt 0 ] || { echo "Nothing left to install."; exit 0; }
  fi
fi

pick() { [ "$1" = 1 ] && echo yes || echo -; }
echo
echo "Target user : $TARGET ($THOME)"
echo "Components : claude=$(pick $DO_CLAUDE) codex=$(pick $DO_CODEX) agy=$(pick $DO_AGY) opencode=$(pick $DO_OPENCODE)"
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
    for i in 1 2 3; do apt-get -o DPkg::Lock::Timeout=600 install -y --fix-missing curl git ca-certificates tar coreutils && break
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

# ~/.local must belong to the target user (an older run may have left it root-owned -> EACCES on ~/.local/share)
if [ "$DRY" = 0 ] && [ "$(id -u)" -eq 0 ]; then
  for d in "$THOME/.local" "$THOME/.local/bin" "$THOME/.local/share" "$THOME/.cache" "$THOME/.config"; do
    [ -e "$d" ] || install -d -o "$TARGET" -g "$(id -gn "$TARGET")" "$d"
  done
  find "$THOME/.local" "$THOME/.cache" "$THOME/.config" -xdev -user root -exec chown -h "$TARGET:" {} + 2>/dev/null || true
fi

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

# ---------------------------------------------------------------- summary
echo
say "Result"
if [ "$DRY" = 1 ]; then
  echo "(dry-run: nothing was installed)"
else
  printf '%-14s %s\n' claude "$(ver_of claude)" codex "$(ver_of codex)" agy "$(ver_of agy)" opencode "$(ver_of opencode)"
  for c in claude codex agy opencode; do
    eval "d=\$DO_$(echo "$c" | tr a-z A-Z)"
    [ "${d:-0}" = 1 ] && [ "$(ver_of "$c")" = "-" ] && warn "$c not found in PATH. Open a new SSH session (or: source ~/.bashrc) and check again."
  done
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

NEXT : ./setup.sh orca installs the Orca server (optional), after the agents are logged in.
UPDATE : run this script again (the official installers are idempotent).
EOF
