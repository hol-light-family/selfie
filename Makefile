BIN = selfie
OBJ = selfie.o

SAN = -fsanitize=undefined # address kind of does not work here...
CFLAGS += -g -std=c99 -Wall --pedantic -D_DEFAULT_SOURCE $(SAN)
LDFLAGS += -g $(SAN)

all: $(BIN)

$(BIN): $(OBJ)
	$(CC) $(LDFLAGS) $^ -o $@

clean:
	rm -f *.o $(BIN) snap

.PHONY: all clean
