/* Which of a start's sandbox rules are taken for later VMs when a person clicks or types early. The shell line is the one that runs in the VM. */
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>
#include "../guest/rules.h"
#include "../src/rules.h"
#include "../src/take.h"
#include "../window/hand.h"

#define DIR "/tmp/uvm-test-take"
#define FRESH DIR "/uvm-rules"
#define TOUCHED DIR "/uvm-touched"

static blob kept;
static unsigned clock_s, person_at;
static struct { unsigned at; const char *name; } services[8];
static int asked;

static void write_rule(const char *name) {
    char text[64], path[128];
    size_t len;
    snprintf(text, sizeof text, "%s\nHOME=/var/root\n", name);
    rule *r = rule_make(text, NULL, 0, name, strlen(name), &len);
    if (rule_find(kept.data, kept.len, text)) return (void)free(r);
    assert(!system("mkdir -p " FRESH));
    snprintf(path, sizeof path, FRESH "/%016llx", (unsigned long long)r->key);
    FILE *f = fopen(path, "w");
    assert(f && fwrite(r, 1, len, f) == len && !fclose(f));
    free(r);
}

static void until(unsigned now) {
    for (size_t i = 0; i < sizeof services / sizeof *services; i++)
        if (services[i].name && services[i].at >= clock_s && services[i].at < now + 1) write_rule(services[i].name);
    if (person_at >= clock_s && person_at <= now) assert(!system("touch " TOUCHED));
    clock_s = now + 1;
}

static unsigned now_s;
static unsigned wait_for(unsigned s) { return until(now_s += s), 0; }

static int take(void *unused) {
    (void)unused;
    static uint8_t said[1 << 16];
    asked++;
    FILE *p = popen(TAKE_RULES(FRESH, TOUCHED), "r");
    size_t n = fread(said, 1, sizeof said, p);
    int status = WEXITSTATUS(pclose(p));
    if (status) return status;
    blob all = rules_add(kept, (blob){said, n});
    if (!all.data) return TAKE_NOTHING;
    free(kept.data), kept = all;
    return 0;
}

/* A start whose first picture comes at second 1. PERSON: when somebody clicks or types. */
static int start(unsigned person, bool in_full) {
    assert(!system("rm -rf " DIR "; mkdir -p " DIR));
    clock_s = 0, person_at = person, asked = 0;
    until(now_s = 1);
    return take_in_turns(take, NULL, in_full, wait_for);
}

static bool have(const char *name) {
    char text[64];
    snprintf(text, sizeof text, "%s\nHOME=/var/root\n", name);
    return rule_find(kept.data, kept.len, text) != NULL;
}

int main(void) {
    services[0].at = 0, services[0].name = "tccd", services[1].at = 1, services[1].name = "trustd", services[2].at = 2, services[2].name = "webkit", services[3].at = 5, services[3].name = "late";

    assert(start(2, true) == 1 && asked == 2);
    assert(have("tccd") && have("trustd") && !have("webkit") && !have("late"));
    assert(start(2, true) == 0 && !have("webkit"));

    assert(start(4, true) == 1 && have("webkit") && !have("late"));
    assert(start(99, true) == 1 && have("late"));
    size_t len = kept.len;
    assert(start(99, true) == 0 && asked == 3 && kept.len == len);
    assert(start(99, false) == 0 && asked == 1);

    free(kept.data), kept = (blob){NULL, 0};
    assert(start(0, true) == 0 && asked == 1 && !kept.len);
    assert(!system("rm -rf " DIR));

    assert(by_hand("mouse 1 0 1 10.0 20.0 0\n") && by_hand("mouse 2 0 1 10.0 20.0 0\n") && by_hand("scroll 1.0 2.0 0.0 3.0 1 0\n") && by_hand("key 0 1 0\n") && by_hand("choose 1 2\n") && by_hand("quit\n"));
    assert(!by_hand("mouse 5 0 0 10.0 20.0 0\n") && !by_hand("key 55 0 0\n") && !by_hand("raise 8\n") && !by_hand("size 1 2 3\n") && !by_hand("dock left 1\n") && !by_hand("menus\n"));
    puts("take: ok");
}
