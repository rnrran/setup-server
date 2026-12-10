#!/usr/bin/env bash
# Install the manually managed global skills into the single skill source.
#
# Single source: ~/.agents/skills/<name>/
#   Codex and agy read that folder directly.
#   Claude Code and opencode read ~/.claude/skills, so each skill there is a
#   symlink to the source.
#
# Skills: find-skills, conventional-commit, frontend-slides.
# The UI/UX group and the platform-synced skills are handled by
# harness/install.sh, not by this script.
#
# Usage: bash install-skills.sh
# Existing source skills are left untouched. Restart the agents afterwards.

set -euo pipefail

SOURCE="$HOME/.agents/skills"
CLAUDE_SKILLS="$HOME/.claude/skills"
BACKUP_DIR="$HOME/.agents/backups/$(date +%Y%m%d%H%M%S)-$$"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

say() { printf '%s\n' "$*"; }

# Install one skill into the source if it is not there yet.
# install_into_source NAME INSTALL_FUNCTION
install_into_source() {
  local name="$1" fn="$2"
  if [ -f "$SOURCE/$name/SKILL.md" ]; then
    say "  already in source: $name"
    return
  fi
  rm -rf "${SOURCE:?}/${name}"
  mkdir -p "$SOURCE/$name"
  "$fn" "$SOURCE/$name"
  say "  installed into source: $name"
}

# Point ~/.claude/skills/NAME at the source. A real folder there is moved to
# the source when the source has no copy, otherwise backed up (never overwritten).
link_for_claude() {
  local name="$1" path="$CLAUDE_SKILLS/$1"
  mkdir -p "$CLAUDE_SKILLS"
  if [ -L "$path" ] && [ "$(readlink -f "$path")" = "$(readlink -f "$SOURCE/$name")" ]; then
    say "  ok: $name"
    return
  fi
  if [ -d "$path" ] && [ ! -L "$path" ]; then
    if [ -f "$SOURCE/$name/SKILL.md" ]; then
      mkdir -p "$BACKUP_DIR"
      mv "$path" "$BACKUP_DIR/$name"
      say "  backed up duplicate: $name -> $BACKUP_DIR/$name"
    else
      mv "$path" "$SOURCE/$name"
      say "  moved into source: $name"
    fi
  fi
  rm -f "$path"
  ln -s "$SOURCE/$name" "$path"
  say "  linked: $name"
}

fetch_find_skills() {
  curl -fsSL https://raw.githubusercontent.com/vercel-labs/skills/main/skills/find-skills/SKILL.md \
    -o "$1/SKILL.md"
}

fetch_conventional_commit() {
  curl -fsSL https://raw.githubusercontent.com/github/awesome-copilot/main/skills/conventional-commit/SKILL.md \
    -o "$1/SKILL.md"
}

fetch_frontend_slides() {
  git clone -q --depth 1 https://github.com/zarazhangrui/frontend-slides.git "$TMP/fs"
  cp -r "$TMP/fs/SKILL.md" "$TMP/fs/viewport-base.css" "$TMP/fs/html-template.md" \
        "$TMP/fs/animation-patterns.md" "$TMP/fs/STYLE_PRESETS.md" "$TMP/fs/scripts" \
        "$TMP/fs/bold-template-pack" "$TMP/fs/LICENSE" "$1/"
}

say "==> 1. Installing into the source ($SOURCE)"
mkdir -p "$SOURCE"
install_into_source find-skills fetch_find_skills
install_into_source conventional-commit fetch_conventional_commit
install_into_source frontend-slides fetch_frontend_slides

say "==> 2. Linking for Claude Code and opencode ($CLAUDE_SKILLS)"
for s in find-skills conventional-commit frontend-slides; do
  link_for_claude "$s"
done

# MengTo/Skills is a reference repo, not a global skill set.
if [ ! -d "$HOME/Skills/.git" ]; then
  git clone -q https://github.com/MengTo/Skills.git "$HOME/Skills"
  say "==> 3. Cloned MengTo/Skills to ~/Skills (reference only, not global)"
fi

say "Done. Restart the agent sessions so they reload the skill list."
