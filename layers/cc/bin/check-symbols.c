/*
 * check-symbols PROGRAM LIBRARY...: the linker's stand-ins for Apple's libraries hold no symbols, so a program that asks for one that exists
 * nowhere would link all the same, and a configure script would take it for there. This looks each up in the real libraries. DTrace's are the linker's own.
 */
#include <dlfcn.h>
#include <fcntl.h>
#include <mach-o/loader.h>
#include <mach-o/nlist.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>

int main(int argc, char **argv)
{
	int fd = argc > 1 ? open(argv[1], O_RDONLY) : -1, missing = 0;
	struct stat s;
	if (fd < 0 || fstat(fd, &s))
		return 0;
	const char *file = mmap(NULL, (size_t)s.st_size, PROT_READ, MAP_PRIVATE, fd, 0);
	const struct mach_header_64 *head = (const void *)file;
	if (file == MAP_FAILED || (size_t)s.st_size < sizeof *head || head->magic != MH_MAGIC_64)
		return 0;
	for (int i = 2; i < argc; i++)
		dlopen(argv[i], RTLD_LAZY | RTLD_GLOBAL);
	const char *at = file + sizeof *head;
	for (uint32_t i = 0; i < head->ncmds; i++) {
		const struct load_command *c = (const void *)at;
		at += c->cmdsize;
		if (c->cmd != LC_SYMTAB)
			continue;
		const struct symtab_command *t = (const void *)c;
		const struct nlist_64 *symbols = (const void *)(file + t->symoff);
		for (uint32_t k = 0; k < t->nsyms; k++) {
			const struct nlist_64 *n = &symbols[k];
			int from = GET_LIBRARY_ORDINAL(n->n_desc);
			const char *name = file + t->stroff + n->n_un.n_strx;
			if ((n->n_type & N_STAB) || (n->n_type & N_TYPE) != N_UNDF || (n->n_desc & N_WEAK_REF) || (from != SELF_LIBRARY_ORDINAL && from != DYNAMIC_LOOKUP_ORDINAL))
				continue;
			if (*name == '_' && strcmp(name, "__mh_execute_header") && strncmp(name, "___dtrace_", 10) && !dlsym(RTLD_DEFAULT, name + 1)) {
				fprintf(stderr, "error: undefined symbol: %s\n", name);
				missing = 1;
			}
		}
	}
	return missing;
}
