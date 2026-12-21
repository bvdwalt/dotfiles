---
name: commit
description: Write a conventional commit message and commit the staged changes after confirmation
---

# Conventional Commit Skill

Write a conventional commit message for the staged changes, then run `git commit` after confirmation.

## Steps

1. Run the following in parallel to understand the full scope of changes:
   - `git diff --staged`: staged changes ready to commit
   - `git diff main..HEAD`: commits already on this branch but not yet on main
   - `git log --oneline -5`: match the repo's existing commit style
2. Do NOT look at unstaged changes; only staged changes and existing branch commits matter
3. Pick the Conventional Commits type and an optional scope. Mark a breaking change with `!` or a `BREAKING CHANGE:` footer.
4. Write a short, imperative description, with the whole subject 72 characters at most: what it does, not what you did
5. Add a body if the *why* isn't obvious from the description

## Output and confirmation

1. Show the proposed commit message as plain text (no code fences)
2. Ask the user to confirm before committing and wait for explicit approval
3. Once confirmed, run `git commit` using a HEREDOC to pass the message:

```
git commit -m "$(cat <<'EOF'
<subject>

<body if any>
EOF
)"
```

4. Report success or any error from git
