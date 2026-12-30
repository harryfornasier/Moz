// A program for Linux that calculates a lot, and prints what came out.  The build runs it on a
// real processor.  Moz runs it with the translator when it saves a report, so that one can see
// whether the translator calculates the same on that Mac.
#include <emmintrin.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <mbedtls/aes.h>
#include <mbedtls/bignum.h>
#include <mbedtls/chacha20.h>
#include <mbedtls/ctr_drbg.h>
#include <mbedtls/ecp.h>
#include <mbedtls/gcm.h>
#include <mbedtls/md5.h>
#include <mbedtls/sha1.h>
#include <mbedtls/sha256.h>
#include <mbedtls/sha512.h>

enum { THREADS = 4, ROUNDS = 3000, MAXIMUM = 200 };

typedef struct {
    int count;
    const char *names[MAXIMUM];
    uint64_t sums[MAXIMUM];
} Results;

static uint64_t next(uint64_t *state) {
    *state ^= *state << 13;
    *state ^= *state >> 7;
    *state ^= *state << 17;
    return *state * 0x2545F4914F6CDD1Dull;
}

/// Numbers of all sizes.
static uint64_t some(uint64_t *state) {
    uint64_t x = next(state);
    switch (next(state) >> 61) {
        case 0: return x & 0xff;
        case 1: return (uint32_t)x;
        case 2: return (uint64_t)(int32_t)x;
        case 3: return -(x & 0xff);
        case 4: return 1ull << (x & 63);
        case 5: return (1ull << (x & 63)) - 1;
        default: return x;
    }
}

static uint64_t mix(uint64_t sum, uint64_t x) {
    sum = (sum ^ x) * 0x9E3779B97F4A7C15ull;
    return sum ^ sum >> 29;
}

static void add(Results *results, const char *name, uint64_t sum) {
    if (results->count == MAXIMUM) abort();
    results->names[results->count] = name;
    results->sums[results->count++] = sum;
}

#define REPEAT(name, ...) \
    { \
        uint64_t state = 88172645463325252ull, sum = 1; \
        for (int i = 0; i < ROUNDS; i++) { \
            uint64_t a = some(&state), b = some(&state), c = some(&state); \
            (void)a, (void)b, (void)c; \
            __VA_ARGS__ \
        } \
        add(results, name, sum); \
    }

// Carry, zero, sign, overflow and parity.
#define FLAGS "pushfq; popq %q1"
#define DEFINED 0x8c5

#define PAIR(instruction, type, modifier) \
    REPEAT(instruction, { \
        type x = a; \
        uint64_t f = 0; \
        __asm__ volatile(instruction " %" modifier "2,%" modifier "0; " FLAGS : "+r"(x), "=&r"(f) : "r"((type)b) : "cc"); \
        sum = mix(mix(sum, x), f & DEFINED); \
    })
#define PAIRS(name) PAIR(name "q", uint64_t, "q") PAIR(name "l", uint32_t, "k") PAIR(name "w", uint16_t, "w") PAIR(name "b", uint8_t, "b")

#define CARRY(instruction, type, modifier) \
    REPEAT(instruction, { \
        type x = a; \
        uint64_t f = 0; \
        __asm__ volatile("bt $0,%k3; " instruction " %" modifier "2,%" modifier "0; " FLAGS : "+r"(x), "=&r"(f) : "r"((type)b), "r"((uint32_t)c) : "cc"); \
        sum = mix(mix(sum, x), f & DEFINED); \
    })
#define CARRIES(name) CARRY(name "q", uint64_t, "q") CARRY(name "l", uint32_t, "k") CARRY(name "w", uint16_t, "w") CARRY(name "b", uint8_t, "b")

// Not all flags are defined for these.
#define PLAIN(instruction, type, modifier) \
    REPEAT(instruction, { \
        type x = a; \
        uint8_t f; \
        __asm__ volatile(instruction " %" modifier "2,%" modifier "0; setc %1" : "+r"(x), "=&q"(f) : "r"((type)b) : "cc"); \
        sum = mix(mix(sum, x), f); \
    })
#define PLAINS(name) PLAIN(name "q", uint64_t, "q") PLAIN(name "l", uint32_t, "k") PLAIN(name "w", uint16_t, "w")

#define SHIFT(instruction, type, modifier) \
    REPEAT(instruction, { \
        type x = a; \
        __asm__ volatile(instruction " %%cl,%" modifier "0" : "+r"(x) : "c"((uint8_t)b) : "cc"); \
        sum = mix(sum, x); \
    })
#define SHIFTS(name) SHIFT(name "q", uint64_t, "q") SHIFT(name "l", uint32_t, "k") SHIFT(name "w", uint16_t, "w") SHIFT(name "b", uint8_t, "b")

#define DOUBLE_SHIFT(instruction) \
    REPEAT(instruction, { \
        uint64_t x = a; \
        uint32_t y = (uint32_t)a; \
        __asm__ volatile(instruction "q %%cl,%2,%0; " instruction "l %%cl,%k2,%1" : "+r"(x), "+r"(y) : "r"(b), "c"((uint8_t)c) : "cc"); \
        sum = mix(mix(sum, x), y); \
    })

#define LOCKED(instruction) \
    REPEAT("lock " instruction, { \
        uint64_t x[2] = {a, c}; \
        uint64_t f = 0; \
        __asm__ volatile("lock " instruction " %2,%0; " FLAGS : "+m"(x[0]), "=&r"(f) : "r"(b) : "cc"); \
        sum = mix(mix(mix(sum, x[0]), x[1]), f & DEFINED); \
    })

#define VECTOR(instruction) \
    REPEAT(instruction, { \
        __m128i x = _mm_set_epi64x(a, b), y = _mm_set_epi64x(c, a * 5 + b); \
        uint64_t out[2]; \
        __asm__ volatile(instruction " %1,%0" : "+x"(x) : "x"(y)); \
        _mm_storeu_si128((__m128i *)out, x); \
        sum = mix(mix(sum, out[0]), out[1]); \
    })
#define VECTOR_SHIFT(instruction) \
    REPEAT(instruction, { \
        __m128i x = _mm_set_epi64x(a, b), y = _mm_set_epi64x(c, b % 70); \
        uint64_t out[2]; \
        __asm__ volatile(instruction " %1,%0" : "+x"(x) : "x"(y)); \
        _mm_storeu_si128((__m128i *)out, x); \
        sum = mix(mix(sum, out[0]), out[1]); \
    })
#define VECTOR_WITH(instruction, constant) \
    REPEAT(instruction " " #constant, { \
        __m128i x = _mm_set_epi64x(a, b), y = _mm_set_epi64x(c, a * 5 + b); \
        uint64_t out[2]; \
        __asm__ volatile(instruction " $" #constant ",%1,%0" : "+x"(x) : "x"(y)); \
        _mm_storeu_si128((__m128i *)out, x); \
        sum = mix(mix(sum, out[0]), out[1]); \
    })

// Only ordinary numbers, as the others are not the same on all processors.
#define NUMBERS(instruction, type) \
    REPEAT(instruction, { \
        type p[2] = {(type)(int32_t)a / 997, (type)(int32_t)c / 13}, q[2] = {(type)(int32_t)b / 1009 + (type)0.5, (type)((int32_t)a | 1)}; \
        __m128i x = _mm_setzero_si128(), y = x; \
        uint64_t out[2]; \
        memcpy(&x, p, sizeof p); \
        memcpy(&y, q, sizeof q); \
        if (sizeof(type) == 4) x = _mm_unpacklo_epi64(x, x), y = _mm_unpacklo_epi64(y, y); \
        __asm__ volatile(instruction " %1,%0" : "+x"(x) : "x"(y)); \
        _mm_storeu_si128((__m128i *)out, x); \
        sum = mix(mix(sum, out[0]), out[1]); \
    })
#define ALL_NUMBERS(name) NUMBERS(name "ss", float) NUMBERS(name "sd", double) NUMBERS(name "ps", float) NUMBERS(name "pd", double)

static void instructions(Results *results) {
    PAIRS("add") PAIRS("sub") PAIRS("cmp") PAIRS("xor") PAIRS("and") PAIRS("or") PAIRS("test")
    CARRIES("adc") CARRIES("sbb")
    PLAINS("imul") PLAINS("bt") PLAINS("bts") PLAINS("btr") PLAINS("btc")
    SHIFTS("shl") SHIFTS("shr") SHIFTS("sar") SHIFTS("rol") SHIFTS("ror")
    DOUBLE_SHIFT("shld") DOUBLE_SHIFT("shrd")
    LOCKED("addq") LOCKED("subq") LOCKED("xorq") LOCKED("orq") LOCKED("andq")
    REPEAT("mul", {
        uint64_t low = a, high;
        uint32_t low32 = (uint32_t)a, high32;
        __asm__ volatile("mulq %2" : "+a"(low), "=d"(high) : "r"(b) : "cc");
        __asm__ volatile("mull %2" : "+a"(low32), "=d"(high32) : "r"((uint32_t)b) : "cc");
        sum = mix(mix(mix(mix(sum, low), high), low32), high32);
        __asm__ volatile("imulq %2" : "+a"(low), "=d"(high) : "r"(c) : "cc");
        sum = mix(mix(sum, low), high);
    })
    REPEAT("div", {
        uint64_t by = b | 1, low = a, high = c % by;
        uint32_t by32 = (uint32_t)b | 1, low32 = (uint32_t)a, high32 = (uint32_t)c % by32;
        __asm__ volatile("divq %2" : "+a"(low), "+d"(high) : "r"(by) : "cc");
        __asm__ volatile("divl %2" : "+a"(low32), "+d"(high32) : "r"(by32) : "cc");
        sum = mix(mix(mix(mix(sum, low), high), low32), high32);
        int64_t x = (int64_t)a >> 1;
        int64_t y = (int64_t)(b | 1);
        int64_t rest;
        __asm__ volatile("cqto; idivq %2" : "+a"(x), "=&d"(rest) : "r"(y) : "cc");
        sum = mix(mix(sum, x), rest);
    })
    REPEAT("bit scan", {
        uint64_t low, high;
        __asm__ volatile("bsfq %2,%0; bsrq %2,%1" : "=&r"(low), "=&r"(high) : "r"(a | 1ull << (b & 63)) : "cc");
        sum = mix(mix(sum, low), high);
        __asm__ volatile("bswapq %0; bswapl %k1" : "+r"(a), "+r"(b));
        sum = mix(mix(sum, a), b);
    })
    REPEAT("exchange", {
        uint64_t memory = a, x = b, old = i & 1 ? a : c;
        uint8_t f;
        __asm__ volatile("xchgq %0,%1" : "+m"(memory), "+r"(x));
        sum = mix(mix(sum, memory), x);
        memory = a;
        __asm__ volatile("lock cmpxchgq %3,%0; setz %2" : "+m"(memory), "+a"(old), "=q"(f) : "r"(b) : "cc");
        sum = mix(mix(mix(sum, memory), old), f);
        __asm__ volatile("lock xaddq %1,%0" : "+m"(memory), "+r"(x) : : "cc");
        sum = mix(mix(sum, memory), x);
        uint64_t wide[2] __attribute__((aligned(16))) = {a, b};
        uint64_t low = a, high = i & 1 ? b : c;
        __asm__ volatile("lock cmpxchg16b %0; setz %3" : "+m"(wide), "+a"(low), "+d"(high), "=q"(f) : "b"(c), "c"(a) : "cc");
        sum = mix(mix(mix(mix(mix(sum, wide[0]), wide[1]), low), high), f);
    })
    VECTOR("paddb") VECTOR("paddw") VECTOR("paddd") VECTOR("paddq") VECTOR("psubb") VECTOR("psubw") VECTOR("psubd") VECTOR("psubq")
    VECTOR("pxor") VECTOR("pand") VECTOR("pandn") VECTOR("por") VECTOR("pcmpeqb") VECTOR("pcmpeqd") VECTOR("pcmpgtb") VECTOR("pcmpgtd")
    VECTOR("punpcklbw") VECTOR("punpckhbw") VECTOR("punpcklwd") VECTOR("punpckldq") VECTOR("punpckhdq") VECTOR("punpcklqdq") VECTOR("punpckhqdq")
    VECTOR("pmuludq") VECTOR("pmullw") VECTOR("pmulhuw") VECTOR("pmaddwd") VECTOR("psadbw") VECTOR("packuswb") VECTOR("packssdw") VECTOR("pmaxub") VECTOR("pminub")
    VECTOR_SHIFT("psllw") VECTOR_SHIFT("pslld") VECTOR_SHIFT("psllq") VECTOR_SHIFT("psrlw") VECTOR_SHIFT("psrld") VECTOR_SHIFT("psrlq") VECTOR_SHIFT("psrad")
    VECTOR_WITH("pshufd", 0x1b) VECTOR_WITH("pshufd", 0x93) VECTOR_WITH("pshuflw", 0xb1) VECTOR_WITH("pshufhw", 0xb1) VECTOR_WITH("shufps", 0x88)
    ALL_NUMBERS("add") ALL_NUMBERS("sub") ALL_NUMBERS("mul") ALL_NUMBERS("div") ALL_NUMBERS("min") ALL_NUMBERS("max")
    REPEAT("conversions", {
        double x = (double)(int64_t)a, y = (double)(int32_t)b / 7;
        float z = (float)(int64_t)c, w = (float)y;
        long double wide = (long double)x * y + z;
        double back = (double)wide;
        uint64_t bits[2];
        uint32_t bits32[2];
        memcpy(&bits[0], &x, 8);
        memcpy(&bits[1], &back, 8);
        memcpy(&bits32[0], &z, 4);
        memcpy(&bits32[1], &w, 4);
        sum = mix(mix(mix(mix(mix(mix(sum, bits[0]), bits[1]), bits32[0]), bits32[1]), (int32_t)y), (int64_t)(w * 1000.f));
    })
}

/// With all sizes and positions, as the C library has different code for them.
static void copies(Results *results) {
    enum { SIZE = 5 << 20 };
    uint8_t *from = malloc(SIZE), *to = malloc(SIZE);
    uint64_t state = 99, sum = 1;
    for (int i = 0; i < SIZE; i += 8) {
        uint64_t x = next(&state) | 0x0101010101010101ull;
        memcpy(from + i, &x, 8);
    }
    for (int i = 0; i < 700; i++) {
        size_t size = i < 600 ? next(&state) % (i + 1) * (i % 9 + 1) : i < 690 ? next(&state) % 200000 : 3145728 + next(&state) % 5000;
        size_t a = next(&state) % 4097, b = next(&state) % 4097;
        memset(to + b, i, size + 64);
        memcpy(to + b, from + a, size);
        memmove(to + b + i % 100, to + b, size);
        for (size_t k = 0; k + 8 <= size + 64; k += 8) {
            uint64_t x;
            memcpy(&x, to + b + k, 8);
            sum = mix(sum, x);
        }
        uint8_t *found = memchr(to + b, i, size);
        sum = mix(mix(sum, found ? found - to : -1), memcmp(to + b, from + a, size) > 0);
        from[a + size] = 0;
        sum = mix(sum, strlen((char *)from + a));
        from[a + size] = 7;
    }
    add(results, "copies", sum);
    free(from);
    free(to);
}

static uint64_t hash_of(const uint8_t *bytes, size_t size) {
    uint64_t sum = 1;
    for (size_t i = 0; i < size; i++) sum = mix(sum, bytes[i]);
    return sum;
}

static int pseudorandom(void *state, unsigned char *out, size_t size) {
    for (size_t i = 0; i < size; i++) out[i] = (unsigned char)(next(state) >> 56);
    return 0;
}

static void ciphers(Results *results) {
    enum { SIZE = 100000 };
    uint8_t *data = malloc(SIZE), *out = malloc(SIZE), counter[16], block[16], digest[64];
    uint64_t state = 7;
    size_t offset = 0;
    pseudorandom(&state, data, SIZE);
    for (int bits = 128; bits <= 256; bits += 128) {
        mbedtls_aes_context aes;
        mbedtls_aes_init(&aes);
        if (mbedtls_aes_setkey_enc(&aes, data, bits)) abort();
        memcpy(counter, data + 50, 16);
        offset = 0;
        // In parts of any size.
        for (size_t at = 0, n; at < SIZE; at += n) {
            n = next(&state) % 5000;
            if (n > SIZE - at) n = SIZE - at;
            if (mbedtls_aes_crypt_ctr(&aes, n, &offset, counter, block, data + at, out + at)) abort();
        }
        add(results, bits == 128 ? "AES-128-CTR" : "AES-256-CTR", hash_of(out, SIZE));
        if (mbedtls_aes_setkey_dec(&aes, data, bits)) abort();
        memcpy(counter, data + 50, 16);
        if (mbedtls_aes_crypt_cbc(&aes, MBEDTLS_AES_DECRYPT, SIZE / 16 * 16, counter, data, out)) abort();
        add(results, bits == 128 ? "AES-128-CBC" : "AES-256-CBC", hash_of(out, SIZE / 16 * 16));
        mbedtls_aes_free(&aes);
    }
    if (mbedtls_chacha20_crypt(data, data + 40, 1, SIZE, data, out)) abort();
    add(results, "ChaCha20", hash_of(out, SIZE));
    if (mbedtls_md5(data, SIZE, digest)) abort();
    add(results, "MD5", hash_of(digest, 16));
    if (mbedtls_sha1(data, SIZE, digest)) abort();
    add(results, "SHA-1", hash_of(digest, 20));
    if (mbedtls_sha256(data, SIZE, digest, 0)) abort();
    add(results, "SHA-256", hash_of(digest, 32));
    if (mbedtls_sha512(data, SIZE, digest, 0)) abort();
    add(results, "SHA-512", hash_of(digest, 64));
    mbedtls_gcm_context gcm;
    mbedtls_gcm_init(&gcm);
    if (mbedtls_gcm_setkey(&gcm, MBEDTLS_CIPHER_ID_AES, data, 128)) abort();
    if (mbedtls_gcm_crypt_and_tag(&gcm, MBEDTLS_GCM_ENCRYPT, SIZE, data, 12, data, 20, data, out, 16, digest)) abort();
    add(results, "AES-128-GCM", mix(hash_of(out, SIZE), hash_of(digest, 16)));
    mbedtls_gcm_free(&gcm);

    mbedtls_mpi x, y, z, n;
    mbedtls_mpi_init(&x), mbedtls_mpi_init(&y), mbedtls_mpi_init(&z), mbedtls_mpi_init(&n);
    data[511] |= 1;
    if (mbedtls_mpi_read_binary(&x, data + 512, 256) || mbedtls_mpi_read_binary(&y, data + 1000, 32) || mbedtls_mpi_read_binary(&n, data + 256, 256)
        || mbedtls_mpi_exp_mod(&z, &x, &y, &n, 0) || mbedtls_mpi_write_binary(&z, out, 256)) abort();
    add(results, "large numbers", hash_of(out, 256));
    mbedtls_mpi_free(&x), mbedtls_mpi_free(&y), mbedtls_mpi_free(&z), mbedtls_mpi_free(&n);

    for (int i = 0; i < 2; i++) {
        mbedtls_ecp_group group;
        mbedtls_ecp_point point;
        mbedtls_mpi secret;
        size_t length;
        mbedtls_ecp_group_init(&group), mbedtls_ecp_point_init(&point), mbedtls_mpi_init(&secret);
        if (mbedtls_ecp_group_load(&group, i ? MBEDTLS_ECP_DP_CURVE25519 : MBEDTLS_ECP_DP_SECP256R1)) abort();
        if (mbedtls_ecp_gen_keypair(&group, &secret, &point, pseudorandom, &state)) abort();
        if (mbedtls_ecp_point_write_binary(&group, &point, MBEDTLS_ECP_PF_UNCOMPRESSED, &length, out, 200)) abort();
        add(results, i ? "Curve25519" : "P-256", hash_of(out, length));
        mbedtls_ecp_group_free(&group), mbedtls_ecp_point_free(&point), mbedtls_mpi_free(&secret);
    }
    free(data);
    free(out);
}

static void *work(void *results) {
    // Again, as the translator makes other code of what runs more often.
    for (int i = 0; i < 3; i++) {
        Results *some = (Results *)results + i;
        instructions(some);
        copies(some);
        ciphers(some);
    }
    return 0;
}

int main(void) {
    static Results results[THREADS][3];
    pthread_t threads[THREADS];
    for (int i = 0; i < THREADS; i++) if (pthread_create(&threads[i], 0, work, results[i])) abort();
    for (int i = 0; i < THREADS; i++) pthread_join(threads[i], 0);
    for (int k = 0; k < results[0][0].count; k++) {
        printf("%s:", results[0][0].names[k]);
        uint64_t last = 0;
        for (int i = 0; i < THREADS * 3; i++) {
            uint64_t sum = results[i / 3][i % 3].sums[k];
            // More than one means that it is not always the same.
            if (!i || sum != last) printf(" %016llx", (unsigned long long)sum);
            last = sum;
        }
        puts("");
    }
    puts("complete");
}
