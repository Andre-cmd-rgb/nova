#!/usr/bin/env bats

# tools/release-notes: a release's notes, from the commits since the release
# before it, in a scratch repository with tags of its own.

load ../test_helper

setup() {
  setup_scratch
  export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
  export GIT_AUTHOR_NAME=Nova GIT_AUTHOR_EMAIL=nova@example.org
  export GIT_COMMITTER_NAME=Nova GIT_COMMITTER_EMAIL=nova@example.org
  cd "$SCRATCH"
  git init -q -b main .
}

teardown() { teardown_scratch; }

commit() { git commit -q --allow-empty -m "$1"; }
notes() { "$REPO_ROOT/tools/release-notes" "$1" https://github.com/someone/nova "${@:2}"; }

@test "the first tag has nothing before it, and points at the README" {
  commit 'feat(shell): a bar'
  git tag v1.0.0-rc.1
  run notes v1.0.0-rc.1
  [ "$status" -eq 0 ]
  [[ $output == "The first release in this numbering"* ]]
  [[ $output == *"(https://github.com/someone/nova#readme)"* ]]
}

@test "a candidate lists what is new, fixed and faster since the tag before it, each under its part" {
  commit 'feat(shell): a bar'
  git tag v1.0.0-rc.1
  commit 'fix(update): a backup that cannot be made stops the update'
  commit 'refactor(cli): two commands nothing called are gone'
  commit 'feat(installer): the install is one screen (with a bar)'
  commit 'perf: the tests run side by side'
  commit 'docs(images): the pictures taken again'
  commit 'feat!: a change that breaks'
  commit 'refactor(sharing)!: sending to a phone is gone'
  commit 'chore!: the old settings file is no longer read'
  git tag v1.0.0-rc.2
  run notes v1.0.0-rc.2
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = '## What changed since v1.0.0-rc.1' ]
  [ "${lines[1]}" = '### New' ]
  [ "${lines[2]}" = '- **installer:** the install is one screen (with a bar)' ]
  [ "${lines[3]}" = '- a change that breaks' ]
  [ "${lines[4]}" = '### Fixed' ]
  [ "${lines[5]}" = '- **update:** a backup that cannot be made stops the update' ]
  [ "${lines[6]}" = '### Faster' ]
  [ "${lines[7]}" = '- the tests run side by side' ]
  # What is taken out or changed for the person using Nova, whatever its
  # type, where its subject is marked with "!"; a feat so marked stays new.
  [ "${lines[8]}" = '### Removed or changed' ]
  [ "${lines[9]}" = '- **sharing:** sending to a phone is gone' ]
  [ "${lines[10]}" = '- the old settings file is no longer read' ]
  [ "${lines[11]}" = '[Every commit since v1.0.0-rc.1](https://github.com/someone/nova/compare/v1.0.0-rc.1...v1.0.0-rc.2)' ]
  [[ $output != *"two commands"* && $output != *"pictures"* ]]
  [ "$(grep -c 'a change that breaks' <<<"$output")" -eq 1 ]
}

@test "a final release is compared with the final one before it, not with its own candidates" {
  commit 'feat(shell): a bar'
  git tag v1.0.0-rc.1
  git tag v1.0.0
  commit 'fix(lock): the first'
  git tag v1.0.1-rc.1
  commit 'fix(lock): the second'
  git tag v1.0.1-rc.2
  git tag v1.0.1
  run notes v1.0.1
  [ "${lines[0]}" = '## What changed since v1.0.0' ]
  [[ $output == *"the first"* && $output == *"the second"* ]]
  [[ $output == *"/compare/v1.0.0...v1.0.1)"* ]]
  # The candidate after a final release is compared with it under its final name.
  run notes v1.0.1-rc.1
  [ "${lines[0]}" = '## What changed since v1.0.0' ]
  run notes v1.0.1-rc.2
  [ "${lines[0]}" = '## What changed since v1.0.1-rc.1' ]
  [[ $output != *"the first"* ]]
}

@test "a release with nothing a person would notice says so, and still links every commit" {
  commit 'feat(shell): a bar'
  git tag v1.0.0
  commit 'test(lock): one more'
  git tag v1.0.1-rc.1
  run notes v1.0.1-rc.1
  [[ $output == *"Nothing a person using Nova would notice."* ]]
  [[ $output == *"/compare/v1.0.0...v1.0.1-rc.1)"* ]]
}

@test "a tag that does not exist, or no address, is an error" {
  commit 'feat(shell): a bar'
  run notes v9.9.9
  [ "$status" -eq 1 ]
  run "$REPO_ROOT/tools/release-notes" v9.9.9
  [ "$status" -eq 2 ]
}

@test "a final release sums up the weeks since the final before it: new, better, fixed, by part, for people" {
  commit 'feat(shell): a bar'
  git tag v1.0.0
  commit 'fix(update): a stalled download is tried again'
  commit 'feat(theme): a theme of your own'
  git tag v1.0.1-rc.1
  commit 'perf(bar): the clock wakes once a minute'
  commit 'feat(apps): the App Center opens at once'
  commit 'feat(site): the landing page is calmer'
  commit 'fix(screenshots): btop in the pictures'
  commit 'fix(tools): lint-patterns finds more'
  commit 'fix(update): a stalled download is tried again'
  commit 'fix: a sentence without a part'
  commit 'refactor(sharing)!: sending to a phone is gone'
  commit 'test(lock): one more'
  git tag v1.0.1-rc.2
  git tag v1.0.1
  run notes v1.0.1
  [ "$status" -eq 0 ]
  [ "$output" = "## What changed since v1.0.0

### New

- **apps:** the App Center opens at once
- **theme:** a theme of your own

### Better

- **bar:** the clock wakes once a minute

### Fixed

- a sentence without a part
- **update:** a stalled download is tried again

### Removed or changed

- **sharing:** sending to a phone is gone

[Every commit since v1.0.0](https://github.com/someone/nova/compare/v1.0.0...v1.0.1)" ]
  # A candidate lists every commit as it came, the site's too.
  run notes v1.0.1-rc.2
  [[ $output == *"### Faster"* && $output == *"**site:** the landing page is calmer"* ]]
}

@test "the introduction written for a version goes first, main's before the tag's, then the candidate it is" {
  commit 'feat(shell): a bar'
  git tag v1.0.0-rc.1
  commit 'fix(lock): the first'
  mkdir -p docs/release-notes
  printf 'Nova is a desktop.\n\nIt is fast.\n' >docs/release-notes/1.0.0.md
  git add docs
  git commit -q -m 'docs(release): the first release, introduced'
  git tag v1.0.0-rc.2
  git tag v1.0.0
  # The first final release: its candidates go once it is out, so no link
  # to the one it is.
  run notes v1.0.0 --candidate v1.0.0-rc.2
  [ "$status" -eq 0 ]
  [ "$output" = "Nova is a desktop.

It is fast." ]
  # Written again on main after the tag: main's is the one.
  printf 'Nova is a desktop, said better.\n' >docs/release-notes/1.0.0.md
  git commit -q -am 'docs(release): the introduction, said better'
  run notes v1.0.0 --intro-from main
  [ "$output" = 'Nova is a desktop, said better.' ]
  # A ref that does not exist, or has none: the tag's own.
  run notes v1.0.0 --intro-from nowhere
  [ "${lines[0]}" = 'Nova is a desktop.' ]
  # Nothing written for the next version: its changes alone, and for its
  # final release the candidate it is first.
  git tag v1.0.1-rc.1
  run notes v1.0.1-rc.1
  [ "${lines[0]}" = '## What changed since v1.0.0' ]
  git tag v1.0.1
  run notes v1.0.1 --candidate v1.0.1-rc.1
  [ "${lines[0]}" = 'Nova 1.0.1 is [v1.0.1-rc.1](https://github.com/someone/nova/releases/tag/v1.0.1-rc.1), tested, under its final name.' ]
  [ "${lines[1]}" = '## What changed since v1.0.0' ]
}

@test "the first final release with nothing written for it says it is the first" {
  commit 'feat(shell): a bar'
  git tag v1.0.0-rc.1
  git tag v1.0.0
  run notes v1.0.0
  [ "$status" -eq 0 ]
  [[ $output == "Nova's first release, so there is none before it to compare it with."* ]]
  run "$REPO_ROOT/tools/release-notes" v1.0.0 https://github.com/someone/nova --candidate
  [ "$status" -eq 2 ]
  run "$REPO_ROOT/tools/release-notes" v1.0.0 https://github.com/someone/nova extra
  [ "$status" -eq 2 ]
}
