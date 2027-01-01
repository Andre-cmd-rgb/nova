//! nova-sd: D-Bus and the journal for Nova's Rust, from libsystemd.
//!
//! Nova's Rust has no crates. What a D-Bus or journal crate would be for
//! comes from the library the system already runs on: sd-bus for D-Bus (a
//! connection to the session or system bus, calls, properties, signals, a
//! name and an object of one's own) and sd-journal for the journal (entries
//! matched by their fields, followed as they come). Both give a descriptor
//! to poll, so that a watcher sleeps until there is something for it. And
//! the little JSON the daemons read and write (`json`): Hyprland's answers,
//! the shell's, PipeWire's graph. And base64. And desktop entries, read as GLib reads
//! them (`keyfile`), for nova-launch and the daemon alike. And a folder of
//! Nova's that another program of the account's can write to, the cache
//! (`Folder`): files written whole and read where they are files, no link
//! followed below the folder it starts from.
//!
//! ```no_run
//! use nova_sd::{Bus, Value};
//! let bus = Bus::system()?;
//! let lid = bus.get_property("org.freedesktop.login1", "/org/freedesktop/login1",
//!                            "org.freedesktop.login1.Manager", "LidClosed")?;
//! println!("lid closed: {:?}", lid.as_bool());
//! # Ok::<(), nova_sd::Error>(())
//! ```

pub mod base64;
mod bus;
mod error;
mod ffi;
pub mod folder;
mod journal;
pub mod json;
pub mod keyfile;
pub mod poll;
#[doc(hidden)]
pub mod testing;
mod value;

pub use bus::{
    rule, Bus, Deferred, Handler, Interface, Message, Slot, ERROR_FAILED, ERROR_INVALID_ARGS,
    ERROR_LIMITS_EXCEEDED, ERROR_NAME_HAS_NO_OWNER, ERROR_PROPERTY_READ_ONLY,
    ERROR_UNKNOWN_INTERFACE, ERROR_UNKNOWN_PROPERTY, NAME_ALLOW_REPLACEMENT, NAME_QUEUE,
    NAME_REPLACE_EXISTING,
};
pub use error::{Error, Result};
pub use folder::Folder;
pub use journal::{Change, Journal};
pub use value::{split_signature, Value};
