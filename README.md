# coding-agent-plugins

A hub of plugins for coding agents.

| Plugin | What it does | Agents |
|---|---|---|
| [spec-review](plugins/spec-review/README.md) | Opens a spec in [revdiff](https://github.com/umputun/revdiff) when the agent asks you to approve it, and hands it your annotations | Claude Code |
| [herdr-review](plugins/herdr-review/README.md) | Opens plans, Markdown files and diffs for review in a [Herdr](https://herdr.dev) tab, also from a container, and hands the agent your comments | Claude Code |
| [plannotator-review](plugins/plannotator-review/README.md) | Opens plans, specs and diffs for review in [plannotator-tui](https://github.com/plannotator/plannotator-tui) in a Herdr tab, so also away from the desk, and hands the agent your comments | Claude Code |

## Layout

- `plugins/<name>/`: one plugin, with its own README.
- One marketplace file per agent, where that agent looks for it. A new agent adds a file; the others stay as they are.

## Claude Code

The marketplace is `.claude-plugin/marketplace.json`. Add it once, then install what you need:

```sh
claude plugin marketplace add deugene/coding-agent-plugins
claude plugin install <plugin>@coding-agent-plugins
```

A plugin can need another marketplace first; its README says so.
