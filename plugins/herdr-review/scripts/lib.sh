# shellcheck shell=bash
# Sourced by the other scripts: asks the review view in Herdr for a review, and waits for it. For bash 3.2 and later.
#
# A request is a folder that only the user can read, <state>/herdr-reviews/<id>/, and a label review.<id>=<folder> on
# Claude's terminal, which Herdr shows to its window, also from another machine:
#   request.json, document.md   written here, before the label
#   taken/, shown               the view has the request; its tab is open
#   answer.json                 {outcome: comments|none|closed|refused|withdrawn, text, reason}: written once, by the
#                               view, or here when Claude stops waiting. Whoever is first decides
#   got                         the answer was read. The view removes the folder then

LIMIT=900 # KB of a document
WAIT=10   # seconds for the view to open a tab: with the checks before it, the prompt appears within 15
REASON="" OUTCOME="" TEXT="" DIR="" ID=""
umask 077
unset CDPATH # with it, cd prints where it went, and may go elsewhere
STATE="${XDG_STATE_HOME:-$HOME/.local/state}/herdr-reviews"

find_hc() { # Herdr installs hc in ~/.local/bin, which a container may not have on its search path
  local p
  for p in "$(command -v hc 2>/dev/null)" "$HOME/.local/bin/hc" /opt/homebrew/bin/hc /usr/local/bin/hc \
    "$HOME/.local/share/mise/shims/hc" "$HOME/.nix-profile/bin/hc" "$HOME/.cargo/bin/hc"; do
    [ -n "$p" ] && [ -x "$p" ] && { HC="$p"; return; }
  done
  return 1
}
within() { # within <tenths of a second> <command...>: its output, or failure 124; there is no `timeout` on macOS
  local n="$1" pid rc; shift
  "$@" & pid=$!
  while kill -0 "$pid" 2>/dev/null; do
    [ "$n" -gt 0 ] || { kill -9 "$pid" 2>/dev/null; wait "$pid" 2>/dev/null; return 124; }
    n=$((n - 1)); sleep 0.1
  done
  wait "$pid"; rc=$?; return "$rc"
}
began() { # when process $1 began, to tell it from a later one of the same number. The view compares it word for word
  local s
  if [ -r "/proc/$1/stat" ]; then
    s=$(cat "/proc/$1/stat" 2>/dev/null) || return 1
    s="${s##*) }"
    # shellcheck disable=SC2086 # its words
    set -- $s
    echo "${20}"
  else
    LC_ALL=C TZ=UTC ps -o lstart= -p "$1" 2>/dev/null | sed 's/  */ /g; s/^ //; s/ $//'
  fi
}
runs() { # whether process $1, which began at $2, is still there; a ps that fails says nothing
  local now
  kill -0 "$1" 2>/dev/null || return 1
  now=$(began "$1")
  [ -z "$now" ] || [ -z "$2" ] || [ "$now" = "$2" ]
}
parent() { # ps is missing from slim images, /proc from macOS
  if [ -r "/proc/$1/status" ]; then sed -n 's/^PPid:[[:space:]]*//p' "/proc/$1/status" 2>/dev/null; else ps -o ppid= -p "$1" 2>/dev/null | tr -d ' '; fi
}
program() { if [ -r "/proc/$1/comm" ]; then cat "/proc/$1/comm" 2>/dev/null; else ps -o comm= -p "$1" 2>/dev/null; fi; }

can_review() { # whether there is anybody to ask; REASON says why not
  local own
  command -v jq >/dev/null 2>&1 || { REASON="jq is not installed"; return 1; }
  [ -n "${HC_TERMINAL_ID:-}" ] || { REASON="Claude does not run in a Herdr terminal"; return 1; }
  find_hc || { REASON="hc was not found"; return 1; }
  own=$(within 30 "$HC" get "$HC_TERMINAL_ID" --json 2>/dev/null) || { REASON="hc does not know Claude's terminal $HC_TERMINAL_ID, or does not answer"; return 1; }
  # The window puts this label on the terminals that it shows
  [ -n "$(jq -r '.labels.where // empty' <<<"$own" 2>/dev/null)" ] || { REASON="no Herdr window is connected"; return 1; }
  if ! mkdir -p "$STATE" || ! chmod 700 "$STATE"; then REASON="cannot write to $STATE"; return 1; fi
}

leftovers() { # requests older than a day whose process is gone, and plans and long answers of then
  local d pid
  find "$STATE" -mindepth 1 -maxdepth 1 -type f -name 'plan.*' -mmin +1440 -exec rm -f {} + 2>/dev/null
  find "$STATE" -mindepth 1 -maxdepth 1 -type d -mmin +1440 2>/dev/null | while IFS= read -r d; do
    pid=$(jq -r '.pid // empty' "$d/request.json" 2>/dev/null)
    [ -n "$pid" ] && runs "$pid" "$(jq -r .started "$d/request.json")" || rm -rf "$d"
  done
  [ ! -d "$(answers)" ] || find "$(answers)" -type f -mmin +1440 -exec rm -f {} + 2>/dev/null
}
answers() { echo "${CLAUDE_PLUGIN_DATA:-${STATE%/*}/herdr-review}/answers"; }

# request <kind> <waits: true|false> <path> <name> <session> [<root> <base> [<document>]]: 1 with a REASON about this document, 2 with one
# that holds for any other as well. document: a temporary file to show in place of the one at <path>; it is removed
request() {
  local kind="$1" waits="$2" path="$3" name="$4" session="$5" root="${6:-${3%/*}}" base="${7:-}" document="${8:-$3}" size
  if [ "$kind" = doc ]; then
    [ -f "$document" ] || { REASON="file not found"; return 1; }
    [ -r "$document" ] || { REASON="the file cannot be read"; return 1; }
    size=$(wc -c <"$document")
    [ "$size" -gt 0 ] || { REASON="the file is empty"; return 1; }
    [ "$size" -le $((LIMIT * 1024)) ] || { REASON="the file is larger than $LIMIT KB"; return 1; }
  fi
  leftovers
  ID="$(date +%s)-$$-$RANDOM"
  DIR="$STATE/$ID"
  mkdir "$DIR" 2>/dev/null || { REASON="cannot write to $STATE"; return 2; }
  if [ "$kind" = doc ]; then
    if ! cp "$document" "$DIR/document.new" || ! mv "$DIR/document.new" "$DIR/document.md"; then rm -rf "$DIR"; REASON="the file cannot be copied"; return 1; fi
    [ "$document" = "$path" ] || rm -f "$document"
  fi
  if ! jq -nc --arg id "$ID" --arg kind "$kind" --argjson waits "$waits" --argjson pid "$$" --arg started "$(began $$)" --arg session "$session" \
    --arg name "$name" --arg path "$path" --arg root "${root:-/}" --arg base "$base" \
    '{v: 1, id: $id, kind: $kind, waits: $waits, pid: $pid, started: $started, session: $session, name: $name, path: $path, root: $root,
      base: (if $base == "" then null else $base end)}' >"$DIR/request.new" || ! mv "$DIR/request.new" "$DIR/request.json"; then
    rm -rf "$DIR"; REASON="the request could not be written"; return 2
  fi
  # Before the label: from then on somebody may look for an answer
  if [ "$waits" = true ]; then trap 'give_up "Claude was interrupted"; exit 1' HUP INT TERM; guard; else trap 'forget; exit 1' HUP INT TERM; fi
  within 20 "$HC" label "$HC_TERMINAL_ID" "review.$ID=$DIR" >/dev/null 2>&1 || { forget; REASON="hc could not label Claude's terminal"; return 2; }

  local n=$((WAIT * 5))
  while [ ! -e "$DIR/shown" ] && [ ! -e "$DIR/answer.json" ]; do
    [ "$n" -gt 0 ] || break
    n=$((n - 1)); sleep 0.2
  done
  if [ ! -e "$DIR/shown" ] && [ ! -e "$DIR/answer.json" ]; then
    # The label `where` can outlast the window, so this may be the first sign that there is none
    REASON="the review view did not answer (is a Herdr window open?)"
    [ ! -e "$DIR/taken" ] || REASON="the review view did not open a tab in time"
    give_up "$REASON"
    # An answer that was there first counts
    [ "$(jq -r .outcome "$DIR/answer.json" 2>/dev/null)" != withdrawn ] || { [ -e "$DIR/taken" ] || forget; return 2; }
  fi
}
label_off() { within 20 "$HC" label "$HC_TERMINAL_ID" "review.$ID=" >/dev/null 2>&1; }
forget() { [ -z "$DIR" ] || rm -rf "$DIR"; label_off; DIR=""; }
settle() { # settle <folder> <outcome> <reason>: the answer, unless there is one
  local new="$1/withdrawn.$$"
  jq -nc --arg o "$2" --arg r "$3" '{outcome: $o, reason: $r}' >"$new" 2>/dev/null && ln "$new" "$1/answer.json" 2>/dev/null
  rm -f "$new"
}
give_up() { # Claude stops waiting: the view hears why
  trap '' HUP INT TERM
  [ -d "$DIR" ] || return
  settle "$DIR" withdrawn "$1"
  label_off
}

moved() { local now; now=$(parent "$1"); [ -n "$2" ] && [ -n "$now" ] && [ "$now" != "$2" ]; } # whether process $1 surely has another parent than $2

# A killed Claude leaves this script behind, and a killed script its request: a process of its own watches both.
guard() {
  local me=$$ mine up top="" chain now misses=0 turn=0
  mine=$(began $$) up=$(parent $$)
  # Claude Code may start a hook through a shell, which outlives it as well
  chain=$(program "$up"); chain="${chain##*/}"
  case "$chain" in sh | bash | zsh | dash | -sh | -bash | -zsh) top=$(parent "$up") ;; esac
  set -m # a process group of its own: what ends the hook must not end this one with it
  (
    trap '' HUP INT TERM
    while :; do
      # Days may pass: as long as all of them are there, ps is asked only now and then whether they are still the same ones
      turn=$((turn + 1))
      if [ $((turn % 5)) != 0 ] && kill -0 "$me" 2>/dev/null && kill -0 "$up" 2>/dev/null && { [ -z "$top" ] || kill -0 "$top" 2>/dev/null; }; then sleep 1; continue; fi
      # A ps that fails says nothing either: that alone is no end, unless it goes on
      now=$(began "$me")
      if [ -n "$now" ]; then [ "$now" = "$mine" ] || break; misses=0
      else misses=$((misses + 1)); { [ "$misses" -lt 5 ] && kill -0 "$me" 2>/dev/null; } || break; fi
      sleep 1
      if moved "$me" "$up" || { [ -n "$top" ] && moved "$up" "$top"; }; then
        [ "$(began "$me")" = "$mine" ] || break
        give_up "Claude has ended"
        kill -9 "$me" 2>/dev/null
        exit
      fi
    done
    # It has ended by itself, or was killed: then nobody has given up yet
    [ ! -d "$DIR" ] || [ -e "$DIR/answer.json" ] || give_up "Claude has ended"
  ) </dev/null >/dev/null 2>&1 &
  set +m
}

# shellcheck disable=SC2034 # what sources this uses them
wait_answer() { # OUTCOME, TEXT and REASON; GONE: Claude has stopped waiting, for this one and any other
  GONE=""
  while [ ! -e "$DIR/answer.json" ]; do
    [ -d "$DIR" ] || { OUTCOME=closed REASON="the review was removed"; label_off; return; }
    sleep 0.5
  done
  OUTCOME=$(jq -r '.outcome // empty' "$DIR/answer.json" 2>/dev/null)
  TEXT=$(jq -r '.text // empty' "$DIR/answer.json" 2>/dev/null)
  REASON=$(jq -r '.reason // empty' "$DIR/answer.json" 2>/dev/null)
  : >"$DIR/got"
  trap - HUP INT TERM
  label_off
  [ "$OUTCOME" != withdrawn ] || GONE=1
  case "$OUTCOME" in
    comments | none) ;;
    closed) REASON="${REASON:-the review was closed before it ended}" ;;
    *) OUTCOME=refused REASON="${REASON:-the review view gave no usable answer}" ;;
  esac
}

# review <path> <name> <session> [<document>]: shows a document and waits for the end of its review, however long that takes. 0: OUTCOME is
# comments (in TEXT) or none. 1 and 2: not reviewed, as with request
review() {
  request doc true "$1" "$2" "$3" "" "" "${4:-$1}" || return
  wait_answer
  case "$OUTCOME" in comments | none) return 0 ;; *) [ -z "$GONE" ] || return 2; return 1 ;; esac
}

long_answer() { # long_answer <text>: for more than Claude Code shows of a hook's output, also a file, which it names
  local file
  [ "${#1}" -gt 40000 ] || return # Claude Code cuts at about 50,000; reading the file can ask the user for permission
  mkdir -p "$(answers)" && file="$(answers)/$(date +%s)-$$.md" && printf '%s\n' "$1" >"$file" &&
    echo "This message may be cut short. All comments are in $file: read that file first."
}

object() { # prints the JSON object that $1 starts with, without jq: counts the brackets outside strings
  local rest="$1" out="" depth=0 next='^([^]["{}]|"([^"\\]|\\.)*")*[][{}]'
  while [[ $rest =~ $next ]]; do
    out+="${BASH_REMATCH[0]}"
    rest="${rest:${#BASH_REMATCH[0]}}"
    case "${BASH_REMATCH[0]}" in *'{' | *'[') depth=$((depth + 1)) ;; *) depth=$((depth - 1)) ;; esac
    [ "$depth" -gt 0 ] || { printf '%s' "$out"; return; }
  done
  return 1
}
