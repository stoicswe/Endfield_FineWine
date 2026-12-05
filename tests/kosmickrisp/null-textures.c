/* KosmicKrisp null descriptors (VK_EXT_robustness2 nullDescriptor), FineWine patch 0047: a
 * compute shader samples, fetches and sizes through null descriptors of every stand-in texture
 * type (float 2D, int 2D array, uint 3D, cube, cube array, depth 2D and 2D array compares) beside
 * real ones, and checks that null gives zero and real gives the texture. Run it twice: as is
 * (the stand-in textures, no branches) and with FW_KK_NULL_TEXTURES=0 (the branch per sample);
 * with MESA_KK_DEBUG=msl the first shows "sampler_table.handles[40..]" in the MSL.
 *   glslangValidator -V --target-env vulkan1.3 --vn spv_null -o null_textures_comp.h null-textures.comp
 *   clang -O1 -I<Vulkan headers> -o kknull null-textures.c
 *   FW_KK_DISK_CACHE=0 ./kknull <driver dylib>          prints "kknull: passed"
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include <dlfcn.h>
#define VK_NO_PROTOTYPES
#include <vulkan/vulkan.h>
#include "null_textures_comp.h"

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
    X(vkQueueWaitIdle) X(vkCmdBindPipeline) X(vkCmdPipelineBarrier) X(vkCmdClearColorImage) X(vkCmdClearDepthStencilImage) \
    X(vkCmdDispatch) X(vkCreateDescriptorSetLayout) X(vkCreateDescriptorPool) X(vkAllocateDescriptorSets) \
    X(vkUpdateDescriptorSets) X(vkCmdBindDescriptorSets)
DEVICE_FUNCS(DFN)

static VkPhysicalDeviceMemoryProperties mem_props;
static uint32_t mem_type(uint32_t bits, VkMemoryPropertyFlags want)
{
    for (uint32_t i = 0; i < mem_props.memoryTypeCount; i++)
        if ((bits & (1u << i)) && (mem_props.memoryTypes[i].propertyFlags & want) == want) return i;
    printf("no memory type\n"); exit(1);
}

static VkImageView image(VkFormat format, VkImageAspectFlags aspect, VkImage *out)
{
    VkImageCreateInfo ii = { VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO, NULL, 0, VK_IMAGE_TYPE_2D, format, { 4, 4, 1 }, 1, 1,
                             VK_SAMPLE_COUNT_1_BIT, VK_IMAGE_TILING_OPTIMAL, VK_IMAGE_USAGE_SAMPLED_BIT | VK_IMAGE_USAGE_TRANSFER_DST_BIT };
    CHECK(vkCreateImage(dev, &ii, NULL, out));
    VkMemoryRequirements mr; vkGetImageMemoryRequirements(dev, *out, &mr);
    VkMemoryAllocateInfo ai = { VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, NULL, mr.size, mem_type(mr.memoryTypeBits, 0) };
    VkDeviceMemory m; CHECK(vkAllocateMemory(dev, &ai, NULL, &m)); CHECK(vkBindImageMemory(dev, *out, m, 0));
    VkImageViewCreateInfo vi = { VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO, NULL, 0, *out, VK_IMAGE_VIEW_TYPE_2D, format, {0}, { aspect, 0, 1, 0, 1 } };
    VkImageView v; CHECK(vkCreateImageView(dev, &vi, NULL, &v)); return v;
}

static VkSampler sampler(VkBool32 compare, VkSamplerAddressMode mode)
{
    VkSamplerCreateInfo si = { VK_STRUCTURE_TYPE_SAMPLER_CREATE_INFO };
    si.magFilter = si.minFilter = VK_FILTER_NEAREST;
    si.addressModeU = si.addressModeV = si.addressModeW = mode;
    si.borderColor = VK_BORDER_COLOR_FLOAT_OPAQUE_WHITE;
    si.compareEnable = compare; si.compareOp = VK_COMPARE_OP_LESS;
    si.maxLod = 1.0f;
    VkSampler s; CHECK(vkCreateSampler(dev, &si, NULL, &s)); return s;
}

static void barrier(VkCommandBuffer cb, VkImage img, VkImageAspectFlags aspect, VkImageLayout from, VkImageLayout to,
                    VkAccessFlags src, VkAccessFlags dst, VkPipelineStageFlags ss, VkPipelineStageFlags ds)
{
    VkImageMemoryBarrier b = { VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER, NULL, src, dst, from, to, VK_QUEUE_FAMILY_IGNORED,
                               VK_QUEUE_FAMILY_IGNORED, img, { aspect, 0, 1, 0, 1 } };
    vkCmdPipelineBarrier(cb, ss, ds, 0, 0, NULL, 0, NULL, 1, &b);
}

int main(int argc, char **argv)
{
    if (argc < 2) { printf("usage: kknull <driver>\n"); return 2; }
    void *lib = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
    if (!lib) { printf("dlopen failed: %s\n", dlerror()); return 1; }
    gipa = (gipa_t)dlsym(lib, "vk_icdGetInstanceProcAddr");
    VkResult (*negotiate)(uint32_t *) = dlsym(lib, "vk_icdNegotiateLoaderICDInterfaceVersion");
    if (negotiate) { uint32_t v = 7; negotiate(&v); }
    PFN_vkCreateInstance ci = (PFN_vkCreateInstance)gipa(NULL, "vkCreateInstance");
    VkApplicationInfo app = { VK_STRUCTURE_TYPE_APPLICATION_INFO, NULL, "kknull", 1, "kknull", 1, VK_API_VERSION_1_3 };
    VkInstanceCreateInfo ici = { VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO, NULL, 0, &app };
    CHECK(ci(&ici, NULL, &inst));
    I(vkEnumeratePhysicalDevices) I(vkGetPhysicalDeviceMemoryProperties) I(vkCreateDevice) I(vkGetDeviceProcAddr)
    gdpa = vkGetDeviceProcAddr;
    uint32_t pc = 1; VkPhysicalDevice pd;
    if (vkEnumeratePhysicalDevices(inst, &pc, &pd) < 0 || !pc) { printf("no physical device\n"); return 1; }
    vkGetPhysicalDeviceMemoryProperties(pd, &mem_props);

    float prio = 1.0f;
    VkDeviceQueueCreateInfo qci = { VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO, NULL, 0, 0, 1, &prio };
    VkPhysicalDeviceRobustness2FeaturesEXT rb = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_ROBUSTNESS_2_FEATURES_EXT };
    rb.nullDescriptor = VK_TRUE;
    VkPhysicalDeviceFeatures2 f2 = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2, &rb };
    f2.features.imageCubeArray = VK_TRUE;
    const char *ext = VK_EXT_ROBUSTNESS_2_EXTENSION_NAME;
    VkDeviceCreateInfo dci = { VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO, &f2, 0, 1, &qci, 0, NULL, 1, &ext };
    CHECK(vkCreateDevice(pd, &dci, NULL, &dev));
    DEVICE_FUNCS(DLOAD)
    VkQueue q; vkGetDeviceQueue(dev, 0, 0, &q);

    VkImage cimg, dimg;
    VkImageView cview = image(VK_FORMAT_R8G8B8A8_UNORM, VK_IMAGE_ASPECT_COLOR_BIT, &cimg);
    VkImageView dview = image(VK_FORMAT_D32_SFLOAT, VK_IMAGE_ASPECT_DEPTH_BIT, &dimg);

    VkBufferCreateInfo bi = { VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO, NULL, 0, 16 * 10, VK_BUFFER_USAGE_STORAGE_BUFFER_BIT };
    VkBuffer buf; CHECK(vkCreateBuffer(dev, &bi, NULL, &buf));
    VkMemoryRequirements mr; vkGetBufferMemoryRequirements(dev, buf, &mr);
    VkMemoryAllocateInfo ai = { VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, NULL, mr.size,
        mem_type(mr.memoryTypeBits, VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT) };
    VkDeviceMemory bm; CHECK(vkAllocateMemory(dev, &ai, NULL, &bm)); CHECK(vkBindBufferMemory(dev, buf, bm, 0));
    float *out; CHECK(vkMapMemory(dev, bm, 0, VK_WHOLE_SIZE, 0, (void **)&out));
    for (int i = 0; i < 40; i++) out[i] = -9.0f;

    VkSampler plain = sampler(VK_FALSE, VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE);
    VkSampler white = sampler(VK_FALSE, VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_BORDER);
    VkSampler cmp = sampler(VK_TRUE, VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE);

    VkDescriptorSetLayoutBinding b[8];
    static const uint32_t counts[8] = { 2, 1, 1, 1, 1, 2, 1, 1 };
    for (uint32_t i = 0; i < 8; i++)
        b[i] = (VkDescriptorSetLayoutBinding){ i, i == 7 ? VK_DESCRIPTOR_TYPE_STORAGE_BUFFER : VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER,
                                              counts[i], VK_SHADER_STAGE_COMPUTE_BIT };
    VkDescriptorSetLayoutCreateInfo dli = { VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO, NULL, 0, 8, b };
    VkDescriptorSetLayout dsl; CHECK(vkCreateDescriptorSetLayout(dev, &dli, NULL, &dsl));
    VkDescriptorPoolSize ps[2] = { { VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER, 9 }, { VK_DESCRIPTOR_TYPE_STORAGE_BUFFER, 1 } };
    VkDescriptorPoolCreateInfo dpi = { VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO, NULL, 0, 1, 2, ps };
    VkDescriptorPool pool; CHECK(vkCreateDescriptorPool(dev, &dpi, NULL, &pool));
    VkDescriptorSetAllocateInfo dsai = { VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO, NULL, pool, 1, &dsl };
    VkDescriptorSet set; CHECK(vkAllocateDescriptorSets(dev, &dsai, &set));
    const VkImageLayout ro = VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL;
    VkDescriptorImageInfo f2d[2] = { { plain, cview, ro }, { white, VK_NULL_HANDLE, ro } };
    VkDescriptorImageInfo null_plain = { plain, VK_NULL_HANDLE, ro };
    VkDescriptorImageInfo d2d[2] = { { cmp, dview, ro }, { cmp, VK_NULL_HANDLE, ro } };
    VkDescriptorImageInfo null_cmp = { cmp, VK_NULL_HANDLE, ro };
    VkDescriptorBufferInfo dbi = { buf, 0, VK_WHOLE_SIZE };
    VkWriteDescriptorSet w[8];
    const VkDescriptorImageInfo *infos[7] = { f2d, &null_plain, &null_plain, &null_plain, &null_plain, d2d, &null_cmp };
    for (uint32_t i = 0; i < 7; i++)
        w[i] = (VkWriteDescriptorSet){ VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET, NULL, set, i, 0, counts[i],
                                       VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER, infos[i] };
    w[7] = (VkWriteDescriptorSet){ VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET, NULL, set, 7, 0, 1, VK_DESCRIPTOR_TYPE_STORAGE_BUFFER, NULL, &dbi };
    vkUpdateDescriptorSets(dev, 8, w, 0, NULL);

    VkShaderModuleCreateInfo smi = { VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO, NULL, 0, sizeof(spv_null), spv_null };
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
    const VkPipelineStageFlags top = VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT, xfer = VK_PIPELINE_STAGE_TRANSFER_BIT,
                               comp = VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT;
    barrier(cb, cimg, VK_IMAGE_ASPECT_COLOR_BIT, VK_IMAGE_LAYOUT_UNDEFINED, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, 0, VK_ACCESS_TRANSFER_WRITE_BIT, top, xfer);
    barrier(cb, dimg, VK_IMAGE_ASPECT_DEPTH_BIT, VK_IMAGE_LAYOUT_UNDEFINED, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, 0, VK_ACCESS_TRANSFER_WRITE_BIT, top, xfer);
    VkClearColorValue grey = { .float32 = { 0.5f, 0.5f, 0.5f, 0.5f } };
    VkImageSubresourceRange crange = { VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1 }, drange = { VK_IMAGE_ASPECT_DEPTH_BIT, 0, 1, 0, 1 };
    vkCmdClearColorImage(cb, cimg, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, &grey, 1, &crange);
    VkClearDepthStencilValue half = { 0.5f, 0 };
    vkCmdClearDepthStencilImage(cb, dimg, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, &half, 1, &drange);
    barrier(cb, cimg, VK_IMAGE_ASPECT_COLOR_BIT, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, ro, VK_ACCESS_TRANSFER_WRITE_BIT, VK_ACCESS_SHADER_READ_BIT, xfer, comp);
    barrier(cb, dimg, VK_IMAGE_ASPECT_DEPTH_BIT, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, ro, VK_ACCESS_TRANSFER_WRITE_BIT, VK_ACCESS_SHADER_READ_BIT, xfer, comp);
    vkCmdBindPipeline(cb, VK_PIPELINE_BIND_POINT_COMPUTE, pipe);
    vkCmdBindDescriptorSets(cb, VK_PIPELINE_BIND_POINT_COMPUTE, pl, 0, 1, &set, 0, NULL);
    vkCmdDispatch(cb, 1, 1, 1);
    VkMemoryBarrier mb = { VK_STRUCTURE_TYPE_MEMORY_BARRIER, NULL, VK_ACCESS_SHADER_WRITE_BIT, VK_ACCESS_HOST_READ_BIT };
    vkCmdPipelineBarrier(cb, comp, VK_PIPELINE_STAGE_HOST_BIT, 0, 1, &mb, 0, NULL, 0, NULL);
    CHECK(vkEndCommandBuffer(cb));
    VkSubmitInfo sub = { VK_STRUCTURE_TYPE_SUBMIT_INFO, NULL, 0, NULL, NULL, 1, &cb };
    CHECK(vkQueueSubmit(q, 1, &sub, VK_NULL_HANDLE));
    CHECK(vkQueueWaitIdle(q));

    static const char *names[10] = { "real float 2D", "null float 2D", "null fetch", "null size, real size",
        "null int 2D array", "null uint 3D", "null cube", "null cube array", "compares real, null, null array",
        "null, white border" };
    static const float want[10][4] = { { 0.5f, 0.5f, 0.5f, 0.5f }, { 0 }, { 0 }, { 0, 0, 4, 4 }, { 0 }, { 0 }, { 0 }, { 0 },
                                        { 1, 0, 0, 7 }, { 0 } };
    int failures = 0;
    for (int i = 0; i < 10; i++) {
        int ok = 1;
        for (int c = 0; c < 4; c++) if (fabsf(out[i * 4 + c] - want[i][c]) > 0.01f) ok = 0;
        printf("%-4s %-34s %.3f %.3f %.3f %.3f\n", ok ? "ok" : "FAIL", names[i], out[i * 4], out[i * 4 + 1], out[i * 4 + 2], out[i * 4 + 3]);
        failures += !ok;
    }
    printf("kknull: %s\n", failures ? "FAILED" : "passed");
    return failures != 0;
}
