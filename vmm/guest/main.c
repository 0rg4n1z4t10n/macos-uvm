/* uvm-init: process 1 of a uvm guest, and the few services of its base system. */
#include "uvm.h"

#include <stdio.h>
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
	for (size_t i = 0; argc > 1 && i < sizeof commands / sizeof *commands; i++)
		if (!strcmp(argv[1], commands[i].name))
			return commands[i].run(argc - 1, argv + 1);
	fputs("usage: uvm-init agent|net|dns|disks [OPTION]...\n", stderr);
	return 64;
}
