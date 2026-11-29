/* What the CPU tells a program about a hypervisor (FEX patch 0016).
 *
 * The prefix setting "Hide the hypervisor flag" (FEX_HIDEHYPERVISORBIT=1) must hide both the
 * hypervisor bit of CPUID leaf 1 and the hypervisor leaves from 0x40000000, which named FEX
 * ("FEXIFEXIEMU") to checks for a virtual machine whatever the bit said. Prints
 * "cpu-identity: hidden" when neither shows, "cpu-identity: shown <signature>" when both show,
 * and "cpu-identity: mixed ..." otherwise. Builds for x64 and 32-bit. */
#include <stdio.h>
#include <string.h>
#include <cpuid.h>

int main(void)
{
    unsigned a, b, c, d, bit;
    char sig[13] = {0};

    __cpuid(1, a, b, c, d);
    bit = (c >> 31) & 1;
    __cpuid(0x40000000, a, b, c, d);
    memcpy(sig, &b, 4); memcpy(sig + 4, &c, 4); memcpy(sig + 8, &d, 4);
    if (!bit && !a && !sig[0]) printf("cpu-identity: hidden\n");
    else if (bit && a >= 0x40000000 && sig[0]) printf("cpu-identity: shown %s\n", sig);
    else printf("cpu-identity: mixed (bit %u, leaf 0x40000000 eax %08x \"%s\")\n", bit, a, sig);
    return 0;
}
