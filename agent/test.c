/* Unit tests for timeout, sample validation and idle-ring invariants. */
#define XE_UNIT
#define XE_POLL_LIMIT 20
#include "agent.c"
#include <assert.h>
#include <string.h>
#include <stdio.h>
static long idle(unsigned long op, void *arg)
{
    assert(op == 4 && *(u32 *)arg == 23);
    return 0;
}
int main(void)
{
    struct shared ring = {0};
    struct store s = { &ring, idle, 23, 0 };
    struct args a = { .version = "ZealOS V2.03.122", .total=1024,
                      .free_kib=128, .sequence=1 };
    char major[10], minor[10], buf[21];
    assert(!strcmp(decimal(buf, UINT64_MAX), "18446744073709551615"));
    assert(!strcmp(decimal(buf, 0), "0"));
    assert(parse_version("ZealOS V3.01.99", major, minor));
    assert(!strcmp(major, "3") && !strcmp(minor, "01"));
    assert(!parse_version("ZealOS V2.03.", major, minor));
    assert(!parse_version("ZealOS V2.03.12/3", major, minor));
    assert(!parse_version("ZealOS V2222222222.03.122", major, minor));
    ring.features = 2;
    ring.error = 1;
    assert(publish(&s, &a) == BUSY && !ring.req_prod);
    ring.error = 0;
    ring.rsp_prod = 1;
    assert(publish(&s, &a) == BUSY && !ring.req_prod && !ring.rsp_cons);
    ring.rsp_prod = 0;
    assert(publish(&s, &a) == TIMEOUT && a.stage == 1);
    assert(ring.req_prod == 16 + sizeof("data/os_distro") + 6);
    assert(!memcmp(ring.req + 16, "data/os_distro\0ZealOS", ring.req_prod - 16));
    assert(publish(&s, &a) == BUSY && s.id == 1);
    puts("Guest protocol unit tests passed");
}
