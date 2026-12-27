import struct
from look import volume
import apfs
e,im,v=volume("20G95")
o,k=v.find("/System/Library/Extensions/AppleARMGIC.kext/Contents/Info.plist")
r=v.stream(struct.unpack_from("<Q",v.xattrs(o)["com.apple.ResourceFork"][1])[0],0,1099)
b=r[8:]
print(len(b),b[-24:].hex())
for want in (2963,65536):
    for cut in range(0,17):
        c=b[:len(b)-cut]
        x=apfs.lzfse(b"bvxn"+struct.pack("<2I",want,len(c))+c+b"bvx$",want)
        if x: print(want,cut,len(x),x[:20])
