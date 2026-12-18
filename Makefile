# Build the selfie library for OCaml (selfie.cma) and run the tests.
#
#   make                  build selfie.cma (needs ocamlc in PATH)
#   make test HOLLIGHT=~/hol-light
#                         run the tests (in parallel) on a built HOL Light
#   make hol HOLLIGHT=~/hol-light
#                         macOS only: rebuild HOL Light with ocaml-hol linked
#                         with selfie (needs hol/hol-light-selfie.patch)
#   make clean

HOLLIGHT ?= $(HOME)/hol-light

SLIB = selfie.o
BLD = $(SLIB)

DEBUG = -g -fsanitize=undefined -Wall --pedantic
CFLAGS += -std=c99 -D_DEFAULT_SOURCE -fpic

UNAME := $(shell uname -s)

ifeq ($(UNAME),Darwin)
# See selfie_macos.c. The C stubs and the OCaml runtime must be linked
# statically, so only custom runtimes (ocamlc -custom) are supported.
CFLAGS = -std=c99 -O2 -Wall -fno-builtin -fno-stack-protector
OCAMLWHERE = $(shell ocamlc -where)

all: libcaml_selfie.a selfie.cma

selfie_macos.o: selfie_macos.c selfie.h
	$(CC) $(CFLAGS) -c selfie_macos.c

caml_snap_macos.o: caml_snap_macos.c selfie.h
	$(CC) $(CFLAGS) -I $(OCAMLWHERE) -c caml_snap_macos.c

libcaml_selfie.a: selfie_macos.o caml_snap_macos.o
	rm -f $@
	ar rcs $@ $^

selfie.cma: selfie.ml libcaml_selfie.a
	ocamlc -c selfie.ml
	ocamlc -a -o $@ selfie.cmo -custom -cclib -lcaml_selfie -ccopt -L`pwd`

hol:
	$(MAKE) -C "$(HOLLIGHT)" HOLLIGHT_SELFIE="$(CURDIR)"

clean:
	rm -f *.o *.a *.cm[ioa] snap
else
# arm64: selfie() and caml_snap() are entered before the checkpoint and
# return after the resume, in a process that exec gave new pointer
# authentication keys. A return address signed with the old keys fails to
# authenticate (SIGILL), so these files must be built without pac-ret,
# whatever CFLAGS says.
ifneq ($(filter aarch64 arm64,$(shell uname -m)),)
override CFLAGS += -mbranch-protection=none
endif
ifeq (.dev,$(wildcard .dev))
	CFLAGS += $(DEBUG)
	LDFLAGS += $(DEBUG)
	BLD += selfie
endif

all: $(BLD) selfie.cma

selfie: $(SLIB) test.o
	$(CC) $(LDFLAGS) $^ -o $@

$(SLIB) test.o caml_snap.o: selfie.h

caml_snap.o: caml_snap.c
	$(CC) $(CFLAGS) -I `ocamlc -where` -c $<

dllcaml_selfie.so: caml_snap.o $(SLIB)
	$(CC) -shared -o $@ $^

# The stub library does not depend on libunix (its name differs between
# OCaml versions), so unix.cma does not need to be loaded first.
selfie.cma: selfie.ml dllcaml_selfie.so
	ocamlc -c selfie.ml
	ocamlc -a -o $@ selfie.cmo -dllpath `pwd` -dllib -lcaml_selfie
	@test ! -f .dev || \
	{ echo ''; \
	  echo '*******************************'; \
	  echo '  WARNING: -fsanitize might make the ocaml lib unusable'; \
	  echo '  To rebuild: rm -f .dev; make clean $@'; \
	  echo '*******************************'; }

hol: all
	@echo "Linux: use HOL Light's own hol.sh, then in the toplevel:"
	@echo '  #directory "$(CURDIR)";; #load "selfie.cma";; Selfie.snap "x.img";;'

clean:
	rm -f *.o *.so *.cm[ioa] selfie snap
endif

test:
	test/run.sh "$(HOLLIGHT)"

.PHONY: default all clean hol test
