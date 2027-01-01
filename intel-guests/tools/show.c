/*
 * uvm-show: tells the window server that windows may be seen. It shows nothing from its start on until the program that Apple starts first, or that shows its
 * moving start picture, says so, or 3 s are over. For recoveries that start with Terminal instead.
 */
#include <dlfcn.h>
#include <fcntl.h>
#include <stdio.h>
#include <unistd.h>

int
main(void)
{
	static const char *const library[] = { "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight",
	    "/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices" };
	static const char *const call[] = { "SLSInitialEnableOfDisplayUpdates", "CGSInitialEnableOfDisplayUpdates" };
	int console = open("/dev/console", O_WRONLY | O_NOCTTY);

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
