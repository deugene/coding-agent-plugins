# Plugin hub with a spec-review plugin

Any Claude Code instance, devcontainers included, can install the revdiff spec review from a public
marketplace instead of having it hand-copied into its user settings.

Evidence for claims about Claude Code, revdiff and Herdr: `docs/investigations/spec-review-plugin.md`,
cited as [n] by finding number.

## Why

The spec review opens a spec in revdiff at the question that approves it, so the user can annotate it
instead of describing changes in chat. It exists only on one Mac, as a personal hook. Other Claude Code
instances don't have it, and copying it over would not be enough: in containers its launcher often finds
no terminal to open in [1, 4], and some missing tools make it misbehave without a word.

## Current behaviour

- When a question offers Approve and Revise and names a `.md` file, the file opens in revdiff.
- Annotations deny the question and go to Claude. A clean quit lets the question through.
- Later rounds in a session show only what changed since the last reviewed copy.
- If a review can't run, the question goes through with a message to the user.
- It relies on the separately installed revdiff plugin and looks for it only under `~/.claude` [6].
- Under Herdr in a container the review is always skipped, since the desktop app's CLI isn't there [4].

## Requirements

R1. The repo shall be a plugin hub whose layout and README are not specific to one coding agent, so that
another agent's marketplace can be added without moving or changing the Claude Code one.

R2. The repo shall be a valid Claude Code marketplace named `coding-agent-plugins`, offering one plugin
named `spec-review`.

R3. WHEN the user has added the revdiff marketplace and this one, installing `spec-review` shall also
install the revdiff plugin. IF the revdiff marketplace has not been added, THEN the install shall fail
with a non-zero exit.

R4. The plugin shall keep every behaviour of today's hook listed under Current behaviour, except the
last two bullets, which R5 and R7 replace.

R5. The plugin shall find the installed revdiff plugin wherever Claude Code keeps its plugins, including
when `CLAUDE_CONFIG_DIR` is set and when the install record is empty or names a missing directory. The
user's own override of revdiff's launcher shall still win.

R6. WHILE Claude runs in tmux 3.2 or later, inside a container or not, the review shall open over that
tmux session.

R7. WHILE Claude runs in a Herdr terminal on a machine without the Herdr desktop CLI, the review shall
open as a tab in the Herdr space that holds Claude's terminal, and the tab shall close when the review
ends. IF that tab can't be opened, THEN the review counts as one that can't run, and nothing it started
is left running.

R8. WHEN a review can't run, the question shall go through with the cause in its text, so that the user sees it
before answering. A missing revdiff binary, revdiff plugin or required tool shall be named.

R9. IF a tool the review needs is missing, THEN the plugin shall never compare a spec with a different
spec, nor count a review that was not shown as done. Questions that are not spec approvals shall
produce no message. One exception: without `jq`, when an ordinary question that names a `.md` file comes before
the approval in the same call, the cause appears in that question instead.

R10. The README shall give the commands to install the plugin non-interactively, list what a container
needs (tools, revdiff binary and minimum version, terminal), and explain how updates arrive and how to
replace the personal hook.

R11. After the plugin is published and installed on the user's Mac, the personal hook, its test and its
settings entry shall be removed from `~/.claude`, leaving every other setting unchanged.

## Out of scope

- A plugin or marketplace for Codex or any other agent; R1 only keeps room for one.
- Editing any project's devcontainer. The README gives the commands to add.
- Installing the revdiff binary, tmux or Herdr.
- Reviews in a container with neither tmux nor Herdr, such as a plain VS Code terminal: these are skipped
  with a message (R8). Other terminals revdiff supports keep working as revdiff handles them.
- Changes to revdiff, or to the `ticket` and `spec` skills. The plugin doesn't ship those skills.

## Constraints

- The repo is public: no names or paths of the user's other projects, clients or containers.
- Runs on macOS's stock bash 3.2 and on Debian, Ubuntu and Alpine once the documented tools are present.
- A review can stay open for as long as today's hook allows (345600 s) before Claude Code gives up on it.
- Copies of a spec that the plugin keeps are readable only by the user.
- Creating the GitHub repo, pushing, and R11 each need the user's go-ahead at that time.

## Acceptance criteria

A1. (R1) The README describes the hub without assuming Claude Code, and has a separate section for it. A
scratch copy with a Codex marketplace file added still passes A2.

A2. (R2) `claude plugin validate` passes on the marketplace and on the plugin.

A3. (R3) In an empty config, adding both marketplaces and installing `spec-review` reports revdiff as a
dependency, and both are enabled. Without the revdiff marketplace the install exits non-zero.

A4. (R4) Every case in today's hook test passes against the plugin, apart from cases whose expected
result R5, R7, R8 or R9 changes; each of those is listed with its reason.

A5. (R5) The review opens with a relocated config directory, with an empty install record, and with a
record naming a missing directory. With a launcher override in place, the override is what runs.

A6. (R6) In a Linux container, inside tmux, a real revdiff review opens; an annotation denies the question
and reaches Claude's side of the hook, and the next round shows the changes only.

A7. (R7) In a container connected to Herdr, a real revdiff review opens as a tab in the agent's space; an
annotation comes back; the tab is gone afterwards. With the tab made impossible to open, the question
goes through with a message and no review terminal remains.

A8. (R8) With each of the revdiff binary, the revdiff plugin and each required tool removed in turn, a
spec approval goes through, and the open question names what is missing before it is answered.

A9. (R9) With no `shasum`, two specs reviewed in one session are never compared with each other. With no
`git`, a changed spec is not counted as reviewed unless it was shown. With no `jq`, a question that isn't
a spec approval produces no output.

A10. (R10) The README's commands, run as written in a clean container, end with the plugin enabled. Until
the repo is published, a local path stands in for the GitHub name.

A11. (R11) After the switch, a spec approval on the Mac opens exactly one review, and the settings diff
shows only that hook entry removed.

## Decisions

- Support tmux and Herdr in containers — the user's containers run Claude under Herdr. A probe with a
  placeholder program showed a container can open such a tab [5].
- Depend on the revdiff plugin, not a bundled launcher — its fixes arrive without maintaining a copy.
- A missing revdiff marketplace fails the install — the alternative exits 0 with a plugin that won't
  load [12].
- Public GitHub repo — containers install it without credentials [15].
- Replace the personal hook as part of this work — both at once open two reviews and can lose notes [17].
- The Herdr tab opens without taking focus, which is how Herdr behaved in the probe [5]. Whether the
  user can be alerted to it is a plan-time probe, not a requirement.
