#!/usr/bin/env bash
# Run: bash plugins/spec-review/tests/review-spec.test.sh (needs pgrep besides what the plugin needs)
SOURCE="$(cd "$(dirname "$0")/.." && pwd)" HOOK_PATH="$PATH"
ROOT=$(mktemp -d) && ROOT=$(cd "$ROOT" && pwd -P) || exit 1 # an empty ROOT would remove the current directory
trap 'rm -rf "${ROOT:?}"' EXIT
PLUGIN="$ROOT/spec-review"; cp -R "$SOURCE" "$PLUGIN" || exit 1 # pkill by path must not reach a review that is really open
PLUGINS="$ROOT/my config/plugins" # not under HOME, as with CLAUDE_CONFIG_DIR
export HOME="$ROOT/home" TMPDIR="$ROOT/tmp" CLAUDE_PROJECT_DIR="$ROOT/proj" STUB="$ROOT/stub"
export CLAUDE_PLUGIN_ROOT="$PLUGIN" CLAUDE_PLUGIN_DATA="$PLUGINS/data/spec-review-coding-agent-plugins"
unset HC_TERMINAL_ID CLAUDE_CODE_PLUGIN_SEED_DIR TMUX REVDIFF_TMUX_WINDOW AGENTDECK_INSTANCE_ID
mkdir -p "$HOME" "$TMPDIR" "$ROOT/proj/docs/specs" "$ROOT/other/docs" "$STUB" "$PLUGINS"
# Stub: logs its arguments and where it was found, keeps the old side of a compare, and replies from
# $STUB/<spec basename>.{out,err,rc}. In a Herdr terminal it shows the review and waits for it, as the real one does.
cat >"$ROOT/launch-revdiff.sh" <<'EOF'
#!/usr/bin/env bash
echo "$*" >>"$STUB/calls"
echo "$0" >"$STUB/from"
for a in "$@"; do case "$a" in
  --compare-old=*) cp "${a#*=}" "$STUB/old" ;;
  --only=*|--compare-new=*) n=$(basename "${a#*=}") ;;
esac; done
if [ -n "$HC_TERMINAL_ID" ]; then
  shown=$(herdr-app do terminal.peek --terminal t2 2>&1) || shown=$(herdr-app do terminal.peek --terminal t2 2>&1) ||
    { echo "error: not shown: $shown" >&2; exit 1; }
  trap 'exit 143' TERM
  touch "$STUB/up"
  for _ in {1..75}; do [ ! -f "$STUB/done" ] || break; sleep 0.2; done
fi
cat "$STUB/$n.out" 2>/dev/null
cat "$STUB/$n.err" >&2 2>/dev/null
exit "$(cat "$STUB/$n.rc" 2>/dev/null || echo 0)"
EOF
chmod +x "$ROOT/launch-revdiff.sh"
revdiff_in() { # puts a revdiff plugin in $1; its resolver prefers an override in the data directory, as the real one does
  local s="$1/.claude-plugin/skills/revdiff/scripts"
  mkdir -p "$s" && cp "$ROOT/launch-revdiff.sh" "$s"
  # shellcheck disable=SC2016 # expands in the resolver
  printf '#!/bin/sh\nfor d in "$2/scripts" "%s"; do [ -x "$d/$1" ] && { echo "$d/$1"; exit; }; done; exit 1\n' "$s" >"$s/resolve-launcher.sh"
  chmod +x "$s/resolve-launcher.sh"
}
record() { echo "{\"plugins\":{\"revdiff@revdiff\":[{\"installPath\":\"$1\"}]}}" >"$PLUGINS/installed_plugins.json"; }
revdiff_in "$ROOT/plugin"; record "$ROOT/plugin"

A="$ROOT/proj/docs/specs/a.md" B="$ROOT/proj/docs/specs/b.md"
fail=0 COMPACT=""
t() { NAME="$1"; rm -rf "${STUB:?}" "${TMPDIR:?}"; mkdir -p "$STUB" "$TMPDIR"; echo one >"$A"; echo one >"$B"; }
reply() { printf '%s' "$3" >"$STUB/$1.out"; echo "$2" >"$STUB/$1.rc"; printf '%s' "${4:-}" >"$STUB/$1.err"; }
hook() { PATH="$HOOK_PATH" "$BASH" "$PLUGIN/scripts/review-spec.sh" >"$ROOT/out" 2>"$ROOT/err"; RC=$?; }
GATE='["Approve","Revise","Stop"]' PLAIN='["One","Two"]'
ask_all() { # $1 = cwd, then a question and its option labels as JSON, for each question
  local cwd="$1"; shift
  rm -f "$STUB/calls"
  jq ${COMPACT:+"$COMPACT"} -n --arg c "$cwd" '
    [$ARGS.positional | range(0; length; 2) as $i | {question: .[$i], header: "Spec", multiSelect: false,
      options: (.[$i + 1] | fromjson | map({label: ., description: "Go"}))}]
    | {session_id: "s1", cwd: $c, tool_input: {questions: ., metadata: {source: "x"}}, tool_use_id: "t"}' --args "$@" >"$ROOT/event"
  hook <"$ROOT/event"
}
ask() { ask_all "${3:-$ROOT/proj}" "$1" "${2:-$GATE}"; } # $1 = question, $2 = option labels as JSON, $3 = cwd
is() { [ "$2" = "$3" ] || { fail=1; echo "$NAME: $1: want [$3], got [$2]"; }; }
has() { case "$(cat "$2" 2>/dev/null)" in *"$3"*) ;; *) fail=1; echo "$NAME: $1: no [$3] in: $(cat "$2" 2>/dev/null)" ;; esac; }
calls() { is calls "$(cat "$STUB/calls" 2>/dev/null)" "$1"; }
quiet() { is exit "$RC" 0; is output "$(cat "$ROOT/out" "$ROOT/err")" ""; }
not_shown() { # $1 = reason, $2 = which questions have it in their text, as JSON; nothing else may change
  is exit "$RC" 0
  is "wrong in the output" "$(jq -rs --arg r "$1" --argjson at "${2:-[0]}" --slurpfile event "$ROOT/event" '
    def check(what; ok): if ok then empty else what end;
    $event[0].tool_input as $old | .[0].hookSpecificOutput as $h | $h.updatedInput as $new
    | [ check("one object"; length == 1),
        check("systemMessage"; .[0].systemMessage | contains($r)),
        check("decision"; $h.hookEventName == "PreToolUse" and $h.permissionDecision == "ask"),
        check("which questions"; [$old.questions | keys[] | select($new.questions[.].question != $old.questions[.].question)] == $at),
        ($at[] | $old.questions[.].question as $q | $new.questions[.].question
          | check("original text"; endswith("] " + $q))
          , (rtrimstr($q) | check("reason in the question"; startswith("[Not reviewed in revdiff: ") and contains($r | gsub("\n"; " ")))
            , check("one line"; contains("\n") | not))),
        check("the rest"; reduce $at[] as $i ($new; .questions[$i].question = $old.questions[$i].question) == $old)
      ] | join(", ")' "$ROOT/out" 2>&1)" ""
}
only() { echo "--only=$1 --collapsed --wrap"; }

t "ordinary question"; ask "Which part of docs/specs/a.md?" '["One","Two"]'; quiet; calls ""
t "staged gate"; ask "Built docs/specs/a.md" '["Staged","Revise","Stop"]'; quiet; calls ""
t "no path"; ask "Approve it?"; quiet; calls ""

t "clean quit"; ask "Approve docs/specs/a.md?"; quiet; calls "$(only "$A")"
t "label suffix, backticks, repeated path"
ask "The spec is \`docs/specs/a.md\`. Approve docs/specs/a.md." '["Approve (Recommended)","Revise"]'; quiet; calls "$(only "$A")"
t "italics"; ask "Approve _docs/specs/a.md_?"; quiet; calls "$(only "$A")"
t "curly quotes"; ask "Approve “docs/specs/a.md”?"; quiet; calls "$(only "$A")"
t "other quotes, @-mention"; for q in "«docs/specs/a.md»" "„docs/specs/a.md“" "「docs/specs/a.md」" "@docs/specs/a.md"; do ask "Approve $q?"; quiet; calls "$(only "$A")"; done
t "longer extension"; ask "Approve docs/specs/a.mdx or a.md_old?"; quiet; calls ""
t "text without a space after the path"; ask "docs/specs/a.mdを承認しますか？"; quiet; calls "$(only "$A")"
t "bare name beside the path"
for q in "[a.md](docs/specs/a.md)" "a.md (docs/specs/a.md)" "docs/specs/a.md, or a.md for short"; do ask "Approve $q?"; quiet; calls "$(only "$A")"; done
ask "Approve [no.md](docs/no.md)?"; calls ""; not_shown "docs/no.md: file not found"; has "only the path" "$ROOT/out" "revdiff: docs/no.md: file not found]"
t "space in the project path"; P="$ROOT/my big proj"; mkdir -p "$P/docs"; echo x >"$P/docs/s.md"
ask "Approve $P/docs/s.md?" "" "$P"; quiet; calls "$(only "$P/docs/s.md")"
t "space in the spec's own path"; echo x >"$ROOT/proj/docs/my spec.md"; echo x >"$ROOT/proj/spec.md"
ask "Approve docs/my spec.md?"; quiet; calls "$(only "$ROOT/proj/docs/my spec.md")"
ask "See docs/specs/a.md, then approve \`docs/my spec.md\`."; quiet; calls "$(only "$A")"$'\n'"$(only "$ROOT/proj/docs/my spec.md")"
ask "Approve the new spec.md and docs/specs/a.md?"; quiet; calls "$(only "$ROOT/proj/spec.md")"$'\n'"$(only "$A")"
t "bracket and space in the project path"; P="$ROOT/my (big) proj"; mkdir -p "$P/docs"; echo x >"$P/docs/s.md"
ask "Approve $P/docs/s.md?" "" "$P"; quiet; calls "$(only "$P/docs/s.md")"
t ".md inside a path"; mkdir -p "$ROOT/proj/x.md.d"; echo x >"$ROOT/proj/x.md.d/s.md"; ask "Approve x.md.d/s.md?"; quiet; calls "$(only "$ROOT/proj/x.md.d/s.md")"
t "only an extension"; ask "Rename them to .md?"; quiet; calls ""
t "home path"; mkdir -p "$HOME/n"; echo x >"$HOME/n/h.md"; ask "Approve ~/n/h.md?"; quiet; calls "$(only "$HOME/n/h.md")"
t "project dir fallback"; ask "Approve docs/specs/a.md?" "" "$ROOT/other"; quiet; calls "$(only "$A")"
t "cwd wins"; mkdir -p "$ROOT/other/docs/specs"; echo x >"$ROOT/other/docs/specs/a.md"
ask "Approve docs/specs/a.md?" "" "$ROOT/other"; quiet; calls "$(only "$ROOT/other/docs/specs/a.md")"

t "missing file"; ask "Approve docs/specs/no.md?"; calls ""; not_shown "docs/specs/no.md: file not found"
t "several questions"
ask_all "$ROOT/proj" "Which part of no.md?" "$PLAIN" "Approve no.md?" "$GATE"; not_shown "no.md: file not found" "[1]"
ask_all "$ROOT/proj" "Approve no.md?" "$GATE" "Which part of no.md?" "$PLAIN"; not_shown "no.md: file not found" "[0]"
ask_all "$ROOT/proj" "Approve no.md?" "$GATE" "Go on?" "$PLAIN" "Approve none.md?" "$GATE"; not_shown "none.md: file not found" "[0,2]"
t "path cut at a bracket"; mkdir -p "$ROOT/proj/app/[id]"; echo x >"$ROOT/proj/app/[id]/s.md"; echo x >"$ROOT/proj/s.md"
ask "Approve app/[id]/s.md?"; calls ""; not_shown "/s.md: file not found"
t "bracket right before the extension"; for q in "spec (v2).md" "[slug].md"; do ask "Approve docs/$q?"; calls ""; not_shown "${q#*[\[(]}: file not found"; done
t "one missing"; ask "Approve docs/specs/a.md and no.md?"; calls "$(only "$A")"; not_shown "no.md: file not found"

t "rounds"; reply a.md 10 $'## a.md:1\nwhy one?'
ask "Approve docs/specs/a.md."; is exit "$RC" 2; calls "$(only "$A")"; is stdout "$(cat "$ROOT/out")" ""
has path "$ROOT/err" "# $A"; has note "$ROOT/err" "why one?"
ask "Approve docs/specs/a.md."; is unchanged "$RC" 2; calls "$(only "$A")"
echo two >"$A"; reply a.md 1 "" "no terminal"
ask "Approve docs/specs/a.md."; not_shown "exit 1): no terminal"
rm "$STUB"/a.md.*
ask "Approve docs/specs/a.md."; quiet; is "old side" "$(cat "$STUB/old")" one
has compare "$STUB/calls" "--compare-new=$A --collapsed --wrap"
ask "Approve docs/specs/a.md."; quiet; calls "$(only "$A")"

t "removed line"; ask "Approve docs/specs/a.md."; quiet
echo two >"$A"; reply a.md 10 $'## a.md:1 (-)\nwhy drop it?'
ask "Approve docs/specs/a.md."; is exit "$RC" 2; has note "$ROOT/err" "why drop it?"
is "previous version" "$(cat "$(sed -n 's/^Previous version: //p' "$ROOT/err")")" one

t "symlinked spec"; ln -sf a.md "$ROOT/proj/docs/specs/link.md"
ask "Approve docs/specs/link.md or $ROOT/proj/docs/specs/link.md?"; quiet; calls "$(only "$A")"

t "private copies"; ask "Approve docs/specs/a.md."; is "readable by others" "$(find "$TMPDIR" -type f \( -perm -004 -o -perm -040 \))" ""

t "copies not in a directory of ours"; mkdir "$ROOT/theirs"; ln -s "$ROOT/theirs" "$TMPDIR/spec-review-$UID"
ask "Approve docs/specs/a.md."; calls ""; not_shown "no private directory at $TMPDIR/spec-review-$UID"; is "copied there" "$(ls "$ROOT/theirs")" ""
t "no temporary directory"; TMPDIR="$ROOT/none" ask "Approve docs/specs/a.md."; calls ""; not_shown "no private directory at $ROOT/none"
t "long notes"; reply a.md 10 "$(printf 'note %04d\n' {1..2000})"
ask "Approve docs/specs/a.md."; is exit "$RC" 2; head -c 2000 "$ROOT/err" >"$ROOT/start"; has instructions "$ROOT/start" "Then repeat the whole AskUserQuestion call"

t "file-level note"; reply a.md 10 $'## a.md (file-level)\nadd limits'
ask "Approve docs/specs/a.md?"; is exit "$RC" 2; has note "$ROOT/err" $'## a.md (file-level)\nadd limits'

t "two specs"; reply a.md 10 "fix a"; reply b.md 1 ""
ask "Approve docs/specs/a.md, docs/specs/b.md?"; is exit "$RC" 2
calls "$(only "$A")"$'\n'"$(only "$B")"; has note "$ROOT/err" "fix a"; has skipped "$ROOT/err" "$B: revdiff failed"

t "all of the error"; reply a.md 1 "" $'error: revdiff not found in PATH\ninstall: see the docs'
ask "Approve docs/specs/a.md?"; not_shown $'exit 1): error: revdiff not found in PATH\ninstall: see the docs'

# Finding the revdiff plugin
CACHE="$PLUGINS/cache/revdiff/revdiff"
lookup() { t "$1"; rm -rf "${PLUGINS:?}"; mkdir -p "$PLUGINS"; }
from() { is exit "$RC" 0; is launcher "$(cat "$STUB/from" 2>/dev/null)" "$1/.claude-plugin/skills/revdiff/scripts/launch-revdiff.sh"; }
no_plugin() { calls ""; not_shown "the revdiff plugin's launcher was not found"; }
lookup "no plugin"; echo '{}' >"$PLUGINS/installed_plugins.json"; ask "Approve docs/specs/a.md?"; no_plugin
lookup "plugin only under HOME"; revdiff_in "$HOME/.claude/plugins/cache/revdiff/revdiff/1.0.0"; ask "Approve docs/specs/a.md?"; no_plugin
lookup "recorded copy first"; record "$ROOT/plugin"; revdiff_in "$CACHE/1.0.0"; ask "Approve docs/specs/a.md?"; from "$ROOT/plugin"
lookup "empty record, highest version"; : >"$PLUGINS/installed_plugins.json"; revdiff_in "$CACHE/0.8.9"; revdiff_in "$CACHE/0.10.0"
ask "Approve docs/specs/a.md?"; from "$CACHE/0.10.0"
lookup "record names a missing directory"; record "$ROOT/nowhere"; revdiff_in "$CACHE/1.0.0"; ask "Approve docs/specs/a.md?"; from "$CACHE/1.0.0"
lookup "beside our cached plugin"; revdiff_in "$ROOT/image/cache/revdiff/revdiff/1.0.0"
CLAUDE_PLUGIN_ROOT="$ROOT/image/cache/coding-agent-plugins/spec-review/abc" ask "Approve docs/specs/a.md?"; from "$ROOT/image/cache/revdiff/revdiff/1.0.0"
lookup "our plugin loaded in place"; revdiff_in "$ROOT/src/revdiff/revdiff/1.0.0"; revdiff_in "$ROOT/src/cache/revdiff/revdiff/1.0.0"
CLAUDE_PLUGIN_ROOT="$ROOT/src/hub/plugins/spec-review" ask "Approve docs/specs/a.md?"; no_plugin
lookup "seed directory"; revdiff_in "$ROOT/seed/cache/revdiff/revdiff/1.0.0"
CLAUDE_CODE_PLUGIN_SEED_DIR="$ROOT/none:$ROOT/seed" ask "Approve docs/specs/a.md?"; from "$ROOT/seed/cache/revdiff/revdiff/1.0.0"
lookup "only an uninstalled copy"; revdiff_in "$CACHE/1.0.0"; touch "$CACHE/1.0.0/.orphaned_at"; record "$CACHE/1.0.0"; ask "Approve docs/specs/a.md?"; no_plugin
lookup "launcher override"; revdiff_in "$CACHE/1.0.0"; mkdir -p "$PLUGINS/data/revdiff-revdiff/scripts"; cp "$ROOT/launch-revdiff.sh" "$PLUGINS/data/revdiff-revdiff/scripts"
ask "Approve docs/specs/a.md?"; is launcher "$(cat "$STUB/from")" "$PLUGINS/data/revdiff-revdiff/scripts/launch-revdiff.sh"
lookup "the tests below"; record "$ROOT/plugin"

# Missing tools: a PATH with links to every tool but one
without() {
  local d; HOOK_PATH="$ROOT/without-$1"; mkdir "$HOOK_PATH"
  while IFS= read -r -d : d; do ln -s "$d"/* "$HOOK_PATH" 2>/dev/null; done <<<"$PATH:"
  rm -f "${HOOK_PATH:?}/$1"
}
for tool in realpath cmp git; do
  t "no $tool"; without "$tool"
  ask "Approve docs/specs/a.md?"; calls ""; not_shown "not installed: $tool"; has "only that tool" "$ROOT/out" "not installed: $tool\""
  ask "Which part of docs/specs/a.md?" '["One","Two"]'; quiet
done
t "git fails"; HOOK_PATH="$ROOT/without-git"; printf '#!/bin/sh\nexit 1\n' >"$HOOK_PATH/git"; chmod +x "$HOOK_PATH/git"
ask "Approve docs/specs/a.md?"; calls ""; not_shown "git could not hash its path"
t "no shasum: two specs"; without shasum; echo two >"$B"
ask "Approve docs/specs/a.md?"; quiet; ask "Approve docs/specs/b.md?"; quiet; calls "$(only "$B")"
t "paths that differ in case"; echo two >"$ROOT/proj/docs/specs/A.md"
ask "Approve docs/specs/a.md and docs/specs/A.md?"; quiet
is "copies, ignoring case" "$(find "$TMPDIR" -type f | tr '[:upper:]' '[:lower:]' | sort -u | wc -l | tr -d ' ')" "$(wc -l <"$STUB/calls" | tr -d ' ')"
rm -f "$ROOT/proj/docs/specs/A.md"

without jq
for COMPACT in "" -c; do
  t "no jq${COMPACT:+, compact}"
  ask "Approve the \"spec\" in docs/specs/a.md?" '["approve (Recommended)","Revise"]'; calls ""; not_shown "jq failed or is not installed"
  ask "Which part of docs/specs/a.md?" '["One","Two"]'; quiet
  ask "Built docs/specs/a.md" '["Approve","Stop"]'; quiet
  ask "Approve docs/specs/a.mdx or a.md_old?"; quiet
  ask "Approve docs/specs/a.md?" '["Approved","Revised"]'; quiet
  for q in "docs/specs/a.mdを承認しますか？" "Approve docs/spec (v2).md?"; do ask "$q"; not_shown "jq failed or is not installed"; done
  for q in 'Convert all `.md` files?' "Convert '.md' files?" 'Delete *.md?' 'Write <name>.md?' 'Convert (.md) files?'; do ask "$q"; quiet; done
  ask "Approve it?"; sed 's/"Go"/"See docs\/specs\/a.md"/g' "$ROOT/event" >"$ROOT/event2"
  has "path in a description" "$ROOT/event2" "a.md"; hook <"$ROOT/event2"; quiet
  ask_all "$ROOT/proj" "Go on?" "$PLAIN" "Approve docs/specs/a.md?" "$GATE"; not_shown "jq failed or is not installed" "[1]"
  ask 'Is "a}]" \ [{ or \" “ü” in docs/specs/a.md fine?' '["Approve","Revise }]\\"]'; not_shown "jq failed or is not installed"
  ask "Approve docs/specs/a.md?"; head -c $(($(wc -c <"$ROOT/event") - 60)) "$ROOT/event" >"$ROOT/event2"; hook <"$ROOT/event2"
  is exit "$RC" 0; is "cut-off event" "$(cat "$ROOT/out")" '{"systemMessage":"Not reviewed in revdiff: jq failed or is not installed"}'
done
COMPACT="" HOOK_PATH="$PATH"

t "tmux: another popup is open"; ask "Approve docs/specs/a.md?"; quiet; echo two >"$A"
# shellcheck disable=SC2016 # expands in the stub
mkdir "$ROOT/tmux"; printf '#!/bin/sh\n[ "$1" = display-popup ] && exit "$(cat "$STUB/tmux")"\n[ "$1" = "$(cat "$STUB/deck" 2>/dev/null)" ] && echo agentdeck_x\n' >"$ROOT/tmux/tmux"; chmod +x "$ROOT/tmux/tmux"
export TMUX=x; HOOK_PATH="$ROOT/tmux:$PATH"; echo 0 >"$STUB/tmux"; ask "Approve docs/specs/a.md?"; not_shown "another popup is open"
reply a.md 10 "fix a"; ask "Approve docs/specs/a.md?"; is "a quick note counts" "$RC" 2
has "still compares with the first copy" "$STUB/calls" "--compare-old="; is "old side" "$(cat "$STUB/old")" one
t "tmux: quick quit"; echo 7 >"$STUB/tmux"; ask "Approve docs/specs/a.md?"; quiet; echo two >"$A"
ask "Approve docs/specs/a.md?"; quiet; has compare "$STUB/calls" "--compare-old="
t "tmux: quick quit in a window"; echo 0 >"$STUB/tmux"
REVDIFF_TMUX_WINDOW=1 ask "Approve docs/specs/a.md?"; quiet; AGENTDECK_INSTANCE_ID=x ask "Approve docs/specs/a.md?"; quiet
for c in show-environment display-message; do echo "$c" >"$STUB/deck"; ask "Approve docs/specs/a.md?"; quiet; done
REVDIFF_TMUX_WINDOW=0 AGENTDECK_INSTANCE_ID=x ask "Approve docs/specs/a.md?"; not_shown "another popup is open"
unset TMUX; HOOK_PATH="$PATH"

# Herdr without its desktop CLI. Stub hc: a terminal is $STUB/<id>.json; labelling one replaces it with
# $STUB/tab.json, as the desktop app does when it makes a tab
mkdir "$ROOT/hc" "$ROOT/real"
without herdr-app # the tests must not reach a real one
NO_APP="$HOOK_PATH"
cat >"$ROOT/hc/hc" <<'EOF'
#!/usr/bin/env bash
[ ! -f "$STUB/down" ] || { echo "hc is down" >&2; exit 1; }
case "$1" in
  get) [ -f "$STUB/$2.json" ] || { echo "not_found" >&2; exit 3; }; cat "$STUB/$2.json" ;;
  label) echo "$2 $3" >>"$STUB/labels"; [ ! -f "$STUB/tab.json" ] || cp "$STUB/tab.json" "$STUB/$2.json"
    [ ! -f "$STUB/moved.json" ] || cp "$STUB/moved.json" "$STUB/t1.json" ;;
  kill) echo "$2" >>"$STUB/killed" ;;
esac
EOF
# shellcheck disable=SC2016 # expands in the stub
printf '#!/bin/sh\necho "$*" >"$STUB/real"\n' >"$ROOT/real/herdr-app"
chmod +x "$ROOT/hc/hc" "$ROOT/real/herdr-app"
terminal() { echo "{\"state\":\"${3:-live}\",\"labels\":{$2}}" >"$STUB/$1.json"; }
herdr() { soon left; t "herdr: $1"; terminal t1 '"herdr.space":"sp1","where":"s / 1"'; terminal t2 ''; terminal tab '"where":"s / 2"'; }
herdr_ask() { HOOK_PATH="$ROOT/hc:$NO_APP" HC_TERMINAL_ID=t1 ask "Approve docs/specs/a.md?"; }
soon() { for _ in {1..50}; do ! "$@" || return 0; sleep 0.1; done; }
shown() { soon [ -f "$STUB/up" ]; }
launcher() { pgrep -f "$ROOT/plugin/.*/launch-revdiff.sh"; }
no_launcher() { [ -z "$(launcher)" ]; }
left() { ! pgrep -f "$PLUGIN/scripts/herdr/herdr-app" >/dev/null; } # no watcher is running
# shellcheck disable=SC2016 # expands in the stub
printf '#!/bin/sh\n[ "$1" != 1 ] || set -- 0.1\nexec /bin/sleep "$@"\n' >"$ROOT/hc/sleep" # a faster watcher
chmod +x "$ROOT/hc/sleep"

herdr "shown"; touch "$STUB/done"; herdr_ask; quiet; is label "$(cat "$STUB/labels")" "t2 herdr.space=sp1"
soon left; is "watcher left behind" "$(pgrep -f "$PLUGIN/scripts/herdr/herdr-app")" ""
herdr "note"; touch "$STUB/done"; reply a.md 10 "fix a"; herdr_ask; is exit "$RC" 2; has note "$ROOT/err" "fix a"
herdr "agent not in a space"; terminal t1 '"where":"s / 1"'; herdr_ask; not_shown "t1 is not in a Herdr space"
herdr "agent not in a window"; terminal t1 '"herdr.space":"sp1"'; herdr_ask; not_shown "no Herdr window shows the agent's terminal t1"
herdr "no app connected"; rm "$STUB/tab.json"; herdr_ask; not_shown "no Herdr window opened a tab"
herdr "review stays hidden"; terminal tab '"where":"s / 1"'; herdr_ask; not_shown "no Herdr window opened a tab"
herdr "agent's tab moves, review stays hidden"; terminal moved '"herdr.space":"sp1","where":"s / 2"'; herdr_ask; not_shown "no Herdr window opened a tab"
herdr "hc fails"; touch "$STUB/down"; herdr_ask; not_shown "hc get t1 failed: hc is down"
herdr "tab closed"; (shown; rm "$STUB/t2.json") & herdr_ask; not_shown "exit 143): the review's Herdr tab was closed"
herdr "tab closed, terminal kept as finished"; (shown; terminal t2 '' finished) & herdr_ask; not_shown "exit 143): the review's Herdr tab was closed"
herdr "tab closed, override runs the launcher as a child"; mkdir -p "$PLUGINS/data/revdiff-revdiff/scripts"
O="$PLUGINS/data/revdiff-revdiff/scripts/launch-revdiff.sh"; printf '#!/usr/bin/env bash\n"%s" "$@"\nexit $?\n' "$ROOT/launch-revdiff.sh" >"$O"; chmod +x "$O"
(shown; rm "$STUB/t2.json") & S=$SECONDS; herdr_ask; not_shown "the review's Herdr tab was closed"
is "ended with the tab" "$([ $((SECONDS - S)) -lt 10 ] && echo yes)" yes; rm "$O"
herdr "hook cancelled"; (shown; pkill -TERM -f "$ROOT/plugin/.*/launch-revdiff.sh") & herdr_ask
soon [ -s "$STUB/killed" ]; is "review ended" "$(cat "$STUB/killed" 2>/dev/null)" t2
herdr "hook killed, launcher left without its parent"; (shown; pkill -KILL -P $$ -f "$PLUGIN/scripts/review-spec.sh") & herdr_ask 2>/dev/null
soon [ -s "$STUB/killed" ]; is "review ended" "$(cat "$STUB/killed" 2>/dev/null)" t2
soon no_launcher; is "launcher left behind" "$(launcher)" ""; touch "$STUB/done"
herdr "hc restarts"; (shown; touch "$STUB/down"; sleep 1; rm "$STUB/down"; touch "$STUB/done") & herdr_ask; quiet
herdr "real herdr-app"; touch "$STUB/done"; HOOK_PATH="$ROOT/real:$ROOT/hc:$NO_APP" HC_TERMINAL_ID=t1 ask "Approve docs/specs/a.md?"; quiet
is real "$(cat "$STUB/real")" "do terminal.peek --terminal t2"; is label "$(cat "$STUB/labels" 2>/dev/null)" ""
herdr "other commands"; SPEC_REVIEW_LAUNCHER=1 "$PLUGIN/scripts/herdr/herdr-app" ls 2>"$ROOT/err"; is exit "$?" 1; has message "$ROOT/err" "doesn't support: ls"
herdr "no launcher to end"; "$PLUGIN/scripts/herdr/herdr-app" "do" terminal.peek --terminal t2 2>"$ROOT/err"; is exit "$?" 1; has message "$ROOT/err" "SPEC_REVIEW_LAUNCHER is not set"

[ "$fail" = 0 ] && echo "ok"
exit "$fail"
