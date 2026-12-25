build/linux/kvm.o: linux/kvm.c linux/include/compat.h \
  linux/include/sys/queue.h linux/include/Hypervisor/hv.h \
  src/include/xhyve/support/misc.h \
  src/include/xhyve/support/specialreg.h src/include/xhyve/uvm_kboot.h \
  src/include/xhyve/vmm/vmm_common.h src/include/xhyve/vmm/vmm.h \
  src/include/xhyve/support/cpuset.h src/include/xhyve/support/bitset.h \
  src/include/xhyve/support/segments.h src/include/xhyve/vmm/vmm_host.h \
  src/include/xhyve/vmm/vmm_instruction_emul.h \
  src/include/xhyve/vmm/vmm_lapic.h src/include/xhyve/vmm/vmm_stat.h \
  src/include/xhyve/vmm/x86.h src/include/xhyve/vmm/io/vatpic.h \
  src/include/xhyve/vmm/io/vlapic.h \
  src/include/xhyve/vmm/io/vlapic_priv.h \
  src/include/xhyve/support/apicreg.h \
  src/include/xhyve/vmm/vmm_callout.h linux/kvm.h
