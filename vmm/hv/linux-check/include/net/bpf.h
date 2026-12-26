/* The packet filter interface the guest's DHCP client uses, for the Linux compile check. */
#pragma once

#include <stdint.h>
#include <sys/types.h>
#include <sys/ioctl.h>
#include <sys/time.h>

#define DLT_EN10MB 1

struct bpf_insn {
	unsigned short code;
	unsigned char jt;
	unsigned char jf;
	uint32_t k;
};

struct bpf_program {
	unsigned int bf_len;
	struct bpf_insn *bf_insns;
};

struct bpf_hdr {
	struct timeval32 bh_tstamp;
	uint32_t bh_caplen;
	uint32_t bh_datalen;
	unsigned short bh_hdrlen;
};

#define BIOCGBLEN _IOR('B', 102, unsigned int)
#define BIOCSBLEN _IOWR('B', 102, unsigned int)
#define BIOCSETF _IOW('B', 103, struct bpf_program)
#define BIOCGDLT _IOR('B', 106, unsigned int)
#define BIOCSETIF _IOW('B', 108, struct ifreq)
#define BIOCIMMEDIATE _IOW('B', 112, unsigned int)
#define BIOCSHDRCMPLT _IOW('B', 117, unsigned int)
#define BIOCSSEESENT _IOW('B', 119, unsigned int)
