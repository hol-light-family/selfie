# How selfie works

selfie takes a snapshot of a running process from inside the process. The call
returns twice: once in the original process after the snapshot has been
written, and once in a process that resumes from the snapshot, possibly much
later.

There are two operating systems that selfie supports: Linux and macOS.
The two ports differ a lot. The Linux version (`selfie.c`) writes the whole
address space as an executable file. The macOS version (`selfie_macos.c`)
writes only the memory that belongs to the program and resumes it inside a
fresh run of the same executable. The sections below describe each. For usage
of the macOS version with HOL Light, see the macOS section of `README.md`.

## Linux (x86-64, arm64)

### Idea

A snapshot is a program that you can run. `selfie(fd)` writes an ELF
executable in which every readable mapping of the process is a loadable
segment at its original address. When the kernel runs that file, it recreates
the memory of the process, and a small entry stub puts back the registers.

### Taking the snapshot

1. `collectfiles()` lists `/proc/self/fd` and records every open descriptor
   other than stdin, stdout and stderr (at most 1024). For a regular file
   other than the image, it also records its path (from the `/proc/self/fd`
   link, kept only if `stat` of the path gives the same file, which leaves
   out deleted files), its flags (`F_GETFL`, `F_GETFD`) and its offset. This
   is done first because `opendir` allocates memory, which could change the
   mappings.
2. `readmaps()` reads `/proc/self/maps`. Each line gives an address range and
   its permissions. The `[vdso]`, `[vvar]` and `[vvar_vclock]` mappings and
   mappings without read permission are not dumped. The ranges that have no
   permission at all (such as the address space that the OCaml 5 runtime
   reserves for its heap) are recorded in a table (`none`), because they have
   no contents but must exist again in the resumed process.
3. `setjmp` saves the callee-saved registers and the stack pointer. The return
   value 0 is the original process. A later `longjmp` makes the same call
   return 1.
4. The state that is not in memory is recorded in static variables, which are
   part of the dump: the thread pointer (thread-local storage: the `FS` base
   on x86-64, read with `arch_prctl`; `TPIDR_EL0` on arm64, read with `mrs`),
   the signal dispositions (`sigaction` for every signal) and
   the stack position (`stkptr`).
5. `dumpelf()` writes an ELF header (`ET_EXEC`, `EM_X86_64` or
   `EM_AARCH64`) with one `PT_LOAD` program header per mapping, followed by
   the mapping contents, aligned to the kernel's page size (`sysconf`; arm64
   kernels can use 4, 16 or 64 KB pages, but only 4 KB is tested). The flags (read, write, execute) come from the
   permissions of the mapping. The stack segment is extended downward
   (`stksize()`) so that the resumed stack can grow as before: to
   `RLIMIT_STACK` (1 GB if it is unlimited), but never less than the current
   stack mapping (a stack restored from an image can be larger than the
   current limit) and never closer than the kernel's guard gap (256 pages,
   1 MB with 4 KB pages) to the
   mapping below (in a resumed process, the libraries are where the original
   kernel put them for the original limit). The extension reads as zeros and
   is left as a hole in the file (`lseek`).
6. The entry point of the file is the address of a short assembly stub, taken
   with a `leaq` (x86-64) or an `adr` (arm64) of a label inside `entry()`.
7. The OCaml binding (`caml_snap.c`) writes the image to `<path>.tmp` and
   renames it to `<path>` when it is complete, so that a failed snapshot never
   replaces a good image, the image is always a new 0755 file, and a running
   image can be replaced (it cannot be opened for writing, `ETXTBSY`).

### Resuming

The kernel maps the segments of the file at their old addresses. The ELF has
no interpreter entry, so `ld.so` does not run: libc, `ld.so` and the other
libraries are already in the image, together with the heap and the stack. The
stub then does the following.

1. It loads the stack pointer (`rsp`, `sp`) from `stkptr`, with some slack
   space below it, and jumps to `resume()`.
2. `resume()` restores the thread pointer: `FS` with
   `arch_prctl(ARCH_SET_FS)` (a raw `syscall`), or `TPIDR_EL0` with `msr`
   (it is writable from user mode; the kernel sets it to 0 at exec). This has
   to be the first step, since libc functions use thread-local storage (on
   x86-64, also for the stack protector canary).
3. It calls `brk(0)`. glibc caches the current program break, and the
   kernel's break of the new process is different.
4. It reinstalls the saved signal handlers and maps again the ranges of the
   `none` table with `PROT_NONE`.
5. It reads the stack contents from the file again (`stkrestore()` opens
   `/proc/self/exe`). The kernel put the new process's arguments, environment
   and auxiliary vector at the top of the stack, which overwrote the top of
   the restored stack. Everything from `stkptr` up is written back.
6. `restorefiles()` opens the recorded files again by path, with their access
   mode and status flags (without `O_CREAT` and `O_TRUNC`; opened with
   `O_NONBLOCK` and checked to be a regular file, so that a FIFO that took
   the place of a file does not block), moves each one to its old descriptor
   with `dup2` (replacing whatever the new process inherited there), and sets
   its status flags, close-on-exec flag and offset. OCaml channels keep their
   buffers in the heap, which is in the image, so the kernel offset is all
   that a channel needs. Every other recorded descriptor (not a regular file,
   or one that cannot be opened again) is closed: the program still holds its
   number, which must not refer to a descriptor that the new process
   inherited.
7. `longjmp` returns into the `setjmp` in `selfie()`, with value 1.
8. In `caml_snap.c`, the input buffered in the OCaml channel of stdin is
   dropped: it was read from the stdin of the old process. (The toplevel keeps
   the rest of the current line in its own buffer, which is not dropped.)

### Limits

- The vDSO (`gettimeofday`, `getcpu`, ...) is not preserved. With ASLR on, these
  calls can crash in the resumed process. `NOTES` suggests disabling ASLR
  (`setarch $(uname -m) -R`).
- The process must be single-threaded, since only one thread pointer is saved.
- Only regular files are opened again, and by path: a file that was changed
  since the checkpoint is seen as it is now. Descriptors that shared an open
  file description (`dup`) get one each, with its own offset, and file locks
  are not taken again. Other kernel objects (sockets, pipes, devices, ...)
  are not restored.
- arm64 pointer authentication: the kernel gives each exec new keys, so a
  return address that was signed (`paciasp`) before the checkpoint fails to
  authenticate after the resume. `selfie()` and `caml_snap()` are running at
  the checkpoint and return after the resume, so they are declared with
  `SELFIE_NOPAC` (`selfie.h`), `__attribute__((target("branch-protection=none")))`,
  which holds whatever `CFLAGS` says. `resume()` is declared without a stack
  protector (`SELFIE_NOSSP`): on x86-64 the canary is read through `FS`,
  which is 0 until `resume()` sets it. The frames below them (the OCaml interpreter, `main`, libc's
  start code) do not return while the program runs, unless the checkpoint is
  taken inside a callback from C: the runtime's callback frames then return
  after the resume, and must not be signed either.
- Architecture-specific parts: the thread pointer (`arch_prctl` and the
  `syscall` instruction on x86-64, `mrs`/`msr` on arm64), the entry stub and
  `e_machine`.

## macOS (arm64)

### Why the Linux method does not work

- macOS has no static executables. A process always starts through `dyld`, and
  the kernel will not load an image that contains `libSystem`.
- `libSystem` and the other system libraries are in the dyld shared cache, which
  is mapped at a different address after each reboot. Pointers into it are
  valid for one boot only.
- Some process state is held by the kernel and by `libSystem` and cannot be
  written back from user space: Mach ports, per-process random values, the
  thread pointer (`tpidrro_el0` is read-only in user mode).

So a macOS image does not contain the whole process. It contains the memory
that belongs to the program, and it is resumed by a fresh run of the same
executable in which `dyld` and `libSystem` have initialised themselves
normally.

### What is in the image

- **The zone**: a range of address space at a fixed address (`0x280000000000`).
  `malloc`, `free`, `calloc`, `realloc`, `posix_memalign` and anonymous `mmap`
  are replaced by versions that allocate from the zone. This only affects code
  linked into the executable (the OCaml runtime, the C stubs): with macOS's
  two-level namespaces, the calls that `libSystem` makes internally still go to
  the system allocator. The zone also holds the C stack the program
  runs on and the block of thread-local variables of the main thread.
- **The sections `__data`, `__bss` and `__common` of the executable.**
- **The registers** `x19`-`x30`, `sp` and `d8`-`d15` (`selfie_ctx_save`).
- **Process state** that can be set again by system calls: the signal
  dispositions, the signal mask, the alternate signal stack and the working
  directory.
- **The `setjmp` pointer-munging token** and the **stack-protector guard**:
  libSystem generates both at random for each process. Restored memory holds
  values derived from them (saved `jmp_buf`s, canaries in stack frames), so
  the old values are written back (the token is thread-specific data slot 7,
  the guard is `__stack_chk_guard`). A header at the start of the file also
  records the executable's `LC_UUID` and the shared cache range.

For the OCaml runtime, the zone contains the OCaml heap, the runtime's own
tables, the bytecode and the interpreter stack. Everything that the program
computed is in it.

### Starting the program

`selfie_start()`, called from the `main()` in `caml_snap_macos.c`, does the
following.

1. If ASLR is on, it re-executes the program with `posix_spawn` and the
   `_POSIX_SPAWN_DISABLE_ASLR` flag, so that the executable is always at
   `0x100000000`. Code and data addresses stored in the image then stay valid.
2. It remembers the section layout and a copy of `__data` as `dyld` left it
   (`initdata`).
3. It moves the main thread's thread-local-variable block into the zone. Compiled
   code caches the addresses of thread-local variables, e.g. in stack frames,
   so the block has to be at the same address after a restore. `dyld` keeps the
   block's address in the thread-specific data slot of the image's key, which
   is how it is moved.
4. If `SELFIE_RESTORE` is set, it restores the image (below). Otherwise it
   allocates a stack in the zone and runs the program on it.

### Taking the snapshot

`selfie_snapshot(path)` checks that it can be done, then saves the registers
and writes the image to `path.tmp`, which is renamed to `path` at the end so
that a failed snapshot never replaces a good one.

It refuses to snapshot if ASLR is on, if the program is not running on the zone
stack, if there is more than one thread (`task_threads`), or if a library that
is not part of the shared cache was loaded with `dlopen` after startup, since
such a library would be missing in the new process.

The zone is listed with `mach_vm_region`. Pages that are all zero are
skipped, so the image is much smaller than the zone.

### Restoring

1. The header is checked: magic, version, the executable's `LC_UUID`, its load
   address and the section layout.
2. The sections of the executable are written back. For `__data`, only words that
   the program changed since startup are written (compared with `initdata`).
   The unchanged words keep the fresh values that `dyld` computed in this
   process, which may point into the shared cache at its new location. A
   changed word that points into the old shared cache range is moved by the
   difference between the old and the new cache base.
3. Each region of the zone is mapped at its old address and filled from the
   image. `__bss` includes the allocator state, so the allocator continues
   where it stopped.
4. The thread-local block is set to its saved address, the signal state, the
   working directory, the munging token and the guard are put back, and
   `selfie_ctx_load` loads the registers and returns into `selfie_snapshot`
   with value 1.

On the OCaml side (`caml_snap_macos.c`), `Selfie.snap` releases the runtime lock
around the snapshot, since its owner thread differs after a restore. After a
restore, it recreates the locale object that the runtime keeps from
`newlocale`, because that comes from the system allocator, and drops input that
was buffered for stdin in the old process.

### Libraries

Memory allocated by a library through the system `malloc`, and the data of a
library loaded with `dlopen`, are not in the image. OCaml stub libraries have
to be linked into the executable, and `dlopen` of a stub library listed in
`selfie_static_dlls` returns the main program, which has the same primitives.
`hol/mkhol.sh` links gmp (zarith) and pcre2 (camlp5) statically and generates
that list.

### Rebooting

An image contains no pointer to `libSystem` that the restore uses, apart from
the fresh `__data` values described above, so the shared cache moving should
not matter. `tools/cacheptrs.py` lists the words of an image that point into
the shared cache. For the HOL Light images with `base.ml` loaded, all of them
were in unused memory. Restoring after a real reboot has not been tested.

### Limits

- arm64 only: the register save and restore, the thread-pointer handling and the
  16 KB page size are arm64 specific. Everything else is macOS specific
  rather than architecture specific.
- The program must be single-threaded, and an image only works with the
  executable that wrote it (rebuilding it invalidates old images).
- Open files other than stdin, stdout and stderr are not restored.
- Memory from the system allocator that is referenced by the image is not saved.

## Differences in short

| | Linux | macOS |
|---|---|---|
| Image | ELF executable with all mappings | Own format, zone and data sections only |
| Resumed by | The kernel loads the image | A fresh run of the same executable |
| libc / libSystem | Part of the image | Fresh in the new process |
| Memory map from | `/proc/self/maps` | `mach_vm_region` and a private zone |
| Thread pointer | `arch_prctl(ARCH_SET_FS)` (x86-64), `msr tpidr_el0` (arm64) | Not settable; thread-local block is moved to the zone |
| Open files | Regular files opened again by path, others closed | Only stdin, stdout and stderr |
| Needs ASLR off | For the vDSO | Always (the executable address) |
| Survives reboot | Not tested here | Designed to, not yet tested |
