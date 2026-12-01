/* swapchain-churn.c: the window and surface churn a game goes through when it turns frame
 * generation on (Control with DLSS or FidelityFX frame generation): its Direct3D 12 swap chain
 * is released and a new one is made on the same window with the tearing flag, a new DXGI
 * factory makes Wine's wined3d probe OpenGL on a window of its own, and windows with child
 * windows are destroyed. Every step goes through winemac's main-thread requests (Metal views,
 * content views, OpenGL contexts); an object released once too often there takes the Cocoa
 * main thread down. Prints "swapchain-churn: ok" after all rounds.
 *
 * GPU work is a clear of a 128x128 back buffer per present, a few presents per round.
 *
 * Arguments: "rounds=N" (default 8), "nogl" leaves out the OpenGL steps, "nod3d" the Direct3D
 * ones, "show" shows the windows (without activating them). */
#define COBJMACROS
#define WIDL_C_INLINE_WRAPPERS   /* the C wrappers for methods that return a struct */
#include <windows.h>
#include <d3d12.h>
#include <dxgi1_5.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define CHECK(hr, what) do { if (FAILED(hr)) { printf("swapchain-churn: %s failed 0x%08lx\n", what, (unsigned long)(hr)); return 1; } } while (0)

static int show;

static void pump(void)
{
    MSG msg;
    while (PeekMessageW(&msg, NULL, 0, 0, PM_REMOVE)) { TranslateMessage(&msg); DispatchMessageW(&msg); }
}

static int wait_gpu(ID3D12Device *device, ID3D12CommandQueue *queue)
{
    static ID3D12Fence *fence; static UINT64 value; static HANDLE event;
    if (!fence && FAILED(ID3D12Device_CreateFence(device, 0, D3D12_FENCE_FLAG_NONE, &IID_ID3D12Fence, (void **)&fence))) return 0;
    if (!event) event = CreateEventW(NULL, FALSE, FALSE, NULL);
    ID3D12CommandQueue_Signal(queue, fence, ++value);
    ID3D12Fence_SetEventOnCompletion(fence, value, event);
    return WaitForSingleObject(event, 10000) == WAIT_OBJECT_0;
}

static HRESULT clear_and_present(ID3D12Device *device, ID3D12CommandQueue *queue, ID3D12CommandAllocator *alloc,
        ID3D12GraphicsCommandList *list, D3D12_CPU_DESCRIPTOR_HANDLE rtv, IDXGISwapChain3 *sc, UINT flags)
{
    static const float colour[4] = { 0.2f, 0.4f, 0.8f, 1.0f };
    ID3D12Resource *buffer;
    HRESULT hr = IDXGISwapChain3_GetBuffer(sc, IDXGISwapChain3_GetCurrentBackBufferIndex(sc), &IID_ID3D12Resource, (void **)&buffer);
    if (FAILED(hr)) return hr;
    ID3D12CommandAllocator_Reset(alloc);
    ID3D12GraphicsCommandList_Reset(list, alloc, NULL);
    ID3D12Device_CreateRenderTargetView(device, buffer, NULL, rtv);
    D3D12_RESOURCE_BARRIER b = { D3D12_RESOURCE_BARRIER_TYPE_TRANSITION };
    b.Transition.pResource = buffer;
    b.Transition.StateBefore = D3D12_RESOURCE_STATE_PRESENT; b.Transition.StateAfter = D3D12_RESOURCE_STATE_RENDER_TARGET;
    ID3D12GraphicsCommandList_ResourceBarrier(list, 1, &b);
    ID3D12GraphicsCommandList_ClearRenderTargetView(list, rtv, colour, 0, NULL);
    b.Transition.StateBefore = D3D12_RESOURCE_STATE_RENDER_TARGET; b.Transition.StateAfter = D3D12_RESOURCE_STATE_PRESENT;
    ID3D12GraphicsCommandList_ResourceBarrier(list, 1, &b);
    ID3D12GraphicsCommandList_Close(list);
    ID3D12CommandList *lists[1] = { (ID3D12CommandList *)list };
    ID3D12CommandQueue_ExecuteCommandLists(queue, 1, lists);
    hr = IDXGISwapChain3_Present(sc, 0, flags);
    wait_gpu(device, queue);
    ID3D12Resource_Release(buffer);
    return hr;
}

/* What wined3d does to learn what OpenGL offers: a window of its own, a pixel format, a
 * context made current, a string read, and all of it taken down again. */
static int gl_probe(HWND hwnd)
{
    PIXELFORMATDESCRIPTOR pfd = { sizeof(pfd), 1, PFD_DRAW_TO_WINDOW | PFD_SUPPORT_OPENGL | PFD_DOUBLEBUFFER, PFD_TYPE_RGBA, 32 };
    HDC dc = GetDC(hwnd);
    int format = ChoosePixelFormat(dc, &pfd);
    HGLRC rc;
    if (!format || !SetPixelFormat(dc, format, &pfd)) { ReleaseDC(hwnd, dc); return 0; }
    if (!(rc = wglCreateContext(dc))) { ReleaseDC(hwnd, dc); return 0; }
    if (wglMakeCurrent(dc, rc))
    {
        const char *(WINAPI *get_string)(unsigned int) = (void *)GetProcAddress(GetModuleHandleA("opengl32.dll"), "glGetString");
        if (get_string) get_string(0x1F00 /* GL_VENDOR */);
        wglMakeCurrent(NULL, NULL);
    }
    wglDeleteContext(rc);
    ReleaseDC(hwnd, dc);
    return 1;
}

static HWND make_window(HWND parent, int w, int h)
{
    DWORD style = parent ? WS_CHILD | WS_VISIBLE : WS_OVERLAPPEDWINDOW;
    HWND hwnd = CreateWindowExW(0, L"swapchain-churn", L"swapchain-churn", style, 0, 0, w, h, parent, NULL, NULL, NULL);
    if (hwnd && !parent && show) ShowWindow(hwnd, SW_SHOWNOACTIVATE);
    return hwnd;
}

int main(int argc, char **argv)
{
    int rounds = 8, use_gl = 1, use_d3d = 1;
    for (int a = 1; a < argc; ++a)
    {
        if (!strncmp(argv[a], "rounds=", 7)) rounds = atoi(argv[a] + 7);
        else if (!strcmp(argv[a], "nogl")) use_gl = 0;
        else if (!strcmp(argv[a], "nod3d")) use_d3d = 0;
        else if (!strcmp(argv[a], "show")) show = 1;
    }
    setvbuf(stdout, NULL, _IONBF, 0);

    WNDCLASSW wc = { CS_OWNDC, DefWindowProcW, 0, 0, GetModuleHandleW(NULL), NULL, LoadCursorW(NULL, (LPCWSTR)IDC_ARROW), NULL, NULL, L"swapchain-churn" };
    RegisterClassW(&wc);

    ID3D12Device *device = NULL; ID3D12CommandQueue *queue = NULL, *fg_queue = NULL;
    ID3D12CommandAllocator *alloc = NULL; ID3D12GraphicsCommandList *list = NULL;
    ID3D12DescriptorHeap *heap = NULL; D3D12_CPU_DESCRIPTOR_HANDLE rtv = {0};
    HRESULT hr;

    if (use_d3d)
    {
        IDXGIFactory4 *factory;
        hr = CreateDXGIFactory1(&IID_IDXGIFactory4, (void **)&factory); CHECK(hr, "CreateDXGIFactory1");
        hr = D3D12CreateDevice(NULL, D3D_FEATURE_LEVEL_11_0, &IID_ID3D12Device, (void **)&device); CHECK(hr, "D3D12CreateDevice");
        IDXGIFactory4_Release(factory);
        D3D12_COMMAND_QUEUE_DESC qd = { D3D12_COMMAND_LIST_TYPE_DIRECT };
        hr = ID3D12Device_CreateCommandQueue(device, &qd, &IID_ID3D12CommandQueue, (void **)&queue); CHECK(hr, "CreateCommandQueue");
        qd.Priority = D3D12_COMMAND_QUEUE_PRIORITY_HIGH;   /* the frame generation queue */
        hr = ID3D12Device_CreateCommandQueue(device, &qd, &IID_ID3D12CommandQueue, (void **)&fg_queue); CHECK(hr, "CreateCommandQueue (high)");
        hr = ID3D12Device_CreateCommandAllocator(device, D3D12_COMMAND_LIST_TYPE_DIRECT, &IID_ID3D12CommandAllocator, (void **)&alloc); CHECK(hr, "CreateCommandAllocator");
        hr = ID3D12Device_CreateCommandList(device, 0, D3D12_COMMAND_LIST_TYPE_DIRECT, alloc, NULL, &IID_ID3D12GraphicsCommandList, (void **)&list); CHECK(hr, "CreateCommandList");
        ID3D12GraphicsCommandList_Close(list);
        D3D12_DESCRIPTOR_HEAP_DESC hd = { D3D12_DESCRIPTOR_HEAP_TYPE_RTV, 1 };
        hr = ID3D12Device_CreateDescriptorHeap(device, &hd, &IID_ID3D12DescriptorHeap, (void **)&heap); CHECK(hr, "CreateDescriptorHeap");
        rtv = ID3D12DescriptorHeap_GetCPUDescriptorHandleForHeapStart(heap);
    }

    for (int r = 0; r < rounds; ++r)
    {
        HWND top = make_window(NULL, 160, 160), child = make_window(top, 128, 128);
        HWND target = (r & 1) ? child : top;
        if (!top || !child) { printf("swapchain-churn: CreateWindow failed\n"); return 1; }
        pump();

        if (use_d3d)
        {
            /* the game's swap chain, then the one frame generation makes on the same window */
            for (int pass = 0; pass < 2; ++pass)
            {
                IDXGIFactory5 *factory; IDXGISwapChain1 *sc1; IDXGISwapChain3 *sc;
                DXGI_SWAP_CHAIN_DESC1 d = {0};
                d.Width = 128; d.Height = 128; d.Format = DXGI_FORMAT_R8G8B8A8_UNORM; d.SampleDesc.Count = 1;
                d.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT; d.BufferCount = 2 + pass;
                d.SwapEffect = DXGI_SWAP_EFFECT_FLIP_DISCARD;
                d.Flags = pass ? DXGI_SWAP_CHAIN_FLAG_ALLOW_TEARING : 0;
                hr = CreateDXGIFactory1(&IID_IDXGIFactory5, (void **)&factory); CHECK(hr, "CreateDXGIFactory1 (round)");
                hr = IDXGIFactory5_CreateSwapChainForHwnd(factory, (IUnknown *)(pass ? fg_queue : queue), target, &d, NULL, NULL, &sc1);
                CHECK(hr, "CreateSwapChainForHwnd");
                hr = IDXGISwapChain1_QueryInterface(sc1, &IID_IDXGISwapChain3, (void **)&sc); CHECK(hr, "IDXGISwapChain3");
                for (int f = 0; f < 3; ++f)
                {
                    hr = clear_and_present(device, pass ? fg_queue : queue, alloc, list, rtv, sc, pass ? DXGI_PRESENT_ALLOW_TEARING : 0);
                    CHECK(hr, "Present");
                    pump();
                }
                if (pass) { hr = IDXGISwapChain3_ResizeBuffers(sc, 0, 96, 96, DXGI_FORMAT_UNKNOWN, d.Flags); CHECK(hr, "ResizeBuffers");
                            hr = clear_and_present(device, fg_queue, alloc, list, rtv, sc, DXGI_PRESENT_ALLOW_TEARING); CHECK(hr, "Present after resize"); }
                IDXGISwapChain3_Release(sc); IDXGISwapChain1_Release(sc1); IDXGIFactory5_Release(factory);
                pump();
            }
        }
        if (use_gl)
        {
            HWND fake = CreateWindowExW(0, L"swapchain-churn", L"fake", WS_OVERLAPPEDWINDOW, 0, 0, 1, 1, NULL, NULL, NULL, NULL);
            if (!gl_probe(fake)) printf("round %d: OpenGL probe on its own window failed\n", r);
            DestroyWindow(fake);
            if (!gl_probe(target)) printf("round %d: OpenGL probe on the swap chain's window failed\n", r);
        }
        pump();
        DestroyWindow(top);   /* the child goes first, inside this call, as in the game */
        pump();
        printf("round %d done\n", r);
    }

    if (use_d3d)
    {
        ID3D12DescriptorHeap_Release(heap); ID3D12GraphicsCommandList_Release(list); ID3D12CommandAllocator_Release(alloc);
        ID3D12CommandQueue_Release(fg_queue); ID3D12CommandQueue_Release(queue); ID3D12Device_Release(device);
    }
    printf("swapchain-churn: ok\n");
    return 0;
}
