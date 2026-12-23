#!/usr/bin/env python3
"""adduser.py NODE_DIR NAME PASSWORD: add an admin user to an offline system.

NODE_DIR is private/var/db/dslocal/nodes/Default of the volume. Works from
Mac OS X 10.7 (salted SHA-512) up (PBKDF2 from 10.8).
"""
import glob, hashlib, os, plistlib, sys, uuid

node, name, pw = sys.argv[1], sys.argv[2], sys.argv[3].encode()
guid = str(uuid.uuid4()).upper()
s4, s32 = os.urandom(4), os.urandom(32)
shadow = {"SALTED-SHA512": s4 + hashlib.sha512(s4 + pw).digest(),
          "SALTED-SHA512-PBKDF2": {"entropy": hashlib.pbkdf2_hmac("sha512", pw, s32, 30000, 128), "salt": s32, "iterations": 30000}}
user = {"name": [name], "realname": [name], "uid": ["501"], "gid": ["20"], "home": ["/Users/" + name], "shell": ["/bin/bash"],
        "generateduid": [guid], "passwd": ["********"], "authentication_authority": [";ShadowHash;"],
        "ShadowHashData": [plistlib.dumps(shadow, fmt=plistlib.FMT_BINARY)]}


def save(path, value):
    with open(path, "wb") as f:
        plistlib.dump(value, f, fmt=plistlib.FMT_BINARY)
    os.chmod(path, 0o600)


os.makedirs(node + "/users", mode=0o700, exist_ok=True)
save("%s/users/%s.plist" % (node, name), user)
g = node + "/groups/admin.plist"
with open(g, "rb") as f:
    group = plistlib.load(f)
group["users"] = sorted(set(group.get("users", [])) | {name})
group["groupmembers"] = group.get("groupmembers", []) + [guid]
save(g, group)
for f in glob.glob(node + "/sqlindex*"):
    os.unlink(f)
