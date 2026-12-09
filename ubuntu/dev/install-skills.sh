#!/usr/bin/env bash
# CLAUDE CODE SKILLS (GLOBAL)
# Install location: ~/.claude/skills/<nama-skill>/
# Usage: run this script, or copy the commands below into a terminal
# (non-command lines are marked as # comments).
# New skills are picked up after restarting the Claude Code session.

# ---------------------------------------------------------------
# SUMMARY
# ---------------------------------------------------------------
# 1. find-skills          https://github.com/vercel-labs/skills/blob/main/skills/find-skills/SKILL.md
# 2. conventional-commit  https://github.com/github/awesome-copilot/blob/main/skills/conventional-commit/SKILL.md
# 3. frontend-slides      https://github.com/zarazhangrui/frontend-slides.git
# 4. MengTo/Skills        https://github.com/MengTo/Skills.git  (NOT global, only cloned to ~/Skills)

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
# 4. MengTo/Skills (NOT global: 277 skills, only stored in ~/Skills)
#    Per project, copy the skills you need, for example:
#    mkdir -p .claude/skills && cp -r ~/Skills/agent-skills/web-design/landing-page .claude/skills/
#    Categories: 3d, codex, game-combat, game-development, illustration,
#    mac-development, media, procedural-film, ui, video-editing, web-design, workflow
# ---------------------------------------------------------------
if [ ! -d "$HOME/Skills/.git" ]; then
  git clone -q https://github.com/MengTo/Skills.git "$HOME/Skills"
fi

echo "Done. Restart the Claude Code session so the skills are picked up."
