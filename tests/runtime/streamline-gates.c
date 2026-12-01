/* streamline-gates.c: what NVIDIA's Streamline checks before it offers DLSS to a Direct3D 12
 * game, asked the way Streamline 2.12 asks it (sl.common's getSystemCaps, its per-plugin
 * adapter mask and slIsFeatureSupported's adapter match), with FineWine's answers printed.
 *
 *  1. DXGI: the first adapter's vendor id (Streamline only looks further at NVIDIA, 10de), its
 *     device id and LUID.
 *  2. D3DKMT: the same LUID among D3DKMTEnumAdapters2's adapters, and hardware GPU scheduling
 *     enabled (KMTQAITYPE_WDDM_2_7_CAPS; DLSS frame generation needs it).
 *  3. NVAPI: NvAPI_Initialize, EnumPhysicalGPUs, SYS_GetDriverAndBranchVersion (Streamline's
 *     floors: DLSS 512.15, ray reconstruction 535.15), GetLogicalGPUFromPhysicalGPU and
 *     GPU_GetLogicalGpuInfo, whose LUID must be DXGI's, and GPU_GetArchInfo (DLSS needs Turing,
 *     0x160, or later).
 *  4. Direct3D 12: a device on that adapter, and ID3D12Device::GetAdapterLuid equal to DXGI's
 *     (slIsFeatureSupported finds the adapter by it).
 *  5. NGX: the NGXPath registry value Streamline's NGX loader reads, nvngx.dll in that folder,
 *     and its D3D12 answers (GetFeatureRequirements and the capability parameters) for super
 *     resolution (1) and frame generation (11), called directly.
 *  6. The signature of that nvngx.dll. NVIDIA's NGX loader inside sl.common only loads an
 *     nvngx.dll with an embedded Authenticode signature that WinVerifyTrust accepts; FineWine's
 *     is not signed, so this line says whether Streamline would load it. It is reported, not
 *     counted: it is not something FineWine answers.
 *
 * Run with what the app sets for a prefix with "Report an NVIDIA GPU" and "DLSS through
 * MetalFX" on (FINEWINE_DLSS=1, DXMT_ENABLE_NVEXT=1, DXMT_CONFIG=dxgi.customVendorId=10de;...,
 * FINEWINE_GPU_*), with DXMT's dxgi and, for Direct3D 12, vkd3d-proton on KosmicKrisp or Wine's
 * vkd3d. Prints "streamline-gates: ok" when 1-5 pass. */
#define COBJMACROS
#define WIDL_C_INLINE_WRAPPERS
#include <windows.h>
#include <d3d12.h>
#include <dxgi1_4.h>
#include <wintrust.h>
#include <softpub.h>
#include <wincrypt.h>
#include <stdio.h>
#include "ngx-c.h"

static int failed;
#define CHECK(cond, ...) do { int ok_ = !!(cond); printf("%s ", ok_ ? "ok  " : "FAIL"); printf(__VA_ARGS__); printf("\n"); if (!ok_) failed = 1; } while (0)

/* D3DKMT, as gdi32 exports it */
typedef UINT D3DKMT_HANDLE;
typedef struct { D3DKMT_HANDLE hAdapter; LUID AdapterLuid; ULONG NumOfSources; BOOL bPrecisePresentRegionsPreferred; } KMT_ADAPTERINFO;
typedef struct { ULONG NumAdapters; KMT_ADAPTERINFO *pAdapters; } KMT_ENUMADAPTERS2;
typedef struct { D3DKMT_HANDLE hAdapter; UINT Type; void *pPrivateDriverData; UINT PrivateDriverDataSize; } KMT_QUERYADAPTERINFO;
typedef struct { D3DKMT_HANDLE hAdapter; } KMT_CLOSEADAPTER;
#define KMTQAITYPE_WDDM_2_7_CAPS 70

/* NVAPI, through nvapi_QueryInterface */
typedef void *(*nvapi_query_t)(unsigned int id);
typedef struct { UINT version; void *pOSAdapterId; UINT physicalGpuCount; void *physicalGpuHandles[64]; UINT reserved[8]; } NV_LOGICAL_GPU_DATA_V1;
typedef struct { UINT version; UINT architecture; UINT implementation; UINT revision; } NV_GPU_ARCH_INFO_V2;
#define NV_VERSION(type, v) ((UINT)sizeof(type) | ((v) << 16))

/* NGX, as nvngx.dll exports it (NVIDIA's SDK layout) */
typedef struct { unsigned int SDKVersion; unsigned int FeatureID; char Identifier[32]; const wchar_t *ApplicationDataPath; const void *FeatureInfo; } NGX_DISCOVERY;
typedef struct { unsigned int FeatureSupported; unsigned int MinHWArchitecture; char MinOSVersion[255]; } NGX_REQUIREMENT;
typedef unsigned int (*ngx_requirements_t)(IDXGIAdapter *, const NGX_DISCOVERY *, NGX_REQUIREMENT *);
typedef unsigned int (*ngx_caps_t)(NGXParams **);

static BOOL same_luid(LUID a, LUID b) { return a.LowPart == b.LowPart && a.HighPart == b.HighPart; }

static void dxgi_kmt(IDXGIAdapter1 *adapter, const DXGI_ADAPTER_DESC1 *desc)
{
    HMODULE gdi32 = GetModuleHandleA("gdi32.dll");
    NTSTATUS (WINAPI *enum2)(KMT_ENUMADAPTERS2 *) = (void *)GetProcAddress(gdi32, "D3DKMTEnumAdapters2");
    NTSTATUS (WINAPI *query)(KMT_QUERYADAPTERINFO *) = (void *)GetProcAddress(gdi32, "D3DKMTQueryAdapterInfo");
    NTSTATUS (WINAPI *close)(KMT_CLOSEADAPTER *) = (void *)GetProcAddress(gdi32, "D3DKMTCloseAdapter");
    KMT_ADAPTERINFO list[8] = {0}; KMT_ENUMADAPTERS2 e = { 8, list };
    BOOL found = FALSE; UINT caps = 0; NTSTATUS qs = -1;
    (void)adapter;
    if (enum2 && !enum2(&e))
    {
        for (ULONG i = 0; i < e.NumAdapters && i < 8; i++)
        {
            if (same_luid(list[i].AdapterLuid, desc->AdapterLuid) && query)
            {
                KMT_QUERYADAPTERINFO q = { list[i].hAdapter, KMTQAITYPE_WDDM_2_7_CAPS, &caps, sizeof(caps) };
                found = TRUE; qs = query(&q);
            }
            if (close) { KMT_CLOSEADAPTER c = { list[i].hAdapter }; close(&c); }
        }
    }
    CHECK(found, "D3DKMTEnumAdapters2 has DXGI's LUID (%lu adapters)", e.NumAdapters);
    CHECK(!qs && (caps & 2), "hardware GPU scheduling enabled (WDDM 2.7 caps 0x%x, status 0x%lx)", caps, (unsigned long)qs);
}

static void nvapi(const DXGI_ADAPTER_DESC1 *desc)
{
    HMODULE lib = LoadLibraryA("nvapi64.dll");
    nvapi_query_t q = lib ? (nvapi_query_t)GetProcAddress(lib, "nvapi_QueryInterface") : NULL;
    int (*init)(void) = q ? q(0x0150E828) : NULL;
    int (*enum_gpus)(void **, UINT *) = q ? q(0xE5AC921F) : NULL;
    int (*driver)(UINT *, char *) = q ? q(0x2926AAAD) : NULL;
    int (*logical)(void *, void **) = q ? q(0xADD604D1) : NULL;
    int (*logical_info)(void *, NV_LOGICAL_GPU_DATA_V1 *) = q ? q(0x842B066E) : NULL;
    int (*arch)(void *, NV_GPU_ARCH_INFO_V2 *) = q ? q(0xD8265D24) : NULL;
    void *gpus[64] = {0}, *lgpu = NULL; UINT count = 0, version = 0; char branch[64] = "";
    NV_LOGICAL_GPU_DATA_V1 data = {0}; NV_GPU_ARCH_INFO_V2 ai = {0}; LUID luid = {0};
    int s;

    CHECK(q, "nvapi64.dll loads and has nvapi_QueryInterface");
    if (!q) return;
    CHECK(init && !(s = init()), "NvAPI_Initialize");
    CHECK(enum_gpus && !(s = enum_gpus(gpus, &count)) && count >= 1, "NvAPI_EnumPhysicalGPUs: %u GPU(s)", count);
    if (!count) return;
    s = driver ? driver(&version, branch) : -1;
    CHECK(!s && version >= 53515, "NvAPI_SYS_GetDriverAndBranchVersion: %u.%02u %s (DLSS floor 512.15, ray reconstruction 535.15)",
          version / 100, version % 100, branch);
    s = logical ? logical(gpus[0], &lgpu) : -1;
    CHECK(!s, "NvAPI_GetLogicalGPUFromPhysicalGPU");
    data.version = NV_VERSION(NV_LOGICAL_GPU_DATA_V1, 1); data.pOSAdapterId = &luid;
    s = logical_info ? logical_info(lgpu, &data) : -1;
    CHECK(!s && same_luid(luid, desc->AdapterLuid), "NvAPI_GPU_GetLogicalGpuInfo: LUID %08lx:%08lx, DXGI's %08lx:%08lx",
          luid.HighPart, luid.LowPart, desc->AdapterLuid.HighPart, desc->AdapterLuid.LowPart);
    ai.version = NV_VERSION(NV_GPU_ARCH_INFO_V2, 2);
    s = arch ? arch(gpus[0], &ai) : -1;
    CHECK(!s && ai.architecture >= 0x160, "NvAPI_GPU_GetArchInfo: architecture 0x%x implementation 0x%x (DLSS needs 0x160, Turing)",
          ai.architecture, ai.implementation);
}

static void ngx(IDXGIAdapter1 *adapter, ID3D12Device *device)
{
    wchar_t dir[MAX_PATH] = L"", path[MAX_PATH];
    DWORD size = sizeof(dir);
    LONG r = RegGetValueW(HKEY_LOCAL_MACHINE, L"System\\CurrentControlSet\\Services\\nvlddmkm\\NGXCore", L"NGXPath",
                          RRF_RT_REG_SZ, NULL, dir, &size);
    if (r) { size = sizeof(dir); r = RegGetValueW(HKEY_LOCAL_MACHINE, L"SOFTWARE\\NVIDIA Corporation\\Global\\NGXCore", L"NGXPath",
                                                  RRF_RT_REG_SZ, NULL, dir, &size); }
    CHECK(!r, "NGXPath in the registry: %ls", dir);
    if (r) return;
    swprintf(path, MAX_PATH, L"%ls\\nvngx.dll", dir);
    HMODULE lib = LoadLibraryW(path);
    CHECK(lib, "%ls loads", path);
    if (!lib) return;

    ngx_requirements_t req = (ngx_requirements_t)GetProcAddress(lib, "NVSDK_NGX_D3D12_GetFeatureRequirements");
    unsigned int (*init)(unsigned long long, const wchar_t *, ID3D12Device *, const void *, int) =
        (void *)GetProcAddress(lib, "NVSDK_NGX_D3D12_Init_Ext");
    ngx_caps_t caps = (ngx_caps_t)GetProcAddress(lib, "NVSDK_NGX_D3D12_GetCapabilityParameters");
    unsigned int features[2] = { NGX_FEATURE_SUPER_SAMPLING, NGX_FEATURE_FRAME_GENERATION };
    const char *names[2] = { "super resolution", "frame generation" };
    for (int i = 0; i < 2; i++)
    {
        NGX_DISCOVERY d = {0}; NGX_REQUIREMENT out = {0}; unsigned int s;
        d.SDKVersion = 0x15; d.FeatureID = features[i]; d.ApplicationDataPath = L"C:\\";
        s = req ? req((IDXGIAdapter *)adapter, &d, &out) : 0;
        CHECK(s == NGX_OK && out.FeatureSupported == 0, "NVSDK_NGX_D3D12_GetFeatureRequirements, %s: 0x%x, supported %u",
              names[i], s, out.FeatureSupported);
    }
    CHECK(init && init(0x1234, L"C:\\", device, NULL, 0x15) == NGX_OK, "NVSDK_NGX_D3D12_Init_Ext");
    NGXParams *p = NULL; unsigned int sr = 0, fg = 0;
    unsigned int s = caps ? caps(&p) : 0;
    if (s == NGX_OK && p) { NGX_GET_UINT(p, "SuperSampling.Available", &sr); NGX_GET_UINT(p, "FrameGeneration.Available", &fg); }
    CHECK(s == NGX_OK && sr, "capability parameters: SuperSampling.Available %u", sr);
    CHECK(s == NGX_OK && fg, "capability parameters: FrameGeneration.Available %u", fg);

    /* 6: what NVIDIA's NGX loader does before LoadLibrary: an embedded signature, then
     * WinVerifyTrust (WINTRUST_ACTION_GENERIC_VERIFY_V2, no UI, no revocation check). */
    DWORD content = 0;
    BOOL embedded = CryptQueryObject(CERT_QUERY_OBJECT_FILE, path, CERT_QUERY_CONTENT_FLAG_PKCS7_SIGNED_EMBED,
                                     CERT_QUERY_FORMAT_FLAG_BINARY, 0, NULL, &content, NULL, NULL, NULL, NULL);
    WINTRUST_FILE_INFO file = { sizeof(file), path };
    WINTRUST_DATA wd = { sizeof(wd) };
    GUID action = WINTRUST_ACTION_GENERIC_VERIFY_V2;
    wd.dwUIChoice = WTD_UI_NONE; wd.fdwRevocationChecks = WTD_REVOKE_NONE; wd.dwUnionChoice = WTD_CHOICE_FILE;
    wd.pFile = &file; wd.dwStateAction = WTD_STATEACTION_VERIFY;
    LONG trust = WinVerifyTrust(NULL, &action, &wd);
    wd.dwStateAction = WTD_STATEACTION_CLOSE; WinVerifyTrust(NULL, &action, &wd);
    printf("info nvngx.dll signature: %s, WinVerifyTrust 0x%08lx -> Streamline's NGX loader %s it\n",
           embedded ? "embedded" : "none", (unsigned long)trust, embedded && !trust ? "would load" : "refuses");
}

int main(void)
{
    IDXGIFactory1 *factory = NULL; IDXGIAdapter1 *adapter = NULL; DXGI_ADAPTER_DESC1 desc = {0};
    ID3D12Device *device = NULL;
    if (FAILED(CreateDXGIFactory1(&IID_IDXGIFactory1, (void **)&factory)) || FAILED(IDXGIFactory1_EnumAdapters1(factory, 0, &adapter)))
    { printf("streamline-gates: no DXGI adapter\n"); return 1; }
    IDXGIAdapter1_GetDesc1(adapter, &desc);
    CHECK(desc.VendorId == 0x10de, "DXGI adapter \"%ls\" vendor %04x device %04x LUID %08lx:%08lx",
          desc.Description, desc.VendorId, desc.DeviceId, desc.AdapterLuid.HighPart, desc.AdapterLuid.LowPart);
    dxgi_kmt(adapter, &desc);
    nvapi(&desc);
    HRESULT hr = D3D12CreateDevice((IUnknown *)adapter, D3D_FEATURE_LEVEL_11_0, &IID_ID3D12Device, (void **)&device);
    CHECK(SUCCEEDED(hr), "D3D12CreateDevice on that adapter: 0x%08lx", (unsigned long)hr);
    if (device)
    {
        LUID l = ID3D12Device_GetAdapterLuid(device);
        CHECK(same_luid(l, desc.AdapterLuid), "ID3D12Device::GetAdapterLuid %08lx:%08lx", l.HighPart, l.LowPart);
        ngx(adapter, device);
        ID3D12Device_Release(device);
    }
    IDXGIAdapter1_Release(adapter); IDXGIFactory1_Release(factory);
    printf("streamline-gates: %s\n", failed ? "failed" : "ok");
    return failed;
}
