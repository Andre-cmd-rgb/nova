//! nova-battery: Battery Life's command, `nova battery`, and the helper the
//! shell's plugin runs (its bin/batterylife leads here).

fn main() {
    std::process::exit(nova_battery::cli::main(
        std::env::args_os().skip(1).collect(),
    ));
}
