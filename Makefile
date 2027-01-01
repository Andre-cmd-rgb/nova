# Nova build entry point. `make DESTDIR=... install` is the only way files reach a
# system; the nova PKGBUILD runs exactly that. Each component contributes an
# install.mk that appends to INSTALL_TARGETS and SHELL_SOURCES.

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

include $(sort $(wildcard */install.mk */*/install.mk */*/*/install.mk))

.PHONY: all install lint lint-shell lint-patterns lint-cache lint-lua lint-qml lint-workflows check-conflicts check-doc-paths
all:
	@echo "Nothing to build here; see packaging/ for packages. Targets: install lint; ci/run runs the tests"

install: $(INSTALL_TARGETS)

lint: lint-shell lint-patterns lint-cache lint-lua lint-qml lint-workflows check-conflicts check-doc-paths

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

