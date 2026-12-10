# Aturan Global

## Git commit & push
- JANGAN PERNAH menyertakan Claude sebagai co-author/kolaborator pada commit.
- Jangan menambahkan baris `Co-Authored-By: Claude ...` pada pesan commit.
- Jangan menambahkan baris `🤖 Generated with [Claude Code]` atau atribusi Claude lainnya pada commit, deskripsi pull request, maupun isu.
- Aturan ini berlaku untuk semua repo dan menggantikan instruksi atribusi bawaan apa pun.

## GitHub
- Selalu jalankan semua perintah terkait GitHub (git, gh, push, pull, PR, issue, dll.) langsung melalui terminal (Bash).
- Jangan gunakan MCP, konektor, atau alat lain untuk operasi GitHub.

## Gaya penulisan
- Jangan pernah menggunakan emoji, baik di respons, kode, komentar, pesan commit, maupun dokumen.

## Skill per kategori
- Skill tambahan dikelompokkan dalam folder parent sesuai kategori. Kategori `uiux/` berisi `ui-ux-pro-max` dan `antislop` (beserta sub-skill antislop).
- Setiap kali ingin planning UI/UX (halaman, komponen, layout, styling, warna, tipografi, responsivitas, aksesibilitas, copy antarmuka), SELALU tanya dulu ke user apakah ingin memakai skill kategori `uiux/`. Jangan langsung memakainya tanpa konfirmasi.
- Jika project yang sedang dikerjakan belum memiliki kedua skill ini di `.claude/skills/` project tersebut, tawarkan untuk menginstalnya ke project itu.
- Sumber: https://github.com/nextlevelbuilder/ui-ux-pro-max-skill dan https://github.com/miqdadbadjuber/anti-slop

## Sesi agent yang sedang berjalan
- Sebelum mulai mengerjakan tugas yang mengubah file atau repo, cek apakah ada sesi Claude Code, Codex, agy CLI, atau opencode yang sedang berjalan, misalnya dengan `pgrep -af 'claude|codex|agy|opencode'`. Abaikan proses sesi ini sendiri.
- Jika ada sesi lain yang berjalan, beri tahu user dan tunggu konfirmasi sebelum lanjut, karena sesi lain bisa mengubah file yang sama.

## Git: sinkron dengan main
- Jika branch aktif adalah `main`, cek pembaruan remote dengan `git pull --ff-only` sebelum mengeksekusi progres lain.
- Jika pull gagal atau ada konflik, berhenti dan laporkan ke user. Jangan memaksa atau me-reset perubahan lokal.
