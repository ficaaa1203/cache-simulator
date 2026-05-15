#ifndef CACHE_H
#define CACHE_H

#include <stdint.h>
#include <stdbool.h>

// ====================================================================
// Cache configuration (from project spec)
// ====================================================================
// Cache:        32 KiB, 4-way set associative
// Block:        8 words = 32 bytes
// Word:         32 bits = 4 bytes
// Main memory:  8 MiB
// Addressing:   word-addressable
// Policies:     write-back, write-allocate, LRU replacement
// ====================================================================

#define WORD_SIZE_BITS    32
#define WORD_SIZE_BYTES   4

#define CACHE_SIZE_BYTES  (32 * 1024)        // 32 KiB
#define BLOCK_WORDS       8
#define BLOCK_SIZE_BYTES  (BLOCK_WORDS * WORD_SIZE_BYTES)  // 32 bytes
#define ASSOCIATIVITY     4                  // 4-way

#define NUM_BLOCKS        (CACHE_SIZE_BYTES / BLOCK_SIZE_BYTES)  // 1024
#define NUM_SETS          (NUM_BLOCKS / ASSOCIATIVITY)           // 256

#define MEM_SIZE_BYTES    (8 * 1024 * 1024)  // 8 MiB
#define MEM_SIZE_WORDS    (MEM_SIZE_BYTES / WORD_SIZE_BYTES)     // 2,097,152

// Address breakdown (word address, 21 bits)
// | TAG (10) | INDEX (8) | OFFSET (3) |
#define OFFSET_BITS       3
#define INDEX_BITS        8
#define TAG_BITS          10
#define ADDR_BITS         (OFFSET_BITS + INDEX_BITS + TAG_BITS)  // 21

#define OFFSET_MASK       ((1u << OFFSET_BITS) - 1)
#define INDEX_MASK        ((1u << INDEX_BITS)  - 1)

// ====================================================================
// Data structures
// ====================================================================

typedef struct {
    bool     valid;
    bool     dirty;
    uint32_t tag;
    uint32_t lru_age;   // larger = older (least recently used)
    uint32_t data[BLOCK_WORDS];
} CacheLine;

typedef struct {
    CacheLine ways[ASSOCIATIVITY];
} CacheSet;

typedef struct {
    uint64_t reads;
    uint64_t writes;
    uint64_t hits;
    uint64_t misses;
    uint64_t writebacks;
    uint64_t evictions;
} CacheStats;

// ====================================================================
// API
// ====================================================================

void cache_init(void);
void cache_read(uint32_t word_addr);
void cache_write(uint32_t word_addr);
void cache_print_stats(void);

#endif // CACHE_H