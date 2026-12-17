# Follow-up to 20261217-remaining-fixes.py: jobs-backup accepts tar exit 1 ("file changed as we read it"), so a failed
# cd into JENKINS_HOME (sh exit 1) passed; it now exits 2.
# One-shot: the anchor is checked before anything is written.
# Run: py .claude/actions/20261217-backup-exit.py   Check: bash .claude/tests/20261217-backup-exit.sh
import pathlib, sys

P = pathlib.Path(__file__).resolve().parents[2] / "common/jobs-backup.groovy"
old, new = "'cd {{JENKINS_HOME}} && tar ", "'cd {{JENKINS_HOME}} || exit 2; tar "
text = P.read_bytes().decode("utf-8")
if text.count(old) != 1:
    sys.exit(f"[action] nothing written: expected 1 x {old!r}, found {text.count(old)}")
with open(P, "w", encoding="utf-8", newline="") as f:
    f.write(text.replace(old, new))
print("[action] common/jobs-backup.groovy edited")
