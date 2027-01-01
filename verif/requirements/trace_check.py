#!/usr/bin/env python3
"""Checks the traceability from the last formal run of every target.

Every in-scope requirement lists properties, and each one it lists is
proven (an assert) or covered (a cover) in some target. One that rests on
covers alone, a freedom or an example in the spec, is listed apart, and one
that rests on assumes alone counts as not proven. Every assume a
target makes is either the same property proven as an assert elsewhere, or
is listed by name in assumes.yaml as proven by a named assert, owed by a
named target, or a rule the spec puts on the remote die or the PHY. Every
result was made from the checkers and the RTL as they are now, which the
sums each run leaves in inputs.txt show. Every rule that docs/ names exists.

Run from anywhere after the targets have run. Exits 1 on any gap.
  python3 requirements/trace_check.py [--status DIR] [--rtl DIR] [--quiet]
"""

import argparse
import glob
import hashlib
import os
import re
import sys
from collections import defaultdict

import yaml

HERE = os.path.dirname(os.path.abspath(__file__))
VERIF = os.path.dirname(HERE)
DOCS = os.path.join(VERIF, '..', 'docs')
DEFAULT_STATUS = os.path.join(VERIF, 'out', 'formal')
DEFAULT_RTL = os.path.join(VERIF, '..', 'scala', 'out', 'verif', 'target')
ENV = {'chip', 'remote', 'phy', 'software', 'tool'}
# Blocks that a requirement or an assume may name before their target exists
LATER = {'d2d_adapter', 'd2d_adapter_sep', 'logphy_sideband_channel'}


def leaf(name):
    # <embedded>::Top.u_fv.g_lane[0].assert_x -> assert_x
    return name.rsplit('.', 1)[-1]


def read_status(status_dir, targets):
    """Target -> {leaf name -> [statuses of every instance]}."""
    out, missing = {}, []
    for t in targets:
        f = os.path.join(status_dir, t, 'proofs', 'status.txt')
        if not os.path.exists(f):
            missing.append(t)
            continue
        props = defaultdict(list)
        for line in open(f):
            parts = line.split()
            if len(parts) < 3 or ':' in parts[0].split('::', 1)[-1]:
                continue  # an assert's precondition cover
            if parts[2] == 'elsewhere':
                continue  # check_left looks at the target that has it
            props[leaf(parts[0])].append(parts[-1])
        out[t] = props
    return out, missing


def in_build(rtl_dir, target):
    """False for a target that the settings of this build leave out."""
    return not os.path.exists(os.path.join(rtl_dir, target, 'skipped.txt'))


def check_vacuous(status_dir, targets):
    """Rules whose precondition no trace reaches, so nothing tested them."""
    errs = []
    for t in targets:
        f = os.path.join(status_dir, t, 'proofs', 'status.txt')
        if not os.path.exists(f):
            continue
        for line in open(f):
            parts = line.split()
            if len(parts) < 3 or ':precondition' not in parts[0]:
                continue
            if parts[2] == 'elsewhere':
                continue
            if parts[-1] != 'covered':
                name = parts[0].split('.')[-1].split(':')[0]
                errs.append(f"{t}: {name} precondition {parts[-1]}")
    return errs


def check_inputs(status_dir, rtl_dir, targets):
    """Results made from a checker or an RTL file that has since changed."""
    errs, sums = [], {}

    def design(t):
        # Mill's own folder has one level more
        inner = os.path.join(rtl_dir, t, 'rtl.dest')
        return inner if os.path.isdir(inner) else os.path.join(rtl_dir, t)

    def current(t, name):
        base = (VERIF if name.startswith('formal/')
                else design(t))
        path = os.path.realpath(os.path.join(base, name))
        if path not in sums:
            try:
                data = open(path, 'rb').read()
            except OSError:
                data = None
            if data is not None and not name.startswith('formal/'):
                data = re.sub(rb'//.*', b'', data)
            sums[path] = data and hashlib.md5(data).hexdigest()
        return sums[path]

    for t in targets:
        d = os.path.join(status_dir, t, 'proofs')
        if not os.path.exists(os.path.join(d, 'status.txt')):
            continue
        f = os.path.join(d, 'inputs.txt')
        if not os.path.exists(f):
            errs.append(f"{t} has no inputs.txt, so nothing shows what it ran on")
            continue
        read = dict(reversed(line.split(None, 1))
                    for line in open(f).read().splitlines())
        old = [n for n, md5 in read.items() if current(t, n) != md5]
        now = glob.glob(os.path.join(design(t), 'rtl', '*.*v'))
        old += [n for n in (f'rtl/{os.path.basename(p)}' for p in now)
                if n not in read]
        # File added to the target's folder or the flow since then
        root = os.path.join(VERIF, 'formal')
        here = glob.glob(os.path.join(root, '**', t, 'sva.f'), recursive=True)
        for g in [os.path.dirname(h) for h in here] + [os.path.join(root, 'flow')]:
            old += [n for n in (f"formal/{os.path.relpath(p, root)}"
                                for p in glob.glob(os.path.join(g, '*'))
                                if os.path.isfile(p)) if n not in read]
        if old:
            errs.append(f"{t} ran before a change to {', '.join(sorted(old)[:4])}"
                        + (f" and {len(old) - 4} more" if len(old) > 4 else ''))
    return errs


def sv_assumes(targets):
    """Assume name -> targets whose sva.f loads a file declaring it, or whose
    X check adds it."""
    decl = re.compile(r'\b(assume_[A-Za-z0-9_]+)\s*:\s*assume\b')
    xprop_decl = re.compile(r'\bassume -name (assume_[A-Za-z0-9_]+)')
    found = defaultdict(set)
    # Targets sit in layer folders, and sva.f entries are relative to formal
    formal = os.path.join(VERIF, 'formal')
    lists = {}
    for f in glob.glob(os.path.join(formal, '**', 'sva.f'), recursive=True):
        lists.setdefault(os.path.basename(os.path.dirname(f)), []).append(f)
    for t in targets:
        # Target can be built before its checker is written
        if t not in lists:
            print(f'{t} has no checker yet')
            continue
        if len(lists[t]) != 1:
            sys.exit(f'{t} has {len(lists[t])} sva.f under formal')
        for sv in open(lists[t][0]).read().split():
            if sv.startswith('//') or sv.startswith('#'):
                continue
            path = os.path.join(formal, sv)
            if not os.path.exists(path):
                sys.exit(f'{t} lists {sv}, which is missing')
            for name in decl.findall(open(path).read()):
                found[name].add(t)
        xprop = os.path.join(os.path.dirname(lists[t][0]), 'xprop.tcl')
        if os.path.exists(xprop):
            for name in xprop_decl.findall(open(xprop).read()):
                found[name].add(t)
    return found


def made_elsewhere(name):
    """True if the shared synchronizer model or a step in prove.tcl makes this
    assume, which no sva.f shows. A step names it after itself."""
    formal = os.path.join(VERIF, 'formal')
    for f in glob.glob(os.path.join(formal, 'flow', '*.sv')):
        if re.search(rf'\b{name}\s*:\s*assume\b', open(f).read()):
            return True
    for f in glob.glob(os.path.join(formal, '**', 'prove.tcl'),
                       recursive=True):
        text = open(f).read()
        for start, end in re.findall(
                r'assume -name \S*::(assume_)\$\{\w+\}(\w*)', text):
            step = re.fullmatch(f'{start}(\\w+){end}', name)
            if step and re.search(rf'(?<![\w$]){step[1]}(?!\w)', text):
                return True
    return False


def two_sided(targets):
    """Assume name -> targets that bind its module once for each side of a bus.
    Such a block proves the rule of what it sends and assumes the same rule of
    what it gets, so its own proof says nothing about the assumption."""
    formal = os.path.join(VERIF, 'formal')
    lists = {os.path.basename(os.path.dirname(f)): f for f in glob.glob(
        os.path.join(formal, '**', 'sva.f'), recursive=True)}
    # Parameters nest one level of brackets at most
    bind = re.compile(r'\b(\w+_props)\s*(?:#\s*\(((?:[^()]|\([^()]*\))*)\))?'
                      r'\s*u_\w+\s*\(')
    side_of = re.compile(r"_IS_DUT\((?:1'b)?([01])\)")
    default = re.compile(r"parameter\s+bit\s+\w+_IS_DUT\s*=\s*1'b([01])")
    decl = re.compile(r'\b(assume_[A-Za-z0-9_]+)\s*:\s*assume\b')
    out = defaultdict(set)
    for t in targets:
        if t not in lists:
            continue
        texts = {}
        for sv in open(lists[t]).read().split():
            path = os.path.join(formal, sv)
            if os.path.isfile(path):
                # File may hold several modules
                for body in re.findall(r'^module\b.*?^endmodule',
                                       open(path).read(), re.M | re.S):
                    texts[re.match(r'module\s+(\w+)', body)[1]] = body
        sides = defaultdict(set)
        for text in texts.values():
            for module, params in bind.findall(text):
                side = (side_of.search(params) or
                        default.search(texts.get(module, '')))
                # Parts of an interface have rules of their own
                part = re.search(r'\.PART\((\d+)\)', params)
                if side and '_IS_DUT(' in params.replace(side[0], ''):
                    continue
                if side:
                    sides[module, part and part[1]].add(side[1])
        for (module, _), seen in sides.items():
            if len(seen) == 2:
                for name in decl.findall(texts.get(module, '')):
                    out[name].add(t)
    return out


def check_left(status_dir, targets):
    """Checks a target leaves to another one, which has to have the same check
    with a good result of its own."""
    lines = {}
    for t in targets:
        f = os.path.join(status_dir, t, 'proofs', 'status.txt')
        if os.path.exists(f):
            split = (line.split() for line in open(f))
            lines[t] = {q[0]: q[2:] for q in split if len(q) > 2}
    errs = []
    for t, checks in lines.items():
        for name, result in checks.items():
            if result[0] != 'elsewhere':
                continue
            # Other target may have the checker one level deeper in the block
            block, _, rest = name.partition('.')
            there = [r[0] for n, r in lines.get(result[1], {}).items()
                     if n == name
                     or n.startswith(block + '.') and n.endswith('.' + rest)]
            bad = [r for r in there or ['no such check']
                   if r not in ('proven', 'covered')]
            if bad:
                errs.append(f"{t}: {name} left to {result[1]}, {bad[0]} there")
    return errs


def where(status, name, good):
    """Targets where every instance of name has a good status, and targets
    where some instance does not."""
    ok, bad = [], []
    for t, props in status.items():
        if name in props:
            if all(s in good for s in props[name]):
                ok.append(t)
            else:
                bad.append(f"{t}:{','.join(sorted(set(props[name])))}")
    return ok, bad


def check_failures(status):
    errs = []
    for t, props in status.items():
        for name, ss in props.items():
            for s in ss:
                if s not in ('proven', 'covered'):
                    errs.append(f"{t}: {name} {s}")
    return errs


def check_reqs(status, targets):
    errs, pending, later, shown, n = [], [], [], [], 0
    for f in sorted(glob.glob(os.path.join(HERE, '*.yaml'))):
        if os.path.basename(f) == 'assumes.yaml':
            continue
        data = yaml.safe_load(open(f))
        if not isinstance(data, list):
            continue
        for r in data:
            if r.get('scope') != 'in':
                continue
            n += 1
            props = r.get('props') or []
            owners = r.get('owner') or []
            for o in owners:
                if o not in targets and o not in LATER:
                    errs.append(f"{r['id']}: owner {o} is no target")
            if not props and owners and all(o in LATER for o in owners):
                later.append(f"{r['id']} ({owners[0]})")
            elif not props:
                pending.append(f"{r['id']} lists no property"
                               + ('' if r.get('note') else ' and no note'))
            elif all(p.startswith('assume_') for p in props):
                errs.append(f"{r['id']}: only assumed, which proves nothing")
            elif not any(p.startswith('assert_') for p in props):
                shown.append(f"{r['id']}")
            elif not any(p in status.get(o, {}) for o in owners
                         for p in props if p.startswith('assert_')):
                # Another target may have a rule of the same name on its own
                # pins, which says nothing about the owner
                errs.append(f"{r['id']}: no assert of it in {owners}")
                continue
            for p in props:
                if p.startswith('assume_'):
                    continue  # checked with the other assumes
                good = ('covered',) if p.startswith('cover_') else ('proven',)
                ok, bad = where(status, p, good)
                if bad:
                    errs.append(f"{r['id']}: {p} not {good[0]} in {bad}")
                elif not ok:
                    errs.append(f"{r['id']}: {p} is in no target")
    return n, errs, pending, later, shown


def check_docs():
    """Rules a document names that no checker or script has."""
    have, errs = set(), []
    pat = r'\b(?:assert|assume|cover)_[a-z0-9_]+'
    for d, _, files in os.walk(os.path.join(VERIF, 'formal')):
        for f in files:
            if f.endswith(('.sv', '.tcl')):
                have |= set(re.findall(pat, open(os.path.join(d, f)).read()))
    for f in sorted(glob.glob(os.path.join(DOCS, '*.md'))):
        for n, line in enumerate(open(f), 1):
            for p in re.findall(f'`({pat})`', line):
                if p not in have:
                    errs.append(f"{os.path.basename(f)}:{n} {p}")
    return errs


def check_assumes(status, found, both, left_out):
    reg = yaml.safe_load(open(os.path.join(HERE, 'assumes.yaml'))) or []
    errs, kinds = [], defaultdict(int)
    owner = {}
    for e in reg:
        names = e['assume'] if isinstance(e['assume'], list) else [e['assume']]
        e['names'], a = names, names[0]
        for name in names:
            if set(name) & set('*?['):
                errs.append(f"assumes.yaml {name}: a pattern would take in "
                            "assumes nobody has looked at, so name each")
            if name in owner:
                errs.append(f"assumes.yaml {name} is listed twice")
            owner[name] = e
            if (name not in found and name not in left_out
                    and not made_elsewhere(name)):
                errs.append(f"assumes.yaml {name} matches no assume")
        # Entry of a target that isn't in this build
        if all(name in left_out for name in names):
            continue
        for p in e.get('by') or []:
            ok, bad = where(status, p, ('proven',))
            if bad or not ok:
                errs.append(f"assumes.yaml {a}: {p} not proven"
                            + (f" {bad}" if bad else ''))
        if 'owed' in e and e['owed'] not in LATER:
            errs.append(f"assumes.yaml {a}: owed {e['owed']} is no target")
        envs = e.get('env') or []
        if isinstance(envs, str):
            envs = [envs]
        if set(envs) - set(ENV):
            errs.append(f"assumes.yaml {a}: env {e['env']} is not one of "
                        + '/'.join(sorted(ENV)))
        if 'open' in e:
            errs.append(f"{a} open: {' '.join(e['open'].split())}")
        if not any(k in e for k in ('by', 'owed', 'env', 'open')):
            errs.append(f"assumes.yaml {a}: needs by, owed, env or open")
    for a, ts in sorted(found.items()):
        twin = 'assert_' + a[len('assume_'):]
        ok, _ = where(status, twin, ('proven',))
        e = owner.get(a)
        if ok and not e and set(ok) <= both.get(a, set()):
            errs.append(f"{a}: {twin} is proven only by {', '.join(ok)}, "
                        "for what it sends itself, not for what it assumes")
            continue
        if ok and not e:
            kinds['paired'] += 1
            continue
        if not e:
            errs.append(f"{a} ({', '.join(sorted(ts))}) has no proven "
                        f"{twin} and no assumes.yaml entry")
            continue
        kinds['open' if 'open' in e else 'owed' if 'owed' in e else
              'env' if 'env' in e else 'by'] += 1
    return errs, kinds


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('--status', default=DEFAULT_STATUS)
    ap.add_argument('--rtl', default=DEFAULT_RTL,
                    help='the Verilog to compare with, DIR/<target>')
    ap.add_argument('--quiet', action='store_true')
    args = ap.parse_args()

    every = open(os.path.join(VERIF, 'targets.txt')).read().split()
    targets = [t for t in every if in_build(args.rtl, t)]
    status, missing = read_status(args.status, targets)
    found = sv_assumes(targets)
    left_out = set(sv_assumes(every)) - set(found)

    fails = check_failures(status)
    vacuous = check_vacuous(args.status, targets)
    left = check_left(args.status, targets)
    old = check_inputs(args.status, args.rtl, targets)
    n, req_errs, pending, later, shown = check_reqs(status, set(every))
    asm_errs, kinds = check_assumes(status, found, two_sided(targets),
                                    left_out)
    names = check_docs()

    def show(title, items):
        print(f"{title}: {len(items)}")
        if not args.quiet:
            for i in items:
                print('  ' + i)

    print(f"targets {len(status)} of {len(targets)}, "
          f"requirements in scope {n}, assumes {len(found)} "
          f"({', '.join(f'{k} {v}' for k, v in sorted(kinds.items()))})")
    show('targets not run', missing)
    show('results out of date', old)
    show('properties failing', fails)
    show('rules never exercised', vacuous)
    show('checks left to a target without them', left)
    show('requirements not proven', req_errs)
    show('requirements pending', pending)
    show('requirements whose target is to come', later)
    show('requirements shown by a cover alone', shown)
    show('assumes untraced', asm_errs)
    show('names in the documents that no checker has', names)
    bad = (missing or old or fails or vacuous or left or req_errs or pending or asm_errs
           or names)
    sys.exit(1 if bad else 0)


if __name__ == '__main__':
    main()
