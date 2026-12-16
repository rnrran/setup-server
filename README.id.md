# setup-server

[English](README.md) | Bahasa Indonesia

[![Ubuntu 26.04 LTS](https://img.shields.io/badge/Ubuntu-26.04%20LTS-E95420?logo=ubuntu&logoColor=white)](https://ubuntu.com)
[![Tested](https://img.shields.io/badge/tested-Ubuntu%2026.04%20LTS-success)](#kompatibilitas)
[![macOS](https://img.shields.io/badge/macOS-planned-lightgrey?logo=apple&logoColor=white)](#kompatibilitas)
[![Shell](https://img.shields.io/badge/shell-bash-4EAA25?logo=gnubash&logoColor=white)](setup.sh)
[![Tailscale](https://img.shields.io/badge/network-Tailscale-242424?logo=tailscale&logoColor=white)](https://tailscale.com)
[![License: MIT](https://img.shields.io/github/license/rnrran/setup-server)](LICENSE)
[![Last commit](https://img.shields.io/github/last-commit/rnrran/setup-server)](https://github.com/rnrran/setup-server/commits/main)

Kumpulan skrip setup server Ubuntu, dijalankan lewat satu skrip utama.

> Catatan: seluruh isi skrip berbahasa Inggris: komentar, teks `--help`, menu, pertanyaan,
> dan pesan yang dicetak saat berjalan. Dokumen berbahasa Indonesia hanya `README.id.md` ini.

## Kompatibilitas

| Platform | Status |
|---|---|
| Ubuntu 26.04 LTS (resolute) | Sudah diuji |
| Rilis Ubuntu lain | Belum diuji |
| macOS | Direncanakan: setup untuk Mac akan ditambahkan ke repo ini nanti |

## Mulai cepat

```bash
git clone git@github.com:rnrran/setup-server.git
cd setup-server
./setup.sh
```

Jalankan sebagai user biasa (bukan root). Skrip yang butuh root dijalankan lewat `sudo` otomatis.

## Cara pakai

```bash
./setup.sh                       # menu daftar centang: pilih setup apa saja
./setup.sh help                  # manual lengkap
./setup.sh list                  # daftar setup dan lokasi skripnya
./setup.sh info <id>             # bantuan lengkap satu skrip
./setup.sh <id> [argumen]        # jalankan satu setup, argumen diteruskan
./setup.sh --only a,b,c [-y]     # beberapa setup tanpa menu
./setup.sh --all                 # semua setup
./setup.sh --dry-run ...         # hanya tampilkan perintah (opsi setup.sh ditulis sebelum id)
```

Tombol menu: panah atas/bawah pindah, spasi pilih atau lepas, `a` pilih semua, Enter lanjut, `q` batal.
Setup yang dipilih dijalankan berurutan sesuai daftar, lalu muncul ringkasan berhasil dan gagal.
Bila satu setup gagal, Anda ditanya mau lanjut atau berhenti (dilewati dengan `-y`).

### Contoh

```bash
./setup.sh                                    # menu interaktif
./setup.sh mirror --apply                     # satu setup, dengan argumen
./setup.sh smb --path /mnt/data --name Data --user budi
./setup.sh --only terminal,agents,skills -y   # beberapa setup sekaligus
./setup.sh info dev-stack                     # lihat semua opsi dev-stack
```

## Daftar setup

| id | Skrip | Root | Keterangan |
|---|---|---|---|
| `mirror` | `ubuntu/system/fastest-mirror.sh` | tidak | Ukur mirror Ubuntu (default Indonesia, `--region sg` untuk Singapura) lalu pasang yang tercepat (menu memakai `--apply`) |
| `static-ip` | `ubuntu/system/set-static-ip.sh` | ya | IPv4 statis lewat netplan, dengan rollback otomatis untuk sesi SSH |
| `terminal` | `ubuntu/system/setup-terminal.sh` | tidak | zsh, tmux, dan helper sesi agent `ag` (cocok dengan iTerm2 `tmux -CC`) |
| `tailscale` | `ubuntu/system/install-tailscale.sh` | tidak | Pasang Tailscale (installer resmi) dan gabung ke tailnet; `orca`, `monitoring`, dan `smb` lewat Tailscale menolak jalan tanpa ini |
| `smb` | `ubuntu/system/setup-smb.sh` | tidak | Bagikan folder/disk ke Mac lewat Samba, bawaannya dibatasi ke Tailscale |
| `github-ssh` | `ubuntu/dev/github-ssh-setup.sh` | tidak | Buat key SSH ed25519 dan tautkan ke GitHub |
| `dev-stack` | `ubuntu/dev/dev-stack-setup.sh` | tidak | Docker, Nginx, PHP, Composer, Node (proyek Laravel dan Node.js) |
| `conda` | `ubuntu/dev/install-conda.sh` | ya | Miniconda system-wide untuk semua user |
| `agents` | `ubuntu/dev/install-agents.sh` | tidak | Claude Code, Codex CLI, Antigravity CLI, OpenCode |
| `orca` | `ubuntu/dev/install-orca.sh` | tidak | Orca server (systemd, Tailscale); jalankan setelah `agents` |
| `skills` | `ubuntu/dev/install-skills.sh` | tidak | Skill global Claude Code (find-skills, conventional-commit, frontend-slides) |
| `monitoring` | `ubuntu/monitoring/setup-monitoring.sh` | ya | Dashboard Netdata untuk CPU, RAM, disk, jaringan, dan pemakaian per user/proses. Hanya listen di IP Tailscale dan localhost |

"Root: tidak" berarti skrip naik ke `sudo` sendiri bila perlu.

## Sudah terpasang?

`orca`, `smb`, `monitoring`, dan `agents` mengecek apakah software sudah ada di mesin. Kalau sudah, script menampilkan setup saat ini (versi, status service, port, share) lalu bertanya `[S]kip atau [U]pdate?` (default: skip).

- `--update` langsung update tanpa bertanya; `--skip-installed` hanya menampilkan setup saat ini dan tidak mengubah apa pun.
- `-y` berarti update (sama seperti sebelumnya), dan opsi instalasi seperti `--path`, `--bind`, atau `--orca-version` juga berarti update.
- Untuk `agents`, hanya komponen yang sudah terpasang yang dilewati; yang belum ada tetap dipasang.

## Struktur proyek

```
setup-server/
├── setup.sh                      skrip utama: menu, bantuan, pemanggil
├── README.md                     dokumentasi Inggris (bawaan)
├── README.id.md                  dokumentasi Indonesia
├── ubuntu/
│   ├── system/                   setup tingkat OS
│   │   ├── fastest-mirror.sh     id: mirror
│   │   ├── set-static-ip.sh      id: static-ip
│   │   ├── setup-terminal.sh     id: terminal
│   │   ├── install-tailscale.sh  id: tailscale
│   │   └── setup-smb.sh          id: smb
│   ├── dev/                      perkakas pengembangan
│   │   ├── github-ssh-setup.sh   id: github-ssh
│   │   ├── dev-stack-setup.sh    id: dev-stack
│   │   ├── install-conda.sh      id: conda
│   │   ├── install-agents.sh     id: agents
│   │   └── install-skills.sh     id: skills
│   └── monitoring/               monitoring server
│       └── setup-monitoring.sh   id: monitoring
└── mac/                          (kosong, disiapkan untuk skrip macOS)
```

Tiap skrip tetap bisa dijalankan sendiri, misalnya `./ubuntu/dev/install-agents.sh --help`.

## Menambah skrip

1. Taruh skrip di `ubuntu/system/` atau `ubuntu/dev/` dan beri izin eksekusi.
2. Tambahkan satu baris di array `TASKS` pada `setup.sh`:
   `id|lokasi relatif ke ubuntu/|perlu root (0/1)|argumen bawaan menu|label`

## Catatan skill

`install-skills.sh` memasang tiga skill ke sumber tunggal `~/.agents/skills/`
dan menautkannya ke `~/.claude/skills/` untuk Claude Code. Codex dan agy membaca sumber itu langsung.
Skrip ini juga meng-clone
[MengTo/Skills](https://github.com/MengTo/Skills) ke `~/Skills` tanpa memasangnya
(277 skill). Salin hanya yang dibutuhkan ke `.claude/skills/` pada proyek terkait.
Mulai ulang sesi Claude Code setelah pemasangan.

Untuk setup Codex dan Claude Code yang dipakai bersama, lihat [Agent harness setup](harness/README.md).
