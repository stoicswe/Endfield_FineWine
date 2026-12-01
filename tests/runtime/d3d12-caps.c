/* d3d12-caps.c: what the prefix's Direct3D 12 says it can do. Prints the adapter, creates a
 * device at feature level 11_0 and prints what games check before they start: the highest
 * feature level and shader model, the resource binding, tiled resources and conservative
 * rasterization tiers, ray tracing, mesh shaders, sampler feedback, variable rate shading and
 * a few shader abilities. Nothing is drawn. The last line is "d3d12-caps: ok", or what failed.
 *
 * The answers differ by backend (Wine's vkd3d or vkd3d-proton) and by Vulkan driver (MoltenVK
 * or KosmicKrisp), which is what the program is for: the test suite reads the lines it needs,
 * for example "resource binding tier: 3" and "highest shader model: 6.5" or more for
 * vkd3d-proton on KosmicKrisp. A query the backend does not know prints "not answered". */
#define COBJMACROS
#include <windows.h>
#include <d3d12.h>
#include <dxgi1_4.h>
#include <stdio.h>

static const char *level_name(unsigned int level)
{
    switch (level)
    {
        case 0x1000: return "1_0_CORE";
        case 0xb000: return "11_0";
        case 0xb100: return "11_1";
        case 0xc000: return "12_0";
        case 0xc100: return "12_1";
        case 0xc200: return "12_2";
        default:     return "unknown";
    }
}

int main(void)
{
    /* By number: the headers this is built with stop before the newest of these. */
    static const D3D_FEATURE_LEVEL levels[] = { 0xc200, 0xc100, 0xc000, 0xb100, 0xb000 };
    D3D12_FEATURE_DATA_FEATURE_LEVELS fl = { sizeof(levels) / sizeof(levels[0]), levels, 0 };
    D3D12_FEATURE_DATA_D3D12_OPTIONS o;
    D3D12_FEATURE_DATA_D3D12_OPTIONS1 o1;
    D3D12_FEATURE_DATA_D3D12_OPTIONS4 o4;
    D3D12_FEATURE_DATA_D3D12_OPTIONS5 o5;
    D3D12_FEATURE_DATA_D3D12_OPTIONS6 o6;
    D3D12_FEATURE_DATA_D3D12_OPTIONS7 o7;
    D3D12_FEATURE_DATA_D3D12_OPTIONS12 o12;
    D3D12_FEATURE_DATA_D3D12_OPTIONS9 o9;
    ID3D12Device *device = NULL; IDXGIFactory4 *factory = NULL; IDXGIAdapter1 *adapter = NULL;
    unsigned int model, highest = 0;
    HRESULT hr;

    setvbuf(stdout, NULL, _IONBF, 0);
    hr = CreateDXGIFactory1(&IID_IDXGIFactory4, (void **)&factory);
    if (FAILED(hr)) { printf("d3d12-caps: CreateDXGIFactory1 failed 0x%08lx\n", (unsigned long)hr); return 1; }
    if (SUCCEEDED(IDXGIFactory4_EnumAdapters1(factory, 0, &adapter)))
    {
        DXGI_ADAPTER_DESC1 d; IDXGIAdapter1_GetDesc1(adapter, &d);
        printf("adapter: %ls (%lu MB), vendor %04x device %04x subsystem %08x revision %x\n", d.Description,
               (unsigned long)(d.DedicatedVideoMemory >> 20), d.VendorId, d.DeviceId, d.SubSysId, d.Revision);
    }
    else printf("adapter: none listed\n");

    hr = D3D12CreateDevice((IUnknown *)adapter, D3D_FEATURE_LEVEL_11_0, &IID_ID3D12Device, (void **)&device);
    printf("D3D12CreateDevice at 11_0: 0x%08lx\n", (unsigned long)hr);
    if (FAILED(hr)) { printf("d3d12-caps: D3D12CreateDevice failed 0x%08lx\n", (unsigned long)hr); return 1; }

    hr = ID3D12Device_CheckFeatureSupport(device, D3D12_FEATURE_FEATURE_LEVELS, &fl, sizeof(fl));
    if (SUCCEEDED(hr)) printf("maximum feature level: %s (0x%04x)\n", level_name(fl.MaxSupportedFeatureLevel), fl.MaxSupportedFeatureLevel);
    else printf("maximum feature level: not answered (0x%08lx)\n", (unsigned long)hr);

    /* The device answers with the lower of what is asked about and what it has, and refuses a
     * model it has never heard of, so ask from 6.9 downwards until it answers. */
    for (model = 0x69; model >= 0x51 && !highest; model = (model == 0x60) ? 0x51 : model - 1)
    {
        D3D12_FEATURE_DATA_SHADER_MODEL sm = { (D3D_SHADER_MODEL)model };
        if (SUCCEEDED(ID3D12Device_CheckFeatureSupport(device, D3D12_FEATURE_SHADER_MODEL, &sm, sizeof(sm))))
            highest = sm.HighestShaderModel;
    }
    if (highest) printf("highest shader model: %u.%u\n", highest >> 4, highest & 15);
    else printf("highest shader model: not answered\n");

    memset(&o, 0, sizeof(o));
    hr = ID3D12Device_CheckFeatureSupport(device, D3D12_FEATURE_D3D12_OPTIONS, &o, sizeof(o));
    if (FAILED(hr)) { printf("d3d12-caps: D3D12_FEATURE_D3D12_OPTIONS failed 0x%08lx\n", (unsigned long)hr); return 1; }
    printf("resource binding tier: %d\n", o.ResourceBindingTier);
    printf("tiled resources tier: %d\n", o.TiledResourcesTier);
    printf("conservative rasterization tier: %d\n", o.ConservativeRasterizationTier);
    printf("resource heap tier: %d\n", o.ResourceHeapTier);
    printf("typed UAV load additional formats: %s\n", o.TypedUAVLoadAdditionalFormats ? "yes" : "no");

    memset(&o5, 0, sizeof(o5));
    if (SUCCEEDED(ID3D12Device_CheckFeatureSupport(device, D3D12_FEATURE_D3D12_OPTIONS5, &o5, sizeof(o5))))
        printf("ray tracing tier: %d%s\n", o5.RaytracingTier,
               o5.RaytracingTier == 10 ? " (1.0)" : o5.RaytracingTier == 11 ? " (1.1)" : o5.RaytracingTier ? "" : " (none)");
    else printf("ray tracing tier: not answered\n");

    memset(&o7, 0, sizeof(o7));
    if (SUCCEEDED(ID3D12Device_CheckFeatureSupport(device, D3D12_FEATURE_D3D12_OPTIONS7, &o7, sizeof(o7))))
    {
        printf("mesh shader tier: %d%s\n", o7.MeshShaderTier, o7.MeshShaderTier ? "" : " (none)");
        printf("sampler feedback tier: %d%s\n", o7.SamplerFeedbackTier, o7.SamplerFeedbackTier ? "" : " (none)");
    }
    else printf("mesh shader tier: not answered\nsampler feedback tier: not answered\n");

    memset(&o6, 0, sizeof(o6));
    if (SUCCEEDED(ID3D12Device_CheckFeatureSupport(device, D3D12_FEATURE_D3D12_OPTIONS6, &o6, sizeof(o6))))
        printf("variable shading rate tier: %d%s\n", o6.VariableShadingRateTier, o6.VariableShadingRateTier ? "" : " (none)");
    else printf("variable shading rate tier: not answered\n");

    memset(&o1, 0, sizeof(o1));
    if (SUCCEEDED(ID3D12Device_CheckFeatureSupport(device, D3D12_FEATURE_D3D12_OPTIONS1, &o1, sizeof(o1))))
    {
        printf("wave ops: %s (lanes %u to %u)\n", o1.WaveOps ? "yes" : "no", o1.WaveLaneCountMin, o1.WaveLaneCountMax);
        printf("int64 shader ops: %s\n", o1.Int64ShaderOps ? "yes" : "no");
    }
    else printf("wave ops: not answered\nint64 shader ops: not answered\n");

    memset(&o4, 0, sizeof(o4));
    if (SUCCEEDED(ID3D12Device_CheckFeatureSupport(device, D3D12_FEATURE_D3D12_OPTIONS4, &o4, sizeof(o4))))
        printf("native 16-bit shader ops: %s\n", o4.Native16BitShaderOpsSupported ? "yes" : "no");
    else printf("native 16-bit shader ops: not answered\n");

    /* Unreal Engine 5 asks for these (with feature level 12_0, SM 6.6, binding tier 3 and wave
     * ops) before it offers its SM6 renderer. */
    memset(&o9, 0, sizeof(o9));
    if (SUCCEEDED(ID3D12Device_CheckFeatureSupport(device, D3D12_FEATURE_D3D12_OPTIONS9, &o9, sizeof(o9))))
    {
        printf("64-bit atomics on typed resources: %s\n", o9.AtomicInt64OnTypedResourceSupported ? "yes" : "no");
        printf("64-bit atomics on group shared: %s\n", o9.AtomicInt64OnGroupSharedSupported ? "yes" : "no");
    }
    else printf("64-bit atomics on typed resources: not answered\n");

    memset(&o12, 0, sizeof(o12));
    if (SUCCEEDED(ID3D12Device_CheckFeatureSupport(device, D3D12_FEATURE_D3D12_OPTIONS12, &o12, sizeof(o12))))
        printf("enhanced barriers: %s\n", o12.EnhancedBarriersSupported ? "yes" : "no");
    else printf("enhanced barriers: not answered\n");

    ID3D12Device_Release(device);
    if (adapter) IDXGIAdapter1_Release(adapter);
    IDXGIFactory4_Release(factory);
    printf("d3d12-caps: ok\n");
    return 0;
}
