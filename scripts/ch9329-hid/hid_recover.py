#!/usr/bin/env python3
"""软复位恢复尝试: BREAK + USB reset, 然后测键盘帧"""
import os,time,termios,select,struct,fcntl,glob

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

def test_kb(fd,tag):
    termios.tcflush(fd,termios.TCIOFLUSH)
    os.write(fd,frame(0x02,[0,0,0x04,0,0,0,0,0])); time.sleep(0.1)
    os.write(fd,frame(0x02,[0]*8))
    rx=b'';end=time.time()+0.4
    while time.time()<end:
        r,_,_=select.select([fd],[],[],0.05)
        if r:
            try:c=os.read(fd,256)
            except BlockingIOError:continue
            if not c:break
            rx+=c
    print(f'[{tag}] 芯片应答: {" ".join(f"{x:02x}" for x in rx) if rx else "(静默)"}')
    return bool(rx)

fd=open_tty()

# 1. BREAK 信号
print('尝试1: 发送 UART BREAK (0.5s)...')
try:
    termios.tcsendbreak(fd,0.5)   # 0.5s break
except Exception as e:
    print(' tcsendbreak:',e)
time.sleep(0.5)
if not test_kb(fd,'BREAK后'):
    # 长break
    print('尝试1b: 长BREAK (4s)...')
    try: termios.tcsendbreak(fd,4)
    except Exception as e: print(' ',e)
    time.sleep(1)
    if not test_kb(fd,'长BREAK后'):
        # 2. USB 总线 reset (USBDEVFS_RESET)
        print('尝试2: USB 总线 RESET...')
        for dev in glob.glob('/dev/bus/usb/009/*'):
            try:
                ufd=os.open(dev,os.O_WRONLY)
                fcntl.ioctl(ufd,0x5514)  # USBDEVFS_RESET _IO('U',20)
                os.close(ufd)
                print(f'  reset {dev} ok')
            except Exception as e:
                print(f'  reset {dev}: {e}')
        time.sleep(3)
        fd=open_tty()
        if not test_kb(fd,'USB reset后'):
            print('\n>>> 所有软复位无效, 芯片UART仍静默, 需要物理拔插两端USB供电复位')
        else:
            print('\n>>> USB reset 后恢复!')
    else:
        print('\n>>> 长BREAK 后恢复!')
else:
    print('\n>>> BREAK 后恢复!')
