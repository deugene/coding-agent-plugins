---
name: verify
description: Verify a plugin in this repo by running real Claude Code against a stub API, without credentials. Use when checking that a hook or plugin change works at runtime.
---

# Verify a plugin at runtime

`stub-api.js` stands in for the Anthropic API on port 8099. A prompt tells it what to answer with:

- `Q:<path>`: an `AskUserQuestion` call whose input is the JSON in that file.
- `P:<path>`: `ExitPlanMode` with that file as the plan. Start Claude with `--permission-mode plan`.
- `B:<command>`: a `Bash` call, such as the script of a review skill.

What Claude gets, tool results, hook context and messages, lands in `/tmp/toolresults.log`.

## Set up

1. Start a Debian node container with the repo mounted read-only. Install tmux, jq, git, Claude Code and the
   `revdiff` binary, `docker cp` the stub in and start it.
2. Run the install commands from the plugin's README, with the mounted path in place of the GitHub name.
3. In `.claude.json`, set `hasCompletedOnboarding`, and `hasTrustDialogAccepted` for each project directory.
4. Start Claude inside tmux with `ANTHROPIC_BASE_URL=http://127.0.0.1:8099 ANTHROPIC_AUTH_TOKEN=stub`.

## Drive spec-review

- Annotate: `j`, Enter, text, Enter, `q`. The question is denied and the note is in the tool result.
- Edit the spec, ask again: only the change shows. `q` without notes: the question appears.
- Can't review: hide a tool from PATH, name a missing file, or unset `TMUX`. Look at the screen both before and
  after answering: Claude Code shows a hook's `systemMessage` only once the question is answered.
- Herdr: on a host with Herdr, use a throwaway `CLAUDE_CONFIG_DIR` and a PATH without `herdr-app`, and unset `TMUX`
  for Claude. Find the review with `hc ls --json` by its cwd; drive it with `hc keys` and `hc send`.

## Drive plannotator-review

- It needs a Herdr window. Use an isolated one, not the user's: a second Herdr home with its own core (`HC_SESSION` and `XDG_*`), and
  `PLANNOTATOR_DATA_DIR` in it, or the notes land in the user's own. For Debian, add the container to that core as a machine, without
  `--temp`: Herdr shows no tabs for those.
- Start Claude with `hc run --label herdr.space=<id>`, and find the review by its name, `review-…`, in `hc ls --json`.
- Drive it with `hc keys`: `c` comments on a block, `shift+m` on a whole diff, `shift+e` sends, `shift+a` approves, `q` quits. Type a
  comment with `hc send --force`: the review reports itself as blocked.
- A draft in Claude's input: type into `hc attach` through a pty, without Enter.

## Gotchas

- Claude Code ignores keys in the first moment of a prompt. After Esc, wait until it is idle.

- A tmux popup draws only on an attached client, and `capture-pane` on that session misses it: attach from an outer
  tmux (another `-L` socket) and capture the outer one.
- Give each scenario its own `-L` socket and project directory, then run them in parallel.
- Don't reuse a socket right after `kill-server`: the new server can die with the old one.
- Host temp directories may not be visible to Docker: copy files in instead of mounting them.
