/* Test harness: runs dns_main so that the leak checker sees the exit, or fuzzes dns_msg.c. */
#include "dns_msg.h"

#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

int dns_main(int argc, char **argv);

static void stop(int sig)
{
    (void)sig;
    exit(0);
}

static uint64_t rng = 88172645463325252ull;
static uint32_t rnd(uint32_t n)
{
    rng ^= rng << 13, rng ^= rng >> 7, rng ^= rng << 17;
    return (uint32_t)(rng >> 20) % n;
}

static size_t random_rr(uint8_t *p)
{
    static const uint8_t types[] = { 1, 28, 5, 5, 5, 6, 12, 15, 33, 2, 16, 17, 26, 39 };
    size_t n = 0;
    p[n++] = 0xc0;
    p[n++] = (uint8_t)(12 + (rnd(3) ? 0 : rnd(120)));
    p[n++] = 0;
    p[n++] = types[rnd(sizeof types)];
    p[n++] = 0;
    p[n++] = 1;
    for (int i = 0; i < 4; i++)
        p[n++] = (uint8_t)rnd(3);
    size_t len = rnd(3) ? (rnd(2) ? 4 : 2) : rnd(40);
    p[n++] = 0;
    p[n++] = (uint8_t)len;
    for (size_t i = 0; i < len; i++)
        p[n++] = (uint8_t)(rnd(2) ? 0xc0 : 12 + rnd(100));
    return n;
}

static int fuzz(int rounds)
{
    static const uint8_t qname[] = "\3www\7example\3com";
    int seen[4] = { 0 };
    for (int i = 0; i < rounds; i++) {
        uint8_t msg[4096], name[DNS_NAME_MAX] = { 0 };
        char text[DNS_TEXT_MAX];
        int type = rnd(8) ? 1 : T_ANY, rrs = (int)rnd(12), answers = rnd(3) ? rrs : (int)rnd(20);
        size_t len = dns_build_query(msg, 7, qname, type, C_IN);
        msg[2] = (uint8_t)(rnd(8) ? 0x81 : 0x83);
        msg[7] = (uint8_t)answers;
        msg[9] = (uint8_t)rnd(3);
        for (int j = 0; j < rrs; j++)
            len += random_rr(msg + len);
        for (uint32_t j = rnd(3) ? 0 : rnd(6); j; j--)
            msg[2 + rnd((uint32_t)len - 2)] = (uint8_t)rnd(256);
        if (!rnd(6))
            len = rnd((uint32_t)len + 1);
        uint8_t *exact = malloc(len ? len : 1);
        memcpy(exact, msg, len);
        if (dns_is_response(exact, len, 7, qname, type, C_IN)) {
            struct dns_records out = { 0 };
            uint32_t ttl;
            memcpy(name, qname, sizeof qname);
            enum dns_status st = dns_read_answer(exact, len, name, type, C_IN, &out, &ttl);
            seen[st + 1]++;
            dns_name_to_text(name, text);
            struct dns_rr rr;
            for (size_t off = 0; dns_records_next(out.data, out.len, &off, &rr);)
                dns_name_to_text(rr.name, text);
            free(out.data);
        }
        free(exact);

        char in[400];
        size_t n = rnd(sizeof in);
        for (size_t j = 0; j < n; j++)
            in[j] = "a.\\019 b"[rnd(8)];
        in[n ? n - 1 : 0] = 0;
        char *s = strdup(in);
        if (dns_name_from_text(s, name) > 0) {
            uint8_t again[DNS_NAME_MAX];
            dns_name_to_text(name, text);
            if (strlen(text) >= sizeof text || dns_name_from_text(text, again) < 1 || !dns_name_eq(name, again))
                abort();
        }
        free(s);
    }
    printf("fuzz: broken %d, found %d, none %d, follow %d\n", seen[0], seen[1], seen[2], seen[3]);
    return 0;
}

int main(int argc, char **argv)
{
    if (argc == 3 && !strcmp(argv[1], "fuzz"))
        return fuzz(atoi(argv[2]));
    signal(SIGTERM, stop);
    return dns_main(argc, argv);
}
