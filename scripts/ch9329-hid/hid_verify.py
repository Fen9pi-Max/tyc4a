#!/usr/bin/env python3
"""CH9350 最终验证: 键盘 + 绝对/相对鼠标(自动解析事件节点)"""
import os,time,struct,termios,select,re

def frame(cmd,data):
    f=bytes([0x57,0xAB,0x00,cmd,len(data)])+bytes(data)
    return f+bytes([sum(f)&0xFF])

def resolve_nodes():
    kb=ms=None
    txt=open('/proc/bus/input/devices').read().split('\n\n')
    for blk in txt:
        if 'WCH UART TO KB-MS' not in blk: continue
        name=re.search(r'N: Name="(.*)"',blk).group(1)
        ev=re.search(r'H: Handlers=.*?(event\d+)',blk).group(1)
        if name.endswith('V1.8'): kb='/dev/input/'+ev
        elif name.endswith('Mouse'): ms='/dev/input/'+ev
    return kb,ms

kbp,msp=resolve_nodes()
print(f'键盘节点: {kbp}  鼠标节点: {msp}')
kbfd=os.open(kbp,os.O_RDONLY|os.O_NONBLOCK)
msfd=os.open(msp,os.O_RDONLY|os.O_NONBLOCK)

fd=os.open('/dev/ttyUSB0',os.O_RDWR|os.O_NOCTTY|os.O_NONBLOCK)
a=termios.tcgetattr(fd)
a[0]=0;a[1]=0;a[3]=termios.CS8|termios.CREAD|termios.CLOCAL
a[6][termios.VMIN]=0;a[6][termios.VTIME]=0
a[4]=termios.B9600;a[5]=termios.B9600
termios.tcsetattr(fd,termios.TCSANOW,a);termios.tcflush(fd,termios.TCIOFLUSH)

TYPES={1:'KEY',2:'REL',3:'ABS',4:'MSC'}
KEY={30:'KEY_A',42:'L-SHIFT'}
REL={0:'X',1:'Y',8:'WHEEL'}

def drain():
    for f in (kbfd,msfd):
        while True:
            try:
                if not os.read(f,4096): break
            except BlockingIOError: break

def poll(t):
    out={'kb':[],'ms':[]};end=time.time()+t
    while time.time()<end:
        rl,_,_=select.select([kbfd,msfd],[],[],min(0.03,max(0.001,end-time.time())))
        for f in rl:
            try:b=os.read(f,4096)
            except BlockingIOError:continue
            if not b:continue
            key='kb' if f==kbfd else 'ms'
            for i in range(0,len(b)-23,24):
                _,_,ty,c,v=struct.unpack('llHHi',b[i:i+24])
                if ty==0: continue
                if ty==1: n=f'KEY/{KEY.get(c,c)}'
                elif ty==2: n=f'REL/{REL.get(c,c)}'
                elif ty==3: n=f'ABS/{c}'
                else: n=f'MSC'
                out[key].append(f'{n}={v}')
    return out

def rx():
    r=b'';end=time.time()+0.2
    while time.time()<end:
        x,_,_=select.select([fd],[],[],0.03)
        if x:
            try:c=os.read(fd,64)
            except BlockingIOError:continue
            if not c:break
            r+=c
    return r

def run(tag,frames,watch=0.5):
    drain();termios.tcflush(fd,termios.TCIFLUSH)
    for fr,d in frames:
        os.write(fd,fr)
        if d: time.sleep(d)
    e=poll(watch);a2=rx()
    ack=' '.join(f'{x:02x}' for x in a2) if a2 else '(静默)'
    okk=bool(e['kb'] or e['ms'])
    print(f'[{tag}]')
    print(f'   KB: {e["kb"] or "无"}   MS: {e["ms"] or "无"}   ACK: {ack}')
    return okk

res={}
kbd=frame(0x02,[0,0,4,0,0,0,0,0]);kU=frame(0x02,[0]*8)
res['键盘a']=run('键盘: a 按下/抬起',[(kbd,0.1),(kU,0)])
res['Shift+a']=run('键盘: Shift+a',[(frame(0x02,[2,0,4,0,0,0,0,0]),0.1),(kU,0)])

# 绝对鼠标 cmd04 len6: 12位坐标小端 x=0x400(1024) -> [xlo=0x00, xhi=0x04]
abs12=lambda x,y:[0, x&0xFF,(x>>8)&0x0F, y&0xFF,(y>>8)&0x0F, 0]
res['鼠标绝对12位']=run('鼠标: 绝对(1024,1024)->(2048,2048) 12位小端',
    [(frame(0x04,abs12(1024,1024)),0.15),(frame(0x04,abs12(2048,2048)),0.05),(frame(0x04,abs12(2048,2048)),0)])
# 16位小端
abs16=lambda x,y:[0, x&0xFF,(x>>8)&0xFF, y&0xFF,(y>>8)&0xFF, 0]
res['鼠标绝对16位']=run('鼠标: 绝对16位小端',
    [(frame(0x04,abs16(1024,1024)),0.15),(frame(0x04,abs16(3000,3000)),0.05),(frame(0x04,abs16(3000,3000)),0)])
# 大端
absBE=lambda x,y:[0,(x>>8)&0xFF,x&0xFF,(y>>8)&0xFF,y&0xFF,0]
res['鼠标绝对大端']=run('鼠标: 绝对16位大端',
    [(frame(0x04,absBE(1024,1024)),0.15),(frame(0x04,absBE(3000,3000)),0.05),(frame(0x04,absBE(3000,3000)),0)])
# 相对复测
res['鼠标相对']=run('鼠标: 相对 X+8 Y+5',
    [(frame(0x04,[0,8,5,0,0]),0.05),(frame(0x04,[0]*5),0)])

print('\n===== 复测结果 =====')
for k,v in res.items(): print(f'  {k}: {"✓" if v else "✗"}')
