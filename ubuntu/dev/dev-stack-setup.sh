#!/usr/bin/env bash
# dev-stack-setup.sh
# Set up an Ubuntu/Debian server for Laravel + Node.js projects:
# Docker, Nginx, PHP (+extensions), Composer, nvm/Node, optional database.
# Can be run as root OR as a regular user with sudo.
set -euo pipefail

usage() {
cat <<'EOF'
dev-stack-setup.sh - set up a server for Laravel and Node.js projects

USAGE
  ./dev-stack-setup.sh [options]          (as root, or as a regular user with sudo)

OPTIONS
  -h, --help          Show this help
  --user NAME         Target user for nvm/Node and the docker group.
                      Default: the user who called sudo (SUDO_USER), or the current user.
                      If run directly as root without --user, nvm is installed
                      for root (not recommended).
  --create-user       Create the target user (no password) if it does not exist
  --db TYPE           Local database: none | mariadb | mysql | postgres
                      (default: none; new Laravel projects can use SQLite)
  --redis             Install Redis (Laravel cache/queue)
  --php VERSION       Install a specific PHP version, e.g. 8.3 (Ubuntu, via the Ondrej Sury PPA)
                      Without this option the distro's default PHP is used.
  --node VERSION      Node version via nvm: a number (22), lts, latest, none
                      Without this option you are asked interactively.
  --skip-docker       Skip Docker
  --skip-nginx        Skip Nginx

EXAMPLES
  sudo ./dev-stack-setup.sh --user alice --db postgres --redis --node 22
  ./dev-stack-setup.sh --create-user --user dev --node lts        (as root)
  ./dev-stack-setup.sh --php 8.3 --db mariadb                     (regular user + sudo)

WHAT GETS INSTALLED
  Base     : git curl unzip build-essential supervisor jq
  Docker   : Engine + Compose + Buildx (official repo, falls back to docker.io)
  Nginx    : web server (running, no sites configured yet)
  PHP      : CLI + FPM + common Laravel extensions
  Composer : official installer with hash verification (global)
  Node     : nvm + the Node version you choose + corepack, installed for the target user

NOTES
  - Working as a regular user is safer than root. Use root only for the initial setup.
  - MySQL is not in the Debian repos; use --db mariadb or Docker.
  - Members of the 'docker' group are effectively root. Do not add accounts carelessly.
  - When done: log out and log in again as the target user.
EOF
}

DB=none; REDIS=0; PHPVER=""; NODEV="ask"; SKIP_DOCKER=0; SKIP_NGINX=0
TARGET_USER=""; CREATE_USER=0
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --user) shift; TARGET_USER="${1:?--user butuh nilai}" ;;
    --create-user) CREATE_USER=1 ;;
    --db) shift; DB="${1:?--db butuh nilai}" ;;
    --redis) REDIS=1 ;;
    --php) shift; PHPVER="${1:?--php butuh nilai, mis. 8.3}" ;;
    --node) shift; NODEV="${1:?--node butuh nilai}" ;;
    --skip-docker) SKIP_DOCKER=1 ;;
    --skip-nginx) SKIP_NGINX=1 ;;
    *) echo "Opsi tidak dikenal: $1"; echo; usage; exit 1 ;;
  esac
  shift
done

case "$DB" in none|mariadb|mysql|postgres) ;; *) echo "--db harus none|mariadb|mysql|postgres"; exit 1 ;; esac
if [ -n "$PHPVER" ] && ! [[ "$PHPVER" =~ ^[0-9]+\.[0-9]+$ ]]; then echo "--php harus berformat 8.3"; exit 1; fi
if [ -n "$TARGET_USER" ] && ! [[ "$TARGET_USER" =~ ^[a-z_][a-z0-9_-]{0,31}$ ]]; then echo "Nama user tidak valid: $TARGET_USER"; exit 1; fi

# ---- Root or sudo
if [ "$(id -u)" -eq 0 ]; then
  SUDO=""
else
  command -v sudo >/dev/null || { echo "sudo belum terpasang. Jalankan sebagai root, atau pasang: apt install -y sudo"; exit 1; }
  SUDO="sudo"
  sudo -v
fi

. /etc/os-release
case "$ID" in ubuntu|debian) ;; *) echo "Hanya Ubuntu/Debian ($ID tidak didukung)"; exit 1 ;; esac
if [ "$DB" = "mysql" ] && [ "$ID" = "debian" ]; then
  echo "MySQL tidak ada di repo Debian. Pakai --db mariadb atau Docker (mysql:8.4)."; exit 1
fi
export DEBIAN_FRONTEND=noninteractive

log() { printf '\n\033[1;32m==> %s\033[0m\n' "$*"; }

# apt install with retry: on a 404 (stale index), run apt update and try again
apt_install() {
  local i
  for i in 1 2 3; do
    if $SUDO apt-get install -y --fix-missing "$@"; then return 0; fi
    echo "apt gagal (percobaan $i/3). Menyegarkan indeks paket lalu mengulang..."
    $SUDO apt-get update -y || true
    sleep 3
  done
  return 1
}

# ---- Determine the target user (for nvm and the docker group)
[ -n "$TARGET_USER" ] || TARGET_USER="${SUDO_USER:-$(id -un)}"
if ! id "$TARGET_USER" >/dev/null 2>&1; then
  if [ "$CREATE_USER" = 1 ]; then
    $SUDO adduser --disabled-password --gecos "" "$TARGET_USER"
    echo "User '$TARGET_USER' dibuat tanpa password. Atur kunci SSH dan/atau password (passwd) sebelum logout."
  else
    echo "User '$TARGET_USER' tidak ada. Buat dulu (adduser $TARGET_USER) atau tambahkan --create-user."; exit 1
  fi
fi
TARGET_HOME=$(getent passwd "$TARGET_USER" | cut -d: -f6)
if [ "$TARGET_USER" = "root" ]; then
  echo "PERINGATAN: nvm dan grup docker diterapkan ke root. Disarankan memakai user biasa (--user NAMA)."
fi
echo "User target: $TARGET_USER ($TARGET_HOME)"

run_as_target() {  # run a command as the target user (login shell)
  if [ "$(id -un)" = "$TARGET_USER" ]; then bash -lc "$1"; else su - "$TARGET_USER" -c "$1"; fi
}

# ---------------------------------------------------------------- 1. Base
log "1/7 Paket dasar"
$SUDO apt-get update -y
apt_install ca-certificates curl gnupg git unzip zip build-essential \
  software-properties-common supervisor jq lsb-release

# --------------------------------------------------------------- 2. Docker
if [ "$SKIP_DOCKER" = 0 ]; then
  log "2/7 Docker"
  CODENAME="${UBUNTU_CODENAME:-$VERSION_CODENAME}"
  $SUDO install -m 0755 -d /etc/apt/keyrings
  if curl -fsSL "https://download.docker.com/linux/$ID/gpg" | $SUDO gpg --dearmor --yes -o /etc/apt/keyrings/docker.gpg \
     && echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/$ID $CODENAME stable" \
        | $SUDO tee /etc/apt/sources.list.d/docker.list >/dev/null \
     && $SUDO apt-get update -y \
     && apt_install docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin; then
    echo "Docker dari repo resmi terpasang."
  else
    echo "Repo resmi Docker belum mendukung $CODENAME, pakai paket distro (docker.io)."
    $SUDO rm -f /etc/apt/sources.list.d/docker.list
    $SUDO apt-get update -y
    apt_install docker.io docker-compose-v2
  fi
  $SUDO systemctl enable --now docker
  $SUDO usermod -aG docker "$TARGET_USER"
else
  log "2/7 Docker dilewati"
fi

# ---------------------------------------------------------------- 3. Nginx
if [ "$SKIP_NGINX" = 0 ]; then
  log "3/7 Nginx"
  apt_install nginx
  $SUDO systemctl enable --now nginx
else
  log "3/7 Nginx dilewati"
fi

# ------------------------------------------------------------------ 4. PHP
log "4/7 PHP dan ekstensi Laravel"
if [ -n "$PHPVER" ]; then
  if [ "$ID" != "ubuntu" ]; then
    echo "--php hanya otomatis di Ubuntu (PPA). Di Debian pakai repo packages.sury.org secara manual,"
    echo "lalu jalankan ulang skrip tanpa --php."; exit 1
  fi
  $SUDO add-apt-repository -y ppa:ondrej/php
  $SUDO apt-get update -y
  if ! apt-cache policy "php${PHPVER}-cli" | grep -q 'Candidate: [0-9]'; then
    echo "php${PHPVER}-cli tidak tersedia di PPA untuk rilis ini."
    echo "Gunakan PHP bawaan (tanpa --php) atau Docker/Laravel Sail."; exit 1
  fi
  PHPV="$PHPVER"
  apt_install "php${PHPV}-cli" "php${PHPV}-fpm" "php${PHPV}-common" \
    "php${PHPV}-mbstring" "php${PHPV}-xml" "php${PHPV}-curl" "php${PHPV}-zip" \
    "php${PHPV}-bcmath" "php${PHPV}-intl" "php${PHPV}-gd" "php${PHPV}-sqlite3" \
    "php${PHPV}-mysql" "php${PHPV}-pgsql" "php${PHPV}-redis"
  $SUDO update-alternatives --set php "/usr/bin/php${PHPV}" || true
else
  apt_install php-cli php-fpm php-common php-mbstring php-xml php-curl \
    php-zip php-bcmath php-intl php-gd php-sqlite3 php-mysql php-pgsql php-redis
  PHPV=$(php -r 'echo PHP_MAJOR_VERSION.".".PHP_MINOR_VERSION;')
fi
$SUDO systemctl enable --now "php${PHPV}-fpm"
echo "PHP $PHPV | socket FPM: /run/php/php${PHPV}-fpm.sock"

# ------------------------------------------------------ 5. Database / Redis
log "5/7 Database dan Redis"
case "$DB" in
  mariadb)  apt_install mariadb-server; $SUDO systemctl enable --now mariadb ;;
  mysql)    apt_install mysql-server;   $SUDO systemctl enable --now mysql ;;
  postgres) apt_install postgresql;     $SUDO systemctl enable --now postgresql ;;
  none)     echo "Tanpa database lokal (SQLite atau Docker bisa dipakai)." ;;
esac
if [ "$REDIS" = 1 ]; then
  apt_install redis-server
  $SUDO systemctl enable --now redis-server
fi

# ------------------------------------------------------------- 6. Composer
log "6/7 Composer (verifikasi hash)"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
chmod 755 "$TMP"
EXPECTED=$(curl -fsSL https://composer.github.io/installer.sig)
curl -fsSL https://getcomposer.org/installer -o "$TMP/composer-setup.php"
ACTUAL=$(php -r "echo hash_file('sha384','$TMP/composer-setup.php');")
[ "$EXPECTED" = "$ACTUAL" ] || { echo "Hash installer Composer TIDAK cocok. Dibatalkan."; exit 1; }
COMPOSER_ALLOW_SUPERUSER=1 php "$TMP/composer-setup.php" --quiet --install-dir="$TMP" --filename=composer
$SUDO install -m 0755 "$TMP/composer" /usr/local/bin/composer

# -------------------------------------------------------------- 7. nvm/Node
log "7/7 nvm dan Node (untuk user: $TARGET_USER)"

# The nvm step script runs as the target user (nvm is per-user)
NVM_STEP="$TMP/nvm-step.sh"
cat > "$NVM_STEP" <<'NVMEOF'
#!/usr/bin/env bash
set -eo pipefail
NODEV="$1"
if [ ! -d "$HOME/.nvm" ]; then
  curl -fsSL https://raw.githubusercontent.com/nvm-sh/nvm/master/install.sh | bash
fi
export NVM_DIR="$HOME/.nvm"
# shellcheck disable=SC1091
. "$NVM_DIR/nvm.sh"

if [ "$NODEV" = "ask" ]; then
  if [ -t 0 ]; then
    echo "Versi LTS yang tersedia (6 terakhir):"
    nvm ls-remote --lts | tail -n 6
    echo
    echo "Pilih versi Node:"
    echo "  1) LTS terbaru (disarankan)"
    echo "  2) Versi terbaru (Current)"
    echo "  3) Ketik versi sendiri (mis. 22 atau 20.18.0)"
    echo "  4) Lewati"
    read -rp "Pilihan [1]: " choice
    case "${choice:-1}" in
      1) NODEV="lts" ;;
      2) NODEV="latest" ;;
      3) read -rp "Versi: " NODEV ;;
      *) NODEV="none" ;;
    esac
  else
    NODEV="lts"
  fi
fi

case "$NODEV" in
  none|"") echo "Node dilewati. Pasang nanti: nvm install --lts" ;;
  lts)     nvm install --lts;  nvm alias default 'lts/*' ;;
  latest)  nvm install node;   nvm alias default node ;;
  *)       nvm install "$NODEV"; nvm alias default "$NODEV" ;;
esac
corepack enable 2>/dev/null || true
command -v node >/dev/null && echo "node $(node -v) | npm $(npm -v)" || true
NVMEOF
chmod 755 "$NVM_STEP"
run_as_target "bash '$NVM_STEP' '$NODEV'"

# ---------------------------------------------------------------- Summary
log "Ringkasan"
php -v | head -n1
composer --version 2>/dev/null | head -n1 || true
if [ "$SKIP_NGINX" = 0 ]; then nginx -v 2>&1; fi
if [ "$SKIP_DOCKER" = 0 ]; then $SUDO docker --version; $SUDO docker compose version; fi
echo
echo "Selesai. User '$TARGET_USER' perlu LOGOUT lalu LOGIN lagi supaya grup 'docker' dan nvm aktif."
echo "Socket PHP-FPM untuk Nginx: /run/php/php${PHPV}-fpm.sock"
