#!/usr/bin/env bash
# install-tailscale.sh - install Tailscale and join the tailnet (official installer + tailscale up)
set -euo pipefail

usage() {
cat <<'EOT'
install-tailscale.sh - install Tailscale and log this server in to your tailnet

USAGE
  ./install-tailscale.sh [options]

OPTIONS
  -h, --help        Show this help
  --no-up           Install only; do not run 'tailscale up'
  --ssh             Also enable Tailscale SSH (tailscale up --ssh)
  --hostname NAME   Machine name in the tailnet (tailscale up --hostname)
  --status          Show whether Tailscale is installed and up, then exit
  --dry-run         Show the commands without running them
  -y, --yes         Do not ask for confirmation

WHAT IT DOES
  1. If 'tailscale' is missing: curl -fsSL https://tailscale.com/install.sh | sh
  2. If this machine is not logged in yet: sudo tailscale up
     (it prints a login URL; open it in a browser and approve the machine)

NOTES
  - The smb (tailscale/both access), orca and monitoring setups refuse to run until Tailscale is up.
  - Safe to run again: steps that are already done are skipped.
EOT
}

UP=1; SSH=0; HOSTNAME_OPT=""; STATUS=0; DRY=0; YES=0
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --no-up) UP=0 ;;
    --ssh) SSH=1 ;;
    --hostname) shift; HOSTNAME_OPT="${1:?--hostname needs a value}" ;;
    --status) STATUS=1 ;;
    --dry-run) DRY=1 ;;
    -y|--yes) YES=1 ;;
    *) echo "Unknown option: $1"; echo; usage; exit 1 ;;
  esac
  shift
done

say()  { printf '\033[1;32m==> %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m!!  %s\033[0m\n' "$*"; }
die()  { printf '\033[1;31mERR %s\033[0m\n' "$*" >&2; exit 1; }

SUDO=""; [ "$(id -u)" -eq 0 ] || SUDO="sudo"
if [ -n "$SUDO" ] && [ "$DRY" = 0 ] && [ "$STATUS" = 0 ]; then
  command -v sudo >/dev/null || die "sudo is not installed. Run as root."
fi
ts_ip() { command -v tailscale >/dev/null 2>&1 && $SUDO tailscale ip -4 2>/dev/null | head -n1 || true; }

if [ "$STATUS" = 1 ]; then
  if command -v tailscale >/dev/null 2>&1; then
    echo "installed : $(tailscale version 2>/dev/null | head -n1)"
    ip="$(ts_ip)"; echo "up        : $([ -n "$ip" ] && echo "yes ($ip)" || echo "no (run: sudo tailscale up)")"
  else echo "installed : no"; fi
  exit 0
fi

if command -v tailscale >/dev/null 2>&1; then
  say "Tailscale already installed ($(tailscale version 2>/dev/null | head -n1))"
else
  say "Installing Tailscale (official installer)"
  if [ "$DRY" = 1 ]; then echo "    [dry-run] curl -fsSL https://tailscale.com/install.sh | sh"
  else
    command -v curl >/dev/null || die "curl is required (sudo apt install -y curl)"
    # the official script installs through apt; it can wait for the dpkg lock itself
    curl -fsSL https://tailscale.com/install.sh | $SUDO sh
    command -v tailscale >/dev/null 2>&1 || die "Tailscale install failed."
  fi
fi

[ "$UP" = 1 ] || { say "Done (install only)"; exit 0; }

if [ "$DRY" = 0 ] && [ -n "$(ts_ip)" ]; then
  say "Tailscale is already up: $(ts_ip)"; exit 0
fi

args=(up); [ "$SSH" = 1 ] && args+=(--ssh); [ -n "$HOSTNAME_OPT" ] && args+=(--hostname "$HOSTNAME_OPT")
say "Joining the tailnet: ${SUDO:+sudo }tailscale ${args[*]}"
if [ "$DRY" = 1 ]; then echo "    [dry-run] ${SUDO:+sudo }tailscale ${args[*]}"; exit 0; fi
if [ "$YES" = 0 ] && [ -t 0 ]; then
  echo "A login URL will be printed. Open it in a browser and approve this machine."
  read -rp "Continue? [Y/n] " a; case "${a:-y}" in y|Y|yes|ya|YA) ;; *) echo "Cancelled."; exit 1 ;; esac
fi
$SUDO tailscale "${args[@]}"
ip="$(ts_ip)"
[ -n "$ip" ] || die "Tailscale is installed but not up yet. Finish the login, then check: tailscale ip -4"
say "Done. Tailscale IP: $ip"
