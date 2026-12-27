#!/usr/bin/env bash
# PreToolUse (ExitPlanMode) hook: opens the plan in plannotator-tui before Claude Code asks to approve it.
#   comments        exit 2: the plan is not shown for approval, and Claude gets the comments
#   approved        exit 0: Claude Code's own prompt appears. Notes are added to the plan first, so that they reach Claude with it in any case
#   not reviewed    exit 0: the prompt appears, and says why
# shellcheck source=lib.sh
. "${BASH_SOURCE[0]%/*}/lib.sh"
EVENT=$(cat)

not_reviewed() {
  # The prompt shows the reason only for "ask" together with an input; it is the plan as it was
  local why="Not reviewed in plannotator-tui: $1"
  jq --arg r "$why" '{systemMessage: $r, hookSpecificOutput: {hookEventName: "PreToolUse",
      permissionDecision: "ask", permissionDecisionReason: $r, updatedInput: .tool_input}}' <<<"$EVENT" 2>/dev/null || echo "$NO_JQ"
  exit 0
}

NOTES='## Notes from the review

The user left these notes in plannotator-tui. Take them into account; they ask for no new review.'
add_notes() { # to the plan. It has some already if the user approved here, but not at the prompt: plannotator-tui sends each only once, so both stay
  local plan
  plan=$(cat "$PLAN" && echo .) || return
  plan="${plan%.}"
  case "$plan" in
    *"$NOTES"*) plan="${plan%%"$NOTES"*}$NOTES"$'\n\n'"$TEXT${plan#*"$NOTES"}" ;;
    *) plan+=$'\n\n'"$NOTES"$'\n\n'"$TEXT"$'\n' ;;
  esac
  printf '%s' "$plan" >"$PLAN"
} 2>/dev/null

# A subagent's plan is not shown to the user
[[ $EVENT =~ \"agent_id\"[[:space:]]*:[[:space:]]*\"[^\"] ]] && exit 0
can_review || not_reviewed "$REASON"
PLAN=$(jq -r '.tool_input.planFilePath // ""' <<<"$EVENT")
if [ "${PLAN#/}" = "$PLAN" ] || [ ! -f "$PLAN" ]; then # Claude Code passes its text as well
  [ -n "$(jq -r '.tool_input.plan // ""' <<<"$EVENT")" ] || not_reviewed "the plan's file was not found"
  COPY="$STATE/plan-$(date +%s)-$$.md"; PLAN="$COPY"
  jq -r '.tool_input.plan' <<<"$EVENT" >"$COPY"
fi
TITLE=$(sed -n 's/^#\{1,6\}[[:space:]]\{1,\}//p' "$PLAN" 2>/dev/null | head -n 1)
case "$TITLE" in "" | [Pp]lan*) ;; *) TITLE="Plan: $TITLE" ;; esac
review "$PLAN" "${TITLE:-Plan}" || not_reviewed "$REASON"
if [ "$OUTCOME" = annotated ]; then
  {
    long_answer "$TEXT"
    echo "The user reviewed the plan in plannotator-tui and left the comments below, so it was not shown for approval."
    echo "Each one gives the line of the plan and the text it is about, and then the user's comment."
    echo "Address every comment in the plan; answer the ones that are questions in your message. Then call ExitPlanMode again."
    printf '\n%s\n' "$TEXT"
  } >&2
  exit 2
fi
[ -n "$TEXT" ] || exit 0
# Claude Code reads the file again after this hook. Its context would be lost when the user approves and clears it
[ -z "$COPY" ] && add_notes ||
  jq -n --arg c "$(approval_notes "$TEXT")" '{hookSpecificOutput: {hookEventName: "PreToolUse", additionalContext: $c}}'
exit 0
