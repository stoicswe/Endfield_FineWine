/* d3d12-guards.c: answers that MacGameFix found games relying on (runtime patch 0081), checked
 * without a window:
 *   - EnumDisplayMonitors returns TRUE when the callback never asked to stop;
 *   - IDXGIAdapter3::QueryVideoMemoryInfo succeeds for node 0 and fails for node 1, since there
 *     is one node (Unreal's D3D12 renderer walks nodes until the call fails);
 *   - D3D12CreateDevice with D3D_FEATURE_LEVEL_1_0_CORE gives a device (DirectML asks for one);
 *   - a D3D12 resource answers ID3DDestructionNotifier, and a registered callback runs once when
 *     the resource goes away, while an unregistered one does not (Unreal's Electra decoders).
 * Prints "d3d12-guards: ok" on success, or what failed. */
#define COBJMACROS
#include <windows.h>
#include <d3d12.h>
#include <dxgi1_4.h>
#include <stdio.h>
#include <initguid.h>

/* Spelled out here so the test does not depend on a header or import library having it. */
DEFINE_GUID(test_IID_ID3DDestructionNotifier, 0xa06eb39a, 0x50da, 0x425b, 0x8c, 0x31, 0x4e, 0xec, 0xd6, 0xc2, 0x70, 0xf3);

#define D3D_FEATURE_LEVEL_1_0_CORE_ ((D3D_FEATURE_LEVEL)0x1000)

#define FAIL(...) do { printf("d3d12-guards: " __VA_ARGS__); printf("\n"); return 1; } while (0)

static int monitors_seen;

static BOOL CALLBACK monitor_proc(HMONITOR monitor, HDC hdc, RECT *rect, LPARAM lparam)
{
    ++monitors_seen;
    return TRUE;
}

static LONG kept_calls, dropped_calls;

static void __stdcall kept_callback(void *data)
{
    if (data == (void *)&kept_calls) InterlockedIncrement(&kept_calls);
}

static void __stdcall dropped_callback(void *data)
{
    InterlockedIncrement(&dropped_calls);
}

int main(void)
{
    DXGI_QUERY_VIDEO_MEMORY_INFO info;
    ID3DDestructionNotifier *notifier = NULL;
    IDXGIAdapter3 *adapter3 = NULL;
    IDXGIAdapter1 *adapter = NULL;
    IDXGIFactory4 *factory = NULL;
    ID3D12Resource *buffer = NULL;
    ID3D12Device *device = NULL;
    UINT kept_id = 0, dropped_id = 0;
    BOOL ret;
    HRESULT hr, node1_hr;
    ULONG refs;

    setvbuf(stdout, NULL, _IONBF, 0);

    /* EnumDisplayMonitors */
    ret = EnumDisplayMonitors(NULL, NULL, monitor_proc, 0);
    if (!monitors_seen) FAIL("EnumDisplayMonitors visited no monitor (returned %d)", ret);
    if (!ret) FAIL("EnumDisplayMonitors returned FALSE after %d monitor(s) and no request to stop", monitors_seen);

    /* QueryVideoMemoryInfo */
    if (FAILED(hr = CreateDXGIFactory1(&IID_IDXGIFactory4, (void **)&factory)))
        FAIL("CreateDXGIFactory1 failed 0x%08lx", (unsigned long)hr);
    if (FAILED(hr = IDXGIFactory4_EnumAdapters1(factory, 0, &adapter)))
        FAIL("EnumAdapters1 failed 0x%08lx", (unsigned long)hr);
    if (FAILED(hr = IDXGIAdapter1_QueryInterface(adapter, &IID_IDXGIAdapter3, (void **)&adapter3)))
        FAIL("no IDXGIAdapter3 (0x%08lx)", (unsigned long)hr);
    hr = IDXGIAdapter3_QueryVideoMemoryInfo(adapter3, 0, DXGI_MEMORY_SEGMENT_GROUP_LOCAL, &info);
    if (FAILED(hr)) FAIL("QueryVideoMemoryInfo(node 0) failed 0x%08lx", (unsigned long)hr);
    node1_hr = IDXGIAdapter3_QueryVideoMemoryInfo(adapter3, 1, DXGI_MEMORY_SEGMENT_GROUP_LOCAL, &info);
    if (SUCCEEDED(node1_hr))
        FAIL("QueryVideoMemoryInfo(node 1) succeeded on a one-node adapter (0x%08lx)", (unsigned long)node1_hr);
    IDXGIAdapter3_Release(adapter3);

    /* D3D_FEATURE_LEVEL_1_0_CORE */
    hr = D3D12CreateDevice((IUnknown *)adapter, D3D_FEATURE_LEVEL_1_0_CORE_, &IID_ID3D12Device, (void **)&device);
    if (FAILED(hr) || !device) FAIL("D3D12CreateDevice(1_0_CORE) failed 0x%08lx", (unsigned long)hr);

    /* ID3DDestructionNotifier */
    {
        D3D12_HEAP_PROPERTIES hp = { D3D12_HEAP_TYPE_DEFAULT };
        D3D12_RESOURCE_DESC rd = {0};

        rd.Dimension = D3D12_RESOURCE_DIMENSION_BUFFER; rd.Width = 4096; rd.Height = 1; rd.DepthOrArraySize = 1;
        rd.MipLevels = 1; rd.SampleDesc.Count = 1; rd.Layout = D3D12_TEXTURE_LAYOUT_ROW_MAJOR;
        hr = ID3D12Device_CreateCommittedResource(device, &hp, D3D12_HEAP_FLAG_NONE, &rd,
                D3D12_RESOURCE_STATE_COMMON, NULL, &IID_ID3D12Resource, (void **)&buffer);
        if (FAILED(hr)) FAIL("CreateCommittedResource failed 0x%08lx", (unsigned long)hr);
    }
    hr = ID3D12Resource_QueryInterface(buffer, &test_IID_ID3DDestructionNotifier, (void **)&notifier);
    if (FAILED(hr) || !notifier) FAIL("ID3D12Resource has no ID3DDestructionNotifier (0x%08lx)", (unsigned long)hr);
    if (FAILED(hr = ID3DDestructionNotifier_RegisterDestructionCallback(notifier, kept_callback, &kept_calls, &kept_id)))
        FAIL("RegisterDestructionCallback failed 0x%08lx", (unsigned long)hr);
    if (FAILED(hr = ID3DDestructionNotifier_RegisterDestructionCallback(notifier, dropped_callback, NULL, &dropped_id)))
        FAIL("second RegisterDestructionCallback failed 0x%08lx", (unsigned long)hr);
    if (kept_id == dropped_id) FAIL("both callbacks got id %u", kept_id);
    if (FAILED(hr = ID3DDestructionNotifier_UnregisterDestructionCallback(notifier, dropped_id)))
        FAIL("UnregisterDestructionCallback failed 0x%08lx", (unsigned long)hr);
    ID3DDestructionNotifier_Release(notifier);
    if (kept_calls) FAIL("destruction callback ran while the resource was still referenced");
    refs = ID3D12Resource_Release(buffer);
    if (refs) FAIL("resource still has %lu reference(s)", refs);
    if (kept_calls != 1) FAIL("destruction callback ran %ld time(s), expected once", kept_calls);
    if (dropped_calls) FAIL("an unregistered destruction callback ran");

    ID3D12Device_Release(device);
    IDXGIAdapter1_Release(adapter);
    IDXGIFactory4_Release(factory);

    printf("d3d12-guards: ok (%d monitor(s); node 1 refused with 0x%08lx; 1_0_CORE device; destruction callback ran once)\n",
           monitors_seen, (unsigned long)node1_hr);
    return 0;
}
