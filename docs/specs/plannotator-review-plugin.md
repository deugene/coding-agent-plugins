# plannotator-review: reviews in plannotator-tui

When Claude Code has a plan, a spec or a diff for review, it opens in [plannotator-tui](https://github.com/plannotator/plannotator-tui) in a Herdr tab,
and the user's comments go back to Claude, so that the same review works in every Herdr client that shows terminals.

Evidence: [the investigation](../investigations/plannotator-review-plugin.md), cited as [n].

## Why

`herdr-review` opens reviews in a view that only the Herdr desktop app can draw. Away from the desk, the user sees Claude waiting, but can't read or comment on
what it waits for. plannotator-tui is a terminal program with formatted Markdown and diffs. The user tried it on a desktop and a phone, and both work well.

## Current behaviour

- **`herdr-review`** holds back a plan's approval prompt, or a question that offers Approve and Revise and names a `.md` file, until the user has ended a review. Its skill
  opens a diff or a Markdown file, Claude ends its turn, and the comments arrive as a message.
- **plannotator-tui** has no hook or plugin for Claude Code, and its own launcher for Herdr opens no tab and doesn't work in containers [1, 2].

## Requirements

R1. WHEN Claude Code is about to ask for approval of a plan, the plan shall open in plannotator-tui first, and Claude shall wait for the end of the review.

R2. WHEN Claude Code asks a question that offers Approve and Revise and names a Markdown file, that file shall open first, and the question shall wait. Several files are
reviewed one after the other. Other questions shall not be affected in any way.

R3. A plan or spec review ends in one of these ways:

| The user | Then |
|---|---|
| sends comments | Claude gets all of them, each with its line and the text it is about, instead of the prompt, and is told to revise and ask again |
| approves | the usual prompt appears |
| approves with comments | the usual prompt appears, and Claude gets the comments as notes that ask for no new round |
| quits, or closes the tab | the usual prompt appears within 15 seconds and says that the review was closed without a decision and that no comments were sent |

Only an answer to the usual prompt approves anything.

R4. WHEN the user asks Claude for a review of changes or of a Markdown file, Claude shall be able to open it: changes that are not staged with new files, staged changes, everything
since the branch left its base with uncommitted changes, or a Markdown file. Claude then ends its turn. For a branch, the user can name the base; otherwise it is the default
branch of the repository. IF no base can be found, THEN Claude shall say so and open nothing.

R5. In a review opened as in R4, comments shall reach Claude each time the user sends them, and the review shall stay open for more. They shall arrive as the user's own message, not as one
from another terminal [20]. An approval shall arrive as a message too. Quitting sends nothing.

R6. The text that plannotator-tui adds to diff comments to stop Claude from changing code [17] shall not reach Claude. IF that text is not exactly the known one, THEN everything shall be
passed on unchanged.

R7. IF comments of R5 can't be delivered within 30 seconds, because Claude shows a prompt, the user has a draft in Claude's input, or Claude is gone, THEN the review shall say
so and keep them for another try. They shall not be added to the user's draft while Herdr's settings are the default ones [22].

R8. A review shall open as a tab of its own in the space of the Claude that asked, named after what it shows, without taking the keyboard or changing what is on screen. Herdr shall list it among
what needs the user, and announce it as it does an agent that needs them.

R9. IF a review can't be shown, THEN the usual prompt or question shall appear within 15 seconds and say why. This covers at least: Claude not in a Herdr terminal, no Herdr
window connected, a missing tool, plannotator-tui missing or without a feature the plugin needs, and a document that is missing, empty or can't be read. Without `jq`, a message of Claude Code
says it, which shows only after the prompt or question is answered [25]. For R4, Claude shall get the reason instead,
also when there are no such changes.

R10. IF Claude stops waiting for a plan or spec review (interrupted, ended, its terminal gone), THEN the review's tab shall close within 15 seconds. Comments made in it shall be there when that
document is reviewed again. No process of the plugin shall be left.

R11. Several reviews at a time, from one or several Claudes or machines, shall each have a tab and an answer of their own.

R12. The plugin shall install without questions from this marketplace and shall not need `herdr-review`. Its README shall say what it needs, how each kind of review works, and how to switch between it and
`herdr-review`, also in sessions that are already open.

## Out of scope

- Changes to `herdr-review`, `spec-review` or the user's Herdr mods. Enabling both review plugins at once: two reviews open then, and the README says so.
- Installing or updating plannotator-tui, enabling the plugin, and publishing it: the user's own steps.
- Marking what changed since the last round: plannotator-tui has no such view.
- Reviews with no Herdr window connected, or outside Herdr, such as in tmux.
- Banners on a phone: what the Herdr mobile app does with a review that waits is up to that app.
- Pull requests, single commits, and Claude's replies, which plannotator-tui can also open.
- Other agents than Claude Code.

## Constraints

- It works on macOS with its own bash, and on Debian arm64 in a container that Herdr has as a machine, where there is no `herdr-app`.
- It needs nothing beyond plannotator-tui, `hc`, `bash`, `jq`, and `git` for diffs. `hc` and plannotator-tui may be missing from the search path of Claude or of Herdr [5].
- No version of plannotator-tui is pinned or checked by number. What it needs is checked by feature [24].
- The user may take days over a review. The hooks of `herdr-review` allow 345600 seconds, and so shall these.
- The user's own plannotator-tui settings apply, except where they would send comments elsewhere [19].
- Paths and texts are never run as commands. Files that the plugin makes are readable by the user only, and are gone after the review.
- A review does not change the repository, its index or its refs.
- The repository is public: no names or paths of the user's projects, clients or containers.

## Acceptance criteria

"Both" means with Claude on a Mac and in a Debian arm64 container.

A1. (R1, R3) Both: a real Claude Code in plan mode presents a plan. It opens formatted. Two comments are sent, and Claude gets both with line and quoted text and no prompt appears. Ask again and approve:
the usual prompt appears, and nothing was approved before it was answered.

A2. (R3) Approve a plan with one comment: the prompt appears, and once it is accepted, the comment is in what Claude receives. Quit with an unsent comment, and in another run close the tab: the prompt
appears within 15 seconds and says that the review was closed without a decision.

A3. (R2, R3) Both: the same as A1 with a question that offers Approve and Revise and names a spec by its full path with a space in it. A question with two specs opens two reviews in turn. An ordinary question
appears at once, and the plugin prints nothing.

A4. (R4) In a repository with a staged, an unstaged and a new file and a branch with a commit, ask for each kind: each review shows exactly the files that belong to it. A named base is used. In a repository without
a default branch, Claude gets the reason and no tab opens. A Markdown file opens formatted.

A5. (R5, R6) Both: send one comment, then another, from one diff review. Each arrives once, as the user's own message, without the added text, and the review is still open after the first. Approve: a message says so.
Quit another review: no message arrives.

A6. (R6) With the added text changed by one word, the message arrives whole, that text included.

A7. (R7) Send while Claude shows a permission prompt, and while there is a half-typed draft in Claude's input: within 30 seconds the review says that the comment was not sent, the draft is unchanged, and
sending again afterwards delivers the comment once.

A8. (R8) While a review opens, the shown tab and the focus stay. The tab's name holds the document's name or the kind of diff. Herdr lists it as needing the user and shows a notification.

A9. (R9) In turn: no Herdr variables, no window connected, `hc` missing, `jq` missing, plannotator-tui missing, one that knows no `--result-file`, the file missing, an empty file. Each time the prompt appears within 15
seconds with a reason that names the cause; without `jq`, the reason is in a message after the answer. For a diff with no changes, Claude gets the reason.

A10. (R10) Write a comment, then press Esc in Claude, and in another run end Claude's process: the tab closes within 15 seconds, no process of the plugin is left, and the comment is there at the next review
of that document.

A11. (R11) Three reviews opened within one second, two of them from one Claude's machine: three tabs, and each answer reaches its own Claude.

A12. (R12) In an empty configuration with only this marketplace added, the plugin installs without a question, and `claude plugin validate` passes for the plugin and the marketplace. Following the README's switch in an
open session, a plan opens in the other plugin only.

A13. (Constraints) A document with `$(touch x)`, backticks and quotes in its text and its name is shown and returned literally, and no file `x` appears. During a review others can't read the plugin's files, and
afterwards these are gone. `git status`, the index and the refs are the same before and after a diff review. With a delivery command in the user's own plannotator-tui settings, comments still reach Claude.

A14. (Out of scope) The tests of `herdr-review` and `spec-review` pass unchanged. A search of the plugin and its documents for the user's project and container names finds none.

## Decisions

- The user chose: a separate plugin; no pinned version; Claude Code's own prompt also after an approval in plannotator-tui; diff comments at each send; switching with `claude plugin enable` and `disable`.
- An approval's comments ask for no new round — the user approved, and plannotator-tui calls them non-blocking.
- A plan or spec review closes when Claude stops waiting, instead of offering to send its comments as a message as `herdr-review` does — nobody waits for the answer, and the comments are kept.
- Comments left on text that has changed since are not sent, and only plannotator-tui's footer tells [12] — the plugin can't see them. The README says so.
