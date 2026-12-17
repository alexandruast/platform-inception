# Normalizes line endings to LF (.gitattributes, renormalized index + rewritten working tree) and sets the exec bit
# on every tracked *.sh in platform-inception. Run once from anywhere: py .claude/actions/20261217-repo-hygiene.py
# Check: bash .claude/tests/20261217-repo-hygiene.sh
import pathlib, subprocess, sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
GITATTR = ROOT / ".gitattributes"
CONTENT = "* text=auto eol=lf\n"

def git(*args, check=True):
    return subprocess.run(["git", "-C", str(ROOT), *args], check=check, capture_output=True, text=True).stdout

# anchors: no .gitattributes yet, no uncommitted changes to tracked files (the working tree gets rewritten)
if GITATTR.exists():
    sys.exit(f"anchor failed: {GITATTR} already exists")
if subprocess.run(["git", "-C", str(ROOT), "diff", "--quiet", "HEAD"]).returncode != 0:
    sys.exit("anchor failed: tracked files have uncommitted changes")
sh_files = [f for f in git("ls-files", "*.sh").splitlines()]
if not sh_files:
    sys.exit("anchor failed: no tracked *.sh files")

GITATTR.write_text(CONTENT, newline="\n")
git("add", ".gitattributes")
git("add", "--renormalize", ".")
# rewrite the working tree from the (renormalized) index; checkout-index -f skips stat-clean files
for f in git("ls-files").splitlines():
    (ROOT / f).unlink(missing_ok=True)
git("checkout", "--", ".")
git("update-index", "--chmod=+x", *sh_files)
print(f"renormalized; exec bit set on {len(sh_files)} scripts")
