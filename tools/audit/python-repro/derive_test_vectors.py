"""Executed Python port of WiLinkFrameAssembler and FTMSTreadmillData.parse (Swift) to derive exact test expectations (discarded/rejected counters etc.)."""
MAX=64
def chk(f): return sum(f[1:-2]) & 0xFF
def validate(f):
    if len(f)!=20: return ('wrongLength',len(f))
    if f[0]!=0xF8 or f[1]!=0xA2: return ('wrongHeader',)
    if f[19]!=0xFD: return ('wrongTerminator',)
    e=chk(f)
    if f[18]!=e: return ('checksumMismatch',e,f[18])
    return ('ok', dict(belt=f[2],speed=f[3],mode=f[4],time=int.from_bytes(f[5:8],'big'),dist=int.from_bytes(f[8:11],'big'),steps=int.from_bytes(f[11:14],'big'),b14=f[14],b16=f[16]))
class Asm:
    def __init__(s): s.buf=[]; s.discarded=0; s.rejected=0; s.last=None
    def drop(s):
        d=0
        while d<len(s.buf):
            if s.buf[d]==0xF8:
                if d==len(s.buf)-1 or s.buf[d+1]==0xA2: break
            d+=1
        if d: del s.buf[:d]; s.discarded+=d
    def feed(s,chunk):
        s.buf+=list(chunk); out=[]
        while True:
            s.drop()
            if len(s.buf)<20: break
            r=validate(s.buf[:20])
            if r[0]=='ok': out.append(r[1]); del s.buf[:20]
            else: s.rejected+=1; s.last=r; del s.buf[0]; s.discarded+=1
        if len(s.buf)>MAX: ex=len(s.buf)-MAX; del s.buf[:ex]; s.discarded+=ex
        return out
R=bytes.fromhex("f8a2013c0100022a00004f0003d1b4000000e3fd"); R2=bytes.fromhex("f8a2013c0100022b00004f0003d4b4000000e7fd")
def case(name, chunks):
    a=Asm(); n=0
    for c in chunks: n+=len(a.feed(c))
    print(f"{name}: frames={n} discarded={a.discarded} rejected={a.rejected} buffered={len(a.buf)} last={a.last}")
case("split 1+19",[R[:1],R[1:]])
case("split 16+4",[R[:16],R[16:]])
case("two frames one chunk",[R+R2])
case("garbage prefix 3",[bytes([0x00,0x11,0xF8])+R])
bad=bytearray(R); bad[18]^=1
case("bad checksum only",[bytes(bad)])
case("bad then good",[bytes(bad)+R2])
case("1000 x 0x00",[bytes(1000)])
case("1000 x 0xF8",[bytes([0xF8]*1000)])
case("header + 100 junk-free bytes",[bytes([0xF8,0xA2])+bytes([0x01]*100)])
print("standby", validate(bytes.fromhex("f8a205000200000000000000000002000200adfd")))
print("bad chk detail", validate(bytes(bad)))
print("checksum of status query cmd", hex(sum([0xF7,0xA2,0,0,0,0xFD][1:-2])&0xFF))

def ftms(d):
    o=2; flags=d[0]|d[1]<<8; r={}
    def u16(o): return d[o]|d[o+1]<<8
    if not flags&1:
        if o+2>len(d): return 'trunc speed'
        r['speed']=u16(o); o+=2
    for bit,size,name in [(1,2,'avg'),(2,3,'dist'),(3,4,'incl'),(4,4,'elev'),(5,1,'pace'),(6,1,'apace'),(7,5,'energy'),(8,1,'hr'),(9,1,'met'),(10,2,'time'),(11,2,'rem'),(12,4,'force')]:
        if flags&(1<<bit):
            if o+size>len(d): return 'trunc '+name
            if name=='dist': r[name]=d[o]|d[o+1]<<8|d[o+2]<<16
            elif name in('avg','time','rem'): r[name]=u16(o)
            elif name=='energy': v=u16(o); r[name]=None if v==0xFFFF else v
            elif name=='hr': r[name]=d[o]
            o+=size
    if flags&(1<<13):
        if o+3<=len(d): r['steps']=u16(o)
        else: r['vendorTrunc']=True
    return r
print("ftms sdk 0x2484 14B", ftms([0x84,0x24,0x2C,0x01,0x96,0,0,0x0C,0,0,0,0,0x78,0]))
print("ftms 0x2484+steps", ftms([0x84,0x24,0x2C,0x01,0x96,0,0,0x0C,0,0,0,0,0x78,0,0xE8,3,0]))
print("ftms speed only", ftms([0,0,0xFA,0]))
print("ftms moredata+dist", ftms([0x05,0x00,0x96,0x00,0x00]))
print("ftms trunc dist", ftms([0x04,0x00,0x64,0x00,0x01]))
print("ftms energy NA", ftms([0x80,0x00,0x2C,0x01,0xFF,0xFF,0,0,0]))
