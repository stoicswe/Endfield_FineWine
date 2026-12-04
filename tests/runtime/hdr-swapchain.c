/* hdr-swapchain.c: HDR output the way a Windows game sets it up, through whichever DXGI and
 * Direct3D the prefix uses (DXMT for Direct3D 11; Wine's DXGI with vkd3d or vkd3d-proton for
 * Direct3D 12). For each of HDR10 (R10G10B10A2 + PQ) and scRGB (R16G16B16A16_FLOAT + linear):
 * the output's IDXGIOutput6::GetDesc1 (is it HDR, what peak), CheckColorSpaceSupport,
 * SetColorSpace1, SetHDRMetaData, then a few presents of a grey at a known brightness in a
 * small window. A handful of clears: nothing that loads the GPU.
 *
 * What reaches the Mac's layer is printed by the layers themselves with FINEWINE_HDR_LOG=1
 * ("finewine-hdr: ..." lines on stderr: DXMT, MoltenVK, KosmicKrisp), which the test script
 * checks.
 *
 * Usage: hdr-swapchain.exe d3d11|d3d12 [seconds]   (seconds: keep the HDR10 window up to be
 * looked at). Prints "<mode>: presented hdr|sdr" for each (sdr: the output is not HDR, or the
 * swapchain said it cannot present the colour space, as WineD3D's does), then
 * "hdr-swapchain: ok" when every step a game relies on worked, or "hdr-swapchain: sdr output"
 * (also a pass) when the screen is not an HDR one. */
#define COBJMACROS
#define WIDL_C_INLINE_WRAPPERS
#include <windows.h>
#include <d3d11.h>
#include <d3d12.h>
#include <dxgi1_6.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static void pump(void)
{
    MSG msg;
    while (PeekMessageA(&msg, NULL, 0, 0, PM_REMOVE)) { TranslateMessage(&msg); DispatchMessageA(&msg); }
}

/* PQ code value for a brightness in nits (SMPTE ST 2084). */
static float pq_from_nits(float nits)
{
    const float m1 = 0.1593017578125f, m2 = 78.84375f, c1 = 0.8359375f, c2 = 18.8515625f, c3 = 18.6875f;
    float y = nits / 10000.0f, p = powf(y, m1);
    return powf((c1 + c2 * p) / (1.0f + c3 * p), m2);
}

static int check_output(IDXGISwapChain1 *swap, float *max_nits)
{
    IDXGIOutput *output = NULL;
    IDXGIOutput6 *output6 = NULL;
    DXGI_OUTPUT_DESC1 desc;
    HRESULT hr;
    int hdr;

    if (FAILED(hr = IDXGISwapChain1_GetContainingOutput(swap, &output)))
    {
        printf("hdr-swapchain: no containing output (%#lx)\n", hr);
        return -1;
    }
    if (FAILED(hr = IDXGIOutput_QueryInterface(output, &IID_IDXGIOutput6, (void **)&output6)))
    {
        printf("hdr-swapchain: no IDXGIOutput6 (%#lx)\n", hr);
        IDXGIOutput_Release(output);
        return -1;
    }
    hr = IDXGIOutput6_GetDesc1(output6, &desc);
    IDXGIOutput6_Release(output6);
    IDXGIOutput_Release(output);
    if (FAILED(hr)) { printf("hdr-swapchain: GetDesc1 failed (%#lx)\n", hr); return -1; }
    hdr = desc.ColorSpace == DXGI_COLOR_SPACE_RGB_FULL_G2084_NONE_P2020;
    printf("output: colour space %u, %u bits, luminance %.3f-%.0f (full frame %.0f), hdr %d\n",
           desc.ColorSpace, desc.BitsPerColor, desc.MinLuminance, desc.MaxLuminance, desc.MaxFullFrameLuminance, hdr);
    *max_nits = desc.MaxLuminance;
    if (hdr && desc.MaxLuminance <= 100.0f)
    {
        printf("hdr-swapchain: HDR output with no peak brightness\n");
        return -1;
    }
    return hdr;
}

static int set_hdr(IDXGISwapChain1 *swap, DXGI_COLOR_SPACE_TYPE cs, const char *what, float max_nits)
{
    IDXGISwapChain4 *swap4 = NULL;
    DXGI_HDR_METADATA_HDR10 meta = { 0 };
    UINT support = 0;
    HRESULT hr;

    if (FAILED(hr = IDXGISwapChain1_QueryInterface(swap, &IID_IDXGISwapChain4, (void **)&swap4)))
    {
        printf("hdr-swapchain: %s: no IDXGISwapChain4 (%#lx)\n", what, hr);
        return 0;
    }
    if (FAILED(hr = IDXGISwapChain4_CheckColorSpaceSupport(swap4, cs, &support)))
    {
        printf("hdr-swapchain: %s: CheckColorSpaceSupport failed (%#lx)\n", what, hr);
        IDXGISwapChain4_Release(swap4);
        return 0;
    }
    /* A swapchain that cannot present HDR must say so; the game then stays SDR (WineD3D). */
    if (!(support & DXGI_SWAP_CHAIN_COLOR_SPACE_SUPPORT_FLAG_PRESENT))
    {
        printf("%s: sdr swapchain\n", what);
        IDXGISwapChain4_Release(swap4);
        return 2;
    }
    if (FAILED(hr = IDXGISwapChain4_SetColorSpace1(swap4, cs)))
    {
        printf("hdr-swapchain: %s: SetColorSpace1 failed (%#lx)\n", what, hr);
        IDXGISwapChain4_Release(swap4);
        return 0;
    }
    /* Rec. 2020 primaries in 0.00002 units, as games send them. */
    meta.RedPrimary[0] = 35400; meta.RedPrimary[1] = 14600;
    meta.GreenPrimary[0] = 8500; meta.GreenPrimary[1] = 39850;
    meta.BluePrimary[0] = 6550; meta.BluePrimary[1] = 2300;
    meta.WhitePoint[0] = 15635; meta.WhitePoint[1] = 16450;
    meta.MaxMasteringLuminance = (UINT)max_nits;
    meta.MinMasteringLuminance = 1;     /* 0.0001 nits */
    meta.MaxContentLightLevel = (UINT16)max_nits;
    meta.MaxFrameAverageLightLevel = 200;
    if (FAILED(hr = IDXGISwapChain4_SetHDRMetaData(swap4, DXGI_HDR_METADATA_TYPE_HDR10, sizeof(meta), &meta)))
    {
        printf("hdr-swapchain: %s: SetHDRMetaData failed (%#lx)\n", what, hr);
        IDXGISwapChain4_Release(swap4);
        return 0;
    }
    IDXGISwapChain4_Release(swap4);
    return 1;
}

static HWND make_window(int x)
{
    WNDCLASSA cls = { 0 };
    cls.lpfnWndProc = DefWindowProcA;
    cls.hInstance = GetModuleHandleA(NULL);
    cls.lpszClassName = "FineWineHDR";
    RegisterClassA(&cls);
    return CreateWindowExA(0, cls.lpszClassName, "HDR", WS_OVERLAPPEDWINDOW | WS_VISIBLE,
                           x, 120, 320, 200, NULL, NULL, cls.hInstance, NULL);
}

/* ---- Direct3D 11 ---- */
static int run_d3d11(int seconds)
{
    static const struct { DXGI_FORMAT format; DXGI_COLOR_SPACE_TYPE cs; const char *name; } modes[] =
    {
        { DXGI_FORMAT_R10G10B10A2_UNORM, DXGI_COLOR_SPACE_RGB_FULL_G2084_NONE_P2020, "hdr10" },
        { DXGI_FORMAT_R16G16B16A16_FLOAT, DXGI_COLOR_SPACE_RGB_FULL_G10_NONE_P709, "scrgb" },
    };
    ID3D11Device *device = NULL;
    ID3D11DeviceContext *ctx = NULL;
    IDXGIDevice *dxgi_dev = NULL;
    IDXGIAdapter *adapter = NULL;
    IDXGIFactory2 *factory = NULL;
    float max_nits = 0;
    int m, hdr = -1, ok = 1;
    HRESULT hr;

    if (FAILED(hr = D3D11CreateDevice(NULL, D3D_DRIVER_TYPE_HARDWARE, NULL, 0, NULL, 0, D3D11_SDK_VERSION, &device, NULL, &ctx)))
    { printf("hdr-swapchain: no device (%#lx)\n", hr); return 1; }
    ID3D11Device_QueryInterface(device, &IID_IDXGIDevice, (void **)&dxgi_dev);
    IDXGIDevice_GetAdapter(dxgi_dev, &adapter);
    IDXGIAdapter_GetParent(adapter, &IID_IDXGIFactory2, (void **)&factory);

    for (m = 0; m < 2; m++)
    {
        DXGI_SWAP_CHAIN_DESC1 desc = { 0 };
        IDXGISwapChain1 *swap = NULL;
        ID3D11Texture2D *back = NULL;
        ID3D11RenderTargetView *rtv = NULL;
        HWND hwnd = make_window(120 + m * 340);
        float grey = 0, colour[4];
        int on;
        DWORD end;
        int i;

        desc.Width = 320; desc.Height = 200;
        desc.Format = modes[m].format;
        desc.SampleDesc.Count = 1;
        desc.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT;
        desc.BufferCount = 2;
        desc.SwapEffect = DXGI_SWAP_EFFECT_FLIP_DISCARD;
        if (FAILED(hr = IDXGIFactory2_CreateSwapChainForHwnd(factory, (IUnknown *)device, hwnd, &desc, NULL, NULL, &swap)))
        { printf("hdr-swapchain: %s: no swap chain (%#lx)\n", modes[m].name, hr); ok = 0; continue; }
        if (m == 0 && (hdr = check_output(swap, &max_nits)) < 0) ok = 0;
        on = hdr == 1 ? set_hdr(swap, modes[m].cs, modes[m].name, max_nits) : 2;
        if (!on) ok = 0;
        /* 100 nits: SDR white on the Mac, in either encoding */
        grey = m == 0 ? (on == 1 ? pq_from_nits(100.0f) : 0.5f) : (on == 1 ? 1.25f : 0.5f);
        colour[0] = colour[1] = colour[2] = grey; colour[3] = 1.0f;
        IDXGISwapChain1_GetBuffer(swap, 0, &IID_ID3D11Texture2D, (void **)&back);
        ID3D11Device_CreateRenderTargetView(device, (ID3D11Resource *)back, NULL, &rtv);
        end = GetTickCount() + (m == 0 && seconds > 0 ? seconds * 1000 : 0);
        for (i = 0; i < 10 || GetTickCount() < end; i++)
        {
            pump();
            ID3D11DeviceContext_OMSetRenderTargets(ctx, 1, &rtv, NULL);
            ID3D11DeviceContext_ClearRenderTargetView(ctx, rtv, colour);
            if (FAILED(hr = IDXGISwapChain1_Present(swap, 1, 0)))
            { printf("hdr-swapchain: %s: present failed (%#lx)\n", modes[m].name, hr); ok = 0; break; }
        }
        printf("%s: presented %s, grey %.4f\n", modes[m].name, on == 1 ? "hdr" : "sdr", grey);
        ID3D11RenderTargetView_Release(rtv);
        ID3D11Texture2D_Release(back);
        IDXGISwapChain1_Release(swap);
        DestroyWindow(hwnd);
    }
    if (!ok) return 1;
    printf(hdr == 1 ? "hdr-swapchain: ok\n" : "hdr-swapchain: sdr output\n");
    return 0;
}

/* ---- Direct3D 12 ---- */
static int wait_gpu(ID3D12Device *device, ID3D12CommandQueue *queue)
{
    ID3D12Fence *fence = NULL;
    HANDLE event = CreateEventW(NULL, FALSE, FALSE, NULL);
    DWORD w;
    if (FAILED(ID3D12Device_CreateFence(device, 0, D3D12_FENCE_FLAG_NONE, &IID_ID3D12Fence, (void **)&fence))) return 0;
    ID3D12CommandQueue_Signal(queue, fence, 1);
    ID3D12Fence_SetEventOnCompletion(fence, 1, event);
    w = WaitForSingleObject(event, 20000);
    ID3D12Fence_Release(fence); CloseHandle(event);
    return w == WAIT_OBJECT_0;
}

static int run_d3d12(int seconds)
{
    static const struct { DXGI_FORMAT format; DXGI_COLOR_SPACE_TYPE cs; const char *name; } modes[] =
    {
        { DXGI_FORMAT_R10G10B10A2_UNORM, DXGI_COLOR_SPACE_RGB_FULL_G2084_NONE_P2020, "hdr10" },
        { DXGI_FORMAT_R16G16B16A16_FLOAT, DXGI_COLOR_SPACE_RGB_FULL_G10_NONE_P709, "scrgb" },
    };
    D3D12_COMMAND_QUEUE_DESC qdesc = { 0 };
    D3D12_DESCRIPTOR_HEAP_DESC hdesc = { 0 };
    ID3D12Device *device = NULL;
    ID3D12CommandQueue *queue = NULL;
    ID3D12CommandAllocator *alloc = NULL;
    ID3D12GraphicsCommandList *list = NULL;
    ID3D12DescriptorHeap *heap = NULL;
    IDXGIFactory4 *factory = NULL;
    float max_nits = 0;
    int m, hdr = -1, ok = 1;
    HRESULT hr;

    if (FAILED(hr = CreateDXGIFactory2(0, &IID_IDXGIFactory4, (void **)&factory)))
    { printf("hdr-swapchain: no factory (%#lx)\n", hr); return 1; }
    if (FAILED(hr = D3D12CreateDevice(NULL, D3D_FEATURE_LEVEL_11_0, &IID_ID3D12Device, (void **)&device)))
    { printf("hdr-swapchain: no device (%#lx)\n", hr); return 1; }
    qdesc.Type = D3D12_COMMAND_LIST_TYPE_DIRECT;
    ID3D12Device_CreateCommandQueue(device, &qdesc, &IID_ID3D12CommandQueue, (void **)&queue);
    ID3D12Device_CreateCommandAllocator(device, D3D12_COMMAND_LIST_TYPE_DIRECT, &IID_ID3D12CommandAllocator, (void **)&alloc);
    ID3D12Device_CreateCommandList(device, 0, D3D12_COMMAND_LIST_TYPE_DIRECT, alloc, NULL, &IID_ID3D12GraphicsCommandList, (void **)&list);
    ID3D12GraphicsCommandList_Close(list);
    hdesc.Type = D3D12_DESCRIPTOR_HEAP_TYPE_RTV; hdesc.NumDescriptors = 1;
    ID3D12Device_CreateDescriptorHeap(device, &hdesc, &IID_ID3D12DescriptorHeap, (void **)&heap);

    for (m = 0; m < 2; m++)
    {
        DXGI_SWAP_CHAIN_DESC1 desc = { 0 };
        IDXGISwapChain1 *swap = NULL;
        IDXGISwapChain3 *swap3 = NULL;
        HWND hwnd = make_window(120 + m * 340);
        D3D12_CPU_DESCRIPTOR_HANDLE rtv = ID3D12DescriptorHeap_GetCPUDescriptorHandleForHeapStart(heap);
        float grey, colour[4];
        int on;
        DWORD end;
        int i;

        desc.Width = 320; desc.Height = 200;
        desc.Format = modes[m].format;
        desc.SampleDesc.Count = 1;
        desc.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT;
        desc.BufferCount = 2;
        desc.SwapEffect = DXGI_SWAP_EFFECT_FLIP_DISCARD;
        if (FAILED(hr = IDXGIFactory4_CreateSwapChainForHwnd(factory, (IUnknown *)queue, hwnd, &desc, NULL, NULL, &swap)))
        { printf("hdr-swapchain: %s: no swap chain (%#lx)\n", modes[m].name, hr); ok = 0; continue; }
        IDXGISwapChain1_QueryInterface(swap, &IID_IDXGISwapChain3, (void **)&swap3);
        if (m == 0 && (hdr = check_output(swap, &max_nits)) < 0) ok = 0;
        on = hdr == 1 ? set_hdr(swap, modes[m].cs, modes[m].name, max_nits) : 2;
        if (!on) ok = 0;
        grey = m == 0 ? (on == 1 ? pq_from_nits(100.0f) : 0.5f) : (on == 1 ? 1.25f : 0.5f);
        colour[0] = colour[1] = colour[2] = grey; colour[3] = 1.0f;
        end = GetTickCount() + (m == 0 && seconds > 0 ? seconds * 1000 : 0);
        for (i = 0; i < 10 || GetTickCount() < end; i++)
        {
            ID3D12Resource *back = NULL;
            D3D12_RESOURCE_BARRIER b = { 0 };
            UINT index = IDXGISwapChain3_GetCurrentBackBufferIndex(swap3);

            pump();
            IDXGISwapChain3_GetBuffer(swap3, index, &IID_ID3D12Resource, (void **)&back);
            ID3D12Device_CreateRenderTargetView(device, back, NULL, rtv);
            ID3D12CommandAllocator_Reset(alloc);
            ID3D12GraphicsCommandList_Reset(list, alloc, NULL);
            b.Type = D3D12_RESOURCE_BARRIER_TYPE_TRANSITION;
            b.Transition.pResource = back;
            b.Transition.Subresource = D3D12_RESOURCE_BARRIER_ALL_SUBRESOURCES;
            b.Transition.StateBefore = D3D12_RESOURCE_STATE_PRESENT;
            b.Transition.StateAfter = D3D12_RESOURCE_STATE_RENDER_TARGET;
            ID3D12GraphicsCommandList_ResourceBarrier(list, 1, &b);
            ID3D12GraphicsCommandList_ClearRenderTargetView(list, rtv, colour, 0, NULL);
            b.Transition.StateBefore = D3D12_RESOURCE_STATE_RENDER_TARGET;
            b.Transition.StateAfter = D3D12_RESOURCE_STATE_PRESENT;
            ID3D12GraphicsCommandList_ResourceBarrier(list, 1, &b);
            ID3D12GraphicsCommandList_Close(list);
            ID3D12CommandQueue_ExecuteCommandLists(queue, 1, (ID3D12CommandList **)&list);
            hr = IDXGISwapChain3_Present(swap3, 1, 0);
            wait_gpu(device, queue);
            ID3D12Resource_Release(back);
            if (FAILED(hr)) { printf("hdr-swapchain: %s: present failed (%#lx)\n", modes[m].name, hr); ok = 0; break; }
        }
        printf("%s: presented %s, grey %.4f\n", modes[m].name, on == 1 ? "hdr" : "sdr", grey);
        IDXGISwapChain3_Release(swap3);
        IDXGISwapChain1_Release(swap);
        DestroyWindow(hwnd);
    }
    if (!ok) return 1;
    printf(hdr == 1 ? "hdr-swapchain: ok\n" : "hdr-swapchain: sdr output\n");
    return 0;
}

int main(int argc, char **argv)
{
    int seconds = argc > 2 ? atoi(argv[2]) : 0;
    if (argc > 1 && !strcmp(argv[1], "d3d12")) return run_d3d12(seconds);
    return run_d3d11(seconds);
}
