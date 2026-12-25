// Internet passwords in the Keychain (system.m). Each answers with Security's status, 0 for success.
#pragma once
#include <stddef.h>

int uvm_keychain_add(const char *server, const char *label, const char *account, const void *secret, size_t size);
int uvm_keychain_find(const char *server, const char *label, char **account, void **secret, size_t *size); // free both
int uvm_keychain_delete(const char *server, const char *label);
