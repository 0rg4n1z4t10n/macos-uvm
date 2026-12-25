// Disk quotas, written from macOS's manual pages.
#pragma once
#include <stdint.h>
#include <sys/types.h>

#define USRQUOTA 0
#define GRPQUOTA 1
#define Q_GETQUOTA 0x700
#define Q_QUOTASTAT 0x900
#define SUBCMDMASK 0x00ff
#define SUBCMDSHIFT 8
#define QCMD(command, type) ((command) << 8 | ((type) & 0xff))

struct dqblk { uint64_t dqb_bhardlimit, dqb_bsoftlimit, dqb_curbytes; uint32_t dqb_ihardlimit, dqb_isoftlimit, dqb_curinodes, dqb_btime, dqb_itime, dqb_id, dqb_spare[4]; };
int quotactl(const char *path, int command, int id, char *address);
