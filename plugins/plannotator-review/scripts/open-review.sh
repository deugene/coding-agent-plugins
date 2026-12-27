#!/usr/bin/env bash
# For the review skill: opens changes or a Markdown file in plannotator-tui, and comes back once that is open. The comments arrive later,
# as messages of the user, from send-to-claude.
#   open-review.sh changes | staged | branch [<base>] | <file.md>
# shellcheck source=lib.sh
. "${BASH_SOURCE[0]%/*}/lib.sh"
fail() { echo "No review was opened: $1" >&2; exit 1; }
default_base() { # the default branch of this branch's remote, else of origin, as git noted it when it cloned. Never a guess
  local head remote ref
  head=$(git symbolic-ref -q --short HEAD)
  for remote in "$(git config --get "branch.$head.remote")" origin; do
    [ -n "$remote" ] && ref=$(git symbolic-ref -q "refs/remotes/$remote/HEAD") && git rev-parse -q --verify "$ref^{commit}" >/dev/null && { echo "$ref"; return; }
  done
  return 1
}
changed() { [ -n "$(git -c diff.autoRefreshIndex=false diff --numstat "$@" | head -n 1; git ls-files --others --exclude-standard | head -n 1)" ]; }

WHAT="${1:-changes}"
can_review || fail "$REASON."
# The comments are typed into that terminal: only if Claude itself is what runs in it, and says when it shows a prompt
P=$$; while [ "${P:-0}" -gt 1 ] && [ "$P" != "$AGENT" ]; do P=$(parent "$P"); done
[ -n "$AGENT" ] && [ "$P" = "$AGENT" ] || fail "Claude does not run directly in its Herdr terminal (in tmux?), so your comments could not reach it."
[ "$REPORTED" = true ] || fail "Claude has not reported its state to Herdr, so your comments could not be sent safely."
# Nothing here writes in the repository: a plain `git diff` would refresh the index, and --numstat leaves out files that were only touched
case "$WHAT" in
  changes | staged | branch)
    command -v git >/dev/null 2>&1 || fail "git is not installed."
    ROOT=$(git rev-parse --show-toplevel 2>/dev/null) || fail "$PWD is not in a git repository."
    cd "$ROOT" || fail "$ROOT cannot be entered."
    case "$WHAT" in
      changes)
        changed || fail "there are no uncommitted changes that are not staged."
        TITLE="Review: changes" SCOPE=(--unstaged) ;;
      staged)
        ! git diff --cached --quiet || fail "there are no staged changes."
        TITLE="Review: staged changes" SCOPE=(--staged) ;;
      branch)
        BASE="${2:-$(default_base)}"
        [ -n "$BASE" ] || fail "this repository does not say what its default branch is. Name the base."
        COMMIT=$(git rev-parse -q --verify --end-of-options "$BASE^{commit}") || fail "there is no commit or branch “${BASE}”."
        LEFT=$(git merge-base HEAD "$COMMIT" 2>/dev/null) || fail "this branch and “${BASE}” have no commit in common."
        changed "$LEFT" || fail "nothing has changed since the branch left “${BASE}”."
        BASE=$(git rev-parse --symbolic-full-name --end-of-options "$BASE" 2>/dev/null | tail -n 1)
        [ "$BASE" != "$(git symbolic-ref -q HEAD)" ] || BASE="" # HEAD, or this branch by its name
        case "$BASE" in
          refs/*) SHORT="${BASE#refs/*/}" ;;
          *) BASE="$COMMIT" SHORT=$(git rev-parse --short "$COMMIT") ;; # HEAD and HEAD~1 are other commits after the next one
        esac
        TITLE="Review: branch against $SHORT" SCOPE=(--base "$BASE") ;;
    esac
    CWD="$ROOT"; COMMAND=("$TUI" review --gate "${SCOPE[@]}" "$ROOT")
    ;;
  *)
    case "$WHAT" in *.md | *.markdown | *.MD) ;; *) fail "“${WHAT}” is neither changes, staged, branch nor a Markdown file." ;; esac
    FILE=$(cd "$(dirname "$WHAT")" 2>/dev/null && printf '%s/%s' "$(pwd -P)" "$(basename "$WHAT")") || fail "$WHAT: file not found."
    check_document "$FILE" || fail "$WHAT: $REASON."
    # Without --gate, which ends at the first send
    TITLE="Review: ${FILE##*/}" CWD=$(dirname "$FILE"); COMMAND=("$TUI" "$FILE")
    ;;
esac
DEADLINE=$((SECONDS + LIMIT)) # git may have taken long
new_review false && open_tab "$TITLE" "$CWD" /usr/bin/env "PATH=$HERE:$PATH" "REVIEW_FOLDER=$DIR" PLANNOTATOR_TUI_DELIVER_CMD=send-to-claude "${COMMAND[@]}" || fail "$REASON."
wait_drawn || fail "$REASON."
DIR="" # From now on it belongs to tab.sh
echo "The review is open in plannotator-tui. Tell the user so, and end your turn now: ask no question, and wait for nothing."
echo "The user's comments arrive later, each time the user sends some, as a message that starts with “Review from the user in plannotator-tui:”."
