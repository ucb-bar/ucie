#!/usr/bin/env python3
"""Lists the modules whose Verilog differs between two folders written by `make rtl`"""
import difflib, os, re, sys


def modules(folder):
    """Text of each module by name, without comments, as these hold line numbers"""
    found = {}
    for name in sorted(os.listdir(folder)):
        if name.endswith(('.sv', '.v')):
            text = re.sub(r'//.*', '', open(os.path.join(folder, name)).read())
            for m in re.finditer(r'^module\s+(\w+).*?^endmodule', text, re.S | re.M):
                found[m[1]] = [line.rstrip() for line in m[0].split('\n') if line.strip()]
    return found


old_top, new_top = sys.argv[1:3]
print('## Verilog changes')
for design in sorted(os.listdir(new_top)):
    if not os.path.isdir(os.path.join(new_top, design)):
        continue
    if not os.path.isdir(os.path.join(old_top, design)):
        print(f'\n`{design}` is new.')
        continue
    old, new = (modules(os.path.join(top, design)) for top in (old_top, new_top))
    rows = []
    for name in sorted(old.keys() | new.keys()):
        if old.get(name) == new.get(name):
            continue
        lines = list(difflib.unified_diff(old.get(name, []), new.get(name, []), n=0))[2:]
        added, removed = (sum(line[0] == sign for line in lines) for sign in '+-')
        kind = 'New' if name not in old else 'Removed' if name not in new else 'Changed'
        rows.append(f'| `{name}` | {kind} | {added} | {removed} |')
    print(f'\n### {design}\n\n{len(rows)} of {len(old.keys() | new.keys())} modules differ.')
    if rows:
        print('\n| Module | Change | Lines added | Lines removed |\n|---|---|---|---|')
        print('\n'.join(rows))
