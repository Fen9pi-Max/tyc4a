#!/usr/bin/env python3
"""按CH9329官方手册格式做最终验收: 键盘+相对鼠标+绝对鼠标"""
import os,time,struct,termios,select,re

def frame(cmd,data):
    f=bytes([0x57,0xAB,0x00,cmd,len(data)])+bytes(data)
    return f+bytes([sum(f)&0xFF])

def resolve():
    kb=ms=None
    for blk in open('/proc/bus/input/devices').read().split('\n\n'):
        if 'WCH UART TO KB-MS' not in blk: continue
        name=re.search(r'N: Name="(.*)"',blk).group(1)
        ev='/dev/input/'+re.search(r'H: Handlers=.*?(event\d+)',blk).group(1)
        if name.endswith('V1.8'): kb=ev
        elif name.endswith('Mouse'): ms=ev
    return kb,ms

kbp,msp=resolve()
print(f'键盘: {kbp}  鼠标: {msp}')
kbfd=os.open(kbp,os.O_RDONLY|os.O_NONBLOCK)
msfd=os.open(msp,os.O_RDONLY|os.O_NONBLOCK)

fd=os.open('/dev/ttyUSB0',os.O_RDWR|os.O_NOCTTY|os.O_NONBLOCK)
a=termios.tcgetattr(fd)
a[0]=0;a[1]=0;a[3]=termios.CS8|termios.CREAD|termios.CLOCAL
a[6][termios.VMIN]=0;a[6][termios.VTIME]=0
a[4]=termios.B9600;a[5]=termios.B9600
termios.tcsetattr(fd,termios.TCSANOW,a);termios.tcflush(fd,termios.TCIOFLUSH)

KEY={30:'KEY_A',42:'L-SHIFT',272:'BTN_L'}
REL={0:'X',1:'Y',8:'WHEEL'}

def drain():
    for f in (kbfd,msfd):
        while True:
            try:
                if not os.read(f,4096): break
            except BlockingIOError: break

def poll(t):
    out=[];end=time.time()+t
    while time.time()<end:
        rl,_,_=select.select([kbfd,msfd],[],[],min(0.03,max(0.001,end-time.time())))
        for f in rl:
            try:b=os.read(f,4096)
            except BlockingIOError:continue
            if not b:continue
            tag='KB' if f==kbfd else 'MS'
            for i in range(0,len(b)-23,24):
                _,_,ty,c,v=struct.unpack('llHHi',b[i:i+24])
                if ty==0: continue
                if ty==1: out.append(f'{tag}:{KEY.get(c,c)}={v}')
                elif ty==2: out.append(f'MS:REL_{REL.get(c,c)}={v}')
                elif ty==3: out.append(f'MS:ABS_{c}={v}')
    return out

def run(tag,frames,watch=0.5):
    drain();termios.tcflush(fd,termios.TCIFLUSH)
    for fr,d in frames:
        os.write(fd,fr)
        if d: time.sleep(d)
    e=poll(watch)
    rx=b'';end=time.time()+0.15
    while time.time()<end:
        r,_,_=select.select([fd],[],[],0.03)
        if r:
            try:c=os.read(fd,64)
            except BlockingIOError:continue
            if not c:break
            rx+=c
    ok=bool(e)
    print(f'[{tag}] {"✓" if ok else "✗"}  事件: {e if e else "无"}')
    return ok

R={}
# 键盘
kbd=frame(0x02,[0,0,4,0,0,0,0,0]);kU=frame(0x02,[0]*8)
R['键盘a']=run('键盘 a',[(kbd,0.1),(kU,0)])
R['Shift+a']=run('键盘 Shift+a',[(frame(0x02,[2,0,4,0,0,0,0,0]),0.1),(kU,0)])
# 相对鼠标: [0x01,按键,dX,dY,滚轮]
R['鼠标移动']=run('相对移动 X+8 Y+5',[(frame(0x05,[1,0,8,5,0]),0.06),(frame(0x05,[1,0,0,0,0]),0)])
R['滚轮']=run('滚轮 +2',[(frame(0x05,[1,0,0,0,2]),0.06),(frame(0x05,[1,0,0,0,0]),0)])
R['左键']=run('左键 按下/抬起',[(frame(0x05,[1,1,0,0,0]),0.12),(frame(0x05,[1,0,0,0,0]),0)])
# 绝对鼠标: [0x02,按键,Xlo,Xhi,Ylo,Yhi,滚轮] 4096x4096
absf=lambda x,y:[2,0,x&0xFF,(x>>8)&0xFF,y&0xFF,(y>>8)&0xFF,0]
R['绝对坐标']=run('绝对 (1024,1024)->(3072,2048)',
    [(frame(0x04,absf(1024,1024)),0.15),(frame(0x04,absf(3072,2048)),0.05),(frame(0x04,absf(3072,2048)),0)])

print('\n===== 验收结果 =====')
for k,v in R.items(): print(f'  {k}: {"✓ 通过" if v else "✗ 未通过"}')
print('\n总结:', '全部功能正常' if all(R.values()) else '存在未通过项')
