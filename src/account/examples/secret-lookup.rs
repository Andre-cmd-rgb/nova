//! What an app finds in the Secret Service, for
//! tests/unit/session/keyring-migrate.bats: the collection the default alias
//! names, and each unlocked item with the attributes given, a line each:
//!
//!   cargo build --package nova-account --example secret-lookup
//!   secret-lookup <attribute> <value>...
//!
//!   default: /org/freedesktop/secrets/collection/login
//!   item: /org/freedesktop/secrets/collection/login/1
//!
//! One connection, whose first question is a property of the service, as
//! nova-keyring-migrate's and libsecret's are. gnome-keyring takes a new
//! client in only on an idle callback it queues as the client's first message
//! comes, meant to run before that message is handled; GLib may handle the
//! message first, and a method that needs the client (ReadAlias, SearchItems)
//! is then refused as "not implemented". busctl's one call is always the
//! first, and the test failed so on CI. A property of the service needs no
//! client, and is answered from the daemon's main loop, which takes the
//! client in before it handles anything this asks after it.

use nova_sd::{Bus, Value};

const SERVICE: &str = "org.freedesktop.secrets";
const ROOT: &str = "/org/freedesktop/secrets";
const SERVICE_IFACE: &str = "org.freedesktop.Secret.Service";

fn main() {
    let words: Vec<String> = std::env::args().skip(1).collect();
    if words.is_empty() || !words.len().is_multiple_of(2) {
        eprintln!("Usage: secret-lookup <attribute> <value>...");
        std::process::exit(2);
    }
    if let Err(error) = lookup(&words) {
        eprintln!("secret-lookup: {error}");
        std::process::exit(1);
    }
}

fn lookup(words: &[String]) -> Result<(), nova_sd::Error> {
    let bus = Bus::user()?;
    bus.get_property(SERVICE, ROOT, SERVICE_IFACE, "Collections")?;
    let alias = bus.call(
        SERVICE,
        ROOT,
        SERVICE_IFACE,
        "ReadAlias",
        &[Value::str("default")],
    )?;
    println!(
        "default: {}",
        alias.first().and_then(Value::as_str).unwrap_or("")
    );
    let attributes = Value::Dict(
        "s".into(),
        "s".into(),
        words
            .chunks(2)
            .map(|pair| (Value::str(pair[0].as_str()), Value::str(pair[1].as_str())))
            .collect(),
    );
    let found = bus.call(SERVICE, ROOT, SERVICE_IFACE, "SearchItems", &[attributes])?;
    // Unlocked first, then locked: only the unlocked are an app's to read.
    for item in found.first().and_then(Value::as_list).unwrap_or_default() {
        if let Some(path) = item.as_str() {
            println!("item: {path}");
        }
    }
    Ok(())
}
