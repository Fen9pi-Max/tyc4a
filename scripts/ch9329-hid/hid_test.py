#!/usr/bin/env python3
"""测试 WCH UART TO KB-MS 板子: 串口/厂商HID注入 -> 内核输入事件"""
import os, time, struct, termios, select, fcntl

def hexs(b): return ' '.join(f'{x:02x}' for x in b) if b else '(空)'

TYPES={0:'SYN',1:'KEY',2:'REL',3:'ABS',4:'MSC'}
KEY={30:'KEY_A',272:'BTN_LEFT',273:'BTN_RIGHT',274:'BTN_MIDDLE'}
REL={0:'REL_X',1:'REL_Y',8:'REL_WHEEL'}

def decode(buf):
    out=[]
    for i in range(0,len(buf)-23,24):
        _,_,t,c,v=struct.unpack('llHHi',buf[i:i+24])
        name=TYPES.get(t,str(t))
        if t==1: code=KEY.get(c,f'KEY{c}')
        elif t==2: code=REL.get(c,f'REL{c}')
        else: code=c
        out.append(f'{name}/{code}={v}')
    return out

class EvMon:
    def __init__(self,path):
        self.path=path; self.fd=os.open(path,os.O_RDONLY|os.O_NONBLOCK)
    def drain(self):
        while True:
            try:
                if not os.read(self.fd,4096): return
            except BlockingIOError: return
    def poll(self,timeout):
        evs=[]; end=time.time()+timeout
        while time.time()<end:
            r,_,_=select.select([self.fd],[],[],min(0.05,end-time.time()))
            if r:
                try: b=os.read(self.fd,4096)
                except BlockingIOError: continue
                if not b: break
                evs+=decode(b)
        return evs

class Ser:
    def __init__(self,path,baud):
        self.fd=os.open(path,os.O_RDWR|os.O_NOCTTY|os.O_NONBLOCK)
        self.baud=baud; self.apply()
    def apply(self):
        a=termios.tcgetattr(self.fd)
        a[0]=0;a[1]=0
        a[3]=termios.CS8|termios.CREAD|termios.CLOCAL
        a[6][termios.VMIN]=0;a[6][termios.VTIME]=0
        bc=getattr(termios,f'B{self.baud}')
        a[4]=bc; a[5]=bc
        termios.tcsetattr(self.fd,termios.TCSANOW,a)
        termios.tcflush(self.fd,termios.TCIOFLUSH)
    def send(self,b):
        termios.tcflush(self.fd,termios.TCIFLUSH)
        os.write(self.fd,b)
    def rx(self,wait=0.15):
        out=b''; end=time.time()+wait
        while time.time()<end:
            r,_,_=select.select([self.fd],[],[],min(0.03,end-time.time()))
            if r:
                try: c=os.read(self.fd,4096)
                except BlockingIOError: continue
                if not c: break
                out+=c
        return out

def frame(l,p):
    f=bytes([0x57,0xAB,0x00,l])+p
    return f+bytes([sum(f)&0xFF])

kb=EvMon('/dev/input/event2'); ms=EvMon('/dev/input/event5')
ser=Ser('/dev/ttyUSB0',115200)
kb.drain(); ms.drain()
print('串口初始RX:',hexs(ser.rx(0.3)))

KB_DOWN=bytes([0,0,0x04,0,0,0,0,0]); KB_UP=bytes(8)
MOUSE=bytes([0x01,0x00,8,5,0])  # 报告ID1: 无按键 X+8 Y+5

def attempt(tag,data,watch=0.6):
    kb.drain(); ms.drain()
    ser.send(data)
    evk=kb.poll(watch); evm=ms.poll(0.05)
    rx=ser.rx(0.15)
    hit=evk or evm
    print(f'[{tag}] 发送 {len(data)}B: {hexs(data)}')
    print(f'  键盘事件: {evk if evk else "无"}  鼠标事件: {evm if evm else "无"}  串口回包: {hexs(rx)}')
    return hit

results={}
# --- 115200 下各种协议尝试 ---
results['raw_kb']=attempt('A1 串口-裸键盘报告 按下a',KB_DOWN)
attempt('A1 串口-裸键盘报告 抬起',KB_UP)
results['f08_kb']=attempt('A2 串口-57AB帧(len=08) 按下a',frame(8,KB_DOWN))
attempt('A2 串口-57AB帧(len=08) 抬起',frame(8,KB_UP))
results['f04_kb']=attempt('A3 串口-57AB帧(len=04) 按下a',frame(4,KB_DOWN))
attempt('A3 串口-57AB帧(len=04) 抬起',frame(4,KB_UP))
results['f07_ms']=attempt('A4 串口-57AB帧(len=07) 鼠标移动',frame(7,bytes([0,8,5,0,0])))
results['raw_ms']=attempt('A5 串口-裸鼠标报告ID1',MOUSE)

if not any(results.values()):
    print('\n115200 无反应, 扫描其他波特率(用 A1+A2)...')
    for b in (9600,19200,38400,57600):
        ser.baud=b; ser.apply()
        h1=attempt(f'A1@{b} 裸键盘',KB_DOWN); attempt(f'A1@{b} 抬起',KB_UP)
        h2=attempt(f'A2@{b} 57AB帧键盘',frame(8,KB_DOWN)); attempt(f'A2@{b} 抬起',frame(8,KB_UP))
        if h1 or h2:
            print(f'>>> 波特率 {b} 有效!'); results[f'raw_kb@{b}']=True
            attempt(f'鼠标@{b}',MOUSE)
            break
    ser.baud=115200; ser.apply()

# --- 厂商HID接口 (hidraw3, 64字节输出报告, 无报告ID) ---
print('\n--- 厂商HID通道 hidraw3 ---')
try:
    h3=os.open('/dev/hidraw3',os.O_RDWR|os.O_NONBLOCK)
    for tag,payload in (
        ('H1 厂商HID输出 57AB键盘帧',frame(8,KB_DOWN)),
        ('H2 厂商HID输出 裸键盘报告',KB_DOWN),
    ):
        pkt=payload+bytes(64-len(payload))
        kb.drain(); ms.drain()
        try: n=os.write(h3,pkt)
        except OSError as e: print(f'[{tag}] 写入失败: {e}'); break
        evk=kb.poll(0.6); evm=ms.poll(0.05)
        print(f'[{tag}] 写入{n}B 键盘事件:{evk if evk else "无"} 鼠标事件:{evm if evm else "无"}')
        if evk:
            results[tag]=True
            os.write(h3,(frame(8,KB_UP)+bytes(56)))  # 抬起
    os.close(h3)
except OSError as e:
    print('hidraw3 打开失败:',e)

ok=[k for k,v in results.items() if v]
print('\n===== 结论 =====')
print('有效通道:',ok if ok else '串口与厂商HID均未产生输入事件')
