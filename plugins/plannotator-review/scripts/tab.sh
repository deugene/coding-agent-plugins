#!/usr/bin/env bash
# Runs in the terminal of a review, around plannotator-tui.
#   tab.sh <the review's folder> <title> <command...>
MASK=$(umask) # lib.sh sets another
# shellcheck source=lib.sh
. "${BASH_SOURCE[0]%/*}/lib.sh"
DIR="$1" TITLE="$2"; shift 2
{ read -r WAITS; read -r OPENER; } < <(jq -r '.waits, .pid' "$DIR/request.json" 2>/dev/null)
[ -n "$OPENER" ] && HC=$(find_tool hc) || exit 1
echo $$ 2>/dev/null >"$DIR/tab"
for v in "${!HERDR_@}" "${!REX_@}" "${!PLANNOTATOR_TUI_@}"; do # some of them send the comments elsewhere
  case "$v" in PLANNOTATOR_TUI_CONFIG | PLANNOTATOR_TUI_THEME) ;; *) unset "$v" ;; esac
done
# With it, a lost terminal would come back with plannotator-tui alone, whose comments reach nobody
unset OSC7577_TOKEN

nobody() { over || { { [ "$WAITS" = true ] || [ ! -e "$DIR/shown" ]; } && ! kill -0 "$OPENER" 2>/dev/null; }; }
clean() {
  [ -z "${WATCH:-}" ] || kill "$WATCH" 2>/dev/null
  kill -0 "$OPENER" 2>/dev/null || drop "$DIR"
}
trap clean EXIT
trap 'exit 1' HUP INT TERM

# Herdr announces a review only if it reports itself after its tab is there. Without a parent, this label is the tab's
until [ -n "$(within $((SECONDS + 3)) "$HC" get "$HC_TERMINAL_ID" --json 2>/dev/null | jq -r '.labels.where // empty')" ]; do
  ! nobody || exit 1
  sleep 0.2
done
! nobody || exit 1
: >"$DIR/shown"
printf '\033]2;%s\007\033]7501;state=blocked:app=review\033\\' "$TITLE"

(
  while kill -0 $$ 2>/dev/null && ! nobody; do sleep 1; done
  trap '' TERM
  kill -TERM -- -$$ # plannotator-tui is in the process group of this terminal
) </dev/null >/dev/null 2>&1 &
WATCH=$!
(umask "$MASK"; exec "$@") 2>"$DIR/err" # it can start the user's editor
CODE=$?
echo "$CODE" 2>/dev/null >"$DIR/code"
