#!/usr/bin/env bash
# Run: bash plugins/plannotator-review/tests/plannotator-review.test.sh [plan|question|skill|send|end] (needs pgrep besides what the plugin needs)
# With a stand-in for hc, which really starts the program, and one for plannotator-tui, which does what the test tells it.
if [ $# = 0 ]; then # every group has a folder of its own, so they run side by side
  fail=0 pids=()
  for g in plan question skill send end; do "$BASH" "$0" "$g" & pids+=($!); done
  for p in "${pids[@]}"; do wait "$p" || fail=1; done
  [ "$fail" = 0 ] && echo "all passed"
  exit "$fail"
fi
GROUP="$1"
SOURCE="$(cd "$(dirname "$0")/.." && pwd)"
ROOT=$(mktemp -d) && ROOT=$(cd "$ROOT" && pwd -P) || exit 1
PLUGIN="$ROOT/plannotator-review"; cp -R "$SOURCE" "$PLUGIN" || exit 1 # pkill by path must not reach a review that is really open
stop_all() { pkill -9 -f "${ROOT:?}/" 2>/dev/null; }
trap 'stop_all; rm -rf "${ROOT:?}"' EXIT
export HOME="$ROOT/home" TMPDIR="$ROOT/tmp" CLAUDE_PROJECT_DIR="$ROOT/proj" HC_TERMINAL_ID=t1 STUB="$ROOT/stub" GIT_CONFIG_GLOBAL=/dev/null
unset XDG_STATE_HOME XDG_CONFIG_HOME XDG_DATA_HOME CLAUDE_CODE_SESSION_ID "${!PLANNOTATOR_@}" "${!HERDR_@}" "${!REX_@}"
STATE="$HOME/.local/state/plannotator-reviews"
mkdir -p "$HOME" "$TMPDIR" "$ROOT/proj/docs/specs" "$ROOT/other/docs" "$ROOT/bin"
cat >"$ROOT/bin/hc" <<'S'
#!/usr/bin/env bash
# Terminals are folders in $STUB/terms: argv0, pid, where
input() { printf 'hi\r\n──────\r\n❯\302\240'"$1"'\r\n'"${2:-──────}"'\r\n  footer\033[3;'"${3:-3}"'H\033[0m\033]7501;state=idle:app=claude-code\033\\\033[1;1Hworking'; }
[ "$1" != input ] || { input "${@:2}"; exit; }
echo "$*" >>"$STUB/calls"
[ ! -e "$STUB/hang" ] || exec sleep 60
[ ! -e "$STUB/slow" ] || sleep 5
T="${STUB:?}/terms"
case "$1" in
  get)
    if [ "$2" = t1 ]; then
      [ ! -e "$STUB/unknown" ] || exit 3
      [ -e "$STUB/no-window" ] && w="" || w='"where":"a / 1","herdr.space":"sp1"'
      echo "{\"state\":\"live\",\"labels\":{$w},\"reported\":$([ -e "$STUB/silent" ] && echo false || echo true),\"status\":{\"state\":\"$([ -e "$STUB/blocked" ] && echo blocked || echo idle)\"},\"foreground\":{\"pid\":$(cat "$STUB/claude")}}"
    else
      [ -d "$T/$2" ] || exit 3
      [ -e "$T/$2/where" ] && w='"where":"a / 2"' || w=""
      echo "{\"state\":\"live\",\"labels\":{$w},\"argv\":[\"$(cat "$T/$2/argv0")\"]}"
    fi ;;
  run)
    while [ "$1" != -- ]; do
      case "$1" in --name) n="$2" ;; --cwd) cd "$2" || exit 1 ;; esac
      shift
    done
    shift
    [ ! -e "$STUB/taken" ] || { echo '{"error":{"message":"the name is taken"}}'; exit 1; }
    mkdir -p "$T/$n"; echo "$1" >"$T/$n/argv0"
    (
      umask 022; set -m # a process group of its own, as in a terminal. The program gets the environment of the core
      env -i PATH=/usr/bin:/bin HOME=/core STUB="$STUB" HC_TERMINAL_ID="$n" HERDR_ENV=1 PLANNOTATOR_TUI_DELIVER_TO=x OSC7577_TOKEN=x "$@" </dev/null >"$STUB/out.$n" 2>&1 &
      echo $! >"$T/$n/pid"
      [ -e "$STUB/no-tab" ] || { sleep 0.2; : >"$T/$n/where"; }
      wait $!; rc=$?
      # Herdr puts a shell in place of a program that was killed; --rm removes others
      if [ "$rc" -gt 128 ] && [ -d "$T/$n" ]; then echo /bin/zsh >"$T/$n/argv0"; else rm -rf "${T:?}/${n:?}"; fi
    ) >/dev/null 2>&1 &
    echo "{\"address\":\"$n\"}" ;;
  attach)
    s="$STUB/screen"; [ -e "$s" ] || { s="$STUB/screen.empty"; input '\033[0m\033[7m \033[0m' >"$s"; }
    cat "$s"; exec sleep 60 ;;
  read) [ -d "$T/$2" ] || exit 3; grep -o drawn "$STUB/out.$2" ;;
  kill) p=$(cat "$T/$2/pid"); rm -rf "${T:?}/${2:?}"; kill -HUP -- "-$p"; sleep 0.2; kill -KILL -- "-$p" ;;
  send)
    [ -z "$HC_TERMINAL_ID" ] || echo tagged >>"$STUB/tagged"
    [ ! -e "$STUB/prompt" ] || exit 9
    [ ! -e "$STUB/draft" ] || exec sleep 60
    printf '%s\n' "$3" >>"$STUB/sent" ;;
esac 2>/dev/null
S
cat >"$ROOT/bin/plannotator-tui" <<'S'
#!/usr/bin/env bash
# The n-th one does what $STUB/do/<n> says, and keeps in $STUB/tui/<n> how it was started
n=1; mkdir -p "$STUB/tui"; until mkdir "$STUB/tui/$n" 2>/dev/null; do n=$((n + 1)); done; me="$STUB/tui/$n"
printf '%s\n' "$@" >"$me/args"; env >"$me/env"; pwd -P >"$me/cwd"; for file; do :; done
result=""; prev=""; for a; do [ "$prev" != --result-file ] || result="$a"; prev="$a"; done
[ ! -f "$file" ] || cp "$file" "$me/document"
decide() { printf '%s' "$1" >"$result.x"; mv "$result.x" "$result"; exit 0; }
send() { echo drawn; printf '%s' "$1" | sh -c "$PLANNOTATOR_TUI_DELIVER_CMD" >>"$me/said" 2>&1; echo $? >>"$me/said.code"; }
stay() { echo drawn; : >"$me/open"; while :; do sleep 0.2; done; }
[ -e "$STUB/do/$n" ] || stay
. "$STUB/do/$n"
S
chmod +x "$ROOT"/bin/*
BASE_PATH="$PATH"; PATH="$ROOT/bin:$PATH"
fail=0 TOOK=0
A="$ROOT/proj/docs/specs/a.md" B="$ROOT/proj/docs/specs/b.md"
t() { NAME="$GROUP: $1"; stop_all; rm -rf "${STUB:?}" "${STATE:?}"; mkdir -p "$STUB/do"; echo $$ >"$STUB/claude"; echo one >"$A"; echo one >"$B"; }
is() { [ "$2" = "$3" ] || { fail=1; echo "$NAME: $1: want [$3], got [$2]"; }; }
has() { case "$(cat "$2" 2>/dev/null)" in *"$3"*) ;; *) fail=1; echo "$NAME: $1: no [$3] in: $(head -c 600 "$2" 2>/dev/null)" ;; esac; }
until_() { local n=0; until eval "$1"; do n=$((n + 1)); [ "$n" -lt $((${2:-10} * 10)) ] || { fail=1; echo "$NAME: in vain: $1"; return 1; }; sleep 0.1; done; }
does() { local n=0 s; for s; do n=$((n + 1)); printf '%s\n' "$s" >"$STUB/do/$n"; done; } # what plannotator-tui does, one after the other
decide() { printf 'decide %q' "$(jq -nc --arg d "$1" --arg f "${2:-}" '{decision: $d} + if $f == "" then {} else {feedback: $f} end')"; }
APPROVE=$(decide approved) QUIT=$(decide dismissed)
run() { local s=$SECONDS; "$BASH" "$PLUGIN/scripts/$1.sh" "${@:2}" >"$ROOT/out" 2>"$ROOT/err"; RC=$?; TOOK=$((SECONDS - s)); }
plan_event() { # $1 = its file, $2 = its text, $3 = more of the event
  jq -n --arg f "$1" --arg p "${2-text}" --arg c "$ROOT/proj" "{session_id: \"s1\", cwd: \$c, tool_name: \"ExitPlanMode\", tool_input: ({plan: \$p} + if \$f == \"\" then {} else {planFilePath: \$f} end)} ${3:-}" >"$ROOT/event"
}
plan() { plan_event "$@"; run plan <"$ROOT/event"; }
GATE='["Approve","Revise","Stop"]' PLAIN='["One","Two"]'
ask_event() { # $1 = cwd, then a question and its option labels as JSON, for each question
  local cwd="$1"; shift
  jq -n --arg c "$cwd" '
    [$ARGS.positional | range(0; length; 2) as $i | {question: .[$i], header: "Spec", multiSelect: false,
      options: (.[$i + 1] | fromjson | map({label: ., description: "Go"}))}]
    | {session_id: "s1", cwd: $c, tool_input: {questions: ., metadata: {source: "x"}}, tool_use_id: "t"}' --args "$@" >"$ROOT/event"
}
ask_all() { ask_event "$@"; run question <"$ROOT/event"; }
ask() { ask_all "${3:-$ROOT/proj}" "$1" "${2:-$GATE}"; }
quiet() { is exit "$RC" 0; is output "$(cat "$ROOT/out" "$ROOT/err")" ""; }
shown() { is documents "$(for f in "$STUB"/tui/*/args; do tail -n 1 "$f"; done 2>/dev/null)" "$1"; }
no_folder() { [ -z "$(ls "$STATE" 2>/dev/null)" ]; }
no_process() { [ -z "$(pgrep -f "$ROOT/")" ]; }
clean() { is folders "$(ls "$STATE" 2>/dev/null)" ""; until_ no_process "${1:-4}" || pgrep -fl "$ROOT/"; is terminals "$(ls "$STUB/terms" 2>/dev/null)" ""; }
in_time() { [ "$TOOK" -le 15 ] || { fail=1; echo "$NAME: took $TOOK s"; }; }
plan_prompt() { # $1 = the reason: the usual prompt, which shows it, with the plan as it was
  is exit "$RC" 0; in_time
  is "wrong in the output" "$(jq -rs --arg r "$1" --slurpfile event "$ROOT/event" '
    def check(what; ok): if ok then empty else what end; .[0].hookSpecificOutput as $h
    | [check("one object"; length == 1), check("decision"; $h.hookEventName == "PreToolUse" and $h.permissionDecision == "ask"),
       check("reason"; $h.permissionDecisionReason | startswith("Not reviewed in plannotator-tui: ") and contains($r)), check("systemMessage"; .[0].systemMessage | contains($r)),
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
          | check("original text"; endswith("] " + $q)), (rtrimstr($q) | check("reason in the question"; startswith("[Not reviewed in plannotator-tui: ") and contains($r | gsub("\n"; " ")))
            , check("one line"; contains("\n") | not))),
        check("the rest"; reduce $at[] as $i ($new; .questions[$i].question = $old.questions[$i].question) == $old)
      ] | join(", ")' "$ROOT/out" 2>&1)" ""
}
context() { # notes for Claude without a decision, in $ROOT/context
  is exit "$RC" 0; is stderr "$(cat "$ROOT/err")" ""
  jq -r '.hookSpecificOutput | select(.hookEventName == "PreToolUse" and (keys == ["additionalContext", "hookEventName"])) | .additionalContext' "$ROOT/out" >"$ROOT/context"
}
warned() { # without jq there is only a message, and the usual prompt
  is exit "$RC" 0; in_time; is stderr "$(cat "$ROOT/err")" ""
  is output "$(cat "$ROOT/out")" '{"systemMessage":"Not reviewed in plannotator-tui: jq failed or is not installed"}'
}
CLOSED="closed without a decision; no comments were sent"
slim() { # a search path with everything but $1
  rm -rf "${ROOT:?}/slim"; mkdir "$ROOT/slim"; local d f IFS=:
  for d in $BASE_PATH; do ln -s "$d"/* "$ROOT/slim/"; done 2>/dev/null; rm -f "$ROOT/slim/$1" # the first of a name stays
  for f in hc plannotator-tui; do [ "$1" = "$f" ] || ln -sf "$ROOT/bin/$f" "$ROOT/slim/$f"; done
}
elsewhere() { [ -x "/opt/homebrew/bin/$1" ] || [ -x "/usr/local/bin/$1" ]; } # then the plugin rightly finds it

group_plan() {
  t "approved"; printf '# Fix the login\n\ntext\n' >"$A"; does "$APPROVE"; plan "$A"; quiet; shown "$A"; is "the plan" "$(cat "$A")" $'# Fix the login\n\ntext'; clean
  is arguments "$(sed '4s/.*/file/' "$STUB/tui/1/args")" $'--gate\n--json\n--result-file\nfile\n'"$A"; is folder "$(cat "$STUB/tui/1/cwd")" "$ROOT/proj/docs/specs"
  has "the title, then the report" "$STUB"/out.* $'\033]2;Plan: Fix the login\007\033]7501;state=blocked:app=review\033\\'
  has "how it starts" "$STUB/calls" "run --bg --json --rm --no-parent --no-notify --label herdr.space=sp1 --name review-plan-fix-the-login-"
  t "its environment"; does "$APPROVE"; LANG=C EDITOR=ed XDG_DATA_HOME="$ROOT/data" PLANNOTATOR_DATA_DIR=/p PLANNOTATOR_TUI_THEME=dark PLANNOTATOR_TUI_DELIVER_CMD=bad plan "$A"; quiet
  is environment "$(grep -E '^(HOME|LANG|EDITOR|XDG_|PLANNOTATOR|HERDR|REX)' "$STUB/tui/1/env" | sort)" "$(printf '%s\n' EDITOR=ed HOME="$HOME" LANG=C PLANNOTATOR_DATA_DIR=/p PLANNOTATOR_TUI_THEME=dark XDG_DATA_HOME="$ROOT/data")"
  t "comments"; does "$(decide annotated "# Annotations on a.md"$'\n\n'"## Annotation 1 (line 3)"$'\n'"why?")"; plan "$A"; is exit "$RC" 2; is stdout "$(cat "$ROOT/out")" ""
  has comments "$ROOT/err" $'## Annotation 1 (line 3)\nwhy?'; has "what to do" "$ROOT/err" "Then call ExitPlanMode again"; clean
  t "approved with notes"; does "$(decide approved 'mind $(touch x)')"; plan "$A"; quiet; is "the plan" "$(cat "$A")" $'one\n\n\n## Notes from the review\n\nThe user left these notes in plannotator-tui. Take them into account; they ask for no new review.\n\nmind $(touch x)'; clean
  t "approved with notes twice, and a revision in between"
  does "$(decide approved "note one")" "$(decide approved "note two")"
  plan "$A"; quiet; printf '\n## Added by Claude\n\nmore\n' >>"$A"
  plan "$A"; quiet
  is "the plan" "$(cat "$A")" $'one\n\n\n## Notes from the review\n\nThe user left these notes in plannotator-tui. Take them into account; they ask for no new review.\n\nnote two\n\nnote one\n\n## Added by Claude\n\nmore'
  t "approved with notes, and a plan that has the heading's words"
  printf '## Notes from the review\n\nothers\n' >"$A"; does "$(decide approved "mind the gap")"; plan "$A"; quiet
  is "the plan" "$(cat "$A")" $'## Notes from the review\n\nothers\n\n\n## Notes from the review\n\nThe user left these notes in plannotator-tui. Take them into account; they ask for no new review.\n\nmind the gap'
  if [ "$(id -u)" != 0 ]; then t "approved with notes, and a plan that is read-only"; chmod 400 "$A"; does "$(decide approved "mind the gap")"; plan "$A"; context; has notes "$ROOT/context" "mind the gap"; has "what they are" "$ROOT/context" "they ask for no new review"; is "the plan" "$(cat "$A")" one; chmod 600 "$A"; clean; fi
  t "closed"; does "$QUIT"; plan "$A"; plan_prompt "$CLOSED"; clean
  t "an answer that makes no sense"; does 'decide nonsense'; plan "$A"; plan_prompt "no usable answer"; clean
  t "plannotator-tui is too old"; does 'printf "plannotator_tui: unknown flag --result-file\nusage:\n  more\n" >&2; exit 1'; plan "$A"; plan_prompt "plannotator_tui: unknown flag --result-file"; is "no usage" "$(grep -c 'usage' "$ROOT/out")" 0; clean
  t "plannotator-tui fails and says nothing"; does 'exit 3'; plan "$A"; plan_prompt "ended with exit code 3"
  t "a plan that is only in the call"; does "$APPROVE"; plan "" "# From the call"; quiet; is document "$(cat "$STUB/tui/1/document")" "# From the call"; clean
  t "the same with notes"; does "$(decide approved "mind the gap")"; plan "" "# From the call"; context; has notes "$ROOT/context" "mind the gap"; clean
  t "a subagent's plan"; plan "$A" text '+ {agent_id: "x"}'; quiet; is calls "$(cat "$STUB/calls" 2>/dev/null)" ""
  t "agent_id in the plan's text"; does "$APPROVE"; plan "$A" 'has "agent_id": "x" in it'; quiet; shown "$A"
  t "hostile names and text"; mkdir -p "$ROOT/proj/\$(touch x) \`touch y\`"; H="$ROOT/proj/\$(touch x) \`touch y\`/it's \"\$HOME\".md"; printf '# \033]2;x\007$(touch x) `touch y`\n'"\\n\"'\n" >"$H"
  does "$(decide annotated '$(touch x) `touch y` "$HOME"')"; plan "$H"; is exit "$RC" 2; has comments "$ROOT/err" '$(touch x) `touch y` "$HOME"'; shown "$H"; is document "$(cat "$STUB/tui/1/document")" "$(cat "$H")"; is "files x and y" "$(find "$ROOT" -name x -o -name y)" ""
  has title "$STUB"/out.* $'\033]2;Plan:  ]2;x $(touch x) `touch y`\007\033]7501'; clean
  t "a leading dash"; echo x >"$ROOT/proj/-x.md"; does "$APPROVE"; plan "$ROOT/proj/-x.md"; quiet; shown "$ROOT/proj/-x.md"
  t "access of others"; does 'd=$(dirname "$result"); ls -ld "$d" "$d"/* "$(dirname "$d")" | cut -c5-10 | sort -u >"$me/modes"; '"$APPROVE"; plan "$A"; quiet; is modes "$(cat "$STUB/tui/1/modes")" "------"
  t "50 KB of comments"; LONG=$(printf 'note %04d\n' {1..5200}); does "$(decide annotated "$LONG")"; plan "$A"; is exit "$RC" 2; FILE=$(sed -n 's/^.*All comments are in \(.*\): read that file first.*$/\1/p' "$ROOT/err" | head -n 1)
  has "the file is named first" <(head -c 400 "$ROOT/err") "read that file first"; is "in the file" "$(cat "$FILE")" "$LONG"; is "its access" "$(find "$FILE" -perm 600)" "$FILE"
  touch -t 202001010000 "$FILE"; does "" "$APPROVE"; plan "$A"; quiet; is "after a week" "$(ls "$STATE")" ""

  t "not in Herdr"; HC_TERMINAL_ID="" plan "$A"; plan_prompt "does not run in a Herdr terminal"
  t "no window"; mkdir "$STUB/no-window"; plan "$A"; plan_prompt "no Herdr window is connected"
  t "an unknown terminal"; mkdir "$STUB/unknown"; plan "$A"; plan_prompt "does not know Claude's terminal"
  t "a missing plan"; plan "$ROOT/no.md" ""; plan_prompt "was not found"
  t "an empty plan"; : >"$A"; plan "$A" x; plan_prompt "the file is empty"; clean
  if [ "$(id -u)" != 0 ]; then t "a plan that cannot be read"; chmod 000 "$A"; plan "$A"; plan_prompt "cannot be read"; chmod 600 "$A"; fi
  t "no jq"; slim jq; plan_event "$A" 'a {"plan"} [x] \ " text'; PATH="$ROOT/slim" run plan <"$ROOT/event"; warned
  for tool in hc plannotator-tui; do
    elsewhere "$tool" && continue
    slim "$tool"
    t "no $tool"; PATH="$ROOT/slim" plan "$A"; plan_prompt "$tool was not found"
    t "$tool in ~/.local/bin only"; mkdir -p "$HOME/.local/bin"; cp "$ROOT/bin/$tool" "$HOME/.local/bin/"; does "$APPROVE"; PATH="$ROOT/slim" plan "$A"; quiet; shown "$A"; rm -r "${HOME:?}/.local/bin"
  done
  t "every call of hc takes 5 seconds"; mkdir "$STUB/slow"; plan "$A"; plan_prompt "Herdr did not open a tab in time"; clean 12
}

group_question() {
  t "ordinary question"; ask "Which part of docs/specs/a.md?" "$PLAIN"; quiet; is calls "$(cat "$STUB/calls" 2>/dev/null)" ""
  t "staged gate"; ask "Built docs/specs/a.md" '["Staged","Revise","Stop"]'; quiet; shown ""
  t "no Revise"; ask "Approve docs/specs/a.md?" '["Approve","Stop"]'; quiet; shown ""
  t "no path"; ask "Approve it?"; quiet; shown ""
  t "approved"; does "$APPROVE"; ask "Approve docs/specs/a.md?"; quiet; shown "$A"; has title "$STUB"/out.* $'\033]2;Review: a.md\007'; has name "$STUB/calls" "--name review-a-md-"; clean
  t "approved with notes"; does "$(decide approved "mind the gap")"; ask "Approve docs/specs/a.md?"; context; has notes "$ROOT/context" "mind the gap"; has file "$ROOT/context" "# $A"; is "the file" "$(cat "$A")" one
  t "notes over 9,000 characters"; LONG=$(printf 'note %04d\n' {1..1000}); does "$(decide approved "$LONG")"; ask "Approve docs/specs/a.md?"; context; [ "$(wc -c <"$ROOT/context")" -lt 1000 ] || is "length of the context" long short
  FILE=$(sed -n 's/^The notes are in \(.*\): read that file.*$/\1/p' "$ROOT/context"); has "in the file" "$FILE" "$LONG"; is "its access" "$(find "$FILE" -perm 600)" "$FILE"
  t "comments"; does "$(decide annotated "line 1: no")"; ask "Approve docs/specs/a.md?"; is exit "$RC" 2; has path "$ROOT/err" "# $A"; has comments "$ROOT/err" 'line 1: no'; has "what to do" "$ROOT/err" "Then repeat the whole AskUserQuestion call"; clean
  t "closed"; does "$QUIT"; ask "Approve docs/specs/a.md?"; not_shown "$A: $CLOSED"; clean
  t "label suffix, backticks, repeated path"; does "$APPROVE"; ask "The spec is \`docs/specs/a.md\`. Approve docs/specs/a.md." '["Approve (Recommended)","Revise"]'; quiet; shown "$A"
  for q in "_docs/specs/a.md_" "“docs/specs/a.md”" "«docs/specs/a.md»" "@docs/specs/a.md" "[a.md](docs/specs/a.md)"; do t "around the path: $q"; does "$APPROVE"; ask "Approve $q?"; quiet; shown "$A"; done
  t "longer extension"; ask "Approve docs/specs/a.mdx or a.md_old?"; quiet; shown ""
  t "a space in the path"; P="$ROOT/my big proj"; mkdir -p "$P/docs"; echo x >"$P/docs/my spec.md"; does "$APPROVE"; ask "Approve $P/docs/my spec.md?" "" "$P"; quiet; shown "$P/docs/my spec.md"
  t "home path"; mkdir -p "$HOME/n"; echo x >"$HOME/n/h.md"; does "$APPROVE"; ask "Approve ~/n/h.md?"; quiet; shown "$HOME/n/h.md"
  t "project dir fallback"; does "$APPROVE"; ask "Approve docs/specs/a.md?" "" "$ROOT/other"; quiet; shown "$A"
  t "missing file"; ask "Approve docs/specs/no.md?"; not_shown "docs/specs/no.md: file not found"
  t "path cut at a bracket"; echo x >"$ROOT/proj/s.md"; ask "Approve app/[id]/s.md?"; shown ""; not_shown "/s.md: file not found"
  t "a bracket right before the extension"; ask "Approve app/[id].md?"; not_shown ".md: file not found"
  t "several questions"; ask_all "$ROOT/proj" "Which part of no.md?" "$PLAIN" "Approve no.md?" "$GATE"; not_shown "no.md: file not found" "[1]"
  TWO="Approve docs/specs/a.md and docs/specs/b.md?"
  t "two files, comments on both"; does "$(decide annotated "on a")" "$(decide annotated "on b")"; ask "$TWO"; is exit "$RC" 2; shown "$A"$'\n'"$B"; has both "$ROOT/err" "# $A"$'\n\non a\n\n'"# $B"$'\n\non b'; clean
  t "two files, notes and comments"; does "$(decide approved "on a")" "$(decide annotated "on b")"; ask "$TWO"; is exit "$RC" 2; has both "$ROOT/err" "# $A (approved: these notes ask for no new review of it)"$'\n\non a\n\n'"# $B"$'\n\non b'
  t "two files, notes on both"; does "$(decide approved "on a")" "$(decide approved "on b")"; ask "$TWO"; context; has both "$ROOT/context" "# $A"$'\n\non a\n\n'"# $B"$'\n\non b'
  t "two files, comments and closed"; does "$QUIT" "$(decide annotated "on b")"; ask "$TWO"; is exit "$RC" 2; has skipped "$ROOT/err" "- $A: $CLOSED"; has comments "$ROOT/err" "on b"
  t "two files, notes and closed"; does "$(decide approved "on a")" "$QUIT"; ask "$TWO"; not_shown "$B: $CLOSED"; is notes "$(jq -r .hookSpecificOutput.additionalContext "$ROOT/out" | grep -c '^on a$')" 1
  t "two files, approved and closed"; does "$APPROVE" "$QUIT"; ask "$TWO"; not_shown "$B: $CLOSED"; is notes "$(jq -c .hookSpecificOutput.additionalContext "$ROOT/out")" null
  t "one missing"; does "$APPROVE"; ask "Approve docs/specs/a.md and no.md?"; not_shown "no.md: file not found"; shown "$A"
  t "no Herdr"; HC_TERMINAL_ID="" ask "Approve docs/specs/a.md?"; not_shown "Claude does not run in a Herdr terminal"
  t "no jq for a question"; slim jq; ask_event "$ROOT/proj" "Approve docs/specs/no.md?" "$GATE"; PATH="$ROOT/slim" run question <"$ROOT/event"; warned
  t "no jq, ordinary question"; ask_event "$ROOT/proj" "Which part of docs/specs/a.md?" "$PLAIN"; PATH="$ROOT/slim" run question <"$ROOT/event"; quiet
  t "no jq, and .md only outside the question"; ask_event "$ROOT/my.md" "Approve it?" "$GATE"
  jq '.tool_input.questions[0].options[0].description = "see docs/specs/a.md"' "$ROOT/event" >"$ROOT/event.x"; mv "$ROOT/event.x" "$ROOT/event"
  PATH="$ROOT/slim" run question <"$ROOT/event"; quiet
  t "two files, and no tab opens"; mkdir "$STUB/no-tab"; ask "$TWO"; not_shown "$B: Herdr did not open a tab in time"; is "tries" "$(grep -c '^run' "$STUB/calls")" 1; clean
}

open() { (cd "${AT:-$G}" && "$BASH" "$PLUGIN/scripts/open-review.sh" "$@" >"$ROOT/out" 2>"$ROOT/err"); RC=$?; }
g() { git -C "$G" -c user.name=T -c user.email=t@example.invalid "$@"; }
repo() { # a repository that was cloned, on a branch with a commit
  G="$ROOT/repo"; git init -q "$ROOT/origin"
  git -C "$ROOT/origin" symbolic-ref HEAD refs/heads/trunk; git -C "$ROOT/origin" -c user.name=T -c user.email=t@example.invalid commit -q --allow-empty -m 0
  git clone -q "$ROOT/origin" "$G"; echo 1 >"$G/f"; g add f; g commit -qm 1; g branch base; g checkout -qb work; echo 2 >"$G/f2"; g add f2; g commit -qm 2
}
opened() { is exit "$RC" 0; is stderr "$(cat "$ROOT/err")" ""; has next "$ROOT/out" "end your turn now"; is arguments "$(tr '\n' ' ' <"$STUB/tui/1/args")" "$1 "; }
refused() { is exit "$RC" 1; has reason "$ROOT/err" "No review was opened: $1"; is folders "$(ls "$STATE" 2>/dev/null)" ""; is output "$(cat "$ROOT/out")" ""; }
group_skill() {
  repo
  t "nothing to show"; open changes; refused "there are no uncommitted changes"; open staged; refused "there are no staged changes"; is "terminals" "$(grep -c '^run' "$STUB/calls")" 0
  t "nothing on the branch"; g checkout -q base; open branch base; refused "nothing has changed since the branch left “base”"; g checkout -q work
  t "changes"; echo 3 >"$G/f"; mkdir -p "$G/sub"; AT="$G/sub" open; opened "review --gate --unstaged $G"; has title "$STUB"/out.* $'\033]2;Review: changes\007'; is folder "$(cat "$STUB/tui/1/cwd")" "$G"
  t "only touched files"; echo 1 >"$G/f"; touch -t 203001010000 "$G/f"; I=$(ls -i "$G/.git/index"); open changes; refused "there are no uncommitted changes"; is "the index" "$(ls -i "$G/.git/index")" "$I"
  t "a new file"; echo 1 >"$G/new"; AT="$G/sub" open changes; opened "review --gate --unstaged $G"; rm "$G/new"; echo 3 >"$G/f"
  t "staged"; g add f; open staged; opened "review --gate --staged $G"; has title "$STUB"/out.* $'\033]2;Review: staged changes\007'; g reset -q
  t "the default base"; open branch; opened "review --gate --base refs/remotes/origin/trunk $G"; has title "$STUB"/out.* $'\033]2;Review: branch against origin/trunk\007'
  t "the default base of the branch's own remote"; g remote add fork "$ROOT/origin"; g fetch -q fork; g update-ref refs/remotes/fork/other refs/remotes/fork/trunk; g symbolic-ref refs/remotes/fork/HEAD refs/remotes/fork/other; g config branch.work.remote fork; open branch; opened "review --gate --base refs/remotes/fork/other $G"; g remote remove fork
  t "a named base"; open branch base; opened "review --gate --base refs/heads/base $G"
  t "a base that would move"; open branch HEAD~1; opened "review --gate --base $(g rev-parse HEAD~1) $G"; has title "$STUB"/out.* "Review: branch against $(g rev-parse --short HEAD~1)"
  for b in HEAD @ work; do t "a base that is this branch: $b"; open branch "$b"; opened "review --gate --base $(g rev-parse HEAD) $G"; done
  t "a wrong base"; open branch nope; refused "there is no commit or branch “nope”"; open branch --all; refused "there is no commit or branch"
  t "no common commit"; g checkout -q --orphan alone; g commit -qm x; open branch base; refused "this branch and “base” have no commit in common"; g checkout -qf work; echo 3 >"$G/f"
  t "no default base"; g remote remove origin; open branch; refused "this repository does not say what its default branch is"
  t "a Markdown file, with CDPATH set"; mkdir -p "$G/docs" "$ROOT/elsewhere/docs"; echo x >"$G/docs/my x.md"; export CDPATH=".:$ROOT/elsewhere"; open "docs/my x.md"; unset CDPATH; opened "$G/docs/my x.md"; has title "$STUB"/out.* $'\033]2;Review: my x.md\007'; rm -r "${G:?}/docs"
  t "not a Markdown file"; open no.md; refused "no.md: file not found"; open f; refused "“f” is neither changes"; : >"$G/e.md"; open e.md; refused "e.md: the file is empty"; rm "$G/e.md"
  t "not in a repository"; AT="$ROOT" open changes; refused "$ROOT is not in a git repository"
  t "plannotator-tui refuses"; does 'printf "plannotator_tui: unknown flag --unstaged\nusage:\n" >&2; exit 1'; open changes; refused "plannotator_tui: unknown flag --unstaged"; clean
  t "plannotator-tui refuses late"; does 'sleep 4; echo "the diff is too large" >&2; exit 1'; open changes; refused "the diff is too large"; clean
  t "its tab is closed while it loads"; does 'sleep 60'; (cd "$G" && exec "$BASH" "$PLUGIN/scripts/open-review.sh" changes) >"$ROOT/out" 2>"$ROOT/err" & HOOK=$!; until_ '[ -e "$STUB/tui/1/env" ]'; "$ROOT/bin/hc" kill "$(ls "$STUB/terms")"; wait "$HOOK"; RC=$?; refused "$CLOSED"; clean
  t "git takes 14 seconds"; printf '#!/bin/sh\n[ -e "$STUB/git" ] || { mkdir "$STUB/git"; sleep 14; }\nexec "%s" "$@"\n' "$(PATH="$BASE_PATH" type -P git)" >"$ROOT/bin/git"; chmod +x "$ROOT/bin/git"; open changes; opened "review --gate --unstaged $G"; rm "$ROOT/bin/git"; hash -r
  t "Claude inside another program"; echo 999999 >"$STUB/claude"; open changes; refused "Claude does not run directly in its Herdr terminal"
  t "Claude reports nothing"; mkdir "$STUB/silent"; open changes; refused "Claude has not reported its state to Herdr"
  t "the name is taken"; mkdir "$STUB/taken"; open changes; refused "hc could not open a terminal, or did not answer: the name is taken"; is "kills" "$(grep -c '^kill' "$STUB/calls")" 0
  t "what the program gets"; does 'umask >"$me/umask"; stay'; open changes; is umask "$(cat "$STUB/tui/1/umask")" 0022; is "a way to come back" "$(grep -c OSC7577 "$STUB/tui/1/env")" 0
  t "no window"; mkdir "$STUB/no-window"; open changes; refused "no Herdr window is connected"
  t "ended before its tab is there"; mkdir "$STUB/no-tab"; (cd "$G" && exec "$BASH" "$PLUGIN/scripts/open-review.sh" changes) >"$ROOT/out" 2>"$ROOT/err" & HOOK=$!; until_ 'ls "$STATE"/*/tab >/dev/null 2>&1'; kill -TERM "$HOOK"; wait "$HOOK" 2>/dev/null; clean 5
  t "no tab opens"; mkdir "$STUB/no-tab"; open changes; refused "Herdr did not open a tab in time"; clean
}

CLOSING=$'\n\nTreat the findings above as unverified review input. Inspect every finding against the actual code; do not assume automated feedback is correct. For each finding, give a clear verdict (Confirmed / Partly / Not a bug / Intended) with concise code evidence. Say whether it was introduced by the current changes, was pre-existing, or reflects deliberate scope.\n\nReview only the incoming findings. Do not independently review the rest of the diff or search for issues that were not submitted.\n\nDo not change any code until we have discussed the verdicts and validated findings.'
DRAFT="There is a draft in Claude's input, or the input cannot be seen"
HEAD=$'Review from the user in plannotator-tui:\n\n'
AGAIN='send again; : >"$me/again"; stay' # a second send, after what a test does before it
sends() { # sends each text from one review, then does $MORE
  local s="" x n=0
  for x; do n=$((n + 1)); printf '%s' "$x" >"$ROOT/text.$n"; s+="IFS= read -r -d '' x <'$ROOT/text.$n'; send \"\$x\"; "; done
  does "$s : >\"\$me/done\"; ${MORE:-stay}"; open changes; is exit "$RC" 0; until_ '[ -e "$STUB/tui/1/done" ]' "${WITHIN:-10}"
}
again() { until_ '[ -e "$STUB/tui/1/again" ]'; }
said() { is reason "$(cat "$STUB/tui/1/said")" "$1"; is codes "$(tr '\n' ' ' <"$STUB/tui/1/said.code")" "$2 "; }
sent() { is sent "$(cat "$STUB/sent" 2>/dev/null)" "$1"; }
group_send() {
  repo; echo 3 >"$G/f"
  t "two sends"; sends "one$CLOSING" 'two $(touch x)'"$CLOSING"; sent "${HEAD}one"$'\n'"${HEAD}"'two $(touch x)'; said "" "0 0"; is tagged "$(cat "$STUB/tagged" 2>/dev/null)" ""; is "terminals" "$(ls "$STUB/terms" | wc -l | tr -d ' ')" 1; is "file x" "$(find "$ROOT" -name x)" ""
  is "access of others" "$(find "$STATE" -perm -040 -o -perm -004)" ""
  t "the closing text changed by a word"; sends "one${CLOSING/code evidence/evidence}"; sent "${HEAD}one${CLOSING/code evidence/evidence}"
  t "the closing text and a line after it"; sends "one$CLOSING"$'\nx'; sent "${HEAD}one$CLOSING"$'\nx'
  t "the closing text twice"; sends "one$CLOSING$CLOSING"; sent "${HEAD}one$CLOSING"
  t "a prompt, then none"; mkdir "$STUB/prompt"; MORE='until [ ! -e "$STUB/prompt" ]; do sleep 0.1; done; '"$AGAIN" sends "one"; said "Claude shows a prompt" 1; sent ""; rmdir "$STUB/prompt"; again; sent "${HEAD}again"
  t "Claude replaced by a shell or another Claude"; MORE='echo 1 >"$STUB/claude"; '"$AGAIN" sends "one"; again; said "Claude has ended" "0 1"; sent "${HEAD}one"
  t "Claude's terminal is gone"; MORE='mkdir "$STUB/unknown"; '"$AGAIN" sends "one"; again; said "Claude has ended" "0 1"
  t "Claude no longer reports its state"; MORE='mkdir "$STUB/silent"; '"$AGAIN" sends "one"; again; said "Claude does not report its state to Herdr" "0 1"; sent "${HEAD}one"
  t "over 100,000 bytes"; LONG=$(printf 'Нотатка %04d\n' {1..7000}); sends "$LONG$CLOSING"; FILE=$(sed -n 's/^The comments are in \(.*\): read that file\.$/\1/p' "$STUB/sent"); is "in the file" "$(cat "$FILE")" "$LONG"; is "its access" "$(find "$FILE" -perm 600)" "$FILE"
  t "from a review of two days ago"; MORE='until [ -e "$STUB/later" ]; do sleep 0.1; done; '"$AGAIN" sends "one"; touch -t 202001010000 "$STATE"/*; BEFORE=$(ls "$STATE"); (. "$PLUGIN/scripts/lib.sh"; leftovers); is "its folder" "$(ls "$STATE")" "$BEFORE"; touch "$STUB/later"; again; sent "${HEAD}one"$'\n'"${HEAD}again"
  t "what is in the input"; mkdir -p "$STATE/d"; jq -n --argjson p $$ '{terminal: "t1", agent: $p}' >"$STATE/d/request.json"
  while IFS='|' read -r want what text next; do
    "$ROOT/bin/hc" input "$text" "$next" >"$STUB/screen"; : >"$STUB/sent"
    echo one | REVIEW_FOLDER="$STATE/d" "$PLUGIN/scripts/send-to-claude" 2>"$ROOT/err"; is "$what: exit" $? "$want"
    [ "$want" = 1 ] || { sent "${HEAD}one"; continue; }
    sent ""; is "$what: reason" "$(cat "$ROOT/err")" "$DRAFT"
  done <<'E'
0|empty, without focus||
0|placeholder|\033[0m\033[7mT\033[0m\033[2mry "create a file"\033[0m|
0|suggestion, without focus|\033[0m\033[2mrun the tests\033[0m|
1|draft|half a draft\033[0m\033[7m \033[0m|
1|one character|x\033[0m\033[7m \033[0m|
1|draft, cursor at its start|\033[0m\033[7mo\033[0mne line|
1|command with a grey hint|/review\033[0m\033[7m \033[0m\033[2m[file]\033[0m|
1|draft of two lines, cursor in the first|\033[0m\033[7m \033[0m|  second
E
  is "files" "$(ls "$STATE")" d
  t "a prompt that is reported"; mkdir "$STUB/blocked"; sends "one"; said "Claude shows a prompt" 1; sent ""
  t "a screen without an input"; echo hello >"$STUB/screen"; sends "one"; said "$DRAFT" 1; sent ""
  t "a draft"; mkdir "$STUB/draft"; S=$SECONDS; WITHIN=30 sends "one"; [ $((SECONDS - S)) -lt 28 ] || is "time" $((SECONDS - S)) "less than 28"; said "$DRAFT" 1; sent ""
}

waiting() { "$BASH" "$PLUGIN/scripts/${1:-plan}.sh" <"$ROOT/event" >"$ROOT/out" 2>"$ROOT/err" & HOOK=$!; until_ '[ -e "$STUB/tui/1/open" ]'; }
hook_ends() { until_ '! kill -0 $HOOK' "${1:-15}"; wait "$HOOK"; RC=$?; } 2>/dev/null
# a process in the place of Claude, with the hook as its child; the ":" keeps bash from becoming the hook itself
claude() { ("$BASH" -c '"$0" "$1/scripts/plan.sh" <"$2" >/dev/null 2>&1; :' "$BASH" "$PLUGIN" "$ROOT/event" & echo $! >"$ROOT/claude"; wait) 2>/dev/null & }
group_end() {
  plan_event "$A"
  t "Esc"; waiting; kill -TERM "$HOOK"; hook_ends; clean 5
  t "the hook is killed"; waiting; kill -9 "$HOOK"; hook_ends; until_ no_folder 5; clean
  for s in TERM KILL; do t "$s before the tab is there"; mkdir "$STUB/no-tab"; "$BASH" "$PLUGIN/scripts/plan.sh" <"$ROOT/event" >/dev/null 2>&1 & HOOK=$!; until_ 'ls "$STATE"/*/tab >/dev/null 2>&1'; kill -"$s" "$HOOK"; hook_ends; until_ no_folder 5; clean; shown ""; done
  t "Claude is killed"; claude; until_ '[ -e "$STUB/tui/1/open" ]'; kill -9 "$(cat "$ROOT/claude")"; until_ no_folder 10; clean
  t "Claude is killed before the tab is there"; mkdir "$STUB/slow"; claude; until_ '[ -e "$STUB/calls" ]'; kill -9 "$(cat "$ROOT/claude")"; until_ 'grep -q "^run" "$STUB/calls"' 15; rmdir "$STUB/slow"; until_ '[ -e "$STUB/tui/1/open" ]'; until_ no_folder 10; clean
  t "ps fails"; mkdir -p "$ROOT/no-ps"; printf '#!/bin/sh\nexit 1\n' >"$ROOT/no-ps/ps"; chmod +x "$ROOT/no-ps/ps"; does 'sleep 2; '"$APPROVE"; PATH="$ROOT/no-ps:$PATH" plan "$A"; quiet
  t "Esc at the first of two files"; ask_event "$ROOT/proj" "Approve docs/specs/a.md and docs/specs/b.md?" "$GATE"
  waiting question; kill -TERM "$HOOK"; hook_ends; clean 5; shown "$A"; plan_event "$A"
  t "Esc at the second of two files, after comments on the first"; does "$(decide annotated "on a")"; ask_event "$ROOT/proj" "Approve docs/specs/a.md and docs/specs/b.md?" "$GATE"
  "$BASH" "$PLUGIN/scripts/question.sh" <"$ROOT/event" >"$ROOT/out" 2>"$ROOT/err" & HOOK=$!; until_ '[ -e "$STUB/tui/2/open" ]'; kill -TERM "$HOOK"; hook_ends; until_ no_process 5
  is "access of others" "$(find "$STATE" -type f ! -perm 600)" ""; does "" "" "$(decide annotated "on b")" "$QUIT"
  run question <"$ROOT/event"; is exit "$RC" 2; has both "$ROOT/err" "# $A"$'\n\non a\n\n'"# $B"$'\n\non b'; shown "$A"$'\n'"$B"$'\n'"$B"; clean
  does "$APPROVE" "$APPROVE" "$APPROVE" "$APPROVE" "$APPROVE" "$APPROVE"; run question <"$ROOT/event"; quiet; plan_event "$A"
  t "its folder is removed"; waiting; rm -rf "${STATE:?}"/*; hook_ends 3; clean
  t "the tab is closed"; waiting; "$ROOT/bin/hc" kill "$(ls "$STUB/terms")"; hook_ends; plan_prompt "$CLOSED"; clean
  t "tab.sh is killed, and Herdr starts a shell"; waiting; kill -9 "$(cat "$STUB"/terms/*/pid)"; hook_ends; plan_prompt "$CLOSED"; clean
  t "plannotator-tui is killed"; does 'kill -9 $$'; plan "$A"; plan_prompt "ended with exit code 137"; clean
  t "an answer as the tab goes"; does 'printf %s "{\"decision\":\"annotated\",\"feedback\":\"late\"}" >"$result"; kill -9 "$PPID"; exit'; plan "$A"; is exit "$RC" 2; has comments "$ROOT/err" late
  t "three at once"; ECHO='decide "{\"decision\":\"annotated\",\"feedback\":\"on $(cat "$file")\"}"'; does "$ECHO" "$ECHO" "$ECHO"
  for i in 1 2 3; do echo "text $i" >"$ROOT/p$i.md"; plan_event "$ROOT/p$i.md"; "$BASH" "$PLUGIN/scripts/plan.sh" <<<"$(cat "$ROOT/event")" >/dev/null 2>"$ROOT/err$i" & pids[i]=$!; sleep 0.1; done
  for i in 1 2 3; do wait "${pids[i]}"; is "exit of $i" "$?" 2; has "answer of $i" "$ROOT/err$i" "on text $i"; done; is tabs "$(grep -c '^run' "$STUB/calls")" 3; clean
  G="$ROOT/proj"
  t "a review for which nobody waits is quit"; open docs/specs/a.md; is exit "$RC" 0; sleep 1; is folders "$(ls "$STATE" | wc -l | tr -d ' ')" 1; kill "$(pgrep -f "bash $ROOT/bin/plannotator-tui")"; until_ no_folder 3; clean
  t "its tab is closed"; open docs/specs/a.md; "$ROOT/bin/hc" kill "$(ls "$STUB/terms")"; until_ no_folder 3; clean
  t "leftovers"; mkdir -p "$STATE"/{old,opener,tab,new}; for d in old tab new; do echo '{"pid":999999}' >"$STATE/$d/request.json"; done
  echo "{\"pid\":$$}" >"$STATE/opener/request.json"; echo $$ >"$STATE/tab/tab"; echo 999999 >"$STATE/old/tab"; touch -t 202001010000 "$STATE"/{old,opener,tab}
  does "$APPROVE"; plan "$A"; quiet; is left "$(ls "$STATE" | tr '\n' ' ')" "new opener tab "
  t "long comments of two days ago"; mkdir -p "$STATE"; echo x >"$STATE/comments-1.md"; touch -t "$(date -v-2d +%Y%m%d%H%M 2>/dev/null || date -d '2 days ago' +%Y%m%d%H%M)" "$STATE/comments-1.md"; does "$APPROVE"; plan "$A"; quiet; is left "$(ls "$STATE")" comments-1.md
  t "hc hangs"; mkdir "$STUB/hang"; plan "$A"; plan_prompt "does not answer"
}
"group_$GROUP"
t end
exit "$fail"
