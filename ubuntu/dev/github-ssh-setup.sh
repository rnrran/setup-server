#!/usr/bin/env bash
# github-ssh-setup.sh - create an ed25519 SSH key and link it to GitHub
set -euo pipefail

usage() {
cat <<'EOF'
github-ssh-setup.sh - buat key SSH untuk GitHub

PENGGUNAAN
  ./github-ssh-setup.sh [opsi]

OPSI
  -h, --help          Tampilkan bantuan ini
  -e, --email EMAIL   Email/label untuk key (default: user@hostname)
  -n, --name NAMA     Nama file key (default: id_ed25519_github)
  -f, --force         Timpa key lama dengan nama yang sama (hati-hati)

CONTOH
  ./github-ssh-setup.sh
  ./github-ssh-setup.sh -e saya@contoh.com -n id_ed25519_server

YANG DILAKUKAN
  1. Membuat key ed25519 di ~/.ssh/<nama> (disarankan pakai passphrase)
  2. Menambahkannya ke ssh-agent dan ~/.ssh/config
  3. Menampilkan public key untuk ditempel di GitHub
  4. Menguji koneksi: ssh -T git@github.com
EOF
}

EMAIL="$(whoami)@$(hostname)"; NAME="id_ed25519_github"; FORCE=0
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)  usage; exit 0 ;;
    -e|--email) shift; EMAIL="${1:?email kosong}" ;;
    -n|--name)  shift; NAME="${1:?nama kosong}" ;;
    -f|--force) FORCE=1 ;;
    *) echo "Opsi tidak dikenal: $1"; echo; usage; exit 1 ;;
  esac
  shift
done

command -v ssh-keygen >/dev/null || { echo "ssh-keygen tidak ada. Pasang: sudo apt install -y openssh-client"; exit 1; }

KEY="$HOME/.ssh/$NAME"
mkdir -p "$HOME/.ssh" && chmod 700 "$HOME/.ssh"

# 1. Create the key
if [ -f "$KEY" ] && [ "$FORCE" = 0 ]; then
  echo "Key sudah ada: $KEY (dipakai ulang). Gunakan --force untuk menimpa."
else
  [ "$FORCE" = 1 ] && rm -f "$KEY" "$KEY.pub"
  echo "Membuat key ed25519. Anda akan diminta passphrase (disarankan diisi)."
  ssh-keygen -t ed25519 -C "$EMAIL" -f "$KEY"
fi
chmod 600 "$KEY"

# 2. ssh-agent and config
eval "$(ssh-agent -s)" >/dev/null
ssh-add "$KEY"

CONF="$HOME/.ssh/config"
if ! grep -q "IdentityFile $KEY" "$CONF" 2>/dev/null; then
  {
    echo ""
    echo "Host github.com"
    echo "  HostName github.com"
    echo "  User git"
    echo "  IdentityFile $KEY"
    echo "  IdentitiesOnly yes"
    echo "  AddKeysToAgent yes"
  } >> "$CONF"
  chmod 600 "$CONF"
  echo "Ditambahkan ke $CONF"
fi

# 3. GitHub instructions
echo
echo "=================== PUBLIC KEY (salin seluruh baris ini) ==================="
cat "$KEY.pub"
echo "============================================================================"
if command -v pbcopy >/dev/null; then pbcopy < "$KEY.pub" && echo "(sudah disalin ke clipboard)"
elif command -v xclip >/dev/null; then xclip -selection clipboard < "$KEY.pub" && echo "(sudah disalin ke clipboard)"
fi

cat <<EOF

LANGKAH DI GITHUB (buka di browser laptop/Mac Anda):
  1. Login ke https://github.com
  2. Klik foto profil (kanan atas) -> Settings
  3. Menu kiri: "SSH and GPG keys"
  4. Klik tombol hijau "New SSH key"
     (langsung: https://github.com/settings/ssh/new)
  5. Title : nama bebas, misal "server-linux"
     Key type: Authentication Key
     Key   : tempel public key di atas (satu baris utuh)
  6. Klik "Add SSH key" (GitHub bisa meminta password/2FA)

EOF
read -rp "Tekan ENTER setelah key ditambahkan di GitHub..." _

# 4. Test
echo "Menguji koneksi ke GitHub..."
set +e
out=$(ssh -o StrictHostKeyChecking=accept-new -T git@github.com 2>&1)
set -e
echo "$out"
if echo "$out" | grep -q "successfully authenticated"; then
  echo "BERHASIL. Sekarang pakai URL SSH: git clone git@github.com:USER/REPO.git"
else
  echo "Belum berhasil. Cek: key sudah ditambahkan? Salin utuh? Coba: ssh -vT git@github.com"
  exit 1
fi
