#!/usr/bin/env bash
# Run: bash plugins/herdr-review/tests/herdr-review.test.sh (needs pgrep besides what the plugin needs)
# With a stand-in for hc, which keeps the labels in files, and one for the view, which finds a request by its label as the real one does.
SOURCE="$(cd "$(dirname "$0")/.." && pwd)"
ROOT=$(mktemp -d) && ROOT=$(cd "$ROOT" && pwd -P) || exit 1
PLUGIN="$ROOT/herdr-review"; cp -R "$SOURCE" "$PLUGIN" || exit 1 # pkill by path must not reach a review that is really open
trap 'pkill -9 -f "$PLUGIN/scripts" 2>/dev/null; rm -rf "${ROOT:?}"' EXIT
export HOME="$ROOT/home" TMPDIR="$ROOT/tmp" CLAUDE_PROJECT_DIR="$ROOT/proj" CLAUDE_PLUGIN_ROOT="$PLUGIN" CLAUDE_PLUGIN_DATA="$ROOT/data"
export HC_TERMINAL_ID=t1 STUB="$ROOT/stub"
unset XDG_STATE_HOME CLAUDE_CODE_SESSION_ID
STATE="$HOME/.local/state/herdr-reviews"
mkdir -p "$HOME" "$TMPDIR" "$ROOT/proj/docs/specs" "$ROOT/other/docs" "$ROOT/bin" "$STUB"
cat >"$ROOT/bin/hc" <<'S'
#!/usr/bin/env bash
echo "$*" >>"$STUB/calls"
[ ! -e "$STUB/hang" ] || exec sleep 60
case "$1" in
  get) [ ! -e "$STUB/unknown" ] || exit 3; [ -e "$STUB/no-window" ] && w="" || w='"where":"a / 1"'; echo "{\"labels\":{$w}}" ;;
  label) shift 2; case "$1" in *=) rm -f "$STUB/labels/${1%=}" ;; *) mkdir -p "$STUB/labels"; echo "${1#*=}" >"$STUB/labels/${1%%=*}" ;; esac ;;
esac
S
chmod +x "$ROOT/bin/hc"
BASE_PATH="$PATH"; PATH="$ROOT/bin:$PATH"
fail=0
t() { NAME="$1"; pkill -9 -f "$PLUGIN/scripts" 2>/dev/null; [ -z "${VIEW:-}" ] || { kill "$VIEW"; wait "$VIEW"; } 2>/dev/null; VIEW=""; rm -rf "${STUB:?}" "${STATE:?}" "$ROOT/data" "$ROOT/seen"; mkdir -p "$STUB" "$ROOT/seen"; echo one >"$A"; echo one >"$B"; }
is() { [ "$2" = "$3" ] || { fail=1; echo "$NAME: $1: want [$3], got [$2]"; }; }
has() { case "$(cat "$2" 2>/dev/null)" in *"$3"*) ;; *) fail=1; echo "$NAME: $1: no [$3] in: $(head -c 600 "$2" 2>/dev/null)" ;; esac; }
A="$ROOT/proj/docs/specs/a.md" B="$ROOT/proj/docs/specs/b.md"

# view <answer as JSON, or -> ...: takes one request after the other, keeps a copy in $ROOT/seen/<n>, and answers. "-" shows it and says no more
view() {
  (
    umask 077; n=0 # as the real one does
    for answer; do
      n=$((n + 1))
      until d=$(cat "$STUB"/labels/review.* 2>/dev/null | head -n 1) && [ -n "$d" ] && [ ! -e "$d/taken" ]; do sleep 0.05; done
      mkdir "$d/taken"; cp -Rp "$d" "$ROOT/seen/$n"; : >"$d/shown"
      # shellcheck disable=SC2012 # modes
      ls -ld "$d" "$d"/* | cut -c5-10 | sort -u >"$ROOT/seen/$n.modes"
      [ "$answer" != - ] || continue
      printf '%s' "$answer" >"$d/answer.x"; ln "$d/answer.x" "$d/answer.json"; rm "$d/answer.x"
      for _ in {1..100}; do [ ! -e "$d/got" ] || break; sleep 0.05; done
      [ ! -e "$d/got" ] || rm -rf "$d"
    done
  ) 2>/dev/null &
  VIEW=$!
}
run() { START=$SECONDS; "$BASH" "$PLUGIN/scripts/$1.sh" "${@:2}" >"$ROOT/out" 2>"$ROOT/err"; RC=$?; TOOK=$((SECONDS - START)); }
plan() { # $1 = its file, $2 = its text, $3 = more of the event
  jq -n --arg f "$1" --arg p "${2-text}" --arg c "$ROOT/proj" "{session_id: \"s1\", cwd: \$c, tool_name: \"ExitPlanMode\", tool_input: ({plan: \$p} + if \$f == \"\" then {} else {planFilePath: \$f} end)} ${3:-}" >"$ROOT/event"
  run plan <"$ROOT/event"
}
GATE='["Approve","Revise","Stop"]' PLAIN='["One","Two"]'
ask_all() { # $1 = cwd, then a question and its option labels as JSON, for each question
  local cwd="$1"; shift
  jq -n --arg c "$cwd" '
    [$ARGS.positional | range(0; length; 2) as $i | {question: .[$i], header: "Spec", multiSelect: false,
      options: (.[$i + 1] | fromjson | map({label: ., description: "Go"}))}]
    | {session_id: "s1", cwd: $c, tool_input: {questions: ., metadata: {source: "x"}}, tool_use_id: "t"}' --args "$@" >"$ROOT/event"
  run question <"$ROOT/event"
}
ask() { ask_all "${3:-$ROOT/proj}" "$1" "${2:-$GATE}"; }
quiet() { is exit "$RC" 0; is output "$(cat "$ROOT/out" "$ROOT/err")" ""; }
shown() { is documents "$(for f in "$ROOT"/seen/*/request.json; do jq -r .path "$f"; done 2>/dev/null)" "$1"; }
clean() { is "labels left" "$(ls "$STUB/labels" 2>/dev/null)" ""; is "requests left" "$(ls "$STATE" 2>/dev/null)" ""; sleep 1.5; is "processes left" "$(pgrep -fl "$PLUGIN/scripts")" ""; }
in_time() { [ "$TOOK" -le 15 ] || { fail=1; echo "$NAME: took $TOOK s"; }; }
plan_prompt() { # $1 = the reason: the usual prompt, which shows it, with the plan as it was
  is exit "$RC" 0; in_time
  is "wrong in the output" "$(jq -rs --arg r "$1" --slurpfile event "$ROOT/event" '
    def check(what; ok): if ok then empty else what end; .[0].hookSpecificOutput as $h
    | [check("one object"; length == 1), check("decision"; $h.hookEventName == "PreToolUse" and $h.permissionDecision == "ask"),
       check("reason"; $h.permissionDecisionReason | startswith("Not reviewed in Herdr: ") and contains($r)), check("systemMessage"; .[0].systemMessage | contains($r)),
       check("the plan"; $h.updatedInput == $event[0].tool_input)] | join(", ")' "$ROOT/out" 2>&1)" ""
}
not_shown() { # $1 = reason, $2 = which questions have it in their text, as JSON; nothing else may change
  is exit "$RC" 0; in_time
  is "wrong in the output" "$(jq -rs --arg r "$1" --argjson at "${2:-[0]}" --slurpfile event "$ROOT/event" '
    def check(what; ok): if ok then empty else what end;
    $event[0].tool_input as $old | .[0].hookSpecificOutput as $h | $h.updatedInput as $new
    | [ check("one object"; length == 1), check("systemMessage"; .[0].systemMessage | contains($r)),
        check("decision"; $h.hookEventName == "PreToolUse" and $h.permissionDecision == "ask"),
        check("which questions"; [$old.questions | keys[] | select($new.questions[.].question != $old.questions[.].question)] == $at),
        ($at[] | $old.questions[.].question as $q | $new.questions[.].question
          | check("original text"; endswith("] " + $q)), (rtrimstr($q) | check("reason in the question"; startswith("[Not reviewed in Herdr: ") and contains($r | gsub("\n"; " ")))
            , check("one line"; contains("\n") | not))),
        check("the rest"; reduce $at[] as $i ($new; .questions[$i].question = $old.questions[$i].question) == $old)
      ] | join(", ")' "$ROOT/out" 2>&1)" ""
}
NONE='{"outcome":"none"}'
comments() { jq -nc --arg t "$1" '{outcome: "comments", text: $t}'; }

t "a plan without comments"; view "$NONE"; plan "$A"; quiet; shown "$A"; clean
is request "$(jq -c '[.v, .kind, .waits, .session, .name, .root, .base, (.pid | type), (.started | length > 0)]' "$ROOT/seen/1/request.json")" "[1,\"doc\",true,\"s1\",\"Plan\",\"$ROOT/proj/docs/specs\",null,\"number\",true]"
is "access of others" "$(cat "$ROOT/seen/1.modes")" "------"; is "state folder" "$(find "$STATE" -maxdepth 0 -perm 700)" "$STATE"
t "a plan with comments"; printf '# Fix the login\n\ntext\n' >"$A"; view "$(comments "1. a.md, line 3"$'\n'"why?")"; plan "$A"; is exit "$RC" 2; is stdout "$(cat "$ROOT/out")" ""
has comments "$ROOT/err" $'1. a.md, line 3\nwhy?'; has "what to do" "$ROOT/err" "Then call ExitPlanMode again"; is name "$(jq -r .name "$ROOT/seen/1/request.json")" "Plan: Fix the login"; is document "$(cat "$ROOT/seen/1/document.md")" "$(cat "$A")"; clean
t "a plan that is only in the call"; view "$NONE"; plan "" "# From the call"; quiet; is document "$(cat "$ROOT/seen/1/document.md")" "# From the call"; clean
t "the same beside another plan.md"; echo "# Another" >"$ROOT/proj/plan.md"; view "$NONE"; plan "" "# From the call"; quiet; is document "$(cat "$ROOT/seen/1/document.md")" "# From the call"; rm "$ROOT/proj/plan.md"; clean
t "a subagent's plan"; plan "$A" text '+ {agent_id: "x"}'; quiet; is calls "$(cat "$STUB/calls" 2>/dev/null)" ""
t "agent_id in the plan's text"; view "$NONE"; plan "$A" 'has "agent_id": "x" in it'; quiet; shown "$A"
t "hostile names and text"; mkdir -p "$ROOT/proj/\$(touch x) \`touch y\`"; H="$ROOT/proj/\$(touch x) \`touch y\`/it's \"\$HOME\".md"; printf '# $(touch x) `touch y`\n'"\\n\"'\n" >"$H"
view "$(comments '$(touch x) `touch y` "$HOME"')"; plan "$H"; is exit "$RC" 2; has comments "$ROOT/err" '$(touch x) `touch y` "$HOME"'; shown "$H"; is document "$(cat "$ROOT/seen/1/document.md")" "$(cat "$H")"; is "files x and y" "$(find "$ROOT" -name x -o -name y)" ""; clean
t "a long title of wide letters"; printf '# %s\n' "Добавить комментарии к различиям и проверку планов и ещё очень много слов" >"$A"; view "$NONE"; plan "$A"; quiet; is name "$(jq -r .name "$ROOT/seen/1/request.json")" "Plan: Добавить комментарии к различиям и проверку планов и ещё оче"
t "50 KB of comments"; LONG=$(printf 'note %04d\n' {1..5200}); view "$(comments "$LONG")"; plan "$A"; is exit "$RC" 2; FILE=$(sed -n 's/^.*All comments are in \(.*\): read that file first.*$/\1/p' "$ROOT/err" | head -n 1)
has "the file is named first" <(head -c 400 "$ROOT/err") "read that file first"; is "in the file" "$(cat "$FILE")" "$LONG"; is "its access" "$(find "$FILE" -perm 600)" "$FILE"
touch -t 202001010000 "$FILE"; view "$NONE"; plan "$A"; quiet; is "after a day" "$(ls "$ROOT/data/answers")" ""

t "closed"; view '{"outcome":"closed","reason":"the review was closed before it ended"}'; plan "$A"; plan_prompt "the review was closed before it ended"; clean
t "refused"; view '{"outcome":"refused","reason":"no space"}'; plan "$A"; plan_prompt "no space"; clean
t "an answer that makes no sense"; view 'nonsense'; plan "$A"; plan_prompt "no usable answer"; clean
t "not in Herdr"; HC_TERMINAL_ID="" plan "$A"; plan_prompt "does not run in a Herdr terminal"; is requests "$(ls "$STATE" 2>/dev/null)" ""
t "no window"; mkdir "$STUB/no-window"; plan "$A"; plan_prompt "no Herdr window is connected"
t "an unknown terminal"; mkdir "$STUB/unknown"; plan "$A"; plan_prompt "does not know Claude's terminal"
t "hc hangs"; mkdir "$STUB/hang"; plan "$A"; plan_prompt "does not answer"
t "no view"; plan "$A"; plan_prompt "the review view did not answer"; clean
t "a view that takes it and dies"; (until [ -d "$STUB/labels" ]; do sleep 0.1; done; sleep 0.3; mkdir "$(cat "$STUB"/labels/*)/taken") & plan "$A"; plan_prompt "did not open a tab in time"; is "its answer, for the view" "$(jq -r .outcome "$STATE"/*/answer.json)" withdrawn
t "a large plan that is only in the call"; head -c 1000000 /dev/zero | tr '\0' x >"$ROOT/big"; jq -n --rawfile p "$ROOT/big" '{session_id: "s1", cwd: "/", tool_input: {plan: $p}}' >"$ROOT/event"; run plan <"$ROOT/event"; plan_prompt "larger than 900 KB"; is "copies left" "$(ls "$STATE")" ""
t "a missing plan"; plan "$ROOT/no.md" ""; plan_prompt "was not found"
t "a large plan"; head -c 2000000 /dev/zero | tr '\0' x >"$A"; plan "$A" x; plan_prompt "larger than 900 KB"
t "an empty plan"; : >"$A"; plan "$A" x; plan_prompt "the file is empty"
slim() { # a search path with everything but $1
  rm -rf "$ROOT/slim"; mkdir "$ROOT/slim"; local d f IFS=:
  for d in $BASE_PATH; do for f in "$d"/*; do [ -x "$f" ] && [ "${f##*/}" != "$1" ] && [ ! -e "$ROOT/slim/${f##*/}" ] && ln -s "$f" "$ROOT/slim/${f##*/}"; done; done 2>/dev/null
  [ "$1" = hc ] || ln -sf "$ROOT/bin/hc" "$ROOT/slim/hc"
}
t "no jq"; slim jq; plan "$A" 'a {"plan"} [x] \ " text'; PATH="$ROOT/slim" run plan <"$ROOT/event"; plan_prompt "jq is not installed"
t "no hc"; slim hc; [ -x /opt/homebrew/bin/hc ] || [ -x /usr/local/bin/hc ] || { plan "$A"; PATH="$ROOT/slim" run plan <"$ROOT/event"; plan_prompt "hc was not found"; }
t "hc in ~/.local/bin only"; mkdir -p "$HOME/.local/bin"; cp "$ROOT/bin/hc" "$HOME/.local/bin/hc"; view "$NONE"; PATH="$ROOT/slim" plan "$A"; quiet; shown "$A"; rm -r "$HOME/.local/bin"; clean

waiting() { "$BASH" "$PLUGIN/scripts/plan.sh" <"$ROOT/event" >"$ROOT/out" 2>"$ROOT/err" & HOOK=$!; for _ in {1..100}; do [ -e "$ROOT/seen/1.modes" ] && break; sleep 0.1; done; sleep 0.3; DIR=$(cat "$STUB"/labels/* 2>/dev/null); }
ended() { for _ in {1..60}; do [ -e "$DIR/answer.json" ] && [ -z "$(ls "$STUB/labels")" ] && ! kill -0 "$HOOK" 2>/dev/null && break; sleep 0.1; done; is outcome "$(jq -r '.outcome + ": " + .reason' "$DIR/answer.json")" "withdrawn: $1"; is label "$(ls "$STUB/labels")" ""; sleep 1.5; is "processes left" "$(pgrep -fl "$PLUGIN/scripts")" ""; }
jq -n --arg f "$A" '{session_id: "s1", cwd: "/", tool_input: {plan: "x", planFilePath: $f}}' >"$ROOT/event"
t "Esc"; view -; waiting; kill -TERM "$HOOK"; ended "Claude was interrupted"
t "the script is killed"; view -; waiting; kill -9 "$HOOK"; wait "$HOOK" 2>/dev/null; ended "Claude has ended"
if [ ! -r /proc/$$/stat ]; then # there the scripts do without ps
  t "a ps that fails for a moment"; printf '#!/bin/sh\n[ ! -e "$STUB/no-ps" ] || exit 1\nexec /bin/ps "$@"\n' >"$ROOT/bin/ps"; chmod +x "$ROOT/bin/ps"; view -; waiting; touch "$STUB/no-ps"; sleep 2.5; rm "$STUB/no-ps"; sleep 1.5; is "answer" "$(ls "$DIR/answer.json" 2>/dev/null)" ""; kill -0 "$HOOK" 2>/dev/null || is "the hook" ended waiting; kill -TERM "$HOOK"; ended "Claude was interrupted"; rm "$ROOT/bin/ps"
fi
t "Claude is killed"; view -; ("$BASH" -c '"$0" "$1/scripts/plan.sh" <"$2" >/dev/null 2>&1; :' "$BASH" "$PLUGIN" "$ROOT/event" & echo $! >"$ROOT/claude"; wait) & for _ in {1..100}; do [ -e "$ROOT/seen/1.modes" ] && break; sleep 0.1; done; sleep 0.5; DIR=$(cat "$STUB"/labels/*); HOOK=$(jq .pid "$DIR/request.json"); kill -9 "$(cat "$ROOT/claude")"; ended "Claude has ended"
t "the interrupt event, for a script that could not"; view -; waiting; echo '{"session_id":"other"}' | "$BASH" "$PLUGIN/scripts/withdraw.sh"; is "another session's" "$(ls "$DIR"/answer.json 2>/dev/null)" ""; echo '{"session_id":"s1"}' | "$BASH" "$PLUGIN/scripts/withdraw.sh"; is outcome "$(jq -r .outcome "$DIR/answer.json")" withdrawn; wait "$HOOK"
t "an answer and Esc at once"; view "$(comments late)"; waiting; wait "$HOOK"; is exit "$?" 2
t "a folder that is gone"; view -; waiting; rm -rf "$DIR"; wait "$HOOK"; RC=$? TOOK=0; plan_prompt "the review was removed"
t "leftovers"; mkdir -p "$STATE/old" "$STATE/mine" "$STATE/new"; echo '{"pid":999999,"started":"x"}' >"$STATE/old/request.json"; echo '{"pid":999999,"started":"x"}' >"$STATE/new/request.json"
jq -n --argjson p $$ --arg s "$(. "$PLUGIN/scripts/lib.sh"; STATE="$ROOT/none"; began $$)" '{pid: $p, started: $s}' >"$STATE/mine/request.json"; touch -t 202001010000 "$STATE/old" "$STATE/mine"; view "$NONE"; plan "$A"; quiet; is left "$(ls "$STATE")" "mine"$'\n'"new"
if [ ! -r /proc/$$/stat ]; then
  t "leftovers, with a ps that fails"; mkdir -p "$STATE/mine"; jq -n --argjson p $$ '{pid: $p, started: "x"}' >"$STATE/mine/request.json"; touch -t 202001010000 "$STATE/mine"; printf '#!/bin/sh\nexit 1\n' >"$ROOT/bin/ps"; chmod +x "$ROOT/bin/ps"; view "$NONE"; plan "$A"; rm "$ROOT/bin/ps"; is left "$(ls "$STATE")" "mine"
fi

t "ordinary question"; ask "Which part of docs/specs/a.md?" "$PLAIN"; quiet; is calls "$(cat "$STUB/calls" 2>/dev/null)" ""
t "staged gate"; ask "Built docs/specs/a.md" '["Staged","Revise","Stop"]'; quiet; shown ""
t "no path"; ask "Approve it?"; quiet; shown ""
t "clean end"; view "$NONE"; ask "Approve docs/specs/a.md?"; quiet; shown "$A"; clean
t "comments on a spec"; view "$(comments "1. a.md, line 1"$'\n'"no")"; ask "Approve docs/specs/a.md?"; is exit "$RC" 2; has path "$ROOT/err" "# $A"; has comments "$ROOT/err" $'line 1\nno'; has "what to do" "$ROOT/err" "Then repeat the whole AskUserQuestion call"; clean
t "label suffix, backticks, repeated path"; view "$NONE"; ask "The spec is \`docs/specs/a.md\`. Approve docs/specs/a.md." '["Approve (Recommended)","Revise"]'; quiet; shown "$A"
for q in "_docs/specs/a.md_" "“docs/specs/a.md”" "«docs/specs/a.md»" "「docs/specs/a.md」" "@docs/specs/a.md" "[a.md](docs/specs/a.md)"; do t "around the path: $q"; view "$NONE"; ask "Approve $q?"; quiet; shown "$A"; done
t "longer extension"; ask "Approve docs/specs/a.mdx or a.md_old?"; quiet; shown ""
t "a space in the path"; P="$ROOT/my big proj"; mkdir -p "$P/docs"; echo x >"$P/docs/my spec.md"; view "$NONE"; ask "Approve $P/docs/my spec.md?" "" "$P"; quiet; shown "$P/docs/my spec.md"
t "home path"; mkdir -p "$HOME/n"; echo x >"$HOME/n/h.md"; view "$NONE"; ask "Approve ~/n/h.md?"; quiet; shown "$HOME/n/h.md"
t "project dir fallback"; view "$NONE"; ask "Approve docs/specs/a.md?" "" "$ROOT/other"; quiet; shown "$A"
t "missing file"; ask "Approve docs/specs/no.md?"; not_shown "docs/specs/no.md: file not found"
t "path cut at a bracket"; echo x >"$ROOT/proj/s.md"; ask "Approve app/[id]/s.md?"; shown ""; not_shown "/s.md: file not found"
t "several questions"; ask_all "$ROOT/proj" "Which part of no.md?" "$PLAIN" "Approve no.md?" "$GATE"; not_shown "no.md: file not found" "[1]"
t "two files in turn"; view "$(comments "on a")" "$(comments "on b")"; ask "Approve docs/specs/a.md and docs/specs/b.md?"; is exit "$RC" 2; shown "$A"$'\n'"$B"; has both "$ROOT/err" "# $A"$'\n\non a\n\n'"# $B"$'\n\non b'; clean
t "one closed, one with comments"; view '{"outcome":"closed"}' "$(comments "on b")"; ask "Approve docs/specs/a.md and docs/specs/b.md?"; is exit "$RC" 2; has skipped "$ROOT/err" "- $A: the review was closed before it ended"; has comments "$ROOT/err" "on b"
t "interrupted at the first of two"; view - -; "$BASH" "$PLUGIN/scripts/question.sh" < <(jq -n --arg c "$ROOT/proj" '{session_id: "s1", cwd: $c, tool_input: {questions: [{question: "Approve docs/specs/a.md and docs/specs/b.md?", options: [{label: "Approve"}, {label: "Revise"}]}]}}') >"$ROOT/out" 2>"$ROOT/err" & HOOK=$!; for _ in {1..100}; do [ -e "$ROOT/seen/1.modes" ] && break; sleep 0.1; done; sleep 0.3; echo '{"session_id":"s1"}' | "$BASH" "$PLUGIN/scripts/withdraw.sh"; for _ in {1..40}; do kill -0 "$HOOK" 2>/dev/null || break; sleep 0.1; done; ! kill -0 "$HOOK" 2>/dev/null || is "the hook" waits ended; shown "$A"
t "one missing"; view "$NONE"; ask "Approve docs/specs/a.md and no.md?"; not_shown "no.md: file not found"
t "two files and no view"; ask "Approve docs/specs/a.md and docs/specs/b.md?"; not_shown "$B: the review view did not answer"; clean
t "a file of 2 MB"; head -c 2000000 /dev/zero | tr '\0' x >"$A"; ask "Approve docs/specs/a.md?"; not_shown "$A: the file is larger than 900 KB"
t "no Herdr"; HC_TERMINAL_ID="" ask "Approve docs/specs/a.md?"; not_shown "Claude does not run in a Herdr terminal"
t "no jq for a question"; slim jq; ask "Approve docs/specs/no.md?"; PATH="$ROOT/slim"; run question <"$ROOT/event"; PATH="$ROOT/bin:$BASE_PATH"; not_shown "jq failed or is not installed"
t "no jq, ordinary question"; ask "Which part of docs/specs/a.md?" "$PLAIN"; PATH="$ROOT/slim"; run question <"$ROOT/event"; PATH="$ROOT/bin:$BASE_PATH"; quiet

G="$ROOT/repo"; mkdir "$G"; git -C "$G" init -q; git -C "$G" config user.name T; git -C "$G" config user.email t@example.invalid; echo 1 >"$G/f"; git -C "$G" add f; git -C "$G" commit -qm 1; git -C "$G" branch base
open() { (cd "${AT:-$G}" && "$BASH" "$PLUGIN/scripts/open-review.sh" "$@" >"$ROOT/out" 2>"$ROOT/err"); RC=$?; }
seen() { is request "$(jq -c '[.kind, .waits, .root, .path, .base]' "$ROOT/seen/1/request.json")" "$1"; }
t "skill: no changes"; open changes; is exit "$RC" 1; has reason "$ROOT/err" "No review was opened: there are no uncommitted changes"; open staged; has reason "$ROOT/err" "no staged changes"
t "skill: changes"; echo 2 >"$G/f"; view -; mkdir -p "$G/sub"; AT="$G/sub" open; is exit "$RC" 0; has next "$ROOT/out" "end your turn now"; seen "[\"diff\",false,\"$G\",\"\",null]"; clean
t "skill: only touched files"; echo 1 >"$G/f"; touch -t 203001010000 "$G/f"; I=$(ls -i "$G/.git/index"); open changes; is exit "$RC" 1; has reason "$ROOT/err" "there are no uncommitted changes"; is "the index" "$(ls -i "$G/.git/index")" "$I"; echo 2 >"$G/f"
t "skill: ended before its tab is there"; (cd "$G" && exec "$BASH" "$PLUGIN/scripts/open-review.sh" changes) >"$ROOT/out" 2>"$ROOT/err" & HOOK=$!; for _ in {1..60}; do [ -n "$(ls "$STUB/labels" 2>/dev/null)" ] && break; sleep 0.1; done; sleep 0.3; kill -TERM "$HOOK"; wait "$HOOK" 2>/dev/null; clean
t "skill: staged"; git -C "$G" add f; view -; open staged; is exit "$RC" 0; seen "[\"staged\",false,\"$G\",\"\",null]"; git -C "$G" reset -q
t "skill: a file, with CDPATH set"; mkdir -p "$G/docs" "$ROOT/elsewhere/docs"; echo x >"$G/docs/x.md"; view -; export CDPATH=".:$ROOT/elsewhere"; open docs/x.md; unset CDPATH; is exit "$RC" 0; is path "$(jq -r .path "$ROOT/seen/1/request.json")" "$G/docs/x.md"; rm -r "$G/docs"
t "skill: branch"; view -; open branch; seen "[\"branch\",false,\"$G\",\"\",null]"; t "skill: branch and base"; view -; open branch base; seen "[\"branch\",false,\"$G\",\"\",\"refs/heads/base\"]"; t "skill: a base that would move"; git -C "$G" commit -q --allow-empty -m 2; view -; open branch HEAD~1; seen "[\"branch\",false,\"$G\",\"\",\"$(git -C "$G" rev-parse HEAD~1)\"]"; git -C "$G" reset -q --soft HEAD~1; t "skill: wrong base"; open branch nope; is exit "$RC" 1; has reason "$ROOT/err" "no commit or branch"
t "skill: a file"; view -; AT="$ROOT/proj" open docs/specs/a.md; is exit "$RC" 0; seen "[\"doc\",false,\"$ROOT/proj/docs/specs\",\"$A\",null]"; clean
t "skill: a missing file"; open no.md; is exit "$RC" 1; has reason "$ROOT/err" "no.md: file not found"; open f; has reason "$ROOT/err" "“f” is neither changes"
t "skill: no view"; open changes; is exit "$RC" 1; has reason "$ROOT/err" "the review view did not answer"; clean
t "skill: refused"; view '{"outcome":"refused","reason":"no space"}'; open changes; is exit "$RC" 1
t "skill: not in a repository"; AT="$ROOT" open changes; is exit "$RC" 1; has reason "$ROOT/err" "is not in a git repository"
t end
[ "$fail" = 0 ] && echo "all passed"
exit "$fail"
