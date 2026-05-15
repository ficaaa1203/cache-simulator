# Cache Simulator

A behavioral simulator of a 32 KiB, 4-way set associative cache written in C.

## Specification

| Parameter         | Value                          |
|-------------------|--------------------------------|
| Cache size        | 32 KiB                         |
| Associativity     | 4-way set associative          |
| Block size        | 8 words (32 bytes)             |
| Word size         | 32 bits                        |
| Main memory       | 8 MiB                          |
| Addressable unit  | Word                           |
| Write policy      | Write-back, write-allocate     |
| Replacement       | LRU (Least Recently Used)      |

### Derived parameters

- Number of blocks: 1,024
- Number of sets: 256
- Address width: 21 bits (word-addressed)
- Tag / Index / Offset: **10 / 8 / 3 bits**

```
| TAG (10) | INDEX (8) | OFFSET (3) |
  bits 20:11   bits 10:3    bits 2:0
```

## Build & Run

```bash
make          # build and run on trace.txt
make build    # just compile
make clean    # remove build output
```

To run with a custom trace file:

```bash
./cache_sim path/to/your_trace.txt
```

## Trace file format

Plain text. One memory access per line:

```
R 0x000123        # read from word address 0x123
W 0x000456        # write to word address 0x456
```

- `R` / `r` — read
- `W` / `w` — write
- Addresses can be hex (`0x...`), decimal, or octal
- Lines starting with `#` are treated as comments
- Blank lines are ignored

## Statistics reported

- Total accesses, reads, writes
- Hits, misses, hit rate, miss rate
- Number of evictions
- Number of write-backs (dirty evictions)

## Files

- `cache.h` — cache parameters and data structures
- `cache.c` — simulator implementation (LRU, write-back, write-allocate)
- `trace.txt` — example trace exercising all cache behaviors
- `Makefile` — build automation

## Author

Andrei — Computer Engineering, UPT