#!/usr/bin/env python3
"""Checks new files and lines of a branch for content that must not be public:
server paths, private keys, tool output and large files."""
import re
import subprocess
import sys

BASE = sys.argv[1] if len(sys.argv) > 1 else "origin/main"
MAX_BYTES = 1_000_000
PATTERNS = {
    "server path": r"/(?:tools|bwrcq|scratch|users)/[A-Za-z]\S*/",
    "private key": r"BEGIN [A-Z ]*PRIVATE KEY",
    "access token": r"\bgh[pousr]_[A-Za-z0-9]{30,}|\bgithub_pat_\w{30,}",
    "license server": r"\b\d{4,5}@[a-z][\w.-]*\.(?:edu|com|org)\b",
}
FILES = r"\.(?:fsdb|vcd|shm|vdb|gds|oas|lib|lef|db|sdb|key|pem)$|(?:^|/)tools\.env$"


def git(*args):
    return subprocess.run(["git", *args], check=True, capture_output=True,
                          text=True, errors="replace").stdout


sizes = {}
for entry in git("ls-tree", "-r", "-l", "-z", "HEAD").split("\0"):
    if entry:
        info, path = entry.split("\t", 1)
        sizes[path] = info.split()[3]

found = []
for name in git("diff", "--name-only", "--diff-filter=AM", f"{BASE}...HEAD").splitlines():
    if re.search(FILES, name):
        found.append(f"{name}: file type")
    size = sizes.get(name, "-")
    if size.isdigit() and int(size) > MAX_BYTES:
        found.append(f"{name}: {size} bytes")
name = ""
for line in git("diff", "--unified=0", f"{BASE}...HEAD").splitlines():
    if line.startswith("+++ "):
        name = line[6:]
    elif line.startswith("+") and not name.startswith(".github/scripts/"):
        found += [f"{name}: {what}: {line[1:].strip()[:80]}"
                  for what, pattern in PATTERNS.items() if re.search(pattern, line)]
print("\n".join(found))
print(f"{len(found)} findings")
sys.exit(bool(found))
