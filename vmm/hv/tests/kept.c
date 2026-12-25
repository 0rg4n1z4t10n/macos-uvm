/*
 * What one VM leaves in uvm-mem's blocks must not reach the next. On a Mac, with uvm-mem running: kept ROUNDS.
 * In each round a process takes all blocks, looks for anything but zeroes and writes to them with four threads until it is killed.
 * The next one starts at once and takes what is free while the rest is still being cleared.
 */
#include <pthread.h>
#include <stdatomic.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/wait.h>
#include <mach/mach_vm.h>
#include <xhyve/vmm/vmm_keeper.h>

#define MOST 4096
#define WORDS (KEEPER_BLOCK / sizeof(uint64_t))

static uint64_t *blocks[MOST];
static unsigned count;
static atomic_uint passes;

static void *
write_all(void *which)
{
	for (uint64_t value = 0x5ec2e7;; value++) {
		for (unsigned i = (unsigned)(uintptr_t)which; i < count; i += 4)
			for (size_t w = 0; w < WORDS; w++)
				((volatile uint64_t *)blocks[i])[w] = value;
		if (value == 0x5ec2e7)
			atomic_fetch_add(&passes, 1);
	}
}

static void
vm(void)
{
	unsigned found[2] = { 0, 0 };
	pthread_t t;

	for (mach_port_t entry; count < MOST && (entry = vmm_keeper_block()) != MACH_PORT_NULL; count++) {
		mach_vm_address_t at = 0;

		if (mach_vm_map(mach_task_self(), &at, KEEPER_BLOCK, 0, VM_FLAGS_ANYWHERE, entry, 0, FALSE, VM_PROT_DEFAULT, VM_PROT_ALL, VM_INHERIT_NONE) != KERN_SUCCESS)
			_exit(1);
		blocks[count] = (uint64_t *)at;
		for (size_t w = 0; w < WORDS; w++)
			if (blocks[count][w] != 0) {
				found[1]++;
				break;
			}
	}
	found[0] = count;
	for (uintptr_t i = 0; i < 4; i++)
		pthread_create(&t, NULL, write_all, (void *)i);
	while (atomic_load(&passes) < 4)
		usleep(1000);
	if (write(STDOUT_FILENO, found, sizeof(found)) != sizeof(found))
		_exit(1);
	for (;;)
		pause();
}

int
main(int argc, char **argv)
{
	if (argc > 1 && strcmp(argv[1], "vm") == 0)
		vm();

	int rounds = argc > 1 ? atoi(argv[1]) : 10, bad = 0;
	unsigned most = 0;

	setvbuf(stdout, NULL, _IOLBF, 0);
	for (int i = 0; i < rounds; i++) {
		unsigned found[2] = { 0, 0 };
		int p[2], status;
		pid_t pid;

		if (pipe(p) != 0 || (pid = fork()) < 0)
			return 1;
		if (pid == 0) {
			dup2(p[1], STDOUT_FILENO);
			close(p[0]);
			execl(argv[0], argv[0], "vm", NULL);
			_exit(1);
		}
		close(p[1]);
		if (read(p[0], found, sizeof(found)) != sizeof(found))
			bad++;
		close(p[0]);
		kill(pid, SIGKILL);
		waitpid(pid, &status, 0);
		printf("round %d: %u blocks, %u of them not empty\n", i + 1, found[0], found[1]);
		most = found[0] > most ? found[0] : most;
		bad += found[1] != 0;
		if (i % 2 == 1)
			sleep(4);
	}
	printf("KEPT %s: %d rounds, at most %u blocks\n", bad != 0 || most == 0 ? "NOT EMPTY" : "empty each time", rounds, most);
	return bad != 0 || most == 0;
}
