/* Real shader compiles under the overlay shown while shaders compile (patches/runtime/0098 with
 * patches/dxmt/0016, patches/moltenvk/0008 and patches/kosmickrisp/0025).
 *
 *   shader-overlay-compile.exe d3d11  [count [pause ms [seconds after]]]
 *   shader-overlay-compile.exe vulkan [count [pause ms [seconds after]]]
 *   shader-overlay-compile.exe vulkan-console [count]
 *
 * d3d11: a window with a Direct3D 11 swap chain; for each of <count> rounds, compiles a vertex
 *        and a pixel shader that differ from every other round's (D3DCompile), draws with them
 *        (so DXMT translates both and makes a pipeline state) and presents.
 * vulkan: a window, and <count> Vulkan compute pipelines made from one shader with a different
 *        specialization constant each (so the driver compiles each one: MoltenVK or KosmicKrisp,
 *        whichever FINEWINE_VULKAN_DRIVER picks). The shader is SPIR-V from
 *        tests/runtime/shader-overlay-compile.comp, compiled by glslangValidator into
 *        shader_overlay_comp.h (--vn shader_overlay_comp) next to the build.
 * vulkan-console: the same pipelines with no window at all: the overlay must not appear.
 *
 * <pause ms> is waited between rounds (default 0), to make the burst last long enough to look
 * at; after the last round the window stays for <seconds after> (default 4), long enough for
 * the overlay to fade out, pumping messages. The overlay itself is checked from outside, by
 * its +fwoverlay trace ("shown over window ...", "hidden after ... finished N").
 *
 * The window is 640x400 at (80, 80), topmost and never activated (WS_EX_NOACTIVATE,
 * SW_SHOWNOACTIVATE), as in shader-overlay.c: it does not take the focus.
 * Prints "shader-overlay-compile: ok <mode> <count>" at the end, or what failed.
 *
 * Build:
 *   <arch>-w64-mingw32-clang -O1 -I<Vulkan headers> -I<folder of shader_overlay_comp.h>
 *       -o shader-overlay-compile.exe shader-overlay-compile.c -ld3d11 -ldxgi -ld3dcompiler_47 -ldxguid -luuid -lgdi32 */
#define COBJMACROS
#define VK_NO_PROTOTYPES
#include <windows.h>
#include <d3d11.h>
#include <d3dcompiler.h>
#include <vulkan/vulkan.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "shader_overlay_comp.h"

static HWND hwnd;

static LRESULT CALLBACK wndproc( HWND w, UINT msg, WPARAM wp, LPARAM lp )
{
    if (msg == WM_MOUSEACTIVATE) return MA_NOACTIVATE;
    return DefWindowProcA( w, msg, wp, lp );
}

static void pump( DWORD ms )
{
    DWORD end = GetTickCount() + ms;
    MSG msg;
    do
    {
        while (PeekMessageA( &msg, NULL, 0, 0, PM_REMOVE )) DispatchMessageA( &msg );
        Sleep( 10 );
    } while ((int)(end - GetTickCount()) > 0);
}

static int make_window( void )
{
    WNDCLASSA wc = {0};
    RECT rc = { 0, 0, 640, 400 };
    wc.lpfnWndProc = wndproc;
    wc.hInstance = GetModuleHandleA( NULL );
    wc.lpszClassName = "finewine-shader-overlay-compile";
    wc.hCursor = LoadCursorA( NULL, (LPCSTR)IDC_ARROW );
    wc.hbrBackground = CreateSolidBrush( RGB( 40, 90, 160 ) );
    RegisterClassA( &wc );
    AdjustWindowRect( &rc, WS_OVERLAPPEDWINDOW, FALSE );
    hwnd = CreateWindowExA( WS_EX_TOPMOST | WS_EX_NOACTIVATE, wc.lpszClassName, "shader overlay test",
                            WS_OVERLAPPEDWINDOW, 80, 80, rc.right - rc.left, rc.bottom - rc.top,
                            NULL, NULL, wc.hInstance, NULL );
    if (!hwnd) return 0;
    ShowWindow( hwnd, SW_SHOWNOACTIVATE );
    UpdateWindow( hwnd );
    pump( 300 );
    return 1;
}

static int run_d3d11( int count, int pause )
{
    DXGI_SWAP_CHAIN_DESC desc = {0};
    ID3D11Device *device = NULL;
    ID3D11DeviceContext *ctx = NULL;
    IDXGISwapChain *swap = NULL;
    ID3D11Texture2D *back = NULL;
    ID3D11RenderTargetView *rtv = NULL;
    D3D11_VIEWPORT vp = { 0, 0, 640, 400, 0, 1 };
    const float clear[4] = { 0.16f, 0.35f, 0.63f, 1.0f };
    HRESULT hr;
    int i;

    desc.BufferCount = 2;
    desc.BufferDesc.Width = 640;
    desc.BufferDesc.Height = 400;
    desc.BufferDesc.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
    desc.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT;
    desc.OutputWindow = hwnd;
    desc.SampleDesc.Count = 1;
    desc.Windowed = TRUE;
    desc.SwapEffect = DXGI_SWAP_EFFECT_FLIP_DISCARD;
    hr = D3D11CreateDeviceAndSwapChain( NULL, D3D_DRIVER_TYPE_HARDWARE, NULL, 0, NULL, 0, D3D11_SDK_VERSION,
                                        &desc, &swap, &device, NULL, &ctx );
    if (FAILED(hr)) { printf( "shader-overlay-compile: D3D11CreateDeviceAndSwapChain failed %#lx\n", hr ); return 0; }
    IDXGISwapChain_GetBuffer( swap, 0, &IID_ID3D11Texture2D, (void **)&back );
    ID3D11Device_CreateRenderTargetView( device, (ID3D11Resource *)back, NULL, &rtv );

    for (i = 0; i < count; i++)
    {
        char vs_src[512], ps_src[512];
        ID3DBlob *vs_blob = NULL, *ps_blob = NULL, *err = NULL;
        ID3D11VertexShader *vs = NULL;
        ID3D11PixelShader *ps = NULL;

        /* Each round's shaders differ in a constant, so no translation or pipeline is reused. */
        snprintf( vs_src, sizeof(vs_src),
                  "float4 main(uint id : SV_VertexID) : SV_Position {"
                  " float2 p = float2((id << 1) & 2, id & 2);"
                  " return float4(p * float2(%d.0 / %d.0, -1.0) + float2(-1.0, 1.0), 0.0, 1.0); }",
                  i + 1, count );
        snprintf( ps_src, sizeof(ps_src),
                  "float4 main(float4 pos : SV_Position) : SV_Target {"
                  " return float4(%d.0 / %d.0, 0.6, 0.9 - pos.y / 4000.0, 1.0); }", i, count );
        if (FAILED(D3DCompile( vs_src, strlen( vs_src ), NULL, NULL, NULL, "main", "vs_5_0", 0, 0, &vs_blob, &err ))
            || FAILED(D3DCompile( ps_src, strlen( ps_src ), NULL, NULL, NULL, "main", "ps_5_0", 0, 0, &ps_blob, &err )))
        {
            printf( "shader-overlay-compile: D3DCompile failed: %s\n", err ? (char *)ID3D10Blob_GetBufferPointer( err ) : "?" );
            return 0;
        }
        ID3D11Device_CreateVertexShader( device, ID3D10Blob_GetBufferPointer( vs_blob ), ID3D10Blob_GetBufferSize( vs_blob ), NULL, &vs );
        ID3D11Device_CreatePixelShader( device, ID3D10Blob_GetBufferPointer( ps_blob ), ID3D10Blob_GetBufferSize( ps_blob ), NULL, &ps );
        if (!vs || !ps) { printf( "shader-overlay-compile: shader creation failed in round %d\n", i ); return 0; }

        ID3D11DeviceContext_OMSetRenderTargets( ctx, 1, &rtv, NULL );
        ID3D11DeviceContext_RSSetViewports( ctx, 1, &vp );
        ID3D11DeviceContext_ClearRenderTargetView( ctx, rtv, clear );
        ID3D11DeviceContext_IASetPrimitiveTopology( ctx, D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST );
        ID3D11DeviceContext_VSSetShader( ctx, vs, NULL, 0 );
        ID3D11DeviceContext_PSSetShader( ctx, ps, NULL, 0 );
        ID3D11DeviceContext_Draw( ctx, 3, 0 );
        IDXGISwapChain_Present( swap, 1, 0 );

        ID3D11VertexShader_Release( vs );
        ID3D11PixelShader_Release( ps );
        ID3D10Blob_Release( vs_blob );
        ID3D10Blob_Release( ps_blob );
        pump( pause );
    }
    /* Keep presenting the last frame while the overlay fades. */
    ID3D11DeviceContext_Flush( ctx );
    return 1;
}

static int run_vulkan( int count, int pause )
{
    HMODULE lib = LoadLibraryA( "vulkan-1.dll" );
    PFN_vkGetInstanceProcAddr gipa = lib ? (PFN_vkGetInstanceProcAddr)(void *)GetProcAddress( lib, "vkGetInstanceProcAddr" ) : NULL;
    PFN_vkCreateInstance create_instance;
    PFN_vkEnumeratePhysicalDevices enum_gpus;
    PFN_vkGetPhysicalDeviceQueueFamilyProperties queue_props;
    PFN_vkCreateDevice create_device;
    PFN_vkGetDeviceProcAddr gdpa;
    PFN_vkCreateShaderModule create_module;
    PFN_vkCreatePipelineLayout create_layout;
    PFN_vkCreateComputePipelines create_pipelines;
    PFN_vkDestroyPipeline destroy_pipeline;
    VkApplicationInfo app = { VK_STRUCTURE_TYPE_APPLICATION_INFO };
    VkInstanceCreateInfo ici = { VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO };
    VkDeviceQueueCreateInfo qci = { VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO };
    VkDeviceCreateInfo dci = { VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO };
    VkShaderModuleCreateInfo smci = { VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO };
    VkPipelineLayoutCreateInfo plci = { VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO };
    VkInstance instance;
    VkPhysicalDevice gpu;
    VkDevice device;
    VkShaderModule module;
    VkPipelineLayout layout;
    float priority = 1.0f;
    uint32_t n = 1;
    int i;

    if (!gipa) { printf( "shader-overlay-compile: no vulkan-1.dll\n" ); return 0; }
    create_instance = (PFN_vkCreateInstance)gipa( NULL, "vkCreateInstance" );
    app.apiVersion = VK_API_VERSION_1_1;
    ici.pApplicationInfo = &app;
    if (create_instance( &ici, NULL, &instance ) != VK_SUCCESS) { printf( "shader-overlay-compile: vkCreateInstance failed\n" ); return 0; }
    enum_gpus = (PFN_vkEnumeratePhysicalDevices)gipa( instance, "vkEnumeratePhysicalDevices" );
    queue_props = (PFN_vkGetPhysicalDeviceQueueFamilyProperties)gipa( instance, "vkGetPhysicalDeviceQueueFamilyProperties" );
    create_device = (PFN_vkCreateDevice)gipa( instance, "vkCreateDevice" );
    gdpa = (PFN_vkGetDeviceProcAddr)gipa( instance, "vkGetDeviceProcAddr" );
    if (enum_gpus( instance, &n, &gpu ) < 0 || !n) { printf( "shader-overlay-compile: no Vulkan device\n" ); return 0; }
    (void)queue_props;
    qci.queueFamilyIndex = 0;
    qci.queueCount = 1;
    qci.pQueuePriorities = &priority;
    dci.queueCreateInfoCount = 1;
    dci.pQueueCreateInfos = &qci;
    if (create_device( gpu, &dci, NULL, &device ) != VK_SUCCESS) { printf( "shader-overlay-compile: vkCreateDevice failed\n" ); return 0; }
    create_module = (PFN_vkCreateShaderModule)gdpa( device, "vkCreateShaderModule" );
    create_layout = (PFN_vkCreatePipelineLayout)gdpa( device, "vkCreatePipelineLayout" );
    create_pipelines = (PFN_vkCreateComputePipelines)gdpa( device, "vkCreateComputePipelines" );
    destroy_pipeline = (PFN_vkDestroyPipeline)gdpa( device, "vkDestroyPipeline" );

    smci.codeSize = sizeof(shader_overlay_comp);
    smci.pCode = shader_overlay_comp;
    if (create_module( device, &smci, NULL, &module ) != VK_SUCCESS
        || create_layout( device, &plci, NULL, &layout ) != VK_SUCCESS)
    {
        printf( "shader-overlay-compile: shader module or layout failed\n" );
        return 0;
    }
    for (i = 0; i < count; i++)
    {
        /* A different constant each time: the driver has to compile each pipeline. */
        uint32_t value = 1000 + i;
        VkSpecializationMapEntry entry = { 0, 0, sizeof(value) };
        VkSpecializationInfo spec = { 1, &entry, sizeof(value), &value };
        VkComputePipelineCreateInfo cpci = { VK_STRUCTURE_TYPE_COMPUTE_PIPELINE_CREATE_INFO };
        VkPipeline pipeline;
        cpci.stage.sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO;
        cpci.stage.stage = VK_SHADER_STAGE_COMPUTE_BIT;
        cpci.stage.module = module;
        cpci.stage.pName = "main";
        cpci.stage.pSpecializationInfo = &spec;
        cpci.layout = layout;
        if (create_pipelines( device, VK_NULL_HANDLE, 1, &cpci, NULL, &pipeline ) != VK_SUCCESS)
        {
            printf( "shader-overlay-compile: vkCreateComputePipelines failed in round %d\n", i );
            return 0;
        }
        destroy_pipeline( device, pipeline, NULL );
        if (hwnd) pump( pause );
    }
    return 1;
}

int main( int argc, char **argv )
{
    const char *mode = argc > 1 ? argv[1] : "d3d11";
    int count = argc > 2 ? atoi( argv[2] ) : 20;
    int pause = argc > 3 ? atoi( argv[3] ) : 0;
    int after = argc > 4 ? atoi( argv[4] ) : 4;
    int ok;

    if (strcmp( mode, "vulkan-console" ) && !make_window())
    {
        printf( "shader-overlay-compile: FAILED to create a window\n" );
        return 1;
    }
    printf( "shader-overlay-compile: ready\n" );
    fflush( stdout );
    if (!strcmp( mode, "d3d11" )) ok = run_d3d11( count, pause );
    else ok = run_vulkan( count, pause );
    if (!ok) return 1;
    printf( "shader-overlay-compile: compiled\n" );
    fflush( stdout );
    if (hwnd)
    {
        pump( after * 1000 );
        DestroyWindow( hwnd );
    }
    printf( "shader-overlay-compile: ok %s %d\n", mode, count );
    return 0;
}
