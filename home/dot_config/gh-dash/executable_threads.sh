#!/usr/bin/env bash
# Unresolved review threads on a PR, flagging the ones where someone else spoke last.
# Usage: threads.sh owner/repo number
set -euo pipefail
repo=$1 n=$2
me=$(gh api user -q .login)
gh api graphql -F o="${repo%/*}" -F r="${repo#*/}" -F n="$n" -f query='
query($o:String!,$r:String!,$n:Int!){repository(owner:$o,name:$r){pullRequest(number:$n){
  url reviewDecision
  reviewThreads(first:100){nodes{isResolved path line
    comments(first:50){nodes{author{login} body url}}}}}}}' |
jq -r --arg me "$me" '
  .data.repository.pullRequest as $p
  | [$p.reviewThreads.nodes[] | select(.isResolved | not)] as $open
  | "\($p.url)\nreview decision: \($p.reviewDecision // "none")   unresolved threads: \($open | length)\n",
    ($open[]
      | (.comments.nodes | last) as $last
      | (if $last.author.login == $me then "  waiting on reviewer" else ">> NEEDS YOUR REPLY" end)
        + "  \(.path):\(.line // "?")\n  \($last.url)\n"
        + (.comments.nodes | map("    \(.author.login): \(.body | gsub("\r?\n"; " ") | .[0:300])") | join("\n"))
        + "\n")' | less -R
