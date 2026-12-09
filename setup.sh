#!/usr/bin/env bash
# setup.sh - skrip utama: pilih dan jalankan setup server (Ubuntu) dari satu pintu
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# ---------------------------------------------------------------- daftar tugas
# Urutan di sini = urutan eksekusi bila beberapa dipilih.
# Kolom: id | skrip (relatif ke ubuntu/) | perlu root | argumen bawaan dari menu | label
TASKS=(
  "mirror|system/fastest-mirror.sh|0|--apply|Mirror apt Indonesia tercepat (ukur lalu pasang)"
  "static-ip|system/set-static-ip.sh|1||IP statis lewat netplan (menu interaktif)"
  "terminal|system/setup-terminal.sh|0||zsh + tmux + helper sesi agent (ag)"
  "smb|system/setup-smb.sh|0||Samba: bagikan folder/disk ke Mac (via Tailscale)"
  "github-ssh|dev/github-ssh-setup.sh|0||Key SSH ed25519 untuk GitHub"
  "dev-stack|dev/dev-stack-setup.sh|0||Docker, Nginx, PHP, Composer, Node (Laravel/Node.js)"
  "conda|dev/install-conda.sh|1||Miniconda system-wide"
  "agents|dev/install-agents.sh|0||Claude Code, Codex, Antigravity, OpenCode, Orca"
  "skills|dev/install-skills.sh|0||Skill global Claude Code (find-skills, conventional-commit, frontend-slides)"
)

t_field() { local IFS='|'; local -a f; read -ra f <<<"$1"; echo "${f[$2]}"; }
t_find() {  # t_find ID -> isi baris TASKS, return 1 bila tidak ada
  local t; for t in "${TASKS[@]}"; do [ "$(t_field "$t" 0)" = "$1" ] && { echo "$t"; return 0; }; done
  return 1
}

usage() {
cat <<'EOF'
setup.sh - skrip utama setup server

PENGGUNAAN
  ./setup.sh                       Menu daftar centang: pilih setup apa saja, lalu dijalankan berurutan
  ./setup.sh <id> [argumen]        Jalankan satu setup langsung; argumen diteruskan ke skripnya
  ./setup.sh --only ID,ID,...      Jalankan beberapa setup tanpa menu
  ./setup.sh --all                 Jalankan semua setup
  ./setup.sh list                  Daftar setup dan lokasi skripnya
  ./setup.sh info <id>             Tampilkan bantuan lengkap skrip tersebut
  ./setup.sh help                  Tampilkan bantuan ini

OPSI
  -h, --help        Tampilkan bantuan ini
  --only LIST       Pilih setup berdasarkan id, pisah koma
  --all             Semua setup
  --no-tui          Matikan menu daftar centang (tanpa argumen: tampilkan bantuan)
  --dry-run         Tampilkan perintah yang akan dijalankan, tanpa menjalankan
  -y, --yes         Jangan tanya konfirmasi; jangan berhenti bila satu setup gagal

ID SETUP
EOF
  local t; for t in "${TASKS[@]}"; do printf '  %-11s %s\n' "$(t_field "$t" 0)" "$(t_field "$t" 4)"; done
cat <<'EOF'

CONTOH
  ./setup.sh                                   # menu pilih-pilih
  ./setup.sh mirror --apply                    # satu setup, dengan argumen
  ./setup.sh smb --path /mnt/data --name Data --user rnrran
  ./setup.sh --only terminal,agents,skills -y  # beberapa setup sekaligus
  ./setup.sh info dev-stack                    # lihat semua opsi dev-stack

CATATAN
  - Setiap skrip punya menu/opsi sendiri; menu utama ini hanya memilih dan menjalankannya.
  - Skrip yang butuh root dijalankan lewat sudo otomatis. Skrip lain memakai sudo sendiri bila perlu.
  - Jalankan sebagai user biasa (bukan root) supaya key SSH, skill, dan konfigurasi shell
    masuk ke home user Anda. Ubah isi daftar di bagian TASKS pada setup.sh untuk menambah skrip.
  - Skrip dapat dijalankan sendiri-sendiri: lokasi ada di ./setup.sh list.
EOF
}

list_tasks() {
  local t
  printf '%-11s %-5s %-32s %s\n' ID ROOT SKRIP KETERANGAN
  for t in "${TASKS[@]}"; do
    printf '%-11s %-5s %-32s %s\n' "$(t_field "$t" 0)" "$([ "$(t_field "$t" 2)" = 1 ] && echo ya || echo -)" \
      "ubuntu/$(t_field "$t" 1)" "$(t_field "$t" 4)"
  done
}

# ---------------------------------------------------------------- opsi
ONLY=""; ALL=0; DRY=0; YES=0; NO_TUI=0; DIRECT=""; PASS=()

while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help|help) usage; exit 0 ;;
    list|-l|--list) list_tasks; exit 0 ;;
    info)
      [ -n "${2:-}" ] || { echo "Pakai: ./setup.sh info <id>"; exit 1; }
      t="$(t_find "$2")" || { echo "Id tidak dikenal: $2 (lihat: ./setup.sh list)"; exit 1; }
      exec bash "$ROOT/ubuntu/$(t_field "$t" 1)" --help ;;
    --only) [ -n "${2:-}" ] || { echo "--only butuh daftar id"; exit 1; }; ONLY="$2"; shift ;;
    --all) ALL=1 ;;
    --dry-run) DRY=1 ;;
    --no-tui) NO_TUI=1 ;;
    -y|--yes) YES=1 ;;
    -*) echo "Opsi tidak dikenal: $1 (lihat: ./setup.sh --help)"; exit 1 ;;
    *)
      t_find "$1" >/dev/null || { echo "Id tidak dikenal: $1 (lihat: ./setup.sh list)"; exit 1; }
      DIRECT="$1"; shift; PASS=("$@"); break ;;
  esac
  shift
done

# ---------------------------------------------------------------- menjalankan
run_cmd() {  # run_cmd ID [argumen...]  -> cetak/jalankan perintah untuk satu setup
  local id="$1"; shift
  local t; t="$(t_find "$id")"
  local script="$ROOT/ubuntu/$(t_field "$t" 1)" needroot; needroot="$(t_field "$t" 2)"
  local -a cmd=(bash "$script" "$@")
  if [ "$needroot" = 1 ] && [ "$(id -u)" -ne 0 ]; then cmd=(sudo "${cmd[@]}"); fi
  if [ "$DRY" = 1 ]; then printf '  [dry-run] %s\n' "${cmd[*]}"; return 0; fi
  [ -f "$script" ] || { echo "Skrip tidak ditemukan: $script"; return 1; }
  "${cmd[@]}"
}

# ---------------------------------------------------------------- daftar centang
C_LABEL=(); C_ON=()
checklist() {  # return 1 bila batal
  local title="$1" n=${#C_LABEL[@]} sel=0 i key rest
  printf '\n\033[1m%s\033[0m\n\033[2m(↑/↓ pindah, spasi pilih/lepas, a semua, Enter lanjut, q batal)\033[0m\n' "$title"
  printf '\033[?25l'
  trap 'printf "\033[?25h"' EXIT
  while true; do
    for i in "${!C_LABEL[@]}"; do
      local mark="[ ]"; [ "${C_ON[$i]}" = 1 ] && mark="[x]"
      if [ "$i" -eq "$sel" ]; then printf '\033[2K\033[7m ❯ %s %s \033[0m\n' "$mark" "${C_LABEL[$i]}"
      else printf '\033[2K    %s %s\n' "$mark" "${C_LABEL[$i]}"; fi
    done
    IFS= read -rsn1 key || key=q
    if [ "$key" = $'\e' ]; then rest=""; IFS= read -rsn2 -t 0.05 rest || true; key="$key$rest"; fi
    case "$key" in
      $'\e[A'|k) sel=$(( (sel - 1 + n) % n )) ;;
      $'\e[B'|j) sel=$(( (sel + 1) % n )) ;;
      ' ') if [ "${C_ON[$sel]}" = 1 ]; then C_ON[$sel]=0; else C_ON[$sel]=1; fi ;;
      a|A) local all=1; for i in "${!C_ON[@]}"; do [ "${C_ON[$i]}" = 1 ] || all=0; done
           for i in "${!C_ON[@]}"; do C_ON[$i]=$((1 - all)); done ;;
      '') break ;;
      q|Q|$'\e') printf '\033[?25h'; return 1 ;;
    esac
    printf '\033[%dA' "$n"
  done
  printf '\033[?25h'
}

# ---------------------------------------------------------------- mode langsung (satu id)
if [ -n "$DIRECT" ]; then
  run_cmd "$DIRECT" ${PASS[@]+"${PASS[@]}"}
  exit $?
fi

# ---------------------------------------------------------------- tentukan pilihan
SELECTED=()
if [ "$ALL" = 1 ]; then
  for t in "${TASKS[@]}"; do SELECTED+=("$(t_field "$t" 0)"); done
elif [ -n "$ONLY" ]; then
  IFS=',' read -ra want <<<"$ONLY"
  for w in "${want[@]}"; do t_find "$w" >/dev/null || { echo "Id tidak dikenal: $w (lihat: ./setup.sh list)"; exit 1; }; done
  for t in "${TASKS[@]}"; do   # urut sesuai daftar TASKS, bukan urutan ketikan
    id="$(t_field "$t" 0)"; for w in "${want[@]}"; do [ "$w" = "$id" ] && SELECTED+=("$id"); done
  done
else
  if [ "$NO_TUI" = 1 ] || [ ! -t 0 ] || [ ! -t 1 ]; then usage; exit 0; fi
  for t in "${TASKS[@]}"; do
    C_LABEL+=("$(printf '%-11s %s' "$(t_field "$t" 0)" "$(t_field "$t" 4)")"); C_ON+=(0)
  done
  checklist "Pilih setup yang dijalankan (berurutan sesuai daftar)" || { echo "Dibatalkan."; exit 1; }
  i=0; for t in "${TASKS[@]}"; do [ "${C_ON[$i]}" = 1 ] && SELECTED+=("$(t_field "$t" 0)"); i=$((i + 1)); done
fi

[ ${#SELECTED[@]} -gt 0 ] || { echo "Tidak ada setup yang dipilih."; exit 1; }

echo
echo "Setup yang akan dijalankan:"
n=1
for id in "${SELECTED[@]}"; do
  t="$(t_find "$id")"; args="$(t_field "$t" 3)"
  printf '  %d. %-11s ubuntu/%s %s\n' "$n" "$id" "$(t_field "$t" 1)" "$args"
  n=$((n + 1))
done
[ "$(id -u)" -ne 0 ] || echo "PERINGATAN: berjalan sebagai root; key SSH, skill, dan konfigurasi shell akan masuk ke home root."

if [ "$YES" = 0 ] && [ "$DRY" = 0 ] && [ -t 0 ]; then
  read -rp "Lanjutkan? [Y/n] " ans; case "${ans:-y}" in y|Y|ya|YA) ;; *) echo "Dibatalkan."; exit 1 ;; esac
fi

# ---------------------------------------------------------------- jalankan berurutan
OK=(); FAIL=()
for id in "${SELECTED[@]}"; do
  t="$(t_find "$id")"; read -ra args <<<"$(t_field "$t" 3)"
  printf '\n\033[1m==> %s\033[0m\n' "$id"
  if run_cmd "$id" ${args[@]+"${args[@]}"}; then OK+=("$id")
  else
    FAIL+=("$id"); echo "Setup '$id' gagal."
    if [ "$YES" = 0 ] && [ -t 0 ]; then
      read -rp "Lanjut ke setup berikutnya? [Y/n] " ans; case "${ans:-y}" in y|Y|ya|YA) ;; *) break ;; esac
    fi
  fi
done

echo
echo "Ringkasan: berhasil=[${OK[*]-}] gagal=[${FAIL[*]-}]"
[ ${#FAIL[@]} -eq 0 ]
