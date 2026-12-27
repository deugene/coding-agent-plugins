# plannotator-review

When Claude Code has a plan, a spec or a diff for you, it opens in [plannotator-tui](https://github.com/plannotator/plannotator-tui) in a tab of
[Herdr](https://herdr.dev), and your comments go back to Claude. plannotator-tui is a terminal program, so the same review works in every Herdr
client that shows terminals, and from a container too.

- **Plans:** before Claude Code asks you to approve a plan, the plan opens for review, and Claude waits.
- **Specs:** the same for a question that offers **Approve** and **Revise** and names a `.md` file. Several files open one after the other.
- **Changes and Markdown files:** ask Claude for a review ("let me review your changes", "open a branch review"), or type `/plannotator-review:review`.
  Claude opens it and ends its turn.

The review opens in the background, under what needs you. Your screen and focus stay as they are.

## How a review ends

**A plan or a spec**

| You | Then |
|---|---|
| send comments (`E`) | Claude gets them, each with its line and the text it is about, instead of an approval, and asks again later |
| approve (`A`) | Claude Code's own prompt or question appears. Only your answer to that approves anything |
| approve with comments | the same, and Claude gets the comments as notes that ask for no new round. Those on a plan are added to its end, under "Notes from the review" |
| quit (`q`), or close the tab | the prompt or question appears, and says that nothing was sent. Your comments are there again at the next review of that file |

If a review can't open, the prompt or question appears within 15 seconds and says why. If you interrupt Claude, the tab closes, and your comments are kept.
Those that you had already sent on another file of the same question go to Claude when it asks about that file again in that session.

**Changes, and a Markdown file that you asked for**

Every time you send, your new comments arrive as a message, and the review stays open for more. Changes can also be approved, which sends a message and ends the review.
A Markdown file has no Approve here. Quitting sends nothing.

If Claude shows a prompt, or you have a half-typed text in its input, the review says that it could not send, and keeps the comments: send again later.
The plugin looks at Claude's screen for that. If a new version of Claude Code draws its input in another way, it sends nothing and says that the input cannot be seen.

For a branch, name the base ("review the branch against develop"). Otherwise it is the default branch of the repository, as `git clone` noted it. If git doesn't know it,
Claude says so; `git remote set-head origin --auto` sets it.

**Comments on text that has changed since are not sent.** In a plan, spec or Markdown file, plannotator-tui only counts them in its last line. Look there before you send.

## Requirements

- **Claude Code in a terminal that a Herdr window shows.** In a container: the container added to Herdr as a machine. That installs `hc` in
  `~/.local/bin`, which the plugin finds even if it is not on PATH.
- **For changes and Markdown files that you ask for: Claude directly in that terminal**, not in tmux or an editor inside it. Your comments are typed into it.
- **plannotator-tui**, on the machine where Claude runs; see [its installation](https://github.com/plannotator/plannotator-tui#install). Any version that has
  `--result-file` and `review --gate`. An older one opens a tab for a moment, and the prompt says what it lacks.
- **Claude Code 2.1.139 or later.**
- **Tools:** `bash` (3.2 or later) and `jq`; `git` for diffs. Without `jq` no plan or spec opens, and Claude Code says so only after you have answered its prompt.

Your plannotator-tui settings apply, except a delivery command of your own.

## Install

```sh
claude plugin marketplace add deugene/coding-agent-plugins
claude plugin install plannotator-review@coding-agent-plugins
```

These commands ask nothing, so they also work in a Dockerfile or a devcontainer's `postCreateCommand`.

## Switch between this and herdr-review

`herdr-review` reviews the same plans and questions in a view of the Herdr desktop app. **With both enabled, every plan and spec opens twice.** Keep one of them on:

```sh
claude plugin disable herdr-review@coding-agent-plugins
claude plugin enable plannotator-review@coding-agent-plugins
```

The other way round to go back. In sessions that are already open, type `/reload-plugins`. Reviews that are open by then stay as they are.

Turn off `spec-review@coding-agent-plugins` and `revdiff-planning@revdiff` in the same way: they review the same questions and plans.

## Files

A review keeps its files in `${XDG_STATE_HOME:-~/.local/state}/plannotator-reviews/`, readable by you only, and removes them when it ends. What a crash leaves behind goes
at a review a day or more later. Comments that are too long for Claude Code's messages, which Claude reads from a file there, stay for a week, and so do sent ones that an interrupted Claude did not get. plannotator-tui keeps your comments in a
folder of its own.

## Update

```sh
claude plugin marketplace update coding-agent-plugins
claude plugin update plannotator-review@coding-agent-plugins
```

Every commit counts as a new version. Type `/reload-plugins` in open sessions, or restart them.
