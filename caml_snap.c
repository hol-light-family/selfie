#include <caml/alloc.h>
#include <caml/memory.h>
#include <caml/mlvalues.h>
#include <caml/fail.h>
#include <errno.h>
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

	CAMLparam1(path);
	fd = open(String_val(path), O_CREAT|O_WRONLY, 0755);
	if (fd < 0)
		caml_raise_sys_error(caml_copy_string(strerror(errno)));
	ret = selfie(fd);
	err = errno;
	if (ret != 1)
		close(fd);
	if (ret < 0)
		caml_raise_sys_error(caml_copy_string(strerror(err)));
	CAMLreturn(Val_bool(ret == 1));
}
