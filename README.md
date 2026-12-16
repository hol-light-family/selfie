# selfie

`selfie` checkpoints a running OCaml program to a file and
resumes it later, possibly many times. It was written to save long
[HOL Light](https://github.com/jrh13/hol-light) sessions: load a big theory
once, checkpoint, and restart from the checkpoint in a fraction of a second.

This project was initiated and written by Quentin Carbonneaux and was located
at `git://c9x.me/selfie.git`.

## Using selfie with HOL Light

selfie and HOL Light do not need to be in the same place or in each other's
trees. Build HOL Light as usual in its own directory (`make`, or
`HOLLIGHT_USE_MODULE=1 make`), build selfie in its own directory, and point
one at the other.

### Linux (x86)

**How to build selfie.**

Selfie must be rebuilt for the OCaml version of the HOL Light you use. If
HOL Light has a local opam switch, activate it first:

    $ eval $(opam env --switch /path/to/hol-light --set-switch)
    $ make -C /path/to/selfie clean all

**How to use selfie.**

Start HOL Light with its own `hol.sh`, load `selfie.cma` from wherever selfie
was built, and take a checkpoint:

    $ /path/to/hol-light/hol.sh
    # #directory "/path/to/selfie";;
    # #load "selfie.cma";;
    # (* ... load the theories you want to keep ... *)
    # Selfie.snap "/path/to/session.img";;
    - : bool = false

`Selfie.snap` writes the image (to a temporary file, which is then renamed,
so a failed checkpoint never replaces a good image, and a running session can
update its own image) and returns `false`. The image is an
executable: run it to continue the session from the point of the checkpoint,
where `Selfie.snap` now returns `true`:

    $ /path/to/session.img

An image only works with the
libraries that were loaded when it was written (same OCaml, same HOL Light
build, same shared libraries), so resume it on the machine that wrote it. To use `gettimeofday` and similar calls in
the resumed session, run both the original and the image without ASLR:

    $ setarch x86_64 -R /path/to/hol-light/hol.sh
    $ setarch x86_64 -R /path/to/session.img

Things to know:

- x86-64 only (the code uses `arch_prctl`, the `syscall` instruction and
  x86 assembly).
- The program must be single-threaded when it is checkpointed. Only one
  thread-local-storage register (`FS`) is saved.
- The image contains the whole address space, including libc and the other
  shared libraries, so it is as large as the process. It is only valid on a
  machine with the same kernel behaviour, and it is safest to resume it where
  it was written.
- The vDSO is not saved, so calls like `gettimeofday` can crash in the resumed
  process unless ASLR is off for both runs (`setarch x86_64 -R`).
- The arguments and environment of the resumed process are those of the
  original one, not of the process that starts the image.
- Open files and other kernel objects (sockets, pipes, ...) are not restored.
  Input that was buffered for stdin when the image was taken is dropped, but
  the toplevel still runs the rest of the line that `Selfie.snap` is on: put
  `Selfie.snap` last on its line.
- The stack segment of the image leaves room for the stack to grow to
  `RLIMIT_STACK` (at most 1 GB if it is unlimited), as far as the mappings
  below the stack allow. The room is a hole in the file, not data.


### macOS (arm64)

**How to build selfie.**

1. Apply the patch to HOL Light:

       $ cd /path/to/hol-light
       $ git apply /path/to/selfie/hol/hol-light-selfie.patch

2. Build HOL Light with `HOLLIGHT_SELFIE` set to the selfie directory (and
   `HOLLIGHT_USE_MODULE=1` if you want it):

       $ make HOLLIGHT_SELFIE=/path/to/selfie

   `make` runs `hol/mkhol.sh` in place of the usual link command of
   `ocaml-hol`. selfie is compiled for the OCaml of HOL Light's opam switch,
   in `selfie-build/` in the HOL Light directory. Nothing is written to the
   selfie directory.

**How to use selfie.**

Use HOL Light's own `hol.sh`. In the toplevel, take a checkpoint:

    $ /path/to/hol-light/hol.sh
    # (* ... load the theories you want to keep ... *)
    # Selfie.snap "/path/to/session.img";;
    - : bool = false

`Selfie.snap` writes the image (to a temporary file, which is then renamed)
and returns `false`. To resume it, possibly after a reboot:

    $ /path/to/hol-light/hol.sh -restore /path/to/session.img

The session continues from the checkpoint. The environment
variables are those of the new process. Input that was buffered for stdin when
the image was taken is dropped.

Things to know:

- An image can only be resumed by the `ocaml-hol` that wrote it (this is
  checked with its `LC_UUID`). Rebuilding HOL Light, or building it again with
  another setting, relinks `ocaml-hol` and invalidates old images.
- The program must be single-threaded when it is checkpointed.
- Open files other than stdin, stdout and stderr are not restored.
- `SELFIE_DISABLE=1` runs the program without selfie (checkpoints then fail).
- `tools/cacheptrs.py <image>` lists the words of an image that point into the
  dyld shared cache, which moves at every boot. It checks that an image does
  not depend on the current boot.

See [docs/design.md](docs/design.md) for how it works. It is tested with OCaml
4.14.0 and 5.5.2 on macOS 15 and 26 (Apple silicon).

## Tests and CI

    test/run.sh [-v] [-j jobs] [-w workdir] <HOL Light dir> [<suite> | <suite>/<topic>]...

runs the tests in parallel, each in a work directory of its own, and prints
one line per test (with `-v`, also the log of each failed test). A test is a script `test/<suite>/<topic>.sh`:

- `test/basics/`: checkpoint a built HOL Light and resume it. `state` (values
  and theorems survive), `prove` (new proofs after the resume), `twice`
  (checkpoint a resumed session and resume that), `reuse` (resume the same
  image twice), `grow` (a 190 MB heap survives; the resumed session allocates
  more and runs the GC), `load` (library files loaded before the checkpoint
  and after the resume).
- `test/linux/` (Linux): edge cases of the Linux port. `stdin` (input
  buffered before the checkpoint is not run again by the image), `existing`
  (checkpoint over an existing file), `failed` (a failed checkpoint keeps the
  old image), `stack-unlimited`, `stack-smaller`, `stack-larger` (checkpoints
  with an unlimited stack, or with a stack limit other than the original
  one's), `running` (a resumed session checkpoints onto its own image) and
  `process` (environment, `gettimeofday`, child processes and shared libraries
  after the resume).
- `test/s2n-bignum/` (macOS): longer tests with s2n-bignum's
  `arm/proofs/base.ml` loaded. They need a checkout of s2n-bignum in
  `S2N_BIGNUM`, and are skipped without it.

To add a test, add `test/<suite>/<topic>.sh` (see `test/lib.sh`). On macOS,
HOL Light must have been built with `HOLLIGHT_SELFIE`. On Linux, run the tests
with the OCaml that HOL Light was built with: if HOL Light has no local opam
switch, activate its switch first (`test/run.sh` stops if `ocamlc` and
`ocaml-hol` are not the same OCaml version).

GitHub Actions runs `test/run.sh` on Linux x86-64 and macOS arm64 with OCaml
4.14 and 5.5 (`.github/workflows/ci.yml`).

[docs/design.md](docs/design.md) explains how both ports work, and `NOTES`
has hacking notes.
