/* IPv4 options on a dual-stack IPv6 socket (runtime patch 0063).
 *
 * Makes an AF_INET6 UDP socket with IPV6_V6ONLY off, binds it to [::]:0 as Forza Horizon 6
 * does, then sets IP_TTL, IP_DONTFRAGMENT, IP_MULTICAST_TTL and IP_MULTICAST_LOOP and reads
 * each back. Windows accepts them all; macOS refuses them on an AF_INET6 socket, and Wine
 * handed that on as WSAEINVAL. The TTL is also read once before it is set: it must be the
 * value in use (above 0), not -1. IP_MULTICAST_LOOP set to 2 must also be accepted, since
 * Windows takes any nonzero value as on.
 *
 * Prints "dualstack-sockopt: ok" or what failed. With the argument "off" (run with
 * FINEWINE_DUALSTACK_IPV4_OPTIONS=0) it checks the switch instead: setting IP_TTL must fail
 * with WSAEINVAL as before, and it prints "dualstack-sockopt: ok (switched off)".
 */
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <stdio.h>
#include <string.h>

#ifndef IP_DONTFRAGMENT
#define IP_DONTFRAGMENT 14
#endif

static int set_and_read(SOCKET s, int option, const char *name, DWORD value)
{
    DWORD got = 0xdeadbeef;
    int len = sizeof(got);

    if (setsockopt(s, IPPROTO_IP, option, (const char *)&value, sizeof(value)))
    {
        printf("dualstack-sockopt: FAILED setsockopt %s = %lu (error %d)\n", name, value, WSAGetLastError());
        return 0;
    }
    if (getsockopt(s, IPPROTO_IP, option, (char *)&got, &len))
    {
        printf("dualstack-sockopt: FAILED getsockopt %s (error %d)\n", name, WSAGetLastError());
        return 0;
    }
    if (len < 1 || (len >= (int)sizeof(DWORD) ? got : (got & 0xff)) != value)
    {
        printf("dualstack-sockopt: FAILED %s set to %lu, read back %lu (%d bytes)\n", name, value, got, len);
        return 0;
    }
    printf("%s: %lu\n", name, value);
    return 1;
}

int main(int argc, char **argv)
{
    struct sockaddr_in6 addr;
    WSADATA wsa;
    SOCKET s;
    DWORD off = 0, ttl = 0, value = 200;
    int len = sizeof(ttl);

    setvbuf(stdout, NULL, _IONBF, 0);
    if (WSAStartup(MAKEWORD(2, 2), &wsa)) { printf("dualstack-sockopt: FAILED WSAStartup\n"); return 1; }
    if ((s = socket(AF_INET6, SOCK_DGRAM, IPPROTO_UDP)) == INVALID_SOCKET)
    {
        printf("dualstack-sockopt: FAILED socket (error %d)\n", WSAGetLastError());
        return 1;
    }
    if (setsockopt(s, IPPROTO_IPV6, IPV6_V6ONLY, (const char *)&off, sizeof(off)))
    {
        printf("dualstack-sockopt: FAILED IPV6_V6ONLY = 0 (error %d)\n", WSAGetLastError());
        return 1;
    }
    memset(&addr, 0, sizeof(addr));
    addr.sin6_family = AF_INET6;
    addr.sin6_addr = in6addr_any;
    if (bind(s, (struct sockaddr *)&addr, sizeof(addr)))
    {
        printf("dualstack-sockopt: FAILED bind [::]:0 (error %d)\n", WSAGetLastError());
        return 1;
    }

    if (argc > 1 && !strcmp(argv[1], "off"))
    {
        if (!setsockopt(s, IPPROTO_IP, IP_TTL, (const char *)&value, sizeof(value)))
        {
            printf("dualstack-sockopt: FAILED IP_TTL was accepted with the switch off\n");
            return 1;
        }
        if (WSAGetLastError() != WSAEINVAL)
        {
            printf("dualstack-sockopt: FAILED IP_TTL with the switch off gave error %d, not WSAEINVAL\n", WSAGetLastError());
            return 1;
        }
        printf("dualstack-sockopt: ok (switched off)\n");
        return 0;
    }

    if (getsockopt(s, IPPROTO_IP, IP_TTL, (char *)&ttl, &len))
    {
        printf("dualstack-sockopt: FAILED getsockopt IP_TTL before setting it (error %d)\n", WSAGetLastError());
        return 1;
    }
    if (!ttl || ttl > 255)
    {
        printf("dualstack-sockopt: FAILED IP_TTL before setting it reads %lu\n", ttl);
        return 1;
    }
    printf("default IP_TTL: %lu\n", ttl);

    if (!set_and_read(s, IP_TTL, "IP_TTL", 200)) return 1;
    if (!set_and_read(s, IP_DONTFRAGMENT, "IP_DONTFRAGMENT", 1)) return 1;
    if (!set_and_read(s, IP_MULTICAST_TTL, "IP_MULTICAST_TTL", 5)) return 1;
    if (!set_and_read(s, IP_MULTICAST_LOOP, "IP_MULTICAST_LOOP", 0)) return 1;
    if (!set_and_read(s, IP_MULTICAST_LOOP, "IP_MULTICAST_LOOP", 1)) return 1;

    /* any nonzero value turns the loop on, as on Windows; macOS's IPv6 option takes only 0 or 1 */
    value = 2;
    if (setsockopt(s, IPPROTO_IP, IP_MULTICAST_LOOP, (const char *)&value, sizeof(value)))
    {
        printf("dualstack-sockopt: FAILED setsockopt IP_MULTICAST_LOOP = 2 (error %d)\n", WSAGetLastError());
        return 1;
    }
    value = 0;
    len = sizeof(value);
    if (getsockopt(s, IPPROTO_IP, IP_MULTICAST_LOOP, (char *)&value, &len) || !value)
    {
        printf("dualstack-sockopt: FAILED IP_MULTICAST_LOOP = 2 did not read back as on (%lu, error %d)\n",
               value, WSAGetLastError());
        return 1;
    }
    printf("IP_MULTICAST_LOOP = 2: on\n");

    closesocket(s);
    WSACleanup();
    printf("dualstack-sockopt: ok\n");
    return 0;
}
