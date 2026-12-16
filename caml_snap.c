#include <caml/alloc.h>
#include <caml/memory.h>
#include <caml/mlvalues.h>
#include <caml/fail.h>
#include <errno.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <sys/types.h>

#include "selfie.h"

CAMLprim value
caml_snap(value path)
{
	int fd, ret, err;
	char msg[512];

	CAMLparam1(path);
	fd = open(String_val(path), O_CREAT|O_WRONLY, 0755);
	if (fd < 0) {
		snprintf(msg, sizeof msg, "selfie: open %s: %s",
		    String_val(path), strerror(errno));
		caml_raise_sys_error(caml_copy_string(msg));
	}
	ret = selfie(fd);
	err = errno;
	if (ret != 1)
		close(fd);
	if (ret < 0) {
		snprintf(msg, sizeof msg, "selfie: snapshot to %s failed: %s",
		    String_val(path), err ? strerror(err) : "unknown error");
		caml_raise_sys_error(caml_copy_string(msg));
	}
	CAMLreturn(Val_bool(ret == 1));
}
