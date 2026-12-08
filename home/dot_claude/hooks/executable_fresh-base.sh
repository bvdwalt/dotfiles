#!/usr/bin/env bash
# The primary checkout's local main never gets pulled, so new branches start from a freshly fetched remote ref.
# Blocks `git worktree add -b`, `git switch -c` and `git checkout -b` unless the base is <remote>/<x> for a remote of that repo
# and the repo fetched in the last 15 minutes or the command fetches first.
# Prefix the command with ALLOW_STALE_BASE=1 to opt out.
input=$(cat)
cmd=$(jq -r '.tool_input.command // empty' <<<"$input")
cwd=$(jq -r '.cwd // empty' <<<"$input")
grep -qE '(^|[;&|(])[[:space:]]*ALLOW_STALE_BASE=1[[:space:]]' <<<"$cmd" && exit 0

git_re='git[[:space:]]+(-C[[:space:]]+([^[:space:];&|]+)[[:space:]]+)?(worktree[[:space:]]+add|switch|checkout)[[:space:]]+([^;&|]*)'
full_re="^((.*[;&|(])?)[[:space:]]*$git_re"
[[ $cmd =~ $full_re ]] || exit 0
before=${BASH_REMATCH[1]}
git_c=${BASH_REMATCH[4]}
sub=${BASH_REMATCH[5]}
read -ra args <<<"${BASH_REMATCH[6]}"

# Find the new branch and the base: the positionals left once flags and their values are dropped.
new_branch=""
positional=()
for ((i = 0; i < ${#args[@]}; i++)); do
  a=${args[i]}
  case $a in
    -b | -B | -c | -C) new_branch=${args[i + 1]}; ((i++)) ;;
    --reason | --orphan) ((i++)) ;;
    -*) ;;
    *) positional+=("$a") ;;
  esac
done
[[ -z $new_branch ]] && exit 0

case $sub in
  worktree*) base=${positional[1]:-} ;; # worktree add <path> <base>
  *) base=${positional[0]:-} ;;
esac

resolve() {
  local d=${1//[\"\']/}
  d=${d/#\~/$HOME}
  [[ $d == /* ]] && echo "$d" || echo "$2/$d"
}
dir=${cwd:-$PWD}
last_cd=$(grep -oE '(^|[;&|(])[[:space:]]*cd[[:space:]]+[^;&|[:space:]]+' <<<"$before" | tail -1 | sed -E 's/.*cd[[:space:]]+//')
[[ -n $last_cd ]] && dir=$(resolve "$last_cd" "$dir")
[[ -n $git_c ]] && dir=$(resolve "$git_c" "$dir")

# Repo-tool checkouts name their remote after the manifest (hadrian), not origin.
remotes=$(git -C "$dir" remote 2>/dev/null)
[[ -z $remotes ]] && remotes=$'origin\nupstream'
remote=$(grep -xF origin <<<"$remotes" || head -1 <<<"$remotes")

hint="Run 'git fetch $remote' and base it on the remote: git worktree add -b $new_branch ../<dir> $remote/main. To use another base anyway, prefix the command with ALLOW_STALE_BASE=1."
base=${base//[\"\']/}
if [[ $base != */* ]] || ! grep -qxF "${base%%/*}" <<<"$remotes"; then
  echo "New branch $new_branch starts from '${base:-the current HEAD}', not a remote ref. Local main goes stale. $hint" >&2
  exit 2
fi

grep -qE 'git([[:space:]]+-C[[:space:]]+[^[:space:]]+)?[[:space:]]+(fetch|pull)([[:space:]]|$)' <<<"$before" && exit 0
common=$(git -C "$dir" rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || exit 0
fetched=$(stat -f %m "$common/FETCH_HEAD" 2>/dev/null || stat -c %Y "$common/FETCH_HEAD" 2>/dev/null || echo 0)
if (($(date +%s) - fetched > 900)); then
  echo "$base was last fetched more than 15 minutes ago. $hint" >&2
  exit 2
fi
exit 0
