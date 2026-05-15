# Build & run:    make
# Just compile:   make build
# Run only:       make run
# Clean:          make clean

CC      = clang
CFLAGS  = -Wall -Wextra -O2 -std=c11
SRC     = cache.c
OUT     = cache_sim
TRACE   = trace.txt

all: run

build: $(OUT)

$(OUT): $(SRC) cache.h
	$(CC) $(CFLAGS) -o $(OUT) $(SRC)

run: build
	./$(OUT) $(TRACE)

clean:
	rm -f $(OUT)