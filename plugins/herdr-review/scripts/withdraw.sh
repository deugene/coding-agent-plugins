#!/usr/bin/env bash
# Interrupt hook: whatever this session still waits for is over. The waiting script says so itself when it is ended; this is for
# one that could not.
# shellcheck source=lib.sh
. "${BASH_SOURCE[0]%/*}/lib.sh"
SESSION=$(jq -r '.session_id // empty' 2>/dev/null) || exit 0
[ -n "$SESSION" ] && [ -d "$STATE" ] && find_hc || exit 0
for d in "$STATE"/*/; do
  DIR="${d%/}" ID="${DIR##*/}"
  [ ! -e "$DIR/answer.json" ] && [ "$(jq -r 'select(.waits) | .session' "$DIR/request.json" 2>/dev/null)" = "$SESSION" ] || continue
  give_up "Claude was interrupted"
done
exit 0
