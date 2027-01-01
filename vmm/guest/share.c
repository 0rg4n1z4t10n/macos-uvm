/* uvm-init share TAG FOLDER [TAG FOLDER]...: puts shared folders in their places, which it makes if they aren't there (writable.c).
 *
 * It asks mount(2) for what /sbin/mount_virtiofs asks it for. That program loads Foundation, which takes a second or two the first
 * time on GitHub's Macs; it is still there for a macOS that wants something else of mount(2). */
#include "net_iokit.h"
#include "uvm.h"

#include <errno.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/wait.h>

extern char **environ;

static bool mount_ourselves(const char *tag, const char *folder)
{
	struct {
		uint32_t magic;
		uint64_t version;
		char uuid[48];
	} args = {.magic = 0x41564653, .version = 1};
	char matching[400];
	mach_port_t service;

	if (strpbrk(tag, "&<>") || snprintf(matching, sizeof matching, "<dict><key>IOProviderClass</key><string>AppleVirtIOFS</string>"
	    "<key>IOPropertyMatch</key><dict><key>AppleVirtIOFSTag</key><string>%s</string></dict></dict>", tag) >= (int)sizeof matching)
		return false;
	return iokit_find(matching, &service) == 0 && iokit_string(service, "AppleVirtIOFSUUID", args.uuid, sizeof args.uuid) == 0 &&
	       mount("AppleVirtIOFS", folder, 0, &args) == 0;
}

static bool mount_with_apples(const char *tag, const char *folder)
{
	const char *argv[] = {"/sbin/mount_virtiofs", tag, folder, NULL};
	int status = -1;
	pid_t pid;

	if (posix_spawn(&pid, argv[0], NULL, NULL, (char **)(uintptr_t)argv, environ))
		return false;
	while (waitpid(pid, &status, 0) < 0 && errno == EINTR)
		;
	return status == 0;
}

int share_main(int argc, char **argv)
{
	int bad = argc < 3 || argc % 2 == 0;

	for (int i = 1; i + 1 < argc; i += 2) {
		int e = writable(argv[i + 1]);

		if (e)
			fprintf(stderr, "%s: %s\n", argv[i + 1], strerror(e));
		if (e || (!mount_ourselves(argv[i], argv[i + 1]) && !mount_with_apples(argv[i], argv[i + 1])))
			bad = 1;
	}
	return bad;
}
