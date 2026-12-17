#!/usr/bin/env python3
# jenkins-query.sh / jenkins-setup.sh: --max-time on the short probe curls, so a request caught by a Jenkins
# restart cannot hang forever (the scriptText call stays unbounded: setup scripts can run for minutes).
# Run: py .claude/actions/20261217-jenkins-probe-timeout.py   Check: bash .claude/tests/20261217-jenkins-probe-timeout.sh
import pathlib
import sys

R = pathlib.Path(__file__).resolve().parents[2]
EDITS = {
    R / "jenkins-query.sh": [
        ("readonly connect_timeout=5\n", "readonly connect_timeout=5\nreadonly probe_timeout=10\n"),
        ("  curl --connect-timeout $connect_timeout --silent --output /dev/null $JENKINS_ADDR || true\n",
         "  curl --connect-timeout $connect_timeout --max-time $probe_timeout --silent --output /dev/null $JENKINS_ADDR || true\n"),
        ("  web_status=$(curl --connect-timeout $connect_timeout ${auth_args[*]} --silent",
         "  web_status=$(curl --connect-timeout $connect_timeout --max-time $probe_timeout ${auth_args[*]} --silent"),
        ('CSRF="$(curl --connect-timeout $connect_timeout ${auth_args[*]} -s ',
         'CSRF="$(curl --connect-timeout $connect_timeout --max-time $probe_timeout ${auth_args[*]} -s '),
        ('  crumb="$(curl --connect-timeout $connect_timeout ${auth_args[*]} --cookie-jar',
         '  crumb="$(curl --connect-timeout $connect_timeout --max-time $probe_timeout ${auth_args[*]} --cookie-jar'),
    ],
    R / "jenkins-setup.sh": [
        ("curl -s -o /dev/null -w '%{http_code}' --connect-timeout 5 --user",
         "curl -s -o /dev/null -w '%{http_code}' --connect-timeout 5 --max-time 10 --user"),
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
            sys.exit(f"anchor count {n} != 1 in {f}: {old[:50]!r}")
    texts[f] = t
for f, edits in EDITS.items():
    for old, new in edits:
        texts[f] = texts[f].replace(old, new)
    f.write_bytes(texts[f].encode("utf-8"))
    print(f"patched {f}")
