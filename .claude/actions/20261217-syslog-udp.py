#!/usr/bin/env python3
# rsyslog -> fluent-bit over UDP 127.0.0.1:514 instead of /tmp/fluent-bit.sock: SELinux denies syslogd_t writes to the
# tmp_t socket, and every denial is logged and forwarded again (setroubleshootd loop).
# Run: py .claude/actions/20261217-syslog-udp.py   Check: bash .claude/tests/20261217-syslog-udp.sh [live]
import pathlib
import sys

R = pathlib.Path(__file__).resolve().parents[2] / "ansible/roles"
EDITS = {
    R / "rsyslog/files/rsyslog.d/99-forward.conf": [
        ("$ModLoad omuxsock\n$OMUxSockSocket /tmp/fluent-bit.sock\n*.* :omuxsock:\n", "*.* @127.0.0.1:514\n"),
    ],
    R / "fluent-bit/files/fluent-bit.conf": [
        ("    Path     /tmp/fluent-bit.sock\n    Mode     unix_udp\n",
         "    Mode     udp\n    Listen   127.0.0.1\n    Port     514\n"),
    ],
}

texts = {}
for f, edits in EDITS.items():
    t = f.read_bytes().decode("utf-8")
    if "\r\n" in t:
        sys.exit(f"unexpected CRLF in {f}")
    for old, _ in edits:
        n = t.count(old)
        if n != 1:
            sys.exit(f"anchor count {n} != 1 in {f}: {old[:40]!r}")
    texts[f] = t
for f, edits in EDITS.items():
    for old, new in edits:
        texts[f] = texts[f].replace(old, new)
    f.write_bytes(texts[f].encode("utf-8"))
    print(f"patched {f}")
