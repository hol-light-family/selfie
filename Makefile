BIN = selfie
OBJ = selfie.o

CFLAGS = -Wall -std=c99 -fsanitize=undefined
LDFLAGS = -fsanitize=undefined

all: $(BIN)

$(BIN): $(OBJ)
	$(CC) $(LDFLAGS) $^ -o $@

clean:
	rm -f *.o $(BIN)

.PHONY: all clean
