#!/usr/bin/env python3
"""Log in on the board's serial console and run commands there, through
tyc4a-serialweb. For when the board has no network.

    serial-login.py '<command>' ['<command>' ...]

The service is the only reader of the serial line, so everything goes
through it: writes to its /send, reads from its log file. The password is
taken from the environment variable TYC4A_PW and sent as hex; the board
does not echo it, and neither does this script print it.

What the line needs (2026-12-29): at 1500000 baud this adapter's
characters get misread on the board now and then (a long line, or a line
typed while the board is busy right after the login). So the script waits
until the console has been quiet for a second, sends in pieces, and looks
that the echo of a command is the command before it presses Enter: a line
that arrived wrong never runs. Keep what you send through it short; for
anything longer, put a script on the board first and type its path.

Environment: TYC4A_PW (needed), SERIALWEB_URL (default
http://127.0.0.1:8091), SERIALWEB_LOG (default
/root/tyc4a/.opensrc-tools/serial/serial.log).

How it tells where it is: "login: ", then the password prompt ("Password: "
or, in the locale of this board, "密码： "), then the shell prompt "# ".
If a shell prompt is there already, it just runs. It logs out at the end,
so that no root shell is left open on the line."""
import json
import os
import re
import sys
import time
import urllib.request

URL = os.environ.get("SERIALWEB_URL", "http://127.0.0.1:8091")
LOG = os.environ.get("SERIALWEB_LOG", "/root/tyc4a/.opensrc-tools/serial/serial.log")
LOGIN_OR_PROMPT = re.compile(r"(login: ?|# ?)$")
PASSWORD, PROMPT = re.compile(r"(Password|密码)[：:]?\s*$"), re.compile(r"# ?$")
ESCAPES = re.compile(r"\x1b\[[0-9;?]*[a-zA-Z]|\x1b\][pozy0-9]*[^\x07]*\x07?")

CHUNK, DELAY = 16, 0.05       # bytes per piece, seconds between pieces


def send(data, chunked=False):
    step = CHUNK if chunked else len(data)
    for i in range(0, len(data), step):
        body = json.dumps({"hex": data[i:i + step].hex()}).encode()
        req = urllib.request.Request(URL + "/send", data=body, method="POST")
        with urllib.request.urlopen(req, timeout=5) as r:
            json.loads(r.read())
        if i + step < len(data):
            time.sleep(DELAY)


def read_new(offset):
    """What the log gained since `offset`: printed out, as text. Returns
    (text, new offset)."""
    size = os.path.getsize(LOG)
    if size <= offset:
        return "", offset
    with open(LOG, "rb") as f:
        f.seek(offset)
        chunk = f.read(size - offset)
    text = chunk.decode("utf-8", "replace")
    sys.stdout.write(text)
    sys.stdout.flush()
    return text, size


def wait_for(offset, pattern, timeout, start_text=""):
    """Read until `pattern` ends the received text (trailing line ends and
    spaces ignored). Returns (text, new offset); exits when it does not come."""
    text, end = start_text, time.monotonic() + timeout
    while time.monotonic() < end:
        new, offset = read_new(offset)
        if new:
            text = (text + new)[-16384:]
            if pattern.search(text.rstrip(" \r\n")):
                return text, offset
        time.sleep(0.2)
    sys.exit("\nserial-login: no '%s' within %d s" % (pattern.pattern, timeout))


def quiet(offset, seconds):
    """Wait until the line has been silent for `seconds`."""
    text, end = "", time.monotonic() + seconds
    while time.monotonic() < end:
        time.sleep(0.1)
        new, offset = read_new(offset)
        if new:
            text += new
            end = time.monotonic() + seconds
    return text, offset


def run_command(command, offset):
    """Type the command without the Enter, look that the board echoes it
    as it was sent, and only then press Enter: a line that arrives wrong
    must not run."""
    for attempt in (1, 2, 3):
        _, offset = quiet(offset, 1.0)
        print()
        send(command.encode(), chunked=True)
        time.sleep(1.0)
        echoed, offset = quiet(offset, 1.0)
        if command in ESCAPES.sub("", echoed).replace("\r", ""):
            send(b"\r")
            _, offset = wait_for(offset, PROMPT, 120)
            return offset
        print("\nserial-login: the board echoed something else than what was sent (attempt %d); "
              "clearing the line and typing again" % attempt)
        send(b"\x15")          # Ctrl-U: clears the line, in case something is still being edited
        time.sleep(0.5)
    sys.exit("\nserial-login: giving up on: " + command)


def main():
    if not os.environ.get("TYC4A_PW"):
        sys.exit("TYC4A_PW is not set")
    commands = sys.argv[1:] or ["uptime"]
    offset = os.path.getsize(LOG)
    send(b"\r")
    got, offset = wait_for(offset, LOGIN_OR_PROMPT, 20)
    if not PROMPT.search(got.rstrip()):         # at the login prompt: log in
        send(b"root\r")
        _, offset = wait_for(offset, PASSWORD, 10)
        send(os.environ["TYC4A_PW"].encode() + b"\r", chunked=True)
        _, offset = wait_for(offset, PROMPT, 20)
    for command in commands:
        offset = run_command(command, offset)
    _, offset = quiet(offset, 0.5)
    send(b"exit\r")        # back to the login prompt: no root shell left open
    time.sleep(1)
    print("\nserial-login: done, logged out")


if __name__ == "__main__":
    main()
