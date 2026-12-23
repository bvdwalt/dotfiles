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

stubs="$tmp/stubs"
mkdir -p "$stubs"
cat > "$stubs/rex" <<'EOF'
#!/usr/bin/env bash
case "$1 $2" in
  "block inspect") echo '{"block": {"window_id": "window:w1"}}' ;;
  "window inspect")
    jq -n --arg label "$(cat "$STUB_DIR/label")" '{label: $label, layers: [{layout: {split: {
      before: {block_id: "block:first"}, after: {block_id: "block:second"}}}}]}' ;;
  "window rename") printf '%s' "$4" > "$STUB_DIR/label" ;;
esac
EOF
cat > "$stubs/gh" <<'EOF'
#!/usr/bin/env bash
echo call >> "$STUB_DIR/gh-calls"
[[ -f $STUB_DIR/pr.json ]] && cat "$STUB_DIR/pr.json"
EOF
chmod +x "$stubs/rex" "$stubs/gh"

new_tab() {
  tab=$(mktemp -d "$tmp/tab.XXXX")
  printf '%s' "$1" > "$tab/label"
  : > "$tab/transcript.jsonl"
}
add_title() { jq -nc --arg t "$1" '{type: "ai-title", aiTitle: $t}' >> "$tab/transcript.jsonl"; }
add_pr() { jq -nc --arg r "$1" --argjson n "$2" '{type: "pr-link", prRepository: $r, prNumber: $n}' >> "$tab/transcript.jsonl"; }
pr_details() { jq -n --arg b "$1" --arg t "$2" '{headRefName: $b, title: $t}' > "$tab/pr.json"; }
run_tab_hook() {
  jq -n --arg t "$tab/transcript.jsonl" --arg d "$1" '{transcript_path: $t, cwd: $d}' |
    PATH="$stubs:$PATH" STUB_DIR="$tab" XDG_STATE_HOME="$tab/state" REX_BLOCK="${2:-block:first}" \
      bash "$hooks/executable_rex-tab-name.sh"
}
expect_tab() {
  local got
  got=$(cat "$tab/label")
  if [[ $got != "$1" ]]; then
    echo "FAIL rex-tab-name.sh: want '$1', got '$got'"
    failures=$((failures + 1))
  fi
}

new_tab 'Window 3f256aa5'
add_title 'Slow deletes'
run_tab_hook "$primary"
expect_tab 'repo Slow deletes'
add_pr acme/platform 7
pr_details feature/esc-3009-slow-deletes 'fix: speed up deletes'
run_tab_hook "$primary"
expect_tab 'ESC-3009 platform#7 Slow deletes'
run_tab_hook "$primary"
if [[ $(wc -l < "$tab/gh-calls") -ne 1 ]]; then
  echo "FAIL rex-tab-name.sh: the PR lookup isn't cached"
  failures=$((failures + 1))
fi
add_pr acme/dashboard 8
pr_details chore/loading 'feat: loading state (PROD-9500)'
run_tab_hook "$primary"
expect_tab 'PROD-9500 dashboard#8 Slow deletes'
printf 'my name' > "$tab/label"
run_tab_hook "$primary"
expect_tab 'my name'

new_tab 'Window 3f256aa5'
add_title 'Bump hashes'
add_pr acme/platform 9
pr_details chore/sha-256 'fix: use SHA-256'
run_tab_hook "$primary"
expect_tab 'platform#9 Bump hashes'
pr_details chore/sha-256 'fix: use SHA-256 (PROD-9512)'
run_tab_hook "$primary"
expect_tab 'PROD-9512 platform#9 Bump hashes'

new_tab 'Window 3f256aa5'
echo '{"aiTitle":"Reordered keys","type":"ai-title"}' >> "$tab/transcript.jsonl"
run_tab_hook "$primary"
expect_tab 'repo Reordered keys'

new_tab 'Window 3f256aa5'
long_word=$(printf 'x%.0s' {1..122})
add_title "$long_word tail"
run_tab_hook "$primary"
expect_tab "repo $long_word"

new_tab 'Window 3f256aa5'
add_title 'Offline'
add_pr acme/platform 10
run_tab_hook "$primary"
expect_tab 'platform#10 Offline'
pr_details feature/esc-3010-offline 'fix: offline'
run_tab_hook "$primary"
expect_tab 'ESC-3010 platform#10 Offline'

new_tab 'Window 3f256aa5'
add_title 'Cleanup'
git -C "$primary" worktree add -q "$tmp/worktrees/esc-3011/hp" -b cleanup
run_tab_hook "$tmp/worktrees/esc-3011/hp"
expect_tab 'ESC-3011 repo Cleanup'

new_tab 'Window 3f256aa5'
add_title 'Second pane'
run_tab_hook "$primary" block:second
expect_tab 'Window 3f256aa5'

settings_template="$root/home/.chezmoitemplates/claude-settings.json"
if ! grep -q -- '--agent claude --feature-session-naming=false' "$settings_template"; then
  echo "FAIL claude-settings.json: rex still tells Claude to rename the session"
  failures=$((failures + 1))
fi

if ((failures)); then
  echo "$failures hook test(s) failed"
  exit 1
fi
echo "all hook tests passed"
