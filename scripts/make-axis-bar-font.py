#!/usr/bin/env python3
"""Makes the variable font of the tests, whose only letter, I, is a bar that shows the value of each axis.

Usage: make-axis-bar-font.py <file> [<axis>,...], with every axis without a list. Tests/SVGCoreTests/AxisBarFont.swift
has the fonts in Base64. There are 1000 units per em.

The bar goes from x = 100 to 200 and from y = 0 to 700, and advances by 300. At the ends of the axes:
wght 100...900 (400): the right edge moves by -60 and +200. wdth 50...200 (100): the advance by -100 and +300.
slnt -20...0 (0): the top moves right by 255, tan(20 deg) * 700. ital 0...1 (0): the top moves up by 200.
"""
import math
import struct
import sys
P=struct.pack
AXES=[('wght',100,400,900),('wdth',50,100,200),('slnt',-20,0,0),('ital',0,0,1)]
tags=sys.argv[2].split(',') if len(sys.argv)>2 else [a[0] for a in AXES]
axes=[a for a in AXES if a[0] in tags]
names=[(1,'Axis Bar'),(2,'Regular'),(3,'Axis Bar Regular'),(4,'Axis Bar'),(5,'Version 1.0'),(6,'AxisBar'),(256,'Weight'),(257,'Width'),(258,'Slant'),(259,'Italic')]
def name():
    recs=b'';data=b''
    for i,s in names:
        e=s.encode('utf-16-be');recs+=P('>6H',3,1,0x409,i,len(e),len(data));data+=e
    return P('>3H',0,len(names),6+12*len(names))+recs+data
def glyph():
    # On-curve points clockwise from the bottom left: (100,0) (100,700) (200,700) (200,0)
    pts=[(100,0),(100,700),(200,700),(200,0)]
    b=P('>5h',1,100,0,200,700)+P('>HH',3,0)+bytes([1]*4)
    x=y=0;xs=ys=b''
    for a,c in pts: xs+=P('>h',a-x);ys+=P('>h',c-y);x,y=a,c
    return b+xs+ys
g=glyph()
g+=b'\0'*(-len(g)%4)
glyf=g;loca=P('>4I',0,0,0,len(g))
def deltas(v):
    b=b''
    if any(v): b=bytes([0x40|(len(v)-1)])+b''.join(P('>h',d) for d in v)
    else: b=bytes([0x80|(len(v)-1)])
    return b
def tup(tag,peak,dx,dy):
    return P('>%dh'%len(axes),*[int((peak if a[0]==tag else 0)*16384) for a in axes]),b'\0'+deltas(dx)+deltas(dy)
Z=[0]*8;ts=[]
if 'wght' in tags: ts+=[tup('wght',1,[0,0,200,200,0,0,0,0],Z),tup('wght',-1,[0,0,-60,-60,0,0,0,0],Z)]
if 'wdth' in tags: ts+=[tup('wdth',1,[0,0,0,0,0,300,0,0],Z),tup('wdth',-1,[0,0,0,0,0,-100,0,0],Z)]
if 'slnt' in tags: ts+=[tup('slnt',-1,[0,255,255,0,0,0,0,0],Z)]
if 'ital' in tags: ts+=[tup('ital',1,Z,[0,200,200,0,0,0,0,0])]
hd=b'';body=b''
for pk,d in ts: hd+=P('>HH',len(d),0x8000|0x2000)+pk;body+=d
gv=P('>HH',len(ts),4+len(hd))+hd+body
gv+=b'\0'*(-len(gv)%4)
gvar=P('>HHHHIHHI',1,0,len(axes),0,20+16,3,1,20+16)+P('>4I',0,0,0,len(gv))+gv
F=lambda v:int(v*65536)
idx={a[0]:256+i for i,a in enumerate(AXES)}
fvar=P('>8H',1,0,16,2,len(axes),20,0,4+4*len(axes))+b''.join(a[0].encode()+P('>iiiHH',F(a[1]),F(a[2]),F(a[3]),0,idx[a[0]]) for a in axes)
stat=P('>HHHHIHIH',1,1,8,len(axes),20,0,0,2)+b''.join(a[0].encode()+P('>HH',idx[a[0]],i) for i,a in enumerate(axes))
head=P('>IIIIHHqqhhhhHHhhh',0x10000,0x10000,0,0x5F0F3CF5,3,1000,0,0,0,0,455,900,0,8,2,1,0)
hhea=P('>IhhhHhhhhhh4hhH',0x10000,800,-200,0,300,0,0,455,1,0,0,0,0,0,0,0,3)
maxp=P('>IH13H',0x10000,3,4,1,0,0,1,0,0,0,0,0,0,0,0)
hmtx=P('>HhHhHh',500,0,250,0,300,100)
os2=P('>HhHHH11h10s4I4sHHHhhhHHIIhhHHH',4,300,400,5,0,650,600,0,75,650,600,0,350,50,300,0,b'\0'*10,1,0,0,0,b'NONE',0x40,32,73,800,-200,0,900,200,1,0,500,700,0,32,1)
# cmap format 4: segments 32, 73, 0xFFFF
c=P('>7H',4,16+8*3,0,6,4,1,2)+P('>3H',32,73,0xFFFF)+P('>H',0)+P('>3H',32,73,0xFFFF)+P('>3h',1-32,2-73,1)+P('>3H',0,0,0)
cmap=P('>HHHHI',0,1,3,1,12)+c
post=P('>IIhhIIIII',0x30000,0,-100,50,0,0,0,0,0)
T={'OS/2':os2,'STAT':stat,'cmap':cmap,'fvar':fvar,'glyf':glyf,'gvar':gvar,'head':head,'hhea':hhea,'hmtx':hmtx,'loca':loca,'maxp':maxp,'name':name(),'post':post}
def ck(d): d+=b'\0'*(-len(d)%4);return sum(struct.unpack('>%dI'%(len(d)//4),d))&0xFFFFFFFF
n=len(T);off=12+16*n;dirs=b'';data=b''
e=int(math.log2(n))
for k in sorted(T):
    d=T[k];dirs+=k.encode()+P('>III',ck(d),off+len(data),len(d));data+=d+b'\0'*(-len(d)%4)
f=P('>I4H',0x10000,n,16*2**e,e,16*n-16*2**e)+dirs+data
adj=(0xB1B0AFBA-ck(f))&0xFFFFFFFF
i=f.index(head)+8;f=f[:i]+P('>I',adj)+f[i+4:]
open(sys.argv[1],'wb').write(f)
