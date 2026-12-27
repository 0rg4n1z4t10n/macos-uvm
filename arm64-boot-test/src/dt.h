#pragma once
#include <stddef.h>
#include <stdint.h>

typedef struct dt_prop {
    char name[32];
    uint32_t len;
    int placeholder;
    uint8_t *data;
} dt_prop;

typedef struct dt_node {
    dt_prop *props;
    uint32_t nprops;
    struct dt_node **kids;
    uint32_t nkids;
} dt_node;

dt_node *dt_parse(const uint8_t *buf, size_t len);
void dt_free(dt_node *n);
size_t dt_size(const dt_node *n);
size_t dt_write(const dt_node *n, uint8_t *out);

const char *dt_name(const dt_node *n);
dt_node *dt_child(dt_node *n, const char *name);
dt_node *dt_path(dt_node *root, const char *path);
dt_node *dt_ensure(dt_node *root, const char *path);
int dt_remove_child(dt_node *n, const char *name);

dt_prop *dt_get(const dt_node *n, const char *name);
void dt_set(dt_node *n, const char *name, const void *data, uint32_t len);
void dt_set32(dt_node *n, const char *name, uint32_t v);
void dt_set64(dt_node *n, const char *name, uint64_t v);
void dt_setstr(dt_node *n, const char *name, const char *s);
void dt_setrange(dt_node *n, const char *name, uint64_t addr, uint64_t size);
int dt_remove(dt_node *n, const char *name);
int dt_remove_everywhere(dt_node *n, const char *name);

void dt_resolve_placeholders(dt_node *n);
void dt_dump_shape(const dt_node *n, int depth);
