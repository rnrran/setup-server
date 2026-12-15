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
    --user) shift; TARGET_USER="${1:?--user needs a value}" ;;
    --create-user) CREATE_USER=1 ;;
    --db) shift; DB="${1:?--db needs a value}" ;;
    --redis) REDIS=1 ;;
    --php) shift; PHPVER="${1:?--php needs a value, e.g. 8.3}" ;;
    --node) shift; NODEV="${1:?--node needs a value}" ;;
    --skip-docker) SKIP_DOCKER=1 ;;
    --skip-nginx) SKIP_NGINX=1 ;;
    *) echo "Unknown option: $1"; echo; usage; exit 1 ;;
  esac
  shift
done

case "$DB" in none|mariadb|mysql|postgres) ;; *) echo "--db must be none|mariadb|mysql|postgres"; exit 1 ;; esac
if [ -n "$PHPVER" ] && ! [[ "$PHPVER" =~ ^[0-9]+\.[0-9]+$ ]]; then echo "--php must look like 8.3"; exit 1; fi
if [ -n "$TARGET_USER" ] && ! [[ "$TARGET_USER" =~ ^[a-z_][a-z0-9_-]{0,31}$ ]]; then echo "Invalid user name: $TARGET_USER"; exit 1; fi

# ---- Root or sudo
if [ "$(id -u)" -eq 0 ]; then
  SUDO=""
else
  command -v sudo >/dev/null || { echo "sudo is not installed. Run as root, or install it: apt install -y sudo"; exit 1; }
  SUDO="sudo"
  sudo -v
fi

. /etc/os-release
case "$ID" in ubuntu|debian) ;; *) echo "Only Ubuntu/Debian are supported ($ID is not)"; exit 1 ;; esac
if [ "$DB" = "mysql" ] && [ "$ID" = "debian" ]; then
  echo "MySQL is not in the Debian repos. Use --db mariadb or Docker (mysql:8.4)."; exit 1
fi
export DEBIAN_FRONTEND=noninteractive

log() { printf '\n\033[1;32m==> %s\033[0m\n' "$*"; }

# apt install with retry: on a 404 (stale index), run apt update and try again
apt_install() {
  local i
  for i in 1 2 3; do
    if $SUDO apt-get -o DPkg::Lock::Timeout=600 install -y --fix-missing "$@"; then return 0; fi
    echo "apt failed (attempt $i/3). Refreshing the package index and retrying..."
    $SUDO apt-get -o DPkg::Lock::Timeout=600 update -y || true
    sleep 3
  done
  return 1
}

# ---- Determine the target user (for nvm and the docker group)
[ -n "$TARGET_USER" ] || TARGET_USER="${SUDO_USER:-$(id -un)}"
if ! id "$TARGET_USER" >/dev/null 2>&1; then
  if [ "$CREATE_USER" = 1 ]; then
    $SUDO adduser --disabled-password --gecos "" "$TARGET_USER"
    echo "User '$TARGET_USER' was created without a password. Set up an SSH key and/or a password (passwd) before logging out."
  else
    echo "User '$TARGET_USER' does not exist. Create it first (adduser $TARGET_USER) or add --create-user."; exit 1
  fi
fi
TARGET_HOME=$(getent passwd "$TARGET_USER" | cut -d: -f6)
if [ "$TARGET_USER" = "root" ]; then
  echo "WARNING: nvm and the docker group are applied to root. A regular user is recommended (--user NAME)."
fi
echo "Target user: $TARGET_USER ($TARGET_HOME)"

run_as_target() {  # run a command as the target user (login shell)
  if [ "$(id -un)" = "$TARGET_USER" ]; then bash -lc "$1"; else su - "$TARGET_USER" -c "$1"; fi
}

# ---------------------------------------------------------------- 1. Base
log "1/7 Base packages"
$SUDO apt-get -o DPkg::Lock::Timeout=600 update -y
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
     && $SUDO apt-get -o DPkg::Lock::Timeout=600 update -y \
     && apt_install docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin; then
    echo "Docker installed from the official repo."
  else
    echo "The official Docker repo does not support $CODENAME yet, using the distro package (docker.io)."
    $SUDO rm -f /etc/apt/sources.list.d/docker.list
    $SUDO apt-get -o DPkg::Lock::Timeout=600 update -y
    apt_install docker.io docker-compose-v2
  fi
  $SUDO systemctl enable --now docker
  $SUDO usermod -aG docker "$TARGET_USER"
else
  log "2/7 Docker skipped"
fi

# ---------------------------------------------------------------- 3. Nginx
if [ "$SKIP_NGINX" = 0 ]; then
  log "3/7 Nginx"
  apt_install nginx
  $SUDO systemctl enable --now nginx
else
  log "3/7 Nginx skipped"
fi

# ------------------------------------------------------------------ 4. PHP
log "4/7 PHP and Laravel extensions"
if [ -n "$PHPVER" ]; then
  if [ "$ID" != "ubuntu" ]; then
    echo "--php is only automatic on Ubuntu (PPA). On Debian, use the packages.sury.org repo manually,"
    echo "then re-run the script without --php."; exit 1
  fi
  $SUDO add-apt-repository -y ppa:ondrej/php
  $SUDO apt-get -o DPkg::Lock::Timeout=600 update -y
  if ! apt-cache policy "php${PHPVER}-cli" | grep -q 'Candidate: [0-9]'; then
    echo "php${PHPVER}-cli is not available in the PPA for this release."
    echo "Use the default PHP (without --php) or Docker/Laravel Sail."; exit 1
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
echo "PHP $PHPV | FPM socket: /run/php/php${PHPV}-fpm.sock"

# ------------------------------------------------------ 5. Database / Redis
log "5/7 Database and Redis"
case "$DB" in
  mariadb)  apt_install mariadb-server; $SUDO systemctl enable --now mariadb ;;
  mysql)    apt_install mysql-server;   $SUDO systemctl enable --now mysql ;;
  postgres) apt_install postgresql;     $SUDO systemctl enable --now postgresql ;;
  none)     echo "No local database (SQLite or Docker can be used)." ;;
esac
if [ "$REDIS" = 1 ]; then
  apt_install redis-server
  $SUDO systemctl enable --now redis-server
fi

# ------------------------------------------------------------- 6. Composer
log "6/7 Composer (hash verification)"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
chmod 755 "$TMP"
EXPECTED=$(curl -fsSL https://composer.github.io/installer.sig)
curl -fsSL https://getcomposer.org/installer -o "$TMP/composer-setup.php"
ACTUAL=$(php -r "echo hash_file('sha384','$TMP/composer-setup.php');")
[ "$EXPECTED" = "$ACTUAL" ] || { echo "Composer installer hash does NOT match. Aborted."; exit 1; }
COMPOSER_ALLOW_SUPERUSER=1 php "$TMP/composer-setup.php" --quiet --install-dir="$TMP" --filename=composer
$SUDO install -m 0755 "$TMP/composer" /usr/local/bin/composer

# -------------------------------------------------------------- 7. nvm/Node
log "7/7 nvm and Node (for user: $TARGET_USER)"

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
    echo "Available LTS versions (latest 6):"
    nvm ls-remote --lts | tail -n 6
    echo
    echo "Choose a Node version:"
    echo "  1) Latest LTS (recommended)"
    echo "  2) Latest version (Current)"
    echo "  3) Type your own version (e.g. 22 or 20.18.0)"
    echo "  4) Skip"
    read -rp "Choice [1]: " choice
    case "${choice:-1}" in
      1) NODEV="lts" ;;
      2) NODEV="latest" ;;
      3) read -rp "Version: " NODEV ;;
      *) NODEV="none" ;;
    esac
  else
    NODEV="lts"
  fi
fi

case "$NODEV" in
  none|"") echo "Node skipped. Install later: nvm install --lts" ;;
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
log "Summary"
php -v | head -n1
composer --version 2>/dev/null | head -n1 || true
if [ "$SKIP_NGINX" = 0 ]; then nginx -v 2>&1; fi
if [ "$SKIP_DOCKER" = 0 ]; then $SUDO docker --version; $SUDO docker compose version; fi
echo
echo "Done. User '$TARGET_USER' must LOG OUT and LOG IN again for the 'docker' group and nvm to take effect."
echo "PHP-FPM socket for Nginx: /run/php/php${PHPV}-fpm.sock"
