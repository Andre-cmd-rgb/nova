//! nova-battery-info: the battery panel's fields and the battery
//! notification's line.

fn main() {
    std::process::exit(nova_battery::info::main(
        std::env::args_os().skip(1).collect(),
    ));
}
