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

clean:
	rm -f *.o *.a *.cm[ioa] snap
else
ifeq (.dev,$(wildcard .dev))
	CFLAGS += $(DEBUG)
	LDFLAGS += $(DEBUG)
	BLD += selfie
endif

all: $(BLD)

selfie: $(SLIB) test.o
	$(CC) $(LDFLAGS) $^ -o $@

$(LIB): selfie.h

caml_snap.o: caml_snap.c
	$(CC) $(CFLAGS) -I `ocamlc -where` -c $^

dllcaml_selfie.so: caml_snap.o $(SLIB)
	$(CC) -shared -o $@ $^

selfie.cma: selfie.ml dllcaml_selfie.so
	ocamlc -c selfie.ml
	ocamlc -a -o $@ selfie.cmo -dllpath `pwd` -dllib -lcaml_selfie -dllib -lunix
	@test ! -f .dev || \
	{ echo ''; \
	  echo '*******************************'; \
	  echo '  WARNING: -fsanitize might make the ocaml lib unusable'; \
	  echo '  To rebuild: rm -f .dev; make clean $@'; \
	  echo '*******************************'; }

clean:
	rm -f *.o *.so *.cm[ioa] selfie snap
endif

.PHONY: default all clean
