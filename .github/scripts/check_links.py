#!/usr/bin/env python3
"""Checks that every link between our documents leads to an existing file and section."""
import os, re, sys
root = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..")
docs = []
for top in ('docs', 'verif', 'software', 'scala/test'):
    for d, sub, files in os.walk(os.path.join(root, top)):
        sub[:] = [s for s in sub if s not in ('out', 'vlsi')]
        docs += [os.path.join(d, f) for f in files if f.endswith('.md')]
docs += [os.path.join(root, f) for f in ('README.md', 'CONTRIBUTING.md')
         if os.path.exists(os.path.join(root, f))]
def prose(path):
    return re.sub(r'^ *```.*?^ *```', '', open(path).read(), flags=re.S | re.M)
def anchors(path):
    seen, out = {}, set()
    for title in re.findall(r'^#+ +(.*?) *$', prose(path), re.M):
        title = re.sub(r'\[([^\]]*)\]\([^)]*\)', r'\1', title)
        a = re.sub(r'[^\w\- ]', '', title.lower()).replace(' ', '-')
        n = seen.get(a, 0); seen[a] = n + 1
        out.add(a if n == 0 else f'{a}-{n}')
    return out
bad = count = 0
for doc in sorted(docs):
    for link in re.findall(r'\]\(([^)\s]+)\)', prose(doc)):
        if re.match(r'[a-z]+:', link): continue
        count += 1
        name, _, anchor = link.partition('#')
        target = os.path.normpath(os.path.join(os.path.dirname(doc), name)) if name else doc
        why = None
        if not os.path.exists(target): why = 'no such file'
        elif anchor and target.endswith('.md') and anchor not in anchors(target): why = 'no such section'
        if why:
            bad += 1; print(f'{os.path.relpath(doc, root)}: {link}: {why}')
print(f'{len(docs)} documents, {count} links, {bad} broken')
sys.exit(bad > 0)
