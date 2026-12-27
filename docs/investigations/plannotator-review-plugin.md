# Investigation: plan, spec and diff reviews in plannotator-tui

Date: 2026-12-26. plannotator-tui 0.25.0, Claude Code 2.1.358, `hc` 0.1.23, herdr-app 0.1.21, this repository at `2592be9`.

Question: can a new plugin, `plannotator-review`, give Claude Code the review loop of `herdr-review` with
[plannotator-tui](https://github.com/plannotator/plannotator-tui) as the screen, so that it works in every Herdr client that shows terminals?

**Answer: yes.** No blocker was found. The constraints below shape the design.

"Probed" means run in an isolated Herdr window or a private tmux with scratch files. "Read" means taken from code or docs only.

## Why a plugin of our own

1. plannotator-tui ships no Claude Code hook or plugin, only a skill marked as a draft. The main Plannotator plugin has a plan hook, which
   runs its browser tool. (read)
2. `plannotator-tui hc open|review` returns at once, offers an overlay, split or popup but no background tab, and shows nothing without `herdr-app`,
   which containers lack. (read: `hc/launch.rs`, `hc/show.rs`)
3. `herdr-review` finds plans and specs already (`plan.sh`, `question.sh`). Installed plugins can't share code, so that part is copied.
   **Wrong:** Claude Code copies what a symlink to another place in the same marketplace points to into its cache. (docs; probed with a local marketplace)
   Sharing it is left for later, as it changes the other plugins too.

## Findings

### Opening the review in Herdr

4. `hc run --bg --no-parent --label herdr.space=<bare id>` opens a background tab in about 0.5 s, and nothing on screen changes. (probed)
   Herdr then sets the label `where` on that terminal. With a parent, a hidden terminal has its parent's `where`, so only without one does it prove
   that there is a tab. (read)
5. The program gets the environment of the core, not of the caller: `PATH`, `HOME`, `CLAUDE_CONFIG_DIR` and umask don't carry over. (probed) Paths have to
   be absolute and variables passed with `env`.
6. The tab takes its name from the terminal's title, but only for a terminal that has reported a status of its own. (probed)
7. plannotator-tui reports that it is blocked as a record with an id. Herdr shows and announces nothing for that. A report without an id, from a
   wrapper, puts the review under "Needs you". It raises a notification only if it comes after the tab is there, and only without a parent. (probed)

### End of a plan or spec review

8. `--gate --json --result-file <new path>` gives one decision: (probed)

   | The user | Result file |
   |---|---|
   | approves | `approved`, with `feedback` if there are unsent notes |
   | sends | `annotated` with `feedback` |
   | quits | `dismissed`, also with unsent notes |
   | closes the tab, or the terminal is killed | none |

9. `hc get` says `finished` with the reason `killed` once the tab is closed. If only the program is killed, Herdr puts a shell in its place and the
   terminal stays `live`; the first word of `argv` changes then. A restart of the core does not disturb a review. (probed)
10. `hc wait` returns at once, because the review reports that it is blocked. (probed) The hook has to poll the file, and whether the wrapper in the tab still runs.
11. Without a parent a review outlives Claude, so the plugin has to end it. (probed)
12. Notes are stored per path and come back. Sent ones stay visible and are not sent again. Unsent ones on text that has gone are neither sent
    nor mentioned in the result: only the footer counts them. (probed)
    The same goes for the notes of an approval: the next one has only the new notes, also when the file has changed in between. (probed)
13. A path that starts with a dash opens a review without a gate. Flags first and an absolute path avoid that. (probed)
14. The file is not reloaded while it is open, and line numbers match the text that is shown. (probed)

### Diffs

15. `review --unstaged` (untracked files included), `review --staged` and `review --base <ref>` (from the merge base, uncommitted and untracked
    included) match the three kinds of `herdr-review`. There is no default base: the plugin has to find it. Nothing to show exits 1. (probed)
16. `review` has no result file. `PLANNOTATOR_TUI_DELIVER_CMD` gets the text on stdin at each send. Quitting, sending and approving all exit 0. (probed)
17. Comments, but not approvals, end with a fixed paragraph: "… Do not change any code until we have discussed the verdicts and validated findings."
    It can't be turned off. It was the same in five versions from 0.10.0 on. (probed; read) To cut it only on an exact match at the end loses nothing if it changes.
18. A delivery command is stopped after 30 s. Exit 75 keeps the notes for another try; 0 marks them as sent. (probed)
19. Inherited `HERDR_*`, `REX_*` and `PLANNOTATOR_TUI_*` variables can send the feedback elsewhere, for a gate too. (probed in part)

### Reaching Claude

20. `hc send` tags a text as `<hc from="…">`, another terminal's message, when both terminals have reported a status. `env -u HC_TERMINAL_ID hc send`
    arrives as the user's own message, checked with a real Claude Code. Having no parent does not prevent the tag. (probed)
21. While Claude works, the text is queued. At a permission prompt `hc send` exits 9 and types nothing. (probed)
22. While the user has a draft in Claude's prompt, `hc send` waits until 60 s after the user's **last key** there and then **appends the text to the
    draft and sends both**: with an older draft at once. A sender that is stopped while it waits has typed nothing. (probed) `hc` has no way to ask for a
    draft. `hc read` shows Claude's grey suggestions like typed text, but `hc attach --observe` shows the colours, and types nothing.
    (probed with Claude Code 2.1.358) `herdr-review` sends without such a check.

### Versions

23. The plugin doesn't pin a version. Documented are the gate's flags and decisions, the delivery command and its exits, and the kinds of diff. Not
    documented are the text of (17), the layout of diff comments, and the exit code of `review`. (read)
24. A version that lacks a flag exits with "unknown flag"; one that has it, run without a terminal, exits 2 and opens nothing. So the plugin can check
    before it opens a tab. (probed for 0.25.0)

### Hooks of Claude Code

25. Without `jq` a hook can only print a `systemMessage`. For a plan as for a question, Claude Code shows it after the answer. (probed on macOS and Debian)
26. A hook with `args` starts without a shell, so its parent is Claude on macOS and Debian. (probed) That needs 2.1.139. (changelog) The command has to be
    the script itself: `bash` with the script in `args` would run the event as commands in a version that ignores `args`. (shell part probed)
27. Esc sends TERM to a hook that waits. After Esc, or once Claude is killed, the hook, its tab's process and its folder were gone within about a second, for
    a plan and a question, on macOS and Debian, with stand-ins for `hc` and plannotator-tui. (probed) So no `Interrupt` hook is needed.

## Not tested

- plannotator-tui under `hc` in a container. The parts were probed: tabs from containers (see
  [spec-review-plugin.md](spec-review-plugin.md), finding 5), and the Linux arm64 binary on Debian 12.
- Whether a waiting review gets a banner on a phone.

## Tests

`herdr-review.test.sh` passes at `2592be9` in 2 min 32 s, mostly waiting. The new tests should run in groups side by side.
