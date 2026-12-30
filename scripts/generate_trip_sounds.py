#!/usr/bin/env python3
"""Generate the trip start/stop cues (needs numpy and macOS afconvert).

The sounds are original: pure procedural synthesis, no recordings or samples.
Usage: python3 scripts/generate_trip_sounds.py [output_dir]
"""
import subprocess
import sys
import tempfile
import wave
from pathlib import Path

import numpy as np

SR=44100
def curve(t,pts):
    x,y=zip(*pts); y=np.interp(t,x,y); k=np.hanning(1765); k/=k.sum()
    return np.convolve(np.pad(y,882,mode='edge'),k,'valid')[:len(t)]
def conv(x,h):
    n=len(x)+len(h); return np.fft.irfft(np.fft.rfft(x,n)*np.fft.rfft(h,n),n)[:len(x)]
def band(x,lo,hi):
    X=np.fft.rfft(x); f=np.fft.rfftfreq(len(x),1/SR)
    return np.fft.irfft(X/(1+(lo/np.maximum(f,1))**4)/(1+(f/hi)**4),len(x))
def engine(d,rpm,load,cyl,res,rough,drive,seed):
    r=np.random.default_rng(seed); n=int(d*SR); t=np.arange(n)/SR
    ph=np.cumsum(curve(t,rpm)/60*cyl/2)/SR; L=curve(t,load)
    x=np.zeros(n); noise=r.normal(size=n)*0; amp=1+rough*r.uniform(-1,1,cyl)
    raw=r.normal(size=n)
    k=np.floor(ph).astype(int); fr=ph-k
    a=amp[k%cyl]*(1+.08*r.normal(size=k.max()+1))[k]
    x=a*np.exp(-fr*7)*(1-np.exp(-fr*60)); noise=raw*a*np.exp(-fr*5)*.22
    src=(x-band(x,1,18)+noise)*L
    ht=np.arange(int(.16*SR))/SR
    h=sum(g*np.exp(-ht*b)*np.sin(2*np.pi*f*ht) for f,b,g in res)
    y=conv(src,h); y/=np.abs(y).max()
    return np.tanh(drive*y)+.12*band(raw*L,900,5200)*.3
def starter(n,a,b,f0,seed):
    r=np.random.default_rng(seed); t=np.arange(n)/SR
    e=np.clip((t-a)/.02,0,1)*np.clip((b-t)/.05,0,1)
    ph=2*np.pi*np.cumsum(f0*(1+.05*np.sin(2*np.pi*11*t)))/SR
    s=sum(np.sin(ph*m)/m**1.1 for m in (1,2,3,5))
    return e*(.6+.4*np.sin(2*np.pi*11*t))*(.3*s+.25*band(r.normal(size=n),500,3500))
def tone(n,at,f,dec,g,bright=.3):
    t=np.arange(n)/SR-at; m=t>0; t=np.where(m,t,0)
    return m*g*(1-np.exp(-t*180))*np.exp(-t*dec)*(np.sin(2*np.pi*f*t)+bright*np.exp(-t*8)*np.sin(4*np.pi*f*t)+.12*np.exp(-t*14)*np.sin(6.01*np.pi*f*t))
def save(name,x,rms):
    n=len(x); x=band(x,45,13000); i=int(.006*SR); o=int(.22*SR)
    x[:i]*=np.linspace(0,1,i); x[-o:]*=np.cos(np.linspace(0,np.pi/2,o))**2
    x*=rms/np.sqrt((x**2).mean()); p=np.abs(x).max()
    if p>.89: x=np.tanh(x/.89)*.89
    w=wave.open(str(name),'wb'); w.setparams((1,2,SR,n,'NONE','')); w.writeframes((x*32767).astype('<i2').tobytes()); w.close()
    X=np.abs(np.fft.rfft(x)); f=np.fft.rfftfreq(n,1/SR)
    print(name,f'{n/SR:.2f}s peak={np.abs(x).max():.2f} rms={np.sqrt((x**2).mean()):.3f} centroid={(X*f).sum()/X.sum():.0f}Hz')
low=[(92,38,1),(185,45,.8),(340,60,.6),(720,90,.35),(1450,140,.2),(2600,200,.1)]
def eng_start(res,cyl,peak,idle,rough,drive,sf,seed):
    d=1.9; n=int(d*SR)
    y=engine(d,[(0,260),(.36,300),(.5,peak*.7),(.72,peak),(1.15,idle*1.35),(1.9,idle)],[(0,.03),(.34,.05),(.42,1),(.75,1),(1.2,.6),(1.9,.4)],cyl,res,rough,drive,seed)
    return y+.35*starter(n,.0,.42,sf,seed+1)
def eng_stop(res,cyl,peak,idle,rough,drive,seed):
    return engine(1.65,[(0,idle),(.14,idle*1.2),(.34,peak),(.75,idle*1.1),(1.05,idle*.75),(1.65,130)],[(0,.5),(.15,.8),(.34,1),(.75,.6),(1.05,.4),(1.4,.12),(1.65,0)],cyl,res,rough,drive,seed)
def eng(d,rpm,load,seed,rough=.35,drive=2.2): return engine(d,rpm,load,8,low,rough,drive,seed)
def thump(n,at,f,g,dec=22):
    t=np.arange(n)/SR-at; m=t>0; t=np.where(m,t,0)
    return m*g*(1-np.exp(-t*600))*np.exp(-t*dec)*np.sin(2*np.pi*(f*t+f*.02*(1-np.exp(-t*40))))
def hiss(n,at,g,dec,lo,hi,seed):
    t=np.arange(n)/SR-at; m=t>0; t=np.where(m,t,0)
    return m*g*(1-np.exp(-t*90))*np.exp(-t*dec)*band(np.random.default_rng(seed).normal(size=n),lo,hi)

def main():
    out=Path(sys.argv[1]) if len(sys.argv)>1 else Path(__file__).resolve().parent.parent/'Milehound/Sounds'
    L=.15; d=1.4; n=int(d*SR)
    with tempfile.TemporaryDirectory() as folder:
        tmp=Path(folder)
        save(tmp/'trip_start.wav',eng_start(low,8,3300,850,.35,2.2,310,11),.2)
        save(tmp/'trip_stop.wav',eng(d,[(0,900),(.35,820),(.6,420),(.85,100),(1.4,30)],[(0,.7),(.35,.7),(.6,.45),(.82,.15),(.92,0),(1.4,0)],44,.2,1.6)+thump(n,.86,64,.6,16)+hiss(n,.92,.16,7,1200,6000,45),L)
        for name in ('trip_start','trip_stop'):
            if '--wav' in sys.argv: (out/f'{name}.wav').write_bytes((tmp/f'{name}.wav').read_bytes())
            subprocess.run(['afconvert','-f','caff','-d','aac','-b','112000',str(tmp/f'{name}.wav'),str(out/f'{name}.caf')],check=True)

if __name__=='__main__':
    main()
