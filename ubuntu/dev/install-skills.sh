#!/usr/bin/env bash
# DAFTAR SKILL CLAUDE CODE (GLOBAL)
# Lokasi pasang: ~/.claude/skills/<nama-skill>/
# Pakai: jalankan skrip ini, atau salin perintah di bawah ke terminal
# dengan "bash install-skills.sh" (baris non-perintah ditandai komentar #).
# Skill baru terbaca setelah sesi Claude Code dimulai ulang.

# ---------------------------------------------------------------
# DAFTAR RINGKAS
# ---------------------------------------------------------------
# 1. find-skills          https://github.com/vercel-labs/skills/blob/main/skills/find-skills/SKILL.md
# 2. conventional-commit  https://github.com/github/awesome-copilot/blob/main/skills/conventional-commit/SKILL.md
# 3. frontend-slides      https://github.com/zarazhangrui/frontend-slides.git
# 4. MengTo/Skills        https://github.com/MengTo/Skills.git  (TIDAK global, hanya clone ke ~/Skills)

set -euo pipefail
SK="$HOME/.claude/skills"
mkdir -p "$SK"

# ---------------------------------------------------------------
# 1. find-skills (global)
# ---------------------------------------------------------------
mkdir -p "$SK/find-skills"
curl -fsSL https://raw.githubusercontent.com/vercel-labs/skills/main/skills/find-skills/SKILL.md \
  -o "$SK/find-skills/SKILL.md"

# ---------------------------------------------------------------
# 2. conventional-commit (global)
# ---------------------------------------------------------------
mkdir -p "$SK/conventional-commit"
curl -fsSL https://raw.githubusercontent.com/github/awesome-copilot/main/skills/conventional-commit/SKILL.md \
  -o "$SK/conventional-commit/SKILL.md"

# ---------------------------------------------------------------
# 3. frontend-slides (global)
# ---------------------------------------------------------------
TMP="$(mktemp -d)"
git clone -q --depth 1 https://github.com/zarazhangrui/frontend-slides.git "$TMP/fs"
mkdir -p "$SK/frontend-slides"
cp -r "$TMP/fs/SKILL.md" "$TMP/fs/viewport-base.css" "$TMP/fs/html-template.md" \
      "$TMP/fs/animation-patterns.md" "$TMP/fs/STYLE_PRESETS.md" "$TMP/fs/scripts" \
      "$TMP/fs/bold-template-pack" "$TMP/fs/LICENSE" "$SK/frontend-slides/"
rm -rf "$TMP"

# ---------------------------------------------------------------
# 4. MengTo/Skills (BUKAN global: 277 skill, hanya simpan di ~/Skills)
#    Per projek, salin skill yang dibutuhkan, contoh:
#    mkdir -p .claude/skills && cp -r ~/Skills/agent-skills/web-design/landing-page .claude/skills/
#    Kategori: 3d, codex, game-combat, game-development, illustration,
#    mac-development, media, procedural-film, ui, video-editing, web-design, workflow
# ---------------------------------------------------------------
if [ ! -d "$HOME/Skills/.git" ]; then
  git clone -q https://github.com/MengTo/Skills.git "$HOME/Skills"
fi

echo "Selesai. Mulai ulang sesi Claude Code agar skill terbaca."
