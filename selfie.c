#include <errno.h>
#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <fcntl.h>
#include <linux/elf.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>

#define PAGESZ 0x1000

enum {
	Pread  = 1,
	Pwrite = 2,
	Pexec  = 4,
	Ppriv  = 8,
};

typedef struct {
	uint64_t beg;
	uint64_t end;
	int perm;
} Line;

static char zero[PAGESZ];
static char maps[8192];
static size_t mapssz;

static int
readmaps(pid_t pid)
{
	int fd, rd;

	sprintf(maps, "/proc/%d/maps", (int)pid);
	if ((fd = open(maps, O_RDONLY)) < 0)
		return -1;
	rd = read(fd, maps, sizeof maps - 1);
	close(fd);
	if (rd < 0)
		return -1;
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
	char *ptr, *end;
	int n, s;
	Line l;

	end = &maps[mapssz];
	ptr = maps;
	while (ptr < end) {
		s = sscanf(ptr, "%"SCNx64"-%"SCNx64" %n", &l.beg, &l.end, &n);
		if (s != 2)
			return;
		ptr += n;
		if (ptr > end-4)
			return;
		l.perm = 0;
		if (*ptr++ != '-')
			l.perm |= Pread;
		if (*ptr++ != '-')
			l.perm |= Pwrite;
		if (*ptr++ != '-')
			l.perm |= Pexec;
		if (*ptr++ != 's')
			l.perm |= Ppriv;
		f(data, l);
		ptr = strchr(ptr, '\n');
		if (!ptr)
			return;
		ptr++;
	}
}

static void
printline(void *data, Line l)
{
	char tab[] = {
		[0] = '-',
		[Pread] = 'r', [Pwrite] = 'w',
		[Pexec] = 'x', [Ppriv] = 'p'
	};
	printf("%"PRIx64"-%"PRIx64" ", l.beg, l.end);
	printf("%c%c", tab[l.perm&Pread], tab[l.perm&Pwrite]);
	printf("%c%c\n", tab[l.perm&Pexec], tab[l.perm&Ppriv]);
}

static void
start()
{
	/* called when resuming */
	__asm__ __volatile__("rdtsc":);
	puts("Resumed!");
	exit(0);
}

static void
countmaps(void *pnmaps, Line l)
{
	if (l.perm & Pread)
		++*(int *)pnmaps;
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
} State;

static void
dumpphdr(void *data, Line l)
{
	Elf64_Phdr phdr;
	State *s;

	s = data;
	if (s->failed || !(l.perm & Pread))
		return;

	phdr = (Elf64_Phdr){0};
	phdr.p_type = PT_LOAD;
	phdr.p_flags = PF_R;
	if (l.perm & Pwrite)
		phdr.p_flags |= PF_W;
	if (l.perm & Pexec)
		phdr.p_flags |= PF_X;
	s->offset = (s->offset + PAGESZ-1) & -PAGESZ;
	phdr.p_offset = s->offset;
	s->offset += l.end - l.beg;
	phdr.p_vaddr = l.beg;
	phdr.p_paddr = l.beg;
	phdr.p_filesz = l.end - l.beg;
	phdr.p_memsz = phdr.p_filesz;
	phdr.p_align = PAGESZ;
	if (dump(s->fd, &phdr, sizeof phdr) < 0)
		s->failed = 1;
}

static void
dumpmap(void *data, Line l)
{
	State *s;
	int align;

	s = data;
	if (s->failed || !(l.perm & Pread))
		return;

	align = PAGESZ-1 - (s->offset-1) % PAGESZ;
	s->offset += align + (l.end - l.beg);
	if (dump(s->fd, zero, align) < 0
	|| dump(s->fd, (void *)l.beg, l.end - l.beg) < 0)
		s->failed = 1;
}

static int
dumpelf(int fd)
{
	Elf64_Ehdr hdr;
	State s;
	int nmaps, doff;

	s = (State){fd};
	nmaps = 0;
	mapsit(countmaps, &nmaps);

	hdr = (Elf64_Ehdr){0};
	memcpy(hdr.e_ident, ELFMAG"\x02\x01\x01\x00", 8);
	hdr.e_type = ET_EXEC;
	hdr.e_machine = EM_X86_64;
	hdr.e_version = EV_CURRENT;
	hdr.e_entry = (uint64_t)&start;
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

int
main()
{
	int fd;

	if (readmaps(getpid()) < 0) {
		perror("readmaps");
		return 1;
	}
	if (1) mapsit(printline, 0);

	fd = open("snap", O_CREAT|O_WRONLY, 0755);
	if (fd < 0) {
		perror("open");
		return 1;
	}
	if (dumpelf(fd) < 0) {
		perror("dumpelf");
		return 1;
	}

	return 0;
}
