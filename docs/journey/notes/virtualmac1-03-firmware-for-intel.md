# The Mac firmware that nobody had opened (27 December 2026)

Our own notes said that Virtualization.framework has a "macOS guest" for Intel, but no firmware to go with it. Two files called `VZG11.fd` and `VZG21.fd` stood in the list all along, unopened, because the framework's Linux guests explained them well enough.

Pedro asked us to look harder. Opened, `VZG11.fd` calls itself `MacEFIFirmware_JuniperX64`. It reads HFS+ and APFS and looks for macOS's own `boot.efi`. Every macOS since 13.0 has it, and any program may start a VM with it.

What stays closed is small: one setting that says "this guest is macOS", and with it the SMC chip that macOS asks for. Apple's helper program checks the caller for `com.apple.private.virtualization` before it adds that chip.

**Dead ends.** The framework's own code sits in the shared cache. For 13 and later that cache is packed in a way that we can't read yet, so its code comes from 12.6.1, and only the helper was followed up to 27.3.1. Method names came out as nonsense at first: they count from a place that no table names. All 409 of them fall on real names from one starting point only, so we let the names find it.

**Learned.** A file that fits our first explanation still wants opening once.
