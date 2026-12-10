#!/usr/bin/env bash
# Setup ulang Claude Code: aturan global dan skill dari sumber resminya.
# Dipakai setelah install Claude Code dari nol.
#
# Pemakaian:
#   bash install.sh
#
# Yang dilakukan:
#   1. Membackup ~/.claude/CLAUDE.md yang ada (jika ada).
#   2. Menyalin CLAUDE.global.md dari folder ini ke ~/.claude/CLAUDE.md.
#   3. Meng-clone dua repo sumber ke folder sementara, lalu menyalin skill-nya.
#
# Skill lain (conventional-commit, find-skills, frontend-slides, dan skill
# bawaan platform) tidak diotomatiskan di sini. Lihat README.md.

set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CLAUDE_DIR="${HOME}/.claude"
SKILLS_DIR="${CLAUDE_DIR}/skills"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

echo "==> Menyiapkan folder ${CLAUDE_DIR}"
mkdir -p "$SKILLS_DIR"

echo "==> Aturan global"
if [ -f "${CLAUDE_DIR}/CLAUDE.md" ]; then
  backup="${CLAUDE_DIR}/CLAUDE.md.bak.$(date +%Y%m%d%H%M%S)"
  cp "${CLAUDE_DIR}/CLAUDE.md" "$backup"
  echo "    backup: $backup"
fi
cp "${HERE}/CLAUDE.global.md" "${CLAUDE_DIR}/CLAUDE.md"
echo "    ditulis: ${CLAUDE_DIR}/CLAUDE.md"

# install_skill <sumber> <nama-folder-tujuan>
install_skill() {
  local src="$1" name="$2"
  if [ ! -f "${src}/SKILL.md" ]; then
    echo "    GAGAL: ${src}/SKILL.md tidak ditemukan" >&2
    exit 1
  fi
  rm -rf "${SKILLS_DIR:?}/${name}"
  cp -r "$src" "${SKILLS_DIR}/${name}"
  echo "    terpasang: ${name}"
}

echo "==> Clone sumber skill uiux"
git clone --depth 1 https://github.com/nextlevelbuilder/ui-ux-pro-max-skill "${TMP}/uiux" >/dev/null 2>&1
git clone --depth 1 https://github.com/miqdadbadjuber/anti-slop "${TMP}/antislop" >/dev/null 2>&1

echo "==> Skill kategori uiux (ui-ux-pro-max)"
for s in ui-ux-pro-max ui-styling slides design design-system brand banner-design; do
  install_skill "${TMP}/uiux/.claude/skills/${s}" "$s"
done

echo "==> Skill kategori uiux (antislop)"
for s in antislop antislop-code antislop-copywriting antislop-human antislop-layoutmobile antislop-pixel antislop-ui; do
  install_skill "${TMP}/antislop/skills/${s}" "$s"
done

# Hapus folder .git jika ikut tersalin (tidak seharusnya ada, tapi aman).
find "$SKILLS_DIR" -name .git -prune -exec rm -rf {} + 2>/dev/null || true

echo "==> Selesai. Skill lain yang perlu dipasang manual: lihat README.md bagian 'Setup dari nol'."
echo "    Restart sesi Claude Code agar daftar skill termuat ulang."
