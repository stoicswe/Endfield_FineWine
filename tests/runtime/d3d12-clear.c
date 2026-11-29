/* d3d12-clear.c: Direct3D 12 end to end without showing a window. Creates a device, clears a
 * render target on the GPU, copies it to a buffer and checks a pixel; then creates a swap chain
 * on a window that is never shown and presents one frame, which is the step that ties
 * Direct3D 12 to the window system. Prints the adapter and "d3d12-clear: ok" on success.
 *
 * The swap chain is then put through what a game does with it, whichever Direct3D 12 and DXGI
 * are in use (Wine's vkd3d, or vkd3d-proton behind Wine's DXGI, runtime patch 0096): three more
 * presents with the back buffer index going round, a clear and present of every back buffer,
 * ResizeBuffers (the index must restart at 0), and a second swap chain with a frame latency
 * waitable object whose handle must be signalled within a second for each of three frames.
 *
 * Arguments, for use by hand: "show" shows the two 256x256 windows without activating them
 * (the default leaves them hidden); "rate" also counts how many frames are presented in two
 * seconds at sync interval 1, without and with the waitable object, in shown windows. */
#define COBJMACROS
#define WIDL_C_INLINE_WRAPPERS   /* gives the C wrappers for methods that return a struct */
#include <windows.h>
#include <d3d12.h>
#include <dxgi1_4.h>
#include <stdio.h>
#include <string.h>

#define CHECK(hr, what) do { if (FAILED(hr)) { printf("d3d12-clear: %s failed 0x%08lx\n", what, (unsigned long)(hr)); return 1; } } while (0)

static int wait_for_gpu(ID3D12Device *device, ID3D12CommandQueue *queue)
{
    ID3D12Fence *fence = NULL;
    HANDLE event = CreateEventW(NULL, FALSE, FALSE, NULL);
    if (FAILED(ID3D12Device_CreateFence(device, 0, D3D12_FENCE_FLAG_NONE, &IID_ID3D12Fence, (void **)&fence))) return 0;
    ID3D12CommandQueue_Signal(queue, fence, 1);
    ID3D12Fence_SetEventOnCompletion(fence, 1, event);
    DWORD w = WaitForSingleObject(event, 20000);
    ID3D12Fence_Release(fence); CloseHandle(event);
    return w == WAIT_OBJECT_0;
}

static void pump_messages(void)
{
    MSG msg;
    while (PeekMessageW(&msg, NULL, 0, 0, PM_REMOVE)) DispatchMessageW(&msg);
}

/* Clears the current back buffer of a swap chain on the GPU, the way a game renders a frame:
 * GetBuffer, a render target view, present -> render target -> present. */
static HRESULT clear_back_buffer(ID3D12Device *device, ID3D12CommandQueue *queue, ID3D12CommandAllocator *alloc,
        ID3D12GraphicsCommandList *list, D3D12_CPU_DESCRIPTOR_HANDLE rtv, IDXGISwapChain3 *swapchain, const float *colour)
{
    ID3D12Resource *buffer = NULL;
    UINT index = IDXGISwapChain3_GetCurrentBackBufferIndex(swapchain);
    HRESULT hr = IDXGISwapChain3_GetBuffer(swapchain, index, &IID_ID3D12Resource, (void **)&buffer);
    if (FAILED(hr)) return hr;
    if (FAILED(hr = ID3D12CommandAllocator_Reset(alloc)) || FAILED(hr = ID3D12GraphicsCommandList_Reset(list, alloc, NULL)))
    { ID3D12Resource_Release(buffer); return hr; }
    ID3D12Device_CreateRenderTargetView(device, buffer, NULL, rtv);
    D3D12_RESOURCE_BARRIER barrier = { D3D12_RESOURCE_BARRIER_TYPE_TRANSITION };
    barrier.Transition.pResource = buffer; barrier.Transition.Subresource = 0;
    barrier.Transition.StateBefore = D3D12_RESOURCE_STATE_PRESENT; barrier.Transition.StateAfter = D3D12_RESOURCE_STATE_RENDER_TARGET;
    ID3D12GraphicsCommandList_ResourceBarrier(list, 1, &barrier);
    ID3D12GraphicsCommandList_ClearRenderTargetView(list, rtv, colour, 0, NULL);
    barrier.Transition.StateBefore = D3D12_RESOURCE_STATE_RENDER_TARGET; barrier.Transition.StateAfter = D3D12_RESOURCE_STATE_PRESENT;
    ID3D12GraphicsCommandList_ResourceBarrier(list, 1, &barrier);
    hr = ID3D12GraphicsCommandList_Close(list);
    if (SUCCEEDED(hr))
    {
        ID3D12CommandList *lists[1] = { (ID3D12CommandList *)list };
        ID3D12CommandQueue_ExecuteCommandLists(queue, 1, lists);
        if (!wait_for_gpu(device, queue)) hr = E_FAIL;
    }
    ID3D12Resource_Release(buffer);   /* a held back buffer would make ResizeBuffers fail */
    return hr;
}

/* Presents at sync interval 1 for two seconds and returns the number of frames. With a
 * waitable handle each frame waits for it first, as a game using the waitable object does. */
static int count_presents(IDXGISwapChain3 *swapchain, HANDLE waitable)
{
    DWORD start = GetTickCount();
    int frames = 0;
    while (GetTickCount() - start < 2000)
    {
        if (waitable && WaitForSingleObject(waitable, 1000) != WAIT_OBJECT_0) return -1;
        if (FAILED(IDXGISwapChain3_Present(swapchain, 1, 0))) return -1;
        ++frames;
        pump_messages();
    }
    return frames;
}

int main(int argc, char **argv)
{
    int show = 0, rate = 0;
    for (int a = 1; a < argc; ++a)
    {
        if (!strcmp(argv[a], "show")) show = 1;
        if (!strcmp(argv[a], "rate")) show = rate = 1;
    }

    static const float colour[4] = { 1.0f, 0.5f, 0.25f, 1.0f };   /* reads back as ff 80 40 ff */
    ID3D12Device *device = NULL; ID3D12CommandQueue *queue = NULL; ID3D12CommandAllocator *alloc = NULL;
    ID3D12GraphicsCommandList *list = NULL; ID3D12Resource *target = NULL, *readback = NULL;
    ID3D12DescriptorHeap *heap = NULL; IDXGIFactory4 *factory = NULL; IDXGIAdapter1 *adapter = NULL;
    IDXGISwapChain1 *swapchain = NULL;
    HRESULT hr;

    setvbuf(stdout, NULL, _IONBF, 0);
    hr = CreateDXGIFactory1(&IID_IDXGIFactory4, (void **)&factory); CHECK(hr, "CreateDXGIFactory1");
    if (SUCCEEDED(IDXGIFactory4_EnumAdapters1(factory, 0, &adapter)))
    {
        DXGI_ADAPTER_DESC1 d; IDXGIAdapter1_GetDesc1(adapter, &d);
        printf("adapter: %ls (%lu MB), vendor %04x device %04x\n", d.Description,
               (unsigned long)(d.DedicatedVideoMemory >> 20), d.VendorId, d.DeviceId);
    }
    hr = D3D12CreateDevice((IUnknown *)adapter, D3D_FEATURE_LEVEL_11_0, &IID_ID3D12Device, (void **)&device);
    CHECK(hr, "D3D12CreateDevice");

    D3D12_COMMAND_QUEUE_DESC qd = { D3D12_COMMAND_LIST_TYPE_DIRECT };
    hr = ID3D12Device_CreateCommandQueue(device, &qd, &IID_ID3D12CommandQueue, (void **)&queue); CHECK(hr, "CreateCommandQueue");
    hr = ID3D12Device_CreateCommandAllocator(device, D3D12_COMMAND_LIST_TYPE_DIRECT, &IID_ID3D12CommandAllocator, (void **)&alloc); CHECK(hr, "CreateCommandAllocator");
    hr = ID3D12Device_CreateCommandList(device, 0, D3D12_COMMAND_LIST_TYPE_DIRECT, alloc, NULL, &IID_ID3D12GraphicsCommandList, (void **)&list); CHECK(hr, "CreateCommandList");

    D3D12_HEAP_PROPERTIES hp = { D3D12_HEAP_TYPE_DEFAULT };
    D3D12_RESOURCE_DESC rd = {0};
    rd.Dimension = D3D12_RESOURCE_DIMENSION_TEXTURE2D; rd.Width = 64; rd.Height = 64; rd.DepthOrArraySize = 1; rd.MipLevels = 1;
    rd.Format = DXGI_FORMAT_R8G8B8A8_UNORM; rd.SampleDesc.Count = 1; rd.Flags = D3D12_RESOURCE_FLAG_ALLOW_RENDER_TARGET;
    D3D12_CLEAR_VALUE cv = { DXGI_FORMAT_R8G8B8A8_UNORM, .Color = { 1.0f, 0.5f, 0.25f, 1.0f } };
    hr = ID3D12Device_CreateCommittedResource(device, &hp, D3D12_HEAP_FLAG_NONE, &rd, D3D12_RESOURCE_STATE_RENDER_TARGET, &cv, &IID_ID3D12Resource, (void **)&target);
    CHECK(hr, "CreateCommittedResource (render target)");

    D3D12_PLACED_SUBRESOURCE_FOOTPRINT fp; UINT64 total = 0;
    ID3D12Device_GetCopyableFootprints(device, &rd, 0, 1, 0, &fp, NULL, NULL, &total);
    D3D12_HEAP_PROPERTIES rhp = { D3D12_HEAP_TYPE_READBACK };
    D3D12_RESOURCE_DESC bd = {0};
    bd.Dimension = D3D12_RESOURCE_DIMENSION_BUFFER; bd.Width = total; bd.Height = 1; bd.DepthOrArraySize = 1; bd.MipLevels = 1;
    bd.SampleDesc.Count = 1; bd.Layout = D3D12_TEXTURE_LAYOUT_ROW_MAJOR;
    hr = ID3D12Device_CreateCommittedResource(device, &rhp, D3D12_HEAP_FLAG_NONE, &bd, D3D12_RESOURCE_STATE_COPY_DEST, NULL, &IID_ID3D12Resource, (void **)&readback);
    CHECK(hr, "CreateCommittedResource (readback)");

    D3D12_DESCRIPTOR_HEAP_DESC hd = { D3D12_DESCRIPTOR_HEAP_TYPE_RTV, 1 };
    hr = ID3D12Device_CreateDescriptorHeap(device, &hd, &IID_ID3D12DescriptorHeap, (void **)&heap); CHECK(hr, "CreateDescriptorHeap");
    D3D12_CPU_DESCRIPTOR_HANDLE rtv;
    rtv = ID3D12DescriptorHeap_GetCPUDescriptorHandleForHeapStart(heap);
    ID3D12Device_CreateRenderTargetView(device, target, NULL, rtv);

    ID3D12GraphicsCommandList_ClearRenderTargetView(list, rtv, colour, 0, NULL);
    D3D12_RESOURCE_BARRIER barrier = { D3D12_RESOURCE_BARRIER_TYPE_TRANSITION };
    barrier.Transition.pResource = target; barrier.Transition.Subresource = 0;
    barrier.Transition.StateBefore = D3D12_RESOURCE_STATE_RENDER_TARGET; barrier.Transition.StateAfter = D3D12_RESOURCE_STATE_COPY_SOURCE;
    ID3D12GraphicsCommandList_ResourceBarrier(list, 1, &barrier);
    D3D12_TEXTURE_COPY_LOCATION dst = { readback, D3D12_TEXTURE_COPY_TYPE_PLACED_FOOTPRINT }, src = { target, D3D12_TEXTURE_COPY_TYPE_SUBRESOURCE_INDEX };
    dst.PlacedFootprint = fp; src.SubresourceIndex = 0;
    ID3D12GraphicsCommandList_CopyTextureRegion(list, &dst, 0, 0, 0, &src, NULL);
    hr = ID3D12GraphicsCommandList_Close(list); CHECK(hr, "Close");
    ID3D12CommandList *lists[1] = { (ID3D12CommandList *)list };
    ID3D12CommandQueue_ExecuteCommandLists(queue, 1, lists);
    if (!wait_for_gpu(device, queue)) { printf("d3d12-clear: the GPU did not finish\n"); return 1; }

    unsigned char *data = NULL; D3D12_RANGE range = { 0, (SIZE_T)total };
    hr = ID3D12Resource_Map(readback, 0, &range, (void **)&data); CHECK(hr, "Map");
    const unsigned char *px = data + fp.Offset + 32 * fp.Footprint.RowPitch + 32 * 4;
    printf("pixel: %02x %02x %02x %02x\n", px[0], px[1], px[2], px[3]);
    int ok = px[0] == 0xff && (px[1] == 0x80 || px[1] == 0x7f) && px[2] == 0x40 && px[3] == 0xff;
    ID3D12Resource_Unmap(readback, 0, NULL);
    if (!ok) { printf("d3d12-clear: FAILED (wrong pixel)\n"); return 1; }

    /* swap chain on a window that is never shown */
    WNDCLASSW wc = {0}; wc.lpfnWndProc = DefWindowProcW; wc.hInstance = GetModuleHandleW(NULL); wc.lpszClassName = L"FineWineD3D12Test";
    RegisterClassW(&wc);
    HWND window = CreateWindowExW(0, wc.lpszClassName, L"", WS_OVERLAPPEDWINDOW, 0, 0, 256, 256, NULL, NULL, wc.hInstance, NULL);
    if (!window) { printf("d3d12-clear: CreateWindow failed %lu\n", GetLastError()); return 1; }
    DXGI_SWAP_CHAIN_DESC1 sd = {0};
    sd.Width = 256; sd.Height = 256; sd.Format = DXGI_FORMAT_R8G8B8A8_UNORM; sd.SampleDesc.Count = 1;
    sd.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT; sd.BufferCount = 2; sd.SwapEffect = DXGI_SWAP_EFFECT_FLIP_DISCARD;
    hr = IDXGIFactory4_CreateSwapChainForHwnd(factory, (IUnknown *)queue, window, &sd, NULL, NULL, &swapchain);
    CHECK(hr, "CreateSwapChainForHwnd");
    if (show) { ShowWindow(window, SW_SHOWNOACTIVATE); pump_messages(); }
    hr = IDXGISwapChain1_Present(swapchain, 0, 0); CHECK(hr, "Present");
    printf("swap chain: created and presented\n");

    /* three more presents; with two buffers the back buffer index goes 1, 0, 1, 0 */
    IDXGISwapChain3 *sc3 = NULL;
    hr = IDXGISwapChain1_QueryInterface(swapchain, &IID_IDXGISwapChain3, (void **)&sc3); CHECK(hr, "QueryInterface(IDXGISwapChain3)");
    UINT index = IDXGISwapChain3_GetCurrentBackBufferIndex(sc3), last_count = 0;
    if (index != 1) { printf("d3d12-clear: FAILED (back buffer index %u after one present, expected 1)\n", index); return 1; }
    for (int i = 0; i < 3; ++i)
    {
        hr = IDXGISwapChain3_Present(sc3, 1, 0); CHECK(hr, "Present (three presents)");
        index = IDXGISwapChain3_GetCurrentBackBufferIndex(sc3);
        if (index != (UINT)(i & 1)) { printf("d3d12-clear: FAILED (back buffer index %u after %d presents)\n", index, i + 2); return 1; }
        pump_messages();
    }
    hr = IDXGISwapChain3_GetLastPresentCount(sc3, &last_count); CHECK(hr, "GetLastPresentCount");
    printf("three presents: ok, back buffer index %u, present count %u\n", index, last_count);

    /* what the swap chain says about itself */
    DXGI_SWAP_CHAIN_DESC1 got = {0}; HWND got_window = NULL; BOOL fullscreen = TRUE; IDXGIOutput *output = NULL;
    ID3D12Device *got_device = NULL; IDXGIFactory *parent = NULL; DXGI_FRAME_STATISTICS stats = {0}; UINT latency = 0;
    hr = IDXGISwapChain3_GetDesc1(sc3, &got); CHECK(hr, "GetDesc1");
    hr = IDXGISwapChain3_GetHwnd(sc3, &got_window); CHECK(hr, "GetHwnd");
    hr = IDXGISwapChain3_GetFullscreenState(sc3, &fullscreen, NULL); CHECK(hr, "GetFullscreenState");
    hr = IDXGISwapChain3_GetContainingOutput(sc3, &output); CHECK(hr, "GetContainingOutput");
    hr = IDXGISwapChain3_GetDevice(sc3, &IID_ID3D12Device, (void **)&got_device); CHECK(hr, "GetDevice");
    hr = IDXGISwapChain3_GetParent(sc3, &IID_IDXGIFactory, (void **)&parent); CHECK(hr, "GetParent");
    if (got.Width != 256 || got.Height != 256 || got.BufferCount != 2 || got.Format != DXGI_FORMAT_R8G8B8A8_UNORM
        || got_window != window || fullscreen || got_device != device || last_count != 4
        || IDXGISwapChain3_GetMaximumFrameLatency(sc3, &latency) != DXGI_ERROR_INVALID_CALL
        || IDXGISwapChain3_GetFrameLatencyWaitableObject(sc3) != NULL)
    {
        printf("d3d12-clear: FAILED (swap chain answers: %ux%u, %u buffers, format %u, window %s, fullscreen %d, device %s, present count %u)\n",
               got.Width, got.Height, got.BufferCount, got.Format, got_window == window ? "ok" : "wrong", fullscreen,
               got_device == device ? "ok" : "wrong", last_count);
        return 1;
    }
    IDXGIOutput_Release(output); ID3D12Device_Release(got_device); IDXGIFactory_Release(parent);
    /* frame statistics are not required (Wine's own swap chain has none); the result is shown */
    hr = IDXGISwapChain3_GetFrameStatistics(sc3, &stats);
    printf("swap chain answers: ok (frame statistics 0x%08lx, present count %u, refresh count %u)\n",
           (unsigned long)hr, stats.PresentCount, stats.PresentRefreshCount);

    /* render into every back buffer and present it */
    static const float colours[2][4] = { { 0.0f, 0.5f, 1.0f, 1.0f }, { 1.0f, 0.75f, 0.0f, 1.0f } };
    for (UINT i = 0; i < sd.BufferCount; ++i)
    {
        index = IDXGISwapChain3_GetCurrentBackBufferIndex(sc3);
        if (index != i) { printf("d3d12-clear: FAILED (back buffer index %u, expected %u)\n", index, i); return 1; }
        hr = clear_back_buffer(device, queue, alloc, list, rtv, sc3, colours[i & 1]); CHECK(hr, "clear of a back buffer");
        hr = IDXGISwapChain3_Present(sc3, 1, 0); CHECK(hr, "Present (back buffer)");
        pump_messages();
    }
    printf("back buffers: %u cleared and presented\n", sd.BufferCount);

    /* resize with the back buffer index at 1: it must restart at 0 */
    hr = IDXGISwapChain3_Present(sc3, 1, 0); CHECK(hr, "Present (before resize)");
    index = IDXGISwapChain3_GetCurrentBackBufferIndex(sc3);
    if (index != 1) { printf("d3d12-clear: FAILED (back buffer index %u before the resize, expected 1)\n", index); return 1; }
    hr = IDXGISwapChain3_ResizeBuffers(sc3, 0, 320, 200, DXGI_FORMAT_UNKNOWN, 0); CHECK(hr, "ResizeBuffers");
    index = IDXGISwapChain3_GetCurrentBackBufferIndex(sc3);
    hr = IDXGISwapChain3_GetDesc1(sc3, &got); CHECK(hr, "GetDesc1 (after resize)");
    ID3D12Resource *resized = NULL;
    hr = IDXGISwapChain3_GetBuffer(sc3, 0, &IID_ID3D12Resource, (void **)&resized); CHECK(hr, "GetBuffer (after resize)");
    D3D12_RESOURCE_DESC resized_desc;
    resized_desc = ID3D12Resource_GetDesc(resized);
    ID3D12Resource_Release(resized);
    if (index != 0 || got.Width != 320 || got.Height != 200 || got.BufferCount != 2 || resized_desc.Width != 320 || resized_desc.Height != 200)
    {
        printf("d3d12-clear: FAILED (after ResizeBuffers: index %u, %ux%u, %u buffers, buffer %ux%u)\n", index, got.Width, got.Height,
               got.BufferCount, (unsigned)resized_desc.Width, resized_desc.Height);
        return 1;
    }
    hr = clear_back_buffer(device, queue, alloc, list, rtv, sc3, colours[0]); CHECK(hr, "clear after resize");
    hr = IDXGISwapChain3_Present(sc3, 1, 0); CHECK(hr, "Present (after resize)");
    printf("resize: 320x200, back buffer index 0, cleared and presented\n");

    int plain_frames = rate ? count_presents(sc3, NULL) : 0;
    wait_for_gpu(device, queue);
    IDXGISwapChain3_Release(sc3); IDXGISwapChain1_Release(swapchain);

    /* a swap chain with a frame latency waitable object, on a window of its own */
    HWND window2 = CreateWindowExW(0, wc.lpszClassName, L"", WS_OVERLAPPEDWINDOW, 280, 0, 256, 256, NULL, NULL, wc.hInstance, NULL);
    if (!window2) { printf("d3d12-clear: CreateWindow failed %lu\n", GetLastError()); return 1; }
    if (show) { ShowWindow(window2, SW_SHOWNOACTIVATE); pump_messages(); }
    IDXGISwapChain1 *waitable1 = NULL; IDXGISwapChain3 *waitable = NULL;
    sd.Flags = DXGI_SWAP_CHAIN_FLAG_FRAME_LATENCY_WAITABLE_OBJECT;
    hr = IDXGIFactory4_CreateSwapChainForHwnd(factory, (IUnknown *)queue, window2, &sd, NULL, NULL, &waitable1);
    CHECK(hr, "CreateSwapChainForHwnd (waitable)");
    hr = IDXGISwapChain1_QueryInterface(waitable1, &IID_IDXGISwapChain3, (void **)&waitable); CHECK(hr, "QueryInterface(IDXGISwapChain3, waitable)");
    HANDLE latency_handle = IDXGISwapChain3_GetFrameLatencyWaitableObject(waitable);
    if (!latency_handle) { printf("d3d12-clear: FAILED (no frame latency waitable object)\n"); return 1; }
    hr = IDXGISwapChain3_GetMaximumFrameLatency(waitable, &latency); CHECK(hr, "GetMaximumFrameLatency");
    for (int i = 0; i < 3; ++i)
    {
        DWORD start = GetTickCount(), w = WaitForSingleObject(latency_handle, 1000);
        if (w != WAIT_OBJECT_0)
        {
            printf("d3d12-clear: FAILED (frame %d: the frame latency handle was not signalled within 1 s, wait returned %lu)\n", i + 1, w);
            return 1;
        }
        if (GetTickCount() - start > 1000) { printf("d3d12-clear: FAILED (frame %d: the wait took over 1 s)\n", i + 1); return 1; }
        hr = clear_back_buffer(device, queue, alloc, list, rtv, waitable, colours[i & 1]); CHECK(hr, "clear (waitable)");
        hr = IDXGISwapChain3_Present(waitable, 1, 0); CHECK(hr, "Present (waitable)");
        pump_messages();
    }
    /* the handle must come back once more, or a fourth frame would never start */
    if (WaitForSingleObject(latency_handle, 1000) != WAIT_OBJECT_0)
    { printf("d3d12-clear: FAILED (the frame latency handle was not signalled after the third present)\n"); return 1; }
    printf("waitable swap chain: 3 frames, handle signalled within 1 s each (maximum frame latency %u)\n", latency);
    /* the flag cannot be dropped by a resize */
    hr = IDXGISwapChain3_ResizeBuffers(waitable, 0, 0, 0, DXGI_FORMAT_UNKNOWN, 0);
    if (hr != E_INVALIDARG) { printf("d3d12-clear: FAILED (ResizeBuffers without the waitable flag returned 0x%08lx)\n", (unsigned long)hr); return 1; }

    if (rate)
    {
        /* the wait above took this frame's turn; hand it back by presenting once */
        hr = IDXGISwapChain3_Present(waitable, 1, 0); CHECK(hr, "Present (before rate)");
        int waitable_frames = count_presents(waitable, latency_handle);
        printf("present rate: %d frames in 2 s plain, %d frames in 2 s with the waitable object\n", plain_frames, waitable_frames);
    }
    wait_for_gpu(device, queue);
    CloseHandle(latency_handle);
    IDXGISwapChain3_Release(waitable); IDXGISwapChain1_Release(waitable1);
    printf("d3d12-clear: ok\n");
    return 0;
}
