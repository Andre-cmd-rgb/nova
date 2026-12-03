//! Battery Life (`nova battery`) and the battery panel's line
//! (`nova-battery-info`), as one library behind two programs.
//!
//! Battery Life keeps a record of the battery, a row a minute or so while
//! the shell runs, and says from it how long a charge lasts, what the
//! machine draws and where this battery really runs out. Its files and its
//! output have other readers (the shell, Settings, the root half's hibernate
//! decision, nova update's battery check), so they are written byte for byte
//! as the Bash version wrote them; the arithmetic is awk's (awk.rs) and the
//! JSON jq's (json.rs). The kernel's files are read directly; the programs
//! asked (journalctl, UPower, nova battery limit) are asked only where their
//! answer is needed.

pub mod awk;
pub mod cli;
pub mod clock;
pub mod config;
pub mod ctx;
pub mod fsutil;
pub mod history;
pub mod info;
pub mod json;
pub mod learned;
pub mod now;
pub mod paths;
pub mod record;
pub mod supply;
pub mod upower;

#[cfg(test)]
mod testing;
