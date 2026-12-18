#include <errno.h>
#include <inttypes.h>
#include <setjmp.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <dirent.h>
#include <fcntl.h>
#include <linux/elf.h>
#include <linux/unistd.h>
#include <sys/mman.h>
#include <sys/prctl.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/types.h>
#include <unistd.h>

#include "selfie.h"

/* The architecture-specific parts are the thread pointer (FS
 * on x86-64, TPIDR_EL0 on arm64), e_machine and the entry
 * stub in entry(). */
#if defined(__x86_64__)
#include <asm/prctl.h>
#define EMACHINE EM_X86_64
#elif defined(__aarch64__)
#define EMACHINE EM_AARCH64
#else
#error "selfie supports Linux on x86-64 and arm64 only"
#endif

/* size of the buffer of zeros of pad() */
#define ZEROSZ 0x1000
#define MAXNONE 128
/* the open descriptors that are recorded at the checkpoint, and
 * the room for the paths of the regular files among them (the
 * descriptors that do not fit are neither opened again nor
 * closed when resuming) */
#define MAXFILES 1024
#define FILESBUF (128 * 1024)
/* size of the stack segment when RLIMIT_STACK is unlimited */
#define STKMAX (1ULL << 30)
/* the kernel keeps this gap (stack_guard_gap, 256 pages) between
 * a stack and the mapping below it */
#define STKGAP (256 * pagesz)

#ifndef MAP_FIXED_NOREPLACE
#define MAP_FIXED_NOREPLACE 0x100000
#endif

enum {
	Fread  = 1,
	Fwrite = 2,
	Fexec  = 4,
	Fpriv  = 8,
	Fvdso  = 16,
	Fstk   = 32,
};

typedef struct {
	uint64_t beg;
	uint64_t end;
	int flags;
} Line;

typedef struct {
	int num;
	struct sigaction act;
} Signal;

static char zero[ZEROSZ];
static char maps[4*0x1000];
static size_t mapssz;
/* the page size of the kernel (4 KB on x86-64; 4, 16 or 64 KB
 * on arm64): mappings and segment offsets are aligned to it */
static uint64_t pagesz;
/* the thread pointer: FS on x86-64, TPIDR_EL0 on arm64 */
static uint64_t tpreg;

/* variables used to persist data in
 * the selfie image */
static void *stkptr;
Elf64_Phdr stk;
/* the mappings without any permission (e.g., the address
 * space that the OCaml 5 runtime reserves for its heap);
 * they have no contents to dump, but they must exist in
 * the resumed process or the runtime cannot use them */
static struct {
	uint64_t beg;
	uint64_t end;
} none[MAXNONE];
static int nnone;
static int noneover;
/* the open descriptors (other than stdin, stdout and stderr):
 * the resumed process opens each regular file again by its
 * path, on the same descriptor and at the same offset, and
 * closes the other descriptors, which might have been passed to
 * it by the program that started the image */
typedef struct {
	int fd;
	int reopen;   /* a regular file that can be opened again */
	int flags;    /* F_GETFL */
	int fdflags;  /* F_GETFD */
	off_t off;
	size_t path;  /* in filesbuf */
} File;
static File files[MAXFILES];
static int nfiles;
static char filesbuf[FILESBUF];
static jmp_buf env;
static Signal sig[] = {
	{SIGABRT}, {SIGALRM}, {SIGFPE}, {SIGHUP}, {SIGILL}, {SIGINT},
	{SIGKILL}, {SIGPIPE}, {SIGQUIT}, {SIGSEGV}, {SIGTERM}, {SIGUSR1},
	{SIGUSR2}, {SIGCHLD}, {SIGCONT}, {SIGSTOP}, {SIGTSTP}, {SIGTTIN},
	{SIGTTOU}, {SIGVTALRM}, {SIGPROF}, {SIGBUS}, {SIGPOLL}, {SIGSYS},
	{SIGTRAP}, {SIGURG}, {SIGXCPU}, {SIGXFSZ}, {-1}
};

static int
readmaps()
{
	int fd, rd, n;

	fd = open("/proc/self/maps", O_RDONLY);
	if (fd < 0)
		return -1;
	rd = 0;
	do {
		n = read(fd, maps+rd, sizeof maps - rd);
		if (n < 0) {
			if (errno == EINTR)
				continue;
			close(fd);
			return -1;
		}
		rd += n;
	} while (n);
	close(fd);
	if (rd == sizeof maps) {
		errno = ENOMEM;
		return -1;
	}
	mapssz = rd;
	return 0;
}


static void
mapsit(void (*f)(void *, Line), void *data)
{
	char *ptr, *end, *perms, *name;
	uint64_t stk;
	int n, s;
	Line l;

	stk = (uint64_t)&stk;
	end = &maps[mapssz];
	ptr = maps;
	while (ptr < end) {
		s = sscanf(ptr, "%"SCNx64"-%"SCNx64" %n", &l.beg, &l.end, &n);
		if (s != 2)
			return;
		ptr += n;
		if (ptr > end-4)
			return;
		l.flags = 0;
		if (*ptr++ != '-')
			l.flags |= Fread;
		if (*ptr++ != '-')
			l.flags |= Fwrite;
		if (*ptr++ != '-')
			l.flags |= Fexec;
		if (*ptr++ != 's')
			l.flags |= Fpriv;
		if (stk - l.beg < l.end - l.beg)
			l.flags |= Fstk;
		perms = ptr;
		ptr = strchr(ptr, '\n');
		if (!ptr)
			return;
		/* the last field of the line is the name of the
		 * mapping; [vvar], [vvar_vclock] (recent kernels)
		 * and [vdso] are readable according to their
		 * permissions but not by us */
		for (name = ptr; name > perms && name[-1] != ' '; name--)
			;
		if (strncmp(name, "[vvar", 5) == 0
		|| strncmp(name, "[vdso]", 6) == 0)
			l.flags |= Fvdso;
		f(data, l);
		ptr++;
	}
}

static int
noread(int flags)
{
	return !(flags & Fread) || (flags & Fvdso);
}

static void
collectnone(void *data, Line l)
{
	(void)data;
	if ((l.flags & (Fread|Fwrite|Fexec|Fvdso)) != 0)
		return;
	/* [vsyscall] is in the kernel's range */
	if (l.beg >= 0xffffffffff600000ULL)
		return;
	if (nnone == MAXNONE) {
		noneover = 1;
		return;
	}
	none[nnone].beg = l.beg;
	none[nnone].end = l.end;
	nnone++;
}

static void
countmaps(void *pnmaps, Line l)
{
	if (noread(l.flags))
		return;
	++*(int *)pnmaps;
}

static int dump(int, void *, size_t);

/* skips n bytes of the file, which read as zeros; the stack
 * padding can be large, so it is left as a hole if possible */
static int
pad(int fd, size_t n)
{
	size_t k;

	if (n == 0)
		return 0;
	if (lseek(fd, n, SEEK_CUR) >= 0)
		return 0;
	while (n > 0) {
		k = n > ZEROSZ ? ZEROSZ : n;
		if (dump(fd, zero, k) < 0)
			return -1;
		n -= k;
	}
	return 0;
}

static int
dump(int fd, void *data, size_t n)
{
	ssize_t w;
	char *ptr;

	ptr = data;
	while (n != 0) {
		w = write(fd, ptr, n);
		if (w < 0) {
			if (errno == EAGAIN)
				continue;
			return -1;
		}
		n -= w;
		ptr += w;
	}
	return 0;
}

typedef struct {
	int fd;
	int failed;
	size_t offset;
	size_t stksz;
} State;

static void
dumpphdr(void *data, Line l)
{
	Elf64_Phdr phdr;
	size_t size, addr;
	State *s;

	s = data;
	if (s->failed || noread(l.flags))
		return;

	phdr = (Elf64_Phdr){0};
	phdr.p_type = PT_LOAD;
	phdr.p_flags = PF_R;
	if (l.flags & Fwrite)
		phdr.p_flags |= PF_W;
	if (l.flags & Fexec)
		phdr.p_flags |= PF_X;
	s->offset = (s->offset + pagesz-1) & -pagesz;
	phdr.p_offset = s->offset;
	if ((l.flags & Fstk) && s->stksz) {
		size = s->stksz;
		addr = l.end - size;
	} else {
		size = l.end - l.beg;
		addr = l.beg;
	}
	phdr.p_vaddr = addr;
	phdr.p_paddr = addr;
	phdr.p_filesz = size;
	phdr.p_memsz = size;
	s->offset += size;
	phdr.p_align = pagesz;
	if (l.flags & Fstk)
		stk = phdr;
	if (dump(s->fd, &phdr, sizeof phdr) < 0)
		s->failed = 1;
}

static void
dumpmap(void *data, Line l)
{
	State *s;
	size_t align;

	s = data;
	if (s->failed || noread(l.flags))
		return;

	align = -s->offset % pagesz;
	/* stksize() makes stksz at least the size of the mapping */
	if ((l.flags & Fstk) && s->stksz)
		align += s->stksz - (l.end - l.beg);
	s->offset += align + (l.end - l.beg);
	if (pad(s->fd, align) < 0) {
		s->failed = 1;
		return;
	}
	if (dump(s->fd, (void *)l.beg, l.end - l.beg) < 0)
		s->failed = 1;
}

typedef struct {
	uint64_t below;
	uint64_t beg;
	uint64_t end;
	int found;
} Stack;

static void
findstk(void *data, Line l)
{
	Stack *st;

	st = data;
	if (st->found)
		return;
	if (l.flags & Fstk) {
		st->beg = l.beg;
		st->end = l.end;
		st->found = 1;
		return;
	}
	/* the lines are sorted by address */
	st->below = l.end;
}

/* the size of the stack segment of the image: room to grow
 * up to the stack limit, as in the original process, but
 * never less than the stack mapping (the limit can be lower
 * than the size of a stack restored from an image) and never
 * over the mapping below the stack (the limit can be higher
 * than the room that the kernel left when the program
 * started, e.g., when an image is resumed under a larger
 * limit) */
static size_t
stksize(uint64_t lim)
{
	Stack st;
	uint64_t cur, room, want;

	st = (Stack){0};
	mapsit(findstk, &st);
	if (!st.found)
		return 0;
	cur = st.end - st.beg;
	want = lim == RLIM_INFINITY ? STKMAX : lim;
	room = st.end - st.below;
	room = room > STKGAP ? room - STKGAP : 0;
	if (want > room)
		want = room;
	want &= -pagesz;
	return want > cur ? want : cur;
}

/* records the open descriptors, and how to open again those of
 * regular files; the others (pipes, sockets, devices, deleted
 * files, and skip, the descriptor of the image) are closed in
 * the resumed process */
static void
collectfiles(int skip)
{
	char link[64], *path;
	struct dirent *de;
	struct stat st, pst;
	size_t used, room;
	ssize_t n;
	DIR *dir;
	int fd;

	nfiles = 0;
	used = 0;
	dir = opendir("/proc/self/fd");
	if (!dir)
		return;
	while ((de = readdir(dir)) && nfiles < MAXFILES) {
		if (de->d_name[0] < '0' || de->d_name[0] > '9')
			continue;
		fd = strtol(de->d_name, 0, 10);
		if (fd <= 2 || fd == dirfd(dir))
			continue;
		files[nfiles] = (File){.fd = fd};
		nfiles++;
		if (fd == skip || fstat(fd, &st) < 0 || !S_ISREG(st.st_mode))
			continue;
		snprintf(link, sizeof link, "/proc/self/fd/%d", fd);
		path = &filesbuf[used];
		room = FILESBUF - used;
		if (room < 2)
			continue;
		n = readlink(link, path, room);
		if (n < 0 || (size_t)n >= room)
			continue;
		path[n] = 0;
		/* the path must still name the file (it does not
		 * for a deleted file: the link ends in "(deleted)") */
		if (path[0] != '/' || stat(path, &pst) < 0
		|| pst.st_dev != st.st_dev || pst.st_ino != st.st_ino)
			continue;
		files[nfiles-1].flags = fcntl(fd, F_GETFL);
		files[nfiles-1].fdflags = fcntl(fd, F_GETFD);
		files[nfiles-1].off = lseek(fd, 0, SEEK_CUR);
		files[nfiles-1].path = used;
		if (files[nfiles-1].flags < 0 || files[nfiles-1].fdflags < 0)
			continue;
		files[nfiles-1].reopen = 1;
		used += n + 1;
	}
	closedir(dir);
}

/* opens again a file of collectfiles() on its descriptor;
 * returns -1 if it cannot (it was deleted or moved since, or it
 * is not a regular file any more) */
static int
reopen(int i)
{
	struct stat st;
	int fd, flags;

	/* the access mode and the status flags; the creation
	 * flags are not kept by the kernel; O_NONBLOCK so that
	 * a FIFO that took the place of the file does not block */
	flags = files[i].flags & ~(O_CREAT|O_EXCL|O_TRUNC|O_NOCTTY);
	fd = open(&filesbuf[files[i].path], flags|O_NONBLOCK|O_NOCTTY);
	if (fd < 0)
		return -1;
	if (fstat(fd, &st) < 0 || !S_ISREG(st.st_mode)
	|| fcntl(fd, F_SETFL, flags) < 0) {
		close(fd);
		return -1;
	}
	if (fd != files[i].fd) {
		/* replaces the descriptor that the new process
		 * might have inherited there */
		if (dup2(fd, files[i].fd) < 0) {
			close(fd);
			return -1;
		}
		close(fd);
	}
	fcntl(files[i].fd, F_SETFD, files[i].fdflags);
	if (files[i].off >= 0)
		lseek(files[i].fd, files[i].off, SEEK_SET);
	return 0;
}

/* the descriptors of collectfiles() that are not opened again
 * are closed: the program still uses their numbers, so they
 * must not refer to what the new process inherited */
static void
restorefiles()
{
	int i;

	for (i=0; i<nfiles; i++)
		if (!files[i].reopen || reopen(i) < 0)
			close(files[i].fd);
}

static uint64_t entry(void);

static int
dumpelf(int fd, size_t stksz)
{
	Elf64_Ehdr hdr;
	State s;
	int nmaps, doff;

	s = (State){.fd=fd, .stksz=stksz};
	nmaps = 0;
	mapsit(countmaps, &nmaps);

	hdr = (Elf64_Ehdr){0};
	memcpy(hdr.e_ident, ELFMAG"\x02\x01\x01\x00", 8);
	hdr.e_type = ET_EXEC;
	hdr.e_machine = EMACHINE;
	hdr.e_version = EV_CURRENT;
	hdr.e_entry = entry();
	hdr.e_phoff = sizeof(Elf64_Ehdr);
	hdr.e_ehsize = sizeof(Elf64_Ehdr);
	hdr.e_phentsize = sizeof(Elf64_Phdr);
	hdr.e_phnum = nmaps;
	hdr.e_shentsize = sizeof(Elf64_Shdr);

	if (dump(fd, &hdr, sizeof hdr) < 0)
		return -1;

	doff = sizeof hdr + nmaps * hdr.e_phentsize;
	s.offset = doff;
	mapsit(dumpphdr, &s);
	s.offset = doff;
	mapsit(dumpmap, &s);
	return s.failed ? -1 : 0;
}

static void
stkrestore()
{
	uint64_t sz, off;
	ssize_t n;
	int fd;
	char *ptr;

	sz = stk.p_memsz - ((uint64_t)stkptr - stk.p_vaddr);
	off = stk.p_offset + (stk.p_memsz - sz);
	fd = open("/proc/self/exe", O_RDONLY);
	if (fd < 0)
		return;
	if (lseek(fd, off, SEEK_SET) < 0)
		sz = 0;
	for (ptr = stkptr; sz > 0;) {
		n = sz > 0x4000 ? 0x4000 : sz;
		n = read(fd, ptr, n);
		if (n == -1) {
			if (errno == EAGAIN)
				continue;
			break;
		}
		sz -= n;
		ptr += n;
	}
	close(fd);
}

/* no stack protector: on x86-64 its canary is read through FS,
 * which is 0 until resume() sets it */
SELFIE_NOSSP static int
resume()
{
	Signal *s;
	int i;

	/* the thread pointer is used for dynamic loading
	 * and thread-local variables (on x86-64, also for
	 * the stack protector), restore it before calling
	 * any function */
#if defined(__x86_64__)
	__asm__ volatile(
		"syscall"
		:: "D"(ARCH_SET_FS), "S"(tpreg), "a"(__NR_arch_prctl)
		: "rcx", "r11", "memory");
#elif defined(__aarch64__)
	/* TPIDR_EL0 can be written from user mode (the
	 * kernel sets it to 0 in a new process) */
	__asm__ volatile("msr tpidr_el0, %0" :: "r"(tpreg) : "memory");
#endif

	/* the brk pointer is used by memory allocation
	 * routines (e.g., malloc())
	 * glibc has a __curbrk cache for the current
	 * brk; after the resume it is invalid (because
	 * of the restored dynlinked libs and stack)
	 * we call brk(0) to refresh its contents */
	brk(0);

	for (s=sig; s->num>=0; s++)
		sigaction(s->num, &s->act, 0);

	/* map again the address space without permissions
	 * (nothing is dumped for it); if a range is taken
	 * the kernel refuses to replace it, which is fine */
	for (i=0; i<nnone; i++)
		mmap((void *)none[i].beg, none[i].end - none[i].beg,
		    PROT_NONE,
		    MAP_PRIVATE|MAP_ANONYMOUS|MAP_FIXED_NOREPLACE|MAP_NORESERVE,
		    -1, 0);

	/* restore the stack up to stkptr, this is in
	 * case ASLR was disabled and the kernel
	 * clobbered the base of the stack */
	stkrestore();

	restorefiles();

	/* pop back into selfie() */
	longjmp(env, 1);
}

static uint64_t
entry()
{
	uint64_t addr;

	/* call this function to get the address of
	 * the entry point code; this fine control
	 * prevents the compiler from ruining the
	 * party */
#if defined(__x86_64__)
	__asm__(
		"leaq 42f(%%rip), %0\n\t"
		"jmp 51f\n"
		"42:\n\t"
		"movq stkptr(%%rip), %%rsp\n\t"
		"subq $1024, %%rsp\n\t" /* slack space */
		"jmp resume\n"
		"51:\n\t"
		: "=r"(addr)
		/* extra arguments given to prevent
		 * elision of these static objects */
		: "r"(stkptr), "r"(resume));
#elif defined(__aarch64__)
	/* the kernel starts the image with all the
	 * general registers at 0 and sp at the top of
	 * a new stack; stkptr is 16-byte aligned (a
	 * frame address), as sp must be */
	__asm__(
		"adr %0, 42f\n\t"
		"b 51f\n"
		"42:\n\t"
		"adrp x16, stkptr\n\t"
		"ldr x16, [x16, #:lo12:stkptr]\n\t"
		"sub sp, x16, #1024\n\t" /* slack space */
		"b resume\n"
		"51:\n\t"
		: "=r"(addr)
		: "r"(stkptr), "r"(resume));
#endif
	return addr;
}

SELFIE_NOPAC int
selfie(int fd)
{
#if defined(__x86_64__)
	/* amazingly, arch_prctl(2) recommends declaring
	 * the prototype!... */
	extern int arch_prctl(int, uint64_t *);
#endif
	struct rlimit stklim;
	Signal *s;

	pagesz = sysconf(_SC_PAGESIZE);
	/* before readmaps(): opendir() allocates memory, which
	 * could change the mappings */
	collectfiles(fd);
	if (readmaps() < 0)
		return -1;

	/* setjmp/longjmp will take care of saving
	 * and restoring the callee-save registers */
	if (setjmp(env) == 1)
		return 1;

	for (s=sig; s->num>=0; s++)
		sigaction(s->num, 0, &s->act);
	stkptr = __builtin_frame_address(0);
#if defined(__x86_64__)
	if (arch_prctl(ARCH_GET_FS, &tpreg) < 0)
		return -1;
#elif defined(__aarch64__)
	__asm__ volatile("mrs %0, tpidr_el0" : "=r"(tpreg));
#endif
	if (getrlimit(RLIMIT_STACK, &stklim) < 0)
		stklim.rlim_cur = 0;

	nnone = 0;
	noneover = 0;
	mapsit(collectnone, 0);
	if (noneover) {
		errno = ENOMEM;
		return -1;
	}

	return dumpelf(fd, stksize(stklim.rlim_cur));
}
