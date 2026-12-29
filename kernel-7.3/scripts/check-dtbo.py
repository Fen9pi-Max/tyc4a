#!/usr/bin/env python3
"""Check a device tree overlay before it goes to the board. Applied to the
tree the board runs with, it has to add exactly its nodes and change
nothing else, and its nodes have to be those of the device tree the kernel
build makes.

    check-dtbo.py <board.dtb> <merged.dtb> <built.dtb> <node> [<node> ...] [--dtc <dtc>]

<merged.dtb> is <board.dtb> with the overlay applied (fdtoverlay, the
libfdt the kernel has too). <built.dtb> is a device tree blob of the kernel
build that has the nodes, for their content; the nodes are top-level ones
and are named by their last arguments. Phandles are compared by the node
they point to, not by number: the overlay gives numbers of its own, and
libfdt puts a node's properties in another order than dtc does. Every
property that names a phandle is read by what it means (clocks, resets,
power-domains, iommus, sram), so that a clock id is not taken for one."""
import os
import re
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from dtlib import LIST_PROPERTIES, decompile, parse

args, dtc = [], "/root/tyc4a/tyc4a-opensource/kernel-7.3/build/scripts/dtc/dtc"
argv = sys.argv[1:]
for i, a in enumerate(argv):
    if a == "--dtc":
        dtc = argv[i + 1]
    else:
        args.append(a)
if len(args) < 4:
    sys.exit(__doc__)
board, merged, built, nodes = args[0], args[1], args[2], args[3:]

tmp = tempfile.mkdtemp(prefix="check-dtbo-")
b_blocks, b_ph, b_cells = parse(decompile(dtc, tmp, board, "board.dts"))
m_blocks, m_ph, m_cells = parse(decompile(dtc, tmp, merged, "merged.dts"))
u_blocks, u_ph, u_cells = parse(decompile(dtc, tmp, built, "built.dts"))

bad = []
if set(m_blocks) != set(b_blocks) | set(nodes):
    bad.append("the top-level nodes of the merged tree are not those of the board plus %s" % ", ".join(nodes))
for name, block in b_blocks.items():
    if name != "__symbols__" and m_blocks.get(name) != block:
        bad.append("a node of the board's tree changed: " + name)


def symbols(blocks):
    return set(blocks["__symbols__"][1].split("\n")) if "__symbols__" in blocks else set()


b_sym, m_sym = symbols(b_blocks), symbols(m_blocks)
if not b_sym <= m_sym:
    bad.append("symbols of the board's tree are missing in the merged tree")
for line in m_sym - b_sym:
    m = re.match(r'^\t\t(\w+) = "(/[^"]*)";$', line)
    if not m or not any(m.group(2) == "/" + n or m.group(2).startswith("/" + n + "/") for n in nodes):
        bad.append("an unexpected symbol in the merged tree: " + line.strip())


NODE_HEADER = re.compile(r"^\t+(?:(\w+): )?(\S+) \{$")


def indent(line):
    return len(line) - len(line.lstrip("\t"))


def property(line, ph, cells, where):
    """A property line with every phandle replaced by the path of the node
    it points to."""
    m = re.match(r"^(\s*)([a-z#-]+) = <(0x[0-9a-fx ]+)>;$", line)
    if not m:
        return line
    values = [int(x, 16) for x in re.findall(r"0x([0-9a-f]+)", m.group(3))]
    prop = m.group(2)
    try:
        if prop == "phandle":
            values = [ph[values[0]]]
        elif prop in LIST_PROPERTIES:
            refs, pos = [], 0
            while pos < len(values):
                n = cells.get(ph[values[pos]], {}).get("#" + LIST_PROPERTIES[prop], 0)
                refs += [ph[values[pos]]] + values[pos + 1:pos + 1 + n]
                pos += 1 + n
            values = refs
        else:
            return line
    except KeyError as e:
        bad.append("%s: %s names a phandle that is no node: %s" % (where, prop, e))
        return line
    return "%s%s = <%s>;" % (m.group(1), prop, " ".join(v if isinstance(v, str) else "0x%x" % v for v in values))


def canonical(body, ph, cells, where):
    """The text of a node body as dtc prints it, without what is not
    content: the order of the properties and of the subnodes (libfdt adds
    a node's properties in another order than dtc), and the numbers of the
    phandles."""
    lines = body.split("\n")
    depth = min(indent(l) for l in lines if l.strip())
    props, children, i = [], [], 0
    while i < len(lines):
        line = lines[i]
        if NODE_HEADER.match(line) and indent(line) == depth:
            j = i + 1
            while not (lines[j].strip() == "};" and indent(lines[j]) == depth):
                j += 1
            children.append(line + "\n" + canonical("\n".join(lines[i + 1:j]), ph, cells, where) + "\n" + lines[j])
            i = j + 1
        else:
            props.append(property(line, ph, cells, where))
            i += 1
    return "\n".join(sorted(props) + sorted(children))


for name in nodes:
    if name not in m_blocks:
        bad.append("the merged tree has no " + name)
    elif name not in u_blocks:
        bad.append("the tree of the kernel build has no " + name)
    else:
        label, body = m_blocks[name]
        want_label, want_body = u_blocks[name]
        if label != want_label or canonical(body, m_ph, m_cells, "merged " + name) != canonical(want_body, u_ph, u_cells, "built " + name):
            bad.append("differs from the tree of the kernel build: " + name)

if bad:
    sys.exit("CHECK FAILED:\n  " + "\n  ".join(bad))
print("checked: the board's tree is unchanged but for %s; they are those of the kernel build" % ", ".join(nodes))
print("symbols added: " + ", ".join(sorted(re.match(r"\t\t(\w+)", l).group(1) for l in m_sym - b_sym)) or "none")
