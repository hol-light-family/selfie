LIB = selfie.o
BLD = $(LIB)

DEBUG = -g -fsanitize=undefined -Wall --pedantic
CFLAGS += -std=c99 -D_DEFAULT_SOURCE

ifeq (.dev,$(wildcard .dev))
	CFLAGS += $(DEBUG)
	LDFLAGS += $(DEBUG)
	BLD += selfie
endif

all: $(BLD)

selfie: $(LIB) test.o
	$(CC) $(LDFLAGS) $^ -o $@

$(LIB): selfie.h

clean:
	rm -f *.o selfie snap

.PHONY: all clean
