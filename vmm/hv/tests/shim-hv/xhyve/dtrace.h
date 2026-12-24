#pragma once
/* Probes that only a Mac's dtrace makes. */
#define HYPERKIT_VMX_INJECT_VIRQ(...) ((void)0)
#define HYPERKIT_VMX_WRITE_MSR(...) ((void)0)
#define HYPERKIT_VMX_READ_MSR(...) ((void)0)
#define HYPERKIT_VMX_EXIT(...) ((void)0)
#define HYPERKIT_VMX_EPT_FAULT(...) ((void)0)
