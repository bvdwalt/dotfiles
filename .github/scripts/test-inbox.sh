#!/usr/bin/env bash
set -uo pipefail

root=$(cd "$(dirname "$0")/../.." && pwd)
filter="$root/home/dot_config/inbox/inbox.jq"

cases='
def ci($state): {commits: {nodes: [{commit: {statusCheckRollup: {state: $state}}}]}};
def pr($n; $overrides):
  { url: "https://github.com/acme/app/pull/\($n)", number: $n, title: "pr \($n)",
    isDraft: false, reviewDecision: "REVIEW_REQUIRED", mergeable: "MERGEABLE",
    repository: {nameWithOwner: "acme/app"}, author: {login: "me", __typename: "User"},
    reviewThreads: {nodes: []} } * ci("SUCCESS") * $overrides;
def pr($n): pr($n; {});
def thread($login): {isResolved: false, comments: {nodes: [{author: {login: $login}, body: "text", url: "https://github.com/acme/app/pull/1#r1"}]}};
def threads($threads): {reviewThreads: {nodes: $threads}};

def ticket($id; $overrides):
  { identifier: $id, title: "ticket \($id)", url: "https://linear.app/acme/issue/\($id)",
    state: {name: "In Progress", type: "started"},
    attachments: {nodes: []}, comments: {nodes: []} } * $overrides;
def ticket($id): ticket($id; {});
def attached($numbers): {attachments: {nodes: [[$numbers] | flatten[] | {url: "https://github.com/acme/app/pull/\(.)"}]}};
def merged($n): {url: "https://github.com/acme/app/pull/\($n)", metadata: {status: "merged"}};
def comment($who; $day):
  { body: "text", url: "https://linear.app/acme/issue/T#c\($day)", createdAt: "2026-12-\($day)T09:00:00.000Z",
    user: {id: "u-\($who)", name: $who}, reactions: [] };
def bot_comment($day): comment("bot"; $day) + {user: null};
def comments($comments): {comments: {nodes: $comments}};
def notification($type; $day; $issue): {type: $type, readAt: null, createdAt: "2026-12-\($day)T09:00:00.000Z", issue: $issue};

def input($mine; $review; $assigned; $notifications):
  { now: "2026-12-22T12:00:00Z",
    github: {viewer: {login: "me"}, mine: {nodes: $mine}, review: {nodes: $review}},
    linear: {viewer: {id: "u-me", assignedIssues: {nodes: $assigned}}, notifications: {nodes: $notifications}} };
def prs($mine): input($mine; []; []; []);
def tickets($assigned): input([]; []; $assigned; []);
def notifications($notifications): input([]; []; []; $notifications);
def case($name; $input; $want): {name: $name, input: $input, want: $want};

case("a reviewer spoke last on an open thread";
  prs([pr(1; threads([thread("alice"), thread("alice") + {isResolved: true}]) * ci("FAILURE"))]);
  ["REPLY app#1: 1 thread, CI failing"]),
case("I spoke last on an open thread";
  prs([pr(1; threads([thread("me")]))]);
  ["WAITING app#1: waiting on review"]),
case("changes requested";
  prs([pr(1; {reviewDecision: "CHANGES_REQUESTED"})]);
  ["FIX app#1: changes requested"]),
case("approved";
  prs([pr(1; {reviewDecision: "APPROVED"})]);
  ["MERGE app#1: approved"]),
case("approved with conflicts";
  prs([pr(1; {reviewDecision: "APPROVED", mergeable: "CONFLICTING"})]);
  ["FIX app#1: conflicts, approved"]),
case("CI still running";
  prs([pr(1; ci("PENDING"))]);
  ["WAITING app#1: CI running"]),
case("a draft ignores red CI and conflicts";
  prs([pr(1; {isDraft: true, mergeable: "CONFLICTING"} * ci("FAILURE"))]);
  ["DRAFT app#1: draft"]),
case("a draft with unanswered bot threads";
  prs([pr(1; {isDraft: true} * threads([thread("review-bot"), thread("review-bot")]))]);
  ["REPLY app#1: 2 threads, draft"]),
case("review requested, but not by a bot";
  input([]; [pr(1; {author: {login: "alice"}}), pr(2; {author: {login: "dependabot", __typename: "Bot"}})]; []; []);
  ["REVIEW app#1: review requested by alice"]),
case("rows sort by state";
  input([pr(1), pr(2; {isDraft: true}), pr(3; {reviewDecision: "APPROVED"}), pr(4; {reviewDecision: "CHANGES_REQUESTED"}), pr(5; threads([thread("alice")]))];
        [pr(6; {author: {login: "alice"}})]; []; []);
  ["REPLY app#5: 1 thread", "FIX app#4: changes requested", "MERGE app#3: approved",
   "REVIEW app#6: review requested by alice", "WAITING app#1: waiting on review", "DRAFT app#2: draft"]),

case("a ticket and its PR share a row";
  input([pr(1; {mergeable: "CONFLICTING"})]; [];
        [ticket("T-1"; attached(1) * comments([comment("bob"; "20"), comment("me"; "21")]))]; []);
  ["FIX T-1: conflicts"]),
case("a ticket with two PRs gets a row for each";
  input([pr(1; {isDraft: true}), pr(2; {reviewDecision: "APPROVED"})]; []; [ticket("T-1"; attached([1, 2]))]; []);
  ["MERGE T-1: app#2 approved", "DRAFT T-1: app#1 draft"]),
case("a ticket comment shows on each of its PR rows";
  input([pr(2), pr(1; {isDraft: true})]; []; [ticket("T-1"; attached([1, 2]) * comments([comment("bob"; "20")]))]; []);
  ["REPLY T-1: comment from bob, app#1 draft", "REPLY T-1: comment from bob, app#2 waiting on review"]),
case("a bot comment after a human comment";
  tickets([ticket("T-1"; comments([comment("bob"; "20"), bot_comment("21")]))]);
  ["REPLY T-1: comment from bob"]),
case("my reaction on the last comment";
  tickets([ticket("T-1"; comments([comment("bob"; "20") + {reactions: [{user: {id: "u-zed"}}, {user: {id: "u-me"}}]}]))]);
  ["WAITING T-1: In Progress"]),
case("a QA ticket without comments or a PR";
  tickets([ticket("T-1"; {state: {name: "QA"}})]);
  ["TEST T-1: QA"]),
case("rows sort a QA ticket between approved and review requested";
  input([pr(1; {reviewDecision: "APPROVED"})]; [pr(2; {author: {login: "alice"}})]; [ticket("T-1"; {state: {name: "QA"}})]; []);
  ["MERGE app#1: approved", "TEST T-1: QA", "REVIEW app#2: review requested by alice"]),
case("an in-progress ticket whose only PR is merged";
  tickets([ticket("T-1"; {attachments: {nodes: [merged(1)]}})]);
  ["TEST T-1: In Progress, PR merged"]),
case("a QA ticket whose PR is merged";
  tickets([ticket("T-1"; {state: {name: "QA"}, attachments: {nodes: [merged(1)]}})]);
  ["TEST T-1: QA"]),
case("an in-progress ticket with a merged PR and an open PR";
  input([pr(2)]; []; [ticket("T-1"; {attachments: {nodes: [merged(1), {url: "https://github.com/acme/app/pull/2"}]}})]; []);
  ["WAITING T-1: waiting on review"]),
case("a backlog ticket with an open PR";
  input([pr(1)]; []; [ticket("T-1"; attached(1) * {state: {name: "Backlog", type: "backlog"}})]; []);
  ["WAITING T-1: waiting on review, ticket in Backlog"]),
case("a todo ticket without a PR";
  tickets([ticket("T-1"; {state: {name: "Todo", type: "unstarted"}})]);
  []),

case("a mention on a ticket that is not mine, notified twice";
  notifications([ticket("T-9"; comments([comment("carol"; "19")])) as $issue
    | notification("issueCommentMention"; "19"; $issue), notification("issueNewComment"; "19"; $issue)]);
  ["REPLY T-9: comment from carol"]),
case("a reply notification that I already answered";
  notifications([notification("issueNewComment"; "20"; ticket("T-9"; comments([comment("carol"; "20"), comment("me"; "21")])))]);
  []),
case("status changes, old and read notifications";
  notifications([ticket("T-9"; comments([comment("carol"; "19")])) as $issue
    | notification("issueStatusChanged"; "21"; $issue),
      notification("issueNewComment"; "01"; $issue),
      notification("issueNewComment"; "21"; $issue) + {readAt: "2026-12-21T10:00:00.000Z"},
      {type: "projectUpdateCreated", readAt: null, createdAt: "2026-12-21T09:00:00.000Z"}]);
  []),
case("a notification on a ticket that is already listed";
  (ticket("T-1"; comments([comment("bob"; "20")])) as $issue
    | input([]; []; [$issue]; [notification("issueNewComment"; "20"; $issue)]));
  ["REPLY T-1: comment from bob"]),

case("Linear is unavailable";
  prs([pr(1; {reviewDecision: "APPROVED"})]) + {linear: null};
  ["MERGE app#1: approved"]),
case("GitHub is unavailable";
  tickets([ticket("T-1"; attached(1) * comments([comment("bob"; "20")]))]) + {github: null};
  ["REPLY T-1: comment from bob"])
'

case_lines=$(jq -nc "$cases") || exit 1

failures=0
while IFS= read -r line; do
  name=$(jq -r .name <<<"$line")
  want=$(jq -r '.want[]' <<<"$line")
  got=$(jq .input <<<"$line" | jq -f "$filter" | jq -r '.[] | "\(.state) \(.key): \(.reasons | join(", "))"')
  if [ "$got" = "$want" ]; then
    echo "ok   $name"
  else
    echo "FAIL $name"
    diff <(echo "$want") <(echo "$got")
    failures=$((failures + 1))
  fi
done <<<"$case_lines"

exit $((failures > 0))
