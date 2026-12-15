#!/usr/bin/env bash
# setup.sh - main script: pick and run server (Ubuntu) setups from a single entry point
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# ---------------------------------------------------------------- task list
# Order here = execution order when several are selected.
# Columns: id | script (relative to ubuntu/) | needs root | default menu args | label
TASKS=(
  "mirror|system/fastest-mirror.sh|0|--apply|Fastest apt mirror, Indonesia by default; for Singapore run: ./setup.sh mirror --region sg --apply"
  "static-ip|system/set-static-ip.sh|1||Static IP via netplan (interactive menu)"
  "terminal|system/setup-terminal.sh|0||zsh + tmux + agent session helper (ag)"
  "tailscale|system/install-tailscale.sh|0||Tailscale: install and join the tailnet (needed by orca, monitoring and smb over Tailscale)"
  "smb|system/setup-smb.sh|0||Samba: share folders/disks to a Mac (public by default, login required; Tailscale optional)"
  "github-ssh|dev/github-ssh-setup.sh|0||ed25519 SSH key for GitHub"
  "dev-stack|dev/dev-stack-setup.sh|0||Docker, Nginx, PHP, Composer, Node (Laravel/Node.js)"
  "conda|dev/install-conda.sh|1||System-wide Miniconda"
  "agents|dev/install-agents.sh|0||Claude Code, Codex, Antigravity, OpenCode"
  "orca|dev/install-orca.sh|0||Orca server (systemd, Tailscale): run agents from the Mac app; after agents"
  "skills|dev/install-skills.sh|0||Global Claude Code skills (find-skills, conventional-commit, frontend-slides)"
  "monitoring|monitoring/setup-monitoring.sh|1||Netdata: CPU, RAM, disk, network and per-user dashboard over Tailscale"
)

t_field() { local IFS='|'; local -a f; read -ra f <<<"$1"; echo "${f[$2]}"; }
t_find() {  # t_find ID -> TASKS entry, returns 1 if not found
  local t; for t in "${TASKS[@]}"; do [ "$(t_field "$t" 0)" = "$1" ] && { echo "$t"; return 0; }; done
  return 1
}

usage() {
cat <<'EOF'
setup.sh - main server setup script

USAGE
  ./setup.sh                       Checklist menu: pick which setups to run, then they run in order
  ./setup.sh <id> [args]           Run a single setup directly; args are passed to its script
  ./setup.sh --only ID,ID,...      Run several setups without the menu
  ./setup.sh --all                 Run every setup
  ./setup.sh list                  List setups and their script locations
  ./setup.sh info <id>             Show the full help of that script
  ./setup.sh help                  Show this help

OPTIONS
  -h, --help        Show this help
  --only LIST       Pick setups by id, comma-separated
  --all             Every setup
  --no-tui          Disable the checklist menu (with no arguments: show help)
  --dry-run         Show the commands that would run, without running them
  -y, --yes         Do not ask for confirmation; do not stop if a setup fails

SETUP IDS
EOF
  local t; for t in "${TASKS[@]}"; do printf '  %-11s %s\n' "$(t_field "$t" 0)" "$(t_field "$t" 4)"; done
cat <<'EOF'

EXAMPLES
  ./setup.sh                                   # pick-and-choose menu
  ./setup.sh mirror --apply                    # one setup, with an argument
  ./setup.sh smb --path /mnt/data --name Data --user rnrran
  ./setup.sh --only terminal,agents,skills -y  # several setups at once
  ./setup.sh info dev-stack                    # show every dev-stack option

NOTES
  - Each script has its own menu/options; this main menu only picks and runs them.
  - Scripts that need root are run through sudo automatically. Other scripts use sudo themselves when needed.
  - Run as a regular user (not root) so SSH keys, skills, and shell configuration
    land in your own home. To add a script, add an entry to the TASKS list in setup.sh.
  - Each script can also be run on its own: locations are shown by ./setup.sh list.
EOF
}

list_tasks() {
  local t
  printf '%-11s %-5s %-32s %s\n' ID ROOT SCRIPT DESCRIPTION
  for t in "${TASKS[@]}"; do
    printf '%-11s %-5s %-32s %s\n' "$(t_field "$t" 0)" "$([ "$(t_field "$t" 2)" = 1 ] && echo yes || echo -)" \
      "ubuntu/$(t_field "$t" 1)" "$(t_field "$t" 4)"
  done
}

# ---------------------------------------------------------------- options
ONLY=""; ALL=0; DRY=0; YES=0; NO_TUI=0; DIRECT=""; PASS=()

while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help|help) usage; exit 0 ;;
    list|-l|--list) list_tasks; exit 0 ;;
    info)
      [ -n "${2:-}" ] || { echo "Usage: ./setup.sh info <id>"; exit 1; }
      t="$(t_find "$2")" || { echo "Unknown id: $2 (see: ./setup.sh list)"; exit 1; }
      exec bash "$ROOT/ubuntu/$(t_field "$t" 1)" --help ;;
    --only) [ -n "${2:-}" ] || { echo "--only needs a list of ids"; exit 1; }; ONLY="$2"; shift ;;
    --all) ALL=1 ;;
    --dry-run) DRY=1 ;;
    --no-tui) NO_TUI=1 ;;
    -y|--yes) YES=1 ;;
    -*) echo "Unknown option: $1 (see: ./setup.sh --help)"; exit 1 ;;
    *)
      t_find "$1" >/dev/null || { echo "Unknown id: $1 (see: ./setup.sh list)"; exit 1; }
      DIRECT="$1"; shift; PASS=("$@"); break ;;
  esac
  shift
done

# ---------------------------------------------------------------- running
run_cmd() {  # run_cmd ID [args...]  -> print/run the command for one setup
  local id="$1"; shift
  local t; t="$(t_find "$id")"
  local script="$ROOT/ubuntu/$(t_field "$t" 1)" needroot; needroot="$(t_field "$t" 2)"
  local -a cmd=(bash "$script" "$@")
  if [ "$needroot" = 1 ] && [ "$(id -u)" -ne 0 ]; then cmd=(sudo "${cmd[@]}"); fi
  if [ "$DRY" = 1 ]; then printf '  [dry-run] %s\n' "${cmd[*]}"; return 0; fi
  [ -f "$script" ] || { echo "Script not found: $script"; return 1; }
  "${cmd[@]}"
}

# ---------------------------------------------------------------- checklist
C_LABEL=(); C_ON=()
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

# ---------------------------------------------------------------- direct mode (single id)
if [ -n "$DIRECT" ]; then
  run_cmd "$DIRECT" ${PASS[@]+"${PASS[@]}"}
  exit $?
fi

# ---------------------------------------------------------------- determine selection
SELECTED=()
if [ "$ALL" = 1 ]; then
  for t in "${TASKS[@]}"; do SELECTED+=("$(t_field "$t" 0)"); done
elif [ -n "$ONLY" ]; then
  IFS=',' read -ra want <<<"$ONLY"
  for w in "${want[@]}"; do t_find "$w" >/dev/null || { echo "Unknown id: $w (see: ./setup.sh list)"; exit 1; }; done
  for t in "${TASKS[@]}"; do   # ordered by the TASKS list, not by typing order
    id="$(t_field "$t" 0)"; for w in "${want[@]}"; do [ "$w" = "$id" ] && SELECTED+=("$id"); done
  done
else
  if [ "$NO_TUI" = 1 ] || [ ! -t 0 ] || [ ! -t 1 ]; then usage; exit 0; fi
  for t in "${TASKS[@]}"; do
    C_LABEL+=("$(printf '%-11s %s' "$(t_field "$t" 0)" "$(t_field "$t" 4)")"); C_ON+=(0)
  done
  checklist "Pick the setups to run (they run in list order)" || { echo "Cancelled."; exit 1; }
  i=0; for t in "${TASKS[@]}"; do [ "${C_ON[$i]}" = 1 ] && SELECTED+=("$(t_field "$t" 0)"); i=$((i + 1)); done
fi

[ ${#SELECTED[@]} -gt 0 ] || { echo "No setup selected."; exit 1; }

echo
echo "Setups to run:"
n=1
for id in "${SELECTED[@]}"; do
  t="$(t_find "$id")"; args="$(t_field "$t" 3)"
  printf '  %d. %-11s ubuntu/%s %s\n' "$n" "$id" "$(t_field "$t" 1)" "$args"
  n=$((n + 1))
done
[ "$(id -u)" -ne 0 ] || echo "WARNING: running as root; SSH keys, skills, and shell configuration will land in root's home."

if [ "$YES" = 0 ] && [ "$DRY" = 0 ] && [ -t 0 ]; then
  read -rp "Continue? [Y/n] " ans; case "${ans:-y}" in y|Y|yes|YES|ya|YA) ;; *) echo "Cancelled."; exit 1 ;; esac
fi

# ---------------------------------------------------------------- run in order
OK=(); FAIL=()
for id in "${SELECTED[@]}"; do
  t="$(t_find "$id")"; read -ra args <<<"$(t_field "$t" 3)"
  printf '\n\033[1m==> %s\033[0m\n' "$id"
  if run_cmd "$id" ${args[@]+"${args[@]}"}; then OK+=("$id")
  else
    FAIL+=("$id"); echo "Setup '$id' failed."
    if [ "$YES" = 0 ] && [ -t 0 ]; then
      read -rp "Continue with the next setup? [Y/n] " ans; case "${ans:-y}" in y|Y|yes|YES|ya|YA) ;; *) break ;; esac
    fi
  fi
done

echo
echo "Summary: succeeded=[${OK[*]-}] failed=[${FAIL[*]-}]"
[ ${#FAIL[@]} -eq 0 ]
