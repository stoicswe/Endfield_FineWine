/* d3d12-dxil-draw.c: Direct3D 12 drawing and computing with DXIL shaders, off screen. No window
 * and no swap chain. DXIL is the shader format of Shader Model 6, the one current games ship;
 * Wine's own Direct3D 12 understands little of it, vkd3d-proton translates it for the Vulkan
 * driver, and this program is the check that the translation and the driver's own shader
 * compiler give the right numbers. The compiled shaders are in dxil-shaders.h (taken from
 * vkd3d-proton's test suite, with their HLSL source shown there).
 *
 * One line is printed per check:
 *   draw, texture   a triangle over a 4x4 target; the pixel shader loads a real 2x2 texture
 *                   from a descriptor table (Texture2D.Load). The four covered pixels must be
 *                   the four texels exactly, the other twelve (loads outside the texture) zero.
 *   draw, null      the same draw with the table pointing at a null view: all sixteen zero.
 *   draw, constant  a pixel shader that reads an index from a root constant buffer view and
 *                   returns an entry of constant arrays; left and right half of the target use
 *                   two different buffer addresses and must give two known colours.
 *   compute, int64  a compute shader adds 64-bit integers from a root constant buffer and a
 *                   table constant buffer and writes sixteen known words through a view.
 *   compute, 6.4    dot4add_u8packed, new in Shader Model 6.4.
 *   compute, 6.5    WaveMatch, new in Shader Model 6.5 (needs wave operations with at least
 *                   sixteen lanes; skipped otherwise).
 *   draw, 6.2       vertex and pixel shader with true 16-bit floats (skipped when the device
 *                   does not offer native 16-bit shader operations).
 * A check the device does not claim to support prints "skipped" and does not fail the run.
 * The last line is "d3d12-dxil-draw: ok", or names what failed. */
#define COBJMACROS
#define WIDL_C_INLINE_WRAPPERS   /* gives the C wrappers for methods that return a struct */
#include <windows.h>
#include <d3d12.h>
#include <dxgi1_4.h>
#include <stdio.h>
#include <string.h>

#include "dxil-shaders.h"

#define TARGET_SIZE 4
#define BYTECODE(a) { (a), sizeof(a) }

static ID3D12Device *device;
static ID3D12CommandQueue *queue;
static ID3D12CommandAllocator *allocator;
static ID3D12GraphicsCommandList *list;
static ID3D12Resource *readback;            /* 4096 bytes, shared by every check */
static int failures;

static void failed(const char *what, HRESULT hr)
{
    printf("d3d12-dxil-draw: %s failed 0x%08lx\n", what, (unsigned long)hr);
    ExitProcess(1);
}
#define CHECK(hr, what) do { HRESULT hr_ = (hr); if (FAILED(hr_)) failed(what, hr_); } while (0)

/* Runs what the command list holds, waits for the GPU and makes the list ready again. */
static void submit(void)
{
    ID3D12CommandList *lists[1] = { (ID3D12CommandList *)list };
    ID3D12Fence *fence = NULL;
    HANDLE event = CreateEventW(NULL, FALSE, FALSE, NULL);
    DWORD wait;

    CHECK(ID3D12GraphicsCommandList_Close(list), "Close");
    ID3D12CommandQueue_ExecuteCommandLists(queue, 1, lists);
    CHECK(ID3D12Device_CreateFence(device, 0, D3D12_FENCE_FLAG_NONE, &IID_ID3D12Fence, (void **)&fence), "CreateFence");
    CHECK(ID3D12CommandQueue_Signal(queue, fence, 1), "Signal");
    CHECK(ID3D12Fence_SetEventOnCompletion(fence, 1, event), "SetEventOnCompletion");
    wait = WaitForSingleObject(event, 60000);
    ID3D12Fence_Release(fence); CloseHandle(event);
    if (wait != WAIT_OBJECT_0) { printf("d3d12-dxil-draw: the GPU did not finish\n"); ExitProcess(1); }
    CHECK(ID3D12Device_GetDeviceRemovedReason(device), "the device was removed; GetDeviceRemovedReason");
    CHECK(ID3D12CommandAllocator_Reset(allocator), "allocator Reset");
    CHECK(ID3D12GraphicsCommandList_Reset(list, allocator, NULL), "list Reset");
}

static ID3D12Resource *make_buffer(D3D12_HEAP_TYPE heap, UINT64 size, D3D12_RESOURCE_FLAGS flags, D3D12_RESOURCE_STATES state)
{
    D3D12_HEAP_PROPERTIES hp = { heap };
    D3D12_RESOURCE_DESC d = {0};
    ID3D12Resource *buffer = NULL;

    d.Dimension = D3D12_RESOURCE_DIMENSION_BUFFER; d.Width = size; d.Height = 1; d.DepthOrArraySize = 1; d.MipLevels = 1;
    d.SampleDesc.Count = 1; d.Layout = D3D12_TEXTURE_LAYOUT_ROW_MAJOR; d.Flags = flags;
    CHECK(ID3D12Device_CreateCommittedResource(device, &hp, D3D12_HEAP_FLAG_NONE, &d, state, NULL, &IID_ID3D12Resource, (void **)&buffer),
          "CreateCommittedResource (buffer)");
    return buffer;
}

/* A buffer the CPU fills: 'size' bytes of 'data', zero padded to 'total'. */
static ID3D12Resource *make_upload(const void *data, size_t size, size_t total)
{
    ID3D12Resource *buffer = make_buffer(D3D12_HEAP_TYPE_UPLOAD, total, D3D12_RESOURCE_FLAG_NONE, D3D12_RESOURCE_STATE_GENERIC_READ);
    D3D12_RANGE none = { 0, 0 };
    void *p = NULL;

    CHECK(ID3D12Resource_Map(buffer, 0, &none, &p), "Map (upload)");
    memset(p, 0, total); memcpy(p, data, size);
    ID3D12Resource_Unmap(buffer, 0, NULL);
    return buffer;
}

static ID3D12Resource *make_output(UINT64 size)
{
    return make_buffer(D3D12_HEAP_TYPE_DEFAULT, size, D3D12_RESOURCE_FLAG_ALLOW_UNORDERED_ACCESS, D3D12_RESOURCE_STATE_UNORDERED_ACCESS);
}

static void transition(ID3D12Resource *resource, D3D12_RESOURCE_STATES before, D3D12_RESOURCE_STATES after)
{
    D3D12_RESOURCE_BARRIER b = { D3D12_RESOURCE_BARRIER_TYPE_TRANSITION };
    b.Transition.pResource = resource; b.Transition.Subresource = D3D12_RESOURCE_BARRIER_ALL_SUBRESOURCES;
    b.Transition.StateBefore = before; b.Transition.StateAfter = after;
    ID3D12GraphicsCommandList_ResourceBarrier(list, 1, &b);
}

static void read_mapped(void *out, size_t offset, size_t size)
{
    D3D12_RANGE range = { 0, 4096 }, none = { 0, 0 };
    unsigned char *p = NULL;
    CHECK(ID3D12Resource_Map(readback, 0, &range, (void **)&p), "Map (readback)");
    memcpy(out, p + offset, size);
    ID3D12Resource_Unmap(readback, 0, &none);
}

/* Runs the list, then copies a buffer written through an unordered access view to 'out'. */
static void read_output(ID3D12Resource *buffer, void *out, size_t size)
{
    transition(buffer, D3D12_RESOURCE_STATE_UNORDERED_ACCESS, D3D12_RESOURCE_STATE_COPY_SOURCE);
    ID3D12GraphicsCommandList_CopyBufferRegion(list, readback, 0, buffer, 0, size);
    transition(buffer, D3D12_RESOURCE_STATE_COPY_SOURCE, D3D12_RESOURCE_STATE_UNORDERED_ACCESS);
    submit();
    read_mapped(out, 0, size);
}

/* Runs the list, then copies the 4x4 render target to 'out' as sixteen RGBA pixels. */
static void read_target(ID3D12Resource *target, unsigned char out[TARGET_SIZE * TARGET_SIZE][4])
{
    D3D12_TEXTURE_COPY_LOCATION dst = { readback, D3D12_TEXTURE_COPY_TYPE_PLACED_FOOTPRINT }, src = { target, D3D12_TEXTURE_COPY_TYPE_SUBRESOURCE_INDEX };
    unsigned char rows[TARGET_SIZE * 256];
    unsigned int y;

    dst.PlacedFootprint.Offset = 0;
    dst.PlacedFootprint.Footprint.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
    dst.PlacedFootprint.Footprint.Width = TARGET_SIZE; dst.PlacedFootprint.Footprint.Height = TARGET_SIZE;
    dst.PlacedFootprint.Footprint.Depth = 1; dst.PlacedFootprint.Footprint.RowPitch = 256;
    transition(target, D3D12_RESOURCE_STATE_RENDER_TARGET, D3D12_RESOURCE_STATE_COPY_SOURCE);
    ID3D12GraphicsCommandList_CopyTextureRegion(list, &dst, 0, 0, 0, &src, NULL);
    transition(target, D3D12_RESOURCE_STATE_COPY_SOURCE, D3D12_RESOURCE_STATE_RENDER_TARGET);
    submit();
    read_mapped(rows, 0, sizeof(rows));
    for (y = 0; y < TARGET_SIZE; y++) memcpy(out[y * TARGET_SIZE], rows + y * 256, TARGET_SIZE * 4);
}

static ID3D12RootSignature *make_root_signature(const D3D12_ROOT_PARAMETER *parameters, unsigned int count, const char *what)
{
    D3D12_ROOT_SIGNATURE_DESC d = { count, parameters, 0, NULL, D3D12_ROOT_SIGNATURE_FLAG_NONE };
    ID3D12RootSignature *signature = NULL;
    ID3DBlob *blob = NULL;

    CHECK(D3D12SerializeRootSignature(&d, D3D_ROOT_SIGNATURE_VERSION_1_0, &blob, NULL), what);
    CHECK(ID3D12Device_CreateRootSignature(device, 0, ID3D10Blob_GetBufferPointer(blob), ID3D10Blob_GetBufferSize(blob),
                                           &IID_ID3D12RootSignature, (void **)&signature), what);
    ID3D10Blob_Release(blob);
    return signature;
}

/* A failed pipeline is a failed check, not the end of the run: the other shaders still say something. */
static ID3D12PipelineState *make_graphics(ID3D12RootSignature *signature, D3D12_SHADER_BYTECODE vs, D3D12_SHADER_BYTECODE ps, const char *what)
{
    D3D12_GRAPHICS_PIPELINE_STATE_DESC d;
    ID3D12PipelineState *pipeline = NULL;
    HRESULT hr;

    memset(&d, 0, sizeof(d));
    d.pRootSignature = signature; d.VS = vs; d.PS = ps;
    d.BlendState.RenderTarget[0].RenderTargetWriteMask = D3D12_COLOR_WRITE_ENABLE_ALL;
    d.SampleMask = ~0u;
    d.RasterizerState.FillMode = D3D12_FILL_MODE_SOLID; d.RasterizerState.CullMode = D3D12_CULL_MODE_NONE;
    d.RasterizerState.DepthClipEnable = TRUE;
    d.PrimitiveTopologyType = D3D12_PRIMITIVE_TOPOLOGY_TYPE_TRIANGLE;
    d.NumRenderTargets = 1; d.RTVFormats[0] = DXGI_FORMAT_R8G8B8A8_UNORM; d.SampleDesc.Count = 1;
    hr = ID3D12Device_CreateGraphicsPipelineState(device, &d, &IID_ID3D12PipelineState, (void **)&pipeline);
    if (FAILED(hr)) { printf("%s: FAILED, CreateGraphicsPipelineState 0x%08lx\n", what, (unsigned long)hr); failures++; return NULL; }
    return pipeline;
}

static ID3D12PipelineState *make_compute(ID3D12RootSignature *signature, D3D12_SHADER_BYTECODE cs, const char *what)
{
    D3D12_COMPUTE_PIPELINE_STATE_DESC d;
    ID3D12PipelineState *pipeline = NULL;
    HRESULT hr;

    memset(&d, 0, sizeof(d));
    d.pRootSignature = signature; d.CS = cs;
    hr = ID3D12Device_CreateComputePipelineState(device, &d, &IID_ID3D12PipelineState, (void **)&pipeline);
    if (FAILED(hr)) { printf("%s: FAILED, CreateComputePipelineState 0x%08lx\n", what, (unsigned long)hr); failures++; return NULL; }
    return pipeline;
}

static void begin_draw(D3D12_CPU_DESCRIPTOR_HANDLE rtv, ID3D12RootSignature *signature, ID3D12PipelineState *pipeline)
{
    static const float clear[4] = { 0.2f, 0.4f, 0.6f, 0.8f };   /* 33 66 99 cc: what a pixel no shader wrote reads as */
    D3D12_VIEWPORT viewport = { 0.0f, 0.0f, TARGET_SIZE, TARGET_SIZE, 0.0f, 1.0f };
    D3D12_RECT scissor = { 0, 0, TARGET_SIZE, TARGET_SIZE };

    ID3D12GraphicsCommandList_OMSetRenderTargets(list, 1, &rtv, FALSE, NULL);
    ID3D12GraphicsCommandList_ClearRenderTargetView(list, rtv, clear, 0, NULL);
    ID3D12GraphicsCommandList_SetGraphicsRootSignature(list, signature);
    ID3D12GraphicsCommandList_SetPipelineState(list, pipeline);
    ID3D12GraphicsCommandList_RSSetViewports(list, 1, &viewport);
    ID3D12GraphicsCommandList_RSSetScissorRects(list, 1, &scissor);
    ID3D12GraphicsCommandList_IASetPrimitiveTopology(list, D3D_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
}

/* Compares sixteen pixels and prints the line of the check; the wrong pixels are listed. */
static void check_pixels(const char *what, unsigned char got[TARGET_SIZE * TARGET_SIZE][4], unsigned char want[TARGET_SIZE * TARGET_SIZE][4])
{
    unsigned int i, wrong = 0;
    for (i = 0; i < TARGET_SIZE * TARGET_SIZE; i++) if (memcmp(got[i], want[i], 4)) wrong++;
    if (!wrong) { printf("%s: ok\n", what); return; }
    printf("%s: FAILED, %u of %u pixels wrong\n", what, wrong, TARGET_SIZE * TARGET_SIZE);
    for (i = 0; i < TARGET_SIZE * TARGET_SIZE; i++)
        if (memcmp(got[i], want[i], 4))
            printf("  pixel %u,%u: %02x %02x %02x %02x, expected %02x %02x %02x %02x\n", i % TARGET_SIZE, i / TARGET_SIZE,
                   got[i][0], got[i][1], got[i][2], got[i][3], want[i][0], want[i][1], want[i][2], want[i][3]);
    failures++;
}

static void check_words(const char *what, const unsigned int *got, const unsigned int *want, unsigned int count)
{
    unsigned int i, wrong = 0;
    for (i = 0; i < count; i++) if (got[i] != want[i]) wrong++;
    if (!wrong) { printf("%s: ok\n", what); return; }
    printf("%s: FAILED, %u of %u values wrong\n", what, wrong, count);
    for (i = 0; i < count; i++)
        if (got[i] != want[i]) printf("  value %u: 0x%08x, expected 0x%08x\n", i, got[i], want[i]);
    failures++;
}

int main(void)
{
    /* The 2x2 texture. Every channel is non-zero and alpha is at most 25 (0.098), which is the
     * case in which the pixel shader passes the texel through unchanged. */
    static const unsigned char texels[4][4] = { { 10, 20, 30, 25 }, { 40, 50, 60, 25 }, { 70, 80, 90, 20 }, { 200, 150, 100, 1 } };
    D3D12_SHADER_BYTECODE vs_fullscreen = BYTECODE(dxil_vs_fullscreen), ps_texture_load = BYTECODE(dxil_ps_texture_load),
        ps_root_constant = BYTECODE(dxil_ps_root_constant), cs_int64 = BYTECODE(dxil_cs_int64), cs_dot4add = BYTECODE(dxil_cs_dot4add),
        cs_wave_match = BYTECODE(dxil_cs_wave_match), vs_fp16 = BYTECODE(dxil_vs_fp16), ps_fp16 = BYTECODE(dxil_ps_fp16);
    D3D12_FEATURE_DATA_D3D12_OPTIONS1 o1;
    D3D12_FEATURE_DATA_D3D12_OPTIONS4 o4;
    D3D12_CPU_DESCRIPTOR_HANDLE rtv, cpu;
    D3D12_GPU_DESCRIPTOR_HANDLE gpu;
    ID3D12RootSignature *draw_signature, *int64_signature, *buffers_signature;
    ID3D12DescriptorHeap *rtv_heap = NULL, *heap = NULL;
    ID3D12Resource *target = NULL, *texture = NULL, *upload;
    ID3D12PipelineState *pipeline;
    unsigned char got[TARGET_SIZE * TARGET_SIZE][4], want[TARGET_SIZE * TARGET_SIZE][4];
    unsigned int model, highest = 0, step, i;

    setvbuf(stdout, NULL, _IONBF, 0);
    CHECK(D3D12CreateDevice(NULL, D3D_FEATURE_LEVEL_11_0, &IID_ID3D12Device, (void **)&device), "D3D12CreateDevice");

    for (model = 0x69; model >= 0x51 && !highest; model = (model == 0x60) ? 0x51 : model - 1)
    {
        D3D12_FEATURE_DATA_SHADER_MODEL sm = { (D3D_SHADER_MODEL)model };
        if (SUCCEEDED(ID3D12Device_CheckFeatureSupport(device, D3D12_FEATURE_SHADER_MODEL, &sm, sizeof(sm))))
            highest = sm.HighestShaderModel;
    }
    memset(&o1, 0, sizeof(o1)); memset(&o4, 0, sizeof(o4));
    ID3D12Device_CheckFeatureSupport(device, D3D12_FEATURE_D3D12_OPTIONS1, &o1, sizeof(o1));
    ID3D12Device_CheckFeatureSupport(device, D3D12_FEATURE_D3D12_OPTIONS4, &o4, sizeof(o4));
    printf("device: shader model %u.%u, int64 %s, wave ops %s (lanes %u to %u), native 16-bit %s\n", highest >> 4, highest & 15,
           o1.Int64ShaderOps ? "yes" : "no", o1.WaveOps ? "yes" : "no", o1.WaveLaneCountMin, o1.WaveLaneCountMax,
           o4.Native16BitShaderOpsSupported ? "yes" : "no");
    if (highest < 0x60)
    {
        /* Not an error of the shaders: this Direct3D 12 says it cannot take DXIL at all. */
        printf("d3d12-dxil-draw: FAILED (the device does not offer Shader Model 6, so it takes no DXIL)\n");
        return 1;
    }

    {
        D3D12_COMMAND_QUEUE_DESC qd = { D3D12_COMMAND_LIST_TYPE_DIRECT };
        CHECK(ID3D12Device_CreateCommandQueue(device, &qd, &IID_ID3D12CommandQueue, (void **)&queue), "CreateCommandQueue");
        CHECK(ID3D12Device_CreateCommandAllocator(device, D3D12_COMMAND_LIST_TYPE_DIRECT, &IID_ID3D12CommandAllocator, (void **)&allocator), "CreateCommandAllocator");
        CHECK(ID3D12Device_CreateCommandList(device, 0, D3D12_COMMAND_LIST_TYPE_DIRECT, allocator, NULL, &IID_ID3D12GraphicsCommandList, (void **)&list), "CreateCommandList");
        readback = make_buffer(D3D12_HEAP_TYPE_READBACK, 4096, D3D12_RESOURCE_FLAG_NONE, D3D12_RESOURCE_STATE_COPY_DEST);
    }

    /* The render target, the texture, and the heap with [0] the texture, [1] a null view, [2] a constant buffer. */
    {
        D3D12_HEAP_PROPERTIES hp = { D3D12_HEAP_TYPE_DEFAULT };
        D3D12_RESOURCE_DESC d = {0};
        D3D12_DESCRIPTOR_HEAP_DESC rd = { D3D12_DESCRIPTOR_HEAP_TYPE_RTV, 1 };
        D3D12_DESCRIPTOR_HEAP_DESC hd = { D3D12_DESCRIPTOR_HEAP_TYPE_CBV_SRV_UAV, 3, D3D12_DESCRIPTOR_HEAP_FLAG_SHADER_VISIBLE };
        D3D12_TEXTURE_COPY_LOCATION dst, src;
        D3D12_SHADER_RESOURCE_VIEW_DESC sd;
        unsigned char rows[2 * 256];

        d.Dimension = D3D12_RESOURCE_DIMENSION_TEXTURE2D; d.Width = TARGET_SIZE; d.Height = TARGET_SIZE; d.DepthOrArraySize = 1;
        d.MipLevels = 1; d.Format = DXGI_FORMAT_R8G8B8A8_UNORM; d.SampleDesc.Count = 1; d.Flags = D3D12_RESOURCE_FLAG_ALLOW_RENDER_TARGET;
        CHECK(ID3D12Device_CreateCommittedResource(device, &hp, D3D12_HEAP_FLAG_NONE, &d, D3D12_RESOURCE_STATE_RENDER_TARGET, NULL,
                                                   &IID_ID3D12Resource, (void **)&target), "CreateCommittedResource (render target)");
        CHECK(ID3D12Device_CreateDescriptorHeap(device, &rd, &IID_ID3D12DescriptorHeap, (void **)&rtv_heap), "CreateDescriptorHeap (render target)");
        rtv = ID3D12DescriptorHeap_GetCPUDescriptorHandleForHeapStart(rtv_heap);
        ID3D12Device_CreateRenderTargetView(device, target, NULL, rtv);

        d.Width = 2; d.Height = 2; d.Flags = D3D12_RESOURCE_FLAG_NONE;
        CHECK(ID3D12Device_CreateCommittedResource(device, &hp, D3D12_HEAP_FLAG_NONE, &d, D3D12_RESOURCE_STATE_COPY_DEST, NULL,
                                                   &IID_ID3D12Resource, (void **)&texture), "CreateCommittedResource (texture)");
        memset(rows, 0, sizeof(rows));
        memcpy(rows, texels[0], 8); memcpy(rows + 256, texels[2], 8);
        upload = make_upload(rows, sizeof(rows), sizeof(rows));
        memset(&dst, 0, sizeof(dst)); memset(&src, 0, sizeof(src));
        dst.pResource = texture; dst.Type = D3D12_TEXTURE_COPY_TYPE_SUBRESOURCE_INDEX;
        src.pResource = upload; src.Type = D3D12_TEXTURE_COPY_TYPE_PLACED_FOOTPRINT;
        src.PlacedFootprint.Footprint.Format = DXGI_FORMAT_R8G8B8A8_UNORM; src.PlacedFootprint.Footprint.Width = 2;
        src.PlacedFootprint.Footprint.Height = 2; src.PlacedFootprint.Footprint.Depth = 1; src.PlacedFootprint.Footprint.RowPitch = 256;
        ID3D12GraphicsCommandList_CopyTextureRegion(list, &dst, 0, 0, 0, &src, NULL);
        transition(texture, D3D12_RESOURCE_STATE_COPY_DEST, D3D12_RESOURCE_STATE_PIXEL_SHADER_RESOURCE);
        submit();
        ID3D12Resource_Release(upload);

        CHECK(ID3D12Device_CreateDescriptorHeap(device, &hd, &IID_ID3D12DescriptorHeap, (void **)&heap), "CreateDescriptorHeap");
        step = ID3D12Device_GetDescriptorHandleIncrementSize(device, D3D12_DESCRIPTOR_HEAP_TYPE_CBV_SRV_UAV);
        cpu = ID3D12DescriptorHeap_GetCPUDescriptorHandleForHeapStart(heap);
        gpu = ID3D12DescriptorHeap_GetGPUDescriptorHandleForHeapStart(heap);
        memset(&sd, 0, sizeof(sd));
        sd.Format = DXGI_FORMAT_R8G8B8A8_UNORM; sd.ViewDimension = D3D12_SRV_DIMENSION_TEXTURE2D;
        sd.Shader4ComponentMapping = D3D12_DEFAULT_SHADER_4_COMPONENT_MAPPING; sd.Texture2D.MipLevels = 1;
        ID3D12Device_CreateShaderResourceView(device, texture, &sd, cpu);
        cpu.ptr += step;
        ID3D12Device_CreateShaderResourceView(device, NULL, &sd, cpu);
        cpu.ptr += step;   /* [2] is filled by the int64 check */
    }

    /* Root signatures. Drawing: a table with one texture at t0, and a constant buffer at b0 given by address. */
    {
        D3D12_DESCRIPTOR_RANGE range = { D3D12_DESCRIPTOR_RANGE_TYPE_SRV, 1, 0, 0, 0 };
        D3D12_DESCRIPTOR_RANGE cbv_range = { D3D12_DESCRIPTOR_RANGE_TYPE_CBV, 1, 0, 1, 0 };   /* b0, space1 */
        D3D12_ROOT_PARAMETER p[3];

        memset(p, 0, sizeof(p));
        p[0].ParameterType = D3D12_ROOT_PARAMETER_TYPE_DESCRIPTOR_TABLE;
        p[0].DescriptorTable.NumDescriptorRanges = 1; p[0].DescriptorTable.pDescriptorRanges = &range;
        p[1].ParameterType = D3D12_ROOT_PARAMETER_TYPE_CBV;
        draw_signature = make_root_signature(p, 2, "root signature (table and constant buffer)");

        /* int64: output view u0 and constant buffer b0 by address, a second constant buffer in a table. */
        memset(p, 0, sizeof(p));
        p[0].ParameterType = D3D12_ROOT_PARAMETER_TYPE_UAV;
        p[1].ParameterType = D3D12_ROOT_PARAMETER_TYPE_CBV;
        p[2].ParameterType = D3D12_ROOT_PARAMETER_TYPE_DESCRIPTOR_TABLE;
        p[2].DescriptorTable.NumDescriptorRanges = 1; p[2].DescriptorTable.pDescriptorRanges = &cbv_range;
        int64_signature = make_root_signature(p, 3, "root signature (int64)");

        /* The rest: an input buffer t0 and an output buffer u0, both by address. */
        memset(p, 0, sizeof(p));
        p[0].ParameterType = D3D12_ROOT_PARAMETER_TYPE_SRV;
        p[1].ParameterType = D3D12_ROOT_PARAMETER_TYPE_UAV;
        buffers_signature = make_root_signature(p, 2, "root signature (two buffers)");
    }

    /* draw, texture and draw, null: vs_6_0 and ps_6_0. */
    pipeline = make_graphics(draw_signature, vs_fullscreen, ps_texture_load, "draw, texture (vs_6_0, ps_6_0, Texture2D.Load from a descriptor table)");
    if (pipeline)
    {
        begin_draw(rtv, draw_signature, pipeline);
        ID3D12GraphicsCommandList_SetDescriptorHeaps(list, 1, &heap);
        ID3D12GraphicsCommandList_SetGraphicsRootDescriptorTable(list, 0, gpu);
        ID3D12GraphicsCommandList_DrawInstanced(list, 3, 1, 0, 0);
        read_target(target, got);
        memset(want, 0, sizeof(want));
        memcpy(want[0], texels[0], 4); memcpy(want[1], texels[1], 4);
        memcpy(want[TARGET_SIZE], texels[2], 4); memcpy(want[TARGET_SIZE + 1], texels[3], 4);
        check_pixels("draw, texture (vs_6_0, ps_6_0, Texture2D.Load from a descriptor table)", got, want);

        begin_draw(rtv, draw_signature, pipeline);
        ID3D12GraphicsCommandList_SetDescriptorHeaps(list, 1, &heap);
        gpu.ptr += step;
        ID3D12GraphicsCommandList_SetGraphicsRootDescriptorTable(list, 0, gpu);
        gpu.ptr -= step;
        ID3D12GraphicsCommandList_DrawInstanced(list, 3, 1, 0, 0);
        read_target(target, got);
        memset(want, 0, sizeof(want));
        check_pixels("draw, null (the same shaders reading a null view: zeros)", got, want);
        ID3D12PipelineState_Release(pipeline);
    }

    /* draw, constant: the index is at offset 0 of the constant buffer; two buffers 256 bytes apart. */
    pipeline = make_graphics(draw_signature, vs_fullscreen, ps_root_constant, "draw, constant (ps_6_0, root constant buffer view, constant arrays)");
    if (pipeline)
    {
        static const unsigned char left[4] = { 0x00, 0xff, 0xbf, 0xff };    /* index 3: (-513, 0xff800000, 0.75, 1) */
        static const unsigned char right[4] = { 0x00, 0x00, 0x00, 0xff };   /* index 5: (0, 0, 0, 1) */
        D3D12_RECT half = { 0, 0, TARGET_SIZE / 2, TARGET_SIZE };
        unsigned int indices[128];

        memset(indices, 0, sizeof(indices));
        indices[0] = 3; indices[64] = 5;
        upload = make_upload(indices, sizeof(indices), sizeof(indices));
        begin_draw(rtv, draw_signature, pipeline);
        ID3D12GraphicsCommandList_SetDescriptorHeaps(list, 1, &heap);
        ID3D12GraphicsCommandList_SetGraphicsRootDescriptorTable(list, 0, gpu);
        ID3D12GraphicsCommandList_RSSetScissorRects(list, 1, &half);
        ID3D12GraphicsCommandList_SetGraphicsRootConstantBufferView(list, 1, ID3D12Resource_GetGPUVirtualAddress(upload));
        ID3D12GraphicsCommandList_DrawInstanced(list, 3, 1, 0, 0);
        half.left = TARGET_SIZE / 2; half.right = TARGET_SIZE;
        ID3D12GraphicsCommandList_RSSetScissorRects(list, 1, &half);
        ID3D12GraphicsCommandList_SetGraphicsRootConstantBufferView(list, 1, ID3D12Resource_GetGPUVirtualAddress(upload) + 256);
        ID3D12GraphicsCommandList_DrawInstanced(list, 3, 1, 0, 0);
        read_target(target, got);
        for (i = 0; i < TARGET_SIZE * TARGET_SIZE; i++) memcpy(want[i], (i % TARGET_SIZE) < TARGET_SIZE / 2 ? left : right, 4);
        check_pixels("draw, constant (ps_6_0, root constant buffer view, constant arrays)", got, want);
        ID3D12PipelineState_Release(pipeline);
        ID3D12Resource_Release(upload);
    }

    /* compute, int64: both constant buffers hold the words 0..63, read as eight vectors of four 64-bit integers. */
    if (!o1.Int64ShaderOps) printf("compute, int64 (cs_6_0, 64-bit integers, constant buffers, unordered access view): skipped, no 64-bit integers\n");
    else if ((pipeline = make_compute(int64_signature, cs_int64, "compute, int64 (cs_6_0, 64-bit integers, constant buffers, unordered access view)")))
    {
        static const unsigned int expected[16] = {
            0x0c080400, 0x0e0a0602, 0x1c181410, 0x1e1a1612, 0x2c282420, 0x2e2a2622, 0x3c383430, 0x3e3a3632,
            0x4c484440, 0x4e4a4642, 0x5c585450, 0x5e5a5652, 0x6c686460, 0x6e6a6662, 0x7c787470, 0x7e7a7672 };
        D3D12_CONSTANT_BUFFER_VIEW_DESC cd;
        ID3D12Resource *output = make_output(256);
        unsigned int input[64], result[16];

        for (i = 0; i < 64; i++) input[i] = i;
        upload = make_upload(input, sizeof(input), sizeof(input));
        cd.BufferLocation = ID3D12Resource_GetGPUVirtualAddress(upload); cd.SizeInBytes = sizeof(input);
        ID3D12Device_CreateConstantBufferView(device, &cd, cpu);
        ID3D12GraphicsCommandList_SetComputeRootSignature(list, int64_signature);
        ID3D12GraphicsCommandList_SetDescriptorHeaps(list, 1, &heap);
        ID3D12GraphicsCommandList_SetPipelineState(list, pipeline);
        ID3D12GraphicsCommandList_SetComputeRootUnorderedAccessView(list, 0, ID3D12Resource_GetGPUVirtualAddress(output));
        ID3D12GraphicsCommandList_SetComputeRootConstantBufferView(list, 1, ID3D12Resource_GetGPUVirtualAddress(upload));
        gpu.ptr += 2 * step;
        ID3D12GraphicsCommandList_SetComputeRootDescriptorTable(list, 2, gpu);
        gpu.ptr -= 2 * step;
        ID3D12GraphicsCommandList_Dispatch(list, 1, 1, 1);
        read_output(output, result, sizeof(result));
        check_words("compute, int64 (cs_6_0, 64-bit integers, constant buffers, unordered access view)", result, expected, 16);
        ID3D12PipelineState_Release(pipeline); ID3D12Resource_Release(output); ID3D12Resource_Release(upload);
    }

    /* compute, 6.4: three rows of (a, b, acc); the result is acc plus the sum of the four byte products. */
    if (highest < 0x64) printf("compute, 6.4 (cs_6_4, dot4add_u8packed): skipped, the device stops at shader model %u.%u\n", highest >> 4, highest & 15);
    else if ((pipeline = make_compute(buffers_signature, cs_dot4add, "compute, 6.4 (cs_6_4, dot4add_u8packed)")))
    {
        static const unsigned int input[9] = { 0x010203ff, 0x05ff0708, 1000,  0x01010101, 0x01010101, 0xffffffff,  0x10203040, 0x02030405, 7 };
        static const unsigned int expected[3] = { 1000 + 1 * 5 + 2 * 255 + 3 * 7 + 255 * 8, 3, 7 + 0x10 * 2 + 0x20 * 3 + 0x30 * 4 + 0x40 * 5 };
        ID3D12Resource *output = make_output(256);
        unsigned int result[3];

        upload = make_upload(input, sizeof(input), 256);
        ID3D12GraphicsCommandList_SetComputeRootSignature(list, buffers_signature);
        ID3D12GraphicsCommandList_SetPipelineState(list, pipeline);
        ID3D12GraphicsCommandList_SetComputeRootShaderResourceView(list, 0, ID3D12Resource_GetGPUVirtualAddress(upload));
        ID3D12GraphicsCommandList_SetComputeRootUnorderedAccessView(list, 1, ID3D12Resource_GetGPUVirtualAddress(output));
        ID3D12GraphicsCommandList_Dispatch(list, 3, 1, 1);
        read_output(output, result, sizeof(result));
        check_words("compute, 6.4 (cs_6_4, dot4add_u8packed)", result, expected, 3);
        ID3D12PipelineState_Release(pipeline); ID3D12Resource_Release(output); ID3D12Resource_Release(upload);
    }

    /* compute, 6.5: one group of sixteen threads, which must be sixteen lanes of one wave. */
    if (highest < 0x65) printf("compute, 6.5 (cs_6_5, WaveMatch): skipped, the device stops at shader model %u.%u\n", highest >> 4, highest & 15);
    else if (!o1.WaveOps || o1.WaveLaneCountMin < 16) printf("compute, 6.5 (cs_6_5, WaveMatch): skipped, needs wave operations with 16 lanes or more\n");
    else if ((pipeline = make_compute(buffers_signature, cs_wave_match, "compute, 6.5 (cs_6_5, WaveMatch)")))
    {
        static const unsigned int input[16] = { 20, 50, 80, 100, 40, 20, 90, 20, 10, 0, 20, 50, 80, 90, 110, 120 };
        static const unsigned int expected[16] = { 0x4a1, 0x802, 0x1004, 0x8, 0x10, 0x4a1, 0x2040, 0x4a1, 0x100, 0x200, 0x4a1, 0x802, 0x1004, 0x2040, 0x4000, 0x8000 };
        ID3D12Resource *output = make_output(256);
        unsigned int result[16];

        upload = make_upload(input, sizeof(input), 256);
        ID3D12GraphicsCommandList_SetComputeRootSignature(list, buffers_signature);
        ID3D12GraphicsCommandList_SetPipelineState(list, pipeline);
        ID3D12GraphicsCommandList_SetComputeRootShaderResourceView(list, 0, ID3D12Resource_GetGPUVirtualAddress(upload));
        ID3D12GraphicsCommandList_SetComputeRootUnorderedAccessView(list, 1, ID3D12Resource_GetGPUVirtualAddress(output));
        ID3D12GraphicsCommandList_Dispatch(list, 1, 1, 1);
        read_output(output, result, sizeof(result));
        check_words("compute, 6.5 (cs_6_5, WaveMatch)", result, expected, 16);
        ID3D12PipelineState_Release(pipeline); ID3D12Resource_Release(output); ID3D12Resource_Release(upload);
    }

    /* draw, 6.2: the input buffer holds eight halfs 1.0, 1.25, ... 2.75 as two vectors A0 and A1. The pixel
     * shader writes A0 + A1 and A0 - A1 as halfs and returns 0.5 * 256 / 255, which is 80 in every channel. */
    if (highest < 0x62) printf("draw, 6.2 (vs_6_2, ps_6_2, 16-bit floats): skipped, the device stops at shader model %u.%u\n", highest >> 4, highest & 15);
    else if (!o4.Native16BitShaderOpsSupported) printf("draw, 6.2 (vs_6_2, ps_6_2, 16-bit floats): skipped, no native 16-bit shader operations\n");
    else if ((pipeline = make_graphics(buffers_signature, vs_fp16, ps_fp16, "draw, 6.2 (vs_6_2, ps_6_2, 16-bit floats)")))
    {
        static const unsigned short expected[8] = { 0x4080, 0x40c0, 0x4100, 0x4140, 0xb400, 0xb400, 0xb400, 0xb400 };
        static const unsigned char grey[4] = { 0x80, 0x80, 0x80, 0x80 }, untouched[4] = { 0x33, 0x66, 0x99, 0xcc };
        D3D12_VIEWPORT viewport = { 0.0f, 0.0f, 1.0f, 1.0f, 0.0f, 1.0f };
        D3D12_RECT scissor = { 0, 0, 1, 1 };
        ID3D12Resource *output = make_output(256);
        unsigned short halfs[8], result[8];
        unsigned int wrong = 0;

        for (i = 0; i < 8; i++) halfs[i] = 0x3c00 + (i << 6);
        upload = make_upload(halfs, sizeof(halfs), 256);
        begin_draw(rtv, buffers_signature, pipeline);
        ID3D12GraphicsCommandList_RSSetViewports(list, 1, &viewport);   /* one pixel, so the varying is 0.5 at its centre */
        ID3D12GraphicsCommandList_RSSetScissorRects(list, 1, &scissor);
        ID3D12GraphicsCommandList_SetGraphicsRootShaderResourceView(list, 0, ID3D12Resource_GetGPUVirtualAddress(upload));
        ID3D12GraphicsCommandList_SetGraphicsRootUnorderedAccessView(list, 1, ID3D12Resource_GetGPUVirtualAddress(output));
        ID3D12GraphicsCommandList_DrawInstanced(list, 3, 1, 0, 0);
        read_target(target, got);
        read_output(output, result, sizeof(result));
        for (i = 0; i < TARGET_SIZE * TARGET_SIZE; i++) memcpy(want[i], i ? untouched : grey, 4);
        for (i = 0; i < 8; i++) if (result[i] != expected[i]) wrong++;
        if (wrong)
        {
            printf("draw, 6.2 (vs_6_2, ps_6_2, 16-bit floats): FAILED, %u of 8 halfs written by the pixel shader wrong\n", wrong);
            for (i = 0; i < 8; i++) if (result[i] != expected[i]) printf("  half %u: 0x%04x, expected 0x%04x\n", i, result[i], expected[i]);
            failures++;
        }
        else check_pixels("draw, 6.2 (vs_6_2, ps_6_2, 16-bit floats)", got, want);
        ID3D12PipelineState_Release(pipeline); ID3D12Resource_Release(output); ID3D12Resource_Release(upload);
    }

    if (failures) { printf("d3d12-dxil-draw: FAILED (%d check%s)\n", failures, failures == 1 ? "" : "s"); return 1; }
    printf("d3d12-dxil-draw: ok\n");
    return 0;
}
