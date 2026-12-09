#!/usr/bin/env bash
# install-conda.sh
# Install Miniconda (official Anaconda) ONCE under /opt (system-wide) for all users.
# Source: https://www.anaconda.com/docs/getting-started/miniconda/install/linux-install
# The base env is locked (only root/group 'conda' may modify it). Each user creates
# their own environments in ~/.conda/envs. A regular user's 'python' automatically uses conda base.
set -euo pipefail

usage() {
cat <<'EOF'
install-conda-system.sh - pasang Miniconda system-wide untuk semua user

PENGGUNAAN
  sudo ./install-conda-system.sh [opsi]       (harus root)

OPSI
  -h, --help          Tampilkan bantuan ini
  --prefix DIR        Lokasi pemasangan (default: /opt/miniconda3)
  --sha256 HASH       Hash SHA-256 installer yang diharapkan (opsional; lihat bawah)
  --forge             Pakai Miniforge (conda-forge) alih-alih Miniconda Anaconda
  --admin USER        Tambahkan USER ke grup 'conda' (boleh mengubah base). Boleh diulang.
  --no-default        Jangan jadikan 'python' conda sebagai default untuk user biasa
  -u, --uninstall     Hapus integrasi shell (tidak menghapus folder conda)

VERIFIKASI HASH
  Skrip mencoba mengambil hash resmi dari https://repo.anaconda.com/miniconda/
  dan membandingkannya. Bila gagal, hash file ditampilkan dan Anda diminta
  mencocokkannya manual (atau berikan --sha256 HASH).

CONTOH
  sudo ./install-conda-system.sh
  sudo ./install-conda-system.sh --admin budi
  sudo ./install-conda-system.sh --prefix /opt/conda --no-default

HASIL
  - conda tersedia untuk semua user (/etc/profile.d/conda.sh)
  - user biasa: shell interaktif otomatis 'conda activate base' (python = conda)
  - root dan 'sudo': tetap memakai Python sistem (aman untuk apt/add-apt-repository)
  - environment user disimpan di ~/.conda/envs, bukan di /opt

CATATAN LISENSI
  Mode batch (-b) berarti menyetujui EULA Anaconda. Baca ketentuannya di
  https://www.anaconda.com/legal (ada ketentuan untuk pemakaian komersial
  oleh organisasi besar). --forge memakai channel conda-forge tanpa itu.

OPT-OUT PER USER
  touch ~/.conda_no_default     # jangan aktifkan base otomatis untuk saya
EOF
}

PREFIX=/opt/miniconda3; FLAVOR=miniconda; SHA=""; ADMINS=(); DEFAULT=1; UNINSTALL=0
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --prefix) shift; PREFIX="${1:?--prefix butuh nilai}" ;;
    --sha256) shift; SHA="${1:?--sha256 butuh nilai}" ;;
    --forge) FLAVOR=forge ;;
    --admin) shift; ADMINS+=("${1:?--admin butuh nama user}") ;;
    --no-default) DEFAULT=0 ;;
    -u|--uninstall) UNINSTALL=1 ;;
    *) echo "Opsi tidak dikenal: $1"; echo; usage; exit 1 ;;
  esac
  shift
done

[ "$(id -u)" -eq 0 ] || { echo "Jalankan sebagai root: sudo $0 ..."; exit 1; }
[[ "$PREFIX" = /* ]] || { echo "--prefix harus path absolut"; exit 1; }
log() { printf '\n\033[1;32m==> %s\033[0m\n' "$*"; }

BASHRC_BEGIN="# >>> conda-system >>>"
BASHRC_END="# <<< conda-system <<<"

if [ "$UNINSTALL" = 1 ]; then
  rm -f /etc/profile.d/conda.sh /etc/profile.d/conda-default.sh
  if [ -f /etc/bash.bashrc ]; then sed -i "/$BASHRC_BEGIN/,/$BASHRC_END/d" /etc/bash.bashrc; fi
  echo "Integrasi shell dihapus. Folder $PREFIX tidak dihapus."; exit 0
fi

ARCH=$(uname -m)
case "$ARCH" in x86_64|aarch64) ;; *) echo "Arsitektur $ARCH tidak didukung skrip ini"; exit 1 ;; esac
command -v curl >/dev/null || { apt-get update -y && apt-get install -y curl; }

if [ -x "$PREFIX/bin/conda" ]; then
  echo "conda sudah terpasang di $PREFIX."
  echo "Jangan pasang ulang di atasnya. Untuk memperbarui: $PREFIX/bin/conda update -n base conda"
  echo "Melewati unduhan/pemasangan; hanya menyegarkan konfigurasi dan integrasi shell."
  SKIP_INSTALL=1
else
  SKIP_INSTALL=0
fi

# ---------------------------------------------------------- 1+2. Download, verify, install
if [ "$SKIP_INSTALL" = 0 ]; then
  TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT; cd "$TMP"

  log "1/5 Unduh installer ($FLAVOR, $ARCH)"
  if [ "$FLAVOR" = forge ]; then
    FILE="Miniforge3-Linux-${ARCH}.sh"
    URL="https://github.com/conda-forge/miniforge/releases/latest/download/$FILE"
  else
    FILE="Miniconda3-latest-Linux-${ARCH}.sh"
    URL="https://repo.anaconda.com/miniconda/$FILE"
  fi
  curl -fsSL -o "$FILE" "$URL" || { echo "Gagal mengunduh: $URL"; exit 1; }

  ACTUAL=$(sha256sum "$FILE" | cut -d' ' -f1)
  EXPECTED="$SHA"
  if [ -z "$EXPECTED" ] && [ "$FLAVOR" = miniconda ]; then
    # Try to fetch the official hash from the Anaconda listing page (best-effort)
    EXPECTED=$(curl -fsSL https://repo.anaconda.com/miniconda/ 2>/dev/null | tr '\n' ' ' \
      | grep -oE "href=\"$FILE\".{0,400}" | grep -oE '[a-f0-9]{64}' | head -n1 || true)
  fi

  if [ -n "$EXPECTED" ]; then
    if [ "$EXPECTED" = "$ACTUAL" ]; then
      echo "Hash cocok: $ACTUAL"
    else
      printf 'Hash TIDAK cocok. Dibatalkan.\n  diharapkan: %s\n  didapat   : %s\n' "$EXPECTED" "$ACTUAL"; exit 1
    fi
  elif [ -t 0 ]; then
    echo "Hash resmi tidak bisa diambil otomatis."
    echo "SHA-256 file terunduh: $ACTUAL"
    echo "Cocokkan dengan daftar di https://repo.anaconda.com/miniconda/ (atau halaman rilis Miniforge) untuk $FILE"
    read -rp "Cocok? [y/N] " ok
    [ "${ok:-n}" = y ] || { echo "Dibatalkan."; exit 1; }
  else
    echo "Hash resmi tidak bisa diambil dan mode non-interaktif. Berikan --sha256 HASH."; exit 1
  fi

  log "2/5 Pasang ke $PREFIX"
  bash "$FILE" -b -p "$PREFIX"
else
  log "1-2/5 Dilewati (sudah terpasang)"
fi

# -------------------------------------------------------- 3. System configuration
log "3/5 Konfigurasi sistem (.condarc)"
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
log "4/5 Izin: base hanya bisa diubah root/grup 'conda'"
groupadd -f conda
chown -R root:conda "$PREFIX"
chmod -R u+rwX,g+rwX,o+rX,o-w "$PREFIX"
find "$PREFIX" -type d -exec chmod g+s {} +
for u in "${ADMINS[@]:-}"; do
  [ -n "$u" ] || continue
  if id "$u" >/dev/null 2>&1; then usermod -aG conda "$u"; echo "  + $u ke grup conda"
  else echo "  ! user '$u' tidak ada, dilewati"; fi
done

# ------------------------------------------------------------- 5. Shell integration
log "5/5 Integrasi shell untuk semua user"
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

log "Selesai"
"$PREFIX/bin/conda" --version
"$PREFIX/bin/python" --version
cat <<EOF

Lokasi        : $PREFIX
Admin conda   : grup 'conda' (tambah: usermod -aG conda USER)
Untuk user    : logout/login, lalu:
                  which python          # -> $PREFIX/bin/python
                  conda create -n autoflow python=3.12
                  conda activate autoflow
Catatan       : root dan 'sudo' tetap memakai /usr/bin/python3 (sengaja).
EOF
