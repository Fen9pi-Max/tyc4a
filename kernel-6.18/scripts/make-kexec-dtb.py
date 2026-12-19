#!/usr/bin/env python3
"""Build the device tree for a kexec test boot.

The board DTB of the new kernel, completed with what the boot loader put
into the tree the device is running with: memory size, reserved regions
and memreserve entries.

    scripts/make-kexec-dtb.py <board.dtb> <live fdt of the device> <out.dtb>

The live tree is /sys/firmware/fdt on the device; copy it here first.
kexec passes the given tree on as is, so without this step the new kernel
would see an empty memory node and no reservation for firmware regions.
"""
import re
import subprocess
import sys
import tempfile
from pathlib import Path


def decompile(path):
    return subprocess.run(["dtc", "-I", "dtb", "-O", "dts", str(path)],
                          check=True, capture_output=True, text=True).stdout


def number(text):
    return int(text, 16) if text.startswith("0x") else int(text)


def brace_block(text, start):
    """Text from the brace at `start` up to its closing brace."""
    depth = 0
    for pos in range(start, len(text)):
        if text[pos] == "{":
            depth += 1
        elif text[pos] == "}":
            depth -= 1
            if depth == 0:
                return text[start + 1:pos]
    raise SystemExit("unbalanced braces")


def node_body(dts, header):
    """Inside of the first node whose declaration matches `header`."""
    match = re.search(header, dts)
    return brace_block(dts, match.end() - 1) if match else None


def child_nodes(body):
    """(name, text) of the direct child nodes of a node body."""
    head = re.compile(r"(?:^|\n)\s*([a-zA-Z0-9_@.,+-]+)\s*\{")
    pos = 0
    while match := head.search(body, pos):
        text = brace_block(body, match.end() - 1)
        yield match.group(1), text
        pos = match.end() + len(text)


def reg_values(block, count):
    """First numbers of the first reg property in `block`."""
    values = re.search(r"\breg\s*=\s*<([^>]*)>", block).group(1).split()
    if len(values) < 2 * count:
        raise SystemExit("unexpected reg format: " + block[:80])
    return [number(v) for v in values[:2 * count]]


def reserved_regions(dts):
    """(start, size) of the memreserve entries and of the reserved-memory
    children that carry a region."""
    regions = [(number(a), number(s)) for a, s in
               re.findall(r"/memreserve/\s*(0x[0-9a-fA-F]+|\d+)\s+(0x[0-9a-fA-F]+|\d+)", dts)]
    body = node_body(dts, r"\n\s*reserved-memory(?:@[0-9a-fA-Fx]+)?\s*\{")
    for _, text in child_nodes(body or ""):
        if re.search(r"\breg\s*=", text):
            cells = reg_values(text, 2)
            regions.append((cells[0] << 32 | cells[1], cells[2] << 32 | cells[3]))
    return regions


def covered(region, others):
    start, size = region
    return any(s <= start and start + size <= s + z for s, z in others)


def main():
    if len(sys.argv) != 4:
        raise SystemExit(__doc__)
    board, live, out = (Path(a) for a in sys.argv[1:])

    board_dts = decompile(board)
    live_dts = decompile(live)

    # Address and size cells are 2/2 for memory and reserved-memory on this
    # SoC in both trees.
    rbody = node_body(board_dts, r"\n\s*reserved-memory(?:@[0-9a-fA-Fx]+)?\s*\{")
    for name in ("#address-cells", "#size-cells"):
        found = re.search(name + r"\s*=\s*<(0x[0-9a-fA-F]+|\d+)>", rbody or "")
        if rbody is not None and (found is None or number(found.group(1)) != 2):
            raise SystemExit(f"{name} of reserved-memory is not 2")

    # Keep what the board tree does not cover yet, each region once.
    have = reserved_regions(board_dts)
    missing = []
    for region in reserved_regions(live_dts):
        if not covered(region, have):
            missing.append(region)
            have.append(region)

    # The memory node as the boot loader filled it in.
    memory_name = memory_reg = None
    for name, text in child_nodes(node_body(live_dts, r"\n/\s*\{")):
        if 'device_type = "memory"' in text:
            memory_name, memory_reg = name, reg_values(text, 2)
    if memory_name is None or memory_reg[2] == 0 and memory_reg[3] == 0:
        raise SystemExit("no memory node with a size in the live tree")
    address = memory_reg[0] << 32 | memory_reg[1]
    size = memory_reg[2] << 32 | memory_reg[3]

    reg_text = "reg = <0x%x 0x%x 0x%x 0x%x>;" % tuple(memory_reg)
    if re.search(r"\n\s*" + re.escape(memory_name) + r"\s*\{", board_dts):
        target, inner = "/" + memory_name, reg_text
    else:
        target = "/"
        inner = f'{memory_name} {{ device_type = "memory"; {reg_text} }};'
    fragments = [f'\tfragment@0 {{\n\t\ttarget-path = "{target}";\n'
                 f'\t\t__overlay__ {{\n\t\t\t{inner}\n\t\t}};\n\t}};']

    if missing:
        nodes = "".join(f"\n\t\t\tkexec-reserved@{s:x} {{ "
                        f"reg = <0x0 0x{s:x} 0x0 0x{z:x}>; no-map; }};" for s, z in missing)
        cells = "" if rbody is not None else "#address-cells = <0x2>; #size-cells = <0x2>;"
        fragments.append(f'\tfragment@1 {{\n\t\ttarget-path = "/";\n'
                         f'\t\t__overlay__ {{\n\t\t\treserved-memory {{ {cells}{nodes}\n\t\t\t}};\n'
                         f'\t\t}};\n\t}};')

    overlay = "/dts-v1/;\n/ {\n" + "\n".join(fragments) + "\n};\n"
    with tempfile.TemporaryDirectory() as tmp:
        dts = Path(tmp) / "overlay.dts"
        dtbo = Path(tmp) / "overlay.dtbo"
        dts.write_text(overlay)
        # The overlay has no cells of its own, dtc warns about that.
        compiled = subprocess.run(["dtc", "-@", "-I", "dts", "-O", "dtb", "-o", str(dtbo), str(dts)],
                                  capture_output=True, text=True)
        if compiled.returncode:
            sys.stderr.write(compiled.stderr)
            raise SystemExit(f"the overlay does not compile:\n{overlay}")
        subprocess.run(["fdtoverlay", "-i", str(board), "-o", str(out), str(dtbo)],
                       check=True)

    print(f"memory: 0x{size:x} bytes at 0x{address:x}")
    for start, size in missing:
        print(f"reserved from the live tree: 0x{size:x} bytes at 0x{start:x}")
    if not missing:
        print("the board tree already reserves everything the live tree does")


if __name__ == "__main__":
    main()
