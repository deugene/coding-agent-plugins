---
name: review
description: Opens changes (uncommitted, staged, or a whole branch) or a Markdown file in plannotator-tui for the user to review and comment on. Use when the user asks to review your changes, a diff, a branch or a Markdown file, or when an instruction calls for a review by the user. Also use it when a message starts with "Review from the user in plannotator-tui:".
argument-hint: "[changes | staged | branch [base] | file.md]"
allowed-tools: Bash(bash "${CLAUDE_PLUGIN_ROOT}/scripts/open-review.sh" *)
---

# Review in plannotator-tui

Opens a review for the user in a tab of its own in Herdr. It does not wait: the user may take minutes or days.

1. Choose what to show. Without a word from the user, take what the conversation is about, else `changes`.

   | Argument | Shows |
   |---|---|
   | `changes` | changes that are not staged, and new files |
   | `staged` | staged changes |
   | `branch` | everything since the branch left its base, uncommitted changes included; name another base than the default branch as a second argument |
   | a path to a `.md` file | the file, formatted |

2. From the repository, run:

   ```sh
   bash "${CLAUDE_PLUGIN_ROOT}/scripts/open-review.sh" changes
   ```

3. It failed: tell the user the reason it gives. Don't open the review in another way.
4. It is open: say so in one sentence, and **end your turn**. Ask no question meanwhile: while a question is open, the comments cannot reach you.

## When the comments come

A message that starts with `Review from the user in plannotator-tui:` is the user's own review, from that tab. More of them can follow from the same review. For each
comment it gives the file, the lines, the text it is about, and what the user wants. Do what each one asks, and answer the ones that are questions. `Outdated` means that
the text has changed since: use the quoted text to see what was meant. An approval means that the user has nothing more to change there; it approves nothing else that you asked about.
