# setup-server

Kumpulan skrip setup server Ubuntu, dijalankan lewat satu skrip utama.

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

Di menu: panah atas/bawah pindah, spasi pilih atau lepas, `a` pilih semua, Enter lanjut, `q` batal.
Setup yang dipilih dijalankan berurutan sesuai daftar, lalu muncul ringkasan berhasil dan gagal.

Jalankan sebagai user biasa (bukan root). Skrip yang butuh root dijalankan lewat `sudo` otomatis.

## Struktur

```
setup.sh                          skrip utama (menu, bantuan, pemanggil)
ubuntu/
  system/
    fastest-mirror.sh             id: mirror      mirror apt Indonesia tercepat
    set-static-ip.sh              id: static-ip   IP statis lewat netplan (butuh root)
    setup-terminal.sh             id: terminal    zsh, tmux, helper sesi agent
    setup-smb.sh                  id: smb         Samba untuk Mac via Tailscale
  dev/
    github-ssh-setup.sh           id: github-ssh  key SSH untuk GitHub
    dev-stack-setup.sh            id: dev-stack   Docker, Nginx, PHP, Composer, Node
    install-conda.sh              id: conda       Miniconda system-wide (butuh root)
    install-agents.sh             id: agents      Claude Code, Codex, Antigravity, OpenCode, Orca
    install-skills.sh             id: skills      skill global Claude Code
mac/                              (kosong, untuk skrip macOS)
```

Tiap skrip tetap bisa dijalankan sendiri, misalnya `./ubuntu/dev/install-agents.sh --help`.

## Menambah skrip

1. Taruh skrip di `ubuntu/system/` atau `ubuntu/dev/` dan beri izin eksekusi.
2. Tambahkan satu baris di daftar `TASKS` pada `setup.sh`:
   `id|lokasi relatif ke ubuntu/|perlu root (0/1)|argumen bawaan menu|label`
