import importlib.util, plistlib, sys
s = importlib.util.spec_from_file_location("parts", "arm64-boot-test/rig/apple-parts.py"); p = importlib.util.module_from_spec(s); s.loader.exec_module(p)
for u in """https://updates.cdn-apple.com/2020FallFCS/patches/001-79701/254F035F-F12F-4932-8C23-A21D6F5C902A/com_apple_MobileAsset_MacSoftwareUpdate/ee3ab6c04234b360dd8fca93c0ae49f957bf0843.zip
https://updates.cdn-apple.com/2021FallFCS/patches/071-97391/68DAFFF2-E560-4159-8243-1FD03AD45366/com_apple_MobileAsset_MacSoftwareUpdate/4fed87788d91387e294dbe6911b54d2a392a57bf.zip
https://updates.cdn-apple.com/2022SpringFCS/patches/012-06884/509CAA71-EA35-4EA1-922E-0903AA29C284/com_apple_MobileAsset_MacSoftwareUpdate/590a42b407ee443d05aa8d8aba993f77249dea4a.zip
https://updates.cdn-apple.com/2022FallFCS/patches/012-40497/67B6BB95-0ACB-4EC2-9F73-D6821E711CA1/com_apple_MobileAsset_MacSoftwareUpdate/ff118cc0a1cb9c9ba0502b28a360ed3377df244e.zip
https://updates.cdn-apple.com/2023FallFCS/patches/042-55841/070C73E1-23D9-4D27-BB8F-379E2ECD5F7A/com_apple_MobileAsset_MacSoftwareUpdate/03561a0acf25cdd3dd0602817ed18c7aba9c386b.zip
https://updates.cdn-apple.com/2024SummerFCS/patches/062-52855/D49C795F-1F9D-4B4B-89FA-896135929058/com_apple_MobileAsset_MacSoftwareUpdate/fcf48bfd8ac1b85e5883e3ca56e13fe0ff8df92d.zip
https://updates.cdn-apple.com/2025SpringFCS/patches/082-23250/7EB95026-7D55-4FD6-8F07-1C39641DEB24/com_apple_MobileAsset_MacSoftwareUpdate/d7b57be1cd0ba17551350f4d43f37d394a1549e8.zip
https://updates.cdn-apple.com/2025SummerFCS/patches/093-10785/49450B8A-924D-4ADB-A16F-09B2C286A2A1/com_apple_MobileAsset_MacSoftwareUpdate/087b2cbaaf798e2cbe07ae81f5852b6517891d0f.zip
https://updates.cdn-apple.com/2026SummerFCS/patches/140-75059/455574A0-5B0C-4EB3-A02F-BFF3BB8435C5/com_apple_MobileAsset_MacSoftwareUpdate/60533a8ae8e47c23593a6965d64c1f00a6396cfe.zip
https://updates.cdn-apple.com/2026FallFCS/fbc8aaec-1eb7-4ca5-9fb7-f6475a922e4c/com_apple_MobileAsset_MacSoftwareUpdate/5dd880d1173896f9a24a996579c685642ea8d884.zip
https://updates.cdn-apple.com/2026SummerFCS/fullrestores/140-75212/A2A24B94-1FC1-45A3-93F7-C51B02AF1F4D/UniversalMac_26.6.2_25G83_Restore.ipsw""".split():
    p.IMAGE = u; print("==", u[-90:])
    f = p.entries()
    for n, (w, k, full, o) in sorted(f.items()):
        if "x86" in n.lower() or "BaseSystem" in n or "iagnos" in n: print("  %8.1f MB %8.1f %s" % (k / 1e6, full / 1e6, n))
    print("  ", len(f), "files", [n for n in f if n.startswith("Info") or "SystemVersion" in n][:5])
