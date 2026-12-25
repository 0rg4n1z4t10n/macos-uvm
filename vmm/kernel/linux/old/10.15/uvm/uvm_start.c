/* uvm_start.c: registers what Apple's corecrypto and pthread kexts register. XNU of this age has no startup hooks for it, but it
 * runs the kernel's constructors at the start of IOKit, before it starts the other processors and before anything asks for these. */
#include "uvm_crypto.h"

__attribute__((constructor)) static void
uvm_start(void)
{
	uvm_crypto_register();
	uvm_prng_register();
	uvm_pthread_register();
}
