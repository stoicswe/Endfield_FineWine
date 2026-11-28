/* audio-endpoints.c: audio outputs listed through SetupAPI (runtime patch 0078) and an XAudio2
 * mastering voice on the output asked for (runtime patch 0079). Plays nothing.
 *
 * Games that play a DualSense's haptics on the pad's own audio output find that output through
 * SetupAPI: they read the pad's container (SPDRP_BASE_CONTAINERID) and walk the audio render
 * interfaces for the one with the same container, then name it to XAudio2 by its interface
 * path. This checks, without a pad:
 * - every active render endpoint has an audio render interface ({e6327cad-...}) whose path
 *   carries its endpoint id, on a device of the AudioEndpoint class;
 * - SetupDiGetDeviceRegistryPropertyA returns SPDRP_BASE_CONTAINERID as a WCHAR string, the
 *   same bytes as the W function, and it is the endpoint's DEVPKEY_Device_ContainerId when the
 *   driver gives one (a USB audio device, patch 0080), or the computer's container;
 * - walking the AudioEndpoint device class with DIGCF_PRESENT, as a game may instead of the
 *   interfaces, lists every active render endpoint, lists no render endpoint that is not
 *   active, and every SWD\MMDEVAPI device it lists has a container;
 * - xaudio2_9 opens a mastering voice by endpoint id and by interface path, and gets the
 *   channel count of that endpoint's mix format. That only tells the endpoints apart when
 *   they have different channel counts; the output says "weak" when they do not.
 * The mastering voices get no source voice and the engine is never started.
 *
 * Prints "audio-endpoints: ok <n> endpoints ..." or "audio-endpoints: no output device" or
 * what failed.
 * Build: x86_64-w64-mingw32-clang -O1 -o audio-endpoints.exe audio-endpoints.c -lole32 -lsetupapi */
#define COBJMACROS
#include <initguid.h>
#include <windows.h>
#include <mmdeviceapi.h>
#include <audioclient.h>
#include <setupapi.h>
#include <xaudio2.h>
#include <stdio.h>
#include <wchar.h>

#ifndef SPDRP_BASE_CONTAINERID
#define SPDRP_BASE_CONTAINERID 0x24
#endif

DEFINE_GUID(render_interface, 0xe6327cad, 0xdcec, 0x4949, 0xae, 0x8a, 0x99, 0x1e, 0x97, 0x6a, 0x79, 0xd2);
DEFINE_GUID(endpoint_class_guid, 0xc166523c, 0xfe0c, 0x4a94, 0xa5, 0x86, 0xf1, 0xa8, 0x0c, 0xfb, 0xbf, 0x3e);
static const PROPERTYKEY container_key =
    { { 0x8c7ed206, 0x3f8a, 0x4827, { 0xb3, 0xab, 0xae, 0x9e, 0x1f, 0xae, 0xfc, 0x6c } }, 2 };

#define MAX_ENDPOINTS 32

struct endpoint
{
    WCHAR *id;
    WCHAR path[MAX_PATH];
    WCHAR container[39];     /* from the property store, empty if none */
    UINT32 channels;
    int found;
    int listed;              /* seen in the AudioEndpoint device class walk */
};

static struct endpoint endpoints[MAX_ENDPOINTS];
static UINT32 count;

#define FAIL(...) do { printf("audio-endpoints: " __VA_ARGS__); printf("\n"); return 1; } while (0)

static int read_endpoints(void)
{
    IMMDeviceEnumerator *enumerator;
    IMMDeviceCollection *devices;
    IMMDevice *device;
    IPropertyStore *store;
    IAudioClient *client;
    WAVEFORMATEX *format;
    PROPVARIANT pv;
    UINT32 i, n;
    HRESULT hr;

    hr = CoCreateInstance(&CLSID_MMDeviceEnumerator, NULL, CLSCTX_INPROC_SERVER,
                          &IID_IMMDeviceEnumerator, (void **)&enumerator);
    if (FAILED(hr)) FAIL("creating the device enumerator failed 0x%08lx", (unsigned long)hr);
    hr = IMMDeviceEnumerator_EnumAudioEndpoints(enumerator, eRender, DEVICE_STATE_ACTIVE, &devices);
    if (FAILED(hr)) FAIL("EnumAudioEndpoints failed 0x%08lx", (unsigned long)hr);
    IMMDeviceCollection_GetCount(devices, &n);
    for (i = 0; i < n && count < MAX_ENDPOINTS; i++)
    {
        struct endpoint *e = &endpoints[count];

        if (FAILED(IMMDeviceCollection_Item(devices, i, &device))) continue;
        if (FAILED(IMMDevice_GetId(device, &e->id))) FAIL("GetId of endpoint %u failed", i);
        if (SUCCEEDED(IMMDevice_OpenPropertyStore(device, STGM_READ, &store)))
        {
            PropVariantInit(&pv);
            if (SUCCEEDED(IPropertyStore_GetValue(store, &container_key, &pv)))
            {
                if (pv.vt == VT_CLSID && pv.puuid)
                    StringFromGUID2(pv.puuid, e->container, 39);
                else if (pv.vt != VT_EMPTY)
                    FAIL("%ls: DEVPKEY_Device_ContainerId has type %u, not VT_CLSID", e->id, pv.vt);
            }
            PropVariantClear(&pv);
            IPropertyStore_Release(store);
        }
        hr = IMMDevice_Activate(device, &IID_IAudioClient, CLSCTX_INPROC_SERVER, NULL, (void **)&client);
        if (FAILED(hr)) FAIL("%ls: activating an audio client failed 0x%08lx", e->id, (unsigned long)hr);
        hr = IAudioClient_GetMixFormat(client, &format);
        if (FAILED(hr)) FAIL("%ls: GetMixFormat failed 0x%08lx", e->id, (unsigned long)hr);
        e->channels = format->nChannels;
        CoTaskMemFree(format);
        IAudioClient_Release(client);
        IMMDevice_Release(device);
        count++;
    }
    IMMDeviceCollection_Release(devices);
    IMMDeviceEnumerator_Release(enumerator);
    return 0;
}

static struct endpoint *endpoint_from_path(const WCHAR *path)
{
    static const WCHAR marker[] = L"#MMDEVAPI#";
    WCHAR id[64];
    const WCHAR *p, *end;
    UINT32 i;

    for (p = path; *p; p++)
        if (!_wcsnicmp(p, marker, ARRAYSIZE(marker) - 1)) break;
    if (!*p) return NULL;
    p += ARRAYSIZE(marker) - 1;
    if (!(end = wcschr(p, '#')) || end - p >= ARRAYSIZE(id)) return NULL;
    memcpy(id, p, (end - p) * sizeof(WCHAR));
    id[end - p] = 0;
    for (i = 0; i < count; i++)
        if (!_wcsicmp(endpoints[i].id, id)) return &endpoints[i];
    return NULL;
}

static int check_setupapi(UINT32 *with_container)
{
    static const WCHAR endpoint_class[] = L"{c166523c-fe0c-4a94-a586-f1a80cfbbf3e}";
    static const WCHAR computer[] = L"{00000000-0000-0000-FFFF-FFFFFFFFFFFF}";
    BYTE buffer[sizeof(SP_DEVICE_INTERFACE_DETAIL_DATA_W) + MAX_PATH * sizeof(WCHAR)];
    SP_DEVICE_INTERFACE_DETAIL_DATA_W *detail = (SP_DEVICE_INTERFACE_DETAIL_DATA_W *)buffer;
    SP_DEVICE_INTERFACE_DATA iface = { sizeof(iface) };
    SP_DEVINFO_DATA dev = { sizeof(dev) };
    WCHAR container_a[64], container_w[64], class_guid[64];
    DWORD type, size_a, size_w, i;
    struct endpoint *e;
    HDEVINFO set;

    set = SetupDiGetClassDevsW(&render_interface, NULL, NULL, DIGCF_PRESENT | DIGCF_DEVICEINTERFACE);
    if (set == INVALID_HANDLE_VALUE) FAIL("SetupDiGetClassDevsW failed, error %lu", GetLastError());
    for (i = 0; SetupDiEnumDeviceInterfaces(set, NULL, &render_interface, i, &iface); i++)
    {
        detail->cbSize = sizeof(*detail);
        if (!SetupDiGetDeviceInterfaceDetailW(set, &iface, detail, sizeof(buffer), NULL, &dev))
            FAIL("SetupDiGetDeviceInterfaceDetailW failed, error %lu", GetLastError());
        if (!(e = endpoint_from_path(detail->DevicePath))) continue;   /* not an active render endpoint */
        e->found = 1;
        lstrcpynW(e->path, detail->DevicePath, MAX_PATH);

        if (!SetupDiGetDeviceRegistryPropertyW(set, &dev, SPDRP_CLASSGUID, &type, (BYTE *)class_guid,
                                               sizeof(class_guid), NULL))
            FAIL("%ls: no class GUID, error %lu", e->id, GetLastError());
        if (_wcsicmp(class_guid, endpoint_class))
            FAIL("%ls: class %ls, not AudioEndpoint", e->id, class_guid);

        memset(container_a, 0xcc, sizeof(container_a));
        size_a = 0;
        if (!SetupDiGetDeviceRegistryPropertyA(set, &dev, SPDRP_BASE_CONTAINERID, &type, (BYTE *)container_a,
                                               sizeof(container_a), &size_a))
            FAIL("%ls: SPDRP_BASE_CONTAINERID (A) failed, error %lu", e->id, GetLastError());
        if (type != REG_SZ || size_a != 39 * sizeof(WCHAR) || container_a[0] != '{' || container_a[38])
            FAIL("%ls: SPDRP_BASE_CONTAINERID (A) is not a WCHAR string: type %lu size %lu", e->id, type, size_a);
        size_w = 0;
        if (!SetupDiGetDeviceRegistryPropertyW(set, &dev, SPDRP_BASE_CONTAINERID, &type, (BYTE *)container_w,
                                               sizeof(container_w), &size_w))
            FAIL("%ls: SPDRP_BASE_CONTAINERID (W) failed, error %lu", e->id, GetLastError());
        if (size_w != size_a || memcmp(container_a, container_w, size_w))
            FAIL("%ls: SPDRP_BASE_CONTAINERID differs between A (%ls) and W (%ls)", e->id, container_a, container_w);
        if (e->container[0])
        {
            if (_wcsicmp(container_w, e->container))
                FAIL("%ls: SetupAPI container %ls, property store %ls", e->id, container_w, e->container);
            (*with_container)++;
        }
        else if (_wcsicmp(container_w, computer))
            FAIL("%ls: container %ls with no driver container, not the computer's", e->id, container_w);
    }
    SetupDiDestroyDeviceInfoList(set);

    for (i = 0; i < count; i++)
        if (!endpoints[i].found) FAIL("%ls: no audio render interface in SetupAPI", endpoints[i].id);
    return 0;
}

/* The device class walk: inactive endpoints are phantom devices, so they are not listed, and
 * every listed endpoint device has a container. Render endpoint ids start with {0.0.0. */
static int check_endpoint_class(void)
{
    static const WCHAR prefix[] = L"SWD\\MMDEVAPI\\";
    SP_DEVINFO_DATA dev = { sizeof(dev) };
    WCHAR instance[MAX_PATH], container[64];
    const WCHAR *id;
    DWORD type, size, i, j;
    HDEVINFO set;

    set = SetupDiGetClassDevsW(&endpoint_class_guid, NULL, NULL, DIGCF_PRESENT);
    if (set == INVALID_HANDLE_VALUE) FAIL("SetupDiGetClassDevsW(AudioEndpoint) failed, error %lu", GetLastError());
    for (i = 0; SetupDiEnumDeviceInfo(set, i, &dev); i++)
    {
        if (!SetupDiGetDeviceInstanceIdW(set, &dev, instance, ARRAYSIZE(instance), NULL)) continue;
        if (_wcsnicmp(instance, prefix, ARRAYSIZE(prefix) - 1)) continue;
        id = instance + ARRAYSIZE(prefix) - 1;

        memset(container, 0, sizeof(container));
        size = 0;
        if (!SetupDiGetDeviceRegistryPropertyA(set, &dev, SPDRP_BASE_CONTAINERID, &type, (BYTE *)container,
                                               sizeof(container), &size))
            FAIL("%ls: listed in the AudioEndpoint class with no container, error %lu", instance, GetLastError());
        if (type != REG_SZ || size != 39 * sizeof(WCHAR) || container[0] != '{')
            FAIL("%ls: container in the class walk is not a WCHAR string: type %lu size %lu", instance, type, size);

        if (_wcsnicmp(id, L"{0.0.0.", 7)) continue;   /* a capture endpoint */
        for (j = 0; j < count; j++)
            if (!_wcsicmp(endpoints[j].id, id)) break;
        if (j == count) FAIL("%ls: render endpoint that is not active is listed as present", instance);
        endpoints[j].listed = 1;
    }
    SetupDiDestroyDeviceInfoList(set);

    for (i = 0; i < count; i++)
        if (!endpoints[i].listed) FAIL("%ls: not listed in the AudioEndpoint device class", endpoints[i].id);
    return 0;
}

typedef HRESULT (WINAPI *xaudio2_create_fn)(IXAudio2 **, UINT32, XAUDIO2_PROCESSOR);

static int open_voice(IXAudio2 *xaudio, const WCHAR *name, UINT32 *channels)
{
    IXAudio2MasteringVoice *voice;
    XAUDIO2_VOICE_DETAILS details;
    HRESULT hr;

    hr = IXAudio2_CreateMasteringVoice(xaudio, &voice, XAUDIO2_DEFAULT_CHANNELS, XAUDIO2_DEFAULT_SAMPLERATE,
                                       0, name, NULL, AudioCategory_GameEffects);
    if (FAILED(hr)) FAIL("CreateMasteringVoice(%ls) failed 0x%08lx", name ? name : L"NULL", (unsigned long)hr);
    memset(&details, 0, sizeof(details));
    IXAudio2MasteringVoice_GetVoiceDetails(voice, &details);
    IXAudio2MasteringVoice_DestroyVoice(voice);
    *channels = details.InputChannels;
    return 0;
}

static int check_xaudio2(int *weak)
{
    xaudio2_create_fn create;
    IXAudio2 *xaudio;
    HMODULE module;
    UINT32 i, channels;
    HRESULT hr;

    if (!(module = LoadLibraryW(L"xaudio2_9.dll"))) FAIL("loading xaudio2_9.dll failed, error %lu", GetLastError());
    if (!(create = (xaudio2_create_fn)GetProcAddress(module, "XAudio2Create"))) FAIL("no XAudio2Create");
    hr = create(&xaudio, 0, XAUDIO2_DEFAULT_PROCESSOR);
    if (FAILED(hr)) FAIL("XAudio2Create failed 0x%08lx", (unsigned long)hr);

    *weak = 1;
    for (i = 0; i < count; i++)
    {
        struct endpoint *e = &endpoints[i];

        if (i && e->channels != endpoints[0].channels) *weak = 0;
        if (open_voice(xaudio, e->id, &channels)) return 1;
        if (channels != e->channels)
            FAIL("mastering voice on %ls has %u channels, the endpoint %u", e->id, channels, e->channels);
        if (open_voice(xaudio, e->path, &channels)) return 1;
        if (channels != e->channels)
            FAIL("mastering voice on %ls has %u channels, the endpoint %u", e->path, channels, e->channels);
    }
    /* A name that matches nothing opens the default device. */
    if (open_voice(xaudio, L"{0.0.0.00000000}.{00000000-0000-0000-0000-000000000000}", &channels)) return 1;

    IXAudio2_Release(xaudio);
    return 0;
}

int main(void)
{
    UINT32 with_container = 0;
    int weak = 1;

    CoInitializeEx(NULL, COINIT_MULTITHREADED);
    if (read_endpoints()) return 1;
    if (!count)
    {
        printf("audio-endpoints: no output device\n");
        return 0;
    }
    if (check_setupapi(&with_container)) return 1;
    if (check_endpoint_class()) return 1;
    if (check_xaudio2(&weak)) return 1;
    printf("audio-endpoints: ok %u endpoints, %u with a driver container, xaudio2 device choice %s\n",
           count, with_container, weak && count > 1 ? "weak (same channel counts)" : count > 1 ? "checked" : "one endpoint");
    CoUninitialize();
    return 0;
}
