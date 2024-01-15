SLIB = selfie.o
BLD = $(SLIB)

DEBUG = -g -fsanitize=undefined -Wall --pedantic
CFLAGS += -std=c99 -D_DEFAULT_SOURCE -fpic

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

.PHONY: default all clean
