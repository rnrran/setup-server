#!/usr/bin/env bash
# github-ssh-setup.sh - create an ed25519 SSH key and link it to GitHub
set -euo pipefail

usage() {
cat <<'EOF'
github-ssh-setup.sh - create an SSH key for GitHub

USAGE
  ./github-ssh-setup.sh [options]

OPTIONS
  -h, --help          Show this help
  -e, --email EMAIL   Email/label for the key (default: user@hostname)
  -n, --name NAME     Key file name (default: id_ed25519_github)
  -f, --force         Overwrite an existing key with the same name (careful)

EXAMPLES
  ./github-ssh-setup.sh
  ./github-ssh-setup.sh -e me@example.com -n id_ed25519_server

WHAT IT DOES
  1. Creates an ed25519 key at ~/.ssh/<name> (a passphrase is recommended)
  2. Adds it to ssh-agent and ~/.ssh/config
  3. Prints the public key to paste into GitHub
  4. Tests the connection: ssh -T git@github.com
EOF
}

EMAIL="$(whoami)@$(hostname)"; NAME="id_ed25519_github"; FORCE=0
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)  usage; exit 0 ;;
    -e|--email) shift; EMAIL="${1:?email is empty}" ;;
    -n|--name)  shift; NAME="${1:?name is empty}" ;;
    -f|--force) FORCE=1 ;;
    *) echo "Unknown option: $1"; echo; usage; exit 1 ;;
  esac
  shift
done

command -v ssh-keygen >/dev/null || { echo "ssh-keygen not found. Install: sudo apt install -y openssh-client"; exit 1; }

KEY="$HOME/.ssh/$NAME"
mkdir -p "$HOME/.ssh" && chmod 700 "$HOME/.ssh"

# 1. Create the key
if [ -f "$KEY" ] && [ "$FORCE" = 0 ]; then
  echo "Key already exists: $KEY (reusing it). Use --force to overwrite."
else
  [ "$FORCE" = 1 ] && rm -f "$KEY" "$KEY.pub"
  echo "Creating an ed25519 key. You will be asked for a passphrase (recommended)."
  ssh-keygen -t ed25519 -C "$EMAIL" -f "$KEY"
fi
chmod 600 "$KEY"

# 2. ssh-agent and config
eval "$(ssh-agent -s)" >/dev/null
ssh-add "$KEY"

CONF="$HOME/.ssh/config"
if ! grep -q "IdentityFile $KEY" "$CONF" 2>/dev/null; then
  {
    echo ""
    echo "Host github.com"
    echo "  HostName github.com"
    echo "  User git"
    echo "  IdentityFile $KEY"
    echo "  IdentitiesOnly yes"
    echo "  AddKeysToAgent yes"
  } >> "$CONF"
  chmod 600 "$CONF"
  echo "Added to $CONF"
fi

# 3. GitHub instructions
echo
echo "=================== PUBLIC KEY (copy this entire line) ==================="
cat "$KEY.pub"
echo "============================================================================"
if command -v pbcopy >/dev/null; then pbcopy < "$KEY.pub" && echo "(copied to clipboard)"
elif command -v xclip >/dev/null; then xclip -selection clipboard < "$KEY.pub" && echo "(copied to clipboard)"
fi

cat <<EOF

STEPS ON GITHUB (open in the browser on your laptop/Mac):
  1. Log in at https://github.com
  2. Click your profile picture (top right) -> Settings
  3. Left menu: "SSH and GPG keys"
  4. Click the green "New SSH key" button
     (direct link: https://github.com/settings/ssh/new)
  5. Title : any name, e.g. "linux-server"
     Key type: Authentication Key
     Key   : paste the public key above (one whole line)
  6. Click "Add SSH key" (GitHub may ask for your password/2FA)

EOF
read -rp "Press ENTER after the key has been added on GitHub..." _

# 4. Test
echo "Testing the connection to GitHub..."
set +e
out=$(ssh -o StrictHostKeyChecking=accept-new -T git@github.com 2>&1)
set -e
echo "$out"
if echo "$out" | grep -q "successfully authenticated"; then
  echo "SUCCESS. Now use the SSH URL: git clone git@github.com:USER/REPO.git"
else
  echo "Not working yet. Check: was the key added? Copied completely? Try: ssh -vT git@github.com"
  exit 1
fi
