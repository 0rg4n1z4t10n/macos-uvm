/*
 * uvm-show: tells the window server that windows may be seen. It shows nothing from its start on until the program that Apple starts first, or that shows its
 * moving start picture, says so, or 3 s are over. For recoveries that start with Terminal instead.
 * uvm-show keychain: makes root's login keychain the one that programs find, as Apple's macOS Utilities does by the same call before it opens Safari.
 */
#include <dlfcn.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

static int
keychain(int console)
{
	void *from = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_LAZY);
	int32_t (*login)(uint32_t, const void *, uint32_t, const void *) = from != NULL ? (int32_t (*)(uint32_t, const void *, uint32_t, const void *))dlsym(from, "SecKeychainLogin") : NULL;
	int32_t result = login != NULL ? login(4, "root", 0, "") : -1;

	dprintf(console, "uvm-show: keychain %d\n", result);
	return (result != 0);
}

int
main(int argc, char **argv)
{
	static const char *const library[] = { "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight",
	    "/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices" };
	static const char *const call[] = { "SLSInitialEnableOfDisplayUpdates", "CGSInitialEnableOfDisplayUpdates" };
	int console = open("/dev/console", O_WRONLY | O_NOCTTY);

	if (argc > 1 && strcmp(argv[1], "keychain") == 0)
		return (keychain(console));
	for (unsigned i = 0; i < 2; i++) {
		void *from = dlopen(library[i], RTLD_LAZY);
		void (*show)(void) = from != NULL ? (void (*)(void))dlsym(from, call[i]) : NULL;
		if (show != NULL) {
			show();
			dprintf(console, "uvm-show: done\n");
			return (0);
		}
	}
	dprintf(console, "uvm-show: no such call\n");
	return (1);
}
