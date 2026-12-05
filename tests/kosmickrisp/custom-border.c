/* KosmicKrisp custom border colours and FineWine's FW_KK_CUSTOM_BORDER_LIMIT: a compute shader
 * samples four clamp-to-border samplers outside and inside a grey texture. The shader has 18
 * samples (two unrolled loops, 4 trips x 2 samples + 8 trips x 1, then 2 depth compares).
 * Then a depth compare (GREATER, reference 0.1) with a custom border depth of 0.25: 0 when the
 * border is emulated, 1 with the nearest Metal colour (opaque black, depth 0).
 *   kkborder <driver dylib> emulated   expects the exact custom colours (limit unset, 0 or >= 18)
 *   kkborder <driver dylib> native     expects the nearest Metal colours (run with limit < 18)
 * (KosmicKrisp patch 0046.) Build, from this folder:
 *   glslangValidator -V --target-env vulkan1.3 --vn spv_border -o custom_border_comp.h custom-border.comp
 *   clang -O1 -I<Vulkan headers> -o kkborder custom-border.c
 * Run with FW_KK_DISK_CACHE=0, e.g.  FW_KK_CUSTOM_BORDER_LIMIT=17 ./kkborder <dylib> native
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include <dlfcn.h>
#define VK_NO_PROTOTYPES
#include <vulkan/vulkan.h>
#include "custom_border_comp.h"

typedef PFN_vkVoidFunction (*gipa_t)(VkInstance, const char *);
static gipa_t gipa; static VkInstance inst; static VkDevice dev; static PFN_vkGetDeviceProcAddr gdpa;
#define I(name) PFN_##name name = (PFN_##name)gipa(inst, #name); if (!name) { printf("MISSING %s\n", #name); return 1; }
#define DFN(name) static PFN_##name name;
#define DLOAD(name) name = (PFN_##name)gdpa(dev, #name); if (!name) { printf("MISSING %s\n", #name); return 1; }
#define CHECK(call) do { VkResult r_ = (call); if (r_) { printf("FAILED %s: %d\n", #call, r_); exit(1); } } while (0)
#define DEVICE_FUNCS(X) \
    X(vkGetDeviceQueue) X(vkCreateBuffer) X(vkGetBufferMemoryRequirements) X(vkAllocateMemory) X(vkBindBufferMemory) \
    X(vkMapMemory) X(vkCreateImage) X(vkGetImageMemoryRequirements) X(vkBindImageMemory) X(vkCreateImageView) \
    X(vkCreateShaderModule) X(vkCreatePipelineLayout) X(vkCreateComputePipelines) X(vkCreateSampler) \
    X(vkCreateCommandPool) X(vkAllocateCommandBuffers) X(vkBeginCommandBuffer) X(vkEndCommandBuffer) X(vkQueueSubmit) \
    X(vkQueueWaitIdle) X(vkCmdBindPipeline) X(vkCmdPipelineBarrier) X(vkCmdClearColorImage) X(vkCmdClearDepthStencilImage) X(vkCmdDispatch) \
    X(vkCreateDescriptorSetLayout) X(vkCreateDescriptorPool) X(vkAllocateDescriptorSets) X(vkUpdateDescriptorSets) \
    X(vkCmdBindDescriptorSets)
DEVICE_FUNCS(DFN)

static VkPhysicalDeviceMemoryProperties mem_props;
static uint32_t mem_type(uint32_t bits, VkMemoryPropertyFlags want)
{
    for (uint32_t i = 0; i < mem_props.memoryTypeCount; i++)
        if ((bits & (1u << i)) && (mem_props.memoryTypes[i].propertyFlags & want) == want) return i;
    printf("no memory type\n"); exit(1);
}

static VkSampler sampler(VkBorderColor color, const float *custom);
static VkSampler compare_sampler(const float *custom)
{
    VkSamplerCustomBorderColorCreateInfoEXT cb = { VK_STRUCTURE_TYPE_SAMPLER_CUSTOM_BORDER_COLOR_CREATE_INFO_EXT };
    memcpy(cb.customBorderColor.float32, custom, 16);
    VkSamplerCreateInfo si = { VK_STRUCTURE_TYPE_SAMPLER_CREATE_INFO, &cb };
    si.magFilter = si.minFilter = VK_FILTER_NEAREST;
    si.addressModeU = si.addressModeV = si.addressModeW = VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_BORDER;
    si.compareEnable = VK_TRUE; si.compareOp = VK_COMPARE_OP_GREATER;
    si.maxLod = 1.0f;
    si.borderColor = VK_BORDER_COLOR_FLOAT_CUSTOM_EXT;
    VkSampler s; CHECK(vkCreateSampler(dev, &si, NULL, &s)); return s;
}

static VkSampler sampler(VkBorderColor color, const float *custom)
{
    VkSamplerCustomBorderColorCreateInfoEXT cb = { VK_STRUCTURE_TYPE_SAMPLER_CUSTOM_BORDER_COLOR_CREATE_INFO_EXT };
    if (custom) memcpy(cb.customBorderColor.float32, custom, 16);
    VkSamplerCreateInfo si = { VK_STRUCTURE_TYPE_SAMPLER_CREATE_INFO, custom ? &cb : NULL };
    si.magFilter = si.minFilter = VK_FILTER_NEAREST;
    si.addressModeU = si.addressModeV = si.addressModeW = VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_BORDER;
    si.maxLod = 1.0f;
    si.borderColor = color;
    VkSampler s; CHECK(vkCreateSampler(dev, &si, NULL, &s)); return s;
}

int main(int argc, char **argv)
{
    if (argc < 3) { printf("usage: kkborder <driver> emulated|native\n"); return 2; }
    int native = !strcmp(argv[2], "native");
    void *lib = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
    if (!lib) { printf("dlopen failed: %s\n", dlerror()); return 1; }
    gipa = (gipa_t)dlsym(lib, "vk_icdGetInstanceProcAddr");
    VkResult (*negotiate)(uint32_t *) = dlsym(lib, "vk_icdNegotiateLoaderICDInterfaceVersion");
    if (negotiate) { uint32_t v = 7; negotiate(&v); }
    PFN_vkCreateInstance ci = (PFN_vkCreateInstance)gipa(NULL, "vkCreateInstance");
    VkApplicationInfo app = { VK_STRUCTURE_TYPE_APPLICATION_INFO, NULL, "kkborder", 1, "kkborder", 1, VK_API_VERSION_1_3 };
    VkInstanceCreateInfo ici = { VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO, NULL, 0, &app };
    CHECK(ci(&ici, NULL, &inst));
    I(vkEnumeratePhysicalDevices) I(vkGetPhysicalDeviceMemoryProperties) I(vkCreateDevice) I(vkGetDeviceProcAddr)
    gdpa = vkGetDeviceProcAddr;
    uint32_t pc = 1; VkPhysicalDevice pd;
    if (vkEnumeratePhysicalDevices(inst, &pc, &pd) < 0 || !pc) { printf("no physical device\n"); return 1; }
    vkGetPhysicalDeviceMemoryProperties(pd, &mem_props);

    float prio = 1.0f;
    VkDeviceQueueCreateInfo qci = { VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO, NULL, 0, 0, 1, &prio };
    VkPhysicalDeviceCustomBorderColorFeaturesEXT cbf = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_CUSTOM_BORDER_COLOR_FEATURES_EXT, NULL, VK_TRUE, VK_TRUE };
    const char *ext = VK_EXT_CUSTOM_BORDER_COLOR_EXTENSION_NAME;
    VkDeviceCreateInfo dci = { VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO, &cbf, 0, 1, &qci, 0, NULL, 1, &ext };
    CHECK(vkCreateDevice(pd, &dci, NULL, &dev));
    DEVICE_FUNCS(DLOAD)
    VkQueue q; vkGetDeviceQueue(dev, 0, 0, &q);

    /* a 4x4 grey texture */
    VkImageCreateInfo ii = { VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO, NULL, 0, VK_IMAGE_TYPE_2D, VK_FORMAT_R8G8B8A8_UNORM,
                             { 4, 4, 1 }, 1, 1, VK_SAMPLE_COUNT_1_BIT, VK_IMAGE_TILING_OPTIMAL,
                             VK_IMAGE_USAGE_SAMPLED_BIT | VK_IMAGE_USAGE_TRANSFER_DST_BIT };
    VkImage img; CHECK(vkCreateImage(dev, &ii, NULL, &img));
    VkMemoryRequirements mr; vkGetImageMemoryRequirements(dev, img, &mr);
    VkMemoryAllocateInfo ai = { VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, NULL, mr.size, mem_type(mr.memoryTypeBits, 0) };
    VkDeviceMemory im; CHECK(vkAllocateMemory(dev, &ai, NULL, &im)); CHECK(vkBindImageMemory(dev, img, im, 0));
    VkImageViewCreateInfo vi = { VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO, NULL, 0, img, VK_IMAGE_VIEW_TYPE_2D, VK_FORMAT_R8G8B8A8_UNORM,
                                 {0}, { VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1 } };
    VkImageView view; CHECK(vkCreateImageView(dev, &vi, NULL, &view));

    VkImageCreateInfo di = ii;
    di.format = VK_FORMAT_D32_SFLOAT;
    di.usage = VK_IMAGE_USAGE_SAMPLED_BIT | VK_IMAGE_USAGE_TRANSFER_DST_BIT;
    VkImage dimg; CHECK(vkCreateImage(dev, &di, NULL, &dimg));
    vkGetImageMemoryRequirements(dev, dimg, &mr);
    VkMemoryAllocateInfo dai = { VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, NULL, mr.size, mem_type(mr.memoryTypeBits, 0) };
    VkDeviceMemory dm; CHECK(vkAllocateMemory(dev, &dai, NULL, &dm)); CHECK(vkBindImageMemory(dev, dimg, dm, 0));
    VkImageViewCreateInfo dvi = { VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO, NULL, 0, dimg, VK_IMAGE_VIEW_TYPE_2D, VK_FORMAT_D32_SFLOAT,
                                  {0}, { VK_IMAGE_ASPECT_DEPTH_BIT, 0, 1, 0, 1 } };
    VkImageView dview; CHECK(vkCreateImageView(dev, &dvi, NULL, &dview));

    VkBufferCreateInfo bi = { VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO, NULL, 0, 16 * 11, VK_BUFFER_USAGE_STORAGE_BUFFER_BIT };
    VkBuffer buf; CHECK(vkCreateBuffer(dev, &bi, NULL, &buf));
    vkGetBufferMemoryRequirements(dev, buf, &mr);
    ai.allocationSize = mr.size;
    ai.memoryTypeIndex = mem_type(mr.memoryTypeBits, VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT);
    VkDeviceMemory bm; CHECK(vkAllocateMemory(dev, &ai, NULL, &bm)); CHECK(vkBindBufferMemory(dev, buf, bm, 0));
    float *out; CHECK(vkMapMemory(dev, bm, 0, VK_WHOLE_SIZE, 0, (void **)&out));
    memset(out, 0xff, 16 * 11);

    static const float custom_dark[4] = { 0.2f, 0.4f, 0.6f, 1.0f }, custom_bright[4] = { 0.9f, 0.8f, 0.9f, 1.0f };
    VkSampler samplers[4] = {
        sampler(VK_BORDER_COLOR_FLOAT_CUSTOM_EXT, custom_dark),
        sampler(VK_BORDER_COLOR_FLOAT_OPAQUE_BLACK, NULL),   /* custom inside KosmicKrisp (RGBA4 workaround) */
        sampler(VK_BORDER_COLOR_FLOAT_OPAQUE_WHITE, NULL),   /* native */
        sampler(VK_BORDER_COLOR_FLOAT_CUSTOM_EXT, custom_bright),
    };
    static const char *names[4] = { "custom (0.2,0.4,0.6,1)", "opaque black", "opaque white", "custom (0.9,0.8,0.9,1)" };
    float expect[4][4] = { { 0.2f, 0.4f, 0.6f, 1 }, { 0, 0, 0, 1 }, { 1, 1, 1, 1 }, { 0.9f, 0.8f, 0.9f, 1 } };
    if (native) {
        memcpy(expect[0], (float[4]){ 0, 0, 0, 1 }, 16);
        memcpy(expect[3], (float[4]){ 1, 1, 1, 1 }, 16);
    }

    VkDescriptorSetLayoutBinding b[3] = {
        { 0, VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER, 4, VK_SHADER_STAGE_COMPUTE_BIT },
        { 1, VK_DESCRIPTOR_TYPE_STORAGE_BUFFER, 1, VK_SHADER_STAGE_COMPUTE_BIT },
        { 2, VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER, 1, VK_SHADER_STAGE_COMPUTE_BIT } };
    VkDescriptorSetLayoutCreateInfo dli = { VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO, NULL, 0, 3, b };
    VkDescriptorSetLayout dsl; CHECK(vkCreateDescriptorSetLayout(dev, &dli, NULL, &dsl));
    VkDescriptorPoolSize ps[2] = { { VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER, 5 }, { VK_DESCRIPTOR_TYPE_STORAGE_BUFFER, 1 } };
    VkDescriptorPoolCreateInfo dpi = { VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO, NULL, 0, 1, 2, ps };
    VkDescriptorPool pool; CHECK(vkCreateDescriptorPool(dev, &dpi, NULL, &pool));
    VkDescriptorSetAllocateInfo dsai = { VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO, NULL, pool, 1, &dsl };
    VkDescriptorSet set; CHECK(vkAllocateDescriptorSets(dev, &dsai, &set));
    VkDescriptorImageInfo dii[4];
    for (int i = 0; i < 4; i++) dii[i] = (VkDescriptorImageInfo){ samplers[i], view, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL };
    VkDescriptorBufferInfo dbi = { buf, 0, VK_WHOLE_SIZE };
    static const float border_depth[4] = { 0.25f, 0, 0, 1 };
    VkDescriptorImageInfo ddi = { compare_sampler(border_depth), dview, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL };
    VkWriteDescriptorSet w[3] = {
        { VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET, NULL, set, 0, 0, 4, VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER, dii },
        { VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET, NULL, set, 1, 0, 1, VK_DESCRIPTOR_TYPE_STORAGE_BUFFER, NULL, &dbi },
        { VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET, NULL, set, 2, 0, 1, VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER, &ddi } };
    vkUpdateDescriptorSets(dev, 3, w, 0, NULL);

    VkShaderModuleCreateInfo smi = { VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO, NULL, 0, sizeof(spv_border), spv_border };
    VkShaderModule sm; CHECK(vkCreateShaderModule(dev, &smi, NULL, &sm));
    VkPipelineLayoutCreateInfo pli = { VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO, NULL, 0, 1, &dsl };
    VkPipelineLayout pl; CHECK(vkCreatePipelineLayout(dev, &pli, NULL, &pl));
    VkComputePipelineCreateInfo cpi = { VK_STRUCTURE_TYPE_COMPUTE_PIPELINE_CREATE_INFO, NULL, 0,
        { VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, NULL, 0, VK_SHADER_STAGE_COMPUTE_BIT, sm, "main" }, pl };
    VkPipeline pipe; CHECK(vkCreateComputePipelines(dev, VK_NULL_HANDLE, 1, &cpi, NULL, &pipe));

    VkCommandPoolCreateInfo cpci = { VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO, NULL, 0, 0 };
    VkCommandPool cp; CHECK(vkCreateCommandPool(dev, &cpci, NULL, &cp));
    VkCommandBufferAllocateInfo cbai = { VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO, NULL, cp, VK_COMMAND_BUFFER_LEVEL_PRIMARY, 1 };
    VkCommandBuffer cb; CHECK(vkAllocateCommandBuffers(dev, &cbai, &cb));
    VkCommandBufferBeginInfo cbbi = { VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO };
    CHECK(vkBeginCommandBuffer(cb, &cbbi));
    VkImageSubresourceRange range = { VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1 };
    VkImageMemoryBarrier ib = { VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER, NULL, 0, VK_ACCESS_TRANSFER_WRITE_BIT,
        VK_IMAGE_LAYOUT_UNDEFINED, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, VK_QUEUE_FAMILY_IGNORED, VK_QUEUE_FAMILY_IGNORED, img, range };
    vkCmdPipelineBarrier(cb, VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT, 0, 0, NULL, 0, NULL, 1, &ib);
    VkClearColorValue grey = { .float32 = { 0.5f, 0.5f, 0.5f, 0.5f } };
    vkCmdClearColorImage(cb, img, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, &grey, 1, &range);
    ib.srcAccessMask = VK_ACCESS_TRANSFER_WRITE_BIT; ib.dstAccessMask = VK_ACCESS_SHADER_READ_BIT;
    ib.oldLayout = VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL; ib.newLayout = VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL;
    vkCmdPipelineBarrier(cb, VK_PIPELINE_STAGE_TRANSFER_BIT, VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, 0, 0, NULL, 0, NULL, 1, &ib);
    VkImageSubresourceRange drange = { VK_IMAGE_ASPECT_DEPTH_BIT, 0, 1, 0, 1 };
    VkImageMemoryBarrier dib = { VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER, NULL, 0, VK_ACCESS_TRANSFER_WRITE_BIT,
        VK_IMAGE_LAYOUT_UNDEFINED, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, VK_QUEUE_FAMILY_IGNORED, VK_QUEUE_FAMILY_IGNORED, dimg, drange };
    vkCmdPipelineBarrier(cb, VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT, 0, 0, NULL, 0, NULL, 1, &dib);
    VkClearDepthStencilValue half = { 0.5f, 0 };
    vkCmdClearDepthStencilImage(cb, dimg, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, &half, 1, &drange);
    dib.srcAccessMask = VK_ACCESS_TRANSFER_WRITE_BIT; dib.dstAccessMask = VK_ACCESS_SHADER_READ_BIT;
    dib.oldLayout = VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL; dib.newLayout = VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL;
    vkCmdPipelineBarrier(cb, VK_PIPELINE_STAGE_TRANSFER_BIT, VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, 0, 0, NULL, 0, NULL, 1, &dib);
    vkCmdBindPipeline(cb, VK_PIPELINE_BIND_POINT_COMPUTE, pipe);
    vkCmdBindDescriptorSets(cb, VK_PIPELINE_BIND_POINT_COMPUTE, pl, 0, 1, &set, 0, NULL);
    vkCmdDispatch(cb, 1, 1, 1);
    VkMemoryBarrier mb = { VK_STRUCTURE_TYPE_MEMORY_BARRIER, NULL, VK_ACCESS_SHADER_WRITE_BIT, VK_ACCESS_HOST_READ_BIT };
    vkCmdPipelineBarrier(cb, VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, VK_PIPELINE_STAGE_HOST_BIT, 0, 1, &mb, 0, NULL, 0, NULL);
    CHECK(vkEndCommandBuffer(cb));
    VkSubmitInfo sub = { VK_STRUCTURE_TYPE_SUBMIT_INFO, NULL, 0, NULL, NULL, 1, &cb };
    CHECK(vkQueueSubmit(q, 1, &sub, VK_NULL_HANDLE));
    CHECK(vkQueueWaitIdle(q));

    int failures = 0;
    for (int s = 0; s <= 4; s++) {
        const float *border = &out[(s < 4 ? s * 2 : 8) * 4], *inside = &out[(s * 2 + 1) * 4];
        const float *want = expect[s < 4 ? s : 0];
        int ok = 1;
        for (int c = 0; c < 4; c++) {
            if (fabsf(border[c] - want[c]) > 0.01f) ok = 0;
            if (s < 4 && fabsf(inside[c] - 0.5f) > 0.01f) ok = 0;
        }
        printf("%-4s %-24s border %.3f %.3f %.3f %.3f", ok ? "ok" : "FAIL", s < 4 ? names[s] : "custom, in a loop",
               border[0], border[1], border[2], border[3]);
        if (s < 4) printf("  inside %.3f", inside[0]);
        printf("\n");
        failures += !ok;
    }
    {
        float want = native ? 1.0f : 0.0f, border = out[9 * 4], inside = out[10 * 4];
        int ok = fabsf(border - want) < 0.01f && fabsf(inside) < 0.01f;
        printf("%-4s %-24s border %.3f  inside %.3f\n", ok ? "ok" : "FAIL", "depth compare, custom", border, inside);
        failures += !ok;
    }
    printf("kkborder %s: %s\n", argv[2], failures ? "FAILED" : "passed");
    return failures != 0;
}
