import struct,sys,os
mdt,out=sys.argv[1],sys.argv[2]
d=bytearray(open(mdt,"rb").read())
assert d[:4]==b"\x7fELF"
cls=d[4]
if cls==2: phoff,=struct.unpack_from("<Q",d,32); phentsize,phnum=struct.unpack_from("<HH",d,54)
else: phoff,=struct.unpack_from("<I",d,28); phentsize,phnum=struct.unpack_from("<HH",d,42)
o=bytearray(d)
base=mdt[:-4]
for i in range(phnum):
    p=phoff+i*phentsize
    if cls==2: typ,fl,off,va,pa,fs=struct.unpack_from("<IIQQQQ",d,p)
    else: typ,off,va,pa,fs=struct.unpack_from("<IIIII",d,p)
    if fs==0: continue
    seg=f"{base}.b{i:02d}"
    if not os.path.exists(seg):
        if off+fs<=len(d): continue
        sys.exit(f"missing {seg}")
    b=open(seg,"rb").read()
    if len(o)<off+len(b): o+=bytes(off+len(b)-len(o))
    o[off:off+len(b)]=b
open(out,"wb").write(o)
print(out,len(o))
