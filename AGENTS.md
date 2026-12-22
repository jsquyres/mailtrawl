# Working on MailTrawl

For anyone changing this repository, person or coding agent.

| Read | For |
| --- | --- |
| [SPEC.md](SPEC.md) | what MailTrawl does: behaviour, formats, timings, wording, and the pitfalls in section 17 |
| [DESIGN.md](DESIGN.md) | how it looks; `.impeccable/design.json` is its machine-readable companion: change them together |
| [PRODUCT.md](PRODUCT.md) | whom it is for and why |
| [README.md](README.md) | how to use, install and build it |

## Rules that don't bend

- **Mail's data is read-only.** Never write to `~/Library/Mail` or to Contacts.
- **Mail is private.** Never commit or share the index, screenshots of the app
  with real mail in it, or any name, address, subject or account from it.
  Examples and tests use made-up people at `example.com`, `example.org` or
  `*.example`.
- **No new dependencies** without agreement first. The app uses only what comes
  with macOS.
- **No credit to AI tools** in commits, code, documents or pull requests: no
  `Co-authored-by`, "Generated with", session links or the like. Whoever
  submits a change answers for it.

## The spec

`SPEC.md` is meant to be enough to rebuild the app from, so it has to stay true.

1. Read the sections that cover what you're changing before you start.
2. Change the spec in the same commit as the behaviour. That includes wording
   on screen, sizes, keys, timings, formats and command-line options. Update
   `README.md` and `DESIGN.md` too where they mention it.
3. If the code and the spec disagree, find out which is wrong. Don't quietly
   make one match the other; say in the commit which it was.
4. If a request goes against the spec, say so before building it.
5. When a bug teaches something that isn't obvious, add it to section 17.

## Code

- Swift 6 tools in Swift 5 language mode, for macOS 14 and later.
- It must build with the Command Line Tools alone. SwiftUI's `@State` and
  XCTest aren't available there: keep view state in an `ObservableObject` (with
  `@StateObject`), and use Swift Testing.
- **No compiler warnings**, in any commit, app or tests. Fix the cause; don't
  silence it. `scripts/run-tests.sh` runs the tests and fails if there are any,
  as CI does. A build repeats no warnings for files it doesn't compile again:
  `swift package clean` first shows them all. The linker's warnings that search
  paths under `CommandLineTools/Developer` are missing are a bug in Swift 6.4
  without Xcode, not ours.
- Everything without a user interface goes in `MailTrawlCore`, where it can be
  tested. The app target holds views, models and macOS glue. The command-line
  tool stays thin.
- What we know of Mail's private files stays in `MailLibrary.swift`, apart from
  its address tables (`AddressBook.swift`) and the `.emlx` format (`MIME.swift`).
- The query text is the only model of a search. The Fields panel and the year
  route read it and rewrite it.
- Never do slow work on the main thread. Searches must be cancellable down to
  the SQLite statement.
- Parsers never crash or give up on bad input. Mail is full of it.
- Raise `IndexStore.schemaVersion` when the tables change, or when parsing
  improves enough that mail already indexed should be read again.
- Colours, columns and fonts come from `Theme` and `Columns`. Red is for the
  brand and the main action, never for errors. Everything works in Dark Mode,
  with VoiceOver and from the keyboard.
- Match the code around you. Prefer the simple, direct solution, and don't add
  options, layers or fallbacks that nothing needs yet.
- Comments say why, or what isn't obvious, in plain sentences. They describe
  the code as it is, not its history.

## Tests

Run `scripts/run-tests.sh`, which is `swift test` plus a check for compiler
warnings; it takes a few seconds once built. Then try interface changes in
the real app (below), because tests don't see layout, focus or scrolling.

- New behaviour comes with tests. A bug fix comes with one that **fails without
  the fix**: check that it does, by undoing the fix for a moment.
- When behaviour changes, change its tests in the same commit. Never delete or
  weaken a test just to get past it.
- Never touch real mail, the real index or the user's settings. Use `FakeMail`
  (a made-up Mail folder) and `TestApp` (a model over a throwaway index).
- No sleeping for a fixed time, and nothing that depends on how fast the machine
  is. Wait for a condition with a generous deadline (`wait`, `settle`). Put a
  clock, timer, pointer or file reader in from outside, as `Reveal.now` and
  `AppModel.repeating` do.
- `MAILTRAWL_LIVE_TESTS=1 swift test` adds a test that waits for real file
  events from macOS. Run it when you change the file watcher.
- Changes to `check-commits.sh`, `check-signoffs.sh`, `run-tests.sh` or
  `version.sh` in `scripts` need a case in the `test-` script of the same name.
  Scripts pass `shellcheck` and run on macOS's own bash 3.2.

## Trying the app

```sh
scripts/make-signing-cert.sh   # once, so that macOS remembers permissions
scripts/build-app.sh
open build/MailTrawl.app
```

Always run the signed app, never `.build/debug/MailTrawl`: that one has no Full
Disk Access, and opens a second window asking for it. SPEC.md section 12 lists
launch arguments that open a given screen or search. The command-line tool is
`mailtrawl-cli`; give it `--index PATH` to stay away from the app's own index.

## Commits

Every commit lands on `main` exactly as you wrote it, and stays there. We work as
the Linux kernel does: a pull request is a series of patches, each worth reading.

- **One logical change per commit**, complete with its tests and documents.
- **Every commit builds without warnings and passes every test**, so that
  `git bisect` works. CI tests each one.
- **No fixup commits.** When a review or CI finds a problem, put the fix into the
  commit that caused it, and force-push the branch:

  ```sh
  git commit --fixup=<commit>
  git rebase -i --autosquash origin/main
  git push --force-with-lease
  ```

- **Every commit is signed off** by its author, with `git commit -s`. The line
  `Signed-off-by: Your Name <you@example.com>` says that you have the right to
  submit the change, as the [Developer Certificate of
  Origin](https://developercertificate.org) puts it. Only a person can say
  that: a coding agent signs off for someone only when they asked for it. For
  commits you already have: `git rebase --signoff origin/main`. If they carry
  another name or address of yours, first run
  `git commit --amend --reset-author` on each.
- **No merges in a branch.** Rebase onto `main` instead.
- A fix for something already on `main` is a commit of its own.

Messages follow [Conventional Commits](https://www.conventionalcommits.org/):

```
fix(core): retry files that could not be read

A file that Mail was still writing was indexed from its headers alone, and
stayed that way until it changed. Record a date that never matches, so that
the next full pass reads it again.

Signed-off-by: Jo Park <jo@example.com>
```

- The first line is `type(scope): description`, at most 72 characters and better
  under 50, in the imperative, without a final period. The scope is optional:
  `core`, `app`, `cli` or `release` are usual.
- After an empty line, say what was wrong or missing and why this is the right
  change, wrapped at 72 characters. The diff already shows how.
- The type decides the next version:

  | Type | Release |
  | --- | --- |
  | `feat` | minor: 0.1.0 → 0.2.0 |
  | `fix`, `perf`, `revert` | patch: 0.1.0 → 0.1.1 |
  | any with `!`, or a `BREAKING CHANGE:` footer | major; minor while below 1.0 |
  | `build`, `chore`, `ci`, `docs`, `refactor`, `style`, `test` | none by themselves |

- Breaking means that people must change something: a search that used to work, a
  command-line option, the oldest macOS supported. Rebuilding the index by
  itself isn't.
- Descriptions of commits that make a release become the changelog, so write them
  for the people who use MailTrawl.
- Git's own "Revert ..." message has the wrong form: write
  `revert: describe what goes`, and why.

To check messages as you commit:

```sh
printf '#!/bin/sh\nexec scripts/check-commits.sh --message "$1"\n' > .git/hooks/commit-msg
chmod +x .git/hooks/commit-msg
```

## Pull requests

Nothing reaches `main` except through a pull request, and nobody can bypass that.
Before opening one, or updating it:

```sh
git fetch origin && git rebase origin/main
scripts/check-commits.sh origin/main HEAD   # messages, fixups, merges
scripts/check-signoffs.sh origin/main HEAD  # sign-offs
scripts/test-commits.sh origin/main         # builds and tests every commit
```

These checks must pass, on a branch that is up to date with `main`:

| Check | Does |
| --- | --- |
| Commits | checks every message, and the scripts |
| DCO | checks that every commit is signed off by its author |
| Tests | builds and tests every commit, and fails on compiler warnings |
| App | builds the app for both processors, as a release does |

Say in the description what the series does and how you tried it. Settle every
review thread. Pull requests are merged by rebasing, never by squashing.

## Releases

Release Please keeps a pull request titled `chore(main): release X.Y.Z` with the next
version and the changelog. Merge it to release: it tags `vX.Y.Z`, and
`.github/workflows/release.yml` builds the app, attaches `MailTrawl-X.Y.Z.zip`
and publishes the release. Don't edit `version.txt`, `CHANGELOG.md` or
`.release-please-manifest.json` by hand. If publishing fails, the release stays a
draft; run the failed job again.

### Setting up the repository

Once, by its owner:

1. Create a [GitHub App](https://github.com/settings/apps/new) for Release Please.
   It is needed because GitHub starts no checks for pull requests made with a
   workflow's own token.
   - Turn off **Webhook → Active**.
   - Under **Repository permissions**, set **Contents**, **Issues** and **Pull
     requests** to *Read and write*.
   - Let it be installed **only on this account**.
   - Once it exists, generate a private key, and install the app on this
     repository only.
2. Store its client ID and private key, then delete the downloaded key:

   ```sh
   gh variable set RELEASE_APP_CLIENT_ID --repo jsquyres/mailtrawl --body '<client ID>'
   gh secret set RELEASE_APP_PRIVATE_KEY --repo jsquyres/mailtrawl < '<downloaded key>.pem'
   ```

3. Run `scripts/setup-github.sh`. It applies the settings and the rules in
   `.github/rulesets`. Run it again after changing them.
