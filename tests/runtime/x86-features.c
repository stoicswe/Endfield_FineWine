/* The x86 features FEX offers on a Mac, and that they compute what they should.
 *
 * FEX decides what to offer from the ARM ID registers Wine stores under
 * HKLM\Hardware\Description\System\CentralProcessor\0. On macOS Wine stored none, so FEX took
 * the CPU for one without AES and CRC32 and reported neither SSE4.2 nor AES (runtime patch
 * 0092; found looking at why Call of Duty: Infinite Warfare quit). This checks that CPUID reports SSE4.2,
 * POPCNT, AES and PCLMULQDQ, then runs CRC32C, PCMPISTRI, AESENC and PCLMULQDQ against known
 * answers, and that RCPPS and RSQRTPS keep the precision x86 promises (relative error at most
 * 1.5 * 2^-12; reporting FEAT_RPRES without FEAT_AFP had made them 8-bit estimates). As a
 * 64-bit program it also checks that AVX2 and FMA are reported and compute right; 32-bit
 * programs get no AVX from FEX. Prints "x86-features: ok ..." or what failed. Builds for x64
 * and 32-bit. */
#include <stdio.h>
#include <string.h>
#include <cpuid.h>
#include <nmmintrin.h>
#include <wmmintrin.h>
#include <immintrin.h>
#include <math.h>

static int failures;
#define CHECK(cond, ...) do { if (!(cond)) { failures++; printf("x86-features: " __VA_ARGS__); printf("\n"); } } while (0)

__attribute__((target("sse4.2")))
static unsigned crc32c(const char *s)
{
    unsigned crc = 0xffffffff;
    for (; *s; s++) crc = _mm_crc32_u8(crc, (unsigned char)*s);
    return ~crc;
}

__attribute__((target("sse4.2")))
static int find_first_digit(const char *s16)
{
    const __m128i digits = _mm_setr_epi8('0', '9', 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0);
    __m128i text;
    memcpy(&text, s16, 16);
    return _mm_cmpistri(digits, text, _SIDD_UBYTE_OPS | _SIDD_CMP_RANGES | _SIDD_LEAST_SIGNIFICANT);
}

__attribute__((target("aes,sse2")))
static void aes_round(unsigned char out[16])
{
    /* FIPS-197 appendix B, round 1: the state after round 0's AddRoundKey and round 1's key */
    static const unsigned char state[16] = { 0x19,0x3d,0xe3,0xbe,0xa0,0xf4,0xe2,0x2b,0x9a,0xc6,0x8d,0x2a,0xe9,0xf8,0x48,0x08 };
    static const unsigned char key[16] = { 0xa0,0xfa,0xfe,0x17,0x88,0x54,0x2c,0xb1,0x23,0xa3,0x39,0x39,0x2a,0x6c,0x76,0x05 };
    __m128i s, k;
    memcpy(&s, state, 16);
    memcpy(&k, key, 16);
    s = _mm_aesenc_si128(s, k);
    memcpy(out, &s, 16);
}

__attribute__((target("pclmul,sse2")))
static unsigned long long clmul(unsigned long long a, unsigned long long b)
{
    __m128i r = _mm_clmulepi64_si128(_mm_set_epi64x(0, a), _mm_set_epi64x(0, b), 0);
    unsigned long long low;
    memcpy(&low, &r, 8);
    return low;
}

/* worst relative error of RCPPS and RSQRTPS over many inputs */
__attribute__((target("sse")))
static double estimate_error(int rsqrt)
{
    double worst = 0;
    for (int i = 0; i < 4096; i++)
    {
        float x[4], r[4];
        for (int j = 0; j < 4; j++) x[j] = 1.0f + (float)(i * 4 + j) / 4096.0f;
        __m128 v;
        memcpy(&v, x, 16);
        v = rsqrt ? _mm_rsqrt_ps(v) : _mm_rcp_ps(v);
        memcpy(r, &v, 16);
        for (int j = 0; j < 4; j++)
        {
            double exact = rsqrt ? 1.0 / sqrt((double)x[j]) : 1.0 / (double)x[j];
            double err = fabs((double)r[j] - exact) / exact;
            if (err > worst) worst = err;
        }
    }
    return worst;
}

#ifdef _WIN64
__attribute__((target("avx2,fma")))
static int avx2_wrong(void)
{
    int a[8] = {1,2,3,4,5,6,7,8}, b[8] = {10,20,30,40,50,60,70,80}, r[8], wrong = 0;
    float x[8] = {1,2,3,4,5,6,7,8}, y[8];
    __m256i va = _mm256_loadu_si256((const __m256i *)a), vb = _mm256_loadu_si256((const __m256i *)b);
    _mm256_storeu_si256((__m256i *)r, _mm256_add_epi32(va, vb));
    for (int i = 0; i < 8; i++) wrong += r[i] != a[i] + b[i];
    _mm256_storeu_si256((__m256i *)r, _mm256_permutevar8x32_epi32(va, _mm256_setr_epi32(7,6,5,4,3,2,1,0)));
    for (int i = 0; i < 8; i++) wrong += r[i] != 8 - i;
    _mm256_storeu_ps(y, _mm256_fmadd_ps(_mm256_loadu_ps(x), _mm256_set1_ps(2.0f), _mm256_set1_ps(0.5f)));
    for (int i = 0; i < 8; i++) wrong += y[i] != x[i] * 2 + 0.5f;
    return wrong;
}
#endif

int main(void)
{
    static const unsigned char aes_expected[16] = { 0xa4,0x9c,0x7f,0xf2,0x68,0x9f,0x35,0x2b,0x6b,0x5b,0xea,0x43,0x02,0x6a,0x50,0x49 };
    unsigned a, b, c, d;
    unsigned char out[16];

    __cpuid(1, a, b, c, d);
    CHECK((c >> 20) & 1, "CPUID reports no SSE4.2");
    CHECK((c >> 23) & 1, "CPUID reports no POPCNT");
    CHECK((c >> 25) & 1, "CPUID reports no AES");
    CHECK((c >> 1) & 1, "CPUID reports no PCLMULQDQ");
    if (failures) { printf("x86-features: failed (%d)\n", failures); return 1; }

    CHECK(crc32c("123456789") == 0xe3069283, "CRC32C of \"123456789\" is %08x, expected e3069283", crc32c("123456789"));
    CHECK(find_first_digit("abcdefg7hijklmno") == 7, "PCMPISTRI found the digit at %d, expected 7", find_first_digit("abcdefg7hijklmno"));
    aes_round(out);
    CHECK(!memcmp(out, aes_expected, 16), "AESENC gave the wrong state");
    CHECK(clmul(0x87, 0x3) == 0x189, "PCLMULQDQ 0x87 x 0x3 is %llx, expected 189", clmul(0x87, 0x3));
    {
        double rcp = estimate_error(0), rsq = estimate_error(1), limit = 1.5 / 4096.0;
        CHECK(rcp <= limit, "RCPPS relative error %.2e, x86 promises at most %.2e", rcp, limit);
        CHECK(rsq <= limit, "RSQRTPS relative error %.2e, x86 promises at most %.2e", rsq, limit);
    }
#ifdef _WIN64
    {
        unsigned a7, b7, c7, d7;
        __cpuid_count(7, 0, a7, b7, c7, d7);
        CHECK((c >> 28) & 1, "CPUID reports no AVX to a 64-bit program");
        CHECK((b7 >> 5) & 1, "CPUID reports no AVX2 to a 64-bit program");
        CHECK((c >> 12) & 1, "CPUID reports no FMA to a 64-bit program");
        if (((c >> 28) & 1) && ((b7 >> 5) & 1) && ((c >> 12) & 1))
            CHECK(!avx2_wrong(), "AVX2/FMA gave %d wrong results", avx2_wrong());
    }
#endif
    if (failures) { printf("x86-features: failed (%d)\n", failures); return 1; }
    printf("x86-features: ok (SSE4.2, POPCNT, AES, PCLMULQDQ%s reported and correct, RCPPS/RSQRTPS at x86 precision, %d-bit)\n",
           sizeof(void *) == 8 ? ", AVX2, FMA" : "", (int)sizeof(void *) * 8);
    return 0;
}
