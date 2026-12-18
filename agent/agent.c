/* Zealous, a freestanding ZealOS guest publisher for x86-64 Xen HVM.
 * Interface references and operating assumptions are in README.md.
 * One synchronous client owns this guest's XenStore ring. No xenbus drivers.
 */
#include <stdint.h>
#include <stddef.h>

typedef uint32_t u32;
typedef uint64_t u64;
typedef unsigned char byte;

enum { XS_READ = 2, XS_WRITE = 11, XS_ERROR = 16, RING = 1024 };
enum { OK, NO_XEN, BAD_PAGE, NO_STORE, BAD_MAPPING, BUSY, NOTIFY,
       TIMEOUT, PROTOCOL, REJECTED, MISMATCH, BAD_SAMPLE };
struct args {
    const char *version;
    u64 total, free_kib;
    byte *page;
    uintptr_t alias;
    u64 sequence, stage;
};
struct shared {
    byte req[RING], rsp[RING];
    u32 req_cons, req_prod, rsp_cons, rsp_prod, features, connection, error;
};
struct message {
    u32 op, id, tx, length;
    byte body[128];
};
typedef long (*hypercall)(unsigned long, void *);
struct store {
    volatile struct shared *ring;
    hypercall event;
    u32 port, id;
};
_Static_assert(sizeof(struct args) == 56 && offsetof(struct message, body) == 16,
               "wrong ABI");
_Static_assert(offsetof(struct shared, req_cons) == 2048 &&
               offsetof(struct shared, connection) == 2068, "wrong ring layout");

#ifndef XE_POLL_LIMIT
#define XE_POLL_LIMIT 32000000u
#endif

static int notify(struct store *s)
{
    u32 port = s->port;
    return s->event(4, &port) ? NOTIFY : OK; /* EVTCHNOP_send */
}

static int connected(volatile struct shared *r)
{
    return !r->connection && !((r->features & 2) && r->error);
}

/* Request and response fit in an empty ring. Refuse leftover frames instead
 * of resetting indexes, stealing someone else's reply or forcing reconnect.
 * On x86, acquire/release plus the hypercall boundary order the two rings.
 */
static int exchange(struct store *s, u32 op, const char *key, const char *value)
{
    struct message m;
    volatile struct shared *r = s->ring;
    u32 out = r->req_prod, in = r->rsp_cons, n = 0;
    if (!connected(r) || __atomic_load_n(&r->req_cons, __ATOMIC_ACQUIRE) != out ||
        __atomic_load_n(&r->rsp_prod, __ATOMIC_ACQUIRE) != in)
        return BUSY;
    do {
        if (n == sizeof m.body) return BAD_SAMPLE;
        m.body[n++] = *key;
    } while (*key++);
    if (op == XS_WRITE)
        for (u32 i = 0; value[i]; ++i) {
            if (n == sizeof m.body) return BAD_SAMPLE;
            m.body[n++] = value[i];
        }
    m.op = op;
    m.id = ++s->id;
    m.tx = 0;
    m.length = n;
    for (u32 i = 0; i < 16 + n; ++i)
        r->req[(out + i) & (RING - 1)] = ((byte *)&m)[i];
    __atomic_store_n(&r->req_prod, out + 16 + n, __ATOMIC_RELEASE);
    if (notify(s)) return NOTIFY;

    /* Wait for a complete, bounded frame. rsp_prod can advance in parts. */
    for (u32 left = XE_POLL_LIMIT; left; --left) {
        u32 available = __atomic_load_n(&r->rsp_prod, __ATOMIC_ACQUIRE) - in;
        if (!connected(r) || available > RING) return PROTOCOL;
        if (available >= 16) {
            for (u32 i = 0; i < 16; ++i)
                ((byte *)&m)[i] = r->rsp[(in + i) & (RING - 1)];
            if (m.id != s->id || m.tx || m.length > sizeof m.body ||
                (m.op != op && m.op != XS_ERROR)) return PROTOCOL;
            if (available >= 16 + m.length) {
                if (available != 16 + m.length) return PROTOCOL;
                for (u32 i = 0; i < m.length; ++i)
                    m.body[i] = r->rsp[(in + 16 + i) & (RING - 1)];
                __atomic_store_n(&r->rsp_cons, in + available, __ATOMIC_RELEASE);
                if (notify(s)) return NOTIFY;
                if (m.op == XS_ERROR) return REJECTED;
                if (op == XS_WRITE)
                    return m.length == 3 && m.body[0] == 'O' && m.body[1] == 'K'
                        && !m.body[2] ? OK : PROTOCOL;
                for (u32 i = 0; i < m.length; ++i)
                    if (!value[i] || m.body[i] != (byte)value[i]) return MISMATCH;
                return value[m.length] ? MISMATCH : OK;
            }
        }
        __asm__ volatile("pause");
    }
    return TIMEOUT;
}

static char *decimal(char buf[21], u64 number)
{
    char *end = buf + 20;
    *end = 0;
    do {
        *--end = '0' + number % 10;
    } while ((number /= 10));
    return end;
}

/* Accept the running kernel's complete "ZealOS V<major>.<minor>.<build>". */
static int parse_version(const char *v, char *major, char *minor)
{
    for (unsigned i = 0; i < 8; ++i)
        if (v[i] != "ZealOS V"[i]) return 0;
    v += 8;
    for (unsigned part = 0; part < 3; ++part) {
        unsigned n = 0;
        char *dst = part ? minor : major;
        while (*v >= '0' && *v <= '9') {
            if (n >= 9) return 0;
            if (part < 2) dst[n] = *v;
            ++n;
            ++v;
        }
        if (!n) return 0;
        if (part == 2) return !*v;
        dst[n] = 0;
        if (*v++ != '.') return 0;
    }
    return 0;
}

static int publish(struct store *s, struct args *a)
{
    char major[10], minor[10], buf[21];
    if (!a->version || !parse_version(a->version, major, minor) ||
        !a->sequence || !a->total || a->free_kib > a->total) return BAD_SAMPLE;
    int rc;
#define STEP(num, op, key, val) do { a->stage = num; \
    rc = exchange(s, op, "data/" key, val); if (rc) return rc; } while (0)
    if (a->sequence == 1) {
        STEP(1, XS_WRITE, "os_distro", "ZealOS");
        STEP(2, XS_WRITE, "os_name", a->version);
        STEP(3, XS_WRITE, "os_majorver", major);
        STEP(4, XS_WRITE, "os_minorver", minor);
        STEP(5, XS_WRITE, "os_uname", a->version + 8);
        STEP(6, XS_WRITE, "meminfo_total", decimal(buf, a->total));
        STEP(7, XS_READ, "os_name", a->version);
    }
    STEP(8, XS_WRITE, "meminfo_free", decimal(buf, a->free_kib));
    if (a->sequence == 1)
        STEP(9, XS_WRITE, "service/zealous/version", "0.1.0");
    char *heartbeat = decimal(buf, a->sequence);
    STEP(10, XS_WRITE, "service/zealous/heartbeat", heartbeat);
    STEP(11, XS_READ, "service/zealous/heartbeat", heartbeat);
#undef STEP
    a->stage = 0;
    return OK;
}

#ifndef XE_UNIT
#include <cpuid.h>
static int xen_page(byte *page)
{
    u32 a, b, c, d;
    for (u32 leaf = 0x40000000; leaf <= 0x40000100; leaf += 0x100) {
        __cpuid_count(leaf, 0, a, b, c, d);
        if (a < leaf + 2 || b != 0x566e6558 || c != 0x65584d4d ||
            d != 0x4d4d566e) continue;
        __cpuid_count(leaf + 2, 0, a, b, c, d);
        uintptr_t p = (uintptr_t)page;
        if (!a || b < 0x40000000 || b >= 0x40010000 ||
            !p || (p & 4095)) return BAD_PAGE;
        /* Xen populates our private transfer page. ZealOS maps RAM 1:1. */
        __asm__ volatile("wrmsr" :: "c"(b), "a"((u32)p), "d"((u32)(p >> 32))
                         : "memory");
        if (!page[32 * 32] || !page[34 * 32]) return BAD_PAGE;
        return OK;
    }
    return NO_XEN;
}

static int parameter(byte *page, u32 index, u64 *result)
{
    struct { uint16_t domid, pad; u32 index; u64 value; }
        arg = { 0x7ff0, 0, index, 0 }; /* DOMID_SELF */
    hypercall hvm_op = (hypercall)(page + 34 * 32);
    if (hvm_op(1, &arg)) return NO_STORE; /* HVMOP_get_param */
    *result = arg.value;
    return OK;
}

long xe_sample(struct args *a)
{
    u64 pfn, port;
    a->stage = 0;
    int rc = xen_page(a->page);
    if (rc) return rc;
    if (parameter(a->page, 1, &pfn) || parameter(a->page, 2, &port) ||
        !port || port > UINT32_MAX) return NO_STORE;
    /* The guest maps the low 4 GiB, including special HVM PFNs. Fail
     * closed for a different layout or a page beyond the supported range. */
    if (!pfn || pfn >= (1u << 20) || a->alias < (1ull << 32) ||
        (pfn << 12) == (uintptr_t)a->page) return BAD_MAPPING;
    struct store s = { (void *)(uintptr_t)(pfn << 12),
        (hypercall)(a->page + 32 * 32), (u32)port, 0x5a000000u };
    return publish(&s, a);
}
#endif
