# Nova build entry point. `make DESTDIR=... install` is the only way files reach a
# system; the nova PKGBUILD runs exactly that. Each component contributes an
# install.mk that appends to INSTALL_TARGETS, SHELL_SOURCES, TEST_DIRS and
# TEST_SCRIPTS (standalone test programs that exit non-zero on failure).

PREFIX   ?= /usr
DESTDIR  ?=
# Never this system's own /: the nova package puts Nova there, through
# pacman. A build root left empty (DESTDIR unset, or a variable that was) once
# aimed a test's install at /, which only a missing permission stopped.
ifneq ($(filter install install-%,$(MAKECMDGOALS)),)
ifeq ($(filter-out /,$(abspath $(or $(DESTDIR),/))),)
$(error make install needs DESTDIR, the root to install into, and never this system's /: the nova package puts Nova there, through pacman)
endif
endif
SYSCONFDIR ?= /etc
NOVA_SHARE := $(PREFIX)/share/nova
NOVA_LIB   := $(PREFIX)/lib/nova
NOVA_BIN   := $(NOVA_LIB)/bin
SYSTEMD_SYSTEM := $(PREFIX)/lib/systemd/system
SYSTEMD_USER   := $(PREFIX)/lib/systemd/user

INSTALL_TARGETS :=
SHELL_SOURCES   :=
QML_DIRS        :=
TEST_DIRS       := tests/unit
TEST_SCRIPTS    :=

include $(sort $(wildcard */install.mk */*/install.mk))

.PHONY: all install lint lint-shell lint-patterns lint-cache lint-lua lint-qml lint-workflows check-names check-conflicts check-doc-paths test
all:
	@echo "Nothing to build here; see packaging/ for packages. Targets: install lint test"

install: $(INSTALL_TARGETS)

lint: lint-shell lint-patterns lint-cache lint-lua lint-qml lint-workflows check-names check-conflicts check-doc-paths

# A few files a shellcheck, as many at once as there are CPUs: one after
# another, the ~250 files took 21 s here and 18 to 33 s on CI. xargs fails
# (123) when any of them does.
lint-shell:
	printf '%s\n' $(SHELL_SOURCES) | xargs -P "$$(nproc)" -n 8 shellcheck -x -S warning

# Kinds of bug found more than once (a translated listing parsed, exec keeping
# 2>/dev/null, journalctl -g under pipefail, & in a bash replacement, a QML
# root shadowing Item.state): tools/lint-patterns says which.
lint-patterns:
	tools/lint-patterns

# The user's cache, which any Flatpak given xdg-cache can write to, used only
# on the lines tools/lint-cache lists, each with why.
lint-cache:
	tools/lint-cache

# The Hyprland configs: a syntax error there leaves the session, or the greeter,
# without its config.
lint-lua:
	git ls-files -z '*.lua' | xargs -0 -r luac -p

# Errors fail the lint; the warnings (mostly qs.* imports qmllint cannot resolve)
# are printed only when it fails, next to the error.
lint-qml:
	@set -e; log=$$(mktemp); trap 'rm -f "$$log"' EXIT; \
	for d in $(QML_DIRS); do \
	  find $$d -name '*.qml' -print0 | \
	    xargs -0 -r /usr/lib/qt6/bin/qmllint --max-warnings -1 >"$$log" 2>&1 || { cat "$$log" >&2; exit 1; }; \
	done

lint-workflows:
	actionlint

# The project Nova's shell began from is named nowhere; NOTICE keeps its
# license's notice, which is what the license asks for (docs/ARCHITECTURE.md,
# Naming). The [m] keeps this line from matching itself; git grep exits 1 for
# no match, and above that for an error.
check-names:
	@status=0; git grep -n -i --untracked -e 'o[m]archy' || status=$$?; \
	if [ $$status -eq 0 ]; then \
	  echo "a name from before Nova, listed above" >&2; exit 1; \
	elif [ $$status -ne 1 ]; then exit $$status; fi

# A merge's or a rebase's conflict markers, committed: a rebase once left
# them in docs/ARCHITECTURE.md, and nothing else stopped it. The middle one,
# a line of =, is left out: Markdown underlines a heading with it. Binary
# files are not read (-I): git does not merge them by line, so markers are
# never written into one, and a picture's bytes can hold the same seven
# characters after a newline. As for check-names, git grep exits 1 for no
# match, and above that for an error; tests/unit/tools/check-conflicts.bats
# shows both. git grep -I takes a file marked -diff or binary, by a
# .gitattributes in any folder, for binary too, and reads none of it: only
# the golden pictures may be so marked, and any other file so marked fails
# here, listed. git check-attr says what each file is marked with, in
# records of path, attribute and value, each ended by a NUL, as a path may
# hold a newline or a tab.
check-conflicts:
	@git rev-parse --git-dir >/dev/null || exit $$?; \
	hidden=$$(git ls-files -z --cached --others --exclude-standard | git check-attr -z --stdin diff binary | \
	  awk 'BEGIN { RS = "\0" } NR % 3 == 1 { path = $$0 } NR % 3 == 2 { name = $$0 } \
	    NR % 3 == 0 && ((name == "diff" && $$0 == "unset") || (name == "binary" && $$0 == "set")) && path !~ /^src\/theme\/tests\/golden\/[^\/]*\.ppm$$/ && !seen[path]++ { print path }'); \
	if [ -n "$$hidden" ]; then \
	  printf '%s\n' "$$hidden"; echo "files marked -diff or binary, listed above, which git grep -I does not read: only the golden pictures may be" >&2; exit 1; \
	fi; \
	status=0; git grep -n -I --untracked -E '^(<<<<<<<|>>>>>>>) ' || status=$$?; \
	if [ $$status -eq 0 ]; then \
	  echo "conflict markers, listed above" >&2; exit 1; \
	elif [ $$status -ne 1 ]; then exit $$status; fi

# A file or folder of the repository that the docs name in backticks and it
# does not have: one moved or dropped, or named before the change that
# brings it has landed. tools/doc-paths-check says which, and where.
check-doc-paths:
	tools/doc-paths-check

# The test files side by side, as many at a time as there are CPUs, where GNU
# parallel is there for bats to run them with (CI has it); one after another
# without it. The tests of one file stay in a row: bats shares its jobs among
# them by looking for a free one once a second, which on CI's four CPUs made
# four jobs no faster than one.
BATS_JOBS := $(shell parallel --version 2>/dev/null | grep -q 'GNU parallel' && nproc)

# The unit tests: every bats file under TEST_DIRS, and TEST_SCRIPTS.
UNIT_TESTS = $(sort $(shell find -L $(TEST_DIRS) -type f -name '*.bats')) $(TEST_SCRIPTS)

# TEST_SHARD=<k>/<n>: part k of n of them alone, as CI runs them in n jobs
# side by side; tools/test-shards splits them, each file into one part, the
# parts about as long as each other, and starts the longest first. With
# TEST_LOG=<dir>, the part keeps there the list of what it ran
# (unit-<k>of<n>.list), which CI checks every file is in once, and how long
# each took (GNU parallel's job log of bats' files, .joblog, and the
# scripts' .times), which tests/test-times is made from.
TEST_SHARD := 1/1
TEST_PART = $(TEST_LOG)/unit-$(subst /,of,$(TEST_SHARD))

# No stdin of the caller's: CI gives the tests none, and a stub or a program
# that read one here (a terminal, a pipe that stays open) made a test wait
# for good on one machine and pass on the other. BATS_REPORT=<dir> keeps
# bats' report of the run as well (of this part's bats files), in
# <dir>/report.tap, with the file of each test (tools/bats-report), for
# CI's tools/skips-check, which each unit part runs on its own report.
test:
	@set -e; files=$$(tools/test-shards $(TEST_SHARD) $(UNIT_TESTS)); \
	bats=$$(printf '%s\n' $$files | grep '\.bats$$') || { echo "make test: part $(TEST_SHARD) has no bats file" >&2; exit 2; }; \
	$(if $(TEST_LOG),mkdir -p $(TEST_LOG); printf '%s\n' $$files >$(TEST_PART).list; export PARALLEL='--joblog $(TEST_PART).joblog';) \
	$(if $(BATS_REPORT),mkdir -p $(BATS_REPORT);) \
	echo "bats, part $(TEST_SHARD): $$(printf '%s\n' $$bats | wc -l) files"; \
	$(if $(BATS_REPORT),BATS_REPORT_FILENAME=report.tap) bats $(if $(BATS_JOBS),--jobs $(BATS_JOBS) --no-parallelize-within-files) $(if $(BATS_REPORT),--report-formatter $(CURDIR)/tools/bats-report --output $(BATS_REPORT)) $$bats </dev/null; \
	for t in $$files; do \
	  case $$t in *.bats) continue ;; esac; \
	  echo "$$t"; start=$$(date +%s.%N); bash "$$t" >/dev/null </dev/null; \
	  if [ -n "$(TEST_LOG)" ]; then echo "$$start $$(date +%s.%N) $$t" | awk '{ printf "%.1f %s\n", $$2 - $$1, $$3 }' >>"$(TEST_PART).times"; fi; \
	done
