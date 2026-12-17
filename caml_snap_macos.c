/* OCaml binding of selfie for macOS.
 *
 * Linking this file in a custom OCaml runtime (ocamlc -custom,
 * ocamlmktop -custom, ...) replaces the main() of the runtime: the
 * program then runs on the selfie stack, and setting SELFIE_RESTORE=<image>
 * in the environment resumes a snapshot instead of starting the program.
 */

#define CAML_INTERNALS

#include <caml/alloc.h>
#include <caml/callback.h>
#include <caml/fail.h>
#include <caml/io.h>
#include <caml/memory.h>
#include <caml/misc.h>
#include <caml/mlvalues.h>
#include <caml/signals.h>
#include <caml/sys.h>
#include <locale.h>
#include <xlocale.h>

#include "selfie.h"

extern locale_t caml_locale;
extern void caml_init_locale(void);

static void
start(void *argv)
{
	caml_main((char_os **)argv);
	caml_do_exit(0);
}

int
main(int argc, char **argv)
{
	(void)argc;
	selfie_start(argv, start, argv);
	return 2;
}

/* objects owned by libSystem do not survive a restore */
static void
refresh(void)
{
	struct channel *ch;

	caml_locale = (locale_t)0;
	caml_init_locale();

	/* input that was buffered for stdin belongs to the old
	 * process; drop it */
	for (ch = caml_all_opened_channels; ch; ch = ch->next)
		if (ch->fd == 0 && ch->max != NULL)
			ch->curr = ch->max;
}

/* snap : string -> bool
 * Returns false after writing the image, true when the
 * program resumes from the image. */
CAMLprim value
caml_snap(value path)
{
	CAMLparam1(path);
	char *p;
	int ret;

	if (!caml_string_is_c_safe(path))
		caml_invalid_argument("Selfie.snap");
	p = caml_stat_strdup(String_val(path));
	/* releases the domain lock (OCaml 5): its owner thread
	 * is different after a restore */
	caml_enter_blocking_section();
	ret = selfie_snapshot(p);
	caml_leave_blocking_section();
	caml_stat_free(p);
	if (ret == 1)
		refresh();
	if (ret < 0) {
		char msg[300];
		snprintf(msg, sizeof msg, "selfie: %s", selfie_error());
		caml_raise_sys_error(caml_copy_string(msg));
	}
	CAMLreturn(Val_bool(ret == 1));
}
