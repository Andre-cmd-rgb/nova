//! nova-dictate itself, with stand-ins for what it runs.

use std::fs;
use std::os::unix::process::ExitStatusExt;
use std::process::{Command, Stdio};

use nova_sd::testing::{runnable, scratch};

const MICROPHONE: &str = r#"[
    {"id": 61, "type": "PipeWire:Interface:Node", "info": {"props": {
        "media.class": "Audio/Source", "node.name": "alsa_input.usb-Yeti", "node.nick": "Yeti"}}},
    {"id": 40, "type": "PipeWire:Interface:Metadata", "props": {"metadata.name": "default"},
        "metadata": [{"subject": 0, "key": "default.audio.source",
            "value": {"name": "alsa_input.usb-Yeti"}}]}
]"#;

#[test]
fn a_crash_leaves_nothing_of_what_was_said_on_the_disk() {
    let dir = scratch("dictation-crash");
    let model = dir.join("state/nova/dictation/model");
    fs::create_dir_all(&model).unwrap();
    fs::create_dir(dir.join("bin")).unwrap();
    // A model that never loads, and a crash as soon as it listens.
    let fifo = Command::new("mkfifo").arg(model.join("vocab.txt")).status();
    assert!(fifo.unwrap().success());
    runnable(
        &dir.join("bin/pw-dump"),
        &format!("#!/bin/sh\necho '{MICROPHONE}'\n"),
    );
    runnable(
        &dir.join("bin/pw-record"),
        "#!/bin/sh\nkill -ABRT $PPID\nexec sleep 20\n",
    );
    let path = std::env::var("PATH").unwrap();
    let mut dictation = Command::new(env!("CARGO_BIN_EXE_nova-dictate"))
        .current_dir(dir.path())
        .env("PATH", format!("{}/bin:{path}", dir.path().display()))
        .env("XDG_STATE_HOME", dir.join("state"))
        .env("XDG_CONFIG_HOME", dir.join("config"))
        .env("XDG_RUNTIME_DIR", dir.path())
        .stdin(Stdio::piped())
        .spawn()
        .unwrap();
    // Kept open: without the shell it would end by itself.
    let shell = dictation.stdin.take();
    let ended = dictation.wait().unwrap();
    drop(shell);
    assert_eq!(ended.signal(), Some(6), "{ended:?}");
    assert!(!ended.core_dumped());
}
