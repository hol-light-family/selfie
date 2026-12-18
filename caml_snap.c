/* OCaml binding of selfie for Linux. */

#define CAML_INTERNALS

#include <caml/alloc.h>
#include <caml/fail.h>
#include <caml/io.h>
#include <caml/memory.h>
#include <caml/mlvalues.h>
#include <errno.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <sys/types.h>

#include "selfie.h"

/* input that was buffered for stdin belongs to the old
 * process (it came from the stdin of the program that wrote
 * the image); drop it */
static void
dropstdin(void)
{
	struct channel *ch;

	for (ch = caml_all_opened_channels; ch; ch = ch->next)
		if (ch->fd == 0 && ch->max != NULL)
			ch->curr = ch->max;
}

/* snap : string -> bool
 * Writes the image to path.tmp, which is renamed to path at
 * the end, so that a failed snapshot never replaces a good
 * image and the image is a new executable file. Returns false
 * after writing the image, true when the program resumes from
 * the image. */
SELFIE_NOPAC CAMLprim value
caml_snap(value path)
{
	CAMLparam1(path);
	char msg[512], *dst, *tmp;
	size_t n;
	int fd, ret, err;

	if (!caml_string_is_c_safe(path))
		caml_invalid_argument("Selfie.snap");
	n = caml_string_length(path);
	if (n == 0)
		caml_raise_sys_error(caml_copy_string("selfie: empty path"));
	dst = caml_stat_strdup(String_val(path));
	tmp = caml_stat_alloc(n + sizeof ".tmp");
	memcpy(tmp, dst, n);
	memcpy(tmp + n, ".tmp", sizeof ".tmp");

	/* a .tmp left by a crash might not have the right mode */
	unlink(tmp);
	fd = open(tmp, O_CREAT|O_EXCL|O_WRONLY|O_CLOEXEC, 0755);
	if (fd < 0) {
		snprintf(msg, sizeof msg, "selfie: open %s: %s",
		    tmp, strerror(errno));
		caml_stat_free(dst);
		caml_stat_free(tmp);
		caml_raise_sys_error(caml_copy_string(msg));
	}
	ret = selfie(fd);
	err = errno;
	if (ret == 1) {
		/* resumed: fd and the file are the old process's */
		dropstdin();
		caml_stat_free(dst);
		caml_stat_free(tmp);
		CAMLreturn(Val_true);
	}
	if (close(fd) < 0 && ret == 0) {
		ret = -1;
		err = errno;
	}
	if (ret == 0 && rename(tmp, dst) < 0) {
		ret = -1;
		err = errno;
	}
	if (ret < 0) {
		unlink(tmp);
		snprintf(msg, sizeof msg, "selfie: snapshot to %s failed: %s",
		    dst, err ? strerror(err) : "unknown error");
		caml_stat_free(dst);
		caml_stat_free(tmp);
		caml_raise_sys_error(caml_copy_string(msg));
	}
	caml_stat_free(dst);
	caml_stat_free(tmp);
	CAMLreturn(Val_false);
}
