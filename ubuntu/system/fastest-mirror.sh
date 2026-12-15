#!/usr/bin/env bash
# fastest-mirror.sh - find and install the fastest Ubuntu mirror (Indonesia or Singapore)
set -euo pipefail

usage() {
cat <<'EOF'
fastest-mirror.sh - measure Ubuntu mirrors (Indonesia / Singapore) and pick the fastest

USAGE
  ./fastest-mirror.sh [options]

OPTIONS
  -h, --help        Show this help
  -a, --apply       Install the fastest mirror into apt, then run apt update
  -R, --region R    Mirror set: id (Indonesia, default), sg (Singapore) or all
  -l, --list        Show the candidate mirrors, then exit
  -t, --timeout N   Timeout per mirror in seconds (default: 15)
  -m, --mirror URL  Add your own mirror (can be repeated)
  -r, --restore     Restore the configuration from the latest backup

EXAMPLES
  ./fastest-mirror.sh                    # measure only
  ./fastest-mirror.sh --apply            # measure, then install
  ./fastest-mirror.sh -t 8 -m https://mirror.example.id/ubuntu
  ./fastest-mirror.sh --region sg --apply   # Singapore (e.g. a Tencent/Alibaba Singapore server)
  ./fastest-mirror.sh --restore

NOTES
  - Without --apply, the script changes nothing.
  - Backups are saved as <file>.bak.<date>
  - Any Ubuntu archive host in the sources file is replaced (archive.ubuntu.com, a cloud provider mirror, ...);
    security.ubuntu.com and ports.ubuntu.com are left alone.
  - Requires: curl, bc, lsb-release (sudo apt install -y curl bc lsb-release)
EOF
}

TIMEOUT=15; APPLY=0; LIST=0; RESTORE=0; REGION=id; EXTRA=()
MIRRORS_ID=(
  https://mirror.repository.id/ubuntu
  https://mirrors.idcloudhost.com/ubuntu
  https://buaya.klas.or.id/ubuntu
  https://mr.heru.id/ubuntu
  https://mirror.biznetgio.com/ubuntu
  https://mirror.cepatcloud.id/ubuntu
  http://archive.ubuntu.com/ubuntu
)
MIRRORS_SG=(
  http://sg.archive.ubuntu.com/ubuntu
  https://mirror.sg.gs/ubuntu
  http://archive.ubuntu.com/ubuntu
)

while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)    usage; exit 0 ;;
    -a|--apply)   APPLY=1 ;;
    -l|--list)    LIST=1 ;;
    -r|--restore) RESTORE=1 ;;
    -R|--region)  shift; REGION="${1:?region is empty (id|sg|all)}" ;;
    -t|--timeout) shift; TIMEOUT="${1:?timeout value is empty}" ;;
    -m|--mirror)  shift; EXTRA+=("${1:?URL is empty}") ;;
    *) echo "Unknown option: $1"; echo; usage; exit 1 ;;
  esac
  shift
done

case "$REGION" in
  id)  MIRRORS=("${MIRRORS_ID[@]}") ;;
  sg)  MIRRORS=("${MIRRORS_SG[@]}") ;;
  all) MIRRORS=("${MIRRORS_ID[@]}" "${MIRRORS_SG[@]}") ;;
  *) echo "Unknown region: $REGION (id|sg|all)"; exit 1 ;;
esac
MIRRORS+=(${EXTRA[@]+"${EXTRA[@]}"})

if [ "$LIST" = 1 ]; then printf '%s\n' "${MIRRORS[@]}"; exit 0; fi

for cmd in curl bc lsb_release; do
  command -v "$cmd" >/dev/null || { echo "Requires '$cmd'. Install: sudo apt install -y curl bc lsb-release"; exit 1; }
done

FILE=/etc/apt/sources.list.d/ubuntu.sources
[ -f "$FILE" ] || FILE=/etc/apt/sources.list


if [ "$RESTORE" = 1 ]; then
  bak=$(ls -1t "${FILE}".bak.* 2>/dev/null | head -n1 || true)
  [ -n "$bak" ] || { echo "No backup found for $FILE"; exit 1; }
  sudo cp "$bak" "$FILE" && sudo apt update
  echo "Restored from $bak"; exit 0
fi

CODENAME=$(lsb_release -cs)
TEST_FILE="dists/${CODENAME}/main/binary-amd64/Packages.xz"
echo "Release: $CODENAME | timeout: ${TIMEOUT}s"

best=""; best_t=999
for m in "${MIRRORS[@]}"; do
  out=$(curl -fsSL -o /dev/null -m "$TIMEOUT" -w '%{time_total}' "$m/$TEST_FILE" 2>/dev/null) \
    || { echo "SKIP  $m (no $CODENAME / failed)"; continue; }
  printf 'OK    %-45s %ss\n' "$m" "$out"
  if (( $(echo "$out < $best_t" | bc -l) )); then best_t=$out; best=$m; fi
done

[ -n "$best" ] || { echo "No suitable mirror found"; exit 1; }
echo "==> Fastest: $best (${best_t}s)"

[ "$APPLY" = 1 ] || { echo "Run again with --apply to install."; exit 0; }

sudo cp "$FILE" "${FILE}.bak.$(date +%F)"
# only URIs/deb lines; leave security.ubuntu.com and ports.ubuntu.com alone
sudo sed -i -E -e '/^(URIs:|deb |deb-src )/{' -e "/(security|ports)\\.ubuntu\\.com/!s#https?://[^ /]+/ubuntu/?#${best}/#g" -e '}' "$FILE"
sudo apt update
echo "Done. To undo: ./fastest-mirror.sh --restore"
