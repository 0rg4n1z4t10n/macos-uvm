build/hyperkit.o: src/hyperkit.c linux/include/compat.h \
  linux/include/sys/queue.h linux/include/dispatch/dispatch.h \
  src/include/xhyve/support/misc.h src/include/xhyve/support/atomic.h \
  src/include/xhyve/support/segments.h \
  src/include/xhyve/support/cpuset.h src/include/xhyve/support/bitset.h \
  src/include/xhyve/vmm/vmm_api.h src/include/xhyve/vmm/vmm_common.h \
  src/include/xhyve/block_if.h src/include/xhyve/xhyve.h \
  src/include/xhyve/acpi.h src/include/xhyve/inout.h \
  linux/include/xhyve/support/linker_set.h src/include/xhyve/dbgport.h \
  src/include/xhyve/ioapic.h src/include/xhyve/mem.h \
  src/include/xhyve/mevent.h src/include/xhyve/mptbl.h \
  src/include/xhyve/pci_emul.h src/include/xhyve/support/pcireg.h \
  src/include/xhyve/virtio.h src/include/xhyve/pci_irq.h \
  src/include/xhyve/pci_lpc.h src/include/xhyve/smbiostbl.h \
  src/include/xhyve/xmsr.h src/include/xhyve/rtc.h \
  src/include/xhyve/fwctl.h src/include/xhyve/firmware/kexec.h \
  src/include/xhyve/firmware/fbsd.h src/include/xhyve/firmware/bootrom.h \
  src/include/xhyve/firmware/kcboot.h src/include/xhyve/marks.h \
  src/include/xhyve/publish.h src/include/xhyve/uvm_kboot.h \
  src/include/xhyve/ahead.h src/include/xhyve/uvm_prof.h \
  src/include/xhyve/firmware/multiboot.h
