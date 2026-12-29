"""Device trees as text, for the scripts here: decompile with dtc, and
take a decompiled tree apart into its top-level nodes, its phandles and
its '#...-cells' properties. Shared by graft-dtb.py and check-dtbo.py."""
import os
import re
import subprocess
import sys

NODE_OPEN = re.compile(r"^\t*(?:(\w+): )?(\S+) \{$")
PROPERTY = re.compile(r"^\t+(\S+) = (.*);$")
# lists where a phandle comes first, then as many cells as the node it
# points to asks for
LIST_PROPERTIES = {"clocks": "clock-cells", "assigned-clocks": "clock-cells", "resets": "reset-cells",
                   "power-domains": "power-domain-cells", "iommus": "iommu-cells", "sram": "sram-cells"}


def run_dtc(dtc, fmt_in, fmt_out, src, dst):
    r = subprocess.run([dtc, "-I", fmt_in, "-O", fmt_out, "-o", dst, src], capture_output=True, text=True)
    if r.returncode:
        sys.exit("dtc failed:\n" + r.stderr[-2000:])


def decompile(dtc, tmp, dtb, name):
    dts = os.path.join(tmp, name)
    run_dtc(dtc, "dtb", "dts", dtb, dts)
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
