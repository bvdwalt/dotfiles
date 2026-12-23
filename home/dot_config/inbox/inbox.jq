def rank: {REPLY: 0, FIX: 1, MERGE: 2, TEST: 3, REVIEW: 4, WAITING: 5, DRAFT: 6}[.];
def epoch: sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601;
def oneline: gsub("\\s+"; " ") | .[0:300];
def ci: .commits.nodes[0].commit.statusCheckRollup.state;
def pr_key: "\(.repository.nameWithOwner | split("/")[1])#\(.number)";

(.github // {}) as $gh
| (.linear // {}) as $lin
| $gh.viewer.login as $login
| $lin.viewer.id as $uid
| (.now | epoch) as $now
| (14 * 86400) as $notification_window
| ["issueCommentMention", "issueMention", "issueNewComment"] as $reply_notifications

| def unanswered_threads:
    [ .reviewThreads.nodes[] | select(.isResolved | not) | .comments.nodes[-1]
      | select(. != null and .author.login != $login) ];

  def pr_signals:
    unanswered_threads as $owed
    | [ ( select($owed | length > 0)
          | { state: "REPLY",
              reason: "\($owed | length) thread\(if ($owed | length) == 1 then "" else "s" end)",
              url: $owed[0].url,
              quote: "\($owed[0].author.login): \($owed[0].body | oneline)" } ),
        ( select(.isDraft | not)
          | (select(.reviewDecision == "CHANGES_REQUESTED") | {state: "FIX", reason: "changes requested", url}),
            (select(ci == "FAILURE" or ci == "ERROR") | {state: "FIX", reason: "CI failing", url}),
            (select(.mergeable == "CONFLICTING") | {state: "FIX", reason: "conflicts", url}),
            (select(.reviewDecision == "APPROVED") | {state: "MERGE", reason: "approved", url}) ),
        ( select(.isDraft) | {state: "DRAFT", reason: "draft", url} )
      ] as $signals
    | if ($signals | length) > 0 then $signals
      else [{state: "WAITING", reason: (if ci == "PENDING" then "CI running" else "waiting on review" end), url}]
      end;

  def acknowledged_by_me: any(.reactions[]; .user.id == $uid);

  # Linear comments from bots have a null user.
  def ticket_signals:
    [.comments.nodes | sort_by(.createdAt)[] | select(.user != null)] | last
    | select(. != null and .user.id != $uid and (acknowledged_by_me | not))
    | {state: "REPLY", reason: "comment from \(.user.name)", url, quote: "\(.user.name): \(.body | oneline)"};

  def row($key; $title; $signals; $pr; $ticket):
    ($signals | sort_by(.state | rank)) as $s
    | { state: $s[0].state,
        key: $key,
        title: $title,
        reasons: [$s[].reason],
        open_url: $s[0].url,
        pr_url: $pr.url,
        pr_repo: $pr.repository.nameWithOwner,
        pr_number: $pr.number,
        ticket_url: $ticket.url,
        preview: (
          [ ($ticket | values | "\(.identifier)  \(.state.name)\n\(.title)\n\(.url)"),
            ($pr | values
              | "\(pr_key)  \(.title)\nreview: \(.reviewDecision // "none")  CI: \(ci // "none")  merge: \(.mergeable)\n\(.url)"),
            ($s[] | .quote | values) ]
          | join("\n\n")) };

  ($gh.mine.nodes // []) as $mine
  | ($lin.viewer.assignedIssues.nodes // []) as $assigned
  | [$assigned[].attachments.nodes[].url] as $claimed
  | [ ($lin.notifications.nodes // [])[]
      | select(.readAt == null and .issue != null
               and (.type | IN($reply_notifications[]))
               and ($now - (.createdAt | epoch)) <= $notification_window)
      | .issue
      | select(.identifier as $id | all($assigned[]; .identifier != $id)) ]
    | unique_by(.identifier) as $nominated

  | [ ( $assigned[] | . as $t
        | [$mine[] | select(.url as $u | any($t.attachments.nodes[]; .url == $u))] as $prs
        | ($t.state.type == "started") as $started
        | select($started or ($prs | length) > 0)
        | (($prs | length) > 1) as $several
        | ($prs[] // null) as $pr
        | ([ticket_signals]
           + [ $pr | values | pr_key as $pr_key | pr_signals[]
               | if $several then .reason = "\($pr_key) \(.reason)" else . end ]) as $signals
        | ( if .state.name == "QA" then {state: "TEST", reason: .state.name, url}
            elif $started and any(.attachments.nodes[]; .metadata.status == "merged")
            then {state: "TEST", reason: "\(.state.name), PR merged", url}
            else {state: "WAITING", reason: .state.name, url} end ) as $unsignalled
        | row(.identifier; .title; (if ($signals | length) > 0 then $signals else [$unsignalled] end); $pr; .)
        | .reasons += (if $started then [] else ["ticket in \($t.state.name)"] end) ),
      ( $nominated[] | [ticket_signals] as $signals | select($signals | length > 0)
        | row(.identifier; .title; $signals; null; .) ),
      ( $mine[] | select(.url as $u | all($claimed[]; . != $u))
        | row(pr_key; .title; pr_signals; .; null) ),
      ( ($gh.review.nodes // [])[] | select(.author.__typename != "Bot")
        | row(pr_key; .title; [{state: "REVIEW", reason: "review requested by \(.author.login)", url}]; .; null) )
    ]
  | sort_by([(.state | rank), .key, .pr_number])
