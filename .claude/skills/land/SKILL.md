---
name: land
description: Land the finished work - commit it, lint and format, deslop the prose, amend the commit, push. Use when Alex says "land".
---

# Land

Puts the work in the tree onto the current branch and pushes it. Never create a branch.

## 1. Commit

- Look at `git status` and `git diff` first. Stage the files the work changed, by name. Leave out
  anything marked TEMPORARY or never-commit (probes, `Tests/BookholdUITests/DuoTourUITests.swift`),
  gitignored fixtures, and secrets.
- Write the message as the change itself: a subject line, then a short body saying what changed and
  why. No Claude, Anthropic, AI tool, session URL or co-author line anywhere in it.
- Commit.

## 2. Lint and format

- Run `Scripts/check.sh --fix`, then `Scripts/check.sh`. Never call `swift-format`, `swiftlint`,
  `shfmt` or `shellcheck` directly.
- A file the formatter refuses as dirty goes through `Scripts/format.sh --allow-dirty <file>`.
- Fix whatever is still failing by hand until `Scripts/check.sh` passes. A warning that predates the
  work stays as it was.

## 3. Deslop

- Run the `deslop` skill over every piece of prose the commit touches: the commit message, anything
  under `Documentation/` (the day's history note included), `README.md`, `CLAUDE.md`, `TODO.md`.
- Apply what it finds. The message is rewritten in step 4.

## 4. Amend

- Stage what steps 2 and 3 changed, and only that.
- `git commit --amend`, with the deslopped message where it changed (`-F` from a file), or
  `--no-edit` where it didn't.
- Check the result: `git show --stat HEAD` lists only the intended files, and the message carries no
  attribution.

## 5. Push

- `git push`. If it's rejected because the remote moved, stop and report it rather than forcing.
- Report the commit's hash and subject, and anything left out of it.
