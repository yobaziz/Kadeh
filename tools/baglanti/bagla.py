# Tek .obj dosyasından küçük bir Windows .exe yapar; yalnızca kernel32 bağlar. Kullanım: bagla.py <obj> <exe>
import struct,sys
o=open(sys.argv[1],'rb').read(); m,ns,_,ps,nsy,oh,_=struct.unpack_from('<HHIIIHH',o,0); st=ps+nsy*18
def nm(b): return o[st+struct.unpack('<I',b[4:])[0]:].split(b'\0',1)[0].decode() if b[:4]==b'\0'*4 else b.rstrip(b'\0').decode()
img=bytearray(); base=0x1000; pos={}; rel=[]
for i in range(ns):
    n,vs,va,rs,rp,rl,_,nr,_,ch=struct.unpack_from('<8sIIIIIIHHI',o,20+40*i); n=n.rstrip(b'\0').decode()
    if not n.startswith(('.text','.rdata','.data','.bss')) : continue
    while len(img)%16: img.append(0)
    pos[i+1]=len(img); img+= bytes(rs) if n.startswith('.bss') else o[rp:rp+rs]
    if not n.startswith('.bss'): rel+=[(i+1,)+struct.unpack_from('<IIH',o,rl+10*k) for k in range(nr)]
sy={}; imps=[]; i=0
while i<nsy:
    b=o[ps+18*i:ps+18*i+18]; v,s,t,c,a=struct.unpack('<IhHBB',b[8:]); sy[i]=(nm(b[:8]),v,s); i+=1+a
imps=[n[6:] for n,v,s in sy.values() if s==0 and n.startswith('__imp_')]
while len(img)%16: img.append(0)
iat=len(img); k=len(imps); img+=bytes(8*(k+1)); names=[]
for n in imps: names.append(base+len(img)); img+=b'\0\0'+n.encode()+b'\0'; img+=b'\0'*(len(img)%2)
dll=base+len(img); img+=b'kernel32.dll\0'
while len(img)%8: img.append(0)
ilt=len(img)
for x in names+[0]: img+=struct.pack('<Q',x)
for j,x in enumerate(names): struct.pack_into('<Q',img,iat+8*j,x)
idt=len(img); img+=struct.pack('<5I',base+ilt,0,0,dll,base+iat)+bytes(20)
def ad(si):
    n,v,s=sy[si]
    return pos[s]+v if s>0 else iat+8*imps.index(n[6:])
for s,va,si,t in rel:
    p=pos[s]+va; assert 4<=t<=9,(t,sy[si]); a=struct.unpack_from('<i',img,p)[0]; struct.pack_into('<i',img,p,a+ad(si)-(p+4+(t-4)))
ent=next(ad(i) for i,(n,v,s) in sy.items() if n=='start')
sz=len(img); fa=(sz+511)//512*512; va=(sz+4095)//4096*4096
h=bytearray(512); h[:2]=b'MZ'; struct.pack_into('<I',h,60,64); h[64:68]=b'PE\0\0'
struct.pack_into('<HHIIIHH',h,68,0x8664,1,0,0,0,240,0x23)
struct.pack_into('<HBBIIIII',h,88,0x20b,14,0,fa,0,0,base+ent,base)
struct.pack_into('<QIIHHHHHHIIIIHHQQQQII',h,112,0x140000000,4096,512,6,0,0,0,6,0,0,base+va,512,0,3,0,0x100000,0x10000,0x100000,0x1000,0,16)
struct.pack_into('<II',h,200+8,base+idt,40)
struct.pack_into('<8sIIIIIIHHI',h,328,b'.text',sz,base,fa,512,0,0,0,0,0xE0000060)
open(sys.argv[2],'wb').write(h+img+bytes(fa-sz)); print(imps,sz)
