# herdr-review

When Claude Code has a plan, a Markdown file or a diff for you, it opens for review in a tab of [Herdr](https://herdr.dev), and your
comments go back to Claude. It works from a container too.

- **Plans:** before Claude Code asks you to approve a plan, the plan opens for review, and Claude waits.
- **Markdown files:** the same for a question that offers **Approve** and **Revise** and names a `.md` file. Several files open one after the other.
- **Changes:** ask Claude for a review ("let me review your changes", "open a branch review"), or type `/herdr-review:review`. Claude opens it and ends its
  turn. Your comments arrive as a message.
- **You comment:** Claude gets every comment with its line and the text it is about, instead of an approval.
- **You end without comments:** Claude Code's own prompt or question appears. Ending a review approves nothing.
- **A review can't open:** the prompt or question appears within 15 seconds and says why.

## Requirements

- **A review view in Herdr**, see below. Herdr does not come with one, and this plugin has none: without it nothing opens, and each prompt says so.
- **Claude Code in a terminal that a Herdr window shows.** In a container: the container added to Herdr as a machine. That installs `hc` in
  `~/.local/bin`, which the plugin finds even if it is not on PATH.
- **Tools:** `bash` (3.2 or later) and `jq`; `git` for diffs. Claude Code 2.1.335 or later notices an interrupt sooner; older ones work as well.

It does not need revdiff, nor its marketplace.

## Install

```sh
claude plugin marketplace add deugene/coding-agent-plugins
claude plugin install herdr-review@coding-agent-plugins
```

These commands ask nothing, so they also work in a Dockerfile or a devcontainer's `postCreateCommand`.

**Turn off what opens a second review:** `revdiff-planning@revdiff` reviews plans too, and `spec-review@coding-agent-plugins` the same questions:

```sh
claude plugin disable revdiff-planning@revdiff
claude plugin disable spec-review@coding-agent-plugins
```

## What the review view has to do

The view is a Herdr mod, or anything else that sees the terminals of all machines. The plugin asks for a review with a folder and a label:

1. **Request:** `${XDG_STATE_HOME:-~/.local/state}/herdr-reviews/<id>/` on Claude's machine, readable by the user only, and the label
   `review.<id>=<folder>` on Claude's terminal. The view reads only a path that ends in `/herdr-reviews/<id>`, with `<id>` of `[A-Za-z0-9-]`.
2. **`request.json`:**

   | Field | Meaning |
   |---|---|
   | `v` | 1 |
   | `kind` | `doc` (its text is in `document.md`), `diff` (working tree against index), `staged`, `branch` |
   | `waits` | whether Claude waits for `answer.json`. If not, the comments go to its terminal as a message, with `hc send` |
   | `pid`, `started` | the waiting process, and when it began: field 22 of `/proc/<pid>/stat`, else `LC_ALL=C TZ=UTC ps -o lstart=` with single spaces |
   | `session` | the same for all rounds of one Claude session |
   | `name`, `path`, `root` | what to call the document, its full path, and its folder or repository |
   | `base` | for `branch`: a full ref, a commit's id, or null for the usual base |

3. **Take it:** `mkdir taken` in the folder. If that fails, another view has it. Open the review, then create `shown`. That has to happen within 10 seconds.
4. **Answer** a request that waits by linking (`ln`) a finished file to `answer.json`, so that an answer that is there is never replaced:

   | `outcome` | When |
   |---|---|
   | `comments` | with the comments in `text`, each with its line and the text it is about |
   | `none` | the user ended the review without comments |
   | `closed` | the user closed it before its end |
   | `refused` | it could not be shown; `reason` says why |
   | `withdrawn` | written by the plugin: Claude does not wait any more |

5. **Afterwards:** the plugin creates `got` once it has read the answer, and removes the label. The view removes the folder then. For a request that doesn't wait, the
   plugin removes both as soon as `shown` is there.

If the label goes, or `pid` does not run any more with that start time, nobody waits: the view should say so.

A message from the view starts with `Review comments from the user on`. The plugin's skill tells Claude what that means.

## Files

Requests are gone after the review; what a crash leaves behind goes after a day, at the next request. An answer of more than 40,000 characters is also written to
the plugin's data folder, because Claude Code shortens long hook output. It goes after a day, too.

## Update

```sh
claude plugin marketplace update coding-agent-plugins
claude plugin update herdr-review@coding-agent-plugins
```

Every commit counts as a new version. Restart Claude Code to use it.
