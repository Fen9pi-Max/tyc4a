#!/usr/bin/env python3
"""CH9350协议正式测试: 57AB|00|cmd|len|data|sum @9600"""
import os,time,struct,termios,select

def hexs(b): return ' '.join(f'{x:02x}' for x in b) if b else '(空)'
TYPES={0:'SYN',1:'KEY',2:'REL',3:'ABS',4:'MSC'}
KEY={30:'KEY_A',31:'KEY_S',272:'BTN_LEFT',273:'BTN_RIGHT'}
REL={0:'REL_X',1:'REL_Y',8:'REL_WHEEL'}

def codename(ty,c):
    if ty==1: return KEY.get(c,f'KEY({c})')
    if ty==2: return REL.get(c,f'REL({c})')
    return str(c)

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
            x,_,_=select.select([s.fd],[],[],min(0.03,max(0.001,end-time.time())))
            if x:
                try:b=os.read(s.fd,4096)
                except BlockingIOError:continue
                if not b:break
                for i in range(0,len(b)-23,24):
                    _,_,ty,c,v=struct.unpack('llHHi',b[i:i+24])
                    if ty!=0: r.append(f'{TYPES.get(ty,ty)}/{codename(ty,c)}={v}')
        return r

fd=os.open('/dev/ttyUSB0',os.O_RDWR|os.O_NOCTTY|os.O_NONBLOCK)
a=termios.tcgetattr(fd)
a[0]=0;a[1]=0;a[3]=termios.CS8|termios.CREAD|termios.CLOCAL
a[6][termios.VMIN]=0;a[6][termios.VTIME]=0
a[4]=termios.B9600;a[5]=termios.B9600
termios.tcsetattr(fd,termios.TCSANOW,a);termios.tcflush(fd,termios.TCIOFLUSH)

def frame(cmd,data):
    f=bytes([0x57,0xAB,0x00,cmd,len(data)])+bytes(data)
    return f+bytes([sum(f)&0xFF])

kb=Ev('/dev/input/event2'); ms=Ev('/dev/input/event5')

def run(tag,frames,watch=0.5):
    kb.drain();ms.drain()
    termios.tcflush(fd,termios.TCIFLUSH)
    for fr,delay in frames:
        os.write(fd,fr)
        if delay: time.sleep(delay)
    evk=kb.poll(watch);evm=ms.poll(0.05)
    rx=b'';end=time.time()+0.2
    while time.time()<end:
        x,_,_=select.select([fd],[],[],0.03)
        if x:
            try:c=os.read(fd,4096)
            except BlockingIOError:continue
            if not c:break
            rx+=c
    print(f'[{tag}]')
    print(f'   KB事件: {evk if evk else "无"}')
    print(f'   MS事件: {evm if evm else "无"}')
    print(f'   芯片应答: {hexs(rx)}')
    return bool(evk or evm)

ok={}
# 键盘: 按下a(0x04) -> 抬起, 间隔100ms
kbdown=frame(0x02,[0,0,0x04,0,0,0,0,0])
kbup=frame(0x02,[0]*8)
ok['键盘a'] = run('键盘: 按下a 100ms后抬起',[(kbdown,0.1),(kbup,0)])

# 组合键简单验证: 左Shift+a (大写A)
shdown=frame(0x02,[0x02,0,0x04,0,0,0,0,0])
ok['Shift+a'] = run('键盘: Shift+a 组合键',[(shdown,0.1),(kbup,0)])

# 鼠标: cmd 0x04, len 5: [按键, dx, dy, 滚轮, pan]
msmove=frame(0x04,[0,8,5,0,0])
ok['鼠标移动'] = run('鼠标: X+8 Y+5',[(msmove,0.05),(frame(0x04,[0]*5),0)])

# 鼠标滚轮: wheel +2
mswhl=frame(0x04,[0,0,0,2,0])
ok['滚轮'] = run('鼠标: 滚轮+2',[(mswhl,0.05),(frame(0x04,[0]*5),0)])

# 鼠标帧长度变体(若上面无事件)
if not ok['鼠标移动']:
    for ln,d in ((4,[0,8,5,0]),(6,[0,8,5,0,0,0])):
        h=run(f'鼠标变体 len={ln}',[(frame(0x04,d),0.05),(frame(0x04,[0]*ln),0)])
        if h: ok['鼠标移动']=True; break

print('\n===== 功能测试结果 =====')
allok=True
for k,v in ok.items():
    print(f'  {k}: {"✓ 正常" if v else "✗ 无事件"}')
    allok=allok and v
print('总结论:', '板子功能完全正常' if allok else '部分或全部功能未通过')
