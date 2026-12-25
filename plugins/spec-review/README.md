# spec-review

When Claude Code asks you to approve a spec, the spec first opens in
[revdiff](https://github.com/umputun/revdiff), so you can annotate it instead of describing changes in chat.

- It reacts to a question that offers **Approve** and **Revise** and names a `.md` file.
- **You annotate:** the question is held back and Claude gets your notes.
- **You quit without notes:** the question appears as usual. Quitting approves nothing.
- **Next round:** revdiff shows only what changed since your last review in that session.
- **A review can't run:** the question appears, and its text starts with the reason.

## Install

These commands ask nothing, so they also work in a Dockerfile or a devcontainer's `postCreateCommand`:

```sh
claude plugin marketplace add umputun/revdiff
claude plugin marketplace add deugene/coding-agent-plugins
claude plugin install spec-review@coding-agent-plugins
```

The last one also installs the revdiff plugin, and fails if its marketplace is missing.

## Requirements

- **Tools on PATH:** `bash`, `jq`, `git`, `realpath`, `cmp`.
- **The `revdiff` binary**, v1.0.0 or later. The plugins don't include it; get it from
  [its releases](https://github.com/umputun/revdiff/releases).
- **A terminal revdiff can open in**, see below.

### In a container

| Claude runs in | Review opens | Needs |
|---|---|---|
| tmux | over the tmux session | tmux 3.2 or later in the container |
| Herdr | as a new tab in the same space, without taking focus | the container added to Herdr as a machine, and `hc` on PATH in the container |
| a plain terminal, such as VS Code's | not at all: the question says so | |

- Adding a container to Herdr installs `hc` in `~/.local/bin`, which may not be on PATH.
- Closing the Herdr tab skips the review and drops its notes.

## Update

```sh
claude plugin marketplace update coding-agent-plugins
claude plugin update spec-review@coding-agent-plugins
```

Every commit counts as a new version. Restart Claude Code to use it. To update in the background, turn on
auto-update for the marketplace under `/plugin` > **Marketplaces**, or set `"autoUpdate": true` on its
`extraKnownMarketplaces` entry in your settings.

## Replace a personal hook

If you already run this review as a hook of your own, remove that one. With both, two reviews open and Claude
can lose the notes from one.

1. Install the plugin.
2. Remove the `AskUserQuestion` entry that runs your script from `hooks.PreToolUse` in `~/.claude/settings.json`.
3. Start a new session and check that an approval question opens one review.
4. Delete your script.
