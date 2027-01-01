# Maintainers' tools: never installed, only linted.
SHELL_SOURCES += $(filter-out tools/install.mk tools/render-wordmark tools/emoji-list,$(wildcard tools/*)) ci/run
