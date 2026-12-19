/* bench-frames.c: frame times and shader start-up of a Direct3D 11 program, the same on any
 * runtime, so that two runtimes can be compared with one Windows program.
 *
 * Off screen, so that no window, display or refresh rate gets into the numbers:
 *   1. Compiles SHADERS pixel shaders that differ only in a constant (HLSL to bytecode, the
 *      game's own work), creates them (the Direct3D layer's work) and draws once with each
 *      (where DXMT builds the Metal pipeline). Prints the time of each step.
 *   2. Draws FRAMES frames of DRAWS (10,000, as in bench-d3d11.c) small triangles each, with new constants for every draw
 *      and the pixel shader changing every 50 draws, waits for the GPU at the end of each
 *      frame (one pixel read back) and prints every frame's time.
 * Output, one value per line: "dxmt 1" (or 0 when Direct3D 11 is not DXMT's), "compile_ms <total> <count>", "create_ms <total>",
 * "first_use_ms <total>", then "frame_ms <ms>" per frame. Run by scripts/bench-frames.sh.
 * Usage: bench-frames.exe [frames] */
#define COBJMACROS
#include <windows.h>
#include <d3d11.h>
#include <d3dcompiler.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static const char shader[] =
    "cbuffer C : register(b0) { float4 offset; float4 colour; };\n"
    "float4 vs(float2 p : POSITION) : SV_Position { return float4(p * 0.02 + offset.xy, 0.0, 1.0); }\n"
    "float4 ps(float4 pos : SV_Position) : SV_Target {\n"
    "    float4 c = colour;\n"
    "    [unroll] for (int i = 0; i < 8; i++) c = frac(c * VARIANT + sin(pos.x * 0.01 + i));\n"
    "    return float4(1.0, c.gba);\n"
    "}\n";

static double now_ms(void) { LARGE_INTEGER c, f; QueryPerformanceCounter(&c); QueryPerformanceFrequency(&f); return 1000.0 * (double)c.QuadPart / (double)f.QuadPart; }
#define CHECK(hr, what) do { if (FAILED(hr)) { printf("bench-frames: %s failed 0x%08lx\n", what, (unsigned long)(hr)); return 1; } } while (0)

enum { TARGET_SIZE = 1024, SHADERS = 32, DRAWS = 10000, DRAWS_PER_SHADER = 50 };

static ID3D11DeviceContext *ctx;
static ID3D11Texture2D *target, *staging;

/* Waits for the GPU to finish what was sent: reads one pixel back, inside the triangle drawn
 * with the offset (-0.99, -0.99) (the first draw of every frame). Returns its red value. */
static int finish(void)
{
    D3D11_BOX box = { 5, TARGET_SIZE - 2, 0, 6, TARGET_SIZE - 1, 1 };
    D3D11_MAPPED_SUBRESOURCE map;
    ID3D11DeviceContext_CopySubresourceRegion(ctx, (ID3D11Resource *)staging, 0, 0, 0, 0, (ID3D11Resource *)target, 0, &box);
    if (FAILED(ID3D11DeviceContext_Map(ctx, (ID3D11Resource *)staging, 0, D3D11_MAP_READ, 0, &map))) return -1;
    int red = *(unsigned char *)map.pData;
    ID3D11DeviceContext_Unmap(ctx, (ID3D11Resource *)staging, 0);
    return red;
}

int main(int argc, char **argv)
{
    int frames = argc > 1 ? atoi(argv[1]) : 600;
    if (frames < 100) { printf("bench-frames: give at least 100 frames (a 1%% low needs one frame)\n"); return 1; }
    static const D3D_FEATURE_LEVEL wanted[] = { D3D_FEATURE_LEVEL_11_0 };
    static const float verts[6] = { -1, -1, 1, -1, 0, 1 }, clear[4] = { 0, 0, 0, 1 };
    ID3D11Device *device; ID3D11RenderTargetView *view;
    ID3DBlob *vsb = NULL, *psb[SHADERS], *err = NULL; ID3D11VertexShader *vs; ID3D11PixelShader *ps[SHADERS];
    ID3D11InputLayout *layout; ID3D11Buffer *vb, *cb; D3D11_MAPPED_SUBRESOURCE map; HRESULT hr;
    setvbuf(stdout, NULL, _IONBF, 0);

    hr = D3D11CreateDevice(NULL, D3D_DRIVER_TYPE_HARDWARE, NULL, 0, wanted, 1, D3D11_SDK_VERSION, &device, NULL, &ctx); CHECK(hr, "D3D11CreateDevice");
    /* DXMT's d3d11 loads winemetal.dll; Wine's own (wined3d) does not. */
    printf("dxmt %d\n", GetModuleHandleA("winemetal.dll") != NULL);
    D3D11_TEXTURE2D_DESC td = {0};
    td.Width = td.Height = TARGET_SIZE; td.MipLevels = td.ArraySize = 1; td.Format = DXGI_FORMAT_R8G8B8A8_UNORM; td.SampleDesc.Count = 1;
    td.BindFlags = D3D11_BIND_RENDER_TARGET;
    hr = ID3D11Device_CreateTexture2D(device, &td, NULL, &target); CHECK(hr, "CreateTexture2D");
    hr = ID3D11Device_CreateRenderTargetView(device, (ID3D11Resource *)target, NULL, &view); CHECK(hr, "CreateRenderTargetView");
    td.Usage = D3D11_USAGE_STAGING; td.BindFlags = 0; td.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
    hr = ID3D11Device_CreateTexture2D(device, &td, NULL, &staging); CHECK(hr, "CreateTexture2D (staging)");

    D3D_SHADER_MACRO vs_defines[] = { { "VARIANT", "1.0" }, { NULL, NULL } };
    hr = D3DCompile(shader, sizeof(shader) - 1, "bench", vs_defines, NULL, "vs", "vs_4_0", 0, 0, &vsb, &err);
    if (FAILED(hr)) { printf("bench-frames: vertex shader: %s\n", err ? (char *)ID3D10Blob_GetBufferPointer(err) : "?"); return 1; }
    double t0 = now_ms();
    for (int i = 0; i < SHADERS; i++) {
        char value[16]; snprintf(value, sizeof(value), "%d.%d", 1 + i / 10, i % 10);
        D3D_SHADER_MACRO defines[] = { { "VARIANT", value }, { NULL, NULL } };
        hr = D3DCompile(shader, sizeof(shader) - 1, "bench", defines, NULL, "ps", "ps_4_0", 0, 0, &psb[i], &err);
        if (FAILED(hr)) { printf("bench-frames: pixel shader: %s\n", err ? (char *)ID3D10Blob_GetBufferPointer(err) : "?"); return 1; }
    }
    printf("compile_ms %.3f %d\n", now_ms() - t0, SHADERS);
    hr = ID3D11Device_CreateVertexShader(device, ID3D10Blob_GetBufferPointer(vsb), ID3D10Blob_GetBufferSize(vsb), NULL, &vs); CHECK(hr, "CreateVertexShader");
    t0 = now_ms();
    for (int i = 0; i < SHADERS; i++) {
        hr = ID3D11Device_CreatePixelShader(device, ID3D10Blob_GetBufferPointer(psb[i]), ID3D10Blob_GetBufferSize(psb[i]), NULL, &ps[i]); CHECK(hr, "CreatePixelShader");
    }
    printf("create_ms %.3f\n", now_ms() - t0);

    D3D11_INPUT_ELEMENT_DESC il = { "POSITION", 0, DXGI_FORMAT_R32G32_FLOAT, 0, 0, D3D11_INPUT_PER_VERTEX_DATA, 0 };
    hr = ID3D11Device_CreateInputLayout(device, &il, 1, ID3D10Blob_GetBufferPointer(vsb), ID3D10Blob_GetBufferSize(vsb), &layout); CHECK(hr, "CreateInputLayout");
    D3D11_BUFFER_DESC bd = { sizeof(verts), D3D11_USAGE_IMMUTABLE, D3D11_BIND_VERTEX_BUFFER }; D3D11_SUBRESOURCE_DATA init = { verts };
    hr = ID3D11Device_CreateBuffer(device, &bd, &init, &vb); CHECK(hr, "CreateBuffer (vertices)");
    D3D11_BUFFER_DESC cd = { 32, D3D11_USAGE_DYNAMIC, D3D11_BIND_CONSTANT_BUFFER, D3D11_CPU_ACCESS_WRITE };
    hr = ID3D11Device_CreateBuffer(device, &cd, NULL, &cb); CHECK(hr, "CreateBuffer (constants)");
    D3D11_RASTERIZER_DESC rsd = { D3D11_FILL_SOLID, D3D11_CULL_NONE }; rsd.DepthClipEnable = TRUE; ID3D11RasterizerState *rs;
    hr = ID3D11Device_CreateRasterizerState(device, &rsd, &rs); CHECK(hr, "CreateRasterizerState");
    D3D11_VIEWPORT vp = { 0, 0, TARGET_SIZE, TARGET_SIZE, 0, 1 }; UINT stride = 8, offset = 0;

    ID3D11DeviceContext_OMSetRenderTargets(ctx, 1, &view, NULL);
    ID3D11DeviceContext_RSSetViewports(ctx, 1, &vp);
    ID3D11DeviceContext_RSSetState(ctx, rs);
    ID3D11DeviceContext_IASetInputLayout(ctx, layout);
    ID3D11DeviceContext_IASetPrimitiveTopology(ctx, D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
    ID3D11DeviceContext_IASetVertexBuffers(ctx, 0, 1, &vb, &stride, &offset);
    ID3D11DeviceContext_VSSetShader(ctx, vs, NULL, 0);
    ID3D11DeviceContext_VSSetConstantBuffers(ctx, 0, 1, &cb); ID3D11DeviceContext_PSSetConstantBuffers(ctx, 0, 1, &cb);

    /* The first draw with each shader, each one waited for: the pipelines are built here. */
    t0 = now_ms();
    for (int i = 0; i < SHADERS; i++) {
        hr = ID3D11DeviceContext_Map(ctx, (ID3D11Resource *)cb, 0, D3D11_MAP_WRITE_DISCARD, 0, &map); CHECK(hr, "Map (constants)");
        float v[8] = { -0.99f, -0.99f, 0, 0, 1.0f, i / (float)SHADERS, 0.5f, 1.0f };
        memcpy(map.pData, v, sizeof(v));
        ID3D11DeviceContext_Unmap(ctx, (ID3D11Resource *)cb, 0);
        ID3D11DeviceContext_PSSetShader(ctx, ps[i], NULL, 0);
        ID3D11DeviceContext_Draw(ctx, 3, 0);
        if (finish() < 0) { printf("bench-frames: read back failed\n"); return 1; }
    }
    printf("first_use_ms %.3f\n", now_ms() - t0);

    for (int f = 0; f < frames; f++) {
        t0 = now_ms();
        ID3D11DeviceContext_ClearRenderTargetView(ctx, view, clear);
        for (int d = 0; d < DRAWS; d++) {
            if (d % DRAWS_PER_SHADER == 0) ID3D11DeviceContext_PSSetShader(ctx, ps[(d / DRAWS_PER_SHADER + f) % SHADERS], NULL, 0);
            hr = ID3D11DeviceContext_Map(ctx, (ID3D11Resource *)cb, 0, D3D11_MAP_WRITE_DISCARD, 0, &map); CHECK(hr, "Map (constants)");
            float v[8] = { (d % 100) * 0.02f - 0.99f, (d / 100) * 0.02f - 0.99f, 0, 0, 1.0f, (d % 7) / 7.0f, (f % 5) / 5.0f, 1.0f };
            memcpy(map.pData, v, sizeof(v));
            ID3D11DeviceContext_Unmap(ctx, (ID3D11Resource *)cb, 0);
            ID3D11DeviceContext_Draw(ctx, 3, 0);
        }
        int red = finish();
        if (red <= 0) { printf("bench-frames: nothing was drawn\n"); return 1; }
        printf("frame_ms %.3f\n", now_ms() - t0);
    }
    return 0;
}
