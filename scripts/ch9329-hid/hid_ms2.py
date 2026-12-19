#!/usr/bin/env python3
"""厂商HID通道(hidraw3) + 鼠标帧专项"""
import os,time,struct,termios,select,glob

def hexs(b): return ' '.join(f'{x:02x}' for x in b) if b else '(空)'
def frame(cmd,data):
    f=bytes([0x57,0xAB,0x00,cmd,len(data)])+bytes(data)
    return f+bytes([sum(f)&0xFF])

def open_tty():
    fd=os.open('/dev/ttyUSB0',os.O_RDWR|os.O_NOCTTY|os.O_NONBLOCK)
    a=termios.tcgetattr(fd)
    a[0]=0;a[1]=0;a[3]=termios.CS8|termios.CREAD|termios.CLOCAL
    a[6][termios.VMIN]=0;a[6][termios.VTIME]=0
    a[4]=termios.B9600;a[5]=termios.B9600
    termios.tcsetattr(fd,termios.TCSANOW,a);termios.tcflush(fd,termios.TCIOFLUSH)
    return fd

evs={}
for p in ('/dev/input/event2','/dev/input/event5'):
    evs[p]=os.open(p,os.O_RDONLY|os.O_NONBLOCK)

def drain():
    for f in evs.values():
        while True:
            try:
                if not os.read(f,4096): break
            except BlockingIOError: break

def collect(t):
    hits={};end=time.time()+t
    while time.time()<end:
        rl,_,_=select.select(list(evs.values()),[],[],0.03)
        for f in rl:
            try:b=os.read(f,2048)
            except BlockingIOError:continue
            if not b:continue
            p=[k for k,v in evs.items() if v==f][0]
            for i in range(0,len(b)-23,24):
                _,_,ty,c,v=struct.unpack('llHHi',b[i:i+24])
                if ty!=0: hits.setdefault(p,[]).append(f'{ty}/{c}/{v}')
    return hits

tty=open_tty()
h3=os.open('/dev/hidraw3',os.O_RDWR|os.O_NONBLOCK)

def via_hid(tag,frames):
    drain()
    for fr,delay in frames:
        pkt=fr+bytes(64-len(fr))
        os.write(h3,pkt)
        if delay: time.sleep(delay)
    hits=collect(0.5)
    print(f'[hidraw3 {tag}] 事件: {hits if hits else "无"}')
    return bool(hits)

def via_tty(tag,frames):
    drain(); termios.tcflush(tty,termios.TCIFLUSH)
    for fr,delay in frames:
        os.write(tty,fr)
        if delay: time.sleep(delay)
    hits=collect(0.5)
    rx=b'';end=time.time()+0.15
    while time.time()<end:
        r,_,_=select.select([tty],[],[],0.03)
        if r:
            try:c=os.read(tty,256)
            except BlockingIOError:continue
            if not c:break
            rx+=c
    print(f'[tty {tag}] ACK:{hexs(rx)} 事件: {hits if hits else "无"}')
    return bool(hits)

kbd=frame(0x02,[0,0,0x05,0,0,0,0,0]); kbdU=frame(0x02,[0]*8)
print('--- 厂商HID通道验证 ---')
via_hid('键盘b按下抬起',[(kbd,0.1),(kbdU,0)])
m=frame(0x04,[0,10,6,0,0]); mU=frame(0x04,[0]*5)
via_hid('鼠标移动len5',[(m,0.06),(mU,0)])
m6=frame(0x04,[0,10,0,6,0,0]); m6U=frame(0x04,[0]*6)
via_hid('鼠标移动len6',[(m6,0.06),(m6U,0)])

print('--- 串口: 带按键的鼠标帧(左键按放) ---')
via_tty('左键按下抬起',[ (frame(0x04,[1,0,0,0,0]),0.15),(frame(0x04,[0]*5),0) ])

print('--- 串口: cmd 0x01 状态查询 ---')
drain(); termios.tcflush(tty,termios.TCIFLUSH)
os.write(tty,frame(0x01,[]))
time.sleep(0.3)
rx=b''
end=time.time()+0.3
while time.time()<end:
    r,_,_=select.select([tty],[],[],0.05)
    if r:
        try:c=os.read(tty,256)
        except BlockingIOError:continue
        if not c:break
        rx+=c
print(f'cmd01 响应: {hexs(rx)}')

# 复测键盘确保链路仍好
via_tty('复测键盘a',[ (frame(0x02,[0,0,0x04,0,0,0,0,0]),0.1),(frame(0x02,[0]*8),0) ])
