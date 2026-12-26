/*
 * NET=user for uvm-start (included there, and built alone by ../net/test/run.sh on Linux): gvproxy as macos-uvm builds it
 * (../net/README.md), started as the user in the VM's folder, the current directory.
 */

#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>

static pid_t net_switch = -1;

/* NET=user: the VM's network card on gvproxy as macos-uvm builds it (vmm/net/README.md), started here as this user, with
 * no way to the Mac's 127.0.0.1 through 192.168.127.254 and its port API behind a token the VM never sees. Its socket
 * is net.sock in the VM's folder; UVM_NET_LOCAL=1 in the environment opens the Mac and its networks to the VM. */
int
net_switch_start(const char *here, const char *vmdir)
{
	char gv[1200], token[65], listen[1300];
	unsigned char raw[32];
	FILE *f;
	int fd;

	snprintf(gv, sizeof(gv), "%s", (getenv("UVM_GVPROXY") != NULL ? getenv("UVM_GVPROXY") : ""));
	if (*gv == '\0') {
		snprintf(gv, sizeof(gv), "%s/gvproxy", here);
		if (access(gv, X_OK) != 0)
			snprintf(gv, sizeof(gv), "%s/../net/build/gvproxy", here);
	}
	if (access(gv, X_OK) != 0) {
		fprintf(stderr, "uvm-start: NET=user needs gvproxy (%s)\n", gv);
		return (-1);
	}
	if ((fd = open("/dev/urandom", O_RDONLY)) < 0 || read(fd, raw, sizeof(raw)) != (ssize_t)sizeof(raw))
		return (-1);
	close(fd);
	for (size_t i = 0; i < sizeof(raw); i++)
		snprintf(token + 2 * i, 3, "%02x", raw[i]);
	unlink("net.sock");
	unlink("net.sock.vm");
	if ((fd = open("net.token", O_WRONLY | O_CREAT | O_TRUNC, 0600)) < 0 || write(fd, token, 64) != 64)
		return (-1);
	close(fd);
	if ((f = fopen("net.yaml", "w")) == NULL)
		return (-1);
	fprintf(f, "stack:\n  nat:\n    192.168.127.254: 192.0.2.1\napi-token-file: %s/net.token\n", vmdir);
	fclose(f);
	snprintf(listen, sizeof(listen), "unixgram://%s/net.sock", vmdir);
	if ((net_switch = fork()) < 0)
		return (-1);
	if (net_switch == 0) {
		if ((fd = open("net.log", O_WRONLY | O_CREAT | O_TRUNC, 0644)) >= 0) {
			dup2(fd, 1);
			dup2(fd, 2);
		}
		execl(gv, gv, "-config", "net.yaml", "-listen-vfkit", listen, (char *)NULL);
		_exit(127);
	}
	return (0);
}

/* Waits up to 5 s for gvproxy's socket, which the VMM connects to as it sets up the card. */
int
net_switch_ready(void)
{
	struct stat st;

	for (int i = 0; i < 500; i++) {
		if (stat("net.sock", &st) == 0 && S_ISSOCK(st.st_mode))
			return (0);
		if (waitpid(net_switch, NULL, WNOHANG) == net_switch)
			break;
		usleep(10000);
	}
	fprintf(stderr, "uvm-start: gvproxy didn't start (net.log)\n");
	return (-1);
}

void
net_switch_stop(void)
{
	if (net_switch > 0) {
		kill(net_switch, SIGTERM);
		waitpid(net_switch, NULL, 0);
		net_switch = -1;
	}
}

