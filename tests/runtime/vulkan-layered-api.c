/* vulkan-layered-api.c: asks a Vulkan driver what it is layered on, the way vkd3d-proton does
 * (VK_KHR_maintenance7): vkGetPhysicalDeviceProperties2 with a
 * VkPhysicalDeviceLayeredApiPropertiesListKHR, whose entries each chain a
 * VkPhysicalDeviceLayeredApiVulkanPropertiesKHR, whose embedded VkPhysicalDeviceProperties2
 * chains VkPhysicalDeviceDriverProperties. winevulkan has to carry that embedded structure's
 * type and chain into the copy it hands the driver; before runtime patch 0097 it left them
 * uninitialized and followed a wild pointer on the way back ("Exception 0xc0000005 in Unix
 * call"). Uses its own minimal declarations so it builds without the Vulkan SDK. Prints what
 * the driver is layered on and "vulkan-layered-api: ok". */
#include <windows.h>
#include <stdio.h>
#include <stdint.h>
#include <string.h>

#define ST_PROPERTIES_2            1000059001
#define ST_DRIVER_PROPERTIES       1000196000
#define ST_LAYERED_API_LIST        1000562002
#define ST_LAYERED_API             1000562003
#define ST_LAYERED_API_VULKAN      1000562004

typedef struct { int sType; const void *pNext; const char *name; uint32_t appVersion; const char *engine; uint32_t engineVersion; uint32_t apiVersion; } AppInfo;
typedef struct { int sType; const void *pNext; uint32_t flags; const AppInfo *app; uint32_t layerCount; const char *const *layers; uint32_t extCount; const char *const *exts; } InstanceInfo;
typedef struct { char name[256]; uint32_t specVersion; } ExtProps;
/* VkPhysicalDeviceProperties, with room to spare behind the name */
typedef struct { uint32_t apiVersion, driverVersion, vendorID, deviceID, deviceType; char name[256]; unsigned char rest[1024]; } GpuProps;
typedef struct { int sType; void *pNext; uint64_t align[0]; GpuProps props; } Props2;
typedef struct { int sType; void *pNext; int driverID; char driverName[256]; char driverInfo[256]; unsigned char conformance[4]; } DriverProps;
typedef struct { int sType; void *pNext; uint64_t align[0]; Props2 properties; } LayeredVulkan;
typedef struct { int sType; void *pNext; uint32_t vendorID, deviceID; int layeredAPI; char deviceName[256]; } LayeredApi;
typedef struct { int sType; void *pNext; uint32_t count; LayeredApi *apis; } LayeredList;

#define ENTRIES 4
#define ROUNDS 8

static const char *api_name(int api)
{
    switch (api)
    {
    case 0: return "Vulkan";
    case 1: return "D3D12";
    case 2: return "Metal";
    case 3: return "OpenGL";
    case 4: return "OpenGL ES";
    default: return "unknown";
    }
}

int main(void)
{
    setvbuf(stdout, NULL, _IONBF, 0);
    HMODULE vk = LoadLibraryA("vulkan-1.dll");
    if (!vk) { printf("vulkan-layered-api: vulkan-1.dll did not load (%lu)\n", GetLastError()); return 1; }
#define FN(ret, name, args) ret (WINAPI *name) args = (void *)GetProcAddress(vk, #name); if (!name) { printf("vulkan-layered-api: no " #name "\n"); return 1; }
    FN(int, vkCreateInstance, (const InstanceInfo *, const void *, void **))
    FN(int, vkEnumeratePhysicalDevices, (void *, uint32_t *, void **))
    FN(int, vkEnumerateDeviceExtensionProperties, (void *, const char *, uint32_t *, ExtProps *))
    FN(void, vkGetPhysicalDeviceProperties2, (void *, Props2 *))
    FN(void, vkDestroyInstance, (void *, const void *))

    AppInfo app = { 0 /* APPLICATION_INFO */, NULL, "finewine-test", 1, "none", 1, (1u << 22) | (3u << 12) /* 1.3 */ };
    InstanceInfo info = { 1 /* INSTANCE_CREATE_INFO */, NULL, 0, &app };
    void *instance = NULL, *gpus[8] = {0};
    int r = vkCreateInstance(&info, NULL, &instance);
    if (r) { printf("vulkan-layered-api: vkCreateInstance failed %d\n", r); return 1; }

    uint32_t count = 8;
    r = vkEnumeratePhysicalDevices(instance, &count, gpus);
    if (r < 0 || !count) { printf("vulkan-layered-api: no physical devices (%d)\n", r); return 1; }

    int maintenance7 = 0;
    uint32_t ext_count = 0;
    vkEnumerateDeviceExtensionProperties(gpus[0], NULL, &ext_count, NULL);
    ExtProps *exts = calloc(ext_count ? ext_count : 1, sizeof(*exts));
    vkEnumerateDeviceExtensionProperties(gpus[0], NULL, &ext_count, exts);
    for (uint32_t i = 0; i < ext_count; i++) if (!strcmp(exts[i].name, "VK_KHR_maintenance7")) maintenance7 = 1;
    free(exts);

    static Props2 props;
    static LayeredList list;
    static LayeredApi apis[ENTRIES];
    static LayeredVulkan vulkan[ENTRIES];
    static DriverProps driver[ENTRIES];

    /* Several rounds: what an uninitialized copy holds depends on what ran before. A driver
     * skips structures it does not know, so the query is made without the extension too. */
    for (int round = 0; round < ROUNDS; round++)
    {
        memset(&props, 0, sizeof(props));
        memset(&list, 0, sizeof(list));
        memset(apis, 0, sizeof(apis));
        memset(vulkan, 0, sizeof(vulkan));
        memset(driver, 0, sizeof(driver));
        for (int i = 0; i < ENTRIES; i++)
        {
            driver[i].sType = ST_DRIVER_PROPERTIES;
            vulkan[i].sType = ST_LAYERED_API_VULKAN;
            vulkan[i].properties.sType = ST_PROPERTIES_2;
            vulkan[i].properties.pNext = &driver[i];
            apis[i].sType = ST_LAYERED_API;
            apis[i].pNext = &vulkan[i];
        }
        list.sType = ST_LAYERED_API_LIST;
        list.count = ENTRIES;
        list.apis = apis;
        props.sType = ST_PROPERTIES_2;
        props.pNext = &list;

        vkGetPhysicalDeviceProperties2(gpus[0], &props);

        /* the program's own chain must be as it was */
        if (props.pNext != &list || list.apis != apis) { printf("vulkan-layered-api: the chain was changed\n"); return 1; }
        for (int i = 0; i < ENTRIES; i++)
        {
            if (apis[i].sType != ST_LAYERED_API || apis[i].pNext != &vulkan[i] ||
                vulkan[i].sType != ST_LAYERED_API_VULKAN || vulkan[i].properties.sType != ST_PROPERTIES_2 ||
                vulkan[i].properties.pNext != &driver[i] || driver[i].sType != ST_DRIVER_PROPERTIES)
            {
                printf("vulkan-layered-api: the chain of entry %d was changed\n", i);
                return 1;
            }
        }
    }

    props.props.name[255] = 0;
    printf("gpu: %s (Vulkan %u.%u.%u)\n", props.props.name, props.props.apiVersion >> 22,
           (props.props.apiVersion >> 12) & 0x3ff, props.props.apiVersion & 0xfff);
    if (!maintenance7)
        printf("layered APIs: the driver has no VK_KHR_maintenance7; asked %d times anyway, answers not used\n", ROUNDS);
    else
    {
        if (list.count > ENTRIES) { printf("vulkan-layered-api: %u layered APIs returned for %d entries\n", list.count, ENTRIES); return 1; }
        printf("layered APIs: %u\n", list.count);
        for (uint32_t i = 0; i < list.count; i++)
        {
            apis[i].deviceName[255] = 0;
            printf("  %u: %s, device \"%s\" (vendor %04x, device %04x)\n", i, api_name(apis[i].layeredAPI),
                   apis[i].deviceName, apis[i].vendorID, apis[i].deviceID);
            if (apis[i].layeredAPI == 0 /* only a layer on Vulkan fills these in */)
            {
                vulkan[i].properties.props.name[255] = 0;
                driver[i].driverName[255] = 0;
                printf("     Vulkan below: \"%s\", driver %d \"%s\"\n", vulkan[i].properties.props.name,
                       driver[i].driverID, driver[i].driverName);
            }
        }
    }

    vkDestroyInstance(instance, NULL);
    printf("vulkan-layered-api: ok\n");
    return 0;
}
