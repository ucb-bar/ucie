#!/usr/bin/env python3
"""Ties a proof to the logic behind the names that Chisel makes up.

    generated_names.py add PROVEN RTL > unreachable.txt
    generated_names.py check PROVEN RTL

A name such as _GEN_40 or _pmExit_T_1 only counts what came before it, so with
any change of the RTL it can stand for other logic. PROVEN is the output of
join_proofs.py. "add" puts a hash of that logic at the end of each proven line
with such a name. RTL is the folder of the Verilog that the proof has read. The
hash stays the same if only the numbers of the names change.

A name that is only declared, or not at all, has its logic elsewhere. The hash
can't tell of a change there, so that is an error in both.

"check" is an error if a definition in RTL isn't the one that was proven. The
scripts that write the exclusions do the same check.
"""
import functools
import hashlib
import pathlib
import re
import sys

GENERATED = re.compile(r"(?<![\w.$'])(?:\w*_T|_GEN)(?:_\d+)?(?![\w$])")
MARK = "defined="


@functools.lru_cache(maxsize=None)
def read_definitions(rtl, module):
    """Text behind each generated name of the module."""
    text = re.sub(r"//.*", "", (pathlib.Path(rtl) / f"{module}.sv").read_text())
    found = {}
    for name, value in re.findall(r"^\s*(?:wire|reg|logic)\b[^;=]*?(\w+)"
                                  r"\s*(?:=([^;]*))?;", text, re.M):
        if GENERATED.fullmatch(name):
            found[name] = " ".join(value.split())
    return found


def hash_text(rtl, module, text):
    """Hash of the text with the logic in place of each generated name."""
    definitions = read_definitions(rtl, module)

    @functools.lru_cache(maxsize=None)
    def hash_name(name):
        if not definitions.get(name):
            sys.exit(f"{module}: {name} has no definition in its declaration, "
                     f"in the line {text}")
        return hash_line(definitions[name])

    def hash_line(line):
        line = GENERATED.sub(lambda found: hash_name(found.group()), line)
        return hashlib.sha256(line.encode()).hexdigest()[:8]

    return hash_line(text) if GENERATED.search(text) else None


def split_mark(fields):
    """Fields of a line without the hash, and the hash."""
    if fields[-1].startswith(MARK):
        return fields[:-1], fields[-1].removeprefix(MARK)
    return fields, None


def check(proven, rtl):
    """Stops if a generated name has changed since the proof."""
    changed = []
    for line in open(proven):
        fields, proven_hash = split_mark(line.rstrip("\n").split("\t"))
        if fields[0] != "proven" or fields[1] == "arc":
            continue
        if hash_text(rtl, *fields[2:4]) != proven_hash:
            changed.append(" ".join(fields[1:5]))
    if changed:
        sys.exit("\n".join([f"{len(changed)} proven lines have generated names "
                            "with another definition or without a hash. Repeat "
                            "their proof on this RTL", *changed]))


def main():
    task, proven, rtl = sys.argv[1:]
    if task == "check":
        check(proven, rtl)
        return
    for line in open(proven):
        fields, _ = split_mark(line.rstrip("\n").split("\t"))
        found = None
        if fields[0] == "proven" and fields[1] != "arc":
            found = hash_text(rtl, *fields[2:4])
        print("\t".join([*fields, MARK + found] if found else fields))


if __name__ == "__main__":
    main()
