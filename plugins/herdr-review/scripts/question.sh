#!/usr/bin/env bash
# PreToolUse (AskUserQuestion) hook: opens a Markdown file for review in Herdr before the question that approves it.
# A question counts as an approval when it offers Approve and Revise and names a .md file.
#   comments        exit 2: the question is not shown, and Claude gets the comments
#   none            exit 0: the question appears; ending a review approves nothing
#   not reviewed    exit 0: the question appears with the reason in its text, so the user knows before approving
# How it finds the files is the same as in the spec-review plugin: installed plugins cannot share code.
# shellcheck source=lib.sh
. "${BASH_SOURCE[0]%/*}/lib.sh"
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
        systemMessage: "Not reviewed in Herdr:\n\($r)",
        hookSpecificOutput: {
          hookEventName: "PreToolUse",
          permissionDecision: "ask",
          updatedInput: (.tool_input | .questions |= map(
            if [paths] == [] then . else .question = "[Not reviewed in Herdr: \($line)] \(.question)" end))
        }
      }' <<<"$EVENT"
  exit 0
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
  warning="Not reviewed in Herdr: jq failed or is not installed"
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
can_review || not_reviewed "$REASON"

CWD=$(jq -r '.cwd // empty' <<<"$EVENT")
SESSION=$(jq -r '.session_id // ""' <<<"$EVENT")
[ -z "$CWD" ] || cd "$CWD" 2>/dev/null

real() { # the real path of a file: `realpath` is missing from older systems
  realpath "$1" 2>/dev/null || (cd "$(dirname "$1")" && printf '%s/%s\n' "$(pwd -P)" "$(basename "$1")")
}
resolve() { # prints the real path of the file that $1 ends with
  local text="$1" p f
  while :; do
    for p in "$text" "${text#[_@]}"; do # the second is for a path in _italics_ or an @-mention
      case "$p" in "~/"*) p="$HOME/${p#"~/"}" ;; esac
      # a relative path is tried from the cwd, then the project; "% *" rejoins a full path cut at a space.
      # An absolute one is not: it can be the end of a path cut at a bracket, such as app/[id]/spec.md
      for f in "$p" "${CWD% *} $p" "${CLAUDE_PROJECT_DIR:-}/$p" "${CLAUDE_PROJECT_DIR% *} $p"; do
        [ -f "$f" ] && { real "$f"; return; }
        [ "${p#/}" = "$p" ] || break
      done
    done
    case "$text" in *" "*) text="${text#* }" ;; *) return ;; esac # the longest first: "docs/my spec.md", not "spec.md"
  done
}

NOTES="" SKIPPED="" SEEN=$'\n' NOBODY=""
skip() { SKIPPED+="- $1: $2"$'\n'; }
while IFS= read -r text; do
  file=$(resolve "$text")
  named="${text##* }"
  key="${file:-$named}"
  case "$SEEN" in *$'\n'"$key"$'\n'*) continue ;; esac
  SEEN+="$key"$'\n'
  if [ -z "$file" ]; then
    # not for a bare name beside its path, such as the text of a Markdown link: the path has a turn of its own
    case $'\n'"$PATHS"$'\n' in *"/$named"$'\n'*) ;; *) skip "$named" "file not found" ;; esac
    continue
  fi
  [ -z "$NOBODY" ] || { skip "$file" "$NOBODY"; continue; }
  review "$file" "${file##*/}" "$SESSION" </dev/null
  case $? in
    0) [ "$OUTCOME" = none ] || NOTES+="# $file"$'\n\n'"$TEXT"$'\n\n' ;;
    2) NOBODY="$REASON"; skip "$file" "$REASON" ;; # nobody answers for the next one either
    *) skip "$file" "$REASON" ;;
  esac
done <<<"$PATHS"

if [ -n "$NOTES" ]; then
  {
    long_answer "$NOTES"
    echo "The user reviewed the file in Herdr and left the comments below, so the question was not shown."
    echo "Each one gives the line and the text it is about, and then the user's comment."
    echo "Address every comment in the file; answer the ones that are questions in your message."
    echo "Then repeat the whole AskUserQuestion call, with the full path of the file and any other questions it held."
    [ -z "$SKIPPED" ] || printf '\nNot reviewed; tell the user:\n%s' "$SKIPPED"
    printf '\n%s' "$NOTES"
  } >&2
  exit 2
fi
[ -z "$SKIPPED" ] || not_reviewed "$SKIPPED"
exit 0
