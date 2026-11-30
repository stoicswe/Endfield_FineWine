/* d3d12-execute-indirect.c: ExecuteIndirect with command signatures that change state per
 * command (root constants, vertex buffer views, index buffer views), off screen. No window and
 * no swap chain.
 *
 * Games that draw from the GPU (one ExecuteIndirect for many objects, each with its own
 * constants and buffers) need this. vkd3d-proton turns such a signature into Vulkan's
 * VK_EXT_device_generated_commands; a driver without that extension (or one that lacks a
 * shader stage vkd3d-proton asks for) gets a FIXME, "Device generated commands is not supported
 * by implementation", and every command then draws with whatever constants and buffers were
 * bound before: the objects land in the wrong place with the wrong colour. That is the check.
 *
 * The target is 16x16, split into 4x4 cells of 4x4 pixels. Command i of a graphics signature
 * draws a quad over cell (column i, row (3i+1) mod 4) taken from its own vertex buffer view
 * (the strides 8 and 16 alternate), in a colour from its own four root constants. Before the
 * ExecuteIndirect, other constants (grey) and another vertex buffer (the whole target) are
 * bound, so a command that is not given its own state paints the wrong cells or the wrong
 * colour.
 *
 * One line per check:
 *   draw           CONSTANT + VERTEX_BUFFER_VIEW + DRAW, 4 commands
 *   draw, count    the same signature, 4 commands at most, a count buffer saying 2
 *   draw indexed   CONSTANT + INDEX_BUFFER_VIEW + VERTEX_BUFFER_VIEW + DRAW_INDEXED, 4 commands,
 *                  16-bit and 32-bit index buffers alternating
 *   indexed, count the same with a count buffer saying 3
 *   dispatch       CONSTANT + DISPATCH, 3 commands of 1, 2 and 3 groups; the shader adds the OR
 *                  of its four constants to one word, so each command shows as one hex digit
 *   dispatch, count the same with a count buffer saying 2
 * The last line is "d3d12-execute-indirect: ok", or names what failed.
 *
 * The shaders are DXBC (Shader Model 5), so Wine's own vkd3d can run the program too. They are
 * from vkd3d-proton's test suite (tests/shaders/command/execute_indirect_vs.vs_5_0.hlsl,
 * tests/shaders/pso/ps_null_root_signature.ps_5_0.hlsl and
 * tests/shaders/command/execute_indirect_multi_dispatch_root_constants.cs_5_0.hlsl, compiled in
 * its tests/shaders/.../headers, commit 71cae09; copyright the vkd3d-proton project authors,
 * LGPL-2.1-or-later). Their HLSL is shown above each. */
#define COBJMACROS
#define WIDL_C_INLINE_WRAPPERS   /* gives the C wrappers for methods that return a struct */
#include <windows.h>
#include <d3d12.h>
#include <dxgi1_4.h>
#include <stdio.h>
#include <string.h>

/*  struct vs_data { float4 pos : SV_POSITION; float4 color : COLOR; };
 *  void main(in struct vs_data vs_input, out struct vs_data vs_output)
 *  {
 *      vs_output.pos = vs_input.pos;
 *      vs_output.color = vs_input.color;
 *  } */
static const DWORD vs_passthrough[] =
{
    0x43425844, 0xff51cfed, 0xaeca5b41, 0xe182b66c, 0xa4acff45, 0x00000001, 0x00000148, 0x00000003,
    0x0000002c, 0x00000080, 0x000000d4, 0x4e475349, 0x0000004c, 0x00000002, 0x00000008, 0x00000038,
    0x00000000, 0x00000000, 0x00000003, 0x00000000, 0x00000f0f, 0x00000044, 0x00000000, 0x00000000,
    0x00000003, 0x00000001, 0x00000f0f, 0x505f5653, 0x5449534f, 0x004e4f49, 0x4f4c4f43, 0xabab0052,
    0x4e47534f, 0x0000004c, 0x00000002, 0x00000008, 0x00000038, 0x00000000, 0x00000001, 0x00000003,
    0x00000000, 0x0000000f, 0x00000044, 0x00000000, 0x00000000, 0x00000003, 0x00000001, 0x0000000f,
    0x505f5653, 0x5449534f, 0x004e4f49, 0x4f4c4f43, 0xabab0052, 0x58454853, 0x0000006c, 0x00010050,
    0x0000001b, 0x0100086a, 0x0300005f, 0x001010f2, 0x00000000, 0x0300005f, 0x001010f2, 0x00000001,
    0x04000067, 0x001020f2, 0x00000000, 0x00000001, 0x03000065, 0x001020f2, 0x00000001, 0x05000036,
    0x001020f2, 0x00000000, 0x00101e46, 0x00000000, 0x05000036, 0x001020f2, 0x00000001, 0x00101e46,
    0x00000001, 0x0100003e,
};

/*  cbuffer info_t : register(b0) { float4 color; };
 *  [RootSignature("RootConstants(num32BitConstants=4, b0)")]
 *  float4 main() : SV_TARGET0 { return color; } */
static const DWORD ps_root_color[] =
{
    0x43425844, 0x8f5e3ee2, 0x0d8ffa83, 0x9d34e012, 0x6e287df7, 0x00000001, 0x000000f8, 0x00000004,
    0x00000030, 0x00000040, 0x00000074, 0x000000c0, 0x4e475349, 0x00000008, 0x00000000, 0x00000008,
    0x4e47534f, 0x0000002c, 0x00000001, 0x00000008, 0x00000020, 0x00000000, 0x00000000, 0x00000003,
    0x00000000, 0x0000000f, 0x545f5653, 0x45475241, 0xabab0054, 0x58454853, 0x00000044, 0x00000050,
    0x00000011, 0x0100086a, 0x04000059, 0x00208e46, 0x00000000, 0x00000001, 0x03000065, 0x001020f2,
    0x00000000, 0x06000036, 0x001020f2, 0x00000000, 0x00208e46, 0x00000000, 0x00000000, 0x0100003e,
    0x30535452, 0x00000030, 0x00000002, 0x00000001, 0x00000018, 0x00000000, 0x00000030, 0x00000000,
    0x00000001, 0x00000000, 0x00000024, 0x00000000, 0x00000000, 0x00000004,
};

/*  RWStructuredBuffer<uint> RWBuf : register(u0);
 *  cbuffer C : register(b0) { uint4 v; };
 *  [numthreads(1, 1, 1)]
 *  void main() { uint o; InterlockedAdd(RWBuf[0], v.x | v.y | v.z | v.w, o); } */
static const DWORD cs_or_add[] =
{
    0x43425844, 0x7a70560a, 0x4aa2793e, 0x14ed39f7, 0xa8aea1d3, 0x00000001, 0x00000128, 0x00000003,
    0x0000002c, 0x0000003c, 0x0000004c, 0x4e475349, 0x00000008, 0x00000000, 0x00000008, 0x4e47534f,
    0x00000008, 0x00000000, 0x00000008, 0x58454853, 0x000000d4, 0x00050050, 0x00000035, 0x0100086a,
    0x04000059, 0x00208e46, 0x00000000, 0x00000001, 0x0400009e, 0x0011e000, 0x00000000, 0x00000004,
    0x02000068, 0x00000001, 0x0400009b, 0x00000001, 0x00000001, 0x00000001, 0x0900003c, 0x00100012,
    0x00000000, 0x0020801a, 0x00000000, 0x00000000, 0x0020800a, 0x00000000, 0x00000000, 0x0800003c,
    0x00100012, 0x00000000, 0x0010000a, 0x00000000, 0x0020802a, 0x00000000, 0x00000000, 0x0800003c,
    0x00100012, 0x00000000, 0x0010000a, 0x00000000, 0x0020803a, 0x00000000, 0x00000000, 0x0a0000ad,
    0x0011e000, 0x00000000, 0x00004002, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x0010000a,
    0x00000000, 0x0100003e,
};

/* D3D12_OPTIONS21, which not every set of headers has (llvm-mingw's does not) */
struct options21 { UINT work_graphs_tier, execute_indirect_tier; BOOL sample_cmp_gradient_and_bias, extended_command_info; };
#define FEATURE_OPTIONS21 ((D3D12_FEATURE)53)
#define EXECUTE_INDIRECT_TIER_1_1 11

#define W 16
#define CELL 4
#define COMMANDS 4

static ID3D12Device *device;
static ID3D12CommandQueue *queue;
static ID3D12CommandAllocator *allocator;
static ID3D12GraphicsCommandList *list;
static ID3D12Resource *readback;            /* 4096 bytes */
static int failures;

static void failed(const char *what, HRESULT hr)
{
    printf("d3d12-execute-indirect: %s failed 0x%08lx\n", what, (unsigned long)hr);
    ExitProcess(1);
}
#define CHECK(hr, what) do { HRESULT hr_ = (hr); if (FAILED(hr_)) failed(what, hr_); } while (0)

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
    if (wait != WAIT_OBJECT_0) { printf("d3d12-execute-indirect: the GPU did not finish\n"); ExitProcess(1); }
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

/* One upload buffer holds everything the commands read: argument buffers, vertex and index
 * buffers, count buffers. Pieces are handed out 256-byte aligned. */
static ID3D12Resource *upload;
static unsigned char *upload_map;
static UINT64 upload_used;
#define UPLOAD_SIZE (64 * 1024)

static void *piece(UINT64 size, D3D12_GPU_VIRTUAL_ADDRESS *va, UINT64 *offset)
{
    void *p;
    upload_used = (upload_used + 255) & ~(UINT64)255;
    if (upload_used + size > UPLOAD_SIZE) { printf("d3d12-execute-indirect: upload buffer too small\n"); ExitProcess(1); }
    p = upload_map + upload_used;
    if (va) *va = ID3D12Resource_GetGPUVirtualAddress(upload) + upload_used;
    if (offset) *offset = upload_used;
    upload_used += size;
    return p;
}

static void transition(ID3D12Resource *resource, D3D12_RESOURCE_STATES before, D3D12_RESOURCE_STATES after)
{
    D3D12_RESOURCE_BARRIER b = { D3D12_RESOURCE_BARRIER_TYPE_TRANSITION };
    b.Transition.pResource = resource; b.Transition.Subresource = D3D12_RESOURCE_BARRIER_ALL_SUBRESOURCES;
    b.Transition.StateBefore = before; b.Transition.StateAfter = after;
    ID3D12GraphicsCommandList_ResourceBarrier(list, 1, &b);
}

static void read_mapped(void *out, size_t size)
{
    D3D12_RANGE range = { 0, 4096 }, none = { 0, 0 };
    unsigned char *p = NULL;
    CHECK(ID3D12Resource_Map(readback, 0, &range, (void **)&p), "Map (readback)");
    memcpy(out, p, size);
    ID3D12Resource_Unmap(readback, 0, &none);
}

static ID3D12RootSignature *make_root_signature(const D3D12_ROOT_PARAMETER *parameters, unsigned int count,
                                                D3D12_ROOT_SIGNATURE_FLAGS flags, const char *what)
{
    D3D12_ROOT_SIGNATURE_DESC d = { count, parameters, 0, NULL, flags };
    ID3D12RootSignature *signature = NULL;
    ID3DBlob *blob = NULL;

    CHECK(D3D12SerializeRootSignature(&d, D3D_ROOT_SIGNATURE_VERSION_1_0, &blob, NULL), what);
    CHECK(ID3D12Device_CreateRootSignature(device, 0, ID3D10Blob_GetBufferPointer(blob), ID3D10Blob_GetBufferSize(blob),
                                           &IID_ID3D12RootSignature, (void **)&signature), what);
    ID3D10Blob_Release(blob);
    return signature;
}

/* A command signature that cannot be made is a failed check, not the end of the run. */
static ID3D12CommandSignature *make_command_signature(const D3D12_INDIRECT_ARGUMENT_DESC *args, unsigned int count,
                                                      UINT stride, ID3D12RootSignature *root, const char *what)
{
    D3D12_COMMAND_SIGNATURE_DESC d = { stride, count, args, 0 };
    ID3D12CommandSignature *signature = NULL;
    HRESULT hr = ID3D12Device_CreateCommandSignature(device, &d, root, &IID_ID3D12CommandSignature, (void **)&signature);
    if (FAILED(hr)) { printf("%s: FAILED, CreateCommandSignature 0x%08lx\n", what, (unsigned long)hr); failures++; return NULL; }
    return signature;
}

/* What command i draws: its colour, its cell. */
static const float colors[COMMANDS][4] = { { 1, 0, 0, 1 }, { 0, 1, 0, 1 }, { 0, 0, 1, 1 }, { 1, 1, 0, 1 } };
static const float grey[4] = { 0.5f, 0.5f, 0.5f, 1.0f };
static int row_of(int i) { return (i * 3 + 1) % 4; }

static void quad(int col, int row, float out[4][2])
{
    float x0 = -1.0f + col * 0.5f, x1 = x0 + 0.5f, y0 = 1.0f - row * 0.5f, y1 = y0 - 0.5f;
    out[0][0] = x0; out[0][1] = y0; out[1][0] = x1; out[1][1] = y0;
    out[2][0] = x1; out[2][1] = y1; out[3][0] = x0; out[3][1] = y1;
}

/* Writes the vertices of command i's quad (6 for a list, 4 for indexed) with 'stride' and
 * returns its view. */
static D3D12_VERTEX_BUFFER_VIEW make_vertices(int i, int indexed)
{
    static const int list_order[6] = { 0, 1, 3, 1, 2, 3 };
    D3D12_VERTEX_BUFFER_VIEW v;
    UINT stride = (i & 1) ? 16 : 8, n = indexed ? 4 : 6, k;
    float corners[4][2];
    unsigned char *p;

    quad(i, row_of(i), corners);
    p = piece(n * stride, &v.BufferLocation, NULL);
    for (k = 0; k < n; k++)
    {
        memcpy(p + k * stride, corners[indexed ? k : list_order[k]], 8);
        if (stride > 8) { static const float junk[2] = { 7.0f, 7.0f }; memcpy(p + k * stride + 8, junk, 8); }
    }
    v.SizeInBytes = n * stride; v.StrideInBytes = stride;
    return v;
}

static D3D12_INDEX_BUFFER_VIEW make_indices(int i)
{
    static const unsigned int order[6] = { 0, 1, 3, 1, 2, 3 };
    D3D12_INDEX_BUFFER_VIEW v;
    int big = i & 1, k;
    void *p = piece(6 * 4, &v.BufferLocation, NULL);
    for (k = 0; k < 6; k++) { if (big) ((UINT *)p)[k] = order[k]; else ((USHORT *)p)[k] = order[k]; }
    v.SizeInBytes = big ? 24 : 12; v.Format = big ? DXGI_FORMAT_R32_UINT : DXGI_FORMAT_R16_UINT;
    return v;
}

/* Argument buffers as the application writes them: packed, in the order of the signature. */
#pragma pack(push, 4)
struct draw_command { float color[4]; D3D12_VERTEX_BUFFER_VIEW vbv; D3D12_DRAW_ARGUMENTS draw; };
struct indexed_command { float color[4]; D3D12_INDEX_BUFFER_VIEW ibv; D3D12_VERTEX_BUFFER_VIEW vbv; D3D12_DRAW_INDEXED_ARGUMENTS draw; };
struct dispatch_command { UINT v[4]; D3D12_DISPATCH_ARGUMENTS dispatch; };
#pragma pack(pop)

static UINT64 make_count(UINT value)
{
    UINT64 offset;
    *(UINT *)piece(4, NULL, &offset) = value;
    return offset;
}

static ID3D12Resource *target;
static D3D12_CPU_DESCRIPTOR_HANDLE rtv;

/* Clears, binds the pipeline and the state the commands must replace, runs 'signature' over
 * 'argument_offset' of the upload buffer, reads the target and compares every cell. */
static void run_draw(const char *what, ID3D12CommandSignature *signature, ID3D12RootSignature *root, ID3D12PipelineState *pipeline,
                     UINT64 argument_offset, UINT max_commands, UINT64 count_offset, unsigned int drawn, int indexed)
{
    static const float clear[4] = { 0, 0, 0, 0 };
    D3D12_VIEWPORT viewport = { 0.0f, 0.0f, W, W, 0.0f, 1.0f };
    D3D12_RECT scissor = { 0, 0, W, W };
    D3D12_TEXTURE_COPY_LOCATION dst = { readback, D3D12_TEXTURE_COPY_TYPE_PLACED_FOOTPRINT }, src = { target, D3D12_TEXTURE_COPY_TYPE_SUBRESOURCE_INDEX };
    D3D12_VERTEX_BUFFER_VIEW everywhere;
    D3D12_INDEX_BUFFER_VIEW other_ibv;
    unsigned char pixels[W * 64];
    unsigned int row, col, x, y, wrong = 0;
    float corners[4][2];
    float *p;

    if (!signature || !pipeline) { printf("%s: FAILED (nothing to run)\n", what); failures++; return; }

    /* A quad over the whole target with stride 8, and an index buffer that draws nothing useful. */
    p = piece(6 * 8, &everywhere.BufferLocation, NULL);
    corners[0][0] = -1; corners[0][1] = 1; corners[1][0] = 1; corners[1][1] = 1; corners[2][0] = 1; corners[2][1] = -1;
    corners[3][0] = -1; corners[3][1] = -1;
    memcpy(p, corners[0], 8); memcpy(p + 2, corners[1], 8); memcpy(p + 4, corners[3], 8);
    memcpy(p + 6, corners[1], 8); memcpy(p + 8, corners[2], 8); memcpy(p + 10, corners[3], 8);
    everywhere.SizeInBytes = 48; everywhere.StrideInBytes = 8;
    { USHORT *ip = piece(12, &other_ibv.BufferLocation, NULL); memset(ip, 0, 12); }
    other_ibv.SizeInBytes = 12; other_ibv.Format = DXGI_FORMAT_R16_UINT;

    ID3D12GraphicsCommandList_OMSetRenderTargets(list, 1, &rtv, FALSE, NULL);
    ID3D12GraphicsCommandList_ClearRenderTargetView(list, rtv, clear, 0, NULL);
    ID3D12GraphicsCommandList_SetGraphicsRootSignature(list, root);
    ID3D12GraphicsCommandList_SetPipelineState(list, pipeline);
    ID3D12GraphicsCommandList_RSSetViewports(list, 1, &viewport);
    ID3D12GraphicsCommandList_RSSetScissorRects(list, 1, &scissor);
    ID3D12GraphicsCommandList_IASetPrimitiveTopology(list, D3D_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
    ID3D12GraphicsCommandList_SetGraphicsRoot32BitConstants(list, 0, 4, grey, 0);
    ID3D12GraphicsCommandList_IASetVertexBuffers(list, 0, 1, &everywhere);
    if (indexed) ID3D12GraphicsCommandList_IASetIndexBuffer(list, &other_ibv);
    ID3D12GraphicsCommandList_ExecuteIndirect(list, signature, max_commands, upload, argument_offset,
                                              count_offset != ~(UINT64)0 ? upload : NULL, count_offset != ~(UINT64)0 ? count_offset : 0);

    dst.PlacedFootprint.Offset = 0;
    dst.PlacedFootprint.Footprint.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
    dst.PlacedFootprint.Footprint.Width = W; dst.PlacedFootprint.Footprint.Height = W;
    dst.PlacedFootprint.Footprint.Depth = 1; dst.PlacedFootprint.Footprint.RowPitch = 256;
    transition(target, D3D12_RESOURCE_STATE_RENDER_TARGET, D3D12_RESOURCE_STATE_COPY_SOURCE);
    ID3D12GraphicsCommandList_CopyTextureRegion(list, &dst, 0, 0, 0, &src, NULL);
    transition(target, D3D12_RESOURCE_STATE_COPY_SOURCE, D3D12_RESOURCE_STATE_RENDER_TARGET);
    submit();
    {
        unsigned char all[W * 256];
        read_mapped(all, sizeof(all));
        for (y = 0; y < W; y++) memcpy(pixels + y * 64, all + y * 256, 64);
    }

    for (row = 0; row < 4; row++)
        for (col = 0; col < 4; col++)
        {
            unsigned char want[4] = { 0, 0, 0, 0 };
            if (col < drawn && row_of(col) == (int)row)
                for (x = 0; x < 4; x++) want[x] = (unsigned char)(colors[col][x] * 255.0f);
            /* the middle 2x2 pixels of the cell: edges are left out, nothing depends on rounding */
            for (y = row * CELL + 1; y < row * CELL + 3; y++)
                for (x = col * CELL + 1; x < col * CELL + 3; x++)
                {
                    const unsigned char *got = pixels + y * 64 + x * 4;
                    if (memcmp(got, want, 4))
                    {
                        if (wrong < 4)
                            printf("  %s: pixel %u,%u (cell %u,%u): %02x %02x %02x %02x, expected %02x %02x %02x %02x\n", what, x, y, col, row,
                                   got[0], got[1], got[2], got[3], want[0], want[1], want[2], want[3]);
                        wrong++;
                    }
                }
        }
    if (!wrong) printf("%s: ok\n", what);
    else { printf("%s: FAILED, %u of 64 checked pixels wrong\n", what, wrong); failures++; }
}

static void run_dispatch(const char *what, ID3D12CommandSignature *signature, ID3D12RootSignature *root, ID3D12PipelineState *pipeline,
                         ID3D12Resource *output, UINT64 argument_offset, UINT64 count_offset, UINT expected)
{
    static const UINT junk[4] = { 0x10000000, 0, 0, 0 };
    static const UINT zero[4] = { 0, 0, 0, 0 };
    D3D12_GPU_VIRTUAL_ADDRESS zero_va;
    UINT64 zero_offset;
    UINT got = 0;

    if (!signature || !pipeline) { printf("%s: FAILED (nothing to run)\n", what); failures++; return; }

    memcpy(piece(16, &zero_va, &zero_offset), zero, 16);
    transition(output, D3D12_RESOURCE_STATE_UNORDERED_ACCESS, D3D12_RESOURCE_STATE_COPY_DEST);
    ID3D12GraphicsCommandList_CopyBufferRegion(list, output, 0, upload, zero_offset, 16);
    transition(output, D3D12_RESOURCE_STATE_COPY_DEST, D3D12_RESOURCE_STATE_UNORDERED_ACCESS);
    ID3D12GraphicsCommandList_SetComputeRootSignature(list, root);
    ID3D12GraphicsCommandList_SetPipelineState(list, pipeline);
    ID3D12GraphicsCommandList_SetComputeRoot32BitConstants(list, 0, 4, junk, 0);
    ID3D12GraphicsCommandList_SetComputeRootUnorderedAccessView(list, 1, ID3D12Resource_GetGPUVirtualAddress(output));
    ID3D12GraphicsCommandList_ExecuteIndirect(list, signature, 3, upload, argument_offset,
                                              count_offset != ~(UINT64)0 ? upload : NULL, count_offset != ~(UINT64)0 ? count_offset : 0);
    transition(output, D3D12_RESOURCE_STATE_UNORDERED_ACCESS, D3D12_RESOURCE_STATE_COPY_SOURCE);
    ID3D12GraphicsCommandList_CopyBufferRegion(list, readback, 0, output, 0, 4);
    transition(output, D3D12_RESOURCE_STATE_COPY_SOURCE, D3D12_RESOURCE_STATE_UNORDERED_ACCESS);
    submit();
    read_mapped(&got, 4);
    if (got == expected) printf("%s: ok (0x%x)\n", what, got);
    else { printf("%s: FAILED, 0x%x, expected 0x%x\n", what, got, expected); failures++; }
}

int main(void)
{
    D3D12_SHADER_BYTECODE vs = { vs_passthrough, sizeof(vs_passthrough) }, ps = { ps_root_color, sizeof(ps_root_color) },
        cs = { cs_or_add, sizeof(cs_or_add) };
    struct options21 o21;
    ID3D12RootSignature *gfx_root, *cs_root;
    ID3D12PipelineState *gfx_pipeline = NULL, *cs_pipeline = NULL;
    ID3D12CommandSignature *draw_sig, *indexed_sig, *dispatch_sig;
    ID3D12DescriptorHeap *rtv_heap = NULL;
    ID3D12Resource *output;
    UINT64 draw_args, indexed_args, dispatch_args, none = ~(UINT64)0;
    HRESULT hr;
    int i;

    setvbuf(stdout, NULL, _IONBF, 0);
    CHECK(D3D12CreateDevice(NULL, D3D_FEATURE_LEVEL_11_0, &IID_ID3D12Device, (void **)&device), "D3D12CreateDevice");
    memset(&o21, 0, sizeof(o21));
    hr = ID3D12Device_CheckFeatureSupport(device, FEATURE_OPTIONS21, &o21, sizeof(o21));
    if (SUCCEEDED(hr)) printf("device: ExecuteIndirect tier %s\n", o21.execute_indirect_tier == EXECUTE_INDIRECT_TIER_1_1 ? "1.1" : "1.0");
    else printf("device: ExecuteIndirect tier not reported (0x%08lx)\n", (unsigned long)hr);

    {
        D3D12_COMMAND_QUEUE_DESC qd = { D3D12_COMMAND_LIST_TYPE_DIRECT };
        D3D12_RANGE nothing = { 0, 0 };
        CHECK(ID3D12Device_CreateCommandQueue(device, &qd, &IID_ID3D12CommandQueue, (void **)&queue), "CreateCommandQueue");
        CHECK(ID3D12Device_CreateCommandAllocator(device, D3D12_COMMAND_LIST_TYPE_DIRECT, &IID_ID3D12CommandAllocator, (void **)&allocator), "CreateCommandAllocator");
        CHECK(ID3D12Device_CreateCommandList(device, 0, D3D12_COMMAND_LIST_TYPE_DIRECT, allocator, NULL, &IID_ID3D12GraphicsCommandList, (void **)&list), "CreateCommandList");
        readback = make_buffer(D3D12_HEAP_TYPE_READBACK, 4096, D3D12_RESOURCE_FLAG_NONE, D3D12_RESOURCE_STATE_COPY_DEST);
        upload = make_buffer(D3D12_HEAP_TYPE_UPLOAD, UPLOAD_SIZE, D3D12_RESOURCE_FLAG_NONE, D3D12_RESOURCE_STATE_GENERIC_READ);
        CHECK(ID3D12Resource_Map(upload, 0, &nothing, (void **)&upload_map), "Map (upload)");
        memset(upload_map, 0, UPLOAD_SIZE);
        output = make_buffer(D3D12_HEAP_TYPE_DEFAULT, 256, D3D12_RESOURCE_FLAG_ALLOW_UNORDERED_ACCESS, D3D12_RESOURCE_STATE_UNORDERED_ACCESS);
    }
    {
        D3D12_HEAP_PROPERTIES hp = { D3D12_HEAP_TYPE_DEFAULT };
        D3D12_RESOURCE_DESC d = {0};
        D3D12_DESCRIPTOR_HEAP_DESC rd = { D3D12_DESCRIPTOR_HEAP_TYPE_RTV, 1 };
        d.Dimension = D3D12_RESOURCE_DIMENSION_TEXTURE2D; d.Width = W; d.Height = W; d.DepthOrArraySize = 1;
        d.MipLevels = 1; d.Format = DXGI_FORMAT_R8G8B8A8_UNORM; d.SampleDesc.Count = 1; d.Flags = D3D12_RESOURCE_FLAG_ALLOW_RENDER_TARGET;
        CHECK(ID3D12Device_CreateCommittedResource(device, &hp, D3D12_HEAP_FLAG_NONE, &d, D3D12_RESOURCE_STATE_RENDER_TARGET, NULL,
                                                   &IID_ID3D12Resource, (void **)&target), "CreateCommittedResource (render target)");
        CHECK(ID3D12Device_CreateDescriptorHeap(device, &rd, &IID_ID3D12DescriptorHeap, (void **)&rtv_heap), "CreateDescriptorHeap");
        rtv = ID3D12DescriptorHeap_GetCPUDescriptorHandleForHeapStart(rtv_heap);
        ID3D12Device_CreateRenderTargetView(device, target, NULL, rtv);
    }

    /* Root signatures: four root constants at b0 (and, for compute, a root UAV at u0). */
    {
        D3D12_ROOT_PARAMETER p[2];
        memset(p, 0, sizeof(p));
        p[0].ParameterType = D3D12_ROOT_PARAMETER_TYPE_32BIT_CONSTANTS;
        p[0].Constants.ShaderRegister = 0; p[0].Constants.Num32BitValues = 4;
        p[0].ShaderVisibility = D3D12_SHADER_VISIBILITY_ALL;
        gfx_root = make_root_signature(p, 1, D3D12_ROOT_SIGNATURE_FLAG_ALLOW_INPUT_ASSEMBLER_INPUT_LAYOUT, "graphics root signature");
        p[1].ParameterType = D3D12_ROOT_PARAMETER_TYPE_UAV;
        p[1].Descriptor.ShaderRegister = 0;
        p[1].ShaderVisibility = D3D12_SHADER_VISIBILITY_ALL;
        cs_root = make_root_signature(p, 2, D3D12_ROOT_SIGNATURE_FLAG_NONE, "compute root signature");
    }
    {
        static const D3D12_INPUT_ELEMENT_DESC layout[] =
        {
            { "SV_POSITION", 0, DXGI_FORMAT_R32G32_FLOAT, 0, 0, D3D12_INPUT_CLASSIFICATION_PER_VERTEX_DATA, 0 },
            { "COLOR", 0, DXGI_FORMAT_R32G32_FLOAT, 0, 0, D3D12_INPUT_CLASSIFICATION_PER_VERTEX_DATA, 0 },
        };
        D3D12_GRAPHICS_PIPELINE_STATE_DESC d;
        D3D12_COMPUTE_PIPELINE_STATE_DESC c;
        memset(&d, 0, sizeof(d));
        d.pRootSignature = gfx_root; d.VS = vs; d.PS = ps;
        d.InputLayout.pInputElementDescs = layout; d.InputLayout.NumElements = 2;
        d.BlendState.RenderTarget[0].RenderTargetWriteMask = D3D12_COLOR_WRITE_ENABLE_ALL;
        d.SampleMask = ~0u;
        d.RasterizerState.FillMode = D3D12_FILL_MODE_SOLID; d.RasterizerState.CullMode = D3D12_CULL_MODE_NONE;
        d.RasterizerState.DepthClipEnable = TRUE;
        d.PrimitiveTopologyType = D3D12_PRIMITIVE_TOPOLOGY_TYPE_TRIANGLE;
        d.NumRenderTargets = 1; d.RTVFormats[0] = DXGI_FORMAT_R8G8B8A8_UNORM; d.SampleDesc.Count = 1;
        hr = ID3D12Device_CreateGraphicsPipelineState(device, &d, &IID_ID3D12PipelineState, (void **)&gfx_pipeline);
        if (FAILED(hr)) { printf("graphics pipeline: FAILED 0x%08lx\n", (unsigned long)hr); failures++; gfx_pipeline = NULL; }
        memset(&c, 0, sizeof(c));
        c.pRootSignature = cs_root; c.CS = cs;
        hr = ID3D12Device_CreateComputePipelineState(device, &c, &IID_ID3D12PipelineState, (void **)&cs_pipeline);
        if (FAILED(hr)) { printf("compute pipeline: FAILED 0x%08lx\n", (unsigned long)hr); failures++; cs_pipeline = NULL; }
    }

    /* The command signatures. */
    {
        D3D12_INDIRECT_ARGUMENT_DESC a[4];
        memset(a, 0, sizeof(a));
        a[0].Type = D3D12_INDIRECT_ARGUMENT_TYPE_CONSTANT;
        a[0].Constant.RootParameterIndex = 0; a[0].Constant.DestOffsetIn32BitValues = 0; a[0].Constant.Num32BitValuesToSet = 4;
        a[1].Type = D3D12_INDIRECT_ARGUMENT_TYPE_VERTEX_BUFFER_VIEW; a[1].VertexBuffer.Slot = 0;
        a[2].Type = D3D12_INDIRECT_ARGUMENT_TYPE_DRAW;
        draw_sig = make_command_signature(a, 3, sizeof(struct draw_command), gfx_root, "draw signature");
        a[1].Type = D3D12_INDIRECT_ARGUMENT_TYPE_INDEX_BUFFER_VIEW;
        a[2].Type = D3D12_INDIRECT_ARGUMENT_TYPE_VERTEX_BUFFER_VIEW; a[2].VertexBuffer.Slot = 0;
        a[3].Type = D3D12_INDIRECT_ARGUMENT_TYPE_DRAW_INDEXED;
        indexed_sig = make_command_signature(a, 4, sizeof(struct indexed_command), gfx_root, "indexed signature");
        memset(&a[1], 0, sizeof(a[1]));
        a[1].Type = D3D12_INDIRECT_ARGUMENT_TYPE_DISPATCH;
        dispatch_sig = make_command_signature(a, 2, sizeof(struct dispatch_command), cs_root, "dispatch signature");
    }

    /* The argument buffers. */
    {
        struct draw_command *dc = piece(sizeof(*dc) * COMMANDS, NULL, &draw_args);
        struct indexed_command *ic;
        struct dispatch_command *pc;
        for (i = 0; i < COMMANDS; i++)
        {
            memcpy(dc[i].color, colors[i], 16);
            dc[i].vbv = make_vertices(i, 0);
            dc[i].draw.VertexCountPerInstance = 6; dc[i].draw.InstanceCount = 1;
            dc[i].draw.StartVertexLocation = 0; dc[i].draw.StartInstanceLocation = 0;
        }
        ic = piece(sizeof(*ic) * COMMANDS, NULL, &indexed_args);
        for (i = 0; i < COMMANDS; i++)
        {
            memcpy(ic[i].color, colors[i], 16);
            ic[i].ibv = make_indices(i);
            ic[i].vbv = make_vertices(i, 1);
            ic[i].draw.IndexCountPerInstance = 6; ic[i].draw.InstanceCount = 1; ic[i].draw.StartIndexLocation = 0;
            ic[i].draw.BaseVertexLocation = 0; ic[i].draw.StartInstanceLocation = 0;
        }
        pc = piece(sizeof(*pc) * 3, NULL, &dispatch_args);
        for (i = 0; i < 3; i++)
        {
            /* OR of the four is 3 << 4i; command i runs i + 1 groups: hex digit i is 3 (i + 1) */
            memset(pc[i].v, 0, sizeof(pc[i].v));
            pc[i].v[0] = 1u << (4 * i); pc[i].v[1] = 2u << (4 * i);
            pc[i].dispatch.ThreadGroupCountX = i + 1; pc[i].dispatch.ThreadGroupCountY = 1; pc[i].dispatch.ThreadGroupCountZ = 1;
        }
    }

    run_draw("draw", draw_sig, gfx_root, gfx_pipeline, draw_args, COMMANDS, none, COMMANDS, 0);
    run_draw("draw, count", draw_sig, gfx_root, gfx_pipeline, draw_args, COMMANDS, make_count(2), 2, 0);
    run_draw("draw indexed", indexed_sig, gfx_root, gfx_pipeline, indexed_args, COMMANDS, none, COMMANDS, 1);
    run_draw("indexed, count", indexed_sig, gfx_root, gfx_pipeline, indexed_args, COMMANDS, make_count(3), 3, 1);
    run_dispatch("dispatch", dispatch_sig, cs_root, cs_pipeline, output, dispatch_args, none, 0x963);
    run_dispatch("dispatch, count", dispatch_sig, cs_root, cs_pipeline, output, dispatch_args, make_count(2), 0x063);

    if (failures) printf("d3d12-execute-indirect: %d FAILED\n", failures);
    else printf("d3d12-execute-indirect: ok\n");
    return failures ? 1 : 0;
}
