#ifndef UVM_DNS_MSG_H
#define UVM_DNS_MSG_H

#include <stddef.h>
#include <stdint.h>

#define DNS_NAME_MAX 256  /* length-prefixed labels with the root label */
#define DNS_TEXT_MAX 1009 /* the same as text, with every byte escaped */
#define DNS_QUERY_MAX (12 + DNS_NAME_MAX + 4)

enum { T_A = 1, T_CNAME = 5, T_SOA = 6, T_PTR = 12, T_AAAA = 28, T_ANY = 255, C_IN = 1 };

/* Names are length-prefixed labels without compression, except where a message is passed too. */
int dns_name_from_text(const char *text, uint8_t name[DNS_NAME_MAX]);
void dns_name_to_text(const uint8_t *name, char text[DNS_TEXT_MAX]);
size_t dns_name_len(const uint8_t *name);
int dns_name_eq(const uint8_t *a, const uint8_t *b);
int dns_name_join(uint8_t name[DNS_NAME_MAX], const uint8_t *suffix);

/* A list of records: type, class, TTL, name length, data length (struct dns_rr), name, data. */
struct dns_records {
    uint8_t *data;
    size_t len, cap;
    uint32_t min_ttl;
};
struct dns_rr {
    uint16_t type, class;
    uint32_t ttl;
    uint16_t name_len, data_len;
    const uint8_t *name, *data;
};
int dns_records_add(struct dns_records *r, const uint8_t *name, int type, int class, uint32_t ttl,
                    const uint8_t *data, size_t len);
int dns_records_next(const uint8_t *data, size_t len, size_t *off, struct dns_rr *rr);

size_t dns_build_query(uint8_t buf[DNS_QUERY_MAX], uint16_t id, const uint8_t *name, int type, int class);

/* Whether msg is a response to exactly that query. */
int dns_is_response(const uint8_t *msg, size_t len, uint16_t id, const uint8_t *name, int type, int class);
static inline int dns_rcode(const uint8_t *msg) { return msg[3] & 15; }
static inline int dns_truncated(const uint8_t *msg) { return msg[2] & 2; }

enum dns_status {
    DNS_BROKEN = -1,
    DNS_FOUND,  /* the records asked for are there */
    DNS_NONE,   /* the server says there are none */
    DNS_FOLLOW, /* the message ends in an alias: name has to be asked next */
};
/*
 * Reads a response that passed dns_is_response. Adds the aliases and records that answer the
 * question to out and moves name along the aliases. *ttl is how long a DNS_NONE may be kept.
 */
enum dns_status dns_read_answer(const uint8_t *msg, size_t len, uint8_t name[DNS_NAME_MAX], int type,
                                int class, struct dns_records *out, uint32_t *ttl);

#endif
