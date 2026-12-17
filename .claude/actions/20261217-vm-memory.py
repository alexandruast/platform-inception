# VM memory sized from RSS measured in the Rocky 10 e2e container (2026-12-17), see the comment it adds to the Vagrantfile.
# One-shot: every anchor is checked before anything is written; a second run stops with "nothing written".
# Run: py .claude/actions/20261217-vm-memory.py   Check: bash .claude/tests/20261217-vm-memory.sh
import pathlib, sys

I = pathlib.Path(__file__).resolve().parents[2]
V = I / "Vagrantfile"
edits = []


def E(old, new, count=1):
    edits.append((old, new, count))


def mem(hostname, ip, old, new):
    E(f':hostname => "{hostname}",\n  :ip => "{ip}",\n  :box => box,\n  :memory => {old},',
      f':hostname => "{hostname}",\n  :ip => "{ip}",\n  :box => box,\n  :memory => {new},')


def mem_list(hostname, ip, old, new):  # entries of nomad_servers / compute_nodes are indented twice
    E(f'    :hostname => "{hostname}",\n    :ip => "{ip}",\n    :box => box,\n    :memory => {old},',
      f'    :hostname => "{hostname}",\n    :ip => "{ip}",\n    :box => box,\n    :memory => {new},')


E('box = "bento/rockylinux-10"\n\n',
  'box = "bento/rockylinux-10"\n\n'
  '# memory (MB), from RSS measured on Rocky 10: Jenkins = -Xmx (*/.scope) + ~150, vault ~500, consul/nomad ~110 each,\n'
  '# docker ~140, OS ~250; plus ansible/dnf while provisioning, docker builds (factory), nomad workloads (nodes)\n')
mem("origin", "192.168.169.171", 640, 1536)
mem("factory", "192.168.169.172", 800, 3072)
mem("prod", "192.168.169.173", 500, 1536)
mem_list("server1", "192.168.169.181", 500, 1024)
mem_list("server2", "192.168.169.182", 500, 1024)
mem_list("node1", "192.168.169.191", 1000, 2048)
mem_list("node2", "192.168.169.192", 1000, 2048)

# ================================================================ apply: check every anchor, then write
text = V.read_bytes().decode("utf-8")
errors = []
for old, new, count in edits:
    n = text.count(old)
    if n == count:
        text = text.replace(old, new)
    else:
        errors.append(f"expected {count} x {old[:70]!r}, found {n}")
if errors:
    sys.exit("[action] nothing written:\n  " + "\n  ".join(errors))
with open(V, "w", encoding="utf-8", newline="") as f:
    f.write(text)
print("[action] Vagrantfile edited")
