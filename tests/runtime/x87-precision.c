/* Whether the emulator computes x87 arithmetic with 80 or 64 bits.
 *
 * The prefix setting "Faster x87 maths" sets FEX_X87REDUCEDPRECISION=1, which makes FEX do x87
 * arithmetic as doubles (64 bits) instead of in software with the x87's 80-bit format. 1/3
 * divided on the x87 stack and stored as an 80-bit value shows which: with 80 bits the mantissa
 * is 64 bits long and its low 11 bits are not all zero; computed as a double they are.
 *
 * Prints "x87-precision: 80" or "x87-precision: 64". Builds for x64 and 32-bit. */
#include <stdio.h>
#include <string.h>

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
    printf("x87-precision: %d\n", (mantissa & 0x7ff) ? 80 : 64);
    return 0;
}
