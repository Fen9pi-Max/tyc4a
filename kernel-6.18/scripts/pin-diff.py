#!/usr/bin/env python3
"""Compare what two Rockchip device trees do to the pins of the SoC.

For every pin: the mux function, pull, drive strength and output level
that result from the pinctrl groups the enabled devices ask for, plus
the GPIO hogs. Group names differ between the BSP and mainline trees,
so pins are compared, not names.

    pin-diff.py <old.dtb> <new.dtb> [--all]

Without --all only pins that differ are listed.
"""
import re
import subprocess
import sys


def parse(dtb):
    """{path: {property: text}} from dtc output, keyed by indentation."""
    text = subprocess.run(['dtc', '-q', '-I', 'dtb', '-O', 'dts', dtb],
                          capture_output=True, text=True).stdout
    nodes, stack, prop = {}, [], None
    for line in text.splitlines():
        m = re.match(r'^\t*$', line)
        if m:
            continue
        tabs = len(line) - len(line.lstrip('\t'))
        body = line[tabs:]
        if body.startswith('};'):
            stack = stack[:tabs]
            prop = None
            continue
        m = re.match(r'^(?:[a-zA-Z0-9_]+:\s*)?([a-zA-Z0-9_@.,+-]+)\s*\{$', body)
        if body == '/ {':
            stack, prop = [''], None
            nodes.setdefault('/', {})
            continue
        if m and tabs == len(stack) and stack:
            stack.append(m.group(1))
            nodes.setdefault('/' + '/'.join(stack[1:]), {})
            prop = None
            continue
        m = re.match(r'^([a-zA-Z0-9_,#+-]+)\s*(?:=\s*(.*))?;$', body)
        if m and tabs == len(stack) and stack and stack != ['']:
            value = m.group(2).strip() if m.group(2) is not None else True
            # strings keep their quotes otherwise ("disabled" != disabled)
            nodes['/' + '/'.join(stack[1:])][m.group(1)] = value.strip('"') if isinstance(value, str) else True
            prop = m.group(1)
            continue
        # continuation of a value wrapped onto the next line
        if prop and stack and tabs > len(stack):
            nodes['/' + '/'.join(stack[1:])][prop] += ' ' + body.rstrip(';').strip()
    phandles = {}
    for path, props in nodes.items():
        if isinstance(props.get('phandle'), str):
            phandles[int(re.search(r'0x[0-9a-fA-F]+|\d+', props['phandle']).group(0), 0)] = path
    return nodes, phandles


def cells(text):
    return [int(x, 0) for x in re.findall(r'0x[0-9a-fA-F]+|\d+',
                                          ' '.join(re.findall(r'<([^>]*)>', str(text))))]


def enabled(nodes, path):
    while path:
        if nodes.get(path, {}).get('status') == 'disabled':
            return False
        path = path.rsplit('/', 1)[0] if '/' in path[1:] else ''
    return True


BANK = 'ABCDEFGHIJKLMNOP'


def pin_name(bank, pin):
    return f'GPIO{bank}_{BANK[pin // 8]}{pin % 8}'


def config_of(nodes, phandles, value):
    """(pull, drive, level) from the cells after <bank pin func>."""
    c = cells(value)
    pull = drive = level = ''
    for x in c[3:] if len(c) > 3 else []:
        cfg = nodes.get(phandles.get(x, ''), {})
        pull = ('up' if 'bias-pull-up' in cfg else 'down' if 'bias-pull-down' in cfg
                else 'none' if 'bias-disable' in cfg else '')
        drive = str(cfg['drive-strength']).strip('<>').replace('0x', '') if 'drive-strength' in cfg else ''
        level = 'high' if 'output-high' in cfg else 'low' if 'output-low' in cfg else ''
    return pull, drive, level


def pins_of(dtb):
    nodes, phandles = parse(dtb)
    groups = {}
    for path, props in nodes.items():
        if 'rockchip,pins' in props:
            groups[path] = props['rockchip,pins']
    used = {}

    def apply(refs, owner):
        for ref in refs or []:
            target = phandles.get(ref)
            if target in groups:
                entries = [(target, groups[target])]
            else:
                entries = [(p, groups[p]) for p in groups if p.startswith(target + '/')]
            for path, value in entries:
                for piece in re.split(r'>\s*,\s*<', value.strip('<>')):
                    piece = piece if piece.startswith('<') else '<' + piece
                    piece = piece if piece.endswith('>') else piece + '>'
                    c = cells(piece)
                    if len(c) < 3:
                        continue
                    pull, drive, level = config_of(nodes, phandles, piece)
                    key = pin_name(c[0], c[1])
                    used.setdefault(key, set()).add((str(c[2]), pull, drive, level))
                    owners.setdefault(key, set()).add(owner)

    owners = {}
    for path, props in nodes.items():
        if not enabled(nodes, path):
            continue
        if 'pinctrl-0' in props and not path.startswith('/pinctrl'):
            apply(cells(props['pinctrl-0']), path.rsplit('/', 1)[-1])
        if 'gpio-hog' in props or 'direction' in props:
            bank = {'gpio@fdd60000': 0, 'gpio@fe740000': 1, 'gpio@fe750000': 2,
                    'gpio@fe760000': 3, 'gpio@fe770000': 4}[path.rsplit('/', 1)[0].rsplit('/', 1)[-1]]
            key = pin_name(bank, cells(props.get('gpios', ''))[0])
            level = ('low' if props.get('output-low') is True else
                     'high' if props.get('output-high') is True else '')
            used.setdefault(key, set()).add(('gpio', '', '', level))
            owners.setdefault(key, set()).add('hog:' + path.rsplit('/', 1)[-1])
    return used, owners


def fmt(entry):
    func, pull, drive, level = entry
    return f'func {func}' + (f' pull-{pull}' if pull else '') + (f' {drive}mA' if drive else '') + \
        (f' out-{level}' if level else '')


def main():
    args = [a for a in sys.argv[1:] if not a.startswith('--')]
    show_all = '--all' in sys.argv
    if len(args) != 2:
        raise SystemExit(__doc__)
    old, old_owners = pins_of(args[0])
    new, new_owners = pins_of(args[1])
    def order(k):
        m = re.match(r'GPIO(\d+)_([A-P])(\d)$', k)
        return (int(m.group(1)), BANK.index(m.group(2)), int(m.group(3))) if m else (9, 0, 0)

    for key in sorted(set(old) | set(new), key=order):
        a, b = sorted(old.get(key, [])), sorted(new.get(key, []))
        if a == b and not show_all:
            continue
        mark = '    ' if a == b else 'DIFF' if a and b else 'OLD ' if a else 'NEW '
        print(f'{mark} {key}')
        if a and (a != b or show_all):
            print(f'       old: ' + ' | '.join(fmt(e) for e in a) + f'   <- {sorted(old_owners.get(key, []))}')
        if b and (a != b or show_all):
            print(f'       new: ' + ' | '.join(fmt(e) for e in b) + f'   <- {sorted(new_owners.get(key, []))}')
    print(f'\npins configured: old {len(old)}, new {len(new)}')


if __name__ == '__main__':
    main()
