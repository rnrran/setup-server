# Global agent rules

## Running sessions

Before changing files or repositories, check for running Claude Code, Codex, AGY CLI, and OpenCode sessions. For example, use `pgrep -af 'claude|codex|agy|opencode'` and distinguish the current session from other sessions and helper processes. Check whether any other session uses the same checkout when its working directory is available. Report other sessions that may affect the work and ask before changing a checkout another agent is using. If the check is unavailable, report that limitation.

## Git and GitHub

- When starting other work on `main`, inspect the working tree and upstream, then run `git pull --ff-only`. If the upstream is missing or the pull fails, stop and report the cause. Preserve local changes.
- Check commits before pushing. Never credit Claude or Codex as an author, committer, co-author, or collaborator on commits you create or push, including through `Co-authored-by` trailers. Omit automated agent attribution from commit messages, pull requests, and issues.
- Run Git and GitHub operations in the terminal using `git` or `gh`.

## Skill categories and UI/UX planning

- Store additional skills in `~/.agents/skill-library/<category>/<skill-name>/`, with links under the agent's skill discovery directory where needed.
- Before planning UI/UX work, check for UI UX Pro Max and Anti Slop under `~/.agents/skill-library/uiux/`. Also check the flat discovery paths under `~/.agents/skills/` for existing installs. Tell the user if either skill is missing and offer to set it up in their home directory.
- Ask whether the user wants to use UI UX Pro Max and Anti Slop for each UI/UX plan. Wait for their answer before planning. Read the selected skills and any relevant Anti Slop modules before using them.

## Writing

Avoid emoji in responses, code, comments, commit messages, and documents.
