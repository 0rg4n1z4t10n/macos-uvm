#pragma once
#include <stdint.h>
#include <syslog.h>
typedef void *aslclient, *aslmsg;
#define asl_open(ident, facility, options) NULL
#define asl_new(type) NULL
#define ASL_LEVEL_NOTICE LOG_NOTICE
#define asl_log(client, msg, level, ...) syslog(level, __VA_ARGS__)
