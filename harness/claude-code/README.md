# Harness: Claude Code

Panduan setup Claude Code: skill yang terpasang, pengelompokan per kategori, dan aturan global.

## Lokasi

| Hal | Lokasi |
| --- | --- |
| Aturan global | `~/.claude/CLAUDE.md` |
| Skill global | `~/.claude/skills/<nama-skill>/SKILL.md` |
| Aturan per repo | `CLAUDE.md` di root repo |

## Skill per kategori

Skill dikelompokkan per kategori. Kategori adalah label di panduan ini. Folder fisik di `~/.claude/skills/` tetap datar, karena Claude Code memuat skill dari satu level folder.

### uiux

| Skill | Sumber | Fungsi |
| --- | --- | --- |
| `ui-ux-pro-max` | https://github.com/nextlevelbuilder/ui-ux-pro-max-skill | Intelijen desain UI/UX: style, palet, font, stack, aturan UX. Berisi sub-skill `ui-styling`, `slides`, `design`, `design-system`, `brand`, `banner-design`. |
| `antislop` | https://github.com/miqdadbadjuber/anti-slop | Aturan anti "AI slop" untuk UI, copy, dan komentar kode. |
| `antislop-ui` | sama dengan `antislop` | UI dan visual: warna, layout, komponen, motion. |
| `antislop-layoutmobile` | sama dengan `antislop` | Layout mobile, grid, tap target. |
| `antislop-human` | sama dengan `antislop` | Kontras, keyboard, focus, state, aksesibilitas. |
| `antislop-copywriting` | sama dengan `antislop` | Copy dan teks antarmuka. |
| `antislop-code` | sama dengan `antislop` | Kebersihan komentar kode. |
| `antislop-pixel` | sama dengan `antislop` | Reproduksi UI 1:1 dari screenshot atau link. |

Aturan untuk kategori ini: setiap kali mulai planning UI/UX, agent wajib bertanya dulu apakah user ingin memakai skill `uiux`. Tidak dipakai tanpa konfirmasi.

### Lainnya

| Skill | Fungsi |
| --- | --- |
| `conventional-commit` | Pesan commit dengan format Conventional Commits. |
| `find-skills` | Mencari dan memasang skill baru. |
| `frontend-slides` | Presentasi HTML. |

## Aturan global

Isi lengkap ada di `~/.claude/CLAUDE.md`. Ringkasannya:

1. **Commit dan push**: Claude tidak dicantumkan sebagai co-author. Tidak ada baris `Co-Authored-By: Claude` atau atribusi "Generated with Claude Code" di commit, PR, atau issue.
2. **GitHub**: semua operasi git dan gh lewat Bash, bukan lewat MCP atau konektor.
3. **Gaya penulisan**: tanpa emoji di respons, kode, komentar, commit, dan dokumen.
4. **Skill per kategori**: skill tambahan dikelompokkan per kategori. Untuk UI/UX, selalu tanya dulu sebelum memakai skill `uiux`.
5. **Sesi agent lain**: sebelum mengubah file atau repo, cek apakah ada sesi Claude Code, Codex, agy CLI, atau opencode yang berjalan. Jika ada, beri tahu user dan tunggu konfirmasi.
6. **Git sinkron dengan main**: jika branch aktif `main`, jalankan `git pull --ff-only` sebelum mengerjakan progres lain. Jika gagal, berhenti dan laporkan.

## Cara cek sesi yang berjalan

```bash
pgrep -af 'claude|codex|agy|opencode'
```

Proses sesi Claude yang sedang aktif akan ikut muncul. Abaikan baris itu.

## Isi folder ini

| File | Fungsi |
| --- | --- |
| `README.md` | Panduan ini. |
| `CLAUDE.global.md` | Salinan `~/.claude/CLAUDE.md` saat backup dibuat. |
| `install.sh` | Skrip setup ulang: menulis aturan global dan memasang skill uiux dan antislop. |

## Setup dari nol

Urutan saat install Claude Code di server baru:

1. Install Claude Code, lalu login.
2. Clone repo ini dan jalankan skrip:

   ```bash
   git clone git@github.com:rnrran/setup-server.git
   bash setup-server/harness/claude-code/install.sh
   ```

   Skrip ini membackup `~/.claude/CLAUDE.md` yang ada, lalu menulis versi dari repo. Ia juga memasang 14 skill dari dua repo sumber (uiux dan antislop). Skrip sudah diuji di `HOME` sementara dan berhasil.

3. Pasang manual skill yang tidak diotomatiskan:
   - `conventional-commit`: sumber asal tidak tercatat di folder skill. Isi ulang dari sumbernya, atau tulis ulang dari SKILL.md yang ada di backup ini bila perlu.
   - `find-skills`: sumber asal tidak tercatat. Cek ulang sebelum dipasang.
   - `frontend-slides`: ada file LICENSE di foldernya. Cek repo asalnya di LICENSE sebelum memasang ulang.
   - `synced/`: skill bawaan platform yang disinkronkan otomatis (pdf, docx, xlsx, pptx, computer-use, dan lain-lain). Tidak perlu dipasang manual.
   - `anthropic-skills:*` (chrome-browser, built-in-browser, deep-research, morning, dan lain-lain): berasal dari platform, bukan dari repo ini.

4. Konfigurasi `~/.claude/settings.json` (hooks, statusLine, theme) tidak masuk backup ini. Isinya perlu diatur ulang sendiri di server baru.

5. Restart sesi Claude Code agar daftar skill termuat ulang.

## Cek sesi yang berjalan dan setup lain

Aturan global mewajibkan cek sesi lain sebelum mengubah file. Setelah setup, Anda juga bisa menjalankan pengecekan manual:

```bash
pgrep -af 'claude|codex|agy|opencode'
```
