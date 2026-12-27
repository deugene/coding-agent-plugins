# shellcheck shell=bash
# Sourced by the other scripts: opens a review in plannotator-tui in a tab of Herdr, and waits for its end. For bash 3.2 and later.
#
# A review is a folder that only the user can read, <state>/plannotator-reviews/<id>/:
#   request.json   the process that opened it, whether that waits for the end, and Claude's terminal with the process in it
#   tab            the process of tab.sh
#   shown          the tab is there
#   err, code      what plannotator-tui printed on stderr, and its exit code
#   result.json    its decision
# A folder that is gone says that nobody waits any more. The hook that waits removes it; tab.sh does when nobody waits, or the hook is gone.

LIMIT=13 # seconds from the start until a review is open: with what follows, the prompt appears within 15
CLOSED="closed without a decision; no comments were sent"
# shellcheck disable=SC2034 # what sources this uses it
NO_JQ='{"systemMessage":"Not reviewed in plannotator-tui: jq failed or is not installed"}'
REASON="" OUTCOME="" TEXT="" DIR="" COPY=""
umask 077
unset CDPATH # with it, cd prints where it went, and may go elsewhere
STATE="${XDG_STATE_HOME:-$HOME/.local/state}/plannotator-reviews"
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

find_tool() { # Herdr installs hc in ~/.local/bin, which a container may not have on its search path
  local p
  for p in "$(type -P "$1")" "$HOME/.local/bin/$1" "/opt/homebrew/bin/$1" "/usr/local/bin/$1" \
    "$HOME/.local/share/mise/shims/$1" "$HOME/.nix-profile/bin/$1" "$HOME/.cargo/bin/$1"; do
    case "$p" in /*) [ -x "$p" ] && { echo "$p"; return; } ;; esac
  done
  return 1
}
within() { # within <time, as in SECONDS> <command...>: its exit code, or 124 if it still runs then; there is no `timeout` on macOS
  local limit="$1" pid; shift
  "$@" & pid=$!
  while kill -0 "$pid" 2>/dev/null; do
    [ "$SECONDS" -lt "$limit" ] || { kill -9 "$pid"; wait "$pid"; return 124; } 2>/dev/null
    sleep 0.1
  done
  wait "$pid"
}
parent() { # ps is missing from slim images, /proc from macOS
  if [ -r "/proc/$1/status" ]; then sed -n 's/^PPid:[[:space:]]*//p' "/proc/$1/status" 2>/dev/null; else ps -o ppid= -p "$1" 2>/dev/null | tr -d ' '; fi
}
moved() { local now; now=$(parent $$); [ -n "$now" ] && [ "$now" != "$UP" ]; } # whether this process surely has another parent than Claude
one_line() { jq -Rrs 'gsub("[[:cntrl:]]+"; " ") | .[0:'"${1:-300}"'] | sub("^ +"; "") | sub(" +$"; "")'; } # also keeps escape sequences out of the terminal

can_review() { # whether a review can open at all; REASON says why not
  local own where
  UP=$PPID # Claude, as hooks.json starts the hooks without a shell. Noted now: after its end there is another parent
  DEADLINE=$((SECONDS + LIMIT))
  trap leave EXIT
  trap 'exit 1' HUP INT TERM
  command -v jq >/dev/null 2>&1 || { REASON="jq is not installed"; return 1; }
  [ -n "${HC_TERMINAL_ID:-}" ] || { REASON="Claude does not run in a Herdr terminal"; return 1; }
  HC=$(find_tool hc) || { REASON="hc was not found"; return 1; }
  TUI=$(find_tool plannotator-tui) || { REASON="plannotator-tui was not found"; return 1; }
  own=$(within "$DEADLINE" "$HC" get "$HC_TERMINAL_ID" --json 2>/dev/null) || { REASON="hc does not know Claude's terminal $HC_TERMINAL_ID, or does not answer"; return 1; }
  { read -r where; read -r SPACE; read -r AGENT; read -r REPORTED; } < <(jq -r '.labels.where // "", .labels["herdr.space"] // "", .foreground.pid // "", .reported == true' <<<"$own" 2>/dev/null)
  # The window puts these labels on the terminals that it shows
  [ -n "$where" ] || { REASON="no Herdr window is connected"; return 1; }
  [ -n "$SPACE" ] || { REASON="Claude's terminal is in no space of Herdr"; return 1; }
  if ! mkdir -p "$STATE" || ! chmod 700 "$STATE"; then REASON="cannot write to $STATE"; return 1; fi 2>/dev/null
}
check_document() {
  [ -f "$1" ] || { REASON="file not found"; return 1; }
  [ -r "$1" ] || { REASON="the file cannot be read"; return 1; }
  [ -s "$1" ] || { REASON="the file is empty"; return 1; }
}

drop() { mv "$1" "$1.gone" 2>/dev/null && rm -rf "$1.gone"; } # at once: the other side may still write into it
close_review() { [ -z "$DIR" ] || drop "$DIR"; DIR=""; }
leave() { # however this script ends, what it still waits for ends with it
  trap '' HUP INT TERM
  [ -z "$COPY" ] || rm -f "$COPY"
  close_review
}
stop_tab() { (within $((SECONDS + 10)) "$HC" kill "$TAB" &) >/dev/null 2>&1; }
leftovers() { # reviews older than a day that nobody has open. A hook can wait for 4 days, and Claude read long comments after that
  local d pid
  find "$STATE" -mindepth 1 -maxdepth 1 -type f -mmin +10080 -exec rm -f {} + 2>/dev/null
  find "$STATE" -mindepth 1 -maxdepth 1 -type d -mmin +1440 2>/dev/null | while IFS= read -r d; do
    for pid in "$(jq -r '.pid // ""' "$d/request.json" 2>/dev/null)" "$(cat "$d/tab" 2>/dev/null)"; do
      [ -z "$pid" ] || ! kill -0 "$pid" 2>/dev/null || continue 2
    done
    rm -rf "$d"
  done
}

# new_review <waits: true|false>: its folder, in DIR
new_review() {
  leftovers
  DIR="$STATE/$(date +%s)-$$-$RANDOM"
  mkdir "$DIR" 2>/dev/null && jq -nc --argjson waits "$1" --argjson pid "$$" --arg terminal "$HC_TERMINAL_ID" \
    --arg agent "$AGENT" '{waits: $waits, pid: $pid, terminal: $terminal, agent: $agent}' >"$DIR/request.json" ||
    { close_review; REASON="cannot write to $STATE"; return 2; }
}
# open_tab <title> <folder> <command...>: starts it in a tab, and comes back once that is there. 2: no other review can open either
open_tab() {
  local title name cwd="$2" v env=(); title=$(printf '%s' "$1" | one_line 70); shift 2
  name=$(jq -nr --arg t "$title" --arg n "$RANDOM" '$t | sub("^Review: "; "") | ascii_downcase | gsub("[^a-z0-9]+"; "-") | .[0:18]
    | ltrimstr("-") | rtrimstr("-") | ["review", (select(. != "")), $n] | join("-")') # Herdr's notification shows it
  # The program gets the environment of Herdr's core, not this one
  for v in HOME PATH LANG LC_ALL EDITOR VISUAL XDG_CONFIG_HOME XDG_DATA_HOME XDG_STATE_HOME XDG_CACHE_HOME "${!PLANNOTATOR_@}"; do
    [ -z "${!v+x}" ] || env+=("$v=${!v}")
  done
  if ! within "$DEADLINE" "$HC" run --bg --json --rm --no-parent --no-notify --label "herdr.space=$SPACE" --name "$name" --cwd "$cwd" \
    -- /usr/bin/env "${env[@]}" "$BASH" "$HERE/tab.sh" "$DIR" "$title" "$@" >"$DIR/run" 2>&1; then
    REASON="hc could not open a terminal, or did not answer: $(jq -r '.error.message // empty' "$DIR/run" 2>/dev/null | one_line)"; REASON="${REASON%: }"
    close_review; return 2 # if it starts after all, tab.sh ends without the folder. The name can be another review's
  fi
  TAB=$(jq -r '.address // empty' "$DIR/run" 2>/dev/null); TAB="${TAB:-$name}"
  while [ ! -e "$DIR/shown" ]; do
    ! over || { close_review; return 2; }
    [ "$SECONDS" -lt "$DEADLINE" ] || { REASON="Herdr did not open a tab in time (is a Herdr window open?)"; stop_tab; close_review; return 2; }
    sleep 0.1
  done
}
over() { if [ ! -d "$DIR" ]; then REASON="Claude stopped waiting for the review"; else return 1; fi; }
why_ended() { # REASON, from its exit code, which is 129 if its terminal went; the usage can follow the first line of an error
  local code; code=$(cat "$DIR/code")
  [ "$code" -eq 0 ] || [ "$code" -eq 129 ] || { REASON=$(grep -m 1 . "$DIR/err" | one_line); REASON="${REASON:-plannotator-tui ended with exit code $code}"; return; }
  REASON="$CLOSED"
}

# wait_end: until the review has a result or cannot get one, however long that takes. OUTCOME is annotated or approved, with TEXT: 0. Else 1 with a
# REASON, or 2 if Claude has stopped waiting, for this review and any other
# shellcheck disable=SC2034 # what sources this uses TEXT
wait_end() {
  local next=0 tab gone
  OUTCOME="" TEXT="" REASON=""
  tab=$(cat "$DIR/tab" 2>/dev/null)
  while [ ! -e "$DIR/result.json" ]; do
    gone=""; kill -0 "$tab" 2>/dev/null || gone=1 # before the files are looked at: tab.sh writes them, then ends
    ! over || return 2
    REASON="Claude has ended"
    kill -0 "$UP" 2>/dev/null || return 2
    [ ! -s "$DIR/code" ] || [ -e "$DIR/result.json" ] || { why_ended; return 1; }
    [ -z "$gone" ] || [ -e "$DIR/result.json" ] || { stop_tab; REASON="$CLOSED"; return 1; } # Herdr starts a shell in place of a killed program
    if [ "$SECONDS" -ge "$next" ]; then # the parent of a killed Claude may not have taken note yet: then kill -0 still finds it
      ! moved || return 2
      next=$((SECONDS + 9))
    fi
    sleep 0.5
  done
  OUTCOME=$(jq -r '.decision // empty' "$DIR/result.json" 2>/dev/null)
  TEXT=$(jq -r '.feedback // empty' "$DIR/result.json" 2>/dev/null)
  case "$OUTCOME" in
    annotated | approved) ;;
    dismissed) REASON="$CLOSED"; return 1 ;;
    *) REASON="plannotator-tui gave no usable answer"; return 1 ;;
  esac
}
wait_drawn() { # until plannotator-tui has drawn: only then is it sure not to refuse, and a large diff takes it a while
  local end=$((SECONDS + 60)) screen rc
  while :; do
    screen=$(within $((SECONDS + 6)) "$HC" read "$TAB" --lines 0 2>/dev/null); rc=$?
    [ ! -s "$DIR/code" ] || { why_ended; return 1; }
    [ "$rc" != 3 ] && ! over || { REASON="$CLOSED"; return 1; }
    case "$screen" in *[![:space:]]*) return ;; esac
    [ "$SECONDS" -lt "$end" ] || { stop_tab; REASON="plannotator-tui showed nothing within 60 seconds"; return 1; }
    sleep 0.2
  done
}
# review <file> <title>: shows a document and waits for the end of its review. As wait_end
review() {
  local rc
  check_document "$1" || return 1
  new_review true || return
  open_tab "$2" "$(dirname "$1")" "$TUI" --gate --json --result-file "$DIR/result.json" "$1" || return
  wait_end; rc=$?
  close_review
  DEADLINE=$((SECONDS + LIMIT)) # for the next one
  return "$rc"
}

to_file() { # keeps a text that is too long to pass on, for a week, and prints where
  local file; file="$STATE/comments-$(date +%s)-$$.md"
  printf '%s\n' "$1" >"$file" && echo "$file"
}
long_answer() { # for more than Claude Code shows of a hook's output, also a file, which it names
  local file
  [ "${#1}" -gt 40000 ] || return # Claude Code cuts at about 50,000; reading the file can ask the user for permission
  file=$(to_file "$1") && echo "This message may be cut short. All comments are in $file: read that file first."
}
approval_notes() { # what Claude gets beside the prompt
  local file
  echo "The user approved in plannotator-tui and left notes. Take them into account; they ask for no new review."
  # Claude Code cuts at 10,000 characters
  if [ "${#1}" -gt 9000 ] && file=$(to_file "$1"); then echo "The notes are in $file: read that file before you go on."; else printf '\n%s\n' "$1"; fi
}
