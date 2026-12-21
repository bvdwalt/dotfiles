---
name: commit-draft
description: Write a conventional commit message based on staged changes and branch commits vs main, without committing
---

# Conventional Commit Message Skill

Write a conventional commit message for the current staged/unstaged changes. Print the message only; do not commit.

## Steps

1. Run the following in parallel to understand the full scope of changes:
   - `git diff --staged`: staged changes ready to commit
   - `git diff main..HEAD`: commits already on this branch but not yet on main
   - `git log --oneline -5`: match the repo's existing commit style
2. Do NOT look at unstaged changes; only staged changes and existing branch commits matter
3. Pick the Conventional Commits type and an optional scope. Mark a breaking change with `!` or a `BREAKING CHANGE:` footer.
4. Write a short, imperative description, with the whole subject 72 characters at most: what it does, not what you did
5. Add a body if the *why* isn't obvious from the description

## Output

Print the commit message as plain text: no code fences, no explanation, no filler.

If the changes are complex, also include a short body paragraph separated by a blank line.
