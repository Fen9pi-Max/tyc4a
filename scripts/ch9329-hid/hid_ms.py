#!/usr/bin/env python3
"""鼠标命令全扫描: 监听所有event节点"""
import os,time,struct,termios,select,glob

def hexs(b): return ' '.join(f'{x:02x}' for x in b) if b else '(空)'

evs={}
for p in sorted(glob.glob('/dev/input/event*')):
    try: evs[p]=os.open(p,os.O_RDONLY|os.O_NONBLOCK)
    except OSError: pass

def drain():
    for fd in evs.values():
        while True:
            try:
                if not os.read(fd,4096): break
            except BlockingIOError: break

fd=os.open('/dev/ttyUSB0',os.O_RDWR|os.O_NOCTTY|os.O_NONBLOCK)
a=termios.tcgetattr(fd)
a[0]=0;a[1]=0;a[3]=termios.CS8|termios.CREAD|termios.CLOCAL
a[6][termios.VMIN]=0;a[6][termios.VTIME]=0
a[4]=termios.B9600;a[5]=termios.B9600
termios.tcsetattr(fd,termios.TCSANOW,a);termios.tcflush(fd,termios.TCIOFLUSH)

def frame(cmd,data):
    f=bytes([0x57,0xAB,0x00,cmd,len(data)])+bytes(data)
    return f+bytes([sum(f)&0xFF])

def collect(t):
    hits={};end=time.time()+t
    while time.time()<end:
        rl,_,_=select.select(list(evs.values()),[],[],0.03)
        for fd2 in rl:
            try:b=os.read(fd2,2048)
            except BlockingIOError:continue
            if not b:continue
            p=[k for k,v in evs.items() if v==fd2][0]
            for i in range(0,len(b)-23,24):
                _,_,ty,c,v=struct.unpack('llHHi',b[i:i+24])
                if ty!=0:
                    hits.setdefault(p,[]).append(f'{ty}/{c}/{v}')
    return hits

# 也试试 hidraw2 (鼠标接口) 直接读
h2=os.open('/dev/hidraw2',os.O_RDONLY|os.O_NONBLOCK)

def try_ms(tag,data):
    drain()
    termios.tcflush(fd,termios.TCIFLUSH)
    os.write(fd,frame(0x04,data))
    time.sleep(0.06)
    os.write(fd,frame(0x04,[0]*len(data)))
    hits=collect(0.4)
    rx=b'';end=time.time()+0.15
    while time.time()<end:
        r,_,_=select.select([fd],[],[],0.03)
        if r:
            try:c=os.read(fd,256)
            except BlockingIOError:continue
            if not c:break
            rx+=c
    try: hr=os.read(h2,64)  # 鼠标hidraw原始报告
    except BlockingIOError: hr=b''
    print(f'[{tag}] ACK:{hexs(rx)}  事件:{hits if hits else "无"}  hidraw2:{hexs(hr)}')

try_ms('len5 相对 [0,8,5,0,0]',[0,8,5,0,0])
try_ms('len6 16位 [0,8,0,5,0,0]',[0,8,0,5,0,0])
try_ms('len6 另序 [0,0,8,0,5,0]',[0,0,8,0,5,0])
try_ms('len4 [0,8,5,0]',[0,8,5,0])
try_ms('len3 [0,8,5]',[0,8,5])
# 绝对坐标尝试: 13位 0..4095, 中心2048? [btn, xlo,xhi, ylo,yhi]
try_ms('len5 绝对[0,0x0D,0x07,0x0D,0x07]',[0,0x0D,0x07,0x0D,0x07])

# 其他可能的鼠标命令码
for cmd in (0x03,0x05,0x06,0x07,0x09):
    drain(); termios.tcflush(fd,termios.TCIFLUSH)
    os.write(fd,frame(cmd,[0,8,5,0,0]))
    time.sleep(0.06); os.write(fd,frame(cmd,[0]*5))
    hits=collect(0.35)
    rx=b''
    end=time.time()+0.15
    while time.time()<end:
        r,_,_=select.select([fd],[],[],0.03)
        if r:
            try:c=os.read(fd,256)
            except BlockingIOError:continue
            if not c:break
            rx+=c
    print(f'[cmd {cmd:02x}] ACK:{hexs(rx)}  事件:{hits if hits else "无"}')
