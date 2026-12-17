/* Tes kecil PanVK di atas panfrost: isi buffer, clear, compute, segitiga.
 * Driver dibuka lewat antarmuka HAL Android (simbol HMI), tanpa loader. */
#include <dlfcn.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <vulkan/vulkan.h>

#include "comp.spv.h"
#include "frag.spv.h"
#include "vert.spv.h"

struct hw_module;
struct hw_device {
   uint32_t tag, version;
   struct hw_module *module;
#ifdef __LP64__
   uint64_t reserved[12];
#else
   uint32_t reserved[12];
#endif
   int (*close)(struct hw_device *);
};
struct hw_methods {
   int (*open)(const struct hw_module *, const char *, struct hw_device **);
};
struct hw_module {
   uint32_t tag;
   uint16_t api, hal_api;
   const char *id, *name, *author;
   struct hw_methods *methods;
};
struct hwvulkan_device {
   struct hw_device common;
   PFN_vkEnumerateInstanceExtensionProperties EnumerateInstanceExtensionProperties;
   PFN_vkCreateInstance CreateInstance;
   PFN_vkGetInstanceProcAddr GetInstanceProcAddr;
};

#define SIZE 64
static VkInstance inst;
static VkDevice dev;
static VkQueue queue;
static VkPhysicalDeviceMemoryProperties memprops;
static PFN_vkGetInstanceProcAddr gipa;
static int gagal;

#define F(n) PFN_##n n = (PFN_##n)gipa(inst, #n)
#define CEK(x)                                                              \
   do {                                                                     \
      VkResult r_ = (x);                                                    \
      if (r_ != VK_SUCCESS) {                                               \
         printf("GAGAL baris %d: %s -> %d\n", __LINE__, #x, r_);            \
         exit(1);                                                           \
      }                                                                     \
   } while (0)

static void hasil(const char *nama, int ok)
{
   printf("%s: %s\n", nama, ok ? "LOLOS" : "GAGAL");
   if (!ok)
      gagal = 1;
}

static VkDeviceMemory alloc_mem(VkMemoryRequirements req, VkMemoryPropertyFlags want)
{
   F(vkAllocateMemory);
   for (uint32_t i = 0; i < memprops.memoryTypeCount; i++) {
      if ((req.memoryTypeBits & (1u << i)) &&
          (memprops.memoryTypes[i].propertyFlags & want) == want) {
         VkMemoryAllocateInfo ai = {VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, NULL,
                                    req.size, i};
         VkDeviceMemory m;
         CEK(vkAllocateMemory(dev, &ai, NULL, &m));
         return m;
      }
   }
   printf("GAGAL: tipe memori tidak ada\n");
   exit(1);
}

static VkShaderModule shader(const uint32_t *code, size_t size)
{
   F(vkCreateShaderModule);
   VkShaderModuleCreateInfo ci = {VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO,
                                  NULL, 0, size, code};
   VkShaderModule m;
   CEK(vkCreateShaderModule(dev, &ci, NULL, &m));
   return m;
}

static void kirim(VkCommandBuffer cb)
{
   F(vkQueueSubmit);
   F(vkCreateFence);
   F(vkWaitForFences);
   F(vkDestroyFence);
   VkFenceCreateInfo fi = {VK_STRUCTURE_TYPE_FENCE_CREATE_INFO};
   VkFence fence;
   CEK(vkCreateFence(dev, &fi, NULL, &fence));
   VkSubmitInfo si = {VK_STRUCTURE_TYPE_SUBMIT_INFO};
   si.commandBufferCount = 1;
   si.pCommandBuffers = &cb;
   CEK(vkQueueSubmit(queue, 1, &si, fence));
   CEK(vkWaitForFences(dev, 1, &fence, VK_TRUE, 5000000000ull));
   vkDestroyFence(dev, fence, NULL);
}

int main(int argc, char **argv)
{
   setvbuf(stdout, NULL, _IONBF, 0);
   const char *path = argc > 1 ? argv[1] : "./libvulkan_panfrost.so";
   void *lib = dlopen(path, RTLD_NOW);
   if (!lib) {
      printf("GAGAL dlopen: %s\n", dlerror());
      return 1;
   }
   struct hw_module *mod = dlsym(lib, "HMI");
   struct hw_device *hwd = NULL;
   if (!mod || mod->methods->open(mod, "vk0", &hwd)) {
      printf("GAGAL membuka HAL\n");
      return 1;
   }
   struct hwvulkan_device *hal = (struct hwvulkan_device *)hwd;
   gipa = hal->GetInstanceProcAddr;

   VkApplicationInfo app = {VK_STRUCTURE_TYPE_APPLICATION_INFO};
   app.apiVersion = VK_API_VERSION_1_1;
   VkInstanceCreateInfo ici = {VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO};
   ici.pApplicationInfo = &app;
   CEK(hal->CreateInstance(&ici, NULL, &inst));

   F(vkEnumeratePhysicalDevices);
   uint32_t n = 1;
   VkPhysicalDevice pd = VK_NULL_HANDLE;
   VkResult r = vkEnumeratePhysicalDevices(inst, &n, &pd);
   if (r < 0 || n == 0 || !pd) {
      printf("GAGAL: tidak ada GPU (hasil %d, jumlah %u)\n", r, n);
      return 1;
   }
   F(vkGetPhysicalDeviceProperties);
   F(vkGetPhysicalDeviceMemoryProperties);
   VkPhysicalDeviceProperties props;
   vkGetPhysicalDeviceProperties(pd, &props);
   vkGetPhysicalDeviceMemoryProperties(pd, &memprops);
   printf("GPU: %s, Vulkan %u.%u.%u\n", props.deviceName,
          VK_VERSION_MAJOR(props.apiVersion), VK_VERSION_MINOR(props.apiVersion),
          VK_VERSION_PATCH(props.apiVersion));

   F(vkCreateDevice);
   float prio = 1.0f;
   VkDeviceQueueCreateInfo qci = {VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO};
   qci.queueCount = 1;
   qci.pQueuePriorities = &prio;
   VkDeviceCreateInfo dci = {VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO};
   dci.queueCreateInfoCount = 1;
   dci.pQueueCreateInfos = &qci;
   CEK(vkCreateDevice(pd, &dci, NULL, &dev));
   printf("perangkat dibuat\n");

   F(vkGetDeviceQueue);
   vkGetDeviceQueue(dev, 0, 0, &queue);

   /* buffer yang bisa dibaca CPU */
   F(vkCreateBuffer);
   F(vkGetBufferMemoryRequirements);
   F(vkBindBufferMemory);
   F(vkMapMemory);
   VkBufferCreateInfo bci = {VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO};
   bci.size = SIZE * SIZE * 4;
   bci.usage = VK_BUFFER_USAGE_TRANSFER_DST_BIT | VK_BUFFER_USAGE_STORAGE_BUFFER_BIT;
   VkBuffer buf;
   CEK(vkCreateBuffer(dev, &bci, NULL, &buf));
   VkMemoryRequirements req;
   vkGetBufferMemoryRequirements(dev, buf, &req);
   VkDeviceMemory bmem = alloc_mem(req, VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT |
                                        VK_MEMORY_PROPERTY_HOST_COHERENT_BIT);
   CEK(vkBindBufferMemory(dev, buf, bmem, 0));
   uint32_t *px;
   CEK(vkMapMemory(dev, bmem, 0, VK_WHOLE_SIZE, 0, (void **)&px));

   F(vkCreateCommandPool);
   F(vkAllocateCommandBuffers);
   F(vkBeginCommandBuffer);
   F(vkEndCommandBuffer);
   VkCommandPoolCreateInfo cpi = {VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO};
   VkCommandPool pool;
   CEK(vkCreateCommandPool(dev, &cpi, NULL, &pool));
   VkCommandBuffer cb[3];
   VkCommandBufferAllocateInfo cai = {VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO,
                                      NULL, pool, VK_COMMAND_BUFFER_LEVEL_PRIMARY, 3};
   CEK(vkAllocateCommandBuffers(dev, &cai, cb));
   VkCommandBufferBeginInfo cbi = {VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO};

   /* 1. isi buffer */
   F(vkCmdFillBuffer);
   memset(px, 0, SIZE * SIZE * 4);
   CEK(vkBeginCommandBuffer(cb[0], &cbi));
   vkCmdFillBuffer(cb[0], buf, 0, VK_WHOLE_SIZE, 0x12345678);
   CEK(vkEndCommandBuffer(cb[0]));
   kirim(cb[0]);
   hasil("1. isi buffer", px[0] == 0x12345678 && px[SIZE * SIZE - 1] == 0x12345678);

   /* 2. compute shader */
   F(vkCreateDescriptorSetLayout);
   F(vkCreatePipelineLayout);
   F(vkCreateComputePipelines);
   F(vkCreateDescriptorPool);
   F(vkAllocateDescriptorSets);
   F(vkUpdateDescriptorSets);
   F(vkCmdBindPipeline);
   F(vkCmdBindDescriptorSets);
   F(vkCmdDispatch);
   VkDescriptorSetLayoutBinding bind = {0, VK_DESCRIPTOR_TYPE_STORAGE_BUFFER, 1,
                                        VK_SHADER_STAGE_COMPUTE_BIT, NULL};
   VkDescriptorSetLayoutCreateInfo dli = {
      VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO, NULL, 0, 1, &bind};
   VkDescriptorSetLayout dsl;
   CEK(vkCreateDescriptorSetLayout(dev, &dli, NULL, &dsl));
   VkPipelineLayoutCreateInfo pli = {VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO};
   pli.setLayoutCount = 1;
   pli.pSetLayouts = &dsl;
   VkPipelineLayout layout;
   CEK(vkCreatePipelineLayout(dev, &pli, NULL, &layout));
   VkComputePipelineCreateInfo cpci = {VK_STRUCTURE_TYPE_COMPUTE_PIPELINE_CREATE_INFO};
   cpci.stage.sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO;
   cpci.stage.stage = VK_SHADER_STAGE_COMPUTE_BIT;
   cpci.stage.module = shader(comp_spv, sizeof(comp_spv));
   cpci.stage.pName = "main";
   cpci.layout = layout;
   VkPipeline cpipe;
   CEK(vkCreateComputePipelines(dev, VK_NULL_HANDLE, 1, &cpci, NULL, &cpipe));
   VkDescriptorPoolSize ps = {VK_DESCRIPTOR_TYPE_STORAGE_BUFFER, 1};
   VkDescriptorPoolCreateInfo dpi = {VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO,
                                     NULL, 0, 1, 1, &ps};
   VkDescriptorPool dpool;
   CEK(vkCreateDescriptorPool(dev, &dpi, NULL, &dpool));
   VkDescriptorSetAllocateInfo dai = {VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO,
                                      NULL, dpool, 1, &dsl};
   VkDescriptorSet set;
   CEK(vkAllocateDescriptorSets(dev, &dai, &set));
   VkDescriptorBufferInfo dbi = {buf, 0, VK_WHOLE_SIZE};
   VkWriteDescriptorSet w = {VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET, NULL, set, 0, 0,
                             1, VK_DESCRIPTOR_TYPE_STORAGE_BUFFER, NULL, &dbi, NULL};
   vkUpdateDescriptorSets(dev, 1, &w, 0, NULL);
   memset(px, 0, SIZE * SIZE * 4);
   CEK(vkBeginCommandBuffer(cb[1], &cbi));
   vkCmdBindPipeline(cb[1], VK_PIPELINE_BIND_POINT_COMPUTE, cpipe);
   vkCmdBindDescriptorSets(cb[1], VK_PIPELINE_BIND_POINT_COMPUTE, layout, 0, 1, &set, 0, NULL);
   vkCmdDispatch(cb[1], 8, 1, 1);
   CEK(vkEndCommandBuffer(cb[1]));
   kirim(cb[1]);
   int ok = 1;
   for (uint32_t i = 0; i < 64; i++)
      ok &= px[i] == i * 3 + 1;
   hasil("2. compute shader", ok);

   /* 3. segitiga ke image, lalu disalin ke buffer */
   F(vkCreateImage);
   F(vkGetImageMemoryRequirements);
   F(vkBindImageMemory);
   F(vkCreateImageView);
   F(vkCreateRenderPass);
   F(vkCreateFramebuffer);
   F(vkCreateGraphicsPipelines);
   F(vkCmdBeginRenderPass);
   F(vkCmdEndRenderPass);
   F(vkCmdDraw);
   F(vkCmdCopyImageToBuffer);
   F(vkCmdPipelineBarrier);
   VkImageCreateInfo imi = {VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO};
   imi.imageType = VK_IMAGE_TYPE_2D;
   imi.format = VK_FORMAT_R8G8B8A8_UNORM;
   imi.extent = (VkExtent3D){SIZE, SIZE, 1};
   imi.mipLevels = imi.arrayLayers = 1;
   imi.samples = VK_SAMPLE_COUNT_1_BIT;
   imi.usage = VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | VK_IMAGE_USAGE_TRANSFER_SRC_BIT;
   VkImage img;
   CEK(vkCreateImage(dev, &imi, NULL, &img));
   vkGetImageMemoryRequirements(dev, img, &req);
   CEK(vkBindImageMemory(dev, img, alloc_mem(req, 0), 0));
   VkImageViewCreateInfo ivi = {VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO};
   ivi.image = img;
   ivi.viewType = VK_IMAGE_VIEW_TYPE_2D;
   ivi.format = imi.format;
   ivi.subresourceRange = (VkImageSubresourceRange){VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1};
   VkImageView view;
   CEK(vkCreateImageView(dev, &ivi, NULL, &view));
   VkAttachmentDescription att = {0};
   att.format = imi.format;
   att.samples = VK_SAMPLE_COUNT_1_BIT;
   att.loadOp = VK_ATTACHMENT_LOAD_OP_CLEAR;
   att.storeOp = VK_ATTACHMENT_STORE_OP_STORE;
   att.stencilLoadOp = VK_ATTACHMENT_LOAD_OP_DONT_CARE;
   att.stencilStoreOp = VK_ATTACHMENT_STORE_OP_DONT_CARE;
   att.finalLayout = VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL;
   VkAttachmentReference ref = {0, VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL};
   VkSubpassDescription sub = {0};
   sub.colorAttachmentCount = 1;
   sub.pColorAttachments = &ref;
   VkRenderPassCreateInfo rpi = {VK_STRUCTURE_TYPE_RENDER_PASS_CREATE_INFO};
   rpi.attachmentCount = 1;
   rpi.pAttachments = &att;
   rpi.subpassCount = 1;
   rpi.pSubpasses = &sub;
   VkRenderPass rp;
   CEK(vkCreateRenderPass(dev, &rpi, NULL, &rp));
   VkFramebufferCreateInfo fbi = {VK_STRUCTURE_TYPE_FRAMEBUFFER_CREATE_INFO, NULL, 0,
                                  rp, 1, &view, SIZE, SIZE, 1};
   VkFramebuffer fb;
   CEK(vkCreateFramebuffer(dev, &fbi, NULL, &fb));

   VkPipelineShaderStageCreateInfo st[2] = {
      {VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, NULL, 0,
       VK_SHADER_STAGE_VERTEX_BIT, shader(vert_spv, sizeof(vert_spv)), "main", NULL},
      {VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, NULL, 0,
       VK_SHADER_STAGE_FRAGMENT_BIT, shader(frag_spv, sizeof(frag_spv)), "main", NULL}};
   VkPipelineVertexInputStateCreateInfo vi = {
      VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO};
   VkPipelineInputAssemblyStateCreateInfo ia = {
      VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO};
   ia.topology = VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST;
   VkViewport vp = {0, 0, SIZE, SIZE, 0, 1};
   VkRect2D sc = {{0, 0}, {SIZE, SIZE}};
   VkPipelineViewportStateCreateInfo vps = {
      VK_STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO, NULL, 0, 1, &vp, 1, &sc};
   VkPipelineRasterizationStateCreateInfo rs = {
      VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO};
   rs.lineWidth = 1;
   VkPipelineMultisampleStateCreateInfo ms = {
      VK_STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO};
   ms.rasterizationSamples = VK_SAMPLE_COUNT_1_BIT;
   VkPipelineColorBlendAttachmentState cba = {0};
   cba.colorWriteMask = 0xf;
   VkPipelineColorBlendStateCreateInfo cbs = {
      VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO};
   cbs.attachmentCount = 1;
   cbs.pAttachments = &cba;
   VkGraphicsPipelineCreateInfo gp = {VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO};
   gp.stageCount = 2;
   gp.pStages = st;
   gp.pVertexInputState = &vi;
   gp.pInputAssemblyState = &ia;
   gp.pViewportState = &vps;
   gp.pRasterizationState = &rs;
   gp.pMultisampleState = &ms;
   gp.pColorBlendState = &cbs;
   gp.layout = layout;
   gp.renderPass = rp;
   VkPipeline gpipe;
   CEK(vkCreateGraphicsPipelines(dev, VK_NULL_HANDLE, 1, &gp, NULL, &gpipe));

   VkClearValue clear = {.color = {.float32 = {0, 0, 1, 1}}};
   VkRenderPassBeginInfo rbi = {VK_STRUCTURE_TYPE_RENDER_PASS_BEGIN_INFO, NULL, rp, fb,
                                sc, 1, &clear};
   CEK(vkBeginCommandBuffer(cb[2], &cbi));
   vkCmdBeginRenderPass(cb[2], &rbi, VK_SUBPASS_CONTENTS_INLINE);
   vkCmdBindPipeline(cb[2], VK_PIPELINE_BIND_POINT_GRAPHICS, gpipe);
   vkCmdDraw(cb[2], 3, 1, 0, 0);
   vkCmdEndRenderPass(cb[2]);
   VkMemoryBarrier mb = {VK_STRUCTURE_TYPE_MEMORY_BARRIER, NULL,
                         VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT, VK_ACCESS_TRANSFER_READ_BIT};
   vkCmdPipelineBarrier(cb[2], VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT,
                        VK_PIPELINE_STAGE_TRANSFER_BIT, 0, 1, &mb, 0, NULL, 0, NULL);
   VkBufferImageCopy copy = {0};
   copy.imageSubresource = (VkImageSubresourceLayers){VK_IMAGE_ASPECT_COLOR_BIT, 0, 0, 1};
   copy.imageExtent = imi.extent;
   vkCmdCopyImageToBuffer(cb[2], img, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, buf, 1, &copy);
   CEK(vkEndCommandBuffer(cb[2]));
   /* dua kali: kiriman kedua menguji pemakaian ulang command buffer */
   for (int ulang = 0; ulang < 2; ulang++) {
      memset(px, 0, SIZE * SIZE * 4);
      kirim(cb[2]);
      uint32_t dalam = px[8 * SIZE + 8], luar = px[56 * SIZE + 56];
      printf("   piksel dalam %08x, luar %08x\n", dalam, luar);
      hasil(ulang ? "4. segitiga diulang" : "3. segitiga",
            dalam == 0xff0000ff && luar == 0xffff0000);
   }

   F(vkDeviceWaitIdle);
   CEK(vkDeviceWaitIdle(dev));
   printf("%s\n", gagal ? "ADA YANG GAGAL" : "SEMUA LOLOS");
   return gagal;
}
