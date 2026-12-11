# selfie on macOS (arm64)

`selfie_macos.c` is a macOS port of selfie for OCaml programs, written to
checkpoint long HOL Light sessions. It is tested with OCaml 4.14.0 and 5.5.2
on macOS 26 (Apple silicon).

## How it differs from the Linux version

On Linux, selfie writes the whole address space as an ELF executable. macOS has
no static executables, its libSystem sits in the dyld shared cache, which moves
at every boot, and the kernel and libSystem keep per-process state that cannot
be written back. So the macOS image holds only the memory that belongs to the
program, and it is resumed by a fresh run of the same executable:

- `main()` (in `caml_snap_macos.c`) re-executes the program with ASLR disabled,
  so the executable is always at the same address, and runs the OCaml runtime
  on a stack in a private memory zone at a fixed address (`0x280000000000`).
- `malloc()` and anonymous `mmap()` calls from the executable are served from
  the zone. The OCaml heap, the runtime's state, the C stack and the
  thread-local variables are in the zone, and the image stores the zone and the
  executable's `__data`, `__bss` and `__common`.
- On restore, the zone and these sections are written back, and then the
  registers. The signal handlers, signal mask and alternate signal stack are
  set again, along with the working directory, the `setjmp` pointer-munging
  token and the stack-protector guard. Words of `__data` that the program never
  changed keep their fresh values, so pointers into libSystem stay valid after
  a reboot.

Libraries loaded with `dlopen()` would be missing in the new process. OCaml
stub libraries must therefore be linked statically. `dlopen()` of a stub library
listed in `selfie_static_dlls` returns the main program, where the same
primitives are found.

## HOL Light

Build HOL Light as usual, then:

    hol/mkhol.sh ~/hol-light              # writes build/hol-light/{ocaml-hol,hol.sh}
    build/hol-light/hol.sh                # same as HOL Light's hol.sh

In the toplevel:

    # Selfie.snap "/path/to/session.img";;
    - : bool = false

`Selfie.snap` writes the image (to a temporary file, which is then renamed) and
returns `false`. To resume, possibly after a reboot:

    build/hol-light/hol.sh -restore /path/to/session.img

The `Selfie.snap` call then returns `true`, in the working directory it was
called from. The environment variables are those of the new process. Input
that was buffered for stdin when the image was taken is dropped.

`hol/test-s2n.sh` loads s2n-bignum's `arm/proofs/base.ml`, checkpoints it, and
checks proofs in resumed sessions. With `base.ml` loaded, the image is about
600 MB (OCaml 5.5.2) or 410 MB (OCaml 4.14.0). Resuming takes 0.1 to 0.2 s
when the image is in the file cache, where loading `base.ml` takes 75 to 85 s.

`tools/cacheptrs.py image` lists the words of an image that point into the
shared cache. It is a check that a snapshot does not depend on the current
boot.

## Limits

- arm64 only. The program must be single-threaded when it is snapshotted
  (domains and systhreads are not supported).
- An image can only be resumed by the executable that wrote it (checked with
  its LC_UUID). Rebuilding `ocaml-hol` invalidates images. A macOS update is
  expected to work, because only pointers in unchanged `__data` words refer to
  libSystem, but it has not been tested.
- C code that keeps memory from the system allocator or from a dylib across a
  snapshot (for instance through `strdup` or a dylib's own `malloc`) is not
  saved. The OCaml locale object is the only such case found in the runtime,
  and it is recreated after a restore.
- Open files other than stdin, stdout and stderr are not restored.
- `SELFIE_DISABLE=1` runs the program without selfie (snapshots then fail).
