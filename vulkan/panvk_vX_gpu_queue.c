/*
 * Copyright © 2021 Collabora Ltd.
 * SPDX-License-Identifier: MIT
 *
 * Job Manager queue submitting through the panfrost DRM driver
 * (DRM_IOCTL_PANFROST_SUBMIT + DRM syncobjs). Modelled on upstream PanVK's JM
 * queue, plus the v9 (Valhall JM) re-issue fixup from the mesa-mobile fork.
 * It replaces the fork's kbase-only queue.
 */

#include <errno.h>
#include <stdint.h>
#include <string.h>
#include <unistd.h>

#include "genxml/gen_macros.h"

#include "decode.h"

#include "panvk_cmd_buffer.h"
#include "panvk_device.h"
#include "panvk_entrypoints.h"
#include "panvk_event.h"
#include "panvk_image.h"
#include "panvk_image_view.h"
#include "panvk_instance.h"
#include "panvk_physical_device.h"
#include "panvk_priv_bo.h"
#include "panvk_queue.h"

#include "vk_drm_syncobj.h"
#include "vk_framebuffer.h"
#include "vk_log.h"

#include "kmod/pan_kmod.h"

#include "drm-uapi/panfrost_drm.h"

static VkResult
panvk_submit_jc(struct panvk_device *dev, uint64_t jc, uint32_t requirements,
                uint32_t *bos, unsigned nr_bos, uint32_t *in_syncs,
                unsigned nr_in_syncs, uint32_t out_sync)
{
   struct drm_panfrost_submit submit = {
      .jc = jc,
      .in_syncs = (uintptr_t)in_syncs,
      .in_sync_count = nr_in_syncs,
      .out_sync = out_sync,
      .bo_handles = (uintptr_t)bos,
      .bo_handle_count = nr_bos,
      .requirements = requirements,
   };

   if (pan_kmod_ioctl(dev->drm_fd, DRM_IOCTL_PANFROST_SUBMIT, &submit))
      return vk_device_set_lost(&dev->vk, "PANFROST_SUBMIT failed: %m");

   return VK_SUCCESS;
}

static VkResult
panvk_wait_syncobjs(struct panvk_device *dev, uint32_t *handles, unsigned count)
{
   struct drm_syncobj_wait wait = {
      .handles = (uintptr_t)handles,
      .count_handles = count,
      .timeout_nsec = INT64_MAX,
      .flags = DRM_SYNCOBJ_WAIT_FLAGS_WAIT_ALL,
   };

   if (pan_kmod_ioctl(dev->drm_fd, DRM_IOCTL_SYNCOBJ_WAIT, &wait))
      return vk_device_set_lost(&dev->vk, "SYNCOBJ_WAIT failed: %m");

   return VK_SUCCESS;
}

/* A batch that already ran has job headers written back by the GPU: clear
 * them before the batch is handed to the GPU again. */
static void
panvk_reset_batch(struct panvk_cmd_buffer *cmdbuf, struct panvk_batch *batch)
{
   util_dynarray_foreach(&batch->jobs, void *, job) {
      memset((*job), 0, 4 * 4);
   }

#if PAN_ARCH == 9
   util_dynarray_foreach(&batch->vertex_jobs, void *, job) {
      uint32_t *va = (uint32_t *)((uint8_t *)(*job) +
                                  pan_section_offset(MALLOC_VERTEX_JOB,
                                                     DRAW)) + 2;
      va[0] = 1;
      va[1] = 0;
      va[2] = 0;
   }
#endif

   if (batch->tiler.ctx_descs.cpu) {
      memcpy(batch->tiler.heap_desc.cpu, &batch->tiler.heap_templ,
             sizeof(batch->tiler.heap_templ));

      struct mali_tiler_context_packed *ctxs = batch->tiler.ctx_descs.cpu;

      for (uint32_t i = 0; i < batch->fb.layer_count; i++)
         memcpy(&ctxs[i], &batch->tiler.ctx_templ, sizeof(*ctxs));
   }

   /* BO <-> job relationship is not tracked, flush the whole desc pool. */
   panvk_pool_flush_maps(&cmdbuf->desc_pool);
}

static VkResult
panvk_queue_submit_batch(struct panvk_gpu_queue *queue,
                         struct panvk_cmd_buffer *cmdbuf,
                         struct panvk_batch *batch, uint32_t *bos,
                         unsigned nr_bos, uint32_t *in_syncs,
                         unsigned nr_in_syncs, bool *submitted)
{
   struct panvk_device *dev = to_panvk_device(queue->vk.base.device);
   VkResult result;

   if (batch->issued)
      panvk_reset_batch(cmdbuf, batch);

   if (pan_kmod_flush_bo_map_syncs(dev->kmod.dev))
      return vk_device_set_lost(&dev->vk, "cache sync before submit failed");

   if (batch->vtc_jc.first_job) {
      result = panvk_submit_jc(dev, batch->vtc_jc.first_job, 0, bos, nr_bos,
                               in_syncs, nr_in_syncs, queue->sync);
      if (result != VK_SUCCESS)
         return result;
      *submitted = true;
   }

   if (batch->frag_jc.first_job) {
      /* After a vertex/tiler chain, the fragment job only waits for it. */
      if (batch->vtc_jc.first_job) {
         in_syncs = &queue->sync;
         nr_in_syncs = 1;
      }

      result = panvk_submit_jc(dev, batch->frag_jc.first_job,
                               PANFROST_JD_REQ_FS, bos, nr_bos, in_syncs,
                               nr_in_syncs, queue->sync);
      if (result != VK_SUCCESS)
         return result;
      *submitted = true;
   }

   batch->issued = true;
   return VK_SUCCESS;
}

static VkResult
panvk_queue_transfer_sync(struct panvk_gpu_queue *queue, uint32_t syncobj)
{
   struct panvk_device *dev = to_panvk_device(queue->vk.base.device);

   struct drm_syncobj_handle handle = {
      .handle = queue->sync,
      .flags = DRM_SYNCOBJ_HANDLE_TO_FD_FLAGS_EXPORT_SYNC_FILE,
      .fd = -1,
   };

   if (pan_kmod_ioctl(dev->drm_fd, DRM_IOCTL_SYNCOBJ_HANDLE_TO_FD, &handle))
      return vk_device_set_lost(&dev->vk, "sync export failed: %m");

   handle.handle = syncobj;
   int ret =
      pan_kmod_ioctl(dev->drm_fd, DRM_IOCTL_SYNCOBJ_FD_TO_HANDLE, &handle);
   close(handle.fd);

   if (ret)
      return vk_device_set_lost(&dev->vk, "sync import failed: %m");

   return VK_SUCCESS;
}

static void
panvk_add_wait_event_syncobjs(struct panvk_batch *batch, uint32_t *in_syncs,
                              unsigned *nr_in_syncs)
{
   util_dynarray_foreach(&batch->event_ops, struct panvk_cmd_event_op, op) {
      if (op->type == PANVK_EVENT_OP_WAIT)
         in_syncs[(*nr_in_syncs)++] = op->event->syncobj;
   }
}

static VkResult
panvk_signal_event_syncobjs(struct panvk_gpu_queue *queue,
                            struct panvk_batch *batch)
{
   struct panvk_device *dev = to_panvk_device(queue->vk.base.device);

   util_dynarray_foreach(&batch->event_ops, struct panvk_cmd_event_op, op) {
      switch (op->type) {
      case PANVK_EVENT_OP_SET: {
         VkResult result = panvk_queue_transfer_sync(queue, op->event->syncobj);
         if (result != VK_SUCCESS)
            return result;
         break;
      }
      case PANVK_EVENT_OP_RESET: {
         struct drm_syncobj_array objs = {
            .handles = (uint64_t)(uintptr_t)&op->event->syncobj,
            .count_handles = 1};

         if (pan_kmod_ioctl(dev->drm_fd, DRM_IOCTL_SYNCOBJ_RESET, &objs))
            return vk_device_set_lost(&dev->vk, "event reset failed: %m");
         break;
      }
      case PANVK_EVENT_OP_WAIT:
         break;
      default:
         UNREACHABLE("bad panvk_cmd_event_op type\n");
      }
   }

   return VK_SUCCESS;
}

VkResult
panvk_per_arch(gpu_queue_submit)(struct vk_queue *vk_queue,
                                 struct vk_queue_submit *submit)
{
   struct panvk_gpu_queue *queue =
      container_of(vk_queue, struct panvk_gpu_queue, vk);
   struct panvk_device *dev = to_panvk_device(queue->vk.base.device);
   VkResult result;
   bool submitted = false;

   unsigned nr_semaphores = submit->wait_count + 1;
   uint32_t semaphores[nr_semaphores];

   semaphores[0] = queue->sync;
   for (unsigned i = 0; i < submit->wait_count; i++) {
      struct vk_drm_syncobj *syncobj =
         vk_sync_as_drm_syncobj(submit->waits[i].sync);
      assert(syncobj);
      semaphores[i + 1] = syncobj->syncobj;
   }

   for (uint32_t j = 0; j < submit->command_buffer_count; ++j) {
      struct panvk_cmd_buffer *cmdbuf =
         container_of(submit->command_buffers[j], struct panvk_cmd_buffer, vk);

      list_for_each_entry(struct panvk_batch, batch, &cmdbuf->batches, node) {
         unsigned nr_bos = panvk_pool_num_bos(&cmdbuf->desc_pool) +
                           panvk_pool_num_bos(&cmdbuf->varying_pool) +
                           panvk_pool_num_bos(&cmdbuf->tls_pool) +
                           batch->fb.bo_count + (batch->blit.src ? 1 : 0) +
                           (batch->blit.dst ? 1 : 0) +
                           (batch->vtc_jc.first_tiler ? 1 : 0) + 1;
         unsigned bo_idx = 0;
         uint32_t bos[nr_bos];

         panvk_pool_get_bo_handles(&cmdbuf->desc_pool, &bos[bo_idx]);
         bo_idx += panvk_pool_num_bos(&cmdbuf->desc_pool);

         panvk_pool_get_bo_handles(&cmdbuf->varying_pool, &bos[bo_idx]);
         bo_idx += panvk_pool_num_bos(&cmdbuf->varying_pool);

         panvk_pool_get_bo_handles(&cmdbuf->tls_pool, &bos[bo_idx]);
         bo_idx += panvk_pool_num_bos(&cmdbuf->tls_pool);

         for (unsigned i = 0; i < batch->fb.bo_count; i++)
            bos[bo_idx++] = pan_kmod_bo_handle(batch->fb.bos[i]);

         if (batch->blit.src)
            bos[bo_idx++] = pan_kmod_bo_handle(batch->blit.src);

         if (batch->blit.dst)
            bos[bo_idx++] = pan_kmod_bo_handle(batch->blit.dst);

         if (batch->vtc_jc.first_tiler)
            bos[bo_idx++] = pan_kmod_bo_handle(dev->tiler_heap->bo);

         bos[bo_idx++] = pan_kmod_bo_handle(dev->sample_positions->bo);
         assert(bo_idx == nr_bos);

         /* Merge identical BO entries. */
         for (unsigned x = 0; x < nr_bos; x++) {
            for (unsigned y = x + 1; y < nr_bos;) {
               if (bos[x] == bos[y])
                  bos[y] = bos[--nr_bos];
               else
                  y++;
            }
         }

         unsigned max_events = util_dynarray_num_elements(
            &batch->event_ops, struct panvk_cmd_event_op);
         uint32_t in_syncs[nr_semaphores + max_events];
         unsigned nr_in_syncs = nr_semaphores;
         memcpy(in_syncs, semaphores, nr_semaphores * sizeof(*in_syncs));
         panvk_add_wait_event_syncobjs(batch, in_syncs, &nr_in_syncs);

         result = panvk_queue_submit_batch(queue, cmdbuf, batch, bos, nr_bos,
                                           in_syncs, nr_in_syncs, &submitted);
         if (result != VK_SUCCESS)
            return result;

         result = panvk_signal_event_syncobjs(queue, batch);
         if (result != VK_SUCCESS)
            return result;
      }
   }

   /* Nothing reached the GPU (empty submit, e.g. Android present): the waits
    * were not attached to any job, so honour them on the CPU. */
   if (!submitted && submit->wait_count) {
      result = panvk_wait_syncobjs(dev, semaphores, nr_semaphores);
      if (result != VK_SUCCESS)
         return result;
   }

   for (unsigned i = 0; i < submit->signal_count; i++) {
      struct vk_drm_syncobj *syncobj =
         vk_sync_as_drm_syncobj(submit->signals[i].sync);
      assert(syncobj);
      result = panvk_queue_transfer_sync(queue, syncobj->syncobj);
      if (result != VK_SUCCESS)
         return result;
   }

   return VK_SUCCESS;
}

VkResult
panvk_per_arch(create_gpu_queue)(struct panvk_device *device,
                                 const VkDeviceQueueCreateInfo *create_info,
                                 uint32_t queue_idx,
                                 struct vk_queue **out_queue)
{
   struct panvk_gpu_queue *queue =
      vk_zalloc(&device->vk.alloc, sizeof(*queue), 8,
                VK_SYSTEM_ALLOCATION_SCOPE_DEVICE);
   if (!queue)
      return panvk_error(device, VK_ERROR_OUT_OF_HOST_MEMORY);

   VkResult result =
      vk_queue_init(&queue->vk, &device->vk, create_info, queue_idx);
   if (result != VK_SUCCESS)
      goto err_free_queue;

   struct drm_syncobj_create create = {
      .flags = DRM_SYNCOBJ_CREATE_SIGNALED,
   };
   if (pan_kmod_ioctl(device->drm_fd, DRM_IOCTL_SYNCOBJ_CREATE, &create)) {
      result = panvk_error(device, VK_ERROR_OUT_OF_HOST_MEMORY);
      goto err_finish_queue;
   }

   queue->sync = create.handle;
   queue->vk.driver_submit = panvk_per_arch(gpu_queue_submit);
   *out_queue = &queue->vk;
   return VK_SUCCESS;

err_finish_queue:
   vk_queue_finish(&queue->vk);

err_free_queue:
   vk_free(&device->vk.alloc, queue);
   return result;
}

void
panvk_per_arch(destroy_gpu_queue)(struct vk_queue *vk_queue)
{
   struct panvk_gpu_queue *queue =
      container_of(vk_queue, struct panvk_gpu_queue, vk);
   struct panvk_device *dev = to_panvk_device(vk_queue->base.device);

   struct drm_syncobj_destroy destroy = {.handle = queue->sync};
   vk_queue_finish(&queue->vk);
   pan_kmod_ioctl(dev->drm_fd, DRM_IOCTL_SYNCOBJ_DESTROY, &destroy);
   vk_free(&dev->vk.alloc, queue);
}

VkResult
panvk_per_arch(gpu_queue_check_status)(struct vk_queue *vk_queue)
{
   return VK_SUCCESS;
}
