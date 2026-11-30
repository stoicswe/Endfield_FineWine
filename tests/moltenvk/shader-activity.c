/* shader-activity.c: checks what FineWine's MoltenVK (patches/moltenvk/0008) and KosmicKrisp
 * (patches/kosmickrisp/0025) count in the shader-compile block (include/wine/finewine_shader_activity.h,
 * runtime patch 0098). The block is defined here, in the program, where dlsym(RTLD_DEFAULT)
 * finds it as it finds win32u.so's in Wine. A native Mac program: no Wine is involved.
 *
 *   shader-activity <libMoltenVK.dylib | libvulkan_kosmickrisp.dylib> [mvk|kk]
 *
 * Build with -DFW_NO_BLOCK to leave the block out: the driver must then work unchanged.
 * Prints one line per step with the started/finished deltas, and "fwcount: ok" at the end.
 *
 * Build (scripts/test-finewine-runtime.sh does this):
 *   glslangValidator -V --target-env vulkan1.3 --vn spv_fw_comp  -o fw_comp.h  shader-activity.comp
 *   glslangValidator -V --target-env vulkan1.3 --vn spv_fw_plain -o fw_plain.h shader-activity-plain.comp
 *   glslangValidator -V --target-env vulkan1.3 --vn spv_fw_vert  -o fw_vert.h  shader-activity.vert
 *   glslangValidator -V --target-env vulkan1.3 --vn spv_fw_frag  -o fw_frag.h  shader-activity.frag
 *   clang -O1 -I<Vulkan headers> -I<Wine source>/include -I<folder of the fw_*.h> \
 *         -o shader-activity shader-activity.c        (and once more with -DFW_NO_BLOCK) */
#define VK_NO_PROTOTYPES
#include <dlfcn.h>
#include <vulkan/vulkan.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include "wine/finewine_shader_activity.h"
#include "fw_comp.h"
#include "fw_vert.h"
#include "fw_frag.h"
#include "fw_plain.h"

#ifndef FW_NO_BLOCK
__attribute__((visibility("default"), used))
struct finewine_shader_activity finewine_shader_activity =
    { FINEWINE_SHADER_ACTIVITY_VERSION, sizeof(struct finewine_shader_activity) };
static struct finewine_shader_activity *A = &finewine_shader_activity;
#else
static struct finewine_shader_activity dummy;
static struct finewine_shader_activity *A = &dummy;
#endif
static int wakes;
static void wake_stub(void) { __atomic_fetch_add(&wakes, 1, __ATOMIC_RELAXED); }

static int failures;
#define FAIL(...) do { printf("fwcount: FAIL " __VA_ARGS__); printf("\n"); failures++; } while (0)
#define CHECK(r, what) do { VkResult _r = (r); if (_r != VK_SUCCESS) { printf("fwcount: %s failed (%d)\n", what, _r); exit(1); } } while (0)

static PFN_vkGetInstanceProcAddr gipa;
static VkInstance instance; static VkDevice device; static VkPhysicalDevice gpu; static VkQueue queue;
static VkPhysicalDeviceMemoryProperties mem_props;
#define DFN(name) static PFN_##name name;
DFN(vkCreateShaderModule) DFN(vkCreateDescriptorSetLayout) DFN(vkCreatePipelineLayout) DFN(vkCreatePipelineCache)
DFN(vkCreateComputePipelines) DFN(vkCreateGraphicsPipelines) DFN(vkDestroyPipeline) DFN(vkCreateImage)
DFN(vkGetImageMemoryRequirements) DFN(vkAllocateMemory) DFN(vkBindImageMemory) DFN(vkCreateImageView)
DFN(vkCreateCommandPool) DFN(vkAllocateCommandBuffers) DFN(vkBeginCommandBuffer) DFN(vkEndCommandBuffer)
DFN(vkQueueSubmit) DFN(vkQueueWaitIdle) DFN(vkCmdClearColorImage) DFN(vkCmdBlitImage) DFN(vkCmdCopyImage)
DFN(vkCmdResolveImage) DFN(vkCmdPipelineBarrier) DFN(vkCmdBeginRendering) DFN(vkCmdEndRendering)
DFN(vkCmdBindPipeline) DFN(vkCmdDraw) DFN(vkCmdSetViewport) DFN(vkCmdSetScissor) DFN(vkResetCommandBuffer)
DFN(vkCmdClearAttachments) DFN(vkGetPipelineCacheData) DFN(vkDestroyPipelineCache)
#define LOAD(name) name = (PFN_##name)vkGetDeviceProcAddr(device, #name); if (!name) { printf("no " #name "\n"); exit(1); }

static uint64_t s0, f0;
static void mark(void) { s0 = __atomic_load_n(&A->started, __ATOMIC_SEQ_CST); f0 = __atomic_load_n(&A->finished, __ATOMIC_SEQ_CST); }
/* Reports the deltas since mark() and checks them against [lo, hi]. */
static void expect(const char *what, uint64_t lo, uint64_t hi)
{
    uint64_t s = __atomic_load_n(&A->started, __ATOMIC_SEQ_CST) - s0;
    uint64_t f = __atomic_load_n(&A->finished, __ATOMIC_SEQ_CST) - f0;
    printf("  %-58s started +%llu finished +%llu (expected %llu)\n", what,
           (unsigned long long)s, (unsigned long long)f, (unsigned long long)lo);
#ifndef FW_NO_BLOCK
    if (s != f) FAIL("%s: started %llu != finished %llu", what, (unsigned long long)s, (unsigned long long)f);
    if (s < lo || s > hi) FAIL("%s: counted %llu", what, (unsigned long long)s);
#endif
}

static uint32_t memory_type(uint32_t bits, VkMemoryPropertyFlags want)
{
    for (uint32_t i = 0; i < mem_props.memoryTypeCount; i++)
        if ((bits & (1u << i)) && (mem_props.memoryTypes[i].propertyFlags & want) == want) return i;
    return ~0u;
}
static VkImage make_image(VkFormat format, uint32_t w, uint32_t h, VkSampleCountFlagBits samples, VkImageUsageFlags usage)
{
    VkImageCreateInfo ii = { VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO };
    ii.imageType = VK_IMAGE_TYPE_2D; ii.format = format; ii.extent.width = w; ii.extent.height = h; ii.extent.depth = 1;
    ii.mipLevels = 1; ii.arrayLayers = 1; ii.samples = samples; ii.tiling = VK_IMAGE_TILING_OPTIMAL; ii.usage = usage;
    VkImage image; CHECK(vkCreateImage(device, &ii, NULL, &image), "vkCreateImage");
    VkMemoryRequirements req; vkGetImageMemoryRequirements(device, image, &req);
    VkMemoryAllocateInfo ai = { VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, NULL, req.size, memory_type(req.memoryTypeBits, VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT) };
    VkDeviceMemory mem; CHECK(vkAllocateMemory(device, &ai, NULL, &mem), "vkAllocateMemory");
    CHECK(vkBindImageMemory(device, image, mem, 0), "vkBindImageMemory");
    return image;
}
static VkImageView make_view(VkImage image, VkFormat format)
{
    VkImageViewCreateInfo vi = { VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO };
    vi.image = image; vi.viewType = VK_IMAGE_VIEW_TYPE_2D; vi.format = format;
    vi.subresourceRange.aspectMask = VK_IMAGE_ASPECT_COLOR_BIT; vi.subresourceRange.levelCount = 1; vi.subresourceRange.layerCount = 1;
    VkImageView view; CHECK(vkCreateImageView(device, &vi, NULL, &view), "vkCreateImageView");
    return view;
}
static VkShaderModule make_module(const uint32_t *code, size_t size)
{
    VkShaderModuleCreateInfo si = { VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO, NULL, 0, size, code };
    VkShaderModule m; CHECK(vkCreateShaderModule(device, &si, NULL, &m), "vkCreateShaderModule");
    return m;
}
static void barrier_general(VkCommandBuffer cmd, VkImage image, VkImageLayout from)
{
    VkImageMemoryBarrier b = { VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER };
    b.srcAccessMask = VK_ACCESS_MEMORY_WRITE_BIT; b.dstAccessMask = VK_ACCESS_MEMORY_READ_BIT | VK_ACCESS_MEMORY_WRITE_BIT;
    b.oldLayout = from; b.newLayout = VK_IMAGE_LAYOUT_GENERAL;
    b.srcQueueFamilyIndex = b.dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED; b.image = image;
    b.subresourceRange.aspectMask = VK_IMAGE_ASPECT_COLOR_BIT; b.subresourceRange.levelCount = 1; b.subresourceRange.layerCount = 1;
    vkCmdPipelineBarrier(cmd, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, 0, 0, NULL, 0, NULL, 1, &b);
}

int main(int argc, char **argv)
{
    if (argc < 2) { printf("usage: fwcount <driver dylib> [mvk|kk]\n"); return 2; }
    int kk = argc > 2 && !strcmp(argv[2], "kk");
    __atomic_store_n(&A->wake, wake_stub, __ATOMIC_RELEASE);
    __atomic_store_n(&A->sleeping, 1, __ATOMIC_SEQ_CST);

    void *lib = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
    if (!lib) { printf("dlopen: %s\n", dlerror()); return 1; }
    if (kk) {
        VkResult (*negotiate)(uint32_t *) = (VkResult (*)(uint32_t *))dlsym(lib, "vk_icdNegotiateLoaderICDInterfaceVersion");
        uint32_t v = 7; if (!negotiate || negotiate(&v)) { printf("negotiate failed\n"); return 1; }
        gipa = (PFN_vkGetInstanceProcAddr)dlsym(lib, "vk_icdGetInstanceProcAddr");
    } else {
        gipa = (PFN_vkGetInstanceProcAddr)dlsym(lib, "vkGetInstanceProcAddr");
    }
    if (!gipa) { printf("no GetInstanceProcAddr\n"); return 1; }

    mark();
    VkApplicationInfo app = { VK_STRUCTURE_TYPE_APPLICATION_INFO, NULL, "fwcount", 1, "fwcount", 1, VK_API_VERSION_1_3 };
    VkInstanceCreateInfo ici = { VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO, NULL, 0, &app };
    CHECK(((PFN_vkCreateInstance)gipa(NULL, "vkCreateInstance"))(&ici, NULL, &instance), "vkCreateInstance");
    uint32_t count = 1;
    ((PFN_vkEnumeratePhysicalDevices)gipa(instance, "vkEnumeratePhysicalDevices"))(instance, &count, &gpu);
    ((PFN_vkGetPhysicalDeviceMemoryProperties)gipa(instance, "vkGetPhysicalDeviceMemoryProperties"))(gpu, &mem_props);
    PFN_vkGetDeviceProcAddr vkGetDeviceProcAddr = (PFN_vkGetDeviceProcAddr)gipa(instance, "vkGetDeviceProcAddr");

    VkPhysicalDeviceVulkan13Features f13 = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_3_FEATURES };
    f13.dynamicRendering = VK_TRUE;
    float prio = 1.0f;
    VkDeviceQueueCreateInfo qi = { VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO, NULL, 0, 0, 1, &prio };
    const char *dexts[] = { "VK_KHR_portability_subset" };
    VkDeviceCreateInfo dci = { VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO, &f13, 0, 1, &qi };
    if (!kk) { dci.enabledExtensionCount = 1; dci.ppEnabledExtensionNames = dexts; }
    CHECK(((PFN_vkCreateDevice)gipa(instance, "vkCreateDevice"))(gpu, &dci, NULL, &device), "vkCreateDevice");
    ((PFN_vkGetDeviceQueue)vkGetDeviceProcAddr(device, "vkGetDeviceQueue"))(device, 0, 0, &queue);
    LOAD(vkCreateShaderModule) LOAD(vkCreateDescriptorSetLayout) LOAD(vkCreatePipelineLayout) LOAD(vkCreatePipelineCache)
    LOAD(vkCreateComputePipelines) LOAD(vkCreateGraphicsPipelines) LOAD(vkDestroyPipeline) LOAD(vkCreateImage)
    LOAD(vkGetImageMemoryRequirements) LOAD(vkAllocateMemory) LOAD(vkBindImageMemory) LOAD(vkCreateImageView)
    LOAD(vkCreateCommandPool) LOAD(vkAllocateCommandBuffers) LOAD(vkBeginCommandBuffer) LOAD(vkEndCommandBuffer)
    LOAD(vkQueueSubmit) LOAD(vkQueueWaitIdle) LOAD(vkCmdClearColorImage) LOAD(vkCmdBlitImage) LOAD(vkCmdCopyImage)
    LOAD(vkCmdResolveImage) LOAD(vkCmdPipelineBarrier) LOAD(vkCmdBeginRendering) LOAD(vkCmdEndRendering)
    LOAD(vkCmdBindPipeline) LOAD(vkCmdDraw) LOAD(vkCmdSetViewport) LOAD(vkCmdSetScissor) LOAD(vkResetCommandBuffer)
    LOAD(vkCmdClearAttachments) LOAD(vkGetPipelineCacheData) LOAD(vkDestroyPipelineCache)
    printf("fwcount: %s\n", argv[1]);
    expect("instance and device (driver's own kernels)", 0, 0);
#ifndef FW_NO_BLOCK
    if (wakes) FAIL("woken %d times before any application compile", wakes);
    if (!__atomic_load_n(&A->sleeping, __ATOMIC_SEQ_CST)) FAIL("sleeping cleared before any application compile");
#endif

    /* Compute */
    VkDescriptorSetLayoutBinding bind = { 0, VK_DESCRIPTOR_TYPE_STORAGE_BUFFER, 1, VK_SHADER_STAGE_COMPUTE_BIT };
    VkDescriptorSetLayoutCreateInfo dsli = { VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO, NULL, 0, 1, &bind };
    VkDescriptorSetLayout dsl; CHECK(vkCreateDescriptorSetLayout(device, &dsli, NULL, &dsl), "dsl");
    VkPipelineLayoutCreateInfo pli = { VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO, NULL, 0, 1, &dsl };
    VkPipelineLayout cpl; CHECK(vkCreatePipelineLayout(device, &pli, NULL, &cpl), "pl");
    VkPipelineLayoutCreateInfo gpli = { VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO };
    VkPipelineLayout gpl; CHECK(vkCreatePipelineLayout(device, &gpli, NULL, &gpl), "gpl");
    VkPipelineCacheCreateInfo pci = { VK_STRUCTURE_TYPE_PIPELINE_CACHE_CREATE_INFO };
    VkPipelineCache cache; CHECK(vkCreatePipelineCache(device, &pci, NULL, &cache), "cache");

    VkShaderModule cs = make_module(spv_fw_plain, sizeof(spv_fw_plain));
    VkComputePipelineCreateInfo cpi = { VK_STRUCTURE_TYPE_COMPUTE_PIPELINE_CREATE_INFO };
    cpi.stage.sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO; cpi.stage.stage = VK_SHADER_STAGE_COMPUTE_BIT;
    cpi.stage.module = cs; cpi.stage.pName = "main"; cpi.layout = cpl;
    VkPipeline p;
    mark();
    CHECK(vkCreateComputePipelines(device, cache, 1, &cpi, NULL, &p), "compute pipeline");
    /* MoltenVK: library + PSO; KosmicKrisp: library + PSO */
    expect("compute pipeline, first time", 2, 2);
#ifndef FW_NO_BLOCK
    if (wakes != 1) FAIL("wake called %d times on the first compile (expected 1)", wakes);
    if (__atomic_load_n(&A->sleeping, __ATOMIC_SEQ_CST)) FAIL("sleeping still set after the first compile");
#endif
    vkDestroyPipeline(device, p, NULL);

    mark();
    CHECK(vkCreateComputePipelines(device, cache, 1, &cpi, NULL, &p), "compute pipeline again");
    /* MoltenVK: the library comes from its shader cache, the PSO is made again (1);
     * KosmicKrisp: the whole shader comes from the pipeline cache (0). */
    expect("same compute pipeline, same cache", kk ? 0 : 1, kk ? 0 : 1);
    vkDestroyPipeline(device, p, NULL);

    /* A shader with a specialization constant (default value). */
    cpi.stage.module = make_module(spv_fw_comp, sizeof(spv_fw_comp));
    mark();
    CHECK(vkCreateComputePipelines(device, cache, 1, &cpi, NULL, &p), "compute pipeline, constant");
    /* MoltenVK: library + the function specialized for the constants + PSO (3);
     * KosmicKrisp: library + PSO (2). */
    expect("compute pipeline with a constant, first time", kk ? 2 : 3, kk ? 2 : 3);
    vkDestroyPipeline(device, p, NULL);
    mark();
    CHECK(vkCreateComputePipelines(device, cache, 1, &cpi, NULL, &p), "compute pipeline, constant, again");
    /* MoltenVK: the library is cached, the specialization and the PSO are made again (2). */
    expect("same, same cache", kk ? 0 : 2, kk ? 0 : 2);
    vkDestroyPipeline(device, p, NULL);

    /* No compile is waking anyone: sleeping stays 0 until a consumer sets it. */
    __atomic_store_n(&A->sleeping, 1, __ATOMIC_SEQ_CST);
    uint32_t scale = 3;
    VkSpecializationMapEntry me = { 0, 0, 4 };
    VkSpecializationInfo spec = { 1, &me, 4, &scale };
    cpi.stage.pSpecializationInfo = &spec;
    mark();
    CHECK(vkCreateComputePipelines(device, cache, 1, &cpi, NULL, &p), "specialized compute pipeline");
    /* MoltenVK: the library from cache, a function specialization, a PSO (2);
     * KosmicKrisp: a new shader (constants are folded into the MSL): library + PSO (2). */
    expect("same shader with the constant specialized to 3", 2, 2);
#ifndef FW_NO_BLOCK
    if (wakes != 2) FAIL("wake called %d times in all (expected 2)", wakes);
    if (__atomic_load_n(&A->sleeping, __ATOMIC_SEQ_CST)) FAIL("sleeping still set after a compile");
#endif

    /* Graphics: two colour attachments */
    VkShaderModule vs = make_module(spv_fw_vert, sizeof(spv_fw_vert));
    VkShaderModule fs = make_module(spv_fw_frag, sizeof(spv_fw_frag));
    VkPipelineShaderStageCreateInfo st[2] = {
        { VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, NULL, 0, VK_SHADER_STAGE_VERTEX_BIT, vs, "main" },
        { VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, NULL, 0, VK_SHADER_STAGE_FRAGMENT_BIT, fs, "main" } };
    VkFormat fmts[2] = { VK_FORMAT_R8G8B8A8_UNORM, VK_FORMAT_R8G8B8A8_UNORM };
    VkPipelineRenderingCreateInfo pri = { VK_STRUCTURE_TYPE_PIPELINE_RENDERING_CREATE_INFO, NULL, 0, 2, fmts };
    VkPipelineVertexInputStateCreateInfo vi = { VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO };
    VkPipelineInputAssemblyStateCreateInfo ia = { VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO, NULL, 0, VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST };
    VkPipelineViewportStateCreateInfo vp = { VK_STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO, NULL, 0, 1, NULL, 1, NULL };
    VkPipelineRasterizationStateCreateInfo rs = { VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO };
    rs.polygonMode = VK_POLYGON_MODE_FILL; rs.cullMode = VK_CULL_MODE_NONE; rs.lineWidth = 1.0f;
    VkPipelineMultisampleStateCreateInfo ms = { VK_STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO, NULL, 0, VK_SAMPLE_COUNT_1_BIT };
    VkPipelineColorBlendAttachmentState cba[2] = { { .colorWriteMask = 0xf }, { .colorWriteMask = 0xf } };
    VkPipelineColorBlendStateCreateInfo cb = { VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO, NULL, 0, VK_FALSE, 0, 2, cba };
    VkDynamicState dyn[2] = { VK_DYNAMIC_STATE_VIEWPORT, VK_DYNAMIC_STATE_SCISSOR };
    VkPipelineDynamicStateCreateInfo ds = { VK_STRUCTURE_TYPE_PIPELINE_DYNAMIC_STATE_CREATE_INFO, NULL, 0, 2, dyn };
    VkGraphicsPipelineCreateInfo gpi = { VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO, &pri, 0, 2, st, &vi, &ia, NULL, &vp, &rs, &ms, NULL, &cb, &ds, gpl };
    VkPipeline gp;
    mark();
    CHECK(vkCreateGraphicsPipelines(device, cache, 1, &gpi, NULL, &gp), "graphics pipeline");
    /* VS library + FS library + PSO in both drivers */
    expect("graphics pipeline, first time", 3, 3);

    /* Internal work: clears, a scaled blit, a copy, a resolve. None of it is the application's. */
    VkImageUsageFlags u = VK_IMAGE_USAGE_TRANSFER_SRC_BIT | VK_IMAGE_USAGE_TRANSFER_DST_BIT | VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | VK_IMAGE_USAGE_SAMPLED_BIT;
    VkImage a = make_image(VK_FORMAT_R8G8B8A8_UNORM, 64, 64, VK_SAMPLE_COUNT_1_BIT, u);
    VkImage b = make_image(VK_FORMAT_R8G8B8A8_UNORM, 128, 128, VK_SAMPLE_COUNT_1_BIT, u);
    VkImage c = make_image(VK_FORMAT_R8G8B8A8_UNORM, 64, 64, VK_SAMPLE_COUNT_1_BIT, u);
    VkImage m4 = make_image(VK_FORMAT_R8G8B8A8_UNORM, 64, 64, VK_SAMPLE_COUNT_4_BIT, VK_IMAGE_USAGE_TRANSFER_SRC_BIT | VK_IMAGE_USAGE_TRANSFER_DST_BIT | VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT);
    VkCommandPoolCreateInfo cpci = { VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO, NULL, VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT, 0 };
    VkCommandPool pool; CHECK(vkCreateCommandPool(device, &cpci, NULL, &pool), "pool");
    VkCommandBufferAllocateInfo cbai = { VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO, NULL, pool, VK_COMMAND_BUFFER_LEVEL_PRIMARY, 1 };
    VkCommandBuffer cmd; CHECK(vkAllocateCommandBuffers(device, &cbai, &cmd), "cmd");
    VkCommandBufferBeginInfo bi = { VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO };
    VkSubmitInfo si = { VK_STRUCTURE_TYPE_SUBMIT_INFO }; si.commandBufferCount = 1; si.pCommandBuffers = &cmd;

    mark();
    CHECK(vkBeginCommandBuffer(cmd, &bi), "begin");
    barrier_general(cmd, a, VK_IMAGE_LAYOUT_UNDEFINED); barrier_general(cmd, b, VK_IMAGE_LAYOUT_UNDEFINED);
    barrier_general(cmd, c, VK_IMAGE_LAYOUT_UNDEFINED); barrier_general(cmd, m4, VK_IMAGE_LAYOUT_UNDEFINED);
    VkClearColorValue red = { .float32 = { 1, 0, 0, 1 } };
    VkImageSubresourceRange range = { VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1 };
    vkCmdClearColorImage(cmd, a, VK_IMAGE_LAYOUT_GENERAL, &red, 1, &range);
    vkCmdClearColorImage(cmd, m4, VK_IMAGE_LAYOUT_GENERAL, &red, 1, &range);
    barrier_general(cmd, a, VK_IMAGE_LAYOUT_GENERAL);
    VkImageBlit blit = { { VK_IMAGE_ASPECT_COLOR_BIT, 0, 0, 1 }, { { 0, 0, 0 }, { 64, 64, 1 } },
                         { VK_IMAGE_ASPECT_COLOR_BIT, 0, 0, 1 }, { { 0, 0, 0 }, { 128, 128, 1 } } };
    vkCmdBlitImage(cmd, a, VK_IMAGE_LAYOUT_GENERAL, b, VK_IMAGE_LAYOUT_GENERAL, 1, &blit, VK_FILTER_LINEAR);
    VkImageCopy copy = { { VK_IMAGE_ASPECT_COLOR_BIT, 0, 0, 1 }, { 0, 0, 0 }, { VK_IMAGE_ASPECT_COLOR_BIT, 0, 0, 1 }, { 0, 0, 0 }, { 32, 32, 1 } };
    vkCmdCopyImage(cmd, a, VK_IMAGE_LAYOUT_GENERAL, c, VK_IMAGE_LAYOUT_GENERAL, 1, &copy);
    barrier_general(cmd, m4, VK_IMAGE_LAYOUT_GENERAL);
    VkImageResolve res = { { VK_IMAGE_ASPECT_COLOR_BIT, 0, 0, 1 }, { 0, 0, 0 }, { VK_IMAGE_ASPECT_COLOR_BIT, 0, 0, 1 }, { 0, 0, 0 }, { 64, 64, 1 } };
    vkCmdResolveImage(cmd, m4, VK_IMAGE_LAYOUT_GENERAL, c, VK_IMAGE_LAYOUT_GENERAL, 1, &res);
    CHECK(vkEndCommandBuffer(cmd), "end");
    CHECK(vkQueueSubmit(queue, 1, &si, VK_NULL_HANDLE), "submit"); CHECK(vkQueueWaitIdle(queue), "wait");
    expect("clear, scaled blit, copy, resolve (driver's own pipelines)", 0, 0);

    /* Draw with the pipeline: first both attachments (its own formats), then a pass that leaves
     * the second out. KosmicKrisp then builds a render pipeline variant (patch 0017): 1.
     * MoltenVK compiles nothing at draw time: 0. Then vkCmdClearAttachments inside a pass: 0. */
    VkImageView av = make_view(a, VK_FORMAT_R8G8B8A8_UNORM), cv = make_view(c, VK_FORMAT_R8G8B8A8_UNORM);
    VkRenderingAttachmentInfo att[2] = {
        { VK_STRUCTURE_TYPE_RENDERING_ATTACHMENT_INFO, NULL, av, VK_IMAGE_LAYOUT_GENERAL },
        { VK_STRUCTURE_TYPE_RENDERING_ATTACHMENT_INFO, NULL, cv, VK_IMAGE_LAYOUT_GENERAL } };
    for (int i = 0; i < 2; i++) { att[i].loadOp = VK_ATTACHMENT_LOAD_OP_LOAD; att[i].storeOp = VK_ATTACHMENT_STORE_OP_STORE; }
    VkRenderingInfo ri = { VK_STRUCTURE_TYPE_RENDERING_INFO, NULL, 0, { { 0, 0 }, { 64, 64 } }, 1, 0, 2, att };
    VkViewport view = { 0, 0, 64, 64, 0, 1 }; VkRect2D sc = { { 0, 0 }, { 64, 64 } };

    mark();
    CHECK(vkResetCommandBuffer(cmd, 0), "reset"); CHECK(vkBeginCommandBuffer(cmd, &bi), "begin");
    vkCmdBeginRendering(cmd, &ri);
    vkCmdBindPipeline(cmd, VK_PIPELINE_BIND_POINT_GRAPHICS, gp);
    vkCmdSetViewport(cmd, 0, 1, &view); vkCmdSetScissor(cmd, 0, 1, &sc);
    vkCmdDraw(cmd, 3, 1, 0, 0);
    vkCmdEndRendering(cmd);
    CHECK(vkEndCommandBuffer(cmd), "end");
    CHECK(vkQueueSubmit(queue, 1, &si, VK_NULL_HANDLE), "submit"); CHECK(vkQueueWaitIdle(queue), "wait");
    expect("draw in a pass with the pipeline's own formats", 0, 0);

    /* Only KosmicKrisp (patch 0017) draws a pipeline into a pass that leaves out one of its
     * attachments; Metal's validation layer stops MoltenVK there, without FineWine's hooks too. */
    if (kk) {
    mark();
    att[1].imageView = VK_NULL_HANDLE;
    CHECK(vkResetCommandBuffer(cmd, 0), "reset"); CHECK(vkBeginCommandBuffer(cmd, &bi), "begin");
    vkCmdBeginRendering(cmd, &ri);
    vkCmdBindPipeline(cmd, VK_PIPELINE_BIND_POINT_GRAPHICS, gp);
    vkCmdSetViewport(cmd, 0, 1, &view); vkCmdSetScissor(cmd, 0, 1, &sc);
    vkCmdDraw(cmd, 3, 1, 0, 0);
    vkCmdEndRendering(cmd);
    CHECK(vkEndCommandBuffer(cmd), "end");
    CHECK(vkQueueSubmit(queue, 1, &si, VK_NULL_HANDLE), "submit"); CHECK(vkQueueWaitIdle(queue), "wait");
    expect("draw in a pass without the second attachment (render pipeline variant)", 1, 1);
    }

    mark();
    att[1].imageView = cv;
    CHECK(vkResetCommandBuffer(cmd, 0), "reset"); CHECK(vkBeginCommandBuffer(cmd, &bi), "begin");
    vkCmdBeginRendering(cmd, &ri);
    VkClearAttachment ca[2] = { { VK_IMAGE_ASPECT_COLOR_BIT, 0, { .color = red } }, { VK_IMAGE_ASPECT_COLOR_BIT, 1, { .color = red } } };
    VkClearRect cr = { { { 8, 8 }, { 16, 16 } }, 0, 1 };
    vkCmdClearAttachments(cmd, 2, ca, 1, &cr);
    vkCmdEndRendering(cmd);
    /* The same pass again, without the second attachment: a vk_meta clear pipeline for other
     * formats in KosmicKrisp, whose variants must not count either. */
    att[1].imageView = VK_NULL_HANDLE;
    vkCmdBeginRendering(cmd, &ri);
    vkCmdClearAttachments(cmd, 1, ca, 1, &cr);
    vkCmdEndRendering(cmd);
    CHECK(vkEndCommandBuffer(cmd), "end");
    CHECK(vkQueueSubmit(queue, 1, &si, VK_NULL_HANDLE), "submit"); CHECK(vkQueueWaitIdle(queue), "wait");
    expect("vkCmdClearAttachments in passes (driver's own pipelines)", 0, 0);

    /* A pipeline cache made from the saved data of the first: MoltenVK (patch x64/0004) compiles
     * its libraries and replays its pipelines on background threads; that counts (one or more).
     * Destroying the cache waits for them. KosmicKrisp compiles nothing until a pipeline is made. */
    size_t size = 0;
    CHECK(vkGetPipelineCacheData(device, cache, &size, NULL), "cache size");
    void *data = malloc(size);
    CHECK(vkGetPipelineCacheData(device, cache, &size, data), "cache data");
    VkPipelineCacheCreateInfo pci2 = { VK_STRUCTURE_TYPE_PIPELINE_CACHE_CREATE_INFO, NULL, 0, size, data };
    VkPipelineCache cache2;
    mark();
    CHECK(vkCreatePipelineCache(device, &pci2, NULL, &cache2), "cache from data");
    usleep(1500 * 1000);
    vkDestroyPipelineCache(device, cache2, NULL);
    expect(kk ? "pipeline cache from saved data" : "pipeline cache from saved data (background replay)", kk ? 0 : 1, kk ? 0 : 1000);
    free(data);

    printf("fwcount: totals started %llu finished %llu queued %lld wakes %d\n",
           (unsigned long long)A->started, (unsigned long long)A->finished, (long long)A->queued, wakes);
    if (failures) { printf("fwcount: %d failures\n", failures); return 1; }
    printf("fwcount: ok\n");
    return 0;
}
