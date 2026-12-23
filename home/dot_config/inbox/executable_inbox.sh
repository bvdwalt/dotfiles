#!/usr/bin/env bash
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
    assignedIssues(first:100, filter:{state:{type:{in:["triage","backlog","unstarted","started"]}}}){nodes{...ticket attachments(first:10){nodes{url metadata}}}}
  }
  notifications(first:50){nodes{type readAt createdAt ... on IssueNotification{issue{...ticket}}}}
}
fragment ticket on Issue{
  identifier title url state{name type}
  comments(first:10){nodes{body url createdAt user{id name} reactions{user{id}}}}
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

format='
def pad($n): . + (" " * ($n - length));
def paint: {"!": "1;33", REPLY: "1;31", FIX: "33", MERGE: "32", TEST: "35", REVIEW: "36", WAITING: "2", DRAFT: "2"}[.];
($warnings | split("\n") | map(select(. != "") | {state: "!", key: "", reasons: [], title: ., preview: .})) + .
| (map(.key | length) | max // 0) as $key_width
| (map(.reasons | join(", ") | length) | max // 0) as $reason_width
| .[]
| (if $color == "yes" then "\u001b[\(.state | paint)m\(.state | pad(7))\u001b[0m" else (.state | pad(7)) end) as $tag
| [ "\($tag)  \(.key | pad($key_width))  \(.reasons | join(", ") | pad($reason_width))  \(.title)",
    .open_url, .pr_url // "", .ticket_url // "", .pr_repo // "", (.pr_number // "" | tostring),
    (.preview | @base64) ]
| @tsv'

rows() {
  local color=$1 github_pid linear_pid warnings=
  fetch_github >"$tmp/github.json" 2>/dev/null &
  github_pid=$!
  fetch_linear >"$tmp/linear.json" 2>/dev/null &
  linear_pid=$!
  wait "$github_pid" || {
    echo null >"$tmp/github.json"
    warnings+=$'The GitHub fetch failed, so the list shows Linear only. Run gh auth status.\n'
  }
  wait "$linear_pid" || {
    echo null >"$tmp/linear.json"
    warnings+="The Linear fetch failed, so the list shows GitHub only. Check LINEAR_API_KEY in $linear_env."$'\n'
  }
  jq -n --arg now "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --slurpfile github "$tmp/github.json" --slurpfile linear "$tmp/linear.json" \
    '{github: $github[0], linear: $linear[0], now: $now}' |
    jq -f "$dir/inbox.jq" |
    jq -r --arg color "$color" --arg warnings "$warnings" "$format"
}

browse() {
  local opener=xdg-open
  command -v open >/dev/null && opener=open
  local refresh_seconds=${INBOX_REFRESH_SECONDS:-30}
  local open_url='{2}' pr_url='{3}' ticket_url='{4}' pr_repo='{5}' pr_number='{6}' preview='{7}'
  rows yes | fzf --ansi --no-sort --layout=reverse --with-shell='bash -c' \
    --delimiter='\t' --with-nth=1 \
    --header="enter open | ctrl-p PR | ctrl-l ticket | ctrl-t threads | ctrl-r refresh | auto refresh ${refresh_seconds}s" \
    --preview="printf %s $preview | base64 -d" --preview-window='down,40%,wrap' \
    --bind="enter:execute-silent([ -n $open_url ] && $opener $open_url)" \
    --bind="ctrl-p:execute-silent([ -n $pr_url ] && $opener $pr_url)" \
    --bind="ctrl-l:execute-silent([ -n $ticket_url ] && $opener $ticket_url)" \
    --bind="ctrl-t:execute([ -n $pr_repo ] && $threads $pr_repo $pr_number)" \
    --bind="ctrl-r:reload(bash $self --rows)" \
    --bind="load:reload-sync(sleep $refresh_seconds; bash $self --rows)"
}

usage() {
  cat <<'EOF'
Usage: inbox.sh [--plain | --rows]
Lists open PRs and Linear tickets, sorted by who has to act next.
  no flag   open the list in fzf
  --plain   print the list
  --rows    print the tab-separated rows that fzf reads
EOF
}

case ${1:-} in
  '') browse ;;
  --plain)
    color=no
    [ -t 1 ] && color=yes
    rows "$color" | cut -f1 ;;
  --rows) rows yes ;;
  -h | --help) usage ;;
  *)
    usage >&2
    exit 2 ;;
esac
