#!/usr/bin/env bash
# setup-smb.sh - share folders/disks over Samba (SMB) for macOS, safely via Tailscale
# Run as root or a regular user (sudo is used automatically).
set -euo pipefail

usage() {
cat <<'EOF'
setup-smb.sh - share a server folder or disk over SMB (Samba) to a MacBook

USAGE
  ./setup-smb.sh [options]            (as root, or as a regular user: sudo is automatic)

WITHOUT OPTIONS in a terminal -> arrow-key menu: pick the disk/folder location, share name,
user, access (Tailscale/LAN), read-write or read-only. If shares installed by this script
already exist, the first menu offers: create new, edit/overwrite one
(old values become the initial choices), or remove.

OPTIONS
  -h, --help          Show this help
  --path DIR          Folder to share (created if it does not exist)
  --name NAME         Share name in Finder (letters/digits/_-, max 32)
  --user NAME         Linux user allowed to access (can be repeated). Must already exist.
  --access MODE       public (default: anyone can reach port 445, login required) | tailscale | lan | both
  --read-only         Read-only share
  --fix-perms         Apply group/permissions RECURSIVELY to the folder contents (default: top folder only)
  --replace-config    Allow replacing an smb.conf that already has other shares (backed up)
  --no-tui            Disable the arrow-key menu
  --dry-run           Show the configuration that would be created, change nothing
  -y, --yes           Do not ask for confirmation
  --read-write        Force a read-write share (useful together with --edit)
  --list              List shares installed by this script (path, user, mode, access)
  --edit NAME         Load the existing configuration of share NAME and OVERWRITE it (other options override old values)
  --remove NAME       Remove share NAME from the configuration (data is NOT deleted)
  --status            Show shares, Samba users, and active ports
  --update            If Samba is already installed, go on to add/update a share without asking
  --skip-installed    If Samba is already installed, show the current setup and do nothing

EXAMPLES
  ./setup-smb.sh
  ./setup-smb.sh --path /mnt/data --name Data --user rnrran
  ./setup-smb.sh --path /srv/samba/projects --name Projects --user alice --user bob --access both
  ./setup-smb.sh --list
  ./setup-smb.sh --edit Data --read-only -y      # overwrite share Data as read-only
  ./setup-smb.sh --remove Data

SECURITY (defaults)
  - Default (--access public): port 445 is reachable from the internet; only the Samba login
    protects the share. Use a strong Samba password, and enable ufw (ufw allow OpenSSH && ufw allow 445/tcp).
  - Other modes: tailscale/lan limit access with hosts allow (and ufw if active). With Tailscale,
    Samba listens on all addresses (wildcard) because it does not reliably bind to tailscale0.
  - No guest/anonymous access; SMB3 minimum; SMB encryption requested when the client supports it
  - NetBIOS and printers are disabled
  - The root account is NOT shared over SMB (SMB logins use regular users)
  - The old smb.conf is backed up; the configuration is validated (testparm) before use

ON THE MAC
  Finder -> Go -> Connect to Server (Cmd+K) -> smb://TAILSCALE-NAME-OR-IP/SHARENAME
  Log in with the Linux user + the SAMBA password (separate from the login password).
EOF
}

ORIG_ARGS=("$@")
SHARE_PATH=""; SHARE_NAME=""; USERS=(); ACCESS="public"; RO=0; FIXPERMS=0
EXIST_MODE=""; REPLACE=0; NO_TUI=0; DRY=0; YES=0; REMOVE=""; STATUS=0; LIST=0; EDIT=""
RO_SET=0; ACCESS_SET=0; PATH_FROM_EDIT=0; USERS_FROM_EDIT=0
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --path) shift; SHARE_PATH="${1:?--path needs a value}" ;;
    --name) shift; SHARE_NAME="${1:?--name needs a value}" ;;
    --user) shift; USERS+=("${1:?--user needs a value}") ;;
    --access) shift; ACCESS="${1:?--access needs a value}"; ACCESS_SET=1 ;;
    --read-only) RO=1; RO_SET=1 ;;
    --read-write) RO=0; RO_SET=1 ;;
    --fix-perms) FIXPERMS=1 ;;
    --replace-config) REPLACE=1 ;;
    --no-tui) NO_TUI=1 ;;
    --dry-run) DRY=1 ;;
    -y|--yes) YES=1 ;;
    --remove) shift; REMOVE="${1:?--remove needs a share name}" ;;
    --status) STATUS=1 ;;
    --list) LIST=1 ;;
    --update) EXIST_MODE=update ;;
    --skip-installed) EXIST_MODE=skip ;;
    --edit) shift; EDIT="${1:?--edit needs a share name}" ;;
    *) echo "Unknown option: $1"; echo; usage; exit 1 ;;
  esac
  shift
done

case "$ACCESS" in public|tailscale|lan|both) ;; *) echo "--access must be public|tailscale|lan|both"; exit 1 ;; esac
if [ -n "$SHARE_NAME" ] && ! [[ "$SHARE_NAME" =~ ^[A-Za-z0-9_-]{1,32}$ ]]; then echo "--name allows only letters/digits/_- (max 32)"; exit 1; fi
if [ -n "$REMOVE" ] && ! [[ "$REMOVE" =~ ^[A-Za-z0-9_-]{1,32}$ ]]; then echo "Invalid share name"; exit 1; fi
if [ -n "$EDIT" ] && ! [[ "$EDIT" =~ ^[A-Za-z0-9_-]{1,32}$ ]]; then echo "Invalid share name (--edit)"; exit 1; fi
for u in "${USERS[@]:-}"; do [ -z "$u" ] || [[ "$u" =~ ^[a-z_][a-z0-9_-]{0,31}$ ]] || { echo "Invalid user name: $u"; exit 1; }; done

# ---- become root (--help has already exited above)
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

CONF="${SMB_CONF:-/etc/samba/smb.conf}"
GLOBAL_BEGIN="# BEGIN managed-global (setup-smb.sh)"; GLOBAL_END="# END managed-global"
SH_BEGIN() { echo "# BEGIN share $1 (setup-smb.sh)"; }
SH_END()   { echo "# END share $1"; }

# ---------------------------------------------------------------- status / remove
if [ "$STATUS" = 1 ]; then
  command -v smbd >/dev/null || die "Samba is not installed."
  echo "== Share =="; testparm -s 2>/dev/null | grep -E '^\[' | grep -vE '^\[(global|printers|print\$)\]' || echo "(none)"
  echo; echo "== Samba users =="; pdbedit -L 2>/dev/null || true
  echo; echo "== Port =="; ss -ltnp 2>/dev/null | grep -E ':445\b' || echo "(445 is not listening)"
  echo; echo "== Service =="; systemctl is-active smbd 2>/dev/null || true
  exit 0
fi

pyedit() {  # pyedit FILE BEGIN END [NEWBLOCKFILE|-]  -> remove the BEGIN..END block, then append a new block
  python3 - "$@" <<'PY'
import sys, re
path, begin, end = sys.argv[1], sys.argv[2], sys.argv[3]
new = open(sys.argv[4]).read() if len(sys.argv) > 4 and sys.argv[4] != "-" else ""
txt = open(path).read() if __import__("os").path.exists(path) else ""
pat = re.compile(re.escape(begin) + r".*?" + re.escape(end) + r"\n?", re.S)
txt = pat.sub("", txt)
txt = re.sub(r"\n{3,}", "\n\n", txt).strip("\n")
if new:
    txt = (txt + "\n\n" if txt else "") + new.rstrip("\n")
open(path, "w").write(txt + "\n")
PY
}

shares_tsv() {  # one line per share managed by this script: name US path US read-only US users US force-user
  python3 - "$CONF" <<'PY'
import re, sys, os
p = sys.argv[1]
txt = open(p).read() if os.path.exists(p) else ""
for m in re.finditer(r"# BEGIN share (\S+) \(setup-smb\.sh\)\n(.*?)# END share \1", txt, re.S):
    body = m.group(2)
    def g(k):
        r = re.search(r"^[ \t]*" + k + r"[ \t]*=[ \t]*(.*?)[ \t]*$", body, re.M)
        return r.group(1) if r else ""
    print("\x1f".join([m.group(1), g("path"), g("read only"), g("valid users"), g("force user")]))
PY
}

current_access() {  # tailscale | lan | both | (empty if the global block does not exist yet)
  python3 - "$CONF" <<'PY'
import re, sys, os
p = sys.argv[1]
txt = open(p).read() if os.path.exists(p) else ""
m = re.search(r"# BEGIN managed-global.*?# END managed-global", txt, re.S)
h = re.search(r"^[ \t]*hosts allow[ \t]*=[ \t]*(.*)$", m.group(0), re.M) if m else None
if h:
    t = h.group(1).split()
    ts = any(x.startswith(("100.64.", "fd7a:")) for x in t)
    lan = any(not x.startswith(("100.64.", "fd7a:")) and x not in ("127.0.0.1", "::1") for x in t)
    if "0.0.0.0/0" in t: print("public")
    else: print("both" if ts and lan else "tailscale" if ts else "lan" if lan else "")
PY
}

list_shares() {
  local n p ro u fu cnt=0 acc names o
  acc=$(current_access)
  echo "== Shares managed by this script =="
  printf '%-22s %-34s %-11s %s\n' NAME PATH MODE USER
  while IFS=$'\x1f' read -r n p ro u fu; do
    [ -n "$n" ] || continue
    cnt=$((cnt + 1))
    printf '%-22s %-34s %-11s %s%s\n' "$n" "$p" "$([ "$ro" = yes ] && echo read-only || echo read-write)" "$u" "${fu:+ (force user $fu)}"
  done < <(shares_tsv)
  [ "$cnt" -gt 0 ] || echo "(none yet)"
  echo "Access (applies to all shares): ${acc:-not set}"
  if command -v testparm >/dev/null; then
    names=$(shares_tsv | cut -d$'\x1f' -f1)
    while read -r o; do
      o="${o#[}"; o="${o%]}"
      [ -n "$o" ] || continue
      grep -qxF "$o" <<<"$names" || echo "Other share (not from this script; cannot be changed here): $o"
    done < <(testparm -s 2>/dev/null | grep -E '^\[' | grep -vE '^\[(global|printers|print\$)\]' || true)
  fi
  if [ "$cnt" -gt 0 ]; then
    echo
    echo "Overwrite  : sudo $0 --edit NAME [options]   (or run without options for the menu)"
    echo "Remove     : sudo $0 --remove NAME"
  fi
}

remove_share() {
  local name="$1"
  [ -f "$CONF" ] || die "$CONF does not exist."
  grep -qF "$(SH_BEGIN "$name")" "$CONF" || die "Share '$name' is not managed by this script (or does not exist)."
  cp -p "$CONF" "$CONF.bak.$(date +%F-%H%M%S)"
  pyedit "$CONF" "$(SH_BEGIN "$name")" "$(SH_END "$name")"
  testparm -s >/dev/null 2>&1 || die "The resulting configuration is invalid; the backup is at $CONF.bak.*"
  systemctl reload smbd 2>/dev/null || systemctl restart smbd
  say "Share '$name' removed from the configuration. Data on disk was not touched."
}

if [ "$LIST" = 1 ]; then list_shares; exit 0; fi
if [ -n "$REMOVE" ]; then remove_share "$REMOVE"; exit 0; fi

# ---------------------------------------------------------------- already installed?
if command -v smbd >/dev/null 2>&1 && [ -z "$EDIT" ]; then
  # a given --path/--name means the user is adding a share on purpose
  if [ -n "$SHARE_PATH" ] || [ -n "$SHARE_NAME" ]; then EXIST_MODE="${EXIST_MODE:-update}"; fi
  say "Samba is already installed (current setup)"
  echo "  version : $(smbd --version 2>/dev/null | head -n1)"
  echo "  service : $(systemctl is-active smbd 2>/dev/null || true)"
  echo "  port 445: $(ss -ltn 2>/dev/null | grep -qE ':445\b' && echo listening || echo 'not listening')"
  echo
  list_shares || true
  echo
  decide_existing "Samba"
fi

# ================================================================ TUI
TUI=0; MENU_SEL=0
if [ "$NO_TUI" = 0 ] && [ "$YES" = 0 ] && [ -t 0 ] && [ -t 1 ]; then TUI=1; fi
trap 'printf "\033[?25h\033[?7h"' EXIT

menu() {  # menu "Title" initial_index item... -> MENU_SEL ; returns 1 if cancelled
  local title="$1" sel="$2"; shift 2
  local -a items=("$@"); local n=${#items[@]} i key rest
  if ! [ "$sel" -ge 0 ] 2>/dev/null || [ "$sel" -ge "$n" ]; then sel=0; fi
  printf '\n\033[1m%s\033[0m\n\033[2m(up/down select, Enter confirm, q cancel)\033[0m\n' "$title"
  printf '\033[?25l\033[?7l'
  while true; do
    for i in "${!items[@]}"; do
      if [ "$i" -eq "$sel" ]; then printf '\033[2K\033[7m ❯ %s \033[0m\n' "${items[$i]}"
      else printf '\033[2K    %s\n' "${items[$i]}"; fi
    done
    IFS= read -rsn1 key || key=q
    if [ "$key" = $'\e' ]; then rest=""; IFS= read -rsn2 -t 0.05 rest || true; key="$key$rest"; fi
    case "$key" in
      $'\e[A'|k) sel=$(( (sel - 1 + n) % n )) ;;
      $'\e[B'|j) sel=$(( (sel + 1) % n )) ;;
      '') break ;;
      q|Q|$'\e') printf '\033[?25h\033[?7h'; return 1 ;;
      [1-9]) if [ "$key" -le "$n" ]; then sel=$((key - 1)); fi ;;
    esac
    printf '\033[%dA' "$n"
  done
  printf '\033[?25h\033[?7h'
  MENU_SEL=$sel
}

prompt_valid() {  # prompt_valid VAR "Label" default validator
  local var="$1" label="$2" def="$3" fn="$4" val
  while true; do
    read -rp "$label${def:+ [$def]}: " val
    val="${val:-$def}"
    if [ -n "$val" ] && "$fn" "$val"; then printf -v "$var" '%s' "$val"; return 0; fi
    warn "Invalid value, try again."
  done
}
v_name() { [[ "$1" =~ ^[A-Za-z0-9_-]{1,32}$ ]]; }
v_path() { [[ "$1" = /* ]]; }

local_users() {
  getent passwd | awk -F: '$3>=1000 && $3<60000 && $7 !~ /(nologin|false)$/ {print $1}' | sort
}
fs_of() { findmnt -no FSTYPE -T "$1" 2>/dev/null | head -n1; }
no_posix_fs() { case "$(fs_of "$1")" in ntfs|ntfs3|fuseblk|exfat|vfat|msdos) return 0 ;; *) return 1 ;; esac; }

# ---------------------------------------------------------------- initial menu (existing shares)
if [ "$TUI" = 1 ] && [ "${#ORIG_ARGS[@]}" -eq 0 ] && [ -z "$EDIT" ]; then
  mapfile -t _rows < <(shares_tsv)
  if [ "${#_rows[@]}" -gt 0 ]; then
    _names=(); _items=("Create a new share")
    for _r in "${_rows[@]}"; do
      IFS=$'\x1f' read -r _n _p _ro _u _fu <<<"$_r"
      _names+=("$_n")
      _items+=("$(printf 'Edit/overwrite: %-18s %-30s %s, %s' "$_n" "$_p" "$_u" "$([ "$_ro" = yes ] && echo read-only || echo read-write)")")
    done
    _items+=("Remove a share...")
    menu "${#_names[@]} share(s) from this script already exist. What do you want to do?" 0 "${_items[@]}" || { echo "Cancelled."; exit 1; }
    if [ "$MENU_SEL" -ge 1 ] && [ "$MENU_SEL" -le "${#_names[@]}" ]; then
      EDIT="${_names[$((MENU_SEL - 1))]}"
    elif [ "$MENU_SEL" -gt "${#_names[@]}" ]; then
      menu "Which share to remove? (data on disk is not deleted)" 0 "${_names[@]}" || { echo "Cancelled."; exit 1; }
      _del="${_names[$MENU_SEL]}"
      menu "Remove '$_del' from the configuration?" 1 "Yes, remove" "Cancel" || { echo "Cancelled."; exit 1; }
      [ "$MENU_SEL" = 0 ] || { echo "Cancelled."; exit 1; }
      remove_share "$_del"; exit 0
    fi
  fi
fi

# ---------------------------------------------------------------- --edit: load existing values
if [ -n "$EDIT" ]; then
  _found=0
  while IFS=$'\x1f' read -r _n _p _ro _u _fu; do
    [ "$_n" = "$EDIT" ] || continue
    _found=1
    { [ -z "$SHARE_NAME" ] || [ "$SHARE_NAME" = "$EDIT" ]; } || die "--name ($SHARE_NAME) differs from --edit ($EDIT). Renaming = create a new share, then --remove the old one."
    SHARE_NAME="$EDIT"
    if [ -z "$SHARE_PATH" ]; then SHARE_PATH="$_p"; PATH_FROM_EDIT=1; fi
    if [ "${#USERS[@]}" -eq 0 ]; then read -ra USERS <<<"$_u"; USERS_FROM_EDIT=1; fi
    if [ "$RO_SET" = 0 ]; then if [ "$_ro" = yes ]; then RO=1; else RO=0; fi; fi
  done < <(shares_tsv)
  [ "$_found" = 1 ] || die "Share '$EDIT' not found. See the list: $0 --list"
  if [ "$ACCESS_SET" = 0 ]; then _a=$(current_access); [ -z "$_a" ] || ACCESS="$_a"; fi
  say "Editing/overwriting share '$EDIT' (old values loaded; options you pass override them)"
fi

# ---------------------------------------------------------------- 1. Location
if [ "$PATH_FROM_EDIT" = 1 ] && [ "$TUI" = 1 ]; then
  menu "1/5  Location of share '$SHARE_NAME'" 0 "Keep: $SHARE_PATH" "Choose another location..." || { echo "Cancelled."; exit 1; }
  [ "$MENU_SEL" = 0 ] || SHARE_PATH=""
fi
if [ -z "$SHARE_PATH" ] && [ "$TUI" = 1 ]; then
  paths=(); labels=()
  while read -r target fstype size avail source; do
    case "$target" in /|/boot|/boot/*|/snap/*|/var/lib/docker*|/run/*|/sys/*|/proc/*) continue ;; esac
    paths+=("$target")
    labels+=("$(printf '%-24s %-8s total %-7s free %-7s %s' "$target" "$fstype" "$size" "$avail" "$source")")
  done < <(findmnt -rn -t ext4,ext3,xfs,btrfs,f2fs,ntfs,ntfs3,fuseblk,exfat,vfat -o TARGET,FSTYPE,SIZE,AVAIL,SOURCE 2>/dev/null)
  paths+=("::new"); labels+=("New folder on the system disk: /srv/samba/<name>")
  paths+=("::manual"); labels+=("Enter a path manually...")

  # Hint for partitions that are not mounted yet
  unm=$(lsblk -rno NAME,FSTYPE,MOUNTPOINT,SIZE 2>/dev/null | awk 'NF==3 && $2 ~ /^(ext[234]|xfs|btrfs|ntfs|exfat|f2fs)$/ {print "/dev/"$1" ("$2", "$3")"}' || true)
  if [ -n "$unm" ]; then
    warn "Partitions not mounted yet: $(echo "$unm" | paste -sd' ' -)"
    warn "Mount first (e.g. mount /dev/sdb1 /mnt/data) and add it to /etc/fstab with the UUID + the nofail option."
  fi
  menu "1/5  Choose the disk/folder to share" 0 "${labels[@]}" || { echo "Cancelled."; exit 1; }
  choice="${paths[$MENU_SEL]}"
  case "$choice" in
    ::new)    prompt_valid _fn "Folder name" "${SHARE_NAME:-Shared}" v_name; SHARE_PATH="/srv/samba/$_fn"; [ -n "$SHARE_NAME" ] || SHARE_NAME="$_fn" ;;
    ::manual) prompt_valid SHARE_PATH "Absolute path" "" v_path ;;
    *)        SHARE_PATH="$choice" ;;
  esac
fi
[ -n "$SHARE_PATH" ] || die "Path is empty. Use --path /mnt/data."
SHARE_PATH="${SHARE_PATH%/}"
[[ "$SHARE_PATH" = /* ]] || die "--path must be absolute."
case "$SHARE_PATH" in
  ""|/etc|/etc/*|/proc|/proc/*|/sys|/sys/*|/dev|/dev/*|/boot|/boot/*|/root|/root/*|/usr|/usr/*|/bin|/sbin|/lib*|/var/lib/samba*)
    die "Refusing to share '$SHARE_PATH' (system/sensitive location)." ;;
esac
[ "$SHARE_PATH" = "/home" ] && warn "Sharing all of /home exposes every user's folders. Consider a subfolder."

# ---------------------------------------------------------------- 2. Name
if [ -z "$SHARE_NAME" ]; then
  def_name=$(printf '%s' "$(basename "$SHARE_PATH")" | tr -c 'A-Za-z0-9_-' '_' | cut -c1-32)
  if [ "$TUI" = 1 ]; then
    printf '\n\033[1m2/5  Share name\033[0m \033[2m(shown in Finder)\033[0m\n'
    prompt_valid SHARE_NAME "Name" "${def_name:-Shared}" v_name
  else
    SHARE_NAME="${def_name:-Shared}"
  fi
fi

# ---------------------------------------------------------------- 3. User
if [ "$USERS_FROM_EDIT" = 1 ] && [ "$TUI" = 1 ]; then
  mapfile -t cand < <(local_users)
  menu "3/5  Users allowed to access '$SHARE_NAME'" 0 "Keep: ${USERS[*]}" "${cand[@]}" || { echo "Cancelled."; exit 1; }
  if [ "$MENU_SEL" -gt 0 ]; then USERS=("${cand[$((MENU_SEL - 1))]}"); fi
fi
if [ "${#USERS[@]}" -eq 0 ]; then
  mapfile -t cand < <(local_users)
  [ "${#cand[@]}" -gt 0 ] || die "No regular user (uid>=1000). Create one first: adduser NAME. Root is deliberately not used for SMB."
  if [ "$TUI" = 1 ]; then
    menu "3/5  Choose the users allowed to access the share" 0 "${cand[@]}" || { echo "Cancelled."; exit 1; }
    USERS=("${cand[$MENU_SEL]}")
  elif [ -n "${SUDO_USER:-}" ] && id "$SUDO_USER" >/dev/null 2>&1 && [ "$SUDO_USER" != root ]; then
    USERS=("$SUDO_USER")
  else
    USERS=("${cand[0]}")
  fi
fi
for u in "${USERS[@]}"; do
  [ "$u" != root ] || die "The root account must not be used for SMB. Use a regular user."
  id "$u" >/dev/null 2>&1 || die "User '$u' does not exist on this system."
done

# ---------------------------------------------------------------- 4. Access + mode
if [ "$TUI" = 1 ]; then
  def_acc=0; case "$ACCESS" in tailscale) def_acc=1 ;; lan) def_acc=2 ;; both) def_acc=3 ;; esac
  menu "4/5  Who may reach this share? (applies to ALL shares)" "$def_acc" \
    "Anyone on the internet (default; login with a Samba password required, SMB3 + encryption)" \
    "Tailscale only (restricted by hosts allow, enable ufw as a second layer)" \
    "Local network (LAN) only" \
    "Tailscale and LAN" || { echo "Cancelled."; exit 1; }
  case "$MENU_SEL" in 0) ACCESS=public ;; 1) ACCESS=tailscale ;; 2) ACCESS=lan ;; 3) ACCESS=both ;; esac
  if [ "$RO_SET" = 0 ]; then
    menu "     Share mode" "$RO" "Read and write" "Read-only" || { echo "Cancelled."; exit 1; }
    RO=$MENU_SEL
  fi
fi

# ---------------------------------------------------------------- configuration to be generated
LAN_IF=$(ip -4 route show default 2>/dev/null | awk '{for(i=1;i<NF;i++) if($i=="dev"){print $(i+1); exit}}' || true)
LAN_CIDR=""
if [ -n "$LAN_IF" ]; then
  LAN_CIDR=$(python3 - "$(ip -4 -o addr show dev "$LAN_IF" scope global 2>/dev/null | awk '{print $4; exit}')" <<'PY' 2>/dev/null || true
import ipaddress, sys
try: print(ipaddress.ip_interface(sys.argv[1]).network)
except Exception: pass
PY
)
fi

IFACES="lo"; ALLOW="127.0.0.1"; BIND=yes
if [ "$ACCESS" = public ]; then
  # no network restriction: listen on all addresses; only the Samba login protects the share
  BIND=no
  ALLOW="$ALLOW 0.0.0.0/0 ::/0"
fi
if [ "$ACCESS" = tailscale ] || [ "$ACCESS" = both ]; then
  # Samba often will NOT listen on tailscale0 (point-to-point /32 interface) when
  # selected via 'interfaces'. So when Tailscale is used: listen on all addresses (wildcard)
  # and restrict via 'hosts allow' (+ ufw).
  BIND=no
  IFACES="$IFACES tailscale0"; ALLOW="$ALLOW 100.64.0.0/10 fd7a:115c:a1e0::/48"
fi
if [ "$ACCESS" = lan ] || [ "$ACCESS" = both ]; then
  [ -n "$LAN_IF" ] && [ -n "$LAN_CIDR" ] || die "Could not detect the LAN (interface/subnet). Use --access tailscale."
  IFACES="$IFACES $LAN_IF"; ALLOW="$ALLOW $LAN_CIDR"
fi

NOPOSIX=0; if [ -e "$SHARE_PATH" ] && no_posix_fs "$SHARE_PATH"; then NOPOSIX=1; fi
FIRST_USER="${USERS[0]}"
VALID_USERS="${USERS[*]}"

BIND_LINES="   # listen on all addresses; access is restricted by hosts allow (and ufw)"
if [ "$BIND" = yes ]; then BIND_LINES="   interfaces = $IFACES
   bind interfaces only = yes"; fi

GLOBAL_TXT="$GLOBAL_BEGIN
[global]
   server role = standalone server
   server string = %h
   workgroup = WORKGROUP
   security = user
   map to guest = never
   restrict anonymous = 2
   server min protocol = SMB3
   server smb encrypt = desired
   smb ports = 445
   disable netbios = yes
$BIND_LINES
   hosts allow = $ALLOW
   hosts deny = ALL
   load printers = no
   printing = bsd
   printcap name = /dev/null
   disable spoolss = yes
   log file = /var/log/samba/log.%m
   max log size = 1000
   # macOS compatibility
   vfs objects = catia fruit streams_xattr
   fruit:metadata = stream
   fruit:model = MacSamba
   fruit:posix_rename = yes
   fruit:veto_appledouble = no
   fruit:nfs_aces = no
   fruit:wipe_intentionally_left_blank_rfork = yes
   fruit:delete_empty_adfiles = yes
$GLOBAL_END"

SHARE_TXT="$(SH_BEGIN "$SHARE_NAME")
[$SHARE_NAME]
   path = $SHARE_PATH
   browseable = yes
   read only = $([ "$RO" = 1 ] && echo yes || echo no)
   valid users = $VALID_USERS
   force group = sambashare
   create mask = 0664
   directory mask = 2775$([ "$NOPOSIX" = 1 ] && printf '\n   force user = %s' "$FIRST_USER" || true)
$(SH_END "$SHARE_NAME")"

# Tailscale access needs Tailscale up on this machine
if [ "$ACCESS" = tailscale ] || [ "$ACCESS" = both ]; then
  if ! { command -v tailscale >/dev/null 2>&1 && [ -n "$(tailscale ip -4 2>/dev/null | head -n1 || true)" ]; }; then
    msg="Access '$ACCESS' needs Tailscale, but it is not installed or not logged in. Run: ./setup.sh tailscale  (or use --access public|lan)"
    if [ "$DRY" = 1 ]; then warn "(dry-run) $msg"; else die "$msg"; fi
  fi
fi

# Summary
EXIST_NAMES=$(shares_tsv | cut -d$'\x1f' -f1 || true)
OTHERS=$(grep -vxF "$SHARE_NAME" <<<"$EXIST_NAMES" | paste -sd' ' - || true)
if grep -qxF "$SHARE_NAME" <<<"$EXIST_NAMES"; then ACTION="OVERWRITE an existing share"; else ACTION="new share"; fi
echo
echo "Action    : $ACTION"
echo "Share     : $SHARE_NAME  ->  $SHARE_PATH$([ "$NOPOSIX" = 1 ] && echo "  (filesystem without Unix permissions: using force user)")"
echo "Users     : $VALID_USERS"
echo "Access    : $ACCESS  (hosts allow: $ALLOW | bind interfaces only: $BIND)"
echo "Mode      : $([ "$RO" = 1 ] && echo 'read-only' || echo 'read + write')"
[ -z "$OTHERS" ] || echo "Note      : the [global] block (including access) also applies to the other shares: $OTHERS"
if [ "$DRY" = 1 ]; then
  echo; echo "---- configuration blocks (dry-run) ----"; echo "$GLOBAL_TXT"; echo; echo "$SHARE_TXT"; echo "------------------------------------"
  echo "(dry-run: nothing was changed)"; exit 0
fi

if [ "$YES" = 0 ]; then
  [ -t 0 ] || die "Non-interactive mode requires --yes."
  if [ "$TUI" = 1 ]; then
    menu "5/5  Apply?" 0 "Yes, apply" "Cancel" || { echo "Cancelled."; exit 1; }
    [ "$MENU_SEL" = 0 ] || { echo "Cancelled."; exit 1; }
  else
    read -rp "Apply? [y/N] " a; [ "${a:-n}" = y ] || { echo "Cancelled."; exit 1; }
  fi
fi

# ---------------------------------------------------------------- installation
say "Installing Samba"
export DEBIAN_FRONTEND=noninteractive
if ! command -v smbd >/dev/null; then
  for i in 1 2 3; do
    apt-get -o DPkg::Lock::Timeout=600 install -y --fix-missing samba && break
    echo "apt failed ($i/3), running apt update and retrying..."; apt-get update -y || true; sleep 3
  done
fi
command -v smbd >/dev/null || die "Samba failed to install."

# Prevent overwriting other existing shares
if [ -f "$CONF" ] && ! grep -q "$GLOBAL_BEGIN" "$CONF"; then
  others=$(testparm -s 2>/dev/null | grep -E '^\[' | grep -vE '^\[(global|printers|print\$)\]' || true)
  if [ -n "$others" ] && [ "$REPLACE" = 0 ]; then
    die "smb.conf already has other shares ($(echo "$others" | paste -sd' ' -)). Add --replace-config to replace it (it is backed up)."
  fi
fi

say "Group, folder, and permissions"
groupadd -f sambashare
for u in "${USERS[@]}"; do usermod -aG sambashare "$u"; done
mkdir -p "$SHARE_PATH"
if [ "$NOPOSIX" = 0 ]; then
  chown "$FIRST_USER:sambashare" "$SHARE_PATH"
  chmod 2775 "$SHARE_PATH"
  if [ "$FIXPERMS" = 1 ]; then
    warn "--fix-perms: changing the group/permissions of everything in $SHARE_PATH"
    chgrp -R sambashare "$SHARE_PATH"
    find "$SHARE_PATH" -type d -exec chmod 2775 {} +
    find "$SHARE_PATH" -type f -exec chmod g+rw {} +
  fi
else
  warn "Filesystem '$(fs_of "$SHARE_PATH")' does not support Unix permissions; access goes through 'force user = $FIRST_USER'."
fi

say "Writing the configuration"
[ -f "$CONF" ] && cp -p "$CONF" "$CONF.bak.$(date +%F-%H%M%S)"
TMP=$(mktemp -d); trap 'rm -rf "$TMP"; printf "\033[?25h\033[?7h"' EXIT
cp -p "$CONF" "$TMP/new.conf" 2>/dev/null || : > "$TMP/new.conf"
if ! grep -q "$GLOBAL_BEGIN" "$TMP/new.conf"; then
  # first run: start from a clean config (existing shares are already guarded against above)
  : > "$TMP/new.conf"
fi
printf '%s\n' "$GLOBAL_TXT" > "$TMP/g.blk";  pyedit "$TMP/new.conf" "$GLOBAL_BEGIN" "$GLOBAL_END" "$TMP/g.blk"
printf '%s\n' "$SHARE_TXT"  > "$TMP/s.blk";  pyedit "$TMP/new.conf" "$(SH_BEGIN "$SHARE_NAME")" "$(SH_END "$SHARE_NAME")" "$TMP/s.blk"
testparm -s "$TMP/new.conf" >/dev/null 2>"$TMP/err" || { cat "$TMP/err"; die "The configuration is invalid; nothing was changed."; }
install -m 644 "$TMP/new.conf" "$CONF"

say "Samba accounts (password separate from the login password)"
for u in "${USERS[@]}"; do
  if pdbedit -L 2>/dev/null | cut -d: -f1 | grep -qx "$u"; then
    echo "  $u: already has a Samba account (change: smbpasswd $u)"
  else
    if [ -t 0 ]; then echo "  Set the Samba password for '$u':"; smbpasswd -a "$u"
    else warn "$u has no Samba account yet. Run: sudo smbpasswd -a $u"; fi
  fi
done

say "Starting the service"
systemctl disable --now nmbd >/dev/null 2>&1 || true
systemctl enable smbd >/dev/null 2>&1 || true
systemctl restart smbd
sleep 1
systemctl is-active --quiet smbd || { journalctl -u smbd -n 20 --no-pager; die "smbd is not running."; }

# Firewall: only if ufw is already active (it is not enabled here, to avoid locking out SSH)
if command -v ufw >/dev/null && ufw status 2>/dev/null | grep -q "Status: active"; then
  say "ufw is active: opening port 445 according to the access setting"
  if [ "$ACCESS" = public ]; then ufw allow 445/tcp >/dev/null; fi
  if [ "$ACCESS" = tailscale ] || [ "$ACCESS" = both ]; then ufw allow in on tailscale0 to any port 445 proto tcp >/dev/null; fi
  if [ "$ACCESS" = lan ] || [ "$ACCESS" = both ]; then ufw allow in on "$LAN_IF" from "$LAN_CIDR" to any port 445 proto tcp >/dev/null; fi
else
  warn "ufw is not active; no firewall rule was changed. The only restriction is 'hosts allow' in Samba."
  if [ "$BIND" = no ]; then
    warn "Port 445 listens on all interfaces. Enabling ufw is recommended (CAREFUL not to lock out SSH):"
    if [ "$ACCESS" = public ]; then warn "  ufw allow OpenSSH && ufw allow 445/tcp && ufw enable"
    else warn "  ufw allow OpenSSH && ufw allow in on tailscale0 to any port 445 proto tcp && ufw enable"; fi
  fi
fi

if { [ "$ACCESS" = tailscale ] || [ "$ACCESS" = both ]; } && ! ip link show tailscale0 >/dev/null 2>&1; then
  warn "Interface tailscale0 does not exist yet. Install/enable Tailscale (tailscale up), then: sudo systemctl restart smbd"
fi

TS_IP=""; command -v tailscale >/dev/null && TS_IP=$(tailscale ip -4 2>/dev/null | head -n1 || true)
if [ "$ACCESS" != lan ] && [ -n "$TS_IP" ]; then
  if ss -ltn 2>/dev/null | grep -qE "(0\.0\.0\.0|\*|$TS_IP):445\b"; then
    echo "Check: smbd is listening on an address reachable over Tailscale ($TS_IP). OK"
  else
    warn "smbd is NOT listening on $TS_IP. Run: ss -ltn | grep :445 ; testparm -s | grep -E 'interfaces|bind'"
  fi
fi
PUB_IP=""; [ "$ACCESS" != public ] || PUB_IP=$(ip -4 -o addr show dev "$LAN_IF" scope global 2>/dev/null | awk '{print $4; exit}' | cut -d/ -f1)
HOST_SHOW="${PUB_IP:-${TS_IP:-$(hostname)}}"
say "Done"
cat <<EOF

On the MacBook: Finder -> Cmd+K -> smb://$HOST_SHOW/$SHARE_NAME
Login        : user '$FIRST_USER' + Samba password
List shares  : sudo $0 --list
Edit/overwrite: sudo $0 --edit $SHARE_NAME
Check status : sudo $0 --status
Remove share : sudo $0 --remove $SHARE_NAME
Note         : if a new user is added to the 'sambashare' group, they must log in again for the group to take effect.
EOF
