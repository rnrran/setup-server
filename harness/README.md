# Agent harness setup

To reproduce this setup on a new machine, open the repository in Codex and say:

> Read `harness/README.md` and set up this machine for Codex. Report the final state and any skills that still need manual installation.

Install the agent CLI you want to use and sign in before running the setup. From the repository root:

```bash
bash harness/install.sh --check
bash harness/install.sh --codex-only
bash harness/install.sh --check --codex-only
```

For a machine that uses Claude Code as well as Codex, run `bash harness/install.sh` instead. It also configures Claude Code's skill links and global rules. Run the installer as the account that will use the agents. Open a new session to load the rules and skill list.

## Rules and skill locations

| Item | Location |
| --- | --- |
| Shared global rules | [AGENTS.global.md](AGENTS.global.md) |
| Codex global rules | `${CODEX_HOME:-$HOME/.codex}/AGENTS.md`, or a nonempty `AGENTS.override.md` if present |
| Claude Code global rules | `~/.claude/CLAUDE.md` |
| Codex project rules | `AGENTS.md` in the project |
| Claude Code project rules | `CLAUDE.md` in the project |
| UI/UX skill source | `~/.agents/skill-library/uiux/<skill-name>/` |
| Shared discovery for Codex and AGY | `~/.agents/skills/<skill-name>/` |
| Discovery links for Claude Code and OpenCode | `~/.claude/skills/<skill-name>/` |

The installer keeps categorized UI/UX skill files in one place and exposes them through flat discovery links. It migrates existing managed skill directories, installs missing managed skills, and backs up any displaced copies and changed global rules under `~/.agents/backups/`. Review any personal rules in the backup and merge them back if needed. In Codex-only mode the installer leaves Claude Code's paths alone. `--check` reports the state without changing the setup.

## Skills

| Category | Source | Skills |
| --- | --- | --- |
| UI/UX | [UI UX Pro Max](https://github.com/nextlevelbuilder/ui-ux-pro-max-skill) | `ui-ux-pro-max`, `ui-styling`, `slides`, `design`, `design-system`, `brand`, `banner-design` |
| UI/UX | [Anti Slop](https://github.com/miqdadbadjuber/anti-slop) | `antislop`, `antislop-ui`, `antislop-layoutmobile`, `antislop-human`, `antislop-copywriting`, `antislop-code`, `antislop-pixel` |
| Git | [GitHub Awesome Copilot](https://github.com/github/awesome-copilot/tree/main/skills/conventional-commit) | `conventional-commit` |
| Discovery | [Vercel Skills](https://github.com/vercel-labs/skills/tree/main/skills/find-skills) | `find-skills` |
| Presentations | [Frontend Slides](https://github.com/zarazhangrui/frontend-slides) | `frontend-slides` |

The installer manages the UI/UX group. It reports the other three skills if they are missing. To restore those skills for Codex, run:

```bash
npx skills add github/awesome-copilot --skill conventional-commit --agent codex --global
npx skills add vercel-labs/skills --skill find-skills --agent codex --global
npx skills add zarazhangrui/frontend-slides --skill frontend-slides --agent codex --global
```

These installs use `~/.agents/skills/` for discovery. When adding categorized skills manually, follow the library-and-link layout in the table.

Claude Code manages its synced and platform skills separately. Restore its account settings, hooks, status line, and theme separately if you use them.
