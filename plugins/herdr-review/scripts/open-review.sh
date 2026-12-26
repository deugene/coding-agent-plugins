#!/usr/bin/env bash
# For the review skill: opens changes or a Markdown file for review in Herdr, and comes back once that is open. The comments arrive later,
# as a message of the user.
#   open-review.sh changes | staged | branch [<base>] | <file.md>
# shellcheck source=lib.sh
. "${BASH_SOURCE[0]%/*}/lib.sh"
fail() { echo "No review was opened: $1" >&2; exit 1; }

WHAT="${1:-changes}" BASE=""
can_review || fail "$REASON."
SESSION="${CLAUDE_CODE_SESSION_ID:-$HC_TERMINAL_ID}"
# Nothing here writes in the repository: a plain `git diff` would refresh the index, and --numstat leaves out files that were only touched
case "$WHAT" in
  changes | staged | branch)
    command -v git >/dev/null 2>&1 || fail "git is not installed."
    ROOT=$(git rev-parse --show-toplevel 2>/dev/null) || fail "$PWD is not in a git repository."
    cd "$ROOT" || fail "$ROOT cannot be entered."
    case "$WHAT" in
      changes) KIND="diff"; [ -n "$(git -c diff.autoRefreshIndex=false diff --numstat | head -n 1; git ls-files --others --exclude-standard | head -n 1)" ] || fail "there are no uncommitted changes that are not staged." ;;
      staged) KIND=staged; ! git diff --cached --quiet || fail "there are no staged changes." ;;
      branch)
        KIND=branch
        if [ -n "${2:-}" ]; then
          COMMIT=$(git rev-parse -q --verify --end-of-options "$2^{commit}") || fail "there is no commit or branch “$2”."
          BASE=$(git rev-parse --symbolic-full-name --end-of-options "$2" 2>/dev/null | tail -n 1); case "$BASE" in refs/*) ;; *) BASE="$COMMIT" ;; esac # HEAD~1 is another commit after the next one
        fi ;;
    esac
    request "$KIND" false "" "" "$SESSION" "$ROOT" "$BASE" || fail "$REASON."
    ;;
  *)
    case "$WHAT" in *.md | *.markdown | *.MD) ;; *) fail "“${WHAT}” is neither changes, staged, branch nor a Markdown file." ;; esac
    FILE=$(cd "$(dirname "$WHAT")" 2>/dev/null && printf '%s/%s' "$(pwd -P)" "$(basename "$WHAT")") || fail "$WHAT: file not found."
    request doc false "$FILE" "${FILE##*/}" "$SESSION" || fail "$WHAT: $REASON."
    ;;
esac
if [ -e "$DIR/answer.json" ]; then REASON=$(jq -r '.reason // empty' "$DIR/answer.json"); : >"$DIR/got"; forget; fail "${REASON:-the review view refused it.}"; fi
forget # The view has all it needs
echo "The review is open in Herdr. Tell the user so, and end your turn now: ask no question, and wait for nothing."
echo "The user's comments arrive later as a message that starts with “Review comments from the user on”."
