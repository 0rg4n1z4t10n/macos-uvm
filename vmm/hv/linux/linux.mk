# uvm-vmm on Linux/KVM, to test the devices, the firmware and direct kernel
# starts on Linux machines. Needs clang and libblocksruntime-dev.
CC      := clang
CFLAGS  := $(filter-out -arch $(ARCH) -std=c11,$(CFLAGS)) -std=gnu11 -D_GNU_SOURCE -fblocks \
           -include linux/include/compat.h -Wno-format -Wno-deprecated-non-prototype
LDFLAGS := $(LINUX_LDFLAGS)
INC     := -Ilinux/include $(INC)
SRC     := $(filter-out src/lib/vmm/intel/% src/lib/pci_virtio_net_vmnet.c src/lib/net_vmnet.c src/lib/pci_e82545.c src/lib/uvm_prof.c,$(SRC))
OBJ     := $(SRC:src/%.c=build/%.o) build/linux/kvm.o build/linux/compat.o

all: build/uvm-vmm-core build/uvm-keeper build/uvm-vmm-guest.so

build/%.o: src/%.c
	@mkdir -p $(dir $@)
	$(CC) $(CFLAGS) $(INC) -MMD -c $< -o $@

build/linux/%.o: linux/%.c
	@mkdir -p $(dir $@)
	$(CC) $(CFLAGS) $(INC) -Wextra -MMD -c $< -o $@

build/lib/pci_virtio_net_tap.o: CFLAGS += -DNET_TAP
# Linux's socket addresses have no length.
build/lib/dbgport.o: CFLAGS += '-Dsin_len=sin_zero[0]'

build/uvm-vmm-core: $(OBJ) build/keep/client.o
	$(CC) $(LDFLAGS) -o $@ $^ -lBlocksRuntime -lpthread

# One process for guest after guest (keep/keep.h): the same sources as a library.
# What leaves something behind in the process, or changes it for the next guest, and isn't known to keep/guest.c.
UNCOUNTED := malloc calloc realloc free posix_memalign aligned_alloc open openat creat close dup dup2 dup3 fcntl socket socketpair accept \
             accept4 pipe pipe2 epoll_create epoll_create1 eventfd timerfd_create signalfd inotify_init inotify_init1 memfd_create mkstemp \
             mkostemp tmpfile fopen fdopen freopen fclose popen opendir fdopendir closedir scandir mmap mremap munmap shm_open pthread_create \
             pthread_exit pthread_join pthread_detach pthread_key_create thrd_create timer_create exit _exit quick_exit atexit signal sigaction \
             sigprocmask pthread_sigmask alarm setitimer fork vfork posix_spawn posix_spawnp system chdir fchdir setenv unsetenv putenv \
             getpid err errx poll ppoll select pselect epoll_wait usleep sleep nanosleep clock_nanosleep sigwait pthread_cond_wait \
             pthread_cond_timedwait pthread_cond_clockwait
space   := $(subst ,, )
KEPT    := $(OBJ:build/%=build/kept/%) build/kept/keep/guest.o
KEPT_CC  = @mkdir -p $(dir $@); $(CC) $(CFLAGS) -fPIC $(addprefix -fno-builtin-,malloc calloc realloc free strdup strndup) -DUVM_KEPT $(INC) -MMD -c $< -o $@

build/keep/%.o: keep/%.c
	@mkdir -p $(dir $@)
	$(CC) $(CFLAGS) $(INC) -Wextra -MMD -c $< -o $@

build/uvm-keeper: build/keep/keeper.o
	$(CC) $(LDFLAGS) -o $@ $^ -ldl -lpthread

build/kept/%.o: src/%.c
	$(KEPT_CC)

build/kept/linux/%.o: linux/%.c
	$(KEPT_CC)

build/kept/keep/%.o: keep/%.c
	$(KEPT_CC)

build/kept/lib/pci_virtio_net_tap.o: CFLAGS += -DNET_TAP
build/kept/lib/dbgport.o: CFLAGS += '-Dsin_len=sin_zero[0]'

build/uvm-vmm-guest.so: $(KEPT)
	$(CC) $(LDFLAGS) -shared -Wl,-Bsymbolic -Wl,-z,defs -o $@ $^ -lBlocksRuntime -ldl -lpthread
	@! nm -D --undefined-only $@ | grep -E ' ($(subst $(space),|,$(UNCOUNTED)))(@|$$)' || { rm $@; echo "keep/guest.c has to count these for a guest that shares the process"; exit 1; }

keep: build/uvm-keeper build/uvm-vmm-guest.so
