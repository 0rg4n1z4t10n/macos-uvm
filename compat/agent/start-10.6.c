/*
 * Program start for Mac OS X 10.6 and 10.7, whose dyld doesn't know LC_MAIN.
 * Current Xcodes no longer come with crt1.o. Link with
 * -nostartfiles -Wl,-ld_classic,-no_new_main,-e,start
 */
#include <mach-o/loader.h>
#include <stdlib.h>

extern const struct mach_header_64 _mh_execute_header;
int main(int argc, char **argv, char **envp);

int NXArgc;
const char **NXArgv;
const char **environ;
const char *__progname = "uvm-agent";

__attribute__((used, section("__DATA,__program_vars"))) static struct {
	const void *mh;
	int *argc;
	const char ***argv;
	const char ***envp;
	const char **progname;
} program_vars = { &_mh_execute_header, &NXArgc, &NXArgv, &environ, &__progname };

__asm__(".text\n.globl start\n.align 4\nstart:\n"
	"	pushq $0\n	movq %rsp, %rbp\n	andq $-16, %rsp\n"
	"	movq 8(%rbp), %rdi\n	leaq 16(%rbp), %rsi\n"
	"	movl %edi, %edx\n	addl $1, %edx\n	shll $3, %edx\n	addq %rsi, %rdx\n"
	"	call _uvm_start\n	hlt\n");

__attribute__((used, noreturn)) void
uvm_start(int argc, char **argv, char **envp)
{
	NXArgc = argc;
	NXArgv = (const char **)argv;
	environ = (const char **)envp;
	exit(main(argc, argv, envp));
}
