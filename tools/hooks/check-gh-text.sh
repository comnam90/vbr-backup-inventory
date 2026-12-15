#!/bin/sh
# Claude Code PreToolUse hook (Bash), wired in .claude/settings.json: runs the lab name check
# on issue and PR text before gh publishes it. The repo is public (CLAUDE.md, Hard Rules).
# Cheap filter first, so other Bash calls don't start PowerShell.
input=$(cat)
printf '%s' "$input" | grep -qE 'gh[[:space:]]+(issue|pr)[[:space:]]+(create|edit|comment|review)' || exit 0
command -v pwsh >/dev/null 2>&1 || exit 0
printf '%s' "$input" | exec pwsh -NoProfile -File "$(dirname "$0")/Test-GhText.ps1"
