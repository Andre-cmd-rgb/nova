# Runs in the virtual machine as root: does what the host's vm.py sends down
# the port, a JSON line each, and sends back what it prints and how it ended.
import json
import os
import select
import signal
import subprocess
import time

path = "/dev/virtio-ports/vm.agent"
while not os.path.exists(path):
    time.sleep(0.05)
port = os.open(path, os.O_RDWR)


def send(**message):
    data = json.dumps(message).encode() + b"\n"
    while data:
        data = data[os.write(port, data):]


def lines():
    kept = b""
    while True:
        part = os.read(port, 65536)
        if not part:  # nobody on the other end yet
            time.sleep(0.1)
        kept += part
        while b"\n" in kept:
            line, kept = kept.split(b"\n", 1)
            yield line


send(ready=True)
for line in lines():
    try:
        order = json.loads(line)
    except ValueError:
        continue
    child = subprocess.Popen(["/usr/bin/bash", "-c", order["run"]], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                             stderr=subprocess.STDOUT, start_new_session=True, cwd="/")
    out, end, rest = child.stdout.fileno(), time.time() + order["timeout"], b""
    while True:
        ended = child.poll() is not None
        # What it left running may hold the pipe for ever: only what is there by now is read.
        if select.select([out], [], [], 0 if ended else 0.1)[0]:
            data = os.read(out, 32768)
            if data:
                rest += data
                try:
                    text, rest = rest.decode(), b""
                except UnicodeDecodeError as error:
                    cut = error.start if len(rest) - error.start < 4 else len(rest)
                    text, rest = rest[:cut].decode(errors="replace"), rest[cut:]
                send(id=order["id"], out=text)
                continue
        if ended:
            break
        if time.time() > end:
            os.killpg(child.pid, signal.SIGKILL)
            send(id=order["id"], out="\n(stopped: it took too long)\n")
    child.stdout.close()
    send(id=order["id"], status=child.returncode if child.returncode >= 0 else 128 - child.returncode)
