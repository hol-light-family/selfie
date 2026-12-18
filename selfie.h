#ifndef SELFIE_H
#define SELFIE_H

/* Takes a snapshot of the current process
 * and dumps it to fd.
 * Returns -1 and sets errno in case of
 * error. In case of success 0 is returned
 * in the process taking the selfie and 1
 * is returned in the restored process */
int selfie(int fd);

/* arm64: selfie() and its callers that are running at the
 * checkpoint (caml_snap()) return after the resume, in a process
 * that exec gave new pointer authentication keys, so they must
 * not sign their return addresses, whatever the compiler flags
 * say (-mbranch-protection=standard is the default on some
 * systems) */
#if defined(__aarch64__) && defined(__GNUC__)
#define SELFIE_NOPAC __attribute__((target("branch-protection=none")))
#else
#define SELFIE_NOPAC
#endif

#if defined(__has_attribute)
#if __has_attribute(no_stack_protector)
#define SELFIE_NOSSP __attribute__((no_stack_protector))
#endif
#endif
#ifndef SELFIE_NOSSP
#define SELFIE_NOSSP
#endif

#ifdef __APPLE__
/* macOS (arm64).  The program must be started through
 * selfie_start(), which runs fn(arg) and never returns; if
 * SELFIE_RESTORE names an image, the image is resumed instead.
 * selfie_snapshot() writes an image to path and returns like
 * selfie(); on error selfie_error() describes the problem. */
void selfie_start(char **argv, void (*fn)(void *), void *arg);
int selfie_snapshot(const char *path);
const char *selfie_error(void);
#endif

#endif
