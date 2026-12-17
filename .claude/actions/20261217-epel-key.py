# epel-repo role (workstation): dnf refused the downloaded epel-release rpm on EL10 ("Public key ... is not installed");
# the EPEL 10 signing key is imported first.
# One-shot: every anchor is checked before anything is written.
# Run: py .claude/actions/20261217-epel-key.py   Check: bash .claude/tests/20261217-epel-key.sh
import pathlib, sys

R = pathlib.Path(__file__).resolve().parents[2] / "ansible/roles/epel-repo"
edits = [
    (R / "vars/main.yml",
     'epel_release_installer_url: "https://dl.fedoraproject.org/pub/epel/{{epel_release_installer}}"',
     'epel_release_installer_url: "https://dl.fedoraproject.org/pub/epel/{{epel_release_installer}}"\n'
     'epel_release_key_url: "https://dl.fedoraproject.org/pub/epel/RPM-GPG-KEY-EPEL-10"'),
    (R / "tasks/main.yml",
     '  - name: "{{epel_release_installer}} package installed"\n',
     '  - name: "EPEL signing key imported"\n'
     '    rpm_key:\n'
     '      key: "{{epel_release_key_url}}"\n'
     '      state: present\n'
     '    become: true\n'
     '\n'
     '  - name: "{{epel_release_installer}} package installed"\n'),
]
out, errors = {}, []
for p, old, new in edits:
    text = p.read_bytes().decode("utf-8")
    if text.count(old) == 1:
        out[p] = text.replace(old, new)
    else:
        errors.append(f"{p}: expected 1 x {old[:60]!r}, found {text.count(old)}")
if errors:
    sys.exit("[action] nothing written:\n  " + "\n  ".join(errors))
for p, text in out.items():
    with open(p, "w", encoding="utf-8", newline="") as f:
        f.write(text)
print(f"[action] {len(out)} files edited")
