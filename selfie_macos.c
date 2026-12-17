/* selfie for macOS on arm64.
 *
 * The Linux version of selfie dumps the whole address space as an ELF
 * executable that the kernel can load back.  That cannot work on macOS:
 * there are no static executables, libSystem lives in the dyld shared
 * cache whose address changes at every boot, and the kernel, dyld and
 * libSystem keep per-process state (Mach ports, random tokens, ...) that
 * cannot be written back from user space.
 *
 * Instead, a snapshot here only contains the memory that belongs to the
 * program itself, and it is restored into a fresh run of the *same*
 * executable, whose libSystem has been initialised normally:
 *
 *   - the __data, __bss and __common sections of the main executable,
 *   - the thread-local variables of the main executable (main thread),
 *   - a private "zone" of virtual memory at a fixed address.  All malloc()
 *     and anonymous mmap() calls made by code of the main executable are
 *     served from the zone, and the C stack the program runs on (see
 *     main() below) is in the zone too,
 *   - the callee-saved registers, the signal state and the working
 *     directory.
 *
 * For the code and data addresses to match, the main executable runs with
 * ASLR disabled (main() re-executes itself if necessary), so it is always
 * loaded at the same address.  Pointers from this memory into libSystem are
 * not expected, except for the initialised pointers in __data which are
 * merged with their fresh values (see restoresect()).  All C code that
 * stores state in the snapshot must therefore be statically linked in the
 * main executable: dylibs loaded with dlopen() are not restored.
 *
 * The program must be single-threaded when the snapshot is taken.
 */

#define _DARWIN_C_SOURCE

#include <crt_externs.h>
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <malloc/malloc.h>
#include <signal.h>
#include <sched.h>
#include <spawn.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>

#include "selfie.h"

#ifndef __aarch64__
#error "selfie_macos.c supports arm64 only"
#endif

#ifndef _POSIX_SPAWN_DISABLE_ASLR
#define _POSIX_SPAWN_DISABLE_ASLR 0x0100
#endif

#define ZONEBASE  0x280000000000ULL
#define ZONELIMIT 0x380000000000ULL
#define PAGE      0x4000ULL
#define STACKSZ   (16ULL << 20)
#define MAGIC     "SELFIEM1"
#define VERSION   1

/* variables in this section survive restores: they always
 * describe the current process */
#define KEEP __attribute__((section("__DATA,__selfie_keep")))

extern void *__mmap(void *, size_t, int, int, int, off_t);
extern const void *_dyld_get_shared_cache_range(size_t *);
extern uintptr_t __stack_chk_guard;

typedef struct {
	uint64_t x[12];    /* x19 to x30 */
	uint64_t sp;
	uint64_t d[8];     /* d8 to d15 */
} Ctx;

int selfie_ctx_save(Ctx *);
void selfie_ctx_load(Ctx *) __attribute__((noreturn));
void selfie_call_on_stack(void *sp, void (*fn)(void *), void *arg)
	__attribute__((noreturn));

__asm__(
	".text\n"
	".p2align 2\n"
	".globl _selfie_ctx_save\n"
	"_selfie_ctx_save:\n"
	"	stp x19, x20, [x0, #0]\n"
	"	stp x21, x22, [x0, #16]\n"
	"	stp x23, x24, [x0, #32]\n"
	"	stp x25, x26, [x0, #48]\n"
	"	stp x27, x28, [x0, #64]\n"
	"	stp x29, x30, [x0, #80]\n"
	"	mov x1, sp\n"
	"	str x1, [x0, #96]\n"
	"	stp d8, d9, [x0, #104]\n"
	"	stp d10, d11, [x0, #120]\n"
	"	stp d12, d13, [x0, #136]\n"
	"	stp d14, d15, [x0, #152]\n"
	"	mov x0, #0\n"
	"	ret\n"
	".globl _selfie_ctx_load\n"
	"_selfie_ctx_load:\n"
	"	ldp x19, x20, [x0, #0]\n"
	"	ldp x21, x22, [x0, #16]\n"
	"	ldp x23, x24, [x0, #32]\n"
	"	ldp x25, x26, [x0, #48]\n"
	"	ldp x27, x28, [x0, #64]\n"
	"	ldp x29, x30, [x0, #80]\n"
	"	ldr x1, [x0, #96]\n"
	"	mov sp, x1\n"
	"	ldp d8, d9, [x0, #104]\n"
	"	ldp d10, d11, [x0, #120]\n"
	"	ldp d12, d13, [x0, #136]\n"
	"	ldp d14, d15, [x0, #152]\n"
	"	mov x0, #1\n"
	"	ret\n"
	".globl _selfie_call_on_stack\n"
	"_selfie_call_on_stack:\n"
	"	mov sp, x0\n"
	"	mov x29, #0\n"
	"	mov x30, #0\n"
	"	mov x0, x2\n"
	"	blr x1\n"
	"	brk #1\n"
);

/* ------------------------------------------------------------------ */
/* the zone */

static uint64_t zonenext;          /* restored with __bss */
static volatile int zonelock;

static void
lock(volatile int *l)
{
	while (__atomic_test_and_set(l, __ATOMIC_ACQUIRE))
		sched_yield();
}

static void
unlock(volatile int *l)
{
	__atomic_clear(l, __ATOMIC_RELEASE);
}

static int
inzone(const void *p)
{
	return (uint64_t)p >= ZONEBASE && (uint64_t)p < ZONELIMIT;
}

static void *
zonemap(size_t len, int prot, int flags)
{
	uint64_t addr, sz;
	void *p;
	int try;

	sz = (len + PAGE-1) & ~(PAGE-1);
	lock(&zonelock);
	if (zonenext == 0)
		zonenext = ZONEBASE;
	for (try = 0; try < 16; try++) {
		addr = zonenext;
		if (addr + sz > ZONELIMIT || addr + sz < addr)
			break;
		zonenext += sz;
		p = __mmap((void *)addr, len, prot, flags & ~MAP_FIXED, -1, 0);
		if (p == MAP_FAILED) {
			unlock(&zonelock);
			return MAP_FAILED;
		}
		if (p == (void *)addr) {
			unlock(&zonelock);
			return p;
		}
		/* the kernel did not honour the hint, the range
		 * is used by someone else; skip it */
		munmap(p, len);
	}
	unlock(&zonelock);
	errno = ENOMEM;
	return MAP_FAILED;
}

/* Overrides mmap() for the code of the main executable
 * (two-level namespaces keep other images unaffected). */
void *
mmap(void *addr, size_t len, int prot, int flags, int fd, off_t off)
{
	if (addr == NULL && (flags & MAP_ANON) && !(flags & MAP_FIXED))
		return zonemap(len, prot, flags);
	return __mmap(addr, len, prot, flags, fd, off);
}

/* ------------------------------------------------------------------ */
/* dlopen: libraries loaded at run time would be missing in a
 * restored process.  OCaml stub libraries that are also linked
 * statically (listed by the program in selfie_static_dlls) are
 * redirected to the main program, where dlsym() finds the same
 * primitives. */

__attribute__((weak)) const char *const selfie_static_dlls[] = {NULL};

void *
dlopen(const char *path, int mode)
{
	void *(*sysdlopen)(const char *, int);
	const char *base;
	int i;

	sysdlopen = (void *(*)(const char *, int))dlsym(RTLD_NEXT, "dlopen");
	if (path && !getenv("SELFIE_DISABLE")) {
		base = strrchr(path, '/');
		base = base ? base + 1 : path;
		for (i = 0; selfie_static_dlls[i]; i++)
			if (strcmp(base, selfie_static_dlls[i]) == 0)
				return sysdlopen(NULL, mode);
	}
	return sysdlopen(path, mode);
}

/* ------------------------------------------------------------------ */
/* malloc: segregated free lists in the zone, large blocks mmap'ed */

enum {
	Msmall = 0x5e1f0001,
	Mlarge = 0x5e1f0002,
	Malign = 0x5e1f0003,
	Mfree  = 0x5e1f00ff,
	Nclass = 64 + 8*4,
	Large  = 256 << 10,
	Chunk  = 8 << 20,
};

typedef struct {
	uint32_t magic;
	uint32_t cls;
	uint64_t size;  /* usable size, mapping size, or offset (Malign) */
} Hdr;

typedef struct Free Free;
struct Free {
	Free *next;
};

static Free *freelist[Nclass];
static char *chunkcur, *chunkend;
static volatile int malloclock;

static int
classof(size_t n, size_t *sz)
{
	size_t base, step, idx;
	int k;

	if (n == 0)
		n = 1;
	if (n <= 1024) {
		*sz = (n + 15) & ~(size_t)15;
		return (int)(*sz / 16) - 1;
	}
	k = 63 - __builtin_clzll(n - 1);  /* 2^k < n <= 2^(k+1) */
	base = (size_t)1 << k;
	step = base / 4;
	idx = (n - base + step - 1) / step;  /* 1..4 */
	*sz = base + idx * step;
	return 64 + (k - 10) * 4 + (int)(idx - 1);
}

static size_t
syssize(const void *p)
{
	malloc_zone_t *z;

	z = malloc_zone_from_ptr(p);
	return z ? z->size(z, p) : 0;
}

void *
malloc(size_t n)
{
	size_t sz, tot;
	Hdr *h;
	Free *f;
	int c;

	if (n >= Large) {
		tot = (n + sizeof(Hdr) + PAGE-1) & ~(PAGE-1);
		if (tot < n) {
			errno = ENOMEM;
			return NULL;
		}
		h = zonemap(tot, PROT_READ|PROT_WRITE, MAP_ANON|MAP_PRIVATE);
		if (h == MAP_FAILED) {
			errno = ENOMEM;
			return NULL;
		}
		h->magic = Mlarge;
		h->cls = 0;
		h->size = tot;
		return h + 1;
	}
	c = classof(n, &sz);
	lock(&malloclock);
	f = freelist[c];
	if (f) {
		freelist[c] = f->next;
		h = (Hdr *)f - 1;
	} else {
		if (chunkend - chunkcur < (ptrdiff_t)(sz + sizeof(Hdr))) {
			void *p = zonemap(Chunk, PROT_READ|PROT_WRITE,
				MAP_ANON|MAP_PRIVATE);
			if (p == MAP_FAILED) {
				unlock(&malloclock);
				errno = ENOMEM;
				return NULL;
			}
			chunkcur = p;
			chunkend = chunkcur + Chunk;
		}
		h = (Hdr *)chunkcur;
		chunkcur += sz + sizeof(Hdr);
	}
	unlock(&malloclock);
	h->magic = Msmall;
	h->cls = c;
	h->size = sz;
	return h + 1;
}

static Hdr *
hdrof(void *p)
{
	Hdr *h;

	h = (Hdr *)p - 1;
	if (h->magic == Malign)
		h = (Hdr *)((char *)p - h->size) - 1;
	return h;
}

void
free(void *p)
{
	Free *f;
	Hdr *h;

	if (p == NULL)
		return;
	if (!inzone(p)) {
		malloc_zone_t *z = malloc_zone_from_ptr(p);
		if (z)
			malloc_zone_free(z, p);
		return;
	}
	h = hdrof(p);
	switch (h->magic) {
	case Mlarge:
		h->magic = Mfree;
		munmap(h, h->size);
		return;
	case Msmall:
		h->magic = Mfree;
		f = (Free *)(h + 1);
		lock(&malloclock);
		f->next = freelist[h->cls];
		freelist[h->cls] = f;
		unlock(&malloclock);
		return;
	default:
		fprintf(stderr, "selfie: free(%p): bad pointer\n", p);
		abort();
	}
}

size_t
malloc_size(const void *p)
{
	Hdr *h;

	if (p == NULL)
		return 0;
	if (!inzone(p))
		return syssize(p);
	h = hdrof((void *)p);
	if (h->magic == Mlarge)
		return h->size - sizeof(Hdr) - ((char *)p - (char *)(h + 1));
	return h->size - ((char *)p - (char *)(h + 1));
}

void *
calloc(size_t n, size_t sz)
{
	void *p;

	if (sz && n > SIZE_MAX / sz) {
		errno = ENOMEM;
		return NULL;
	}
	p = malloc(n * sz);
	if (p)
		memset(p, 0, n * sz);
	return p;
}

void *
realloc(void *p, size_t n)
{
	size_t old;
	void *q;

	if (p == NULL)
		return malloc(n);
	old = malloc_size(p);
	if (inzone(p) && n <= old && (n >= Large || old - n < 4096))
		return p;
	q = malloc(n);
	if (q == NULL)
		return NULL;
	memcpy(q, p, old < n ? old : n);
	free(p);
	return q;
}

void *
reallocf(void *p, size_t n)
{
	void *q;

	q = realloc(p, n);
	if (q == NULL && n != 0)
		free(p);
	return q;
}

int
posix_memalign(void **res, size_t align, size_t n)
{
	char *p, *a;
	Hdr *h;

	if (align < sizeof(void *) || (align & (align - 1)))
		return EINVAL;
	if (align <= 16) {
		*res = malloc(n);
		return *res ? 0 : ENOMEM;
	}
	if (n > SIZE_MAX - align - sizeof(Hdr))
		return ENOMEM;
	p = malloc(n + align + sizeof(Hdr));
	if (p == NULL)
		return ENOMEM;
	a = (char *)(((uintptr_t)p + sizeof(Hdr) + align - 1) & ~(align - 1));
	h = (Hdr *)a - 1;
	h->magic = Malign;
	h->cls = 0;
	h->size = a - p;
	*res = a;
	return 0;
}

void *
aligned_alloc(size_t align, size_t n)
{
	void *p;

	if (posix_memalign(&p, align < sizeof(void *) ? sizeof(void *) : align, n))
		return NULL;
	return p;
}

void *
valloc(size_t n)
{
	return aligned_alloc(PAGE, n);
}

/* ------------------------------------------------------------------ */
/* main executable layout */

typedef struct {
	char *addr;
	uint64_t size;
	int merge;     /* __data: merge with the fresh contents */
} Sect;

enum { Maxsect = 8 };

KEEP static int started;           /* main() of this file ran */
KEEP static Sect sects[Maxsect];
KEEP static int nsect;
KEEP static char *initdata;        /* __data right after dyld fixups */
KEEP static uint64_t initdatasz;
KEEP static uint32_t nimages;      /* dyld images at startup */
KEEP static char errbuf[256];

static const struct mach_header_64 *
exehdr(void)
{
	return (const struct mach_header_64 *)_dyld_get_image_header(0);
}

static void
findsects(void)
{
	const struct mach_header_64 *h;
	const struct load_command *lc;
	const struct segment_command_64 *seg;
	const struct section_64 *s;
	intptr_t slide;
	uint32_t i, j;

	h = exehdr();
	slide = _dyld_get_image_vmaddr_slide(0);
	nsect = 0;
	lc = (const struct load_command *)(h + 1);
	for (i = 0; i < h->ncmds; i++) {
		if (lc->cmd == LC_SEGMENT_64) {
			seg = (const struct segment_command_64 *)lc;
			s = (const struct section_64 *)(seg + 1);
			for (j = 0; j < seg->nsects; j++, s++) {
				if (strncmp(s->segname, "__DATA", 16) != 0)
					continue;
				if (strncmp(s->sectname, "__data", 16) != 0
				&& strncmp(s->sectname, "__bss", 16) != 0
				&& strncmp(s->sectname, "__common", 16) != 0)
					continue;
				if (nsect == Maxsect || s->size == 0)
					continue;
				sects[nsect].addr = (char *)(s->addr + slide);
				sects[nsect].size = s->size;
				sects[nsect].merge =
					strncmp(s->sectname, "__data", 16) == 0;
				nsect++;
			}
		}
		lc = (const struct load_command *)((const char *)lc + lc->cmdsize);
	}
}

static const struct section_64 *
findsect(const char *seg, const char *sect)
{
	const struct mach_header_64 *h;
	const struct load_command *lc;
	const struct segment_command_64 *sg;
	const struct section_64 *s;
	uint32_t i, j;

	h = exehdr();
	lc = (const struct load_command *)(h + 1);
	for (i = 0; i < h->ncmds; i++) {
		if (lc->cmd == LC_SEGMENT_64) {
			sg = (const struct segment_command_64 *)lc;
			s = (const struct section_64 *)(sg + 1);
			for (j = 0; j < sg->nsects; j++, s++)
				if (strncmp(s->segname, seg, 16) == 0
				&& strncmp(s->sectname, sect, 16) == 0)
					return s;
		}
		lc = (const struct load_command *)((const char *)lc + lc->cmdsize);
	}
	return NULL;
}

static int
exeuuid(uint8_t uuid[16])
{
	const struct mach_header_64 *h;
	const struct load_command *lc;
	uint32_t i;

	h = exehdr();
	lc = (const struct load_command *)(h + 1);
	for (i = 0; i < h->ncmds; i++) {
		if (lc->cmd == LC_UUID) {
			memcpy(uuid, ((const struct uuid_command *)lc)->uuid, 16);
			return 0;
		}
		lc = (const struct load_command *)((const char *)lc + lc->cmdsize);
	}
	memset(uuid, 0, 16);
	return -1;
}

/* thread-local variables of the main executable, for the
 * calling thread */
typedef struct {
	void *(*thunk)(void *);
	unsigned long key;
	unsigned long offset;
} Tlv;

static uint64_t *tsd(void);

static char *
tlvblock(uint64_t *size)
{
	const struct section_64 *vars, *data, *bss;
	intptr_t slide;
	char *base, *a;
	uint64_t off, i, n;
	int enc;
	Tlv *t;

	*size = 0;
	vars = findsect("__DATA", "__thread_vars");
	if (vars == NULL || vars->size < sizeof(Tlv))
		return NULL;
	data = findsect("__DATA", "__thread_data");
	bss = findsect("__DATA", "__thread_bss");
	*size = (data ? data->size : 0) + (bss ? bss->size : 0);
	if (data && bss && bss->addr > data->addr)
		*size = bss->addr + bss->size - data->addr;
	slide = _dyld_get_image_vmaddr_slide(0);
	t = (Tlv *)(vars->addr + slide);
	n = vars->size / sizeof(Tlv);
	/* the offset of a variable in the block is in the offset
	 * field, or in the upper half of the key field with recent
	 * linkers; pick the encoding that is consistent */
	for (enc = 0; enc < 2; enc++) {
		off = enc ? t[0].key >> 32 : t[0].offset;
		if (off >= *size)
			continue;
		base = (char *)t[0].thunk(&t[0]) - off;
		for (i = 0; i < n; i++) {
			off = enc ? t[i].key >> 32 : t[i].offset;
			a = t[i].thunk(&t[i]);
			if (off >= *size || a != base + off)
				break;
		}
		if (i == n)
			return base;
	}
	*size = 0;
	return (char *)-1;
}

/* dyld keeps the address of the block in the TSD slot of the
 * image's pthread key */
static uint64_t
tlvkey(void)
{
	const struct section_64 *vars;
	Tlv *t;

	vars = findsect("__DATA", "__thread_vars");
	t = (Tlv *)(vars->addr + _dyld_get_image_vmaddr_slide(0));
	return t->key & 0xffffffff;
}

/* Compiled code caches addresses of thread-local variables
 * (e.g. in stack frames), so the block of the main thread must
 * be at the same address after a restore: move it to the zone.
 * Returns 0 if the block is (now) at base. */
static int
settlv(char *base, uint64_t size)
{
	uint64_t sz;
	char *cur;

	cur = tlvblock(&sz);
	if (cur == NULL || cur == (char *)-1 || sz != size)
		return -1;
	if (cur == base)
		return 0;
	tsd()[tlvkey()] = (uint64_t)base;
	return tlvblock(&sz) == base ? 0 : -1;
}

static char *
movetlv(void)
{
	uint64_t sz;
	char *cur, *b;

	cur = tlvblock(&sz);
	if (cur == NULL || cur == (char *)-1)
		return cur;
	b = malloc(sz);
	if (b == NULL)
		return (char *)-1;
	memcpy(b, cur, sz);
	if (settlv(b, sz) < 0)
		return (char *)-1;
	return b;
}

/* ------------------------------------------------------------------ */
/* per-process random values that end up in restored memory */

static uint64_t *
tsd(void)
{
	uint64_t x;

	__asm__ volatile("mrs %0, tpidrro_el0" : "=r"(x));
	return (uint64_t *)(x & ~7ULL);
}

enum { Tsdmunge = 7 };   /* __TSD_PTR_MUNGE in libpthread */

/* pointer-munging token of setjmp(), the OCaml runtime keeps
 * sigsetjmp buffers on the stack */
static uint64_t
mungetoken(void)
{
	return tsd()[Tsdmunge];
}

/* libpthread seeds the TSD of new threads from a global */
static void
setmungetoken(uint64_t tok)
{
	const struct mach_header_64 *h;
	const struct load_command *lc;
	const struct segment_command_64 *sg;
	const struct section_64 *s;
	uint64_t cur, *p, k;
	intptr_t slide;
	uint32_t i, j, n;
	const char *name;

	cur = tsd()[Tsdmunge];
	tsd()[Tsdmunge] = tok;
	if (cur == tok)
		return;
	for (n = 0; n < _dyld_image_count(); n++) {
		name = _dyld_get_image_name(n);
		if (!name || !strstr(name, "/libsystem_pthread.dylib"))
			continue;
		h = (const struct mach_header_64 *)_dyld_get_image_header(n);
		slide = _dyld_get_image_vmaddr_slide(n);
		lc = (const struct load_command *)(h + 1);
		for (i = 0; i < h->ncmds; i++) {
			if (lc->cmd == LC_SEGMENT_64) {
				sg = (const struct segment_command_64 *)lc;
				s = (const struct section_64 *)(sg + 1);
				if ((sg->initprot & VM_PROT_WRITE) == 0)
					goto next;
				for (j = 0; j < sg->nsects; j++, s++) {
					p = (uint64_t *)(s->addr + slide);
					for (k = 0; k < s->size / 8; k++)
						if (p[k] == cur)
							p[k] = tok;
				}
			}
		next:
			lc = (const struct load_command *)((const char *)lc + lc->cmdsize);
		}
	}
}

/* ------------------------------------------------------------------ */
/* image file */

typedef struct {
	char magic[8];
	uint32_t version;
	uint32_t nsect;
	uint8_t uuid[16];
	uint64_t exebase;
	uint64_t cachebase;
	uint64_t cachesize;
	uint64_t zonenext;
	uint64_t munge;
	uint64_t guard;
	uint64_t tlvsize;
	uint64_t tlvbase;
	uint64_t nregion;
	Ctx ctx;
	sigset_t mask;
	struct sigaction act[NSIG];
	stack_t altstack;
	char cwd[PATH_MAX];
} Header;

typedef struct {
	uint64_t addr;
	uint64_t size;
	uint32_t merge;
	uint32_t pad;
} SectRec;

typedef struct {
	uint64_t addr;
	uint64_t size;
	int32_t prot;
	int32_t maxprot;
} RegionRec;

typedef struct {
	uint64_t off;
	uint64_t len;
} Run;

static void
seterr(const char *fmt, ...)
{
	va_list ap;

	va_start(ap, fmt);
	vsnprintf(errbuf, sizeof errbuf, fmt, ap);
	va_end(ap);
}

const char *
selfie_error(void)
{
	return errbuf;
}

static int
writeall(int fd, const void *data, size_t n)
{
	const char *p;
	ssize_t w;

	p = data;
	while (n) {
		w = write(fd, p, n > (1 << 30) ? (1 << 30) : n);
		if (w < 0) {
			if (errno == EINTR || errno == EAGAIN)
				continue;
			seterr("write: %s", strerror(errno));
			return -1;
		}
		n -= w;
		p += w;
	}
	return 0;
}

static int
readall(int fd, void *data, size_t n)
{
	ssize_t r;
	char *p;

	p = data;
	while (n) {
		r = read(fd, p, n > (1 << 30) ? (1 << 30) : n);
		if (r < 0) {
			if (errno == EINTR || errno == EAGAIN)
				continue;
			seterr("read: %s", strerror(errno));
			return -1;
		}
		if (r == 0) {
			seterr("truncated image%s", "");
			return -1;
		}
		n -= r;
		p += r;
	}
	return 0;
}

static int
zeropage(const uint64_t *p)
{
	uint64_t acc;
	size_t i;

	acc = 0;
	for (i = 0; i < PAGE/8; i += 8)
		acc |= p[i] | p[i+1] | p[i+2] | p[i+3]
		     | p[i+4] | p[i+5] | p[i+6] | p[i+7];
	return acc == 0;
}

/* regions of the zone, as the kernel sees them */
typedef struct {
	uint64_t addr, size;
	int prot, maxprot;
} Region;

static int
nextregion(uint64_t from, Region *r)
{
	mach_vm_address_t a;
	mach_vm_size_t sz;
	vm_region_basic_info_data_64_t info;
	mach_msg_type_number_t cnt;
	mach_port_t obj;
	kern_return_t kr;

	a = from;
	cnt = VM_REGION_BASIC_INFO_COUNT_64;
	kr = mach_vm_region(mach_task_self(), &a, &sz, VM_REGION_BASIC_INFO_64,
		(vm_region_info_t)&info, &cnt, &obj);
	if (kr != KERN_SUCCESS || a >= zonenext || a >= ZONELIMIT)
		return 0;
	r->addr = a;
	r->size = sz;
	if (a + sz > zonenext)
		r->size = zonenext - a;
	r->prot = info.protection;
	r->maxprot = info.max_protection;
	return 1;
}

static int
dumpregion(int fd, const Region *r)
{
	RegionRec rec;
	uint64_t off, end;
	Run run;

	rec = (RegionRec){r->addr, r->size, r->prot, r->maxprot};
	if (writeall(fd, &rec, sizeof rec) < 0)
		return -1;
	if (r->prot & VM_PROT_READ)
		for (off = 0; off < r->size; off = end) {
			const char *base = (const char *)r->addr;
			while (off < r->size && zeropage((const uint64_t *)(base + off)))
				off += PAGE;
			if (off >= r->size)
				break;
			end = off;
			while (end < r->size && !zeropage((const uint64_t *)(base + end)))
				end += PAGE;
			run = (Run){off, end - off};
			if (writeall(fd, &run, sizeof run) < 0
			|| writeall(fd, base + off, end - off) < 0)
				return -1;
		}
	run = (Run){UINT64_MAX, 0};
	return writeall(fd, &run, sizeof run);
}

static int
checkthreads(void)
{
	thread_act_array_t th;
	mach_msg_type_number_t n, i;

	if (task_threads(mach_task_self(), &th, &n) != KERN_SUCCESS)
		return 0;
	for (i = 0; i < n; i++)
		mach_port_deallocate(mach_task_self(), th[i]);
	vm_deallocate(mach_task_self(), (vm_address_t)th, n * sizeof th[0]);
	return n == 1;
}

/* dyld images loaded after startup are not restored; the
 * ones in the shared cache are harmless as long as no
 * pointers to their data end up in the snapshot */
static int
checkimages(void)
{
	const void *cache;
	size_t len;
	uint32_t i, n;
	uint64_t h;

	cache = _dyld_get_shared_cache_range(&len);
	n = _dyld_image_count();
	for (i = nimages; i < n; i++) {
		h = (uint64_t)_dyld_get_image_header(i);
		if (h - (uint64_t)cache < len)
			continue;
		if (getenv("SELFIE_ALLOW_DLOPEN"))
			continue;
		seterr("cannot snapshot after dlopen(\"%s\"); "
		       "link C stubs statically (or set SELFIE_ALLOW_DLOPEN)",
		       _dyld_get_image_name(i));
		return 0;
	}
	return 1;
}

static Header hdr;     /* large; restored with __bss but rewritten */
static Ctx ctx;

static int
dump(int fd)
{
	Region r;
	uint64_t a, tlvsz;
	char *tlv;
	SectRec sr;
	int i;
	size_t len;

	memset(&hdr, 0, sizeof hdr);
	memcpy(hdr.magic, MAGIC, 8);
	hdr.version = VERSION;
	hdr.nsect = nsect;
	exeuuid(hdr.uuid);
	hdr.exebase = (uint64_t)exehdr();
	hdr.cachebase = (uint64_t)_dyld_get_shared_cache_range(&len);
	hdr.cachesize = len;
	hdr.zonenext = zonenext;
	hdr.munge = mungetoken();
	hdr.guard = __stack_chk_guard;
	hdr.ctx = ctx;
	sigprocmask(SIG_BLOCK, NULL, &hdr.mask);
	for (i = 1; i < NSIG; i++)
		sigaction(i, NULL, &hdr.act[i]);
	sigaltstack(NULL, &hdr.altstack);
	if (getcwd(hdr.cwd, sizeof hdr.cwd) == NULL)
		hdr.cwd[0] = 0;
	tlv = tlvblock(&tlvsz);
	if (tlv == (char *)-1) {
		seterr("unknown thread-local variable layout%s", "");
		return -1;
	}
	if (tlv && !inzone(tlv)) {
		seterr("thread-local storage is not in the zone%s", "");
		return -1;
	}
	hdr.tlvsize = tlv ? tlvsz : 0;
	hdr.tlvbase = (uint64_t)tlv;
	hdr.nregion = 0;
	for (a = ZONEBASE; nextregion(a, &r); a = r.addr + r.size)
		hdr.nregion++;

	if (writeall(fd, &hdr, sizeof hdr) < 0)
		return -1;
	for (i = 0; i < nsect; i++) {
		sr = (SectRec){(uint64_t)sects[i].addr, sects[i].size,
			sects[i].merge, 0};
		if (writeall(fd, &sr, sizeof sr) < 0)
			return -1;
		if (sects[i].merge) {
			if (initdatasz != sects[i].size) {
				seterr("internal error: __data size%s", "");
				return -1;
			}
			if (writeall(fd, initdata, initdatasz) < 0)
				return -1;
		}
		if (writeall(fd, sects[i].addr, sects[i].size) < 0)
			return -1;
	}
	for (a = ZONEBASE; nextregion(a, &r); a = r.addr + r.size)
		if (dumpregion(fd, &r) < 0)
			return -1;
	return 0;
}

int
selfie_snapshot(const char *path)
{
	char tmp[PATH_MAX];
	uint64_t sp;
	int fd, err;

	if (!started) {
		seterr("the program was not started by selfie's main()%s", "");
		return -1;
	}
	if (_dyld_get_image_vmaddr_slide(0) != 0) {
		seterr("ASLR could not be disabled for this process%s", "");
		return -1;
	}
	__asm__ volatile("mov %0, sp" : "=r"(sp));
	if (!inzone((void *)sp)) {
		seterr("not running on the selfie stack%s", "");
		return -1;
	}
	if (!checkthreads()) {
		seterr("the process has more than one thread%s", "");
		return -1;
	}
	if (!checkimages())
		return -1;
	if (path[0] == '\0') {
		seterr("empty path%s", "");
		return -1;
	}
	if (snprintf(tmp, sizeof tmp, "%s.tmp", path) >= (int)sizeof tmp) {
		seterr("path too long%s", "");
		return -1;
	}

	if (selfie_ctx_save(&ctx) == 1)
		return 1;   /* in the restored process */

	fd = open(tmp, O_CREAT|O_TRUNC|O_WRONLY, 0600);
	if (fd < 0) {
		seterr("open %s: %s", tmp, strerror(errno));
		return -1;
	}
	err = dump(fd);
	if (err == 0 && fsync(fd) < 0) {
		seterr("fsync %s: %s", tmp, strerror(errno));
		err = -1;
	}
	if (close(fd) < 0 && err == 0) {
		seterr("close %s: %s", tmp, strerror(errno));
		err = -1;
	}
	if (err == 0 && rename(tmp, path) < 0) {
		seterr("rename %s to %s: %s", tmp, path, strerror(errno));
		err = -1;
	}
	if (err < 0)
		unlink(tmp);
	return err;
}

/* the original selfie() interface, on an open file */
int
selfie(int fd)
{
	(void)fd;
	errno = ENOTSUP;
	seterr("selfie(fd) is not supported on macOS, use selfie_snapshot()%s", "");
	return -1;
}

/* ------------------------------------------------------------------ */
/* restore */

static void
die(const char *msg)
{
	fprintf(stderr, "selfie: restore failed: %s\n", msg);
	_exit(2);
}

static void *
sysalloc(size_t n)
{
	void *p;

	p = malloc_zone_malloc(malloc_default_zone(), n ? n : 1);
	if (p == NULL)
		die("out of memory");
	return p;
}

/* Write back a section of the main executable.  For __data,
 * words that the program did not change since its start keep
 * the value dyld gave them in this process: they may point to
 * libSystem, which moves at each boot.  Changed words pointing
 * to the old shared cache are moved along with it. */
static void
restoresect(const SectRec *sr, const char *init, const char *saved,
	uint64_t oldcache, uint64_t cachelen, uint64_t newcache)
{
	uint64_t *dst, i, n, v;
	const uint64_t *s, *in;

	if (!sr->merge) {
		memcpy((void *)sr->addr, saved, sr->size);
		return;
	}
	dst = (uint64_t *)sr->addr;
	s = (const uint64_t *)saved;
	in = (const uint64_t *)init;
	n = sr->size / 8;
	for (i = 0; i < n; i++) {
		if (s[i] == in[i])
			continue;
		v = s[i];
		if (v - oldcache < cachelen)
			v = v - oldcache + newcache;
		dst[i] = v;
	}
	memcpy((char *)sr->addr + n*8, saved + n*8, sr->size - n*8);
}

static void
restore(const char *path)
{
	uint8_t uuid[16];
	char *init, *saved;
	uint64_t r, newcache;
	RegionRec rr;
	SectRec sr;
	size_t len;
	Run run;
	int fd, i;
	Header *h;

	h = sysalloc(sizeof *h);
	fd = open(path, O_RDONLY);
	if (fd < 0) {
		fprintf(stderr, "selfie: cannot open %s: %s\n", path, strerror(errno));
		_exit(2);
	}
	if (readall(fd, h, sizeof *h) < 0)
		die(errbuf);
	if (memcmp(h->magic, MAGIC, 8) != 0 || h->version != VERSION)
		die("not a selfie image (or an image from another selfie version)");
	exeuuid(uuid);
	if (memcmp(uuid, h->uuid, 16) != 0)
		die("the image was taken by a different executable");
	if (h->exebase != (uint64_t)exehdr() || _dyld_get_image_vmaddr_slide(0))
		die("the executable is not at its address (ASLR?)");
	if (h->nsect != (uint32_t)nsect)
		die("section layout mismatch");
	newcache = (uint64_t)_dyld_get_shared_cache_range(&len);

	/* from here on the process state is being overwritten,
	 * any failure is fatal */
	for (i = 0; i < nsect; i++) {
		if (readall(fd, &sr, sizeof sr) < 0)
			die(errbuf);
		if (sr.addr != (uint64_t)sects[i].addr || sr.size != sects[i].size)
			die("section layout mismatch");
		init = NULL;
		if (sr.merge) {
			init = sysalloc(sr.size);
			if (readall(fd, init, sr.size) < 0)
				die(errbuf);
			/* the fresh __data is the new reference for
			 * later snapshots of this process */
			memcpy(initdata, sects[i].addr, sr.size);
		}
		saved = sysalloc(sr.size);
		if (readall(fd, saved, sr.size) < 0)
			die(errbuf);
		restoresect(&sr, init, saved, h->cachebase, h->cachesize, newcache);
		malloc_zone_free(malloc_default_zone(), saved);
		if (init)
			malloc_zone_free(malloc_default_zone(), init);
	}
	/* __bss is restored: zonenext, the malloc state, hdr, ctx
	 * now have their values from the snapshot */

	for (r = 0; r < h->nregion; r++) {
		void *p;

		if (readall(fd, &rr, sizeof rr) < 0)
			die(errbuf);
		if (!inzone((void *)rr.addr) || !inzone((void *)(rr.addr + rr.size - 1)))
			die("corrupt region");
		p = __mmap((void *)rr.addr, rr.size,
			(rr.prot & VM_PROT_READ) ? PROT_READ|PROT_WRITE : PROT_NONE,
			MAP_ANON|MAP_PRIVATE|MAP_FIXED, -1, 0);
		if (p != (void *)rr.addr)
			die("cannot map the zone");
		for (;;) {
			if (readall(fd, &run, sizeof run) < 0)
				die(errbuf);
			if (run.off == UINT64_MAX)
				break;
			if (run.off + run.len > rr.size)
				die("corrupt region");
			if (readall(fd, (char *)rr.addr + run.off, run.len) < 0)
				die(errbuf);
		}
		if (rr.prot & VM_PROT_READ)
			mprotect(p, rr.size, rr.prot & (PROT_READ|PROT_WRITE|PROT_EXEC));
	}
	close(fd);

	/* the thread-local block is in the zone */
	if (h->tlvsize && settlv((char *)h->tlvbase, h->tlvsize) < 0)
		die("thread-local storage mismatch");

	/* kernel and libSystem state */
	for (i = 1; i < NSIG; i++)
		if (i != SIGKILL && i != SIGSTOP)
			sigaction(i, &h->act[i], NULL);
	if (!(h->altstack.ss_flags & SS_DISABLE) && inzone(h->altstack.ss_sp)) {
		stack_t ss = h->altstack;
		ss.ss_flags = 0;
		sigaltstack(&ss, NULL);
	}
	if (h->cwd[0] && chdir(h->cwd) < 0)
		fprintf(stderr, "selfie: warning: cannot chdir to %s: %s\n",
			h->cwd, strerror(errno));
	setmungetoken(h->munge);
	__stack_chk_guard = h->guard;
	sigprocmask(SIG_SETMASK, &h->mask, NULL);

	ctx = h->ctx;
	selfie_ctx_load(&ctx);
}

/* ------------------------------------------------------------------ */
/* startup */

static void
noaslr(char **argv)
{
	posix_spawnattr_t attr;
	char path[PATH_MAX];
	uint32_t sz;
	int err;

	if (_dyld_get_image_vmaddr_slide(0) == 0) {
		unsetenv("SELFIE_REEXEC");
		return;
	}
	if (getenv("SELFIE_REEXEC")) {
		fprintf(stderr, "selfie: warning: could not disable ASLR, "
			"snapshots will not work\n");
		unsetenv("SELFIE_REEXEC");
		return;
	}
	sz = sizeof path;
	if (_NSGetExecutablePath(path, &sz) != 0)
		return;
	setenv("SELFIE_REEXEC", "1", 1);
	if (posix_spawnattr_init(&attr) != 0)
		return;
	posix_spawnattr_setflags(&attr, POSIX_SPAWN_SETEXEC|_POSIX_SPAWN_DISABLE_ASLR);
	err = posix_spawn(NULL, path, NULL, &attr, argv, *_NSGetEnviron());
	/* only returns on failure */
	posix_spawnattr_destroy(&attr);
	fprintf(stderr, "selfie: warning: re-exec without ASLR failed: %s\n",
		strerror(err));
	unsetenv("SELFIE_REEXEC");
}

static void
init(void)
{
	int i;

	findsects();
	nimages = _dyld_image_count();
	for (i = 0; i < nsect; i++)
		if (sects[i].merge) {
			initdatasz = sects[i].size;
			initdata = sysalloc(initdatasz);
			memcpy(initdata, sects[i].addr, initdatasz);
		}
	started = 1;
}

/* Run fn(arg) on a stack in the zone.  The current stack is
 * left behind for good, fn must not return. */
void
selfie_start(char **argv, void (*fn)(void *), void *arg)
{
	char path[PATH_MAX];
	const char *r;
	char *stk;

	if (getenv("SELFIE_DISABLE")) {
		fn(arg);
		abort();
	}
	noaslr(argv);
	init();
	r = getenv("SELFIE_RESTORE");
	if (r && *r) {
		strlcpy(path, r, sizeof path);
		unsetenv("SELFIE_RESTORE");
		restore(path);
	}
	if (movetlv() == (char *)-1)
		fprintf(stderr, "selfie: warning: cannot move thread-local "
			"storage, snapshots will not work\n");
	stk = zonemap(STACKSZ, PROT_READ|PROT_WRITE, MAP_ANON|MAP_PRIVATE);
	if (stk == MAP_FAILED) {
		fprintf(stderr, "selfie: cannot allocate the stack\n");
		exit(2);
	}
	mprotect(stk, PAGE, PROT_NONE);   /* guard */
	selfie_call_on_stack(stk + STACKSZ, fn, arg);
}
