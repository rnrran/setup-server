#!/usr/bin/env bash
# fastest-mirror.sh - find and install the fastest Ubuntu mirror
set -euo pipefail

usage() {
cat <<'EOF'
fastest-mirror.sh - ukur mirror Ubuntu Indonesia, pilih yang tercepat

PENGGUNAAN
  ./fastest-mirror.sh [opsi]

OPSI
  -h, --help        Tampilkan bantuan ini
  -a, --apply       Pasang mirror tercepat ke apt lalu jalankan apt update
  -l, --list        Tampilkan daftar mirror kandidat, lalu keluar
  -t, --timeout N   Batas waktu per mirror dalam detik (default: 15)
  -m, --mirror URL  Tambah mirror sendiri (boleh diulang)
  -r, --restore     Kembalikan konfigurasi dari cadangan terbaru

CONTOH
  ./fastest-mirror.sh                    # hanya mengukur
  ./fastest-mirror.sh --apply            # ukur lalu pasang
  ./fastest-mirror.sh -t 8 -m https://mirror.contoh.id/ubuntu
  ./fastest-mirror.sh --restore

CATATAN
  - Tanpa --apply, skrip tidak mengubah apa pun.
  - Cadangan disimpan sebagai <file>.bak.<tanggal>
  - Hanya archive.ubuntu.com yang diganti; security.ubuntu.com tidak disentuh.
  - Butuh: curl, bc, lsb-release (sudo apt install -y curl bc lsb-release)
EOF
}

TIMEOUT=15; APPLY=0; LIST=0; RESTORE=0
MIRRORS=(
  https://mirror.repository.id/ubuntu
  https://mirrors.idcloudhost.com/ubuntu
  https://buaya.klas.or.id/ubuntu
  https://mr.heru.id/ubuntu
  https://mirror.biznetgio.com/ubuntu
  https://mirror.cepatcloud.id/ubuntu
  http://archive.ubuntu.com/ubuntu
)

while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)    usage; exit 0 ;;
    -a|--apply)   APPLY=1 ;;
    -l|--list)    LIST=1 ;;
    -r|--restore) RESTORE=1 ;;
    -t|--timeout) shift; TIMEOUT="${1:?nilai timeout kosong}" ;;
    -m|--mirror)  shift; MIRRORS+=("${1:?URL kosong}") ;;
    *) echo "Opsi tidak dikenal: $1"; echo; usage; exit 1 ;;
  esac
  shift
done

for cmd in curl bc lsb_release; do
  command -v "$cmd" >/dev/null || { echo "Butuh '$cmd'. Pasang: sudo apt install -y curl bc lsb-release"; exit 1; }
done

FILE=/etc/apt/sources.list.d/ubuntu.sources
[ -f "$FILE" ] || FILE=/etc/apt/sources.list

if [ "$LIST" = 1 ]; then printf '%s\n' "${MIRRORS[@]}"; exit 0; fi

if [ "$RESTORE" = 1 ]; then
  bak=$(ls -1t "${FILE}".bak.* 2>/dev/null | head -n1 || true)
  [ -n "$bak" ] || { echo "Tidak ada cadangan untuk $FILE"; exit 1; }
  sudo cp "$bak" "$FILE" && sudo apt update
  echo "Dikembalikan dari $bak"; exit 0
fi

CODENAME=$(lsb_release -cs)
TEST_FILE="dists/${CODENAME}/main/binary-amd64/Packages.xz"
echo "Rilis: $CODENAME | batas waktu: ${TIMEOUT}s"

best=""; best_t=999
for m in "${MIRRORS[@]}"; do
  out=$(curl -fsSL -o /dev/null -m "$TIMEOUT" -w '%{time_total}' "$m/$TEST_FILE" 2>/dev/null) \
    || { echo "SKIP  $m (tidak ada $CODENAME / gagal)"; continue; }
  printf 'OK    %-45s %ss\n' "$m" "$out"
  if (( $(echo "$out < $best_t" | bc -l) )); then best_t=$out; best=$m; fi
done

[ -n "$best" ] || { echo "Tidak ada mirror yang cocok"; exit 1; }
echo "==> Tercepat: $best (${best_t}s)"

[ "$APPLY" = 1 ] || { echo "Jalankan lagi dengan --apply untuk memasang."; exit 0; }

sudo cp "$FILE" "${FILE}.bak.$(date +%F)"
sudo sed -i -E "s#https?://([a-z]{2}\.)?archive\.ubuntu\.com/ubuntu/?#${best}/#g" "$FILE"
sudo apt update
echo "Selesai. Untuk membatalkan: ./fastest-mirror.sh --restore"
