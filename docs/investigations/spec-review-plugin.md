# Investigation: packaging the revdiff spec-review hook as a plugin

Date: 2026-12-25. Claude Code 2.1.358, revdiff v1.15.0, revdiff plugin 0.8.26.

"Probed" means run in a throwaway config or container. "Read" means taken from code or docs only.

## Today

`~/.claude/hooks/review-spec.sh` is a `PreToolUse` hook on `AskUserQuestion`, registered in user
settings with a 345600 s timeout. When a question offers Approve and Revise and names a `.md` file, it
opens the file in revdiff. Annotations deny the question (exit 2) and go to Claude; a clean quit lets
the question through; a review that can't run lets it through with a `systemMessage`.

It ships no launcher: it runs `launch-revdiff.sh` from the installed `revdiff@revdiff` plugin.

## Findings

### Terminal: the main obstacle in containers

1. A hook has no controlling terminal, so revdiff needs an overlay from a multiplexer or terminal app.
   With none, the launcher exits 1 and the review is skipped with a message. (probed)
2. tmux 3.2+ inside the container, with Claude running in it, works end to end. (probed: Debian trixie,
   Alpine) tmux 3.1 has no popup; `REVDIFF_TMUX_WINDOW=1` works there. (probed)
3. ghostty and iTerm2 need `osascript`, so they can't work on Linux. There is no VS Code branch. (read)
4. With `HC_TERMINAL_ID` set (Herdr.app), the launcher needs both `hc` and `herdr-app` and exits 1 without
   them. `hc` can be present in a container while `herdr-app`, the desktop app, is on the host.
   (`launch-revdiff.sh:831-835`, read; the missing binary was observed in a live container)
5. Herdr can show a container's terminal without `herdr-app` in the container, when the desktop app has
   that container connected as a machine. A terminal started there with `hc run --bg --label
   herdr.space=<id>` appears as a new tab in that space and the tab closes when the program exits.
   (probed, revdiff included, with `hc` 0.1.23)
   - The id is the bare one from the agent terminal's own labels (`hc get $HC_TERMINAL_ID --json`). With
     the `<machine>/` prefix the desktop app prints, no tab appears.
   - The tab opens in the background, without taking focus.
   - Labelling a terminal that is already running works too. Herdr then sets its `where` label to the new
     tab's location. A hidden terminal has its parent's `where`; with no app connected none is set. Herdr does
     not set `herdr.tab` on it. (probed)
   - Closing the tab ends the review, but the launcher keeps waiting unless something stops it. (probed)

### Finding the launcher

6. The hook reads `$HOME/.claude/plugins/installed_plugins.json`. That is wrong when
   `CLAUDE_CONFIG_DIR` points elsewhere. (probed)
7. The file can be empty in the first session after a declarative install, and can name a missing
   directory with a plugin seed directory. (probed)
8. No documented way for a plugin to find another plugin's root was found.
9. `resolve-launcher.sh` takes revdiff's data directory as its second argument, for the user's launcher
   override. In a plugin hook `CLAUDE_PLUGIN_DATA` is our plugin's directory, not revdiff's. (read)
10. `revdiff-planning` bundles its own launcher instead of looking up the revdiff plugin. (read)

### Marketplace and install

11. One repo can hold `.claude-plugin/marketplace.json` (Claude Code) and
    `.agents/plugins/marketplace.json` (Codex). (probed for Claude Code; docs and revdiff's repo for Codex)
12. A plugin can depend on `revdiff@revdiff` if our marketplace lists `revdiff` in
    `allowCrossMarketplaceDependenciesOn`. The user must add the revdiff marketplace; Claude Code never
    does. Declared in the marketplace entry, a missing marketplace fails the install with exit 1;
    declared in `plugin.json`, the install exits 0 with a warning and the plugin doesn't load. (probed)
13. No version range on that dependency: ranges need `<plugin>--v<version>` tags, which revdiff lacks.
14. `claude plugin marketplace add` and `claude plugin install` run without prompts. Project settings
    alone don't install a plugin. (probed; docs)
15. A private GitHub repo needs git credentials in each container; `GH_TOKEN` alone is not enough. (docs)
16. A pinned `version` holds back updates until it is bumped. Without one, the commit SHA is used. (docs)

### Side by side with the user-settings hook

17. The same hook in settings and in a plugin runs twice, in parallel. If both exit 2, Claude gets only
    the last one's message. (probed)

### Telling the user that a review was skipped

18. Claude Code shows a `PreToolUse` hook's `systemMessage` only after an `AskUserQuestion` is answered, so a
    warning there comes too late. `updatedInput` with `permissionDecision: "ask"` changes the text of the question
    that is shown. (probed) Without a decision, auto mode can deny the changed call. (docs)

### Host tools

| Missing | Effect (probed) |
|---|---|
| `jq` | "skipped" message on every `AskUserQuestion`, not just approvals |
| `shasum` | **silent**: all specs in a session share one baseline, so one is compared with another |
| `git` | **silent**: a compare round fails to show but counts as reviewed |
| `realpath` | existing specs reported as "file not found" |
| `revdiff` | review skipped; the message shows the install hint but not that revdiff is missing |

`shasum` is absent from slim Debian, Ubuntu and Alpine images; `sha1sum` was present in all those tested.
The hook's flags need revdiff v1.0.0 or later. Static Linux builds exist for amd64 and arm64.

## Unconfirmed

- The hook in a real Claude Code session inside a devcontainer.
- How to draw the user's attention to a review in a Herdr tab.
- zellij or classic herdr in a container; VS Code's actual terminal environment.
- Whether the Codex CLI also reads `.claude-plugin/marketplace.json`.
