#!/usr/bin/env bash
# Set up shared skills and global rules. See README.md for usage.

set -euo pipefail

CHECK_ONLY=0
CODEX_ONLY=0
while [ "$#" -gt 0 ]; do
  case "$1" in
    --check) CHECK_ONLY=1 ;;
    --codex-only) CODEX_ONLY=1 ;;
    *) printf 'Usage: %s [--check] [--codex-only]\n' "$0" >&2; exit 2 ;;
  esac
  shift
done

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SOURCE_DIR="${HOME}/.agents/skills"
UIUX_DIR="${HOME}/.agents/skill-library/uiux"
CLAUDE_SKILLS="${HOME}/.claude/skills"
CLAUDE_MD="${HOME}/.claude/CLAUDE.md"
CODEX_DIR="${CODEX_HOME:-${HOME}/.codex}"
CODEX_MD="${CODEX_DIR}/AGENTS.md"
if [ -s "${CODEX_DIR}/AGENTS.override.md" ]; then
  CODEX_MD="${CODEX_DIR}/AGENTS.override.md"
fi
BACKUP_DIR="${HOME}/.agents/backups/$(date +%Y%m%d%H%M%S)-$$"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

UIUX_SKILLS=(ui-ux-pro-max ui-styling slides design design-system brand banner-design)
ANTISLOP_SKILLS=(antislop antislop-code antislop-copywriting antislop-human antislop-layoutmobile antislop-pixel antislop-ui)
MANAGED_SKILLS=("${UIUX_SKILLS[@]}" "${ANTISLOP_SKILLS[@]}")
# Installed by hand; this script only reports them.
MANUAL_SKILLS=(conventional-commit find-skills frontend-slides)

# ---------------------------------------------------------------- helpers

say() { printf '%s\n' "$*"; }

# Print whether a harness looks installed on this machine.
detect_harness() {
  local label="$1" bin="$2"
  shift 2
  local found=0
  if command -v "$bin" >/dev/null 2>&1; then found=1; fi
  for p in "$@"; do
    if [ -e "$p" ]; then found=1; fi
  done
  if [ "$found" -eq 1 ]; then
    printf '  %-10s installed\n' "$label"
  else
    printf '  %-10s not found\n' "$label"
  fi
}

# Source state of a skill: present | missing
source_state() {
  if [ -f "${SOURCE_DIR}/$1/SKILL.md" ]; then echo present; else echo missing; fi
}

# How ~/.claude/skills sees a skill:
#   linked     symlink that points to the source
#   wrong-link symlink that points somewhere else
#   copy       real folder (not yet migrated)
#   missing    nothing there
claude_state() {
  local path="${CLAUDE_SKILLS}/$1"
  if [ -L "$path" ]; then
    if [ "$(readlink -f "$path")" = "$(readlink -f "${SOURCE_DIR}/$1")" ]; then
      echo linked
    else
      echo wrong-link
    fi
  elif [ -d "$path" ]; then
    echo copy
  else
    echo missing
  fi
}

print_table() {
  printf '  %-28s %-10s %s\n' "SKILL" "SOURCE" "CLAUDE"
  for s in "${MANAGED_SKILLS[@]}" "${MANUAL_SKILLS[@]}"; do
    printf '  %-28s %-10s %s\n' "$s" "$(source_state "$s")" "$(claude_state "$s")"
  done
}

# Source folder inside the cloned repos for a managed skill.
upstream_path() {
  local name="$1"
  for u in "${UIUX_SKILLS[@]}"; do
    if [ "$u" = "$name" ]; then echo "${TMP}/uiux/.claude/skills/${name}"; return; fi
  done
  echo "${TMP}/antislop/skills/${name}"
}

# ---------------------------------------------------------------- flow

say "==> 1. Harnesses"
detect_harness "Claude Code" claude "${HOME}/.claude"
detect_harness "Codex"      codex  "${HOME}/.codex"
detect_harness "agy"        agy
detect_harness "opencode"   opencode "${HOME}/.config/opencode" "${HOME}/.opencode"

say ""
say "==> 2. Current state"
say "  Source: ${SOURCE_DIR}"
say "  UI/UX library: ${UIUX_DIR}"
say "  Codex rules: ${CODEX_MD}"
print_table

if [ "$CHECK_ONLY" -eq 1 ]; then
  say ""
  say "Check only. Nothing was changed."
  exit 0
fi

mkdir -p "$SOURCE_DIR" "$UIUX_DIR"
if [ "$CODEX_ONLY" -eq 0 ]; then
  mkdir -p "$CLAUDE_SKILLS"
fi

say ""
if [ "$CODEX_ONLY" -eq 0 ]; then
  say "==> 3. Move real copies from ${CLAUDE_SKILLS} into the source"
  for s in "${MANAGED_SKILLS[@]}" "${MANUAL_SKILLS[@]}"; do
    if [ "$(claude_state "$s")" = "copy" ]; then
      if [ "$(source_state "$s")" = "present" ]; then
        # Source already has this skill: keep the source, back up the copy.
        mkdir -p "$BACKUP_DIR"
        mv "${CLAUDE_SKILLS}/${s}" "${BACKUP_DIR}/${s}"
        say "  backed up duplicate: ${s} -> ${BACKUP_DIR}/${s}"
      else
        mv "${CLAUDE_SKILLS}/${s}" "${SOURCE_DIR}/${s}"
        say "  moved into source: ${s}"
      fi
    fi
  done

  say ""
fi

say ""
say "==> 4. Install missing managed skills from upstream"
missing=()
for s in "${MANAGED_SKILLS[@]}"; do
  if [ ! -f "${UIUX_DIR}/${s}/SKILL.md" ] && [ "$(source_state "$s")" = "missing" ]; then
    if [ -e "${UIUX_DIR}/${s}" ] || [ -L "${UIUX_DIR}/${s}" ]; then
      say "  ERROR: incomplete skill at ${UIUX_DIR}/${s}; inspect it before retrying" >&2
      exit 1
    fi
    missing+=("$s")
  fi
done

if [ "${#missing[@]}" -eq 0 ]; then
  say "  nothing missing, skipping clone"
else
  say "  missing: ${missing[*]}"
  for s in "${missing[@]}"; do
    src="$(upstream_path "$s")"
    case "$src" in
      "$TMP/uiux/"*)
        if [ ! -d "$TMP/uiux" ]; then
          git clone --depth 1 -q https://github.com/nextlevelbuilder/ui-ux-pro-max-skill "$TMP/uiux"
        fi ;;
      "$TMP/antislop/"*)
        if [ ! -d "$TMP/antislop" ]; then
          git clone --depth 1 -q https://github.com/miqdadbadjuber/anti-slop "$TMP/antislop"
        fi ;;
    esac
    if [ ! -f "${src}/SKILL.md" ]; then
      say "  ERROR: ${s} not found upstream at ${src}" >&2
      exit 1
    fi
    cp -R "$src" "${UIUX_DIR}/${s}"
    say "  installed into source: ${s}"
  done
fi

say ""
say "==> 5. Group UI/UX skills and link them for discovery"
for s in "${MANAGED_SKILLS[@]}"; do
  source_path="${SOURCE_DIR}/${s}"
  library_path="${UIUX_DIR}/${s}"
  if [ -L "$source_path" ] && [ "$(readlink -f "$source_path")" = "$library_path" ]; then
    continue
  fi
  if [ ! -f "$library_path/SKILL.md" ]; then
    if [ -e "$library_path" ] || [ -L "$library_path" ]; then
      say "  ERROR: incomplete skill at $library_path; inspect it before retrying" >&2
      exit 1
    fi
    if [ -L "$source_path" ]; then
      cp -RL "$source_path" "$library_path"
    else
      mv "$source_path" "$library_path"
    fi
  fi
  if [ -e "$source_path" ] || [ -L "$source_path" ]; then
    mkdir -p "$BACKUP_DIR/source-skills"
    mv "$source_path" "$BACKUP_DIR/source-skills/$s"
  fi
  ln -s "$library_path" "$source_path"
  say "  linked: ${s}"
done

if [ "$CODEX_ONLY" -eq 0 ]; then
  say ""
  say "==> 6. Symlinks in ${CLAUDE_SKILLS}"
  for s in "${MANAGED_SKILLS[@]}" "${MANUAL_SKILLS[@]}"; do
    if [ "$(source_state "$s")" != "present" ]; then continue; fi
    state="$(claude_state "$s")"
    case "$state" in
      linked)
        say "  ok: ${s}" ;;
      missing|wrong-link)
        rm -f "${CLAUDE_SKILLS}/${s}"
        ln -s "${SOURCE_DIR}/${s}" "${CLAUDE_SKILLS}/${s}"
        say "  linked: ${s}" ;;
      *)
        say "  unexpected state for ${s}: ${state}" >&2
        exit 1 ;;
    esac
  done
fi

install_rules() {
  local destination="$1" backup_name="$2"
  if [ -f "$destination" ] && cmp -s "$HERE/AGENTS.global.md" "$destination"; then
    say "  already up to date: $destination"
    return
  fi
  if [ -e "$destination" ]; then
    mkdir -p "$BACKUP_DIR"
    cp "$destination" "$BACKUP_DIR/$backup_name"
    say "  backed up existing file to $BACKUP_DIR/$backup_name"
  fi
  mkdir -p "$(dirname "$destination")"
  cp "$HERE/AGENTS.global.md" "$destination"
  say "  written: $destination"
}

say ""
say "==> 7. Global rules"
if [ "$CODEX_ONLY" -eq 0 ]; then install_rules "$CLAUDE_MD" CLAUDE.md; fi
install_rules "$CODEX_MD" "Codex-$(basename "$CODEX_MD")"

say ""
say "==> 8. Final state"
print_table

for s in "${MANUAL_SKILLS[@]}"; do
  if [ "$(source_state "$s")" = "missing" ]; then
    say "  NOTE: ${s} is missing. Install it by hand (see README.md)."
  fi
done

say ""
say "Done. Restart Claude Code, Codex, agy, and opencode so they reload the skill list."
