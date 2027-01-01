#!/bin/sh
# Focus the Rex tab whose label names the row's pull request, or else its ticket.
# sitrep before 0.8 does not set SITREP_KEY, so build it from the repository and number.
key=${SITREP_KEY:-${SITREP_NUMBER:+${SITREP_REPO##*/}#$SITREP_NUMBER}}

for wanted in "$key" "$SITREP_TICKET_KEY"; do
  [ -n "$wanted" ] || continue
  for session in $(rex ls -q --short=false); do
    window=$(rex window ls -s "$session" --json |
      jq -r --arg wanted "$wanted" \
        'first(.windows[] | select((.label // "") | split(" ") | index($wanted)) | .window_id) // empty')
    if [ -n "$window" ]; then
      # rex focus alone does not bring another session to the front, so ask the app to show it.
      app=$(rex client ls --json | jq -r 'first(.clients[] | select(.info.kind == "app" and .principal.transport == "unix") | .client_id) // empty')
      if [ -n "$app" ]; then
        exec rex -C "$app" "do" session.select session_id="$session" window_id="$window" >/dev/null
      fi
      exec rex focus -s "$session" "$window"
    fi
  done
done

echo "no Rex tab for ${key:-$SITREP_TICKET_KEY}" >&2
exit 1
