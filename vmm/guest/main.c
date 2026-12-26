/* uvm-init: process 1 of a uvm guest, and the few services of its base system. */
#include "uvm.h"

#include <errno.h>
#include <fcntl.h>
#include <signal.h>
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
	{"writable", writable_main},
	{"sha256", sha256_main},
	{"share", share_main},
};

/* launchd's job for a service that still runs from before the hand-over: wait until that one ends. */
static void follow(const char *name)
{
	char path[64], text[16] = "";
	snprintf(path, sizeof path, RUN_PID, name);
	int fd = open(path, O_RDONLY);
	if (fd < 0)
		return;
	(void)!read(fd, text, sizeof text - 1);
	close(fd);
	pid_t pid = atoi(text);
	while (pid > 1 && pid != getpid() && kill(pid, 0) == 0)
		usleep(200000);
	unlink(path);
}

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
	if (argc > 2 && !strcmp(argv[1], "follow")) {
		argv++;
		argc--;
		follow(argv[1]);
	}
	for (size_t i = 0; argc > 1 && i < sizeof commands / sizeof *commands; i++)
		if (!strcmp(argv[1], commands[i].name))
			return commands[i].run(argc - 1, argv + 1);
	fputs("usage: uvm-init [follow] agent|net|dns|disks [OPTION]...\n       uvm-init writable FOLDER...\n       uvm-init sha256 FILE...\n       uvm-init share TAG FOLDER [TAG FOLDER]...\n", stderr);
	return 64;
}
