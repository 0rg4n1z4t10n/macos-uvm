/* The system log calls log.c uses, for the Linux compile check. */
#pragma once

#include <stddef.h>
#include <stdint.h>
#include <sys/cdefs.h>
#include <sys/types.h>

typedef struct __asl_object_s *asl_object_t;
typedef asl_object_t aslclient;
typedef asl_object_t aslmsg;

#define ASL_TYPE_MSG 0
#define ASL_LEVEL_EMERG 0
#define ASL_LEVEL_ALERT 1
#define ASL_LEVEL_CRIT 2
#define ASL_LEVEL_ERR 3
#define ASL_LEVEL_WARNING 4
#define ASL_LEVEL_NOTICE 5
#define ASL_LEVEL_INFO 6
#define ASL_LEVEL_DEBUG 7

asl_object_t asl_open(const char *ident, const char *facility, uint32_t options);
asl_object_t asl_new(uint32_t type);
int asl_log(asl_object_t client, asl_object_t msg, int level, const char *format, ...)
    __printflike(4, 5);
void asl_close(asl_object_t client);
