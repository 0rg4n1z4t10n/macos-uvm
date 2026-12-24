# (Changed 11:50Z: two Macs were lost at the third x2APIC boot, so no more x2APIC here.)
# Setup (050), then 2 GB and 2 CPUs against 4 GB and 4 CPUs (057); the last VM stays up for 059's check.
. "$GITHUB_WORKSPACE/vmm/kboot/050.sh"
. "$GITHUB_WORKSPACE/vmm/kboot/057.sh"
