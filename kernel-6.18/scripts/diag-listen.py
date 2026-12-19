#!/usr/bin/env python3
"""Collect what the diagnostic boot sends:
   netconsole (kernel messages) on UDP 6666, report on TCP 9998,
   the log stream on TCP 9999. Each goes to <prefix>.<name>."""
import socket, sys, threading
out = sys.argv[1]
def tcp(port, name, one):
    s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    s.bind(('0.0.0.0', port)); s.listen(8)
    while True:
        c, a = s.accept()
        def run(c=c):
            with open(f'{out}.{name}', 'ab') as f:
                while True:
                    d = c.recv(65536)
                    if not d: break
                    f.write(d); f.flush()
        if one: run()
        else: threading.Thread(target=run, daemon=True).start()
def udp():
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    s.bind(('0.0.0.0', 6666))
    with open(f'{out}.netconsole', 'ab') as f:
        while True:
            d, a = s.recvfrom(65536)
            f.write(d); f.flush()
threading.Thread(target=udp, daemon=True).start()
threading.Thread(target=tcp, args=(9999, 'stream', False), daemon=True).start()
tcp(9998, 'report', True)
