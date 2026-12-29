#!/usr/bin/env python3
"""Graft onto the device tree a kernel is running with what a newly built
one has more: the top-level nodes of the built tree that the running tree
does not have. For a trial by kexec with -c, where the device tree is taken
as it is given: the one from the kernel build lacks what the boot loader
adds at boot (the memory node above all), and a kernel started with it
panics at once (2026-12-29: "Failed to allocate page table page").

    graft-dtb.py <running.dtb> <built.dtb> <out.dtb> [--dtc <dtc>]

Both trees are decompiled with dtc (the one of the kernel build by
default), the blocks are moved as text, and the result is compiled again.

Phandles: the grafted nodes get numbers the running tree does not use.
Every other phandle reference in them (to a clock controller, a power
domain...) has to be the same number in the running tree, pointing to a
node with the same path; otherwise this stops: that would need a real
remapping. Which cells are references is read from what each property
means (clocks, resets, power-domains, iommus, sram): a clock id is a
number too. Labels of the grafted nodes go into __symbols__ as the built
tree has them.

Afterwards this checks its own work: everything but the grafted nodes has
to be as in the running tree, and the grafted nodes, with their new phandle
numbers put back, as in the built tree."""
import os
import re
import subprocess
import sys
import tempfile

args, dtc = [], "/root/tyc4a/tyc4a-opensource/kernel-7.3/build/scripts/dtc/dtc"
argv = sys.argv[1:]
for i, a in enumerate(argv):
    if a == "--dtc":
        dtc = argv[i + 1]
    else:
        args.append(a)
if len(args) != 3:
    sys.exit(__doc__)
running, built, out = args
tmp = tempfile.mkdtemp(prefix="graft-dtb-")

NODE_OPEN = re.compile(r"^\t*(?:(\w+): )?(\S+) \{$")
PROPERTY = re.compile(r"^\t+(\S+) = (.*);$")
# lists where a phandle comes first, then as many cells as the node it
# points to asks for
LIST_PROPERTIES = {"clocks": "clock-cells", "assigned-clocks": "clock-cells", "resets": "reset-cells",
                   "power-domains": "power-domain-cells", "iommus": "iommu-cells", "sram": "sram-cells"}


def run_dtc(fmt_in, fmt_out, src, dst):
    r = subprocess.run([dtc, "-I", fmt_in, "-O", fmt_out, "-o", dst, src], capture_output=True, text=True)
    if r.returncode:
        sys.exit("dtc failed:\n" + r.stderr[-2000:])


def decompile(dtb, name):
    dts = os.path.join(tmp, name)
    run_dtc("dtb", "dts", dtb, dts)
    return open(dts).read()


def parse(dts):
    """Of a decompiled tree: for every top-level node its label and body
    (the lines between its braces) as text; for every node its phandle by
    number and its '#...-cells' properties, by path."""
    phandles, cells_props, current = {}, {}, {}
    stack, names, order = [], {}, []
    top = None                     # the depth of the root node's children
    for line in dts.split("\n"):
        m = NODE_OPEN.match(line)
        if m:
            if not stack:
                top = 2             # the root ("/ {") is depth 1
            if len(stack) == top - 1:
                # a top-level node opens: its body is everything up to its closing brace
                order.append(m.group(2))
                current = {"label": m.group(1), "lines": []}
                names[m.group(2)] = current
                stack.append(m.group(2))
                continue
            stack.append(m.group(2))
        elif re.match(r"^\t*};$", line):
            inner = len(stack) >= top        # the brace of a nested node: part of the body
            stack.pop()
            if not inner:
                continue
        elif not stack:
            continue
        path = "/" + "/".join(stack[1:])
        if len(stack) >= top:
            current["lines"].append(line)
        m = PROPERTY.match(line)
        if not m:
            continue
        if m.group(1) == "phandle":
            phandles[int(m.group(2)[3:-1], 16)] = path
        elif m.group(1).startswith("#") and m.group(1).endswith("-cells"):
            cells_props.setdefault(path, {})[m.group(1)] = int(re.search(r"0x([0-9a-f]+)", m.group(2)).group(1), 16)
    return {n: (names[n]["label"], "\n".join(names[n]["lines"])) for n in order}, phandles, cells_props


run_dts = decompile(running, "running.dts")
built_dts = decompile(built, "built.dts")
run_blocks, run_ph, run_cells = parse(run_dts)
built_blocks, built_ph, built_cells = parse(built_dts)
used = {int(x, 16) for x in re.findall(r"phandle = <0x([0-9a-f]+)>;", run_dts)}

graft = [n for n in built_blocks if n not in run_blocks]
if not graft:
    sys.exit("nothing to graft: the running tree has every top-level node of the built tree")
print("to graft: " + ", ".join(graft))

own = set()
for name in graft:
    own |= {int(x, 16) for x in re.findall(r"phandle = <0x([0-9a-f]+)>;", built_blocks[name][1])}
free = (n for n in range(1, 0xffff) if n not in used)
mapping = {o: next(free) for o in sorted(own)}
problems = []


def fix_list(prop, values):
    """A clocks/resets/... list with its references remapped or checked."""
    out, pos = [], 0
    while pos < len(values):
        ref = values[pos]
        if ref not in built_ph:
            problems.append("%s: 0x%x is not a phandle of the built tree" % (prop, ref))
            return None
        n = built_cells.get(built_ph[ref], {}).get("#" + LIST_PROPERTIES[prop], 0)
        if ref in own:
            ref = mapping[ref]
        elif run_ph.get(ref) != built_ph[ref]:
            problems.append("%s: 0x%x is %s in the built tree and %s in the running tree"
                            % (prop, ref, built_ph[ref], run_ph.get(ref, "no node")))
        out.append(ref)
        out += values[pos + 1:pos + 1 + n]
        pos += 1 + n
    return " ".join("0x%02x" % c for c in out)


grafted_text, symbols = "", ""
for name in graft:
    label, body = built_blocks[name]
    out_lines = []
    for line in body.split("\n"):
        m = re.match(r"^(\t+)([a-z-]+) = <(0x[0-9a-fx ]+)>;$", line)
        if m and m.group(2) in LIST_PROPERTIES:
            values = fix_list(m.group(2), [int(x, 16) for x in re.findall(r"0x([0-9a-f]+)", m.group(3))])
            if values is None:
                break
            line = "%s%s = <%s>;" % (m.group(1), m.group(2), values)
        else:
            line = re.sub(r"phandle = <0x([0-9a-f]+)>;", lambda m: "phandle = <0x%x>;" % mapping[int(m.group(1), 16)], line)
        out_lines.append(line)
    if problems:
        break
    grafted_text += "\n\t%s {\n%s\n\t};\n" % (name, "\n".join(out_lines))
    for m in re.finditer(r"^\t\t(\w+): (\S+) \{$", body, re.M):
        symbols += '\t\t%s = "/%s/%s";\n' % (m.group(1), name, m.group(2))
    if label:
        symbols += '\t\t%s = "/%s";\n' % (label, name)
if problems:
    sys.exit("not grafted:\n  " + "\n  ".join(problems))

if "\n\t__symbols__ {" in run_dts:
    i = run_dts.index("\n\t__symbols__ {")
    out_dts = run_dts[:i] + grafted_text + run_dts[i:]
    if symbols:
        j = out_dts.index("\n", i + len(grafted_text) + 1) + 1
        out_dts = out_dts[:j] + symbols + out_dts[j:]
else:
    out_dts = run_dts.rstrip()
    assert out_dts.endswith("};")
    out_dts = out_dts[:-2] + grafted_text + "};\n"
out_dts_path = os.path.join(tmp, "grafted.dts")
open(out_dts_path, "w").write(out_dts)
run_dtc("dts", "dtb", out_dts_path, out)

# --- check its own work
back_dts = decompile(out, "back.dts")
back_blocks, back_ph, _ = parse(back_dts)
bad = []
for name, block in run_blocks.items():
    if name != "__symbols__" and back_blocks.get(name) != block:
        bad.append("a node of the running tree changed: " + name)
for name in graft:
    label, body = back_blocks[name]
    for old, new in mapping.items():
        body = body.replace("<0x%02x>" % new, "<0x%02x>" % old)
    if label != built_blocks[name][0] or body != built_blocks[name][1]:
        bad.append("the grafted node differs from the built tree: " + name)
if bad:
    sys.exit("CHECK FAILED:\n  " + "\n  ".join(bad))
print("grafted %d node(s); new phandles: %s" % (len(graft), ", ".join("0x%x -> 0x%x" % kv for kv in mapping.items())))
print("checked: the rest of the running tree is unchanged; the grafted nodes are those of the built tree")
print("out: %s (%d bytes)" % (out, os.path.getsize(out)))
