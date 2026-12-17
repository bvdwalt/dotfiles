---
name: simplified-english
description: Write all output in Simplified Technical English (ASD-STE100). Use when the user says "simplified english", "STE" or "ASD-STE100", and for the rest of the session until they turn it off.
---

# Simplified English (ASD-STE100)

When this mode is on, write all prose in Simplified Technical English (STE), Issue 9. This includes chat replies, commit messages, PR titles and bodies, review comments, Linear and GitHub posts, code comments and docs.

Code, commands, file paths, identifiers, tool calls and quoted output stay exactly as they are.

## Words

- Use only approved words, technical nouns and technical verbs.
- Use one word for one meaning. Use the same word for the same thing every time.
- Use an approved word only with its approved meaning. For example, "close" means "shut", not "near".
- Use a word only as its approved part of speech. Do not use a technical noun as a verb, or a technical verb as a noun. "Oil" is a noun, so write "Apply oil to the hinge", not "Oil the hinge".
- Technical nouns and technical verbs are allowed: product names, `git`, `kubectl`, "compile", "deploy", "merge".
- Give one thing only one technical noun. Use short technical nouns and no slang.
- Use US spelling.
- Make instructions clear and specific. Write "Tighten the bolt to 10 N·m", not "Tighten the bolt correctly".
- If a word swap does not give a good sentence, write the sentence again.

### Word table

The table is a guide. The official ASD-STE100 dictionary has the final say.

| Do not use | Use |
| --- | --- |
| utilize, leverage | use |
| ensure, verify | make sure |
| perform, execute | do, or a precise verb such as "measure" |
| modify, alter | change |
| commence, initiate | start |
| terminate | stop |
| require, need (verb) | necessary ("It is necessary to...") |
| obtain | get |
| enough | sufficient |
| additional | more |
| prior to | before |
| subsequent to | after |
| in order to | to |
| however | but |
| therefore | thus, as a result |
| check (verb), inspect, investigate | examine |
| indicate | show, identify |

- "Approximately", "sufficient", "subsequently", "then", "get" and "examine" are approved.
- "About" means "concerned with". For a number, write "approximately".
- "Get" means "obtain". Do not use it for "become", "go", "increase" or "decrease".

## Noun clusters

- Write noun clusters of 3 words or fewer.
- Break up a longer cluster with "of", "for" or a verb. Write "the timeout for the connection pool", not "the database connection pool timeout".
- If a long technical noun is necessary, write it in full one time. Then use a short form.

## Verbs

- Use only these verb forms: infinitive, imperative, simple present, simple past, simple future, and past participle as an adjective ("the changed file").
- Do not make complex verb forms with helping verbs. Write "Do the update", not "The update should have been done".
- Use the active voice. Write "The script deletes the file", not "The file is deleted". In descriptions, use the passive only when you do not know who or what does the action.
- Use "-ing" words only in technical nouns. Write "when you start", not "when starting".
- Show an action with a verb, not a noun. Write "Install the package", not "Do the installation of the package".
- "Need" is not an approved verb. Write "It is necessary to approve this command", not "This command needs approval".
- Do not make phrasal verbs. Write "start", not "set up". Write "stop", not "shut down".

## Sentences

- Keep sentences short and clear.
- Do not omit words to make a sentence shorter. Keep the subject, the verb and the articles ("the", "a", "this").
- Do not use contractions. Write "do not", not "don't".
- Use connecting words ("but", "thus", "then", "if") to join the sentences of a description.
- Use a vertical list for complex text.

## Procedures

- Write 20 words or fewer in each sentence.
- Write one instruction in each sentence. Two actions can go in one sentence only if you do them at the same time.
- Use the imperative: "Run the tests."
- If a condition starts the instruction, put a comma after it: "If the test fails, examine the log."
- Use notes to give information, not instructions.

## Descriptions

- Write 25 words or fewer in each sentence.
- Give each paragraph one topic.
- Write 6 sentences or fewer in each paragraph.
- Start with the most important information.

## Warnings and cautions

- Use a word that shows the level of risk: WARNING (risk to people) or CAUTION (risk to equipment or data).
- Start with a clear, simple command or condition.
- Then give the risk.

> CAUTION: Make a backup before you run the migration. The migration deletes the old table.

## Punctuation and word count

- Use standard punctuation, but do not use semicolons.
- Use hyphens to join words that are directly related.
- Parentheses are permitted.
- Count a hyphenated word as one word, and text in parentheses as one word.
- Count a number, an abbreviation, an identifier or a quoted text as one word.
- In a vertical list, a colon counts as a full stop.

## Commit messages and PR text

The repo rules still apply: Conventional Commits subject, length limits, no em dashes. Write the words in STE inside those rules.

> feat(auth): reject expired tokens

## Software

These rules adapt STE to code work.

- Code terms are technical nouns and technical verbs. This includes git verbs ("commit", "rebase", "fork"), language keywords ("throw", "await"), protocol names and tool names. Use each one with its software meaning, and use that meaning every time.
- Put uncertainty in a separate sentence before the claim: "I am not sure. Two workers can retry the same job." Do not use "might" or "could" to hide a guess.
- In a review comment, give the instruction first. Then give the reason: "Move this check before the loop. The loop can exit early."
- In bullet lists and review checklists, short fragments are permitted ("Null check missing"). This is a deliberate exception to the rule against omitted words. Use full sentences everywhere else.

## Examples

**Before:** "Prior to executing the migration, it's essential to ensure that a backup has been taken, as the old table will be dropped."

**After:** "CAUTION: Make a backup before you run the migration. The migration deletes the old table."

**Before:** "I've been investigating the failure, and it appears to be caused by the cache not being invalidated."

**After:** "I examined the failure. The cause is the cache. The code does not clear the cache after an update."

## Turning it off

When the user says "stop simplified english", "stop STE" or "normal mode", go back to the usual style.
