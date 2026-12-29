## Communication

### Drafting rule
Draft PR replies, review comments, commit messages, Linear updates, and any other user-facing text for my approval before posting or committing. Don't post to GitHub/Linear or run `git commit` until I've seen the draft.

## Writing style

Be concise by default. Never use em dashes anywhere: chat, code, comments, commit messages, PR text, docs. Prefer short paragraphs and bullet lists. A commit message gets a one-line subject and at most 3 bullets. PR replies and docs say what the reader needs to act on, then stop. I'll ask for more if I need it.

## How to start a task

### Investigation order
Before implementing or searching the codebase, confirm what I'm asking for. It's one of these: a design question, a review of existing work, or new implementation. Check whether an open PR or branch already covers it. State the repo you're operating in before you start exploring.

# General rules

- Leave working code alone unless I ask. When fixing a bug or adding a feature, limit changes to the specific area requested.
- Prefer the simplest approach first. Don't add Pydantic validators, complex abstractions, or over-engineered solutions when a simple inline fix works. Ask before choosing between approaches if unclear.
- Change files with the Edit and Write tools, not python, sed, or heredoc scripts. Scripted edits skip review and add permission prompts.
- Run the formatter, linter and tests that CI runs before calling work done. Enable the repo's git hooks once per clone if it has them.
- Tests use temp directories, never real system paths. Anything that touches real user data needs my approval first and must be undoable.

# Code style

- Comment only what the code can't say, in one line by default. Don't write a comment or doc comment that restates a name or type, unless the package is a public API. Never describe the change ("added X", "now uses Y").
- Don't encode state in a nil pointer or an in-band sentinel such as `*bool`, `-1` or "zero means now". Use an explicit value, an enum or a set.
- Name flag and magic number literals instead of writing `0x2`.
- Before opening a PR, run the `pstack:comment-sicko` agent on the branch's diff and act on its accepted findings. (`/pstack:no-comments` does the same but only I can invoke it.)

# Workflow

- Before making any changes, explain your hypothesis for the root cause and the evidence for it. Wait for confirmation before editing code.
- When asked to implement something, read the relevant code and propose a plan that names each file to change and the approach for it. Don't write any code until I approve the plan.
- When fixing a bug, first write a test that reproduces it and verify it fails. Then fix the code and verify the test passes. Do not modify any code that the failing test doesn't exercise.
- When a subagent implements a change, its brief requires it to quote the failing test output before the fix. Check that output before accepting the work.

# Git

- Commit subjects follow Conventional Commits, 72 characters at most. Add no trailers.
- Commit and branch from a git worktree, never the primary checkout, because other sessions may share it. A user-level hook blocks `git commit`, `git checkout -b` and `git switch -c` there.
- Commit with `git commit --only <paths>` so the commit includes only those paths.
- Messages say what the change does, not how it was tidied.
- Local notes stay untracked.
- Keep PRs independent. Never cherry-pick commits between PR branches. Ask which PR a change belongs in.
- PR titles follow Conventional Commits. The `NOCC=1` prefix skips the commit hook. Use it only when I ask for a non-conventional message.
- Before saying a PR is merged or CI is green, check with `gh pr view` or `gh pr checks`.
- Run `git push` and `gh pr create/edit/comment/merge` as their own Bash call, not chained after checks or `cd`, so my approval prompt shows only that action.

# Verification

- Run the linters and type checkers that CI uses. Quote their output before claiming code is clean.
- For anything that writes to a live system or external data, dry-run first and show me the planned changes.

# SQL

- Run SQL with `olifant psql`, or `db <env> <name>` for RDS, never `psql`. It takes psql's arguments and records each query, plan and timing.
- Before you write or tune a query, run `olifant search <words>` to see what was tried. `olifant history <id>` lists every run of the same query and `olifant show <id>` prints its plan.
- Put `--note "..."` before psql's own arguments on every run. olifant masks the values, so the note is the only record of them. Name the org or tenant, any other value that changes the result, and what you changed since the last attempt, such as `--note "org 1234, 30 days, after index on created_at"`.
- olifant compares runs with different values as the same query. Check the earlier run's note before you trust a comparison.
- Sessions are read-only. Ask me before you add `--write`.

# .NET

- Run every dotnet command through `baton`: `baton dotnet build X`, `baton dotnet test X --filter Y`. Do the same for a recipe or script that calls dotnet, such as `baton just RECIPE`. baton runs one dotnet command at a time across all sessions and saves each timing. `dn build X` is short for `baton dotnet build X`.
- A command may wait its turn. Run it in the background or with a 10 minute tool timeout.
- To judge a speed-up, alternate the variants with `baton --a "old=CMD" --b "new=CMD" dotnet build X`. `baton impact` compares the median time of each label. `baton history` lists the runs. `baton --help` explains the rest.

# Environment

- `brw` is my own Homebrew-compatible client, not a typo for `brew`.
- GNU `timeout` isn't installed on macOS. Use a background job instead.
- The homelab is Flux-managed Kubernetes. Check the kubectl context first, and make changes through homelab repo PRs, not by hand.
- In frontend code, use Tailwind spacing tokens, not arbitrary values like `pl-[42px]`.

# Docker

- Use `host.docker.internal` instead of `localhost` to reach the host from a container on macOS and Windows.
- Always check that the Go version works with the target base image.

# Rules and what enforces them

When I correct a mistake, add or update its row. If the rule was already here with nothing enforcing it, enforce it in the same change. Drop a row once its mistake can't happen.

| Rule | Enforced by |
| --- | --- |
| No em or en dashes in commits, PR text, gh comments or Linear posts | `~/.claude/hooks/no-em-dash.sh` blocks the call |
| Change files with Edit or Write, not `sed -i`, `perl -i`, python writes or heredocs | `~/.claude/hooks/no-scripted-edits.sh` blocks the call |
| Commit and branch only from a worktree | `~/.claude/hooks/primary-checkout.sh` |
| New branches start from a freshly fetched remote ref | `~/.claude/hooks/fresh-base.sh` blocks the call |
| Conventional Commits subjects | `~/.claude/hooks/check-conventional.sh` |
| No GNU `timeout` | `~/.claude/hooks/no-gnu-timeout.sh` |
| Run SQL with `olifant psql` and a `--note`, never `psql` | `olifant hook` blocks the call where olifant is installed |
| Show drafts before posting or pushing | `ask` permissions on `git push`, `gh pr create/edit/comment/review` and `gh api` writes |
| Push and PR commands run as their own Bash call | Nothing. It's a judgment call. |
| hadrian-platform needs .NET SDK 10 | SessionStart hook in `~/src/work/.agents/.claude/settings.local.json` sets `DOTNET_ROOT` and `PATH` |
| Run dotnet through `baton` | `baton hook` blocks dotnet commands that build or test, where baton is installed. It does not see dotnet inside a `just` recipe or script. |
| Failing test first, including in subagent briefs | Nothing. It's a judgment call. |
| Run `pstack:comment-sicko` on the diff before a PR | Nothing. It's a judgment call. |
