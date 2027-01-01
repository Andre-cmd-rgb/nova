//! Xwayland among Nova's commands, which come first on the session's PATH, is
//! the system's. Nova once started it late here; this goes with its line in
//! src/session/install.mk.

use std::os::unix::process::CommandExt;
use std::process::Command;

const XWAYLAND: &str = "/usr/bin/Xwayland";

fn main() {
    let error = Command::new(XWAYLAND)
        .args(std::env::args_os().skip(1))
        .exec();
    eprintln!("nova-xwayland: could not run {XWAYLAND}: {error}");
    std::process::exit(127);
}
