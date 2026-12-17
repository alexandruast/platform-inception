# Runtime fixes found by the Rocky 10 e2e run (ansible-core 2.22, Jenkins 2.580, Nomad 2, docker 29), after 20261217-el10-update.py.
# Re-runnable: an edit whose old text is gone and whose new text is present counts as applied.
# Run: py .claude/actions/20261217-el10-compat.py   Check: bash .claude/tests/20261217-el10-compat.sh
import pathlib, sys

I = pathlib.Path(__file__).resolve().parents[2]
A = I / "ansible"
edits = []


def E(path, old, new, count=1):
    edits.append((path, old, new, count))


# ansible-core 2.19+: play vars must be a mapping
for p in ["target-consul-server", "target-factory-jenkins", "target-nomad-compute", "target-nomad-server",
          "target-origin-jenkins", "target-prod-jenkins", "target-sandbox", "target-vault-server"]:
    E(A / f"{p}.yml", "  vars:\n    - repos_enabled: true\n    - force_setup: true\n",
      "  vars:\n    repos_enabled: true\n    force_setup: true\n")
for p in ["target-workstation"]:  # vault.yml: removed by 20261217-cleanup.py
    E(A / f"{p}.yml", "  vars:\n    - repos_enabled: true\n", "  vars:\n    repos_enabled: true\n")

# ansible-core 2.22: template header overrides must be booleans
for p in ["ansible/roles/docker/templates/daemon.json.j2", "builders/nomad-job.hcl-S1GENERIC.j2", "builders/nomad-job.hcl-default.j2",
          "services/sys-fabio/nomad-job.hcl.j2", "services/sys-fluentd/nomad-job.hcl.j2"]:
    E(I / p, '#jinja2: lstrip_blocks: "True"\n', "#jinja2: lstrip_blocks: True\n")

# ansible-core 2.22 needs setfacl to hand temp files to an unprivileged become_user (user-ssh-key as jenkins)
E(A / "roles/base/vars/redhat.yml", "base_packages:\n  - bash\n", "base_packages:\n  - acl\n  - bash\n")

# Jenkins fails to boot without fontconfig + a font ("Fontconfig head is null"); the headless JDK does not pull them in
FONTS = '''- name: "fonts present"
  package:
    name:
      - fontconfig
      - dejavu-sans-fonts
    state: present
  become: true

'''
E(A / "roles/jenkins/tasks/main.yml", '- name: "service binaries downloaded and installed"\n',
  FONTS + '- name: "service binaries downloaded and installed"\n')
E(A / "roles/jenkins/tasks/main.yml", FONTS + FONTS, FONTS)  # undoes a double insert by an earlier version of this script

# gs-rest-service pins a JDK 17 gradle toolchain the JDK 25 gradle image cannot provide; maven compiles --release 17 on JDK 25
C = I.parent / "platform-conf/import/platform-conf"
E(C / "sandbox/services/be-java-echo.yml", "build_profile:  gradle-jdk25\n# build_profile:  maven-jdk25",
  "build_profile:  maven-jdk25\n# build_profile:  gradle-jdk25")

# ================================================================ apply: check every anchor, then write
errors, out = [], {}
for p, old, new, count in edits:
    text = out.get(p) or p.read_bytes().decode("utf-8")
    eol = "\r\n" if "\r\n" in text else "\n"  # platform-conf files are CRLF; keep them that way
    old, new = old.replace("\n", eol), new.replace("\n", eol)
    n = text.count(old)
    if (new in text if old in new else n == 0 and (new == "" or new in text)):
        continue  # already applied (an insertion counts as applied once its new text is present)
    elif n == count:
        out[p] = text.replace(old, new)
    else:
        errors.append(f"{p}: expected {count} x {old[:60]!r}, found {n}")
if errors:
    sys.exit("[action] nothing written:\n  " + "\n  ".join(errors))
for p, text in out.items():
    with open(p, "w", encoding="utf-8", newline="") as f:
        f.write(text)
print(f"[action] {len(out)} files edited")
