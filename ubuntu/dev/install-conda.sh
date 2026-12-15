#!/usr/bin/env bash
# install-conda.sh
# Install Miniconda (official Anaconda) ONCE under /opt (system-wide) for all users.
# Source: https://www.anaconda.com/docs/getting-started/miniconda/install/linux-install
# The base env is locked (only root/group 'conda' may modify it). Each user creates
# their own environments in ~/.conda/envs. A regular user's 'python' automatically uses conda base.
set -euo pipefail

usage() {
cat <<'EOF'
install-conda.sh - install Miniconda system-wide for all users

USAGE
  sudo ./install-conda.sh [options]       (must be root)

OPTIONS
  -h, --help          Show this help
  --prefix DIR        Install location (default: /opt/miniconda3)
  --sha256 HASH       Expected SHA-256 of the installer (optional; see below)
  --forge             Use Miniforge (conda-forge) instead of Anaconda's Miniconda
  --admin USER        Add USER to the 'conda' group (may modify base). Can be repeated.
  --no-default        Do not make conda's 'python' the default for regular users
  -u, --uninstall     Remove the shell integration (does not delete the conda folder)

HASH VERIFICATION
  The script tries to fetch the official hash from https://repo.anaconda.com/miniconda/
  and compare it. If that fails, the file hash is printed and you are asked to
  compare it manually (or pass --sha256 HASH).

EXAMPLES
  sudo ./install-conda.sh
  sudo ./install-conda.sh --admin alice
  sudo ./install-conda.sh --prefix /opt/conda --no-default

RESULT
  - conda is available to all users (/etc/profile.d/conda.sh)
  - regular users: interactive shells automatically run 'conda activate base' (python = conda)
  - root and 'sudo': keep using the system Python (safe for apt/add-apt-repository)
  - user environments are stored in ~/.conda/envs, not in /opt

LICENSE NOTE
  Batch mode (-b) means accepting the Anaconda EULA. Read the terms at
  https://www.anaconda.com/legal (there are terms for commercial use
  by large organizations). --forge uses the conda-forge channel without them.

PER-USER OPT-OUT
  touch ~/.conda_no_default     # do not auto-activate base for me
EOF
}

PREFIX=/opt/miniconda3; FLAVOR=miniconda; SHA=""; ADMINS=(); DEFAULT=1; UNINSTALL=0
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --prefix) shift; PREFIX="${1:?--prefix needs a value}" ;;
    --sha256) shift; SHA="${1:?--sha256 needs a value}" ;;
    --forge) FLAVOR=forge ;;
    --admin) shift; ADMINS+=("${1:?--admin needs a user name}") ;;
    --no-default) DEFAULT=0 ;;
    -u|--uninstall) UNINSTALL=1 ;;
    *) echo "Unknown option: $1"; echo; usage; exit 1 ;;
  esac
  shift
done

[ "$(id -u)" -eq 0 ] || { echo "Run as root: sudo $0 ..."; exit 1; }
[[ "$PREFIX" = /* ]] || { echo "--prefix must be an absolute path"; exit 1; }
log() { printf '\n\033[1;32m==> %s\033[0m\n' "$*"; }

BASHRC_BEGIN="# >>> conda-system >>>"
BASHRC_END="# <<< conda-system <<<"

if [ "$UNINSTALL" = 1 ]; then
  rm -f /etc/profile.d/conda.sh /etc/profile.d/conda-default.sh
  if [ -f /etc/bash.bashrc ]; then sed -i "/$BASHRC_BEGIN/,/$BASHRC_END/d" /etc/bash.bashrc; fi
  echo "Shell integration removed. The folder $PREFIX was not deleted."; exit 0
fi

ARCH=$(uname -m)
case "$ARCH" in x86_64|aarch64) ;; *) echo "Architecture $ARCH is not supported by this script"; exit 1 ;; esac
command -v curl >/dev/null || { apt-get -o DPkg::Lock::Timeout=600 update -y && apt-get -o DPkg::Lock::Timeout=600 install -y curl; }

if [ -x "$PREFIX/bin/conda" ]; then
  echo "conda is already installed at $PREFIX."
  echo "Do not install over it again. To update: $PREFIX/bin/conda update -n base conda"
  echo "Skipping download/install; only refreshing the configuration and shell integration."
  SKIP_INSTALL=1
else
  SKIP_INSTALL=0
fi

# ---------------------------------------------------------- 1+2. Download, verify, install
if [ "$SKIP_INSTALL" = 0 ]; then
  TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT; cd "$TMP"

  log "1/5 Download installer ($FLAVOR, $ARCH)"
  if [ "$FLAVOR" = forge ]; then
    FILE="Miniforge3-Linux-${ARCH}.sh"
    URL="https://github.com/conda-forge/miniforge/releases/latest/download/$FILE"
  else
    FILE="Miniconda3-latest-Linux-${ARCH}.sh"
    URL="https://repo.anaconda.com/miniconda/$FILE"
  fi
  curl -fsSL -o "$FILE" "$URL" || { echo "Download failed: $URL"; exit 1; }

  ACTUAL=$(sha256sum "$FILE" | cut -d' ' -f1)
  EXPECTED="$SHA"
  if [ -z "$EXPECTED" ] && [ "$FLAVOR" = miniconda ]; then
    # Try to fetch the official hash from the Anaconda listing page (best-effort)
    EXPECTED=$(curl -fsSL https://repo.anaconda.com/miniconda/ 2>/dev/null | tr '\n' ' ' \
      | grep -oE "href=\"$FILE\".{0,400}" | grep -oE '[a-f0-9]{64}' | head -n1 || true)
  fi

  if [ -n "$EXPECTED" ]; then
    if [ "$EXPECTED" = "$ACTUAL" ]; then
      echo "Hash matches: $ACTUAL"
    else
      printf 'Hash does NOT match. Aborted.\n  expected: %s\n  got     : %s\n' "$EXPECTED" "$ACTUAL"; exit 1
    fi
  elif [ -t 0 ]; then
    echo "Could not fetch the official hash automatically."
    echo "SHA-256 of the downloaded file: $ACTUAL"
    echo "Compare it with the list at https://repo.anaconda.com/miniconda/ (or the Miniforge release page) for $FILE"
    read -rp "Match? [y/N] " ok
    [ "${ok:-n}" = y ] || { echo "Cancelled."; exit 1; }
  else
    echo "Could not fetch the official hash and running non-interactively. Provide --sha256 HASH."; exit 1
  fi

  log "2/5 Install to $PREFIX"
  bash "$FILE" -b -p "$PREFIX"
else
  log "1-2/5 Skipped (already installed)"
fi

# -------------------------------------------------------- 3. System configuration
log "3/5 System configuration (.condarc)"
cat > "$PREFIX/.condarc" <<EOF
channels:
  - conda-forge
channel_priority: strict
auto_activate_base: false
changeps1: true
envs_dirs:
  - ~/.conda/envs
  - $PREFIX/envs
pkgs_dirs:
  - ~/.conda/pkgs
EOF

# ------------------------------------------------------------ 4. Permissions + group
log "4/5 Permissions: base can only be modified by root/group 'conda'"
groupadd -f conda
chown -R root:conda "$PREFIX"
chmod -R u+rwX,g+rwX,o+rX,o-w "$PREFIX"
find "$PREFIX" -type d -exec chmod g+s {} +
for u in "${ADMINS[@]:-}"; do
  [ -n "$u" ] || continue
  if id "$u" >/dev/null 2>&1; then usermod -aG conda "$u"; echo "  + $u added to group conda"
  else echo "  ! user '$u' does not exist, skipped"; fi
done

# ------------------------------------------------------------- 5. Shell integration
log "5/5 Shell integration for all users"
ln -sf "$PREFIX/etc/profile.d/conda.sh" /etc/profile.d/conda.sh

cat > /etc/profile.d/conda-default.sh <<'EOF'
# Activate conda base for regular users in interactive shells.
# Skipped for root, when already active, or when the user created ~/.conda_no_default
if [ -n "${PS1:-}" ] && [ "$(id -u)" -ne 0 ] \
   && [ -z "${CONDA_DEFAULT_ENV:-}" ] && [ ! -e "$HOME/.conda_no_default" ]; then
  if [ -f /etc/profile.d/conda.sh ]; then
    . /etc/profile.d/conda.sh
    conda activate base
  fi
fi
EOF

if [ "$DEFAULT" = 0 ]; then
  rm -f /etc/profile.d/conda-default.sh
  [ -f /etc/bash.bashrc ] && sed -i "/$BASHRC_BEGIN/,/$BASHRC_END/d" /etc/bash.bashrc
else
  # interactive non-login shells (tmux, new terminals) read /etc/bash.bashrc
  if [ -f /etc/bash.bashrc ] && ! grep -q "$BASHRC_BEGIN" /etc/bash.bashrc; then
    {
      echo "$BASHRC_BEGIN"
      echo '[ -r /etc/profile.d/conda-default.sh ] && . /etc/profile.d/conda-default.sh'
      echo "$BASHRC_END"
    } >> /etc/bash.bashrc
  fi
fi

log "Done"
"$PREFIX/bin/conda" --version
"$PREFIX/bin/python" --version
cat <<EOF

Location      : $PREFIX
conda admins  : group 'conda' (add: usermod -aG conda USER)
For users     : log out/in, then:
                  which python          # -> $PREFIX/bin/python
                  conda create -n autoflow python=3.12
                  conda activate autoflow
Note          : root and 'sudo' keep using /usr/bin/python3 (on purpose).
EOF
