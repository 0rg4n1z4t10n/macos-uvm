#now
# Looks into the collections only: which constant pmap_init asks for its tables with.
"$GITHUB_WORKSPACE/vmm/kernel/zeroing.py" kc/image.kc kc/serial-loaded.kc 2>&1 | head -40
