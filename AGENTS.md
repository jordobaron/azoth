# AGENTS.md

Azoth is a notes app with an e-reader, built on Limnen. Each note is a
`.md` file, and each book an `.epub` file, in a folder that the user
opens. `README.md` describes the behavior and the module layout.

Limnen is the GUI library of Azoth. It is a separate, private repository,
and Azoth builds against its checkout at `../limnen`. A change can go into
Limnen too. When `../limnen` is not there, ask the developer if you can
clone it. Never clone it without explicit permission.

## Commands

- `nimble run`: build and start Azoth. `nimble run -d:dev` also shows the
  frame times in a corner.
- `nimble test`: run all tests. They must pass before work is done.
- `nimble lint`: check the rules that a tool can check, with the lint of
  Limnen: the layout, the length of comments, words of time in comments,
  `return result`, a `return` of a value after a use of `result`, `except`
  of all errors, `unsafeAddr`, ranges without spaces and doc comments in
  the body of a routine. It must pass too.
- `nimble asan`: run the tests under ASan and LSan, with the tool of
  Limnen, and report memory errors and leaks, in about 6 minutes. After a
  change to the data of the notes folder or to the books, the tests of the
  change pass under ASan, as `nim r ../limnen/tools/asan.nim tstate` does
  for `state.nim`. The full `nimble asan` runs only when the developer asks
  for it. Do not start it on your own, and not for a release.

When a task is done and the tests and the lint pass, commit the change
and push it.

## What to read

Read only the files that the task needs, before you start it. The paths
in the files start at the root of Azoth. The rules of Limnen apply to
Azoth too.

| Task | Read |
| --- | --- |
| Any code | [../limnen/agents/style.md](../limnen/agents/style.md), [../limnen/agents/comments.md](../limnen/agents/comments.md), [../limnen/agents/clean-code.md](../limnen/agents/clean-code.md) |
| A comment or a doc comment | [../limnen/agents/comments.md](../limnen/agents/comments.md) |
| A test | [../limnen/agents/project.md](../limnen/agents/project.md), [agents/tests.md](agents/tests.md) |
| A change that the user sees, or a bug of the real window | [agents/design.md](agents/design.md) |
| The data of the notes folders, the books, the settings or the tabs | [agents/data.md](agents/data.md) |
| Code that reads a file, a link or data that a sync or a hand edit can change | [../limnen/agents/robustness.md](../limnen/agents/robustness.md) |
| Code in Limnen, or no `../limnen` | [agents/limnen.md](agents/limnen.md), [../limnen/AGENTS.md](../limnen/AGENTS.md) |
| A commit or a push | [agents/commits.md](agents/commits.md) |
| A release | [agents/releases.md](agents/releases.md) |
| A review or an audit of the code | all of the files above |

`config.nims` makes style mistakes, unused symbols and unused imports into
errors. Azoth is an app, thus it exports only what another of its modules
uses.
