/* uvm-init: process 1 of a uvm guest, and the few services of its base system. */
#include "uvm.h"

#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static const struct {
	const char *name;
	int (*run)(int, char **);
} commands[] = {
	{"init", init_main},
	{"agent", agent_main},
	{"net", net_main},
	{"dns", dns_main},
	{"disks", disks_main},
};

int main(int argc, char **argv)
{
	if (getpid() == 1)
		return init_main(argc, argv);
	const char *gate = getenv("UVM_GATE");
	if (gate) {
		char c;
		int fd = atoi(gate);
		while (read(fd, &c, 1) < 0 && errno == EINTR)
			;
		close(fd);
		unsetenv("UVM_GATE");
	}
	for (size_t i = 0; argc > 1 && i < sizeof commands / sizeof *commands; i++)
		if (!strcmp(argv[1], commands[i].name))
			return commands[i].run(argc - 1, argv + 1);
	fputs("usage: uvm-init agent|net|dns|disks [OPTION]...\n", stderr);
	return 64;
}
