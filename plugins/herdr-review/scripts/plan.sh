#!/usr/bin/env bash
# PreToolUse (ExitPlanMode) hook: opens the plan for review in Herdr before Claude Code asks to approve it.
#   comments        exit 2: the plan is not shown for approval, and Claude gets the comments
#   none            exit 0: Claude Code's own prompt appears; ending a review approves nothing
#   not reviewed    exit 0: the prompt appears, and says why
# shellcheck source=lib.sh
. "${BASH_SOURCE[0]%/*}/lib.sh"
EVENT=$(cat)

not_reviewed() {
  # The prompt shows the reason only for "ask" together with an input; it is the plan as it was
  local why="Not reviewed in Herdr: $1" input
  if command -v jq >/dev/null 2>&1 && jq --arg r "$why" '{systemMessage: $r, hookSpecificOutput: {hookEventName: "PreToolUse",
      permissionDecision: "ask", permissionDecisionReason: $r, updatedInput: .tool_input}}' <<<"$EVENT" 2>/dev/null; then exit 0; fi
  if input=$(object "${EVENT#*\"tool_input\":}"); then
    printf '%s\n' "{\"systemMessage\":\"$why\",\"hookSpecificOutput\":{\"hookEventName\":\"PreToolUse\",\"permissionDecision\":\"ask\",\"permissionDecisionReason\":\"$why\",\"updatedInput\":$input}}"
  else printf '%s\n' "{\"systemMessage\":\"$why\"}"; fi
  exit 0
}

# A subagent's plan is not shown to the user
[[ $EVENT =~ \"agent_id\"[[:space:]]*:[[:space:]]*\"[^\"] ]] && exit 0
can_review || not_reviewed "$REASON"
SESSION=$(jq -r '.session_id // ""' <<<"$EVENT") CWD=$(jq -r '.cwd // ""' <<<"$EVENT")
PLAN=$(jq -r '.tool_input.planFilePath // ""' <<<"$EVENT")
DOCUMENT="$PLAN" COPY=""
trap '[ -z "$COPY" ] || rm -f "$COPY"' EXIT
# Without a file, as in older versions, only a name for it: a plan.md that is there is another one
case "$PLAN" in /*) ;; *) PLAN="${CWD:-$HOME}/plan.md" DOCUMENT="" ;; esac
if [ ! -f "$DOCUMENT" ]; then # Claude Code passes its text as well
  [ -n "$(jq -r '.tool_input.plan // ""' <<<"$EVENT")" ] || not_reviewed "the plan's file was not found"
  DOCUMENT=$(mktemp "$STATE/plan.XXXXXX") || not_reviewed "cannot write to $STATE"
  COPY="$DOCUMENT"
  jq -r '.tool_input.plan' <<<"$EVENT" >"$DOCUMENT"
fi
TITLE=$(sed -n 's/^#\{1,6\}[[:space:]]\{1,\}//p' "$DOCUMENT" | head -n 1 | jq -Rr '.[0:60]') # cut counts bytes on Linux
case "$TITLE" in "" | [Pp]lan*) ;; *) TITLE="Plan: $TITLE" ;; esac
review "$PLAN" "${TITLE:-Plan}" "$SESSION" "$DOCUMENT" || not_reviewed "$REASON"
[ "$OUTCOME" = comments ] || exit 0
{
  long_answer "$TEXT"
  echo "The user reviewed the plan in Herdr and left the comments below, so it was not shown for approval."
  echo "Each one gives the line of $PLAN and the text it is about, and then the user's comment."
  echo "Address every comment in the plan; answer the ones that are questions in your message. Then call ExitPlanMode again."
  printf '\n%s\n' "$TEXT"
} >&2
exit 2
