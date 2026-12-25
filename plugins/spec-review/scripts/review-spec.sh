#!/usr/bin/env bash
# PreToolUse (AskUserQuestion) hook: opens a spec in revdiff before the question that approves it.
# A question counts as an approval when it offers Approve and Revise and names a .md file.
#   annotations     exit 2: the question is denied and Claude gets the annotations
#   none            exit 0: the question appears; a clean quit approves nothing
#   can't review    exit 0: the question appears with the reason in its text, so the user knows before approving
# Later rounds show only what changed since the copy reviewed last in this session.

EVENT=$(cat)
# paths: for a question that is an approval, the text up to each .md. A path can have spaces in it, so resolve()
# finds where it starts. A name cut at a bracket right before its .md counts too, so that the user hears of it
APPROVAL='
  def w: "[^\\s`\"\\x27“”‘’„«»「」|()<>\\[\\],;:*]";
  def paths: select([.options[]?.label] | any(test("^approve\\b"; "i")) and any(test("^revise\\b"; "i")))
    | .question | scan("(?:\(w)+ +){0,9}?(?:\(w)+|\(w)*[)\\]])\\.md(?!_*[A-Za-z0-9])");'

not_reviewed() { # lets the question through, with the reason $1 in its text
  # Claude Code shows a systemMessage only once the question is answered, so that alone would be too late.
  # "ask", because "allow" can skip the user, and without a decision auto mode can deny the changed call
  jq --arg r "${1%$'\n'}" "$APPROVAL"'
    ($r | sub("^- "; "") | gsub("\n- "; "; ") | gsub("\\s*\n\\s*"; " ")) as $line
    | {
        systemMessage: "Not reviewed in revdiff:\n\($r)",
        hookSpecificOutput: {
          hookEventName: "PreToolUse",
          permissionDecision: "ask",
          updatedInput: (.tool_input | .questions |= map(
            if [paths] == [] then . else .question = "[Not reviewed in revdiff: \($line)] \(.question)" end))
        }
      }' <<<"$EVENT"
  exit 0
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

PATHS=$(jq -r "$APPROVAL"' .tool_input.questions[]? | paths' <<<"$EVENT" 2>/dev/null) || {
  # no jq: look for an approval in the raw JSON, so that ordinary questions stay silent
  s='[[:space:]]*:[[:space:]]*"'
  question='"question"'$s'([^"\\]|\\.)*[^[:space:]"\\`'\''(<>*|,;:[]\.md_*[^a-zA-Z0-9_]'
  [[ $EVENT =~ $question ]] || exit 0
  found="${BASH_REMATCH[0]}" # the first question that names a .md file, up to that name
  shopt -s nocasematch
  for label in approve revise; do
    label='"label"'$s$label'[^[:alnum:]_]'
    [[ $EVENT =~ $label ]] || exit 0
  done
  shopt -u nocasematch
  warning="Not reviewed in revdiff: jq failed or is not installed"
  changed=""
  key='^"question"'$s
  if input=$(object "${EVENT#*\"tool_input\":}") && [[ $found =~ $key ]]; then
    start=${input%%"$found"*}${BASH_REMATCH[0]}
    changed=',"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"ask","updatedInput":'
    changed+="${start}[$warning] ${input:${#start}}}"
  fi
  printf '%s\n' "{\"systemMessage\":\"$warning\"$changed}"
  exit 0
}
[ -n "$PATHS" ] || exit 0

MISSING=""
# git from the first round on: without it a later compare is never shown, but counts as reviewed
for tool in realpath cmp git; do command -v "$tool" >/dev/null 2>&1 || MISSING+=" $tool"; done
[ -z "$MISSING" ] || not_reviewed "not installed:$MISSING"

CWD=$(jq -r '.cwd // empty' <<<"$EVENT")
SESSION=$(jq -r '.session_id // "none"' <<<"$EVENT")
[ -z "$CWD" ] || cd "$CWD" 2>/dev/null
umask 077
# a directory of our own: in a shared /tmp, another user could put their file where a copy goes, and read the copy
COPIES="${TMPDIR:-/tmp}"; COPIES="${COPIES%/}/spec-review-$UID"
mkdir "$COPIES" 2>/dev/null
[ -d "$COPIES" ] && [ ! -L "$COPIES" ] && [ -O "$COPIES" ] ||
  not_reviewed "no private directory at $COPIES"

resolve() { # prints the real path of the file that $1 ends with: a compare would show a symlink, not its text
  local text="$1" p f
  while :; do
    for p in "$text" "${text#[_@]}"; do # the second is for a path in _italics_ or an @-mention
      case "$p" in "~/"*) p="$HOME/${p#"~/"}" ;; esac
      # a relative path is tried from the cwd, then the project; "% *" rejoins a full path cut at a space.
      # An absolute one is not: it can be the end of a path cut at a bracket, such as app/[id]/spec.md
      for f in "$p" "${CWD% *} $p" "${CLAUDE_PROJECT_DIR:-}/$p" "${CLAUDE_PROJECT_DIR% *} $p"; do
        [ -f "$f" ] && { realpath "$f"; return; }
        [ "${p#/}" = "$p" ] || break
      done
    done
    case "$text" in *" "*) text="${text#* }" ;; *) return ;; esac # the longest first: "docs/my spec.md", not "spec.md"
  done
}

revdiff_dirs() { # prints where the revdiff plugin may be, best first
  local plugins="${CLAUDE_PLUGIN_DATA%/data/*}" cache root seeds
  # the record can be empty in the first session after an install, and can name a missing directory
  jq -r '.plugins["revdiff@revdiff"][]?.installPath // empty' "$plugins/installed_plugins.json" 2>/dev/null
  IFS=: read -ra seeds <<<"${CLAUDE_CODE_PLUGIN_SEED_DIR:-}"
  cache="${CLAUDE_PLUGIN_ROOT%/*/*/*}" # ours is <root>/cache/<marketplace>/<plugin>/<version>, unless loaded in place
  [ "${cache##*/}" = cache ] || cache=""
  for root in "$plugins" "${cache%/cache}" "${seeds[@]}"; do
    [ -z "$root" ] || printf '%s\n' "$root"/cache/revdiff/revdiff/*/ | sort -rV
  done
}
LAUNCHER=$(revdiff_dirs | while IFS= read -r dir; do
  resolver="$dir/.claude-plugin/skills/revdiff/scripts/resolve-launcher.sh"
  # Claude Code marks an updated or uninstalled version with .orphaned_at before it deletes it
  [ -x "$resolver" ] && [ ! -e "$dir/.orphaned_at" ] || continue
  "$resolver" launch-revdiff.sh "${CLAUDE_PLUGIN_DATA%/*}/revdiff-revdiff" 2>/dev/null
  break
done)

in_window() { # revdiff's launcher used a tmux window, not a popup: the same test as in its agentdeck-window.sh
  [ -z "${REVDIFF_TMUX_WINDOW:-}" ] || { [ "$REVDIFF_TMUX_WINDOW" = 1 ]; return; }
  [ -n "${AGENTDECK_INSTANCE_ID:-}" ] || tmux show-environment AGENTDECK_INSTANCE_ID >/dev/null 2>&1 ||
    [[ $(tmux display-message -p '#{session_name}' 2>/dev/null) == agentdeck_* ]]
}

NOTES="" SKIPPED="" SEEN=$'\n'
skip() { SKIPPED+="- $1: $2"$'\n'; }

while IFS= read -r text; do
  spec=$(resolve "$text")
  named="${text##* }"
  key="${spec:-$named}"
  case "$SEEN" in *$'\n'"$key"$'\n'*) continue ;; esac
  SEEN+="$key"$'\n'
  if [ -z "$spec" ]; then
    # not for a bare name beside its path, such as the text of a Markdown link: the path has a turn of its own
    case $'\n'"$PATHS"$'\n' in *"/$named"$'\n'*) ;; *) skip "$named" "file not found" ;; esac
    continue
  fi
  [ -n "$LAUNCHER" ] || { skip "$spec" "the revdiff plugin's launcher was not found"; continue; }

  id=$(printf '%s' "$spec" | git -C / hash-object --stdin 2>/dev/null | cut -c1-16)
  [ -n "$id" ] || { skip "$spec" "git could not hash its path"; continue; } # specs would share one copy
  last="$COPIES/$SESSION-$id.md"
  prev=""
  if [ -f "$last" ] && ! cmp -s "$last" "$spec"; then
    prev="$last.prev"
    args=("--compare-old=$last" "--compare-new=$spec")
  else
    args=("--only=$spec")
  fi
  # copied before the launch: an edit made while revdiff is open belongs to the next round
  cp "$spec" "$last.new"
  start=$SECONDS
  # scripts/herdr has a stand-in for herdr-app, which ends the launcher if the review's tab is closed, and the
  # review if the launcher's parent is gone: exec makes that parent this hook, not the subshell of $( )
  out=$(PATH="$PATH:$CLAUDE_PLUGIN_ROOT/scripts/herdr" SPEC_REVIEW_ERR="$last.err" \
    exec bash -c 'SPEC_REVIEW_LAUNCHER=$$ exec "$@"' _ "$LAUNCHER" "${args[@]}" --collapsed --wrap 2>"$last.err" </dev/null)
  rc=$?
  err=$(tail -n 5 "$last.err" 2>/dev/null)
  rm -f "$last.err"
  if [ "$rc" != 0 ] && [ "$rc" != 10 ]; then
    rm -f "$last.new"
    skip "$spec" "revdiff failed (exit $rc)${err:+: $err}"
    continue
  fi
  # tmux reports success at once, without opening anything, while the client shows another popup: after a quick
  # end, ask it with a popup of our own. Not when the review had a window: agent-deck's client shows no popups
  if [ -n "${TMUX:-}" ] && [ -z "$out" ] && [ $((SECONDS - start)) -lt 2 ] && ! in_window </dev/null &&
    tmux display-popup -E 'exit 7' >/dev/null 2>&1 </dev/null; then
    rm -f "$last.new"
    skip "$spec" "tmux can't open revdiff while another popup is open"
    continue
  fi
  [ -z "$prev" ] || mv -f "$last" "$prev"
  mv -f "$last.new" "$last"
  [ -n "$out" ] || continue
  NOTES+="# $spec"$'\n'
  [ -z "$prev" ] || NOTES+="Previous version: $prev"$'\n'
  NOTES+=$'\n'"$out"$'\n\n'
done <<<"$PATHS"

if [ -n "$NOTES" ]; then
  { # the notes go last: Claude Code cuts a long message down to its start and saves the rest to a file
    echo "The user reviewed the spec in revdiff and left the annotations below, so the question was not shown."
    echo "Each one gives a line or the whole file (file-level), and the user's comment on it."
    echo "A (-) line was removed: its number is from the previous version, not the current file."
    echo "If this message is cut short, read the rest in the file it was saved to."
    echo "Address every annotation in the spec; answer the ones that are questions in your message."
    echo "Then repeat the whole AskUserQuestion call, with the full spec path and any other questions it held."
    [ -z "$SKIPPED" ] || printf '\nNot reviewed; tell the user:\n%s' "$SKIPPED"
    printf '\n%s' "$NOTES"
  } >&2
  exit 2
fi
[ -z "$SKIPPED" ] || not_reviewed "$SKIPPED"
exit 0
