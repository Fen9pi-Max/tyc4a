#!/usr/bin/env python3
"""Print the structure of FIT images: the images with their load
addresses and payload positions, and the configurations.

  fit-info.py <file.fit> [more fits]

Read only. Written because the dumpimage of some hosts refuses FIT files.
"""
import hashlib
import os
import struct
import sys

FDT_BEGIN_NODE, FDT_END_NODE, FDT_PROP, FDT_NOP, FDT_END = 1, 2, 3, 4, 9
TEXT = ('description', 'compatible', 'firmware', 'loadables', 'fdt', 'default')
SHOW = ('data-offset', 'data-size', 'load', 'entry', 'description', 'compatible',
        'timestamp', 'firmware', 'loadables', 'fdt', 'default')


def walk(fdt):
    """Yield (path, {property: raw bytes}) for every node of a flat tree."""
    magic, total, off_struct, off_strings = struct.unpack('>4I', fdt[:16])
    if magic != 0xD00DFEED:
        raise SystemExit('not a flat device tree (magic %#x)' % magic)
    pos, stack = off_struct, []

    def string(idx):
        end = fdt.index(b'\0', off_strings + idx)
        return fdt[off_strings + idx:end].decode()

    while True:
        token, = struct.unpack('>I', fdt[pos:pos + 4])
        pos += 4
        if token == FDT_BEGIN_NODE:
            end = fdt.index(b'\0', pos)
            name = fdt[pos:end].decode()
            pos = (end + 4) & ~3
            stack.append((name, {}))
        elif token == FDT_END_NODE:
            name, props = stack.pop()
            yield '/' + '/'.join(n for n, _ in stack + [(name, None)] if n), props
        elif token == FDT_PROP:
            length, nameoff = struct.unpack('>II', fdt[pos:pos + 8])
            pos += 8
            stack[-1][1][string(nameoff)] = fdt[pos:pos + length]
            pos = (pos + length + 3) & ~3
        elif token == FDT_NOP:
            continue
        elif token == FDT_END:
            return


def show(name, val):
    if not val:
        return '(empty)'
    if name == 'timestamp':
        return str(struct.unpack('>I', val)[0])
    if name in TEXT:
        return val.rstrip(b'\0').decode(errors='replace').replace('\0', ' + ')
    fmt = '>Q' if len(val) % 8 == 0 else '>I'
    return ' '.join('%#x' % x for x in struct.unpack(fmt * (len(val) // struct.calcsize(fmt)), val))


def main():
    for src in sys.argv[1:]:
        with open(src, 'rb') as f:
            d = f.read()
        magic, = struct.unpack('>I', d[:4])
        print('%s: %d bytes, sha256 %s' % (os.path.basename(src), len(d), hashlib.sha256(d).hexdigest()[:16]))
        if magic != 0xD00DFEED:
            print('   not a FIT at offset 0')
            continue
        total, = struct.unpack('>I', d[4:8])
        end = total
        for path, props in walk(d[:total]):
            if path.count('/') > 2:
                continue
            for name in SHOW:
                if name not in props:
                    continue
                print('   %-28s %-11s %s' % (path, name, show(name, props[name])))
                if name == 'data-offset':
                    offset, size = struct.unpack('>2I', props['data-offset'] + props['data-size'])
                    end = max(end, total + offset + size)
        print('   header %#x, payloads end at %#x' % (total, end))


if __name__ == '__main__':
    main()
