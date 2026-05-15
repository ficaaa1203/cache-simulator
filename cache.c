#include "cache.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

// The cache itself: 256 sets, each with 4 ways
static CacheSet  cache[NUM_SETS];
static CacheStats stats;

// Global LRU "clock" — incremented on every access so we can track recency.
// The least recently used way has the smallest access timestamp.
// We use uint64_t so it can't realistically overflow.
static uint64_t access_counter = 0;

// ====================================================================
// Address decoding
// ====================================================================
static inline uint32_t addr_offset(uint32_t addr) {
    return addr & OFFSET_MASK;
}
static inline uint32_t addr_index(uint32_t addr) {
    return (addr >> OFFSET_BITS) & INDEX_MASK;
}
static inline uint32_t addr_tag(uint32_t addr) {
    return addr >> (OFFSET_BITS + INDEX_BITS);
}

// ====================================================================
// Initialization
// ====================================================================
void cache_init(void) {
    memset(cache, 0, sizeof(cache));
    memset(&stats, 0, sizeof(stats));
    access_counter = 0;
}

// ====================================================================
// LRU helpers
// ====================================================================
// Find the way (0..3) within a set that is least recently used.
// A "free" (invalid) way is always preferred over a valid one.
static int find_lru_way(CacheSet *set) {
    // First pass: any invalid way?
    for (int w = 0; w < ASSOCIATIVITY; w++) {
        if (!set->ways[w].valid) return w;
    }
    // All ways valid — pick the one with the smallest lru_age timestamp.
    int    lru_way = 0;
    uint64_t oldest = set->ways[0].lru_age;
    for (int w = 1; w < ASSOCIATIVITY; w++) {
        if (set->ways[w].lru_age < oldest) {
            oldest  = set->ways[w].lru_age;
            lru_way = w;
        }
    }
    return lru_way;
}

// Mark a way as most-recently-used by giving it the latest timestamp.
static void touch(CacheLine *line) {
    line->lru_age = ++access_counter;
}

// ====================================================================
// Core access routine — called by both read and write
// ====================================================================
// is_write = true  -> store  (sets the dirty bit on the line)
// is_write = false -> load
static void access(uint32_t word_addr, bool is_write) {
    uint32_t  tag   = addr_tag(word_addr);
    uint32_t  idx   = addr_index(word_addr);
    CacheSet *set   = &cache[idx];

    // ----- Look for a hit -----
    for (int w = 0; w < ASSOCIATIVITY; w++) {
        CacheLine *line = &set->ways[w];
        if (line->valid && line->tag == tag) {
            // HIT
            stats.hits++;
            if (is_write) line->dirty = true;
            touch(line);
            return;
        }
    }

    // ----- MISS -----
    stats.misses++;

    int        victim_way  = find_lru_way(set);
    CacheLine *victim_line = &set->ways[victim_way];

    // If the victim was valid and dirty, we must write it back to memory
    // (write-back policy). Since this is a behavioral simulator we don't
    // actually move data anywhere — we just count the writeback.
    if (victim_line->valid) {
        stats.evictions++;
        if (victim_line->dirty) {
            stats.writebacks++;
        }
    }

    // Write-allocate: bring the new block into the cache on a miss
    // (for both reads AND writes). We don't simulate the memory contents,
    // just the block-level metadata.
    victim_line->valid = true;
    victim_line->dirty = is_write;   // if it's a store, the new block is dirty
    victim_line->tag   = tag;
    // (data[] left as-is — we don't model values, only hits/misses)
    touch(victim_line);
}

// ====================================================================
// Public API
// ====================================================================
void cache_read(uint32_t word_addr) {
    stats.reads++;
    access(word_addr, false);
}

void cache_write(uint32_t word_addr) {
    stats.writes++;
    access(word_addr, true);
}

// ====================================================================
// Stats output
// ====================================================================
void cache_print_stats(void) {
    uint64_t total = stats.hits + stats.misses;
    double   hit_rate  = total ? (100.0 * stats.hits   / total) : 0.0;
    double   miss_rate = total ? (100.0 * stats.misses / total) : 0.0;

    printf("\n");
    printf("=====================================================\n");
    printf("            CACHE SIMULATION RESULTS                 \n");
    printf("=====================================================\n");
    printf(" Configuration:\n");
    printf("   Cache size       : %d KiB\n",  CACHE_SIZE_BYTES / 1024);
    printf("   Associativity    : %d-way\n",  ASSOCIATIVITY);
    printf("   Block size       : %d words (%d bytes)\n",
                                  BLOCK_WORDS, BLOCK_SIZE_BYTES);
    printf("   Number of sets   : %d\n",      NUM_SETS);
    printf("   Address bits     : %d  (tag=%d, index=%d, offset=%d)\n",
                                  ADDR_BITS, TAG_BITS, INDEX_BITS, OFFSET_BITS);
    printf("   Write policy     : write-back, write-allocate\n");
    printf("   Replacement      : LRU\n");
    printf("-----------------------------------------------------\n");
    printf(" Access counts:\n");
    printf("   Total accesses   : %llu\n", (unsigned long long)total);
    printf("   Reads            : %llu\n", (unsigned long long)stats.reads);
    printf("   Writes           : %llu\n", (unsigned long long)stats.writes);
    printf("-----------------------------------------------------\n");
    printf(" Performance:\n");
    printf("   Hits             : %llu  (%.2f%%)\n",
                                  (unsigned long long)stats.hits, hit_rate);
    printf("   Misses           : %llu  (%.2f%%)\n",
                                  (unsigned long long)stats.misses, miss_rate);
    printf("   Evictions        : %llu\n", (unsigned long long)stats.evictions);
    printf("   Write-backs      : %llu\n", (unsigned long long)stats.writebacks);
    printf("=====================================================\n");
}

// ====================================================================
// main: read trace file, dispatch reads/writes, print stats
// ====================================================================
int main(int argc, char *argv[]) {
    const char *trace_path = (argc > 1) ? argv[1] : "trace.txt";

    FILE *fp = fopen(trace_path, "r");
    if (!fp) {
        fprintf(stderr, "Error: cannot open trace file '%s'\n", trace_path);
        return 1;
    }

    cache_init();

    char     op;
    uint32_t addr;
    int      line_no = 0;
    char     linebuf[256];

    while (fgets(linebuf, sizeof(linebuf), fp)) {
        line_no++;
        // Skip blank lines and comments
        if (linebuf[0] == '\n' || linebuf[0] == '#') continue;

        if (sscanf(linebuf, " %c %i", &op, &addr) != 2) {
            fprintf(stderr, "Warning: skipping malformed line %d\n", line_no);
            continue;
        }

        if (addr >= MEM_SIZE_WORDS) {
            fprintf(stderr, "Warning: addr 0x%X out of range on line %d\n",
                    addr, line_no);
            continue;
        }

        switch (op) {
            case 'R': case 'r': cache_read(addr);  break;
            case 'W': case 'w': cache_write(addr); break;
            default:
                fprintf(stderr, "Warning: unknown op '%c' on line %d\n",
                        op, line_no);
        }
    }

    fclose(fp);
    cache_print_stats();
    return 0;
}