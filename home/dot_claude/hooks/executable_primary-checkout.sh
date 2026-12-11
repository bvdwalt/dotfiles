#!/usr/bin/env bash
# Another session can move the primary checkout's HEAD mid-task, so commits and new branches go in a worktree.
# Prefix the command with ALLOW_PRIMARY_CHECKOUT=1 to opt out.
input=$(cat)
cmd=$(jq -r '.tool_input.command // empty' <<<"$input")
cwd=$(jq -r '.cwd // empty' <<<"$input")
grep -qE '(^|[;&|(])[[:space:]]*ALLOW_PRIMARY_CHECKOUT=1[[:space:]]' <<<"$cmd" && exit 0

env_re='([A-Za-z_][A-Za-z0-9_]*=[^[:space:];&|]*[[:space:]]+)*'
opts_re='((-C[[:space:]]+([^[:space:];&|]+)|-c[[:space:]]+[^[:space:];&|]+|--[a-z-]+(=[^[:space:];&|]*)?)[[:space:]]+)*'
git_re="${env_re}git[[:space:]]+${opts_re}(commit|checkout[[:space:]]+-[bB]|switch[[:space:]]+-[cC])([[:space:]]|$)"
full_re="^((.*[;&|(])?)[[:space:]]*$git_re"
[[ $cmd =~ $full_re ]] || exit 0
before=${BASH_REMATCH[1]}
git_c=${BASH_REMATCH[6]}

# The git command runs in the last directory the command cd's into before it, or in its -C path.
source "$(dirname "${BASH_SOURCE[0]}")/command-dir.sh"
dir=$(command_dir "$before" "$git_c" "$cwd")

dirs=$(git -C "$dir" rev-parse --path-format=absolute --git-dir --git-common-dir 2>/dev/null) || exit 0
[[ $(sed -n 1p <<<"$dirs") != "$(sed -n 2p <<<"$dirs")" ]] && exit 0

echo "$dir is a primary checkout, which other sessions may share. Use EnterWorktree or 'git fetch origin && git worktree add ../<name> -b <branch> origin/main', then run this there. To commit here anyway, prefix the command with ALLOW_PRIMARY_CHECKOUT=1." >&2
exit 2
