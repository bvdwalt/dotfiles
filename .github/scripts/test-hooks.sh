#!/usr/bin/env bash
set -uo pipefail

root=$(cd "$(dirname "$0")/../.." && pwd)
hooks="$root/home/dot_claude/hooks"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

git_init() {
  git init -q -b main "$1"
  git -C "$1" -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty -m init
}

primary="$tmp/primary"
git_init "$primary"
git -C "$primary" remote add origin https://example.invalid/repo.git
touch "$primary/.git/FETCH_HEAD"
git -C "$primary" worktree add -q "$tmp/wt" -b feature

stale="$tmp/stale"
git_init "$stale"
git -C "$stale" remote add origin https://example.invalid/repo.git
touch -t 202001010000 "$stale/.git/FETCH_HEAD"

failing_typecheck="$tmp/failing-typecheck"
git_init "$failing_typecheck"
mkdir -p "$failing_typecheck/node_modules/.bin"
echo '{}' > "$failing_typecheck/tsconfig.json"
printf '#!/bin/sh\nexit 1\n' > "$failing_typecheck/node_modules/.bin/tsc"
chmod +x "$failing_typecheck/node_modules/.bin/tsc"
clean="$tmp/clean"
mkdir -p "$clean"

long_subject="feat: $(printf 'x%.0s' {1..70})"

failures=0
expect_hook() {
  local hook=$1 want=$2 cwd=$3 cmd=$4 msg=${5:-} err rc
  err=$(jq -n --arg c "$cmd" --arg d "$cwd" '{tool_input: {command: $c}, cwd: $d}' |
    (cd "$cwd" && bash "$hooks/executable_$hook" 2>&1 >/dev/null))
  rc=$?
  if [[ $rc != "$want" ]]; then
    echo "FAIL $hook: want rc=$want, got rc=$rc: $cmd"
    failures=$((failures + 1))
  elif [[ -n $msg && $err != *"$msg"* ]]; then
    echo "FAIL $hook: stderr lacks '$msg': $cmd"
    failures=$((failures + 1))
  fi
}

expect_hook primary-checkout.sh 2 "$primary" 'git commit -m x'
expect_hook primary-checkout.sh 2 "$primary" 'NOCC=1 git commit -m x'
expect_hook primary-checkout.sh 2 "$primary" 'GIT_EDITOR=true git commit'
expect_hook primary-checkout.sh 2 "$primary" 'git --no-pager commit -m x'
expect_hook primary-checkout.sh 2 "$primary" 'git -c user.name=x commit -m x'
expect_hook primary-checkout.sh 2 "$primary" 'git checkout -b x' 'git fetch'
expect_hook primary-checkout.sh 0 "$primary" 'ALLOW_PRIMARY_CHECKOUT=1 git commit -m x'
expect_hook primary-checkout.sh 0 "$tmp/wt" 'git commit -m x'
expect_hook primary-checkout.sh 0 "$primary" 'git status'

expect_hook fresh-base.sh 2 "$primary" 'git worktree add -b x ../d main'
expect_hook fresh-base.sh 2 "$primary" 'FOO=1 git worktree add -b x ../d main'
expect_hook fresh-base.sh 2 "$primary" 'git -c a=b worktree add -b x ../d main'
expect_hook fresh-base.sh 0 "$primary" 'git worktree add -b x ../d origin/main'
expect_hook fresh-base.sh 0 "$primary" 'ALLOW_STALE_BASE=1 git worktree add -b x ../d main'
expect_hook fresh-base.sh 2 "$stale" 'git worktree add -b x ../d origin/main' 'last fetched'
expect_hook fresh-base.sh 0 "$stale" 'git fetch origin && git worktree add -b x ../d origin/main'

expect_hook check-conventional.sh 0 "$clean" 'git commit -m "feat: ok"'
expect_hook check-conventional.sh 0 "$clean" 'NOCC=1 git commit -m "whatever"'
expect_hook check-conventional.sh 2 "$clean" 'git commit -m "Fix stuff"'
expect_hook check-conventional.sh 2 "$clean" 'git commit -am "Fix stuff"'
expect_hook check-conventional.sh 2 "$clean" 'gh pr create --title "Fix stuff"'
expect_hook check-conventional.sh 2 "$clean" 'gh pr edit 5 --title "Fix stuff"'
expect_hook check-conventional.sh 2 "$clean" "git commit -m \"$long_subject\""

expect_hook no-scripted-edits.sh 0 "$clean" 'sed -n 1p f.txt'
expect_hook no-scripted-edits.sh 2 "$clean" "sed -i '' s/a/b/ f.txt"
expect_hook no-scripted-edits.sh 2 "$clean" "sed -E -i '' s/a/b/ f.txt"
expect_hook no-scripted-edits.sh 2 "$clean" "ruby -i -pe 'x' f.txt"

expect_hook lint-before-push.sh 2 "$failing_typecheck" 'git push'
expect_hook lint-before-push.sh 2 "$clean" "cd $failing_typecheck && git push"
expect_hook lint-before-push.sh 2 "$clean" "git -C $failing_typecheck push"
expect_hook lint-before-push.sh 0 "$failing_typecheck" 'git commit -m "docs: say when to git push"'

if ((failures)); then
  echo "$failures hook test(s) failed"
  exit 1
fi
echo "all hook tests passed"
