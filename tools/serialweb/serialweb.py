#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
serialweb — 串口转网页多人终端 (纯标准库, 零依赖)

TYC4A 的一份：改自 /data/ruili/tools/serialweb/serialweb.py。不同处只有日志位置、默认端口 8091，
以及启动时不开火（原版启动即进入 Ctrl+C 洪水去打断 U-Boot 自动启动）。
  - 单实例保障: 先绑端口, 绑不到(已有实例)立即退出, 绝不碰串口/不开火
  - 串口唯一拥有者: 所有 RX 广播给全部浏览器, 并追加到日志文件
  - 任意浏览器输入 → 写串口 (多人可同时操作)
  - 内置 U-Boot CTRL+C 拦截 (自动开火/见 U-Boot 提示符自动停);
    开火超过 3 秒后若见到 Linux login/shell 提示符也自动停, 防止轰击 Linux 控制台
用法: python3 serialweb.py [端口]   默认 8091

2026-11-18 修复:
  1. 多实例冲突: 原来先开串口+开火再绑端口, 第二个实例必死于 Errno98 但死前
     抢开串口(双读者分抢RX)并喷 Ctrl+C —— 现在先绑端口, 绑不到直接退出并记录父进程
  2. Linux 下洪流不停: 自动停火原来只认 U-Boot 提示符, 板子进 Linux 后 ^C 洪流
     永不停止把 shell 打成筛子 —— 现在开火>3s 后检测到 login:/root@..# 也停
  3. 日志显示: "owned" 行原来硬编码 ttyUSB0, 现在显示实际设备; URL 原来显示
     127.0.1.1, 现在取真实局域网 IP; /spam/stop 现在会写明 "手动停火"
  4. SSE 慢客户端被队列淘汰后连接变僵尸(页面假活) —— 现在主动断开
  5. 历史回放与实时流存在重复/乱序 —— 现在先读回放再注册客户端
  6. 兜底内嵌页面 JS 少一个右括号导致整页脚本失效 —— 已同步 static/index.html
"""
import base64
import glob
import json
import os
import re
import socket
import select
import subprocess
import sys
import queue
import termios
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

BAUD = "1500000"
LOG_FILE = "/root/tyc4a/.opensrc-tools/serial/serial.log"
HUNT_FILE = "/root/tyc4a/.opensrc-tools/serial/serialweb_hunt.log"   # 重复启动者登记(排查重启循环)
STATIC_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "static")
TAIL_REPLAY = 96 * 1024      # 新客户端进来的历史回放量
RX_TIMEOUT_CLOSE = 0.5       # SSE 探活周期
SPAM_LINUX_GUARD = 3.0       # 开火超过此秒数后, 见 Linux 提示符也自动停火

serial_fd = None            # 由 open_serial 设置, 全局共享读写
current_dev = ""            # 当前实际占用的串口设备(用于准确日志)
clients = []                # [(queue, addr)]
clients_lock = threading.Lock()
spam_on = threading.Event()
spam_stop_reason = ""
spam_started_at = 0.0


# ---------------------------------------------------------------- 串口层
# 端口设置: 1500000, 8N1, raw. raw 里已经关了回显和 XON/XOFF 流控。
PORT_SETTINGS = [BAUD, "cs8", "-cstopb", "-parenb", "raw", "-echo"]


def set_port(dev):
    """把串口设成本服务要的样子。返回是否成功。"""
    try:
        subprocess.run(["stty", "-F", dev] + PORT_SETTINGS, check=True,
                       capture_output=True, timeout=2)
        return True
    except Exception as e:
        print(f"[serial] stty {dev} failed: {e}", flush=True)
        return False


def find_dev():
    """返回应使用的串口: 优先沿用当前设备(重扫描会 stty 干扰别的适配器);
    否则扫描 /dev/ttyUSB*, 返回第一个能 stty 成功的 (适配器重插后编号可能变)"""
    if current_dev and os.path.exists(current_dev):
        return current_dev
    for dev in sorted(glob.glob("/dev/ttyUSB*")):
        if set_port(dev):
            return dev
    return None


def open_serial():
    """打开串口并配好 termios; 失败则循环重试(适配器可能被拔插/换编号)

    每次打开都重新设置端口, 沿用原来的设备名时也一样: 适配器拔掉再插上后,
    内核给新设备的是默认设置 (9600 波特, 熟模式: 回显、行缓冲、XON/XOFF 流控)。
    2026-12-29 就是这样: 适配器重插, 这里直接沿用了设备名、没有再 stty, 于是
    收到的东西变成另一个波特率下的乱码, 板子发来的横幅被回显回板子 (登录名成了
    "Armbian ... ttyS2"), 流控还把输出挂起, 页面上敲什么都发不出去。"""
    global serial_fd, current_dev
    while True:
        dev = find_dev()
        if dev:
            if not set_port(dev):
                time.sleep(2)
                continue
            try:
                fd = os.open(dev, os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
                # 流控关掉之后, 之前被 XOFF 挂起的输出不会自己恢复
                try:
                    termios.tcflow(fd, termios.TCOON)
                except OSError:
                    pass
                serial_fd = fd
                current_dev = dev
                print(f"[serial] using {dev} @{BAUD}, port settings applied", flush=True)
                return fd
            except OSError:
                pass
        time.sleep(2)


def broadcast(tag, payload):
    """tag: d=串口数据(base64) c=客户端数 s=spam状态 m=系统消息"""
    data = json.dumps({"t": tag, "d": payload})
    with clients_lock:
        dead = []
        for q, _ in clients:
            try:
                q.put_nowait(data)
            except queue.Full:
                dead.append((q, _))
        for d in dead:
            clients.remove(d)
            # 淘汰通知: 让对应 SSE 线程自杀, 不留僵尸连接
            try:
                d[0].put_nowait(json.dumps({"t": "m", "d": "本连接过慢已被服务端断开"}))
            except queue.Full:
                pass


UBOOT_PROMPT = re.compile(rb"loader>|(?:=> <INTERRUPT>)|=> \r?$", re.MULTILINE)
# 开火超过 SPAM_LINUX_GUARD 秒后, 看到这些即认为已在 Linux 控制台, 停火.
# 不做行尾锚定: 提示符后常跟 \x1b[?2004l 等 bracketed-paste 转义序列,
# 锚定 $ 会永远匹配不上; 宽松匹配的误杀风险由 3s 守卫兜底 (U-Boot 打断 <2s)
LINUX_PROMPT = re.compile(rb"login: |root@[^\r\n]{0,64}# ")


def reader_loop():
    global spam_stop_reason
    logf = open(LOG_FILE, "ab", buffering=0)
    fd = open_serial()
    print(f"[serial] {current_dev} @{BAUD} owned, log -> {LOG_FILE}", flush=True)
    buf = b""
    while True:
        try:
            p = select.poll()
            p.register(fd, select.POLLIN)
            ev = p.poll(200)
            p.unregister(fd)
            if ev:
                chunk = os.read(fd, 8192)
                if not chunk:
                    # EOF: 设备已被拔出/重枚举 (原版这里静默空转, 永远不会重开)
                    raise OSError(0, "EOF - device gone")
                logf.write(chunk)
                broadcast("d", base64.b64encode(chunk).decode())
                # 拦截自动停: 检测提示符特征
                if spam_on.is_set():
                    buf = (buf + chunk)[-4096:]
                    # U-Boot 提示符: 任何时候都立即停火
                    # (不再匹配 login:/root@ 的即时停火是 2026-11-07 修复:
                    #  否则从 Linux 提示符开火时命令回显会瞬间自杀)
                    if UBOOT_PROMPT.search(buf):
                        spam_stop_reason = "检测到 U-Boot 提示符, 自动停火"
                    # 但开火超过 3s 仍见 Linux 提示符 → 已不可能是在打断
                    # U-Boot 自动启动, 而是在轰击 Linux 控制台 → 停火
                    elif (time.time() - spam_started_at > SPAM_LINUX_GUARD
                          and LINUX_PROMPT.search(buf)):
                        spam_stop_reason = "开火>3s 且检测到 Linux 提示符, 自动停火"
                    else:
                        continue
                    spam_on.clear()
                    broadcast("s", {"on": False, "why": spam_stop_reason})
        except OSError:
            print(f"[serial] {current_dev} lost, reopening...", flush=True)
            try:
                os.close(fd)
            except OSError:
                pass
            fd = open_serial()
    logf.close()


def writer_put(data: bytes):
    fd = serial_fd
    if fd is None:
        return False
    for _ in range(3):          # 短重试: TX 满时等 10ms, 不让按键轻易丢
        try:
            os.write(fd, data)
            return True
        except BlockingIOError:
            p = select.poll()
            p.register(fd, select.POLLOUT)
            p.poll(10)
        except OSError:
            return False
    return False


def spam_loop():
    """CTRL+C 拦截线程: 无间隙连续洪水 — bootdelay=0 时 uboot 只做一次 tstc(),
    必须保证任意采样瞬间 FIFO 非空 (16B 突发×1ms 仍有 1ms 空窗, 实测会漏)"""
    while True:
        spam_on.wait()
        print("[spam] 开火(连续洪水)", flush=True)
        while spam_on.is_set():
            writer_put(b"\x03" * 64)
            time.sleep(0.0002)
        print(f"[spam] 停火 ({spam_stop_reason})", flush=True)


# ---------------------------------------------------------------- HTTP 层
# 兜底页面: static/index.html 缺失时使用 (内容与其同步)
PAGE = """<!DOCTYPE html><html lang="zh"><head><meta charset="utf-8">
<title>TYC4A 串口终端</title>
<style>
 body{margin:0;background:#101418;height:100vh;display:flex;flex-direction:column;font-family:Menlo,Consolas,monospace}
 header{background:#171d24;padding:5px 12px;display:flex;gap:14px;align-items:center;border-bottom:1px solid #232c36;font-size:13px;color:#8b98a5}
 #term{flex:1;padding:4px 8px}
 footer{background:#171d24;border-top:1px solid #232c36;padding:6px 12px;font-size:12px;color:#8b98a5}
 button{background:#212a34;color:#cdd3d8;border:1px solid #2c3642;border-radius:4px;padding:4px 10px;font-size:12px;cursor:pointer}
</style></head><body>
<header><span>TYC4A 串口终端 (内嵌兜底页)</span></header>
<div id="term">static/index.html 缺失, 请恢复 serialweb/static/ 目录</div>
</body></html>"""


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *a):
        pass

    def _json(self, obj, code=200):
        b = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(b)))
        self.end_headers()
        self.wfile.write(b)

    def do_GET(self):
        if self.path in ("/xterm.js", "/xterm.css", "/xterm-fit.js"):
            import mimetypes
            fn = self.path[1:]
            path = os.path.join(STATIC_DIR, fn)
            try:
                b = open(path, "rb").read()
            except OSError:
                self._json({"err": "static missing"}, 404)
                return
            self.send_response(200)
            self.send_header("Content-Type", mimetypes.guess_type(fn)[0] or "application/octet-stream")
            self.send_header("Cache-Control", "max-age=86400")
            self.send_header("Content-Length", str(len(b)))
            self.end_headers()
            self.wfile.write(b)
        elif self.path == "/":
            try:
                b = open(os.path.join(STATIC_DIR, "index.html"), "rb").read()
            except OSError:
                b = PAGE.encode()
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(b)))
            self.end_headers()
            self.wfile.write(b)
        elif self.path == "/stream":
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream")
            self.send_header("Cache-Control", "no-cache")
            self.send_header("Connection", "close")
            self.end_headers()
            # 先读历史回放, 再注册客户端 —— 避免同一数据既在回放又在队列(重复/乱序)
            try:
                with open(LOG_FILE, "rb") as f:
                    f.seek(0, 2)
                    sz = f.tell()
                    f.seek(max(0, sz - TAIL_REPLAY))
                    tail = f.read()
            except OSError:
                tail = b""
            q = queue.Queue(maxsize=4096)
            addr = self.client_address[0]
            with clients_lock:
                clients.append((q, addr))
                cnt = len(clients)
            try:
                self._sse(json.dumps({"t": "m", "d": f"— 历史回放 {len(tail)}B, 在线 {cnt} 人 —"}))
                if tail:
                    self._sse(json.dumps({"t": "d", "d": base64.b64encode(tail).decode()}))
                self._sse(json.dumps({"t": "c", "d": cnt}))
                self._sse(json.dumps({"t": "s", "d": {"on": spam_on.is_set(), "why": spam_stop_reason}}))
                while True:
                    try:
                        item = q.get(timeout=RX_TIMEOUT_CLOSE)
                    except queue.Empty:
                        # 队列超时: 若已被慢客户端淘汰机制移除则主动断开, 不留僵尸
                        with clients_lock:
                            alive = any(c[0] is q for c in clients)
                        if not alive:
                            break
                        self.wfile.write(b": ping\n\n")
                        self.wfile.flush()
                        continue
                    self._sse(item)
            except (BrokenPipeError, ConnectionResetError, OSError):
                pass
            finally:
                with clients_lock:
                    for c in clients:
                        if c[0] is q:
                            clients.remove(c)
                    cnt = len(clients)
                broadcast("c", cnt)
        else:
            self._json({"err": "not found"}, 404)

    def _sse(self, payload):
        self.wfile.write(f"data: {payload}\n\n".encode())
        self.wfile.flush()

    def do_POST(self):
        global spam_stop_reason, spam_started_at
        n = int(self.headers.get("Content-Length") or 0)
        body = {}
        if n:
            try:
                body = json.loads(self.rfile.read(n) or b"{}")
            except Exception:
                pass
        if self.path == "/send":
            data = b""
            if "text" in body:
                data = str(body["text"]).encode()
            elif "hex" in body:
                hx = re.sub(r"[^0-9a-fA-F]", "", str(body["hex"]))
                data = bytes.fromhex(hx) if len(hx) % 2 == 0 else b""
            ok = bool(data) and writer_put(data)
            self._json({"ok": ok, "bytes": len(data)})
        elif self.path == "/spam/start":
            spam_stop_reason = ""
            spam_started_at = time.time()
            spam_on.set()
            broadcast("s", {"on": True, "why": ""})
            self._json({"ok": True, "on": True})
        elif self.path == "/spam/stop":
            spam_stop_reason = "手动停火"
            spam_on.clear()
            broadcast("s", {"on": False, "why": spam_stop_reason})
            self._json({"ok": True, "on": False})
        else:
            self._json({"err": "not found"}, 404)


def lan_ip():
    """取真实局域网 IP (gethostbyname(hostname) 在未配置 hosts 时返回 127.0.1.1)"""
    try:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.connect(("8.8.8.8", 80))     # 不会真发包, 只是让内核选出口地址
        ip = s.getsockname()[0]
        s.close()
        return ip
    except OSError:
        return "127.0.0.1"


def main():
    global spam_started_at
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8091
    # 1) 先绑端口: 失败说明已有实例在跑 → 记录调用者并直接退出,
    #    绝不打开串口/不喷 Ctrl+C (旧版正是死在这一步之前把串口搅乱)
    try:
        srv = ThreadingHTTPServer(("0.0.0.0", port), Handler)
    except OSError as e:
        ppid = os.getppid()
        try:
            pcmd = open(f"/proc/{ppid}/cmdline", "rb").read().replace(b"\0", b" ").decode() or "?"
        except OSError:
            pcmd = "?"
        ssh = os.environ.get("SSH_CONNECTION") or os.environ.get("SSH_CLIENT") or ""
        msg = (f"[exit] 端口 {port} 已被占用({e}) — 已有实例在运行, 本进程未触碰串口, 退出\n"
               f"[exit] 重复启动者 ppid={ppid} cmd={pcmd} ssh={ssh}")
        print(msg, flush=True)
        try:
            with open(HUNT_FILE, "a") as f:
                f.write(f"{time.strftime('%F %T')} ppid={ppid} cmd={pcmd} ssh={ssh}\n")
        except OSError:
            pass
        sys.exit(1)
    srv.daemon_threads = True
    # 2) 端口到手后才启动串口线程
    spam_started_at = time.time()
    # TYC4A: 启动时不开火。原版启动即灌 Ctrl+C 去打断 U-Boot 自动启动；这里只在页面上手动点"拦截开火"时才灌。
    threading.Thread(target=reader_loop, daemon=True).start()
    threading.Thread(target=spam_loop, daemon=True).start()
    print(f"[web] http://{lan_ip()}:{port}  (多人可同时访问)", flush=True)
    srv.serve_forever()


if __name__ == "__main__":
    main()
