/* Proton's throttle of INetworkListManager::GetConnectivity for DEATH STRANDING 2 (runtime patch
 * 0119): with SteamGameId=3280350 every call sleeps a millisecond, for any other program it
 * answers at once. Calls it 200 times and prints how long that took:
 *
 *   connectivity: calls=200 ms=<n> hr=<hr> value=<connectivity>
 *
 * The test script compares a run with the id (at least 200 ms) and one without (far less). */
#define COBJMACROS
#include <windows.h>
#include <initguid.h>
#include <netlistmgr.h>
#include <stdio.h>

int main(void)
{
    INetworkListManager *mgr = NULL;
    NLM_CONNECTIVITY value = 0;
    LARGE_INTEGER freq, start, end;
    HRESULT hr;
    int i;

    CoInitializeEx(NULL, COINIT_MULTITHREADED);
    hr = CoCreateInstance(&CLSID_NetworkListManager, NULL, CLSCTX_INPROC_SERVER, &IID_INetworkListManager, (void **)&mgr);
    if (FAILED(hr))
    {
        printf("connectivity: FAILED to create the network list manager (%#lx)\n", (unsigned long)hr);
        return 1;
    }
    INetworkListManager_GetConnectivity(mgr, &value); /* the first call reads the setting */
    QueryPerformanceFrequency(&freq);
    QueryPerformanceCounter(&start);
    for (i = 0; i < 200; i++) hr = INetworkListManager_GetConnectivity(mgr, &value);
    QueryPerformanceCounter(&end);
    printf("connectivity: calls=200 ms=%d hr=%#lx value=%#x\n",
           (int)((end.QuadPart - start.QuadPart) * 1000 / freq.QuadPart), (unsigned long)hr, (unsigned)value);
    INetworkListManager_Release(mgr);
    return 0;
}
