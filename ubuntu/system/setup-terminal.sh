#!/usr/bin/env bash
# setup-terminal.sh - set up the server terminal for remote work: zsh + tmux + agent session helper (ag)
# Works with iTerm2 (tmux -CC: each tmux window becomes an iTerm tab). Run as root or a regular user (sudo is automatic).
set -euo pipefail

usage() {
cat <<'EOF'
setup-terminal.sh - zsh + tmux + 'ag' helper for AI agent sessions on a server

USAGE
  ./setup-terminal.sh [options]          (as root, or as a regular user: sudo is automatic)

WITHOUT OPTIONS in a terminal -> feature checklist (arrows, space = select, Enter = continue).

WHAT GETS INSTALLED (for the target user)
  - zsh, tmux, git, curl (apt) always; other features are chosen in the checklist
  - ~/.tmux.conf   : mouse, 50,000 lines of history, true color, windows numbered from 1,
                     activity/bell flags on windows (agent finished/waiting), compact status bar
  - ~/.zshrc, ~/.zshenv : prompt with a colored hostname (so you know you are on the server),
                     history, completion, PATH ~/.local/bin (also for 'ssh host command')
  - ~/.local/bin/ag : agent session helper, one tmux window per agent/project
  Blocks are marked "BEGIN/END (setup-terminal.sh)": running again replaces that block, other file content is untouched.
  Modified files are backed up once as *.bak-setup-terminal.

FEATURES (pick in the checklist, or with --features LIST)
  fzf        Ctrl+R fuzzy, interactive command history search with fzf; Ctrl+T find files; Alt+C change directory
  case       Case-insensitive tab completion (cd doc<Tab> -> Documents) that also matches parts of words
  suggest    Grey command suggestions from history while typing (right arrow accepts)
  highlight  Syntax highlighting: invalid commands turn red before you run them
  zoxide     'z name' jumps to frequently visited directories
  tools      ripgrep (rg), fd, bat: fast file search/viewing tools (fd and bat aliases provided)
  picker     tmux: Ctrl-b f = window picker with fzf; 'ag pick' and 'ag new' (choose agent + project from a menu)
  zshlogin   Make zsh the login shell (bash remains usable)
  All are enabled by default.

OPTIONS
  -h, --help        Show this help
  --user NAME       Target user (default: SUDO_USER, then the current user). Root only with an explicit --user root.
  --features LIST   Features to install, comma-separated (e.g. --features fzf,case,picker); skips the checklist
  --no-tui          Disable the checklist (use all default features)
  --keep-shell      Same as deselecting 'zshlogin'
  --mac-snippet     Print the Mac-side configuration (ssh config + zsh function for iTerm), then exit
  --dry-run         Show the steps without changing anything
  -y, --yes         Do not ask for confirmation

THE 'ag' HELPER (on the server)
  ag                      enter/create the 'agents' tmux session
  ag NAME COMMAND [DIR]   new window named NAME running COMMAND in DIR (default: current folder)
                          example: ag autoflow-claude claude ~/projects/AutoFlow
                                   ag autoflow-codex  codex  ~/projects/AutoFlow
  ag ls                   list windows: number, name, folder, activity flag
  ag new                  menu: pick an agent (claude/codex/agy/opencode) then a git project -> new window   (picker feature)
  ag pick                 pick a window with fzf                                                             (picker feature)
  ag go NAME|NUMBER       switch to that window
  ag kill NAME|NUMBER     close that window

ON THE MAC (iTerm2)
  ./setup-terminal.sh --mac-snippet   -> copy into ~/.ssh/config and ~/.zshrc on the Mac, then type: jawa
EOF
}

ORIG_ARGS=("$@")
TARGET=""; TARGET_SET=0; KEEP_SHELL=0; DRY=0; YES=0; MAC=0; NO_TUI=0; FEATURES=""
F_FZF=1; F_CASE=1; F_SUGGEST=1; F_HIGHLIGHT=1; F_ZOXIDE=1; F_TOOLS=1; F_PICKER=1; F_ZSHLOGIN=1
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --user) shift; TARGET="${1:?--user butuh nilai}"; TARGET_SET=1 ;;
    --keep-shell) KEEP_SHELL=1 ;;
    --features) shift; FEATURES="${1:?--features butuh nilai}" ;;
    --no-tui) NO_TUI=1 ;;
    --mac-snippet) MAC=1 ;;
    --dry-run) DRY=1 ;;
    -y|--yes) YES=1 ;;
    *) echo "Opsi tidak dikenal: $1"; echo; usage; exit 1 ;;
  esac
  shift
done
[ -z "$TARGET" ] || [[ "$TARGET" =~ ^[a-z_][a-z0-9_-]{0,31}$ ]] || { echo "Nama user tidak valid: $TARGET"; exit 1; }
FEATURES_GIVEN=0
if [ -n "$FEATURES" ]; then
  FEATURES_GIVEN=1; F_FZF=0; F_CASE=0; F_SUGGEST=0; F_HIGHLIGHT=0; F_ZOXIDE=0; F_TOOLS=0; F_PICKER=0; F_ZSHLOGIN=0
  IFS=, read -ra _f <<<"$FEATURES"
  for c in "${_f[@]}"; do
    case "$c" in
      fzf) F_FZF=1 ;; case) F_CASE=1 ;; suggest) F_SUGGEST=1 ;; highlight) F_HIGHLIGHT=1 ;;
      zoxide) F_ZOXIDE=1 ;; tools) F_TOOLS=1 ;; picker) F_PICKER=1 ;; zshlogin) F_ZSHLOGIN=1 ;;
      *) echo "Fitur tidak dikenal: $c (fzf|case|suggest|highlight|zoxide|tools|picker|zshlogin)"; exit 1 ;;
    esac
  done
fi
[ "$KEEP_SHELL" = 0 ] || F_ZSHLOGIN=0

say()  { printf '\033[1;32m==> %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m!!  %s\033[0m\n' "$*"; }
die()  { printf '\033[1;31mERR %s\033[0m\n' "$*" >&2; exit 1; }

ts_ip() { command -v tailscale >/dev/null && tailscale ip -4 2>/dev/null | head -n1 || true; }

if [ "$MAC" = 1 ]; then
  H="$(ts_ip)"; H="${H:-100.64.237.6}"; U="${TARGET:-${SUDO_USER:-rnrran}}"
  [ "$U" != root ] || [ "$TARGET_SET" = 1 ] || U=rnrran
  cat <<EOF
# ===== ~/.ssh/config (di Mac) =====
Host jawa
    HostName $H
    User $U
    ServerAliveInterval 30
    ServerAliveCountMax 4
    ControlMaster auto
    ControlPath ~/.ssh/cm-%r@%h:%p
    ControlPersist 10m

# ===== ~/.zshrc (di Mac) =====
# Buka sesi agent di server sebagai tab iTerm native (tmux -CC). Putus koneksi = sesi tetap hidup.
jawa() { ssh -t jawa 'tmux -CC new-session -A -s agents'; }
# Shell biasa di server (tanpa integrasi iTerm):
jawash() { ssh -t jawa; }

# Catatan:
# - Login sebagai '$U' (bukan root): agent dan loginnya ada di home user itu.
# - Jalankan 'jawa' dari iTerm2 (bukan terminal lain). Di iTerm: Settings -> General -> tmux:
#   "When attaching, restore windows as: Tabs" supaya window tmux jadi tab.
# - tmux -CC tidak bekerja lewat mosh; dengan Tailscale + tmux, koneksi putus tidak mematikan agent.
EOF
  exit 0
fi

if [ "$(id -u)" -ne 0 ] && [ "$DRY" = 0 ]; then
  command -v sudo >/dev/null || { echo "Butuh root atau sudo."; exit 1; }
  exec sudo -E bash "$0" ${ORIG_ARGS[@]+"${ORIG_ARGS[@]}"}
fi

# ---------------------------------------------------------------- target user
if [ -z "$TARGET" ]; then
  if [ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != root ]; then TARGET="$SUDO_USER"
  elif [ "$(id -un)" != root ]; then TARGET="$(id -un)"
  else TARGET="$(getent passwd | awk -F: '$3>=1000 && $3<60000 && $7 !~ /(nologin|false)$/ {print $1; exit}')"
  fi
fi
[ -n "$TARGET" ] || die "Tidak ada user biasa. Pakai --user."
if [ "$TARGET" = root ]; then
  [ "$TARGET_SET" = 1 ] || die "Root hanya disiapkan bila diminta eksplisit: --user root."
  warn "Menyiapkan terminal untuk ROOT (/root). Agent AI sebaiknya tetap dijalankan sebagai user biasa."
fi
if ! id "$TARGET" >/dev/null 2>&1; then
  [ "$DRY" = 1 ] && warn "(dry-run) user '$TARGET' tidak ada di mesin ini" || die "User '$TARGET' tidak ada."
fi
THOME="$(getent passwd "$TARGET" | cut -d: -f6 || true)"; THOME="${THOME:-/home/$TARGET}"

TUI=0
if [ "$NO_TUI" = 0 ] && [ "$YES" = 0 ] && [ "$FEATURES_GIVEN" = 0 ] && [ -t 0 ] && [ -t 1 ]; then TUI=1; fi
trap 'printf "\033[?25h"' EXIT

checklist() {  # uses C_LABEL[] and C_ON[] ; returns 1 if cancelled
  local title="$1" n=${#C_LABEL[@]} sel=0 i key rest mark all
  printf '\n\033[1m%s\033[0m\n\033[2m(↑/↓ pindah, spasi pilih/lepas, a semua, Enter lanjut, q batal)\033[0m\n' "$title"
  printf '\033[?25l'
  while true; do
    for i in "${!C_LABEL[@]}"; do
      mark="[ ]"; [ "${C_ON[$i]}" = 1 ] && mark="[x]"
      if [ "$i" -eq "$sel" ]; then printf '\033[2K\033[7m ❯ %s %s \033[0m\n' "$mark" "${C_LABEL[$i]}"
      else printf '\033[2K    %s %s\n' "$mark" "${C_LABEL[$i]}"; fi
    done
    IFS= read -rsn1 key || key=q
    if [ "$key" = $'\e' ]; then rest=""; IFS= read -rsn2 -t 0.05 rest || true; key="$key$rest"; fi
    case "$key" in
      $'\e[A'|k) sel=$(( (sel - 1 + n) % n )) ;;
      $'\e[B'|j) sel=$(( (sel + 1) % n )) ;;
      ' ') if [ "${C_ON[$sel]}" = 1 ]; then C_ON[$sel]=0; else C_ON[$sel]=1; fi ;;
      a|A) all=1; for i in "${!C_ON[@]}"; do [ "${C_ON[$i]}" = 1 ] || all=0; done
           for i in "${!C_ON[@]}"; do C_ON[$i]=$((1 - all)); done ;;
      '') break ;;
      q|Q|$'\e') printf '\033[?25h'; return 1 ;;
    esac
    printf '\033[%dA' "$n"
  done
  printf '\033[?25h'
}

if [ "$TUI" = 1 ]; then
  C_LABEL=("fzf          Ctrl+R cari riwayat (fuzzy), Ctrl+T cari file, Alt+C pindah folder"
           "case         Tab-completion tidak peduli huruf besar/kecil"
           "suggest      saran perintah dari riwayat saat mengetik"
           "highlight    pewarnaan sintaks (perintah salah jadi merah)"
           "zoxide       'z nama' lompat ke folder yang sering dikunjungi"
           "tools        ripgrep (rg), fd, bat"
           "picker       Ctrl-b f pemilih window tmux; 'ag new' dan 'ag pick' lewat menu"
           "zshlogin     jadikan zsh shell login")
  C_ON=("$F_FZF" "$F_CASE" "$F_SUGGEST" "$F_HIGHLIGHT" "$F_ZOXIDE" "$F_TOOLS" "$F_PICKER" "$F_ZSHLOGIN")
  checklist "Pilih fitur terminal untuk '$TARGET'" || { echo "Dibatalkan."; exit 1; }
  F_FZF=${C_ON[0]}; F_CASE=${C_ON[1]}; F_SUGGEST=${C_ON[2]}; F_HIGHLIGHT=${C_ON[3]}
  F_ZOXIDE=${C_ON[4]}; F_TOOLS=${C_ON[5]}; F_PICKER=${C_ON[6]}; F_ZSHLOGIN=${C_ON[7]}
fi
# features that depend on fzf
if [ "$F_PICKER" = 1 ] && [ "$F_FZF" = 0 ]; then warn "picker butuh fzf: fzf ikut dipasang."; F_FZF=1; fi
KEEP_SHELL=$((1 - F_ZSHLOGIN))

yn() { [ "$1" = 1 ] && echo ya || echo -; }
echo
echo "User tujuan : $TARGET ($THOME)"
echo "Dasar       : zsh, tmux, git, curl; ~/.tmux.conf, ~/.zshrc, ~/.zshenv, ~/.local/bin/ag"
echo "Fitur       : fzf=$(yn $F_FZF) case=$(yn $F_CASE) suggest=$(yn $F_SUGGEST) highlight=$(yn $F_HIGHLIGHT) zoxide=$(yn $F_ZOXIDE) tools=$(yn $F_TOOLS) picker=$(yn $F_PICKER)"
echo "Shell login : $([ "$KEEP_SHELL" = 1 ] && echo 'tidak diubah' || echo 'zsh')"
if [ "$YES" = 0 ] && [ "$DRY" = 0 ]; then
  [ -t 0 ] || die "Mode non-interaktif membutuhkan --yes."
  read -rp "Lanjutkan? [y/N] " a; [ "${a:-n}" = y ] || { echo "Dibatalkan."; exit 1; }
fi

# ---------------------------------------------------------------- packages
need=()
for t in zsh tmux git curl; do command -v "$t" >/dev/null 2>&1 || need+=("$t"); done
if [ "${#need[@]}" -gt 0 ]; then
  say "Memasang: ${need[*]}"
  if [ "$DRY" = 1 ]; then echo "    [dry-run] apt-get install -y ${need[*]}"
  elif command -v apt-get >/dev/null; then
    export DEBIAN_FRONTEND=noninteractive
    for i in 1 2 3; do apt-get install -y --fix-missing "${need[@]}" && break
      echo "apt gagal ($i/3), apt update lalu ulangi..."; apt-get update -y || true; sleep 3; done
  else die "Pasang manual: ${need[*]}"; fi
else
  say "zsh, tmux, git, curl sudah terpasang"
fi

# optional packages: tried one by one so a missing package does not fail everything
opt_pkgs=()
[ "$F_FZF" = 1 ] && opt_pkgs+=(fzf)
[ "$F_SUGGEST" = 1 ] && opt_pkgs+=(zsh-autosuggestions)
[ "$F_HIGHLIGHT" = 1 ] && opt_pkgs+=(zsh-syntax-highlighting)
[ "$F_ZOXIDE" = 1 ] && opt_pkgs+=(zoxide)
[ "$F_TOOLS" = 1 ] && opt_pkgs+=(ripgrep fd-find bat)
if [ "${#opt_pkgs[@]}" -gt 0 ]; then
  say "Paket fitur: ${opt_pkgs[*]}"
  if [ "$DRY" = 1 ]; then echo "    [dry-run] apt-get install -y (satu per satu) ${opt_pkgs[*]}"
  elif command -v apt-get >/dev/null; then
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -y >/dev/null 2>&1 || true
    for p in "${opt_pkgs[@]}"; do
      dpkg -s "$p" >/dev/null 2>&1 && continue
      apt-get install -y "$p" >/dev/null 2>&1 && echo "  terpasang: $p" || warn "paket '$p' gagal dipasang/tidak ada; fitur terkait dilewati."
    done
  else warn "apt-get tidak ada; pasang manual: ${opt_pkgs[*]}"; fi
fi

# ---------------------------------------------------------------- marked block writer
put_block() {  # put_block FILE NAME  (block content from stdin) -> replace/add a BEGIN..END block, back up once
  local f="$1" name="$2" body tmp
  body="$(cat)"
  if [ "$DRY" = 1 ]; then echo "    [dry-run] tulis blok '$name' ke $f"; return 0; fi
  [ -e "$f" ] || { : > "$f"; chown "$TARGET:" "$f" 2>/dev/null || true; }
  [ -e "$f.bak-setup-terminal" ] || [ ! -s "$f" ] || cp -p "$f" "$f.bak-setup-terminal"
  tmp=$(mktemp)
  python3 - "$f" "$name" "$tmp" "$body" <<'PY'
import sys, re
f, name, out, body = sys.argv[1:5]
b, e = f"# BEGIN {name} (setup-terminal.sh)", f"# END {name}"
txt = open(f).read()
txt = re.sub(re.escape(b) + r".*?" + re.escape(e) + r"\n?", "", txt, flags=re.S)
txt = re.sub(r"\n{3,}", "\n\n", txt).strip("\n")
blk = f"{b}\n{body}\n{e}\n"
open(out, "w").write((txt + "\n\n" if txt else "") + blk)
PY
  cat "$tmp" > "$f"; rm -f "$tmp"
}

say "~/.tmux.conf"
put_block "$THOME/.tmux.conf" tmux <<'EOF'
set -g default-terminal "tmux-256color"
set -ga terminal-overrides ",*256col*:Tc,xterm-256color:Tc"
set -g mouse on
set -g history-limit 50000
set -g escape-time 10
set -g focus-events on
set -g base-index 1
setw -g pane-base-index 1
set -g renumber-windows on
set -g set-titles on
set -g set-titles-string "#S: #W"
# do not auto-rename windows that were named manually (ag)
set -g allow-rename off
setw -g automatic-rename off
# flag windows with activity/bell (e.g. an agent finished or asks for approval)
setw -g monitor-activity on
setw -g monitor-bell on
set -g visual-activity off
set -g bell-action other
set -g status-interval 5
set -g status-style "bg=colour235,fg=colour250"
set -g status-left "#[fg=colour214,bold] #S #[default] "
set -g status-left-length 24
set -g status-right "#[fg=colour245]#{pane_current_path} #[fg=colour214]#H "
set -g status-right-length 80
setw -g window-status-format " #I:#W "
setw -g window-status-current-format "#[bg=colour214,fg=colour232,bold] #I:#W #[default]"
setw -g window-status-activity-style "fg=colour81,bold"
setw -g window-status-bell-style "fg=colour203,bold"
bind r source-file ~/.tmux.conf \; display "tmux.conf dimuat ulang"
bind | split-window -h -c "#{pane_current_path}"
bind - split-window -v -c "#{pane_current_path}"
bind c new-window -c "#{pane_current_path}"
EOF
if [ "$F_PICKER" = 1 ]; then
  put_block "$THOME/.tmux.conf" tmux-picker <<'EOF'
# Ctrl-b f : window picker with fzf (popup; in iTerm -CC just use tabs)
bind f display-popup -E -w 80% -h 60% "tmux list-windows -F '#I: #W  #{pane_current_path}' | fzf --reverse --prompt='window> ' | cut -d: -f1 | xargs -r tmux select-window -t"
EOF
fi

say "~/.zshenv (PATH untuk 'ssh host perintah')"
put_block "$THOME/.zshenv" zshenv <<'EOF'
case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *) export PATH="$HOME/.local/bin:$PATH" ;; esac
EOF

say "~/.zshrc"
ZRC="$(cat <<'EOF'
HISTFILE=~/.zsh_history
HISTSIZE=50000; SAVEHIST=50000
setopt SHARE_HISTORY HIST_IGNORE_DUPS HIST_IGNORE_SPACE AUTO_CD INTERACTIVE_COMMENTS PROMPT_SUBST
autoload -Uz compinit && compinit -i
zstyle ':completion:*' menu select
autoload -Uz vcs_info
zstyle ':vcs_info:git:*' formats ' (%b)'
precmd() { vcs_info; print -Pn "\e]1;%m: %~\a"; }
# orange hostname: makes it obvious this is the SERVER, not the Mac
PROMPT='%F{214}%n@%m%f %F{81}%~%f%F{245}${vcs_info_msg_0_}%f %# '
alias ll='ls -lah --color=auto'
alias ls='ls --color=auto'
alias gs='git status -sb'
alias gl='git log --oneline --graph -15'
alias gw='git worktree list'
bindkey -e
EOF
)"
if [ "$F_CASE" = 1 ]; then ZRC+="
# tab completion is case-insensitive; also matches mid-word (doc -> Documents, p-a -> proyek-autoflow)
zstyle ':completion:*' matcher-list 'm:{a-zA-Z}={A-Za-z}' 'r:|[._-]=* r:|=*' 'l:|=* r:|=*'
zstyle ':completion:*' list-colors \"\${(s.:.)LS_COLORS}\""; fi
if [ "$F_TOOLS" = 1 ]; then ZRC+="
command -v fdfind >/dev/null 2>&1 && alias fd=fdfind
command -v batcat >/dev/null 2>&1 && alias bat=batcat"; fi
if [ "$F_ZOXIDE" = 1 ]; then ZRC+="
command -v zoxide >/dev/null 2>&1 && eval \"\$(zoxide init zsh)\""; fi
if [ "$F_FZF" = 1 ]; then ZRC+="
# fzf: Ctrl+R history, Ctrl+T files, Alt+C directories
if command -v fzf >/dev/null 2>&1; then
  if fzf --zsh >/dev/null 2>&1; then source <(fzf --zsh)
  else for _f in /usr/share/doc/fzf/examples/key-bindings.zsh /usr/share/doc/fzf/examples/completion.zsh /usr/share/fzf/key-bindings.zsh /usr/share/fzf/completion.zsh; do [ -r \"\$_f\" ] && source \"\$_f\"; done; fi
  export FZF_DEFAULT_OPTS='--height=45% --layout=reverse --border --info=inline'
  export FZF_CTRL_R_OPTS='--preview \"echo {}\" --preview-window=down:3:wrap --bind \"ctrl-/:toggle-preview\"'
  if command -v fdfind >/dev/null 2>&1; then
    export FZF_DEFAULT_COMMAND='fdfind --type f --hidden --follow --exclude .git'
    export FZF_CTRL_T_COMMAND=\"\$FZF_DEFAULT_COMMAND\"
    export FZF_ALT_C_COMMAND='fdfind --type d --hidden --follow --exclude .git'
  fi
fi"
  # fallback when fzf ships no zsh integration (old package): Ctrl+R with a hand-rolled fzf widget
  FZF_FALLBACK="$(cat <<'EOF'
if command -v fzf >/dev/null 2>&1 && (( ! $+widgets[fzf-history-widget] )); then
  _hist_fzf() {
    local sel
    sel=$(fc -rl 1 | sed -E 's/^ *[0-9]+\*? +//' | awk '!seen[$0]++' | fzf --height=45% --reverse --border --prompt='riwayat> ' --query="$LBUFFER") && LBUFFER=$sel
    zle reset-prompt
  }
  zle -N _hist_fzf
  bindkey '^R' _hist_fzf
fi
EOF
)"
  ZRC+="
$FZF_FALLBACK"
fi
if [ "$F_SUGGEST" = 1 ]; then ZRC+="
[ -r /usr/share/zsh-autosuggestions/zsh-autosuggestions.zsh ] && source /usr/share/zsh-autosuggestions/zsh-autosuggestions.zsh"; fi
# must be last
if [ "$F_HIGHLIGHT" = 1 ]; then ZRC+="
[ -r /usr/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh ] && source /usr/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh"; fi
printf '%s\n' "$ZRC" | put_block "$THOME/.zshrc" zshrc

# ---------------------------------------------------------------- helper ag
say "~/.local/bin/ag"
AG_TMP="$(mktemp)"
cat > "$AG_TMP" <<'AGEOF'
#!/usr/bin/env bash
# ag - manage AI agent sessions as tmux windows inside the 'agents' session
S=agents
usage() { cat <<'EOF'
ag                      masuk/buat sesi tmux 'agents'
ag NAMA PERINTAH [DIR]  window baru NAMA menjalankan PERINTAH di DIR (default: folder sekarang)
ag ls                   daftar window
ag new                  pilih agent + proyek git lewat menu fzf -> window baru
ag pick                 pilih window lewat menu fzf
ag go NAMA|NOMOR        pindah ke window
ag kill NAMA|NOMOR      tutup window
EOF
}
have() { tmux has-session -t "$S" 2>/dev/null; }
case "${1:-}" in
  -h|--help|help) usage ;;
  "") exec tmux new-session -A -s "$S" ;;
  ls) have || { echo "(belum ada sesi; mulai dengan: ag NAMA PERINTAH)"; exit 0; }
      tmux list-windows -t "$S" -F '#{window_index}: #{window_name}  #{pane_current_path}#{?window_activity_flag,  *aktivitas*,}#{?window_bell_flag,  *bel*,}' ;;
  pick) command -v fzf >/dev/null || { echo "fzf belum terpasang."; exit 1; }
        have || { echo "(belum ada sesi)"; exit 0; }
        sel=$(tmux list-windows -t "$S" -F '#I: #W  #{pane_current_path}' | fzf --reverse --prompt='window> ') || exit 0
        tmux select-window -t "$S:${sel%%:*}"
        [ -n "${TMUX:-}" ] || exec tmux attach -t "$S" ;;
  new)  command -v fzf >/dev/null || { echo "fzf belum terpasang."; exit 1; }
        agent=$(printf '%s\n' claude codex agy opencode | while read -r a; do command -v "$a" >/dev/null 2>&1 && echo "$a"; done | fzf --reverse --prompt='agent> ') || exit 0
        dir=$(find "$HOME" -maxdepth 4 \( -name node_modules -o -name .cache -o -name .local -o -name vendor \) -prune -o -name .git -print 2>/dev/null \
              | sed 's|/\.git$||' | sort -u | fzf --reverse --prompt='proyek> ') || exit 0
        name="$(basename "$dir")-$agent"
        exec "$0" "$name" "$agent" "$dir" ;;
  go)   [ -n "${2:-}" ] || { usage; exit 1; }; tmux select-window -t "$S:$2" ;;
  kill) [ -n "${2:-}" ] || { usage; exit 1; }; tmux kill-window -t "$S:$2" ;;
  *)
    name="$1"; cmd="${2:-}"; dir="${3:-$PWD}"
    [ -n "$cmd" ] || { usage; exit 1; }
    [ -d "$dir" ] || { echo "Folder tidak ada: $dir"; exit 1; }
    # the command runs, then the shell is left open so the last output stays readable
    run="$cmd; exec \"\${SHELL:-bash}\""
    if have; then tmux new-window -t "$S:" -n "$name" -c "$dir" "$run"
    else tmux new-session -d -s "$S" -n "$name" -c "$dir" "$run"; fi
    echo "Window '$name' dibuat di sesi '$S'. Lihat: ag  (atau di Mac: jawa)" ;;
esac
AGEOF
if [ "$DRY" = 1 ]; then echo "    [dry-run] pasang $THOME/.local/bin/ag"
else
  install -d -o "$TARGET" -g "$(id -gn "$TARGET")" "$THOME/.local/bin"
  install -m 755 -o "$TARGET" -g "$(id -gn "$TARGET")" "$AG_TMP" "$THOME/.local/bin/ag"
fi
rm -f "$AG_TMP"

if [ "$F_TOOLS" = 1 ] && [ "$DRY" = 0 ]; then
  for pair in "fdfind:fd" "batcat:bat"; do
    src="${pair%%:*}"; dst="${pair##*:}"
    command -v "$src" >/dev/null 2>&1 && [ ! -e "$THOME/.local/bin/$dst" ] && ln -s "$(command -v "$src")" "$THOME/.local/bin/$dst" && chown -h "$TARGET:" "$THOME/.local/bin/$dst" || true
  done
fi

# ownership of files written by root
if [ "$DRY" = 0 ]; then
  for f in .tmux.conf .zshrc .zshenv .tmux.conf.bak-setup-terminal .zshrc.bak-setup-terminal .zshenv.bak-setup-terminal; do
    [ -e "$THOME/$f" ] && chown "$TARGET:" "$THOME/$f" || true
  done
fi

# ---------------------------------------------------------------- login shell
if [ "$KEEP_SHELL" = 0 ]; then
  ZSH_BIN="$(command -v zsh || true)"
  if [ -z "$ZSH_BIN" ]; then warn "zsh tidak ditemukan; shell tidak diubah."
  elif [ "$DRY" = 1 ]; then echo "    [dry-run] chsh -s $ZSH_BIN $TARGET"
  else
    grep -qx "$ZSH_BIN" /etc/shells || echo "$ZSH_BIN" >> /etc/shells
    chsh -s "$ZSH_BIN" "$TARGET" && say "Shell login $TARGET -> zsh (berlaku di login berikutnya)" || warn "chsh gagal"
  fi
fi

if [ "$DRY" = 0 ] && command -v tmux >/dev/null; then
  # validate the tmux config on a temporary server, without touching existing sessions
  if ! tmux -L setup-terminal-check -f "$THOME/.tmux.conf" start-server \; kill-server 2>/tmp/tmux-check.err; then
    warn "tmux.conf menghasilkan peringatan: $(cat /tmp/tmux-check.err)"
  fi
  rm -f /tmp/tmux-check.err
fi

say "Selesai"
cat <<EOF

DI SERVER (sebagai '$TARGET', login ulang agar zsh berlaku)
  ag autoflow-claude claude ~/proyek/AutoFlow     # satu window per agent/proyek
  ag autoflow-codex  codex  ~/proyek/AutoFlow
  ag ls ; ag go 2 ; ag kill autoflow-codex
  Prefix tmux = Ctrl-b.  Ctrl-b d = lepas (sesi tetap jalan).  Ctrl-b c/|/- = window/split baru.
  Window bertanda warna = ada keluaran baru (agent selesai atau menunggu Anda).

DI MAC (iTerm2): jalankan  $0 --mac-snippet  dan salin hasilnya ke ~/.ssh/config dan ~/.zshrc.
  Lalu ketik  jawa  -> tiap window tmux menjadi tab iTerm. Putus koneksi/laptop tidur: agent tetap berjalan.
EOF
