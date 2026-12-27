import struct
from look import volume
import apfs
print("lib",apfs.lib)
e,im,v=volume("20G95")
for p in ("/System/Library/Extensions/AppleARMGIC.kext/Contents/Info.plist","/System/Library/Extensions/AppleARMGIC.kext/Contents/MacOS/AppleARMGIC","/System/Library/CoreServices/SystemVersion.plist"):
    o,k=v.find(p); print(p,o,k,v.inode(o)); x=v.xattrs(o); print({a:(f,len(d),d[:24].hex()) for a,(f,d) in x.items()})
    try:
        b=v.content(o); print(len(b),b[:16])
    except Exception as z: print(repr(z))
    if "com.apple.ResourceFork" in x:
        rid,rs=struct.unpack_from("<2Q",x["com.apple.ResourceFork"][1]); print(rid,rs,list(v.extents(rid))[:3], v.stream(rid,0,min(rs,64)).hex())
