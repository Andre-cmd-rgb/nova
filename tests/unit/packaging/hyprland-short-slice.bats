#!/usr/bin/env bats

# packaging/hyprland/short-time-slice.patch has Hyprland's main thread, the
# one that draws, ask the kernel for a time slice of 100 µs, so that it is let
# in sooner when it wakes while a build keeps the CPUs busy
# (docs/performance.md). The asking is NInit::askShortSlice(), in the header
# the patch adds (src/init/ShortSlice.hpp). Here that header is taken from the
# patch and built into a probe, which asks as Hyprland's main() does and then
# starts a thread and a process: the kernel's own account of each one's slice
# (/proc/self/task/<tid>/sched) says what the patched Hyprland gets.

load ../test_helper

PATCH=$REPO_ROOT/packaging/hyprland/short-time-slice.patch

setup() {
  setup_scratch
  awk '
    /^\+\+\+ b\/src\/init\/ShortSlice\.hpp$/ { inside = 1; next }
    inside && /^diff --git / { exit }
    inside && /^@@ / { next }
    inside && /^\+/ { print substr($0, 2) }
  ' "$PATCH" >"$SCRATCH/ShortSlice.hpp"
  cat >"$SCRATCH/probe.cpp" <<'EOF'
#include "ShortSlice.hpp"

#include <cstdio>
#include <fstream>
#include <string>
#include <sys/wait.h>
#include <thread>
#include <unistd.h>

// The slice the kernel gives this thread, in nanoseconds, or -1.
static long slice() {
    std::ifstream sched("/proc/self/task/" + std::to_string(gettid()) + "/sched");
    std::string   line;
    while (std::getline(sched, line))
        if (line.starts_with("se.slice"))
            return std::stol(line.substr(line.find(':') + 1));
    return -1;
}

int main() {
    std::printf("before %ld\n", slice());
    const char* why = NInit::askShortSlice();
    std::printf("asked %s\n", why ? why : "yes");
    std::printf("main %ld\n", slice());
    long fromThread = 0;
    std::thread([&] { fromThread = slice(); }).join();
    std::printf("thread %ld\n", fromThread);
    std::fflush(stdout);
    const pid_t child = fork();
    if (child == 0) {
        std::printf("process %ld\n", slice());
        std::fflush(stdout);
        _exit(0);
    }
    waitpid(child, nullptr, 0);
}
EOF
  g++ -std=c++20 -o "$SCRATCH/probe" "$SCRATCH/probe.cpp"
  # The kernel takes a fair task's slice from sched_attr since 6.12, and
  # says what it is in a task's sched file.
  local version
  version=$(uname -r)
  [[ $version =~ ^([0-9]+)\.([0-9]+) ]]
  if ((BASH_REMATCH[1] < 6 || (BASH_REMATCH[1] == 6 && BASH_REMATCH[2] < 12))); then
    needs "Linux 6.12 or later, which takes a slice from sched_attr (this is $version)"
  fi
  grep -q '^se.slice' /proc/self/sched || needs "se.slice in /proc/self/sched (a kernel that says a task's slice)"
}

teardown() { teardown_scratch; }

value() { sed -n "s/^$1 //p" <<<"$output"; }

@test "the thread that asks gets 100 µs; a thread and a process it starts later get the kernel's default" {
  run "$SCRATCH/probe"
  [ "$status" -eq 0 ]
  [ "$(value asked)" = yes ]
  [ "$(value main)" = 100000 ]
  local default
  default=$(value before)
  [[ $default =~ ^[0-9]+$ && $default != 100000 ]]
  [ "$(value thread)" = "$default" ]
  [ "$(value process)" = "$default" ]
}

@test "a thread at another policy than SCHED_OTHER is left as it is" {
  run chrt --batch 0 "$SCRATCH/probe"
  [ "$status" -eq 0 ]
  [ "$(value asked)" = "the thread's policy is not SCHED_OTHER" ]
  [ "$(value main)" = "$(value before)" ]
}
