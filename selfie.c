#include <errno.h>
#include <fcntl.h>
#include <inttypes.h>
#include <stdio.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <string.h>
#include <unistd.h>

typedef struct Line Line;

enum {
	Pread  = 1,
	Pwrite = 2,
	Pexec  = 4,
	Ppriv  = 8,
};

struct Line {
	uint64_t beg;
	uint64_t end;
	int perm;
};

static int
mapsit(pid_t pid, void (*f)(Line))
{
	static char buf[8196];
	char *ptr;
	ssize_t rd;
	int fd, n, s;
	Line l;

	sprintf(buf, "/proc/%d/maps", (int)pid);
	if ((fd = open(buf, O_RDONLY)) < 0)
		return -1;
	rd = read(fd, buf, sizeof buf - 1);
	if (rd < 0)
		return -1;
	if (rd == sizeof buf - 1) {
		errno = ENOMEM;
		return -1;
	}
	close(fd);

	ptr = buf;
	while (ptr < &buf[rd]) {
		s = sscanf(ptr, "%"SCNx64"-%"SCNx64" %n", &l.beg, &l.end, &n);
		if (s != 2)
			break;
		ptr += n;
		if (ptr > &buf[rd-4])
			break;
		l.perm = 0;
		if (*ptr++ != '-')
			l.perm |= Pread;
		if (*ptr++ != '-')
			l.perm |= Pwrite;
		if (*ptr++ != '-')
			l.perm |= Pexec;
		if (*ptr++ != 's')
			l.perm |= Ppriv;
		f(l);
		ptr = strchr(ptr, '\n');
		if (!ptr)
			break;
		ptr++;
	}
	return 0;
}

static void
printline(Line l)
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

int
main()
{
	if (mapsit(getpid(), printline) < 0)
		perror("mapsit");
	return 0;
}
