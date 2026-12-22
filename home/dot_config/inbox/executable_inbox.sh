#!/usr/bin/env bash
# Open PRs and Linear tickets in one list, sorted by who has to act next.
# --plain prints the list without fzf.
set -uo pipefail

dir=$(cd "$(dirname "$0")" && pwd)
self="$dir/$(basename "$0")"
linear_env=${LINEAR_ENV:-$HOME/.config/linear/env}
threads="$HOME/.config/gh-dash/threads.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

github_query='
query{
  viewer{login}
  mine: search(query:"is:open is:pr author:@me archived:false", type:ISSUE, first:50){nodes{...pr}}
  review: search(query:"is:open is:pr user-review-requested:@me archived:false", type:ISSUE, first:50){nodes{...pr}}
}
fragment pr on PullRequest{
  url number title isDraft reviewDecision mergeable
  repository{nameWithOwner}
  author{login __typename}
  commits(last:1){nodes{commit{statusCheckRollup{state}}}}
  reviewThreads(first:50){nodes{isResolved comments(last:1){nodes{author{login} body url}}}}
}'

linear_query='
query{
  viewer{
    id
    assignedIssues(first:100, filter:{state:{type:{in:["triage","backlog","unstarted","started"]}}}){nodes{...ticket attachments(first:10){nodes{url}}}}
  }
  notifications(first:50){nodes{type readAt createdAt ... on IssueNotification{issue{...ticket}}}}
}
fragment ticket on Issue{
  identifier title url state{name type}
  comments(last:10){nodes{body url createdAt user{id name} reactions{user{id}}}}
}'

fetch_github() {
  gh api graphql -f query="$github_query" --jq .data
}

fetch_linear() {
  [ -r "$linear_env" ] || return 1
  # shellcheck source=/dev/null
  . "$linear_env"
  # The key goes through a config file descriptor so it stays out of the process list.
  jq -n --arg q "$linear_query" '{query: $q}' |
    curl -fsS https://api.linear.app/graphql -H 'Content-Type: application/json' \
      --config <(printf 'header = "Authorization: %s"\n' "${LINEAR_API_KEY:-}") -d @- |
    jq -e .data
}

# Rows are tab separated: display text, URL to open, PR URL, ticket URL, PR repo, PR number, base64 preview.
format='
def pad($n): . + (" " * ($n - length));
def paint: {REPLY: "1;31", FIX: "33", MERGE: "32", REVIEW: "36", WAITING: "2", DRAFT: "2"}[.];
(map(.key | length) | max // 0) as $key_width
| (map(.reasons | join(", ") | length) | max // 0) as $reason_width
| .[]
| (if $color == "yes" then "\u001b[\(.state | paint)m\(.state | pad(7))\u001b[0m" else (.state | pad(7)) end) as $tag
| [ "\($tag)  \(.key | pad($key_width))  \(.reasons | join(", ") | pad($reason_width))  \(.title)",
    .open_url, .pr_url // "", .ticket_url // "", .pr_repo // "", (.pr_number // "" | tostring),
    (.preview | @base64) ]
| @tsv'

warn_row() {
  printf '!        %s\t\t\t\t\t\t\n' "$1"
}

rows() {
  local color=$1 github_pid linear_pid
  fetch_github >"$tmp/github.json" 2>/dev/null &
  github_pid=$!
  fetch_linear >"$tmp/linear.json" 2>/dev/null &
  linear_pid=$!
  wait "$github_pid" || {
    echo null >"$tmp/github.json"
    warn_row "The GitHub fetch failed, so the list shows Linear only. Run gh auth status."
  }
  wait "$linear_pid" || {
    echo null >"$tmp/linear.json"
    warn_row "The Linear fetch failed, so the list shows GitHub only. Check LINEAR_API_KEY in $linear_env."
  }
  jq -n --arg now "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --slurpfile github "$tmp/github.json" --slurpfile linear "$tmp/linear.json" \
    '{github: $github[0], linear: $linear[0], now: $now}' |
    jq -f "$dir/inbox.jq" |
    jq -r --arg color "$color" "$format"
}

browse() {
  local opener=xdg-open
  command -v open >/dev/null && opener=open
  # fzf runs the bindings with $SHELL, and the snippets below are POSIX sh.
  rows yes | SHELL=$(command -v bash) fzf --ansi --no-sort --layout=reverse \
    --delimiter='\t' --with-nth=1 \
    --header='enter open | ctrl-p PR | ctrl-l ticket | ctrl-t threads | ctrl-r refresh' \
    --preview='printf %s {7} | base64 -d' --preview-window='down,40%,wrap' \
    --bind="enter:execute-silent([ -n {2} ] && $opener {2})" \
    --bind="ctrl-p:execute-silent([ -n {3} ] && $opener {3})" \
    --bind="ctrl-l:execute-silent([ -n {4} ] && $opener {4})" \
    --bind="ctrl-t:execute([ -n {5} ] && $threads {5} {6})" \
    --bind="ctrl-r:reload(bash $self --rows)"
}

case ${1:-} in
  --plain)
    color=no
    [ -t 1 ] && color=yes
    rows "$color" | cut -f1 ;;
  --rows) rows yes ;;
  *) browse ;;
esac
