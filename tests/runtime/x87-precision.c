/* Whether the emulator computes x87 arithmetic with 80 or 64 bits.
 *
 * The prefix setting "Faster x87 maths" sets FEX_X87REDUCEDPRECISION=1, which makes FEX do x87
 * arithmetic as doubles (64 bits) instead of in software with the x87's 80-bit format. 1/3
 * divided on the x87 stack and stored as an 80-bit value shows which: with 80 bits the mantissa
 * is 64 bits long and its low 11 bits are not all zero; computed as a double they are.
 *
 * Prints "x87-precision: 80" or "x87-precision: 64". Builds for x64 and 32-bit. */
#include <stdint.h>
#include <stdio.h>
#include <string.h>

/* Keep the loop index in (R)BX across the x87 fallback, as a JIT can do. A clobber here
 * used to turn a vertex index into a pointer even when the sine/cosine was correct. */
static int trig_preserves_index(void)
{
    static const double angle = 1.23;
    double sine, cosine;
    const uintptr_t index = (uintptr_t)0x123456789abcdef0ULL;
    uintptr_t after_sin, after_cos;
    __asm__ volatile ("fldl %2; fsin; fstpl %0"
                      : "=m" (sine), "=b" (after_sin) : "m" (angle), "1" (index) : "st");
    __asm__ volatile ("fldl %2; fcos; fstpl %0"
                      : "=m" (cosine), "=b" (after_cos) : "m" (angle), "1" (index) : "st");
    return after_sin == index && after_cos == index && sine > 0.94248 && sine < 0.94250
        && cosine > 0.33423 && cosine < 0.33425;
}

int main(void)
{
    unsigned char ext[10];
    unsigned long long mantissa;
    static const int three = 3;

    __asm__ volatile ("fninit\n\t"
                      "fld1\n\t"
                      "fidivl %1\n\t"
                      "fstpt %0"
                      : "=m" (ext) : "m" (three));
    memcpy(&mantissa, ext, sizeof(mantissa));
    if (!trig_preserves_index())
    {
        puts("x87-precision: fsin/fcos corrupted index or result");
        return 1;
    }
    printf("x87-precision: %d\n", (mantissa & 0x7ff) ? 80 : 64);
    return 0;
}
