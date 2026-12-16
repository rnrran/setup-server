# setup-server

English | [Bahasa Indonesia](README.id.md)

[![Ubuntu 26.04 LTS](https://img.shields.io/badge/Ubuntu-26.04%20LTS-E95420?logo=ubuntu&logoColor=white)](https://ubuntu.com)
[![Tested](https://img.shields.io/badge/tested-Ubuntu%2026.04%20LTS-success)](#compatibility)
[![macOS](https://img.shields.io/badge/macOS-planned-lightgrey?logo=apple&logoColor=white)](#compatibility)
[![Shell](https://img.shields.io/badge/shell-bash-4EAA25?logo=gnubash&logoColor=white)](setup.sh)
[![Tailscale](https://img.shields.io/badge/network-Tailscale-242424?logo=tailscale&logoColor=white)](https://tailscale.com)
[![License: MIT](https://img.shields.io/github/license/rnrran/setup-server)](LICENSE)
[![Last commit](https://img.shields.io/github/last-commit/rnrran/setup-server)](https://github.com/rnrran/setup-server/commits/main)

A collection of Ubuntu server setup scripts, run through a single main script.

> Note: everything in the scripts is in English: comments, `--help` text, menus, prompts,
> and the messages printed while they run. The Indonesian README is `README.id.md`.

## Compatibility

| Platform | Status |
|---|---|
| Ubuntu 26.04 LTS (resolute) | Tested |
| Other Ubuntu releases | Not tested yet |
| macOS | Planned: a Mac setup will be added to this repository later |

## Quick start

```bash
git clone git@github.com:rnrran/setup-server.git
cd setup-server
./setup.sh
```

Run it as a regular user (not root). Scripts that need root are invoked through `sudo` automatically.

## Usage

```bash
./setup.sh                       # checklist menu: pick which setups to run
./setup.sh help                  # full manual
./setup.sh list                  # list setups and their script locations
./setup.sh info <id>             # full help of a single script
./setup.sh <id> [args]           # run one setup, args are passed through
./setup.sh --only a,b,c [-y]     # run several setups without the menu
./setup.sh --all                 # run every setup
./setup.sh --dry-run ...         # only print the commands (setup.sh options go before the id)
```

Menu keys: up/down to move, space to select or deselect, `a` to select all, Enter to continue, `q` to cancel.
Selected setups run in list order, followed by a summary of successes and failures.
If one setup fails you are asked whether to continue (skipped with `-y`).

### Examples

```bash
./setup.sh                                    # interactive menu
./setup.sh mirror --apply                     # one setup, with an argument
./setup.sh smb --path /mnt/data --name Data --user alice
./setup.sh --only terminal,agents,skills -y   # several setups at once
./setup.sh info dev-stack                     # show every dev-stack option
```

## Available setups

| id | Script | Root | Description |
|---|---|---|---|
| `mirror` | `ubuntu/system/fastest-mirror.sh` | no | Measure Ubuntu mirrors (Indonesia by default, `--region sg` for Singapore) and install the fastest (menu runs it with `--apply`) |
| `static-ip` | `ubuntu/system/set-static-ip.sh` | yes | Static IPv4 via netplan, with automatic rollback for SSH sessions |
| `terminal` | `ubuntu/system/setup-terminal.sh` | no | zsh, tmux, and the `ag` agent session helper (iTerm2 `tmux -CC` friendly) |
| `tailscale` | `ubuntu/system/install-tailscale.sh` | no | Install Tailscale (official installer) and join the tailnet; `orca`, `monitoring` and `smb` over Tailscale refuse to run without it |
| `smb` | `ubuntu/system/setup-smb.sh` | no | Share folders/disks to a Mac over Samba, restricted to Tailscale by default |
| `github-ssh` | `ubuntu/dev/github-ssh-setup.sh` | no | Create an ed25519 SSH key and link it to GitHub |
| `dev-stack` | `ubuntu/dev/dev-stack-setup.sh` | no | Docker, Nginx, PHP, Composer, Node (Laravel and Node.js projects) |
| `conda` | `ubuntu/dev/install-conda.sh` | yes | System-wide Miniconda for all users |
| `agents` | `ubuntu/dev/install-agents.sh` | no | Claude Code, Codex CLI, Antigravity CLI, OpenCode |
| `orca` | `ubuntu/dev/install-orca.sh` | no | Orca server (systemd, Tailscale); run after `agents` |
| `skills` | `ubuntu/dev/install-skills.sh` | no | Global Claude Code skills (find-skills, conventional-commit, frontend-slides) |
| `monitoring` | `ubuntu/monitoring/setup-monitoring.sh` | yes | Netdata dashboard for CPU, RAM, disk, network, and per-user/process use. Listens on the Tailscale IP and localhost only |

"Root: no" means the script escalates with `sudo` by itself when needed.

## Already installed?

`orca`, `smb`, `monitoring` and `agents` check whether the software is already on the machine. If it is, they print the current setup (version, service status, ports, shares) and ask `[S]kip or [U]pdate?` (default: skip).

- `--update` updates without asking; `--skip-installed` shows the current setup and does nothing.
- `-y` updates (same as before), and passing install options such as `--path`, `--bind` or `--orca-version` also means update.
- For `agents`, only the components already installed are skipped; missing ones are still installed.

## Project structure

```
setup-server/
├── setup.sh                      main script: menu, help, runner
├── README.md                     English documentation (default)
├── README.id.md                  Indonesian documentation
├── ubuntu/
│   ├── system/                   OS-level setup
│   │   ├── fastest-mirror.sh     id: mirror
│   │   ├── set-static-ip.sh      id: static-ip
│   │   ├── setup-terminal.sh     id: terminal
│   │   ├── install-tailscale.sh  id: tailscale
│   │   └── setup-smb.sh          id: smb
│   ├── dev/                      development tooling
│   │   ├── github-ssh-setup.sh   id: github-ssh
│   │   ├── dev-stack-setup.sh    id: dev-stack
│   │   ├── install-conda.sh      id: conda
│   │   ├── install-agents.sh     id: agents
│   │   └── install-skills.sh     id: skills
│   └── monitoring/               server monitoring
│       └── setup-monitoring.sh   id: monitoring
└── mac/                          (empty, reserved for macOS scripts)
```

Every script can also be run on its own, for example `./ubuntu/dev/install-agents.sh --help`.

## Adding a script

1. Put the script in `ubuntu/system/` or `ubuntu/dev/` and make it executable.
2. Add one line to the `TASKS` array in `setup.sh`:
   `id|path relative to ubuntu/|needs root (0/1)|default menu args|label`

## Skills note

`install-skills.sh` installs three skills into the single skill source `~/.agents/skills/`
and links them into `~/.claude/skills/` for Claude Code. Codex and agy read the source directly.
It clones
[MengTo/Skills](https://github.com/MengTo/Skills) to `~/Skills` without installing it
(277 skills). Copy only the ones a project needs into that project's `.claude/skills/`.
Restart the Claude Code session after installing.

For the shared Codex and Claude Code setup, see [Agent harness setup](harness/README.md).
