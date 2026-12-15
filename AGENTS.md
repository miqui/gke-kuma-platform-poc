# AGENTS.md

Start with [docs/HANDOFF.md](docs/HANDOFF.md): project state, decisions, risks, validation plan, CI.

State: built and statically checked only; nothing applied to GKE. Mark unverified claims as such.

Conventions:
- Git only via `/Users/miqui/development/scripts/git-workflow.sh` (init/change/update).
- Run `betterleaks dir .` before any push (bare `betterleaks .` errors).
- `gh` blocked? `unset GITHUB_TOKEN GH_TOKEN; gh auth switch -u miqui`.
- `main` is protected; PR required; checks `lint`, `security`, `secrets`.
- Miguel merges PRs himself; never `gh pr merge`.
- Coding is done by subagents.
- Never paste secrets; use vault/1Password.
- Tear down the cluster after each session.
- Document only commands actually executed.
