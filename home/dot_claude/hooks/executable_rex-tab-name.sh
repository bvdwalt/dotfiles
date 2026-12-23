#!/usr/bin/env bash
[[ -n ${REX_BLOCK:-} ]] && command -v rex >/dev/null || exit 0

input=$(cat)
transcript=$(jq -r '.transcript_path // empty' <<<"$input")
cwd=$(jq -r '.cwd // empty' <<<"$input")
[[ -f $transcript ]] || exit 0

state="${XDG_STATE_HOME:-$HOME/.local/state}/rex-tab-name"
mkdir -p "$state" || exit 0

window=$(rex block inspect "$REX_BLOCK" -s "$REX_BLOCK" --json 2>/dev/null | jq -r '.block.window_id // empty')
[[ -n $window ]] || exit 0
info=$(rex window inspect "$window" -s "$REX_BLOCK" --json 2>/dev/null) || exit 0
first_pane=$(jq -r '.layers[0].layout | until(.split == null; .split.before) | .block_id' <<<"$info")
[[ $first_pane == "$REX_BLOCK" ]] || exit 0

label=$(jq -r '.label' <<<"$info")
last_label_file="$state/${window#window:}"
is_default_label() { [[ $label =~ ^Window\ [0-9a-f]{8}$ ]]; }
is_our_label() { [[ $label == "$(cat "$last_label_file" 2>/dev/null)" ]]; }
is_default_label || is_our_label || exit 0

last_record() {
  grep -F "\"$1\"" "$transcript" | jq -c --arg type "$1" 'select(.type == $type)' | tail -1
}

first_ticket() { grep -vE '^(SHA|AES|RSA|CVE|ISO|RFC)-' | head -1; }

ticket_in_branch() {
  grep -oiE '(^|/)[a-z]{2,6}-[0-9]{3,}(-|/|$)' <<<"$1" | tr -d / | sed 's/-$//' | tr '[:lower:]' '[:upper:]' | first_ticket
}

ticket_in_title() {
  grep -oE '\b[A-Z]{2,6}-[0-9]{3,}\b' <<<"$1" | first_ticket
}

ticket_for_pr() {
  local repo=$1 number=$2 cache="$state/pr-${1//\//-}-$2" details ticket
  if [[ ! -f $cache ]]; then
    details=$(gh pr view "$number" -R "$repo" --json headRefName,title 2>/dev/null) || return 0
    ticket=$(ticket_in_branch "$(jq -r '.headRefName' <<<"$details")")
    [[ -n $ticket ]] || ticket=$(ticket_in_title "$(jq -r '.title' <<<"$details")")
    [[ -n $ticket ]] || return 0
    printf '%s' "$ticket" > "$cache"
  fi
  cat "$cache"
}

pr=$(last_record pr-link)
if [[ -n $pr ]]; then
  repo=$(jq -r '.prRepository' <<<"$pr")
  number=$(jq -r '.prNumber' <<<"$pr")
  ticket=$(ticket_for_pr "$repo" "$number")
  place="${repo##*/}#$number"
else
  ticket=""
  [[ $cwd == */worktrees/* ]] && ticket=$(ticket_in_branch "${cwd##*/worktrees/}")
  [[ -n $ticket ]] || ticket=$(ticket_in_branch "$(git -C "$cwd" branch --show-current 2>/dev/null)")
  place=$(git -C "$cwd" remote get-url origin 2>/dev/null || git -C "$cwd" rev-parse --show-toplevel 2>/dev/null)
  place=$(basename "$place" .git)
fi

title=$(last_record custom-title | jq -r '.customTitle // empty')
[[ -n $title ]] || title=$(last_record ai-title | jq -r '.aiTitle // empty')

rex_label_max=128
name=$(printf '%s %s %s' "$ticket" "$place" "$title" | tr -s '[:space:]' ' ' | sed 's/^ //' |
  jq -Rrs --argjson max "$rex_label_max" '.[:$max] | sub("\\s+$"; "")')
[[ -n $name && $name != "$label" ]] || exit 0
rex window rename "$window" "$name" -s "$REX_BLOCK" >/dev/null 2>&1 && printf '%s' "$name" > "$last_label_file"
exit 0
