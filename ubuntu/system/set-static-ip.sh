#!/usr/bin/env bash
# set-static-ip.sh - set a static IPv4 address via netplan (Ubuntu), with rollback safety
set -euo pipefail

usage() {
cat <<'EOF'
set-static-ip.sh - safely set a static IPv4 address via /etc/netplan

USAGE
  sudo ./set-static-ip.sh [options]

INTERACTIVE MODE (no options in a terminal)
  Arrow-key menu: pick a physical interface -> type the IP -> set the prefix
  (/8 to /30, netmask and host range shown live) -> gateway -> DNS ->
  how to apply. Keys: up/down select, left/right change prefix, Enter ok, q/Esc cancel.

OPTIONS
  -h, --help          Show this help
  --list              Show network interfaces and the current configuration, then exit
  --iface NAME        Interface (e.g. eth0, enp3s0). Default: the one used by the default route
  --ip CIDR           Static address with prefix, e.g. 192.168.1.50/24
  --gw ADDRESS        Gateway, e.g. 192.168.1.1
  --dns A,B           DNS servers, comma-separated (default: current DNS, or 1.1.1.1,8.8.8.8)
  --file NAME         Netplan file name (default: 99-static-ip.yaml)
  --dry-run           Only show the YAML that would be created, change nothing
  --no-tui            Disable the arrow-key menu; use plain text questions
  -y, --yes           Do not ask for confirmation
  --remote-safe       Safe mode for SSH: apply, then AUTOMATICALLY roll back within
                      --timeout seconds unless you run --confirm from the new IP
  --timeout N         Seconds (default 120 for 'netplan try', 300 for --remote-safe)
  --confirm           Cancel the automatic rollback (after --remote-safe succeeded)
  --restore           Restore the configuration from the latest backup

EXAMPLES
  sudo ./set-static-ip.sh --list
  sudo ./set-static-ip.sh                      # interactive menu (arrows)
  sudo ./set-static-ip.sh --ip 192.168.1.50/24 --gw 192.168.1.1 --dns 1.1.1.1,8.8.8.8
  sudo ./set-static-ip.sh --ip 192.168.1.60/24 --gw 192.168.1.1 --remote-safe
  sudo ./set-static-ip.sh --confirm            # from the new IP, once connected

HOW IT WORKS & SAFETY
  1. Detects the current values as defaults and validates input (IP, subnet, gateway).
  2. Backs up all /etc/netplan/*.yaml files to /root/netplan-backup/<time>/
  3. Writes ONE 'overlay' file (mode 600) that only changes the target interface.
     Existing netplan files are NOT deleted/moved: netplan merges them all, so other
     settings (match/set-name, Wi-Fi access points, other interfaces) stay intact.
     The 99-* file name is chosen so it is read last and overrides an earlier 'dhcp4: true'.
  4. Normal mode : 'netplan try' - reverts automatically if you do not press ENTER.
                   Good from a console/monitor, or when the IP does not change.
     --remote-safe: for SSH when the IP CHANGES; the connection will drop, reconnect to the
                   new IP, then run --confirm before the timeout. Otherwise the old
                   configuration is restored automatically.
  5. Wi-Fi interfaces are supported (the 'wifis' section); the SSID and password stay from the old file.
     Virtual interfaces (tailscale0, docker0, br-*, veth*, virbr*) are rejected.

TIPS
  - Pick an IP outside the router's DHCP range, or create a reservation on the router.
  - On a VPS, make sure the IP/gateway match the provider panel; a wrong value = unreachable server.
  - Server on Wi-Fi? Consider an Ethernet cable or a DHCP reservation on the router; a static IP on
    Wi-Fi still works, but if the SSID/password changes the connection will drop.
EOF
}

IFACE=""; IPCIDR=""; GW=""; DNS=""; FILE_NAME="99-static-ip.yaml"
DRY=0; YES=0; NO_TUI=0; REMOTE=0; TIMEOUT=""; DO_CONFIRM=0; DO_RESTORE=0; DO_LIST=0
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --list) DO_LIST=1 ;;
    --iface) shift; IFACE="${1:?--iface needs a value}" ;;
    --ip) shift; IPCIDR="${1:?--ip needs a value}" ;;
    --gw) shift; GW="${1:?--gw needs a value}" ;;
    --dns) shift; DNS="${1:?--dns needs a value}" ;;
    --file) shift; FILE_NAME="${1:?--file needs a value}" ;;
    --dry-run) DRY=1 ;;
    --no-tui) NO_TUI=1 ;;
    -y|--yes) YES=1 ;;
    --remote-safe) REMOTE=1 ;;
    --timeout) shift; TIMEOUT="${1:?--timeout needs a value}" ;;
    --confirm) DO_CONFIRM=1 ;;
    --restore) DO_RESTORE=1 ;;
    *) echo "Unknown option: $1"; echo; usage; exit 1 ;;
  esac
  shift
done

[[ "$FILE_NAME" =~ ^[A-Za-z0-9._-]+\.yaml$ ]] || { echo "--file must end in .yaml and contain only letters/digits/._-"; exit 1; }
[ -z "$TIMEOUT" ] || [[ "$TIMEOUT" =~ ^[0-9]+$ ]] || { echo "--timeout must be a number (seconds)"; exit 1; }

NETPLAN_DIR=/etc/netplan
OUR_FILE="$NETPLAN_DIR/$FILE_NAME"
STATE_DIR=/var/lib/netplan-static
STATE_FILE="$STATE_DIR/last_backup"
TIMER_UNIT=netplan-static-rollback

say() { printf '\033[1;32m==> %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m!!  %s\033[0m\n' "$*"; }
die() { printf '\033[1;31mERR %s\033[0m\n' "$*" >&2; exit 1; }

# ---------------------------------------------------------------- detection
detect() {
  command -v ip >/dev/null || return 0
  D_IFACE=$(ip -4 route show default 2>/dev/null | awk '{for(i=1;i<NF;i++) if($i=="dev"){print $(i+1); exit}}')
  D_GW=$(ip -4 route show default 2>/dev/null | awk '{for(i=1;i<NF;i++) if($i=="via"){print $(i+1); exit}}')
  local use="${IFACE:-${D_IFACE:-}}"
  D_CIDR=""; D_DNS=""
  if [ -n "$use" ]; then
    D_CIDR=$(ip -4 -o addr show dev "$use" scope global 2>/dev/null | awk '{print $4; exit}')
    if command -v resolvectl >/dev/null; then
      D_DNS=$(resolvectl dns "$use" 2>/dev/null | sed 's/^[^:]*: *//' | grep -oE '([0-9]{1,3}\.){3}[0-9]{1,3}' | paste -sd, - || true)
    fi
  fi
}
D_IFACE=""; D_GW=""; D_CIDR=""; D_DNS=""
detect || true

if [ "$DO_LIST" = 1 ]; then
  echo "Interfaces:"; ip -br -4 addr 2>/dev/null || true
  echo; echo "Default route:"; ip -4 route show default 2>/dev/null || true
  echo; echo "Netplan files:"; ls -l "$NETPLAN_DIR"/*.yaml 2>/dev/null || echo "  (none)"
  echo; echo "Detected -> iface=${D_IFACE:-?} ip=${D_CIDR:-?} gw=${D_GW:-?} dns=${D_DNS:-?}"
  exit 0
fi

[ "$(id -u)" -eq 0 ] || die "Run as root: sudo $0 ..."

# ---------------------------------------------------------------- restore
do_restore() {
  [ -f "$STATE_FILE" ] || die "No backup recorded ($STATE_FILE)."
  local bk; bk=$(cat "$STATE_FILE")
  [ -d "$bk" ] || die "Backup folder not found: $bk"
  say "Restoring from $bk"
  rm -f "$OUR_FILE"
  shopt -s nullglob
  local f; for f in "$bk"/*.yaml; do cp -p "$f" "$NETPLAN_DIR/"; done
  shopt -u nullglob
  netplan apply
  say "Done. The old configuration has been applied."
}

if [ "$DO_CONFIRM" = 1 ]; then
  systemctl stop "$TIMER_UNIT.timer" "$TIMER_UNIT.service" 2>/dev/null || true
  say "Automatic rollback CANCELLED. The new configuration is kept."
  exit 0
fi
if [ "$DO_RESTORE" = 1 ]; then
  systemctl stop "$TIMER_UNIT.timer" 2>/dev/null || true
  do_restore; exit 0
fi

if [ -n "$IPCIDR" ] && [[ "$IPCIDR" != */* ]]; then die "--ip must be in CIDR format, e.g. 192.168.1.50/24"; fi

# ================================================================ TUI (arrow-key menu)
SYSFS_NET="${SYSFS_NET:-/sys/class/net}"
TUI=0; TUI_USED=0; MENU_SEL=0; PICK_PREFIX=24
if [ "$NO_TUI" = 0 ] && [ "$YES" = 0 ] && [ -t 0 ] && [ -t 1 ]; then TUI=1; fi
cursor_show() { printf '\033[?25h\033[?7h'; }
trap cursor_show EXIT

# menu "Title" initial_index item...   -> MENU_SEL ; returns 1 if cancelled
menu() {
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

ip2int() { local a b c d; IFS=. read -r a b c d <<<"$1"; echo $(( (a<<24)|(b<<16)|(c<<8)|d )); }
int2ip() { echo "$(( ($1>>24)&255 )).$(( ($1>>16)&255 )).$(( ($1>>8)&255 )).$(( $1&255 ))"; }

# prefix_picker IP initial_prefix  -> PICK_PREFIX ; returns 1 if cancelled
prefix_picker() {
  local ip="$1" p="$2" key rest m net bc hosts ipi
  if ! [ "$p" -ge 8 ] 2>/dev/null || [ "$p" -gt 30 ]; then p=24; fi
  ipi=$(ip2int "$ip")
  printf '\n\033[1mSubnet prefix for %s\033[0m\n\033[2m(left/right or up/down change prefix, Enter ok, q cancel)\033[0m\n' "$ip"
  printf '\033[?25l\033[?7l'
  while true; do
    m=$(( (0xFFFFFFFF << (32 - p)) & 0xFFFFFFFF ))
    net=$(( ipi & m )); bc=$(( net | (~m & 0xFFFFFFFF) )); hosts=$(( (1 << (32 - p)) - 2 ))
    printf '\r\033[2K\033[7m ❮ /%-2s ❯ \033[0m netmask %s | network %s/%s | hosts %s - %s (%s)' \
      "$p" "$(int2ip $m)" "$(int2ip $net)" "$p" "$(int2ip $((net + 1)))" "$(int2ip $((bc - 1)))" "$hosts"
    IFS= read -rsn1 key || key=q
    if [ "$key" = $'\e' ]; then rest=""; IFS= read -rsn2 -t 0.05 rest || true; key="$key$rest"; fi
    case "$key" in
      $'\e[C'|$'\e[A'|+|=|l) if [ "$p" -lt 30 ]; then p=$((p + 1)); fi ;;
      $'\e[D'|$'\e[B'|-|_|h) if [ "$p" -gt 8 ]; then p=$((p - 1)); fi ;;
      '') break ;;
      q|Q|$'\e') printf '\n\033[?25h\033[?7h'; return 1 ;;
    esac
  done
  printf '\n\033[?25h\033[?7h'
  PICK_PREFIX=$p
}

# prompt_valid VAR "Label" default validator_fn   (repeat until valid)
prompt_valid() {
  local var="$1" label="$2" def="$3" fn="$4" val
  while true; do
    read -rp "$label${def:+ [$def]}: " val
    val="${val:-$def}"
    if [ -n "$val" ] && "$fn" "$val"; then printf -v "$var" '%s' "$val"; return 0; fi
    warn "Invalid value, try again."
  done
}
v_ip()  { python3 -c 'import ipaddress,sys; i=ipaddress.ip_interface(sys.argv[1]); sys.exit(0 if i.version==4 else 1)' "$1" 2>/dev/null; }
v_gw()  { python3 -c 'import ipaddress,sys; i=ipaddress.ip_interface(sys.argv[1]); g=ipaddress.ip_address(sys.argv[2]); sys.exit(0 if (g.version==4 and g in i.network and g!=i.ip) else 1)' "$IPCIDR" "$1" 2>/dev/null; }
first_host() { python3 -c 'import ipaddress,sys; i=ipaddress.ip_interface(sys.argv[1]); h=list(i.network.hosts()); print(next((x for x in h if x!=i.ip), h[0]))' "$1"; }

# List of physical NICs (virtual interfaces have no /sys/class/net/X/device)
NIC_NAMES=(); NIC_LABELS=()
list_nics() {
  local d n type state addr mark
  NIC_NAMES=(); NIC_LABELS=()
  for d in "$SYSFS_NET"/*; do
    [ -e "$d" ] || continue
    n=$(basename "$d")
    [ -e "$d/device" ] || continue
    type="Ethernet"
    if [ -d "$d/wireless" ] || [ -d "$d/phy80211" ]; then type="Wi-Fi"; fi
    state=$(cat "$d/operstate" 2>/dev/null || echo "?")
    addr=$(ip -4 -o addr show dev "$n" scope global 2>/dev/null | awk '{print $4; exit}')
    mark=""; if [ "$n" = "$D_IFACE" ]; then mark="  <- default route"; fi
    NIC_NAMES+=("$n")
    NIC_LABELS+=("$(printf '%-18s %-9s %-8s %-19s%s' "$n" "$type" "${state^^}" "${addr:-(no IPv4)}" "$mark")")
  done
}

interactive_ok() { [ -t 0 ] && { [ "$YES" = 0 ] || [ "$TUI_USED" = 1 ]; }; }

# ---------------------------------------------------------------- input
ask() {  # ask VAR "question" default   (plain text mode)
  local var="$1" q="$2" def="${3:-}" val=""
  if [ -n "${!var}" ]; then return 0; fi
  if [ -t 0 ] && [ "$YES" = 0 ]; then
    read -rp "$q${def:+ [$def]}: " val
    printf -v "$var" '%s' "${val:-$def}"
  else
    printf -v "$var" '%s' "$def"
  fi
}

if [ "$TUI" = 1 ]; then
  command -v python3 >/dev/null || die "python3 is required."
  if [ -z "$IFACE" ]; then
    list_nics
    [ "${#NIC_NAMES[@]}" -gt 0 ] || die "No physical NIC detected. Use --iface."
    def=0; for i in "${!NIC_NAMES[@]}"; do if [ "${NIC_NAMES[$i]}" = "$D_IFACE" ]; then def=$i; fi; done
    menu "1/5  Choose the network interface (physical NICs only)" "$def" "${NIC_LABELS[@]}" || { echo "Cancelled."; exit 1; }
    IFACE="${NIC_NAMES[$MENU_SEL]}"; TUI_USED=1
  fi
  if [ -n "$IFACE" ] && [ "$IFACE" != "${D_IFACE:-}" ]; then detect || true; fi

  if [ -z "$IPCIDR" ]; then
    cur_ip="${D_CIDR%%/*}"; cur_p="24"; if [ -n "$D_CIDR" ]; then cur_p="${D_CIDR##*/}"; fi
    printf '\n\033[1m2/5  Server IPv4 address\033[0m \033[2m(you may include /prefix, e.g. 192.168.1.50/24)\033[0m\n'
    prompt_valid IP_IN "IP" "$cur_ip" v_ip
    if [[ "$IP_IN" == */* ]]; then ip_in="${IP_IN%%/*}"; p0="${IP_IN##*/}"; else ip_in="$IP_IN"; p0="$cur_p"; fi
    prefix_picker "$ip_in" "$p0" || { echo "Cancelled."; exit 1; }
    IPCIDR="$ip_in/$PICK_PREFIX"; TUI_USED=1
  fi

  if [ -z "$GW" ]; then
    def_gw=""
    if [ -n "$D_GW" ] && v_gw "$D_GW"; then def_gw="$D_GW"; fi
    if [ -z "$def_gw" ]; then
      def_gw=$(first_host "$IPCIDR")
      if [ -n "$D_GW" ]; then warn "The current router ($D_GW) is OUTSIDE subnet $IPCIDR. Double-check the prefix; a wrong subnet = unreachable server."; fi
    fi
    printf '\n\033[1m3/5  Gateway\033[0m \033[2m(usually the router IP; must be in the same subnet as %s)\033[0m\n' "$IPCIDR"
    prompt_valid GW "Gateway" "$def_gw" v_gw; TUI_USED=1
  fi

  if [ -z "$DNS" ]; then
    dns_labels=(); dns_vals=()
    if [ -n "$D_DNS" ]; then dns_labels+=("Current DNS: $D_DNS"); dns_vals+=("$D_DNS"); fi
    dns_labels+=("Router + Cloudflare: $GW, 1.1.1.1");  dns_vals+=("$GW,1.1.1.1")
    dns_labels+=("Cloudflare + Google: 1.1.1.1, 8.8.8.8"); dns_vals+=("1.1.1.1,8.8.8.8")
    dns_labels+=("Google: 8.8.8.8, 8.8.4.4");            dns_vals+=("8.8.8.8,8.8.4.4")
    dns_labels+=("Enter manually...");                        dns_vals+=("")
    menu "4/5  Choose DNS" 0 "${dns_labels[@]}" || { echo "Cancelled."; exit 1; }
    DNS="${dns_vals[$MENU_SEL]}"
    if [ -z "$DNS" ]; then read -rp "DNS (comma-separated): " DNS; fi
    TUI_USED=1
  fi

  if [ "$TUI_USED" = 1 ] && [ "$DRY" = 0 ] && [ "$REMOTE" = 0 ]; then
    m=$(( (0xFFFFFFFF << (32 - ${IPCIDR##*/})) & 0xFFFFFFFF ))
    printf '\n\033[1mSummary\033[0m\n  Interface : %s\n  IP        : %s  (netmask %s)\n  Gateway   : %s\n  DNS       : %s\n' \
      "$IFACE" "$IPCIDR" "$(int2ip $m)" "$GW" "$DNS"
    def_mode=0
    if [ "${IPCIDR%%/*}" != "${D_CIDR%%/*}" ] && [ -n "${SSH_CONNECTION:-}" ]; then def_mode=1; fi
    menu "5/5  How to apply" "$def_mode" \
      "Apply with 'netplan try' (confirm with ENTER, reverts automatically otherwise)" \
      "Apply with --remote-safe (for SSH; automatic rollback unless you run --confirm)" \
      "Only show the YAML (dry-run)" \
      "Cancel" || { echo "Cancelled."; exit 1; }
    case "$MENU_SEL" in
      0) ;;
      1) REMOTE=1 ;;
      2) DRY=1 ;;
      *) echo "Cancelled."; exit 1 ;;
    esac
    YES=1   # the menu choice already counts as confirmation
  fi
fi

ask IFACE  "Interface" "$D_IFACE"
# if the chosen interface differs from the default route, re-detect its values
if [ -n "$IFACE" ] && [ "$IFACE" != "${D_IFACE:-}" ]; then detect || true; fi
ask IPCIDR "Static IPv4 address (CIDR, e.g. 192.168.1.50/24)" "${D_CIDR:-}"
ask GW     "Gateway" "${D_GW:-}"
ask DNS    "DNS (comma-separated)" "${D_DNS:-1.1.1.1,8.8.8.8}"
[ -n "$DNS" ] || DNS="1.1.1.1,8.8.8.8"

[ -n "$IFACE" ]  || die "Unknown interface. Use --iface (see: $0 --list)."
[ -n "$IPCIDR" ] || die "IP address is empty. Use --ip 192.168.1.50/24."
[ -n "$GW" ]     || die "Gateway is empty. Use --gw 192.168.1.1."
[[ "$IFACE" =~ ^[A-Za-z0-9._:-]+$ ]] || die "Invalid interface name: $IFACE"
if command -v ip >/dev/null && ! ip link show "$IFACE" >/dev/null 2>&1; then die "Interface '$IFACE' does not exist."; fi
case "$IFACE" in
  lo|tailscale*|docker*|br-*|veth*|virbr*|wg*|tun*|tap*|zt*)
    die "'$IFACE' is a virtual/loopback interface. Choose a physical NIC (see: $0 --list)." ;;
esac
# The interface type decides the netplan section: wifis or ethernets
SECTION=ethernets
if [ -d "$SYSFS_NET/$IFACE/wireless" ] || [ -d "$SYSFS_NET/$IFACE/phy80211" ]; then SECTION=wifis; fi

# ---------------------------------------------------------------- validation
command -v python3 >/dev/null || die "python3 is required for validation."
python3 - "$IPCIDR" "$GW" "$DNS" <<'PY' || exit 1
import ipaddress, sys
try:
    i = ipaddress.ip_interface(sys.argv[1]); g = ipaddress.ip_address(sys.argv[2])
    assert i.version == 4, "address must be IPv4"
    assert g.version == 4, "gateway must be IPv4"
    assert "/" in sys.argv[1], "include a prefix, e.g. /24"
    assert g in i.network, f"gateway {g} is outside subnet {i.network}"
    assert g != i.ip, "gateway equals the server IP"
    if i.network.prefixlen < 31:
        assert i.ip not in (i.network.network_address, i.network.broadcast_address), "IP is the network/broadcast address"
    for d in sys.argv[3].split(","):
        assert ipaddress.ip_address(d.strip()).version == 4, f"DNS is not IPv4: {d}"
except (ValueError, AssertionError) as e:
    sys.stderr.write(f"ERR validation: {e}\n"); sys.exit(1)
PY
IP_ONLY="${IPCIDR%%/*}"
CUR_IP_ONLY="${D_CIDR%%/*}"

# Warn if the IP is already used by another host
if [ "$IP_ONLY" != "$CUR_IP_ONLY" ] && command -v ping >/dev/null; then
  if ping -c1 -W1 "$IP_ONLY" >/dev/null 2>&1; then
    warn "$IP_ONLY RESPONDS to ping: it may already be used by another device!"
    if interactive_ok; then read -rp "Continue anyway? [y/N] " a; [ "${a:-n}" = y ] || exit 1; fi
  fi
fi

# ---------------------------------------------------------------- YAML
DNS_YAML=$(echo "$DNS" | tr -d ' ')

YAML=$(cat <<EOF
# Overlay created by set-static-ip.sh at $(date -Iseconds)
# Only changes $IFACE; other settings in /etc/netplan/*.yaml still apply.
network:
  version: 2
  $SECTION:
    $IFACE:
      dhcp4: false
      addresses:
        - $IPCIDR
      routes:
        - to: default
          via: $GW
      nameservers:
        addresses: [$DNS_YAML]
EOF
)

echo
echo "Interface: $IFACE ($SECTION) | IP: $IPCIDR | Gateway: $GW | DNS: $DNS_YAML"
echo "---- $OUR_FILE ----"
echo "$YAML"
echo "-------------------"
if [ "$DRY" = 1 ]; then echo "(dry-run: nothing was changed)"; exit 0; fi

command -v netplan >/dev/null || die "netplan not found (not Ubuntu/netplan?)."

IP_CHANGES=0; [ "$IP_ONLY" != "$CUR_IP_ONLY" ] && IP_CHANGES=1
if [ "$IP_CHANGES" = 1 ] && [ -n "${SSH_CONNECTION:-}" ] && [ "$REMOTE" = 0 ]; then
  warn "You are connected over SSH and the IP will CHANGE ($CUR_IP_ONLY -> $IP_ONLY)."
  warn "This session will drop. It is safer to use --remote-safe, or do it from the console."
fi
if [ "$YES" = 0 ]; then
  [ -t 0 ] || die "Non-interactive mode requires --yes."
  read -rp "Apply? [y/N] " a; [ "${a:-n}" = y ] || { echo "Cancelled."; exit 1; }
fi

# ---------------------------------------------------------------- backup + write
BK="/root/netplan-backup/$(date +%F-%H%M%S)"
mkdir -p "$BK" "$STATE_DIR"
chmod 700 /root/netplan-backup "$BK" "$STATE_DIR"   # backups may contain Wi-Fi passwords
shopt -s nullglob
OLD_FILES=("$NETPLAN_DIR"/*.yaml)
shopt -u nullglob
for f in "${OLD_FILES[@]}"; do cp -p "$f" "$BK/"; done
echo "$BK" > "$STATE_FILE"
cp "$0" "$BK/self.sh"; chmod 700 "$BK/self.sh"
say "Backup: $BK (${#OLD_FILES[@]} files)"

# Old files are left in place (only backed up); our overlay merges with them.

umask 077
printf '%s\n' "$YAML" > "$OUR_FILE"
chmod 600 "$OUR_FILE"

# The .orig copy does not end in .yaml, so netplan ignores it; restore uses the copy in $BK/*.yaml
rollback_files() {
  rm -f "$OUR_FILE"
  shopt -s nullglob; local f; for f in "$BK"/*.yaml; do cp -p "$f" "$NETPLAN_DIR/"; done; shopt -u nullglob
}

if ! netplan generate; then
  warn "Netplan validation failed. Restoring the old files."
  rollback_files; netplan generate || true; exit 1
fi

say "Merged configuration that will be used for $IFACE:"
netplan get "$SECTION.$IFACE" 2>/dev/null | sed 's/\(password:\).*/\1 ********/' || true
if interactive_ok; then
  read -rp "Looks right? (make sure dhcp4: false and the access-point/match entries are still there) [y/N] " a
  [ "${a:-n}" = y ] || { rollback_files; netplan generate >/dev/null 2>&1 || true; echo "Cancelled, overlay file removed."; exit 1; }
fi

# ---------------------------------------------------------------- apply
if [ "$REMOTE" = 1 ]; then
  T="${TIMEOUT:-300}"
  command -v systemd-run >/dev/null || { rollback_files; die "systemd-run not found."; }
  systemd-run --unit="$TIMER_UNIT" --on-active="${T}s" "$BK/self.sh" --restore >/dev/null
  say "Automatic rollback scheduled in ${T} seconds."
  say "Applying now... the SSH session may drop."
  say "Reconnect to $IP_ONLY and run:  sudo $0 --confirm"
  netplan apply
  say "Applied. If you cannot connect to $IP_ONLY, wait ${T} seconds: the old configuration is restored automatically."
else
  T="${TIMEOUT:-120}"
  [ -t 0 ] || { rollback_files; die "'netplan try' needs an interactive terminal. Use --remote-safe."; }
  APPLIED=0
  on_exit() { if [ "$APPLIED" = 0 ]; then warn "Not confirmed: restoring the old files."; rollback_files; netplan generate >/dev/null 2>&1 || true; fi; }
  trap on_exit EXIT HUP INT TERM
  say "Running 'netplan try' (timeout ${T}s). Press ENTER to confirm."
  if netplan try --timeout "$T"; then
    APPLIED=1; say "New configuration kept."
  else
    warn "Change rejected or timed out; the network is back as it was."
  fi
fi
