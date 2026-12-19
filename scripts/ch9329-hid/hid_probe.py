#!/usr/bin/env python3
"""9600下探测CH9350类芯片的命令格式"""
import os,time,struct,termios,select

def hexs(b): return ' '.join(f'{x:02x}' for x in b) if b else '(空)'
TYPES={0:'SYN',1:'KEY',2:'REL',4:'MSC'}
KEY={30:'KEY_A'}
REL={0:'REL_X',1:'REL_Y'}

class Ev:
    def __init__(s,p): s.fd=os.open(p,os.O_RDONLY|os.O_NONBLOCK)
    def drain(s):
        while True:
            try:
                if not os.read(s.fd,4096): return
            except BlockingIOError: return
    def poll(s,t):
        r=[];end=time.time()+t
        while time.time()<end:
            x,_,_=select.select([s.fd],[],[],min(0.03,max(0,end-time.time())))
            if x:
                try:b=os.read(s.fd,4096)
                except BlockingIOError:continue
                if not b:break
                for i in range(0,len(b)-23,24):
                    _,_,ty,c,v=struct.unpack('llHHi',b[i:i+24])
                    r.append(f'{TYPES.get(ty,ty)}/{(KEY if ty==1 else REL).get(c,c)}={v}')
        return r

def open_tty():
    fd=os.open('/dev/ttyUSB0',os.O_RDWR|os.O_NOCTTY|os.O_NONBLOCK)
    a=termios.tcgetattr(fd)
    a[0]=0;a[1]=0;a[3]=termios.CS8|termios.CREAD|termios.CLOCAL
    a[6][termios.VMIN]=0;a[6][termios.VTIME]=0
    a[4]=termios.B9600;a[5]=termios.B9600
    termios.tcsetattr(fd,termios.TCSANOW,a)
    termios.tcflush(fd,termios.TCIOFLUSH)
    return fd

def cs(b): return sum(b)&0xff
def mk(pre,payload): f=bytes(pre)+payload; return f+bytes([cs(f)])

kb=Ev('/dev/input/event2'); ms=Ev('/dev/input/event5')
fd=open_tty()
KB=[0,0,4,0,0,0,0,0]

def probe(tag,data,watch=0.5):
    kb.drain();ms.drain()
    termios.tcflush(fd,termios.TCIFLUSH)
    os.write(fd,data)
    evk=kb.poll(watch);evm=ms.poll(0.05)
    rx=b'';end=time.time()+0.25
    while time.time()<end:
        x,_,_=select.select([fd],[],[],0.03)
        if x:
            try:c=os.read(fd,4096)
            except BlockingIOError:continue
            if not c:break
            rx+=c
    print(f'[{tag}] TX:{hexs(data)}')
    print(f'   RX:{hexs(rx)}  KB:{evk or "无"}  MS:{evm or "无"}')
    return bool(evk or evm),rx

print('--- 短命令探测 ---')
for cmd in range(1,11):
    probe(f'cmd {cmd:02x}',mk([0x57,0xAB,0x00,cmd],b''),watch=0.3)

print('--- 键盘帧变体 (cmd=00, len=08, 校验算法不同) ---')
kb8=bytes(KB)
f=bytes([0x57,0xAB,0x00,0x08])+kb8
probe('CS=全部字节和',[*f,cs(f)])
probe('CS=不含帧头',[*f,cs(bytes([0,8])+kb8)])
probe('CS=仅数据',[*f,cs(kb8)])
# 另一种帧结构: 57 AB <len> <data> (无cmd字节)
f2=bytes([0x57,0xAB,0x08])+kb8
probe('结构: 57AB len data CS',[*f2,cs(f2)])
# 抬起
up=bytes(8)
fu=bytes([0x57,0xAB,0x00,0x08])+up
os.write(fd,bytes([*fu,cs(fu)]))
os.write(fd,bytes([0,0,0,0,0,0,0,0]))
time.sleep(0.1)
