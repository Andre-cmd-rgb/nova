//! A decoder run on a picture from outside, in nova-sandboxed.
//!
//! The backgrounds folder holds what was put there, downloads among them,
//! and the picker makes a thumbnail of each one before any is chosen. libvips
//! reads every format it knows, so it runs where it sees that one file and a
//! folder of its own to write in, and nothing else of the account's, nor the
//! network (src/cli/bin/nova-sandboxed). Without the sandbox it does not run:
//! no thumbnail, rather than one made outside.

use std::env;
use std::ffi::OsString;
use std::path::{self, Path, PathBuf};
use std::process::Command;

extern "C" {
    fn geteuid() -> u32;
}

/// The helper: Nova's, or a test's (NOVA_SANDBOXED, never read as root).
fn helper() -> PathBuf {
    // SAFETY: geteuid has no preconditions and cannot fail.
    let root = unsafe { geteuid() } == 0;
    env::var_os("NOVA_SANDBOXED")
        .filter(|v| !v.is_empty() && !root)
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("/usr/lib/nova/bin/nova-sandboxed"))
}

/// `program` (given its arguments next), run on `file` with `folder` the one
/// place it may write; `vars` are set for it, the sandbox starting with none.
pub fn decoder(program: &str, file: &Path, folder: &Path, vars: &[(&str, &str)]) -> Command {
    let absolute = |p: &Path| path::absolute(p).unwrap_or_else(|_| p.to_path_buf());
    let mut cmd = Command::new(helper());
    cmd.arg(absolute(file)).arg(absolute(folder)).arg("env");
    for (name, value) in vars {
        let mut pair = OsString::from(name);
        pair.push("=");
        pair.push(value);
        cmd.arg(pair);
    }
    cmd.arg(program);
    cmd
}
