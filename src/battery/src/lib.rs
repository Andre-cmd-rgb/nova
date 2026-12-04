//! Battery Life (`nova battery`) and the battery panel's line
//! (`nova-battery-info`), as one library behind two programs.
//!
//! Battery Life keeps a record of the battery, a row a minute or so while
//! the shell runs, and says from it how long a charge lasts, what the
//! machine draws and where this battery really runs out. Its files and its
//! output have other readers (the shell, Settings, the root half's hibernate
//! decision, nova update's battery check), so they are written byte for byte
//! as the Bash version wrote them, but where that was wrong (Battery Life's
//! README lists where); the arithmetic is awk's (awk.rs) and the JSON jq's
//! (json.rs). The kernel's files are read directly; the programs asked
//! (journalctl, UPower, nova battery limit) are asked only where their
//! answer is needed.

// The two programs' mains are all that is public: the rest is the crate's,
// so the compiler finds what nothing uses.
mod awk;
pub mod cli;
mod clock;
mod config;
mod ctx;
mod fsutil;
mod history;
pub mod info;
mod json;
mod learned;
mod now;
mod paths;
mod record;
mod supply;
mod upower;

#[cfg(test)]
mod fuzz;
#[cfg(test)]
mod testing;
