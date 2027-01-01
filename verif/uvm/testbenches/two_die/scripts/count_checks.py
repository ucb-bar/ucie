"""Lets every check in a copy of the testbench count how often it judged.

A check that never judges anything in a clean run proves nothing, and its error
count of 0 looks the same as one that did. The copy wraps the condition in front
of each `uvm_error, and the test reports the sums for each rule at its end.

Where the condition is a chain of &&, only its last part counts, since the ones
before it say whether the rule applies. A place whose last part isn't the rule
is counted too low by that, never too high. An assertion counts when the
left side of its implication holds. What stands behind an early return counts
with the condition of that return.
"""
import os
import re
import shutil

# Faults contain no checks
LEFT_OUT = ('faults',)

# Base class has checks that any test can call. They don't count as the
# purpose of a single test
SHARED = ('down_states', 'rdi_state_expected', 'retrain_code')
SITE = re.compile(r'(?:`uvm_error|\bfail)\s*\(\s*"(\w+)"')


def blank(text):
    """Text with comments and strings as spaces, at the same offsets."""
    return re.sub(r'//[^\n]*|/\*.*?\*/|"(?:[^"\\]|\\.)*"',
                  lambda m: re.sub(r'[^\n]', ' ', m[0]), text, flags=re.S)


def skip_space(code, at):
    while at > 0 and code[at - 1].isspace():
        at -= 1
    return at


def back_over(code, at, opening, closing):
    """Start of the bracket that closes just before this place."""
    depth = 0
    while at > 0:
        at -= 1
        depth += (code[at] == closing) - (code[at] == opening)
        if depth == 0:
            return at
    raise ValueError('open bracket')


def word_before(code, at):
    at = skip_space(code, at)
    start = at
    while start > 0 and (code[start - 1].isalnum() or code[start - 1] in '_`$'):
        start -= 1
    return code[start:at], start


BLOCK = re.compile(r'\b(begin|end|case|endcase|fork|join|join_any|join_none)\b')


def enclosing_begin(code, at):
    """Begin of the block that this place is in."""
    depth = 0
    for m in reversed(list(BLOCK.finditer(code, 0, at))):
        if m[1] in ('end', 'endcase', 'join', 'join_any', 'join_none'):
            depth += 1
        elif depth == 0:
            return m.start(), m[1]
        else:
            depth -= 1
    raise ValueError('not in a block')


def back_over_statement(code, at):
    """Start of the statement that ends just before an else."""
    at = skip_space(code, at)
    if re.search(r'\bend$', code[:at]):
        start, _ = enclosing_begin(code, at - 3)
    else:
        # Back to the end of the previous statement or to the bracket of an if
        assert code[at - 1] in ';)', code[at - 40:at]
        start, depth = at - 1, 0
        while start > 0:
            c = code[start - 1]
            if c in ')]}':
                depth += 1
            elif c in '([{':
                depth -= 1
            elif depth == 0 and (c == ';' or re.search(
                    r'\b(begin|else|end)$', code[max(0, start - 6):start])):
                break
            start -= 1
        # Statement that starts with an if is conditional itself
        head = code[start:at]
        m = re.match(r'\s*if\b', head)
        if m:
            return start + m.end() - 2, True
        return start, False
    return start, False


def governing_if(code, at):
    """Brackets of the if that decides whether this place is reached."""
    while True:
        at = skip_space(code, at)
        word, start = word_before(code, at)
        if word == 'else':
            before, is_if = back_over_statement(code, start)
            if is_if:
                opening = code.index('(', before)
                return opening, matching(code, opening)
            at = before
            word, start = word_before(code, at)
            if code[skip_space(code, at) - 1] != ')':
                raise ValueError('else without an if')
            closing = skip_space(code, at) - 1
            opening = back_over(code, closing + 1, '(', ')')
            assert word_before(code, opening)[0] == 'if', code[opening - 20:at]
            return opening, closing
        if at > 0 and code[at - 1] == ')':
            closing = at - 1
            opening = back_over(code, at, '(', ')')
            word, start = word_before(code, opening)
            if word == 'if':
                return opening, closing
            if word in ('foreach', 'for', 'while', 'repeat'):
                at = start
                continue
        if word == 'begin':
            at = start
            continue
        # Previous statement has ended, so the enclosing block decides
        at, kind = enclosing_begin(code, at)
        if kind != 'begin':
            at = skip_space(code, at)


def early_return(code, at):
    """Brackets of the last if in this function that returns early."""
    start = max(m.end() for m in re.finditer(r'\b(function|task)\b', code[:at])
                if code[max(0, m.start() - 3):m.start()] != 'end')
    for m in reversed(list(re.finditer(r'\bif\s*\(', code[start:at]))):
        opening = start + m.end() - 1
        closing = matching(code, opening)
        if re.match(r'\s*return\b', code[closing + 1:]):
            return opening, closing
    raise ValueError('has no condition, count it by hand')


def matching(code, opening):
    depth = 0
    for i in range(opening, len(code)):
        depth += (code[i] == '(') - (code[i] == ')')
        if depth == 0:
            return i
    raise ValueError('open bracket')


def last_part(code, opening, closing):
    """Where the last part of a chain of && starts."""
    depth, at = 0, opening + 1
    for i in range(opening + 1, closing):
        depth += (code[i] in '([{') - (code[i] in ')]}')
        if depth == 0 and code[i:i + 2] == '||':
            return opening + 1
        if depth == 0 and code[i:i + 2] == '&&':
            at = i + 2
    return at


def antecedent(code, at):
    """When the property of the assertion in front of this else applies."""
    head = re.search(r'assert\s+property\s*\(\s*(\w+)\s*\)\s*else\s*$',
                     code[:at])
    if not head:
        return None
    body = re.search(r'property\s+' + head[1] + r'\s*;(.*?)endproperty', code,
                     re.S)[1]
    m = re.match(r'\s*(@\([^)]*\))\s*disable\s+iff\s*\((.*?)\)\n(.*?);\s*$',
                 body, re.S)
    rule = re.split(r'\|->|\|=>', m[3])
    return m[1], m[2], rule[0].strip() if len(rule) > 1 else "1'b1", head.start()


def instrument(testbench, copy, design_id):
    """Writes the copy and returns its places and those it can't count."""
    places, lost = [], []
    shutil.copytree(testbench, copy)
    for path, folders, files in os.walk(copy):
        folders[:] = sorted(name for name in folders if name not in LEFT_OUT)
        for name in sorted(files):
            if name.endswith(('.sv', '.svh')):
                count_file(os.path.join(path, name), name, places, lost)
    with open(os.path.join(copy, 'check_counts.sv'), 'w') as f:
        f.write(package(places, own_places(copy, places), design_id))
    return places, lost


def count_file(full, name, places, lost):
    with open(full) as f:
        text = f.read()
    code, insert = blank(text), []
    for site in SITE.finditer(text):
        line = text.count('\n', 0, site.start()) + 1
        call = f'check_counts::judged({len(places)})'
        rule = antecedent(code, site.start())
        try:
            if rule:
                when, off, holds, at = rule
                insert.append((at, f'always {when} if (!({off}) && '
                               f'({holds})) void\'({call}); '))
            else:
                try:
                    a, b = governing_if(code, site.start())
                    a = last_part(code, a, b)
                except ValueError:
                    a, b = early_return(code, site.start())
                    a += 1
                insert.append((a, f' {call} && ('))
                insert.append((b, ')'))
        except (ValueError, AssertionError) as error:
            lost.append(f'{name}:{line} {site[1]} {error}')
            continue
        places.append((site[1], f'{name}:{line}'))
    # Inserts from the end of the file. At the same position an opening text is
    # inserted before a closing one
    for at, new in sorted(insert, key=lambda one: one[0], reverse=True):
        text = text[:at] + new + text[at:]
    with open(full, 'w') as f:
        f.write(text)


def own_places(testbench, places):
    """Places in the sequences that each test starts."""
    own = {}
    folder = os.path.join(testbench, 'tests')
    for name in sorted(os.listdir(folder)):
        with open(os.path.join(folder, name)) as f:
            files = {f'{one}.svh' for one in
                     re.findall(r'\b(ucie_\w+_v?seq)::get_type', f.read())}
        found = [i for i, (rule, where) in enumerate(places)
                 if where.split(':')[0] in files and rule not in SHARED
                 and not rule.endswith('_case')]
        if found:
            own[os.path.splitext(name)[0]] = found
    return own


def package(places, own, design_id):
    """Generated code, which nobody has to read."""
    shared = [i for i, (rule, _) in enumerate(places) if rule in SHARED]
    lines = ['package check_counts;',
             f'  localparam string DESIGN_ID = "{design_id}";',
             '  typedef longint unsigned times_t[string];',
             f'  longint unsigned times [{len(places)}];',
             '  function automatic bit judged(int place);',
             '    times[place]++;', '    return 1;', '  endfunction',
             '  function automatic times_t by_rule();',
             '    times_t sums;']
    lines += [f'    sums["{rule}"] += times[{i}];'
              for i, (rule, _) in enumerate(places)]
    lines += ['    return sums;', '  endfunction',
              '  function automatic bit judged_nothing(string test);',
              '    longint unsigned sum = 0;', '    case (test)']
    for test, found in own.items():
        lines.append(f'      "{test}": begin')
        lines += [f'        sum += times[{i}];' for i in found]
        lines.append('      end')
    lines += ['      default: return 0;', '    endcase']
    lines += [f'    sum += times[{i}];' for i in shared]
    lines += ['    return sum == 0;', '  endfunction',
              '  function automatic void print_places();']
    lines += [f'    $display("[JUDGED] {rule} {where} %0d", times[{i}]);'
              for i, (rule, where) in enumerate(places)]
    return '\n'.join(lines + ['  endfunction', 'endpackage', ''])
