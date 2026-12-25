/*
 * uvm-session COMMAND...: runs COMMAND in a security session of its own, as every program on a started Mac has one from launchd. Without one
 * Apple's LaunchServices ends any program that registers as an app or sets its title: Firefox, WebKit, node's process.title. Needs root.
 */
#include <bsm/audit.h>
#include <errno.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

extern int getaudit_addr(struct auditinfo_addr *, int), setaudit_addr(const struct auditinfo_addr *, int);

int main(int argc, char **argv)
{
	struct auditinfo_addr a = {0};

	if (argc < 2) {
		fprintf(stderr, "usage: uvm-session COMMAND...\n");
		return 64;
	}
	if (getaudit_addr(&a, sizeof a) == 0 && a.ai_asid == 0) {
		a.ai_auid = getuid();
		a.ai_asid = AU_ASSIGN_ASID;
		a.ai_termid.at_type = AU_IPv4;
		if (setaudit_addr(&a, sizeof a))
			fprintf(stderr, "uvm-session: no session: %s\n", strerror(errno));
	}
	execvp(argv[1], argv + 1);
	fprintf(stderr, "uvm-session: %s: %s\n", argv[1], strerror(errno));
	return 127;
}
