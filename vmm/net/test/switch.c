/* switch VMDIR: uvm-start's own start of gvproxy (../../tools/net_switch.c) in VMDIR, for run.sh: prints "ready" once its
 * socket is there, then keeps it until stdin closes. UVM_GVPROXY names gvproxy. */
#include <stdio.h>
#include <unistd.h>
#include "../../tools/net_switch.c"

int main(int argc, char **argv)
{
	char c;

	if (argc != 2 || chdir(argv[1]) != 0)
		return 64;
	if (net_switch_start(".", argv[1]) != 0 || net_switch_ready() != 0)
		return 16;
	printf("ready\n");
	fflush(stdout);
	while (read(0, &c, 1) > 0)
		;
	net_switch_stop();
	return 0;
}
