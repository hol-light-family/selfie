#ifndef SELFIE_H
#define SELFIE_H

/* Takes a snapshot of the current process
 * and dumps it to fd.
 * Returns -1 and sets errno in case of
 * error. In case of success 0 is returned
 * in the process taking the selfie and 1
 * is returned in the restored process */
int selfie(int fd);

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
