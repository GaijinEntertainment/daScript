options gen2
options _comment_hygiene = true
options indenting = 4

require dastest/testing_boost public
require _scene_helpers
require vulkan
require vulkan/vulkan_boost public
require _compute_shaders
require vulkan/vulkan_reflect
require vulkan/vulkan_commands public
require spirv/spirv_shader public
require spirv/spirv_builtins public
require spirv/spirv_reflect public
require math

[test(description = "a compute shader run through the boost helpers squares all 256 elements", timeout = 1200)]
def test_compute(t : T?) {
    let n = 256
    var values <- run_compute(n)
    var wrong = 0
    for (i in range(n)) {
        if (values[i] != uint(i * i)) {
            wrong++
        }
    }
    t |> success(wrong == 0, "compute shader squared all {n} elements (out[i] == i*i)")
    t |> equal(values[255], 65025u)        // 255*255
    delete values
}

[test(description = "batch-created descriptor sets, command buffers and compute pipelines are all used by a real dispatch", timeout = 1200)]
def test_batch_creators(t : T?) {   // nolint:STYLE038 - flat test cell
    if (volkInitialize() != 0) {
        t |> failure("no Vulkan loader")
        return
    }
    let n = 256
    var inscope instance <- create_instance("dasVulkan test", make_api_version(1u, 3u, 0u))
    volkLoadInstance(boost_value_to_vk(instance))
    let phys = select_physical_device(instance)
    let gfx = select_graphics_queue_family(phys)
    var inscope device <- create_device(phys, gfx)
    volkLoadDevice(boost_value_to_vk(device))
    let dev = boost_value_to_vk(device)
    let queue = get_device_queue(device, gfx, 0u)

    // storage buffer for out[i] = i*i
    let buf_size = uint64(n * 4)
    var bci : BufferCreateInfo
    bci.size = buf_size
    bci.usage.storage_buffer = true
    var inscope buffer <- create_buffer(device, bci)
    var req : VkMemoryRequirements
    vkGetBufferMemoryRequirements(dev, boost_value_to_vk(buffer), req)
    var want : VkMemoryPropertyFlags
    want.host_visible = true
    want.host_coherent = true
    let mai = MemoryAllocateInfo(allocationSize = req.size,
        memoryTypeIndex = find_memory_type(phys, req.memoryTypeBits, want))
    var inscope memory <- allocate_memory(device, mai)
    vk_check(vkBindBufferMemory(dev, boost_value_to_vk(buffer), boost_value_to_vk(memory), 0ul), null)

    var dslci : DescriptorSetLayoutCreateInfo
    var b0 = DescriptorSetLayoutBinding(binding = 0u,
        descriptorType = VkDescriptorType.STORAGE_BUFFER, descriptorCount = 1u)
    b0.stageFlags.compute = true
    dslci.pBindings |> emplace(b0)
    var inscope set_layout <- create_descriptor_set_layout(device, dslci)

    var dpci : DescriptorPoolCreateInfo
    dpci.maxSets = 2u
    var psize = DescriptorPoolSize(type_ = VkDescriptorType.STORAGE_BUFFER, descriptorCount = 2u)
    dpci.pPoolSizes |> push(psize)
    var inscope desc_pool <- create_descriptor_pool(device, dpci)

    // shape B: batch descriptor-set allocation -- descriptorSetCount comes from the
    // pSetLayouts length, one owning wrapper per set
    var dsai = DescriptorSetAllocateInfo(descriptorPool = weak_copy(desc_pool),
        pSetLayouts <- [weak_copy(set_layout), weak_copy(set_layout)])
    var inscope sets <- allocate_descriptor_sets(device, dsai)
    t |> equal(length(sets), 2)
    t |> success(sets[0]._vk != 0ul && sets[1]._vk != 0ul, "both descriptor sets are non-null")
    t |> success(sets[0]._vk != sets[1]._vk, "batch-allocated descriptor sets are distinct")

    var writes : array<WriteDescriptorSet>
    var w0 = WriteDescriptorSet(dstSet = sets[1], dstBinding = 0u,
        descriptorType = VkDescriptorType.STORAGE_BUFFER, descriptorCount = 1u)
    var binfo = DescriptorBufferInfo(buffer = weak_copy(buffer), range_ = buf_size)
    w0.pBufferInfo |> push(binfo)
    writes |> emplace(w0)
    let no_copies : array<CopyDescriptorSet>
    update_descriptor_sets(device, writes, no_copies)

    // shape A: batch compute-pipeline creation -- two entries from one call; the
    // dispatch below runs the SECOND one, proving per-entry marshal order
    var inscope shader <- create_shader_module(device, square_spv)
    var plci : PipelineLayoutCreateInfo
    plci.pSetLayouts <- [weak_copy(set_layout)]
    var inscope pipe_layout <- create_pipeline_layout(device, plci)
    var stage = VkPipelineShaderStageCreateInfo()
    stage.stage.compute = true
    stage.module_ = boost_value_to_vk(shader)
    stage.pName = "main"
    var cpcis <- [
        ComputePipelineCreateInfo(stage = stage, layout = weak_copy(pipe_layout)),
        ComputePipelineCreateInfo(stage = stage, layout = weak_copy(pipe_layout))]
    let no_cache : PipelineCache
    var inscope pipelines <- create_compute_pipelines(device, no_cache, cpcis)
    t |> equal(length(pipelines), 2)
    t |> success(pipelines[0]._vk != 0ul && pipelines[1]._vk != 0ul, "both compute pipelines are non-null")
    t |> success(pipelines[0]._vk != pipelines[1]._vk, "batch-created compute pipelines are distinct")

    // shape B: batch command-buffer allocation -- record + submit the THIRD one
    var poolci : CommandPoolCreateInfo
    poolci.queueFamilyIndex = gfx
    var inscope pool <- create_command_pool(device, poolci)
    var cbai = CommandBufferAllocateInfo(commandPool = weak_copy(pool),
        level = VkCommandBufferLevel.PRIMARY, commandBufferCount = 3u)
    var inscope cbufs <- allocate_command_buffers(device, cbai)
    t |> equal(length(cbufs), 3)
    t |> success(cbufs[0]._vk != 0ul && cbufs[1]._vk != 0ul && cbufs[2]._vk != 0ul,
        "all command buffers are non-null")
    t |> success(cbufs[0]._vk != cbufs[1]._vk && cbufs[1]._vk != cbufs[2]._vk,
        "batch-allocated command buffers are distinct")

    var begin_info : CommandBufferBeginInfo
    begin_command_buffer(cbufs[2], begin_info)
    cmd_bind_pipeline(cbufs[2], pipelines[1], VkPipelineBindPoint.COMPUTE)
    var bind_sets : array<DescriptorSet>
    bind_sets |> push(sets[1])
    var no_dyn : array<uint>
    cmd_bind_descriptor_sets(cbufs[2], VkPipelineBindPoint.COMPUTE, pipe_layout, 0u, bind_sets, no_dyn)
    cmd_dispatch(cbufs[2], uint(n / 64), 1u, 1u)
    end_command_buffer(cbufs[2])

    var si : SubmitInfo
    si.pCommandBuffers |> push(cbufs[2])
    var submits : array<SubmitInfo>
    submits |> emplace(si)
    let no_fence : Fence
    queue_submit(vk_value_to_boost(queue), submits, no_fence)
    device_wait_idle(device)

    var values : array<uint>
    values |> resize(n)
    var mapped : void? = null
    let mf : VkMemoryMapFlags
    unsafe {
        vk_check(vkMapMemory(dev, boost_value_to_vk(memory), 0ul, buf_size, mf, addr(mapped)), null)
        memcpy(addr<void?>(values[0]), mapped, n * 4)
    }
    vkUnmapMemory(dev, boost_value_to_vk(memory))
    var wrong = 0
    for (i in range(n)) {
        if (values[i] != uint(i * i)) {
            wrong++
        }
    }
    t |> success(wrong == 0, "the batch-created pipeline squared all {n} elements through batch-allocated set + command buffer")
    delete values
}

// ===== Shader fixture =====
var @ssbo @binding = 0 csout : array<uint>
var @workgroup cstile : uint[64]

[compute_shader(local_size_x=64, name="compute_shared_spv"), marker(no_coverage)]
def compute_shared {
    let lid = gl_LocalInvocationID.x
    cstile[lid] = lid
    barrier()
    let _o = atomicAdd(csout[0], cstile[lid])
    if (lid == 0u) {
        csout[1] = 64u
    }
}

// ===== Host dispatch =====
def private run_compute_shared() : array<uint> {   // nolint:STYLE038 - flat command-record run
    if (volkInitialize() != 0) {
        panic("no Vulkan loader")
    }
    var values : array<uint>
    values |> resize(2)
    var inscope instance <- create_instance("dasVulkan test compute_shared", make_api_version(1u, 1u, 0u))
    volkLoadInstance(boost_value_to_vk(instance))
    let phys = select_physical_device(instance)
    let gfx = select_graphics_queue_family(phys)
    var inscope device <- create_device(phys, gfx)
    volkLoadDevice(boost_value_to_vk(device))
    let dev = boost_value_to_vk(device)
    let queue = get_device_queue(device, gfx, 0u)

    let buf_size = uint64(2 * 4)
    var bci = VkBufferCreateInfo()
    bci.size = buf_size
    bci.usage.storage_buffer = true
    var buffer : VkBuffer
    vk_check(vkCreateBuffer(dev, bci, null, buffer), null)
    var req : VkMemoryRequirements
    vkGetBufferMemoryRequirements(dev, buffer, req)
    var want : VkMemoryPropertyFlags
    want.host_visible = true
    want.host_coherent = true
    var mai = VkMemoryAllocateInfo()
    mai.allocationSize = req.size
    mai.memoryTypeIndex = find_memory_type(phys, req.memoryTypeBits, want)
    var memory : VkDeviceMemory
    vk_check(vkAllocateMemory(dev, mai, null, memory), null)
    vk_check(vkBindBufferMemory(dev, buffer, memory, 0ul), null)
    // zero out the SSBO so the atomic accumulator starts at 0 (host-visible coherent memory).
    var zero : void? = null
    let mf0 : VkMemoryMapFlags
    var zeros : array<uint> = [for (_k in range(2)); 0u]
    unsafe {
        vk_check(vkMapMemory(dev, memory, 0ul, buf_size, mf0, addr(zero)), null)
        memcpy(zero, addr<void?>(zeros[0]), buf_size)
    }
    vkUnmapMemory(dev, memory)
    delete zeros

    var binding : VkDescriptorSetLayoutBinding
    binding.descriptorType = VkDescriptorType.STORAGE_BUFFER
    binding.descriptorCount = 1u
    binding.stageFlags.compute = true
    var dslci = VkDescriptorSetLayoutCreateInfo()
    dslci.bindingCount = 1u
    var set_layout : VkDescriptorSetLayout
    dslci.pBindings = unsafe(addr(binding))
    vk_check(vkCreateDescriptorSetLayout(dev, dslci, null, set_layout), null)
    var pool_size : VkDescriptorPoolSize
    pool_size.type_ = VkDescriptorType.STORAGE_BUFFER
    pool_size.descriptorCount = 1u
    var dpci = VkDescriptorPoolCreateInfo()
    dpci.maxSets = 1u
    dpci.poolSizeCount = 1u
    var desc_pool : VkDescriptorPool
    dpci.pPoolSizes = unsafe(addr(pool_size))
    vk_check(vkCreateDescriptorPool(dev, dpci, null, desc_pool), null)
    var dsai = VkDescriptorSetAllocateInfo()
    dsai.descriptorPool = desc_pool
    dsai.descriptorSetCount = 1u
    var desc_set : VkDescriptorSet
    unsafe {
        dsai.pSetLayouts = addr(set_layout)
        vk_check(vkAllocateDescriptorSets(dev, dsai, addr(desc_set)), null)
    }
    var dbinfo : VkDescriptorBufferInfo
    dbinfo.buffer = buffer
    dbinfo.range_ = buf_size
    var write = VkWriteDescriptorSet()
    write.dstSet = desc_set
    write.descriptorCount = 1u
    write.descriptorType = VkDescriptorType.STORAGE_BUFFER
    unsafe {
        write.pBufferInfo = addr(dbinfo)
        vkUpdateDescriptorSets(dev, 1u, addr(write), 0u, null)
    }

    var inscope shader <- create_shader_module(device, compute_shared_spv)
    var plci = VkPipelineLayoutCreateInfo()
    plci.setLayoutCount = 1u
    var pipe_layout : VkPipelineLayout
    plci.pSetLayouts = unsafe(addr(set_layout))
    vk_check(vkCreatePipelineLayout(dev, plci, null, pipe_layout), null)
    var stage = VkPipelineShaderStageCreateInfo()
    stage.stage.compute = true
    stage.module_ = boost_value_to_vk(shader)
    stage.pName = "main"
    var cpci = VkComputePipelineCreateInfo()
    cpci.stage = stage
    cpci.layout = pipe_layout
    var pipeline : VkPipeline
    unsafe {
        vk_check(vkCreateComputePipelines(dev, null, 1u, addr(cpci), null, addr(pipeline)), null)
    }

    var poolci : CommandPoolCreateInfo
    poolci.queueFamilyIndex = gfx
    var inscope pool <- create_command_pool(device, poolci)
    run_cmd_sync(device, pool, queue) $(cmd) {
        vkCmdBindPipeline(boost_value_to_vk(cmd), VkPipelineBindPoint.COMPUTE, pipeline)
        vkCmdBindDescriptorSets(boost_value_to_vk(cmd), VkPipelineBindPoint.COMPUTE, pipe_layout,
            0u, 1u, unsafe(addr(desc_set)), 0u, null)
        vkCmdDispatch(boost_value_to_vk(cmd), 1u, 1u, 1u)
    }

    var mapped : void? = null
    let mf : VkMemoryMapFlags
    unsafe {
        vk_check(vkMapMemory(dev, memory, 0ul, buf_size, mf, addr(mapped)), null)
        memcpy(addr<void?>(values[0]), mapped, buf_size)
    }
    vkUnmapMemory(dev, memory)

    vkDestroyPipeline(dev, pipeline, null)
    vkDestroyPipelineLayout(dev, pipe_layout, null)
    vkDestroyDescriptorPool(dev, desc_pool, null)
    vkDestroyDescriptorSetLayout(dev, set_layout, null)
    vkDestroyBuffer(dev, buffer, null)
    vkFreeMemory(dev, memory, null)
    return <- values
}

[test(description = "workgroup shared memory, a barrier and an atomicAdd sum the lane ids to 2016 and one lane writes the mark 64", timeout = 1200)]
def test_compute_shared(t : T?) {
    var values <- run_compute_shared()
    t |> equal(values[0], 2016u)
    t |> success(values[0] == 2016u, "atomicAdd sums shared-memory writes to 0+1+...+63 = 2016 (got {values[0]})")
    t |> equal(values[1], 64u)
    t |> success(values[1] == 64u, "single thread (lid==0) writes the alive mark 64 (got {values[1]})")
    delete values
}

// ===== shaders =====
var @ssbo @binding = 0 sgt_sum : array<float>
var @ssbo @binding = 1 sgt_size : array<uint>
var @ssbo @binding = 2 sgt_shf : array<uint>
var @ssbo @binding = 3 sgt_lane : array<uint>

[compute_shader(local_size_x=64, name="sgt_spv")]
def sgt_kernel {
    let gi = gl_GlobalInvocationID.x
    sgt_sum[gi] = subgroupAdd(1.0)
    sgt_size[gi] = gl_SubgroupSize
    sgt_shf[gi] = subgroupShuffleXor(gl_SubgroupInvocationID, 1u)
    sgt_lane[gi] = gl_SubgroupInvocationID
}

var @constant_id = 1 sct_scale : uint = 1u
var @ssbo @binding = 0 sct_y : array<uint>
var @ssbo @binding = 1 sct_local : array<uint>

[compute_shader(local_size_x=64, local_size_x_id=0, name="sct_spv")]
def sct_kernel {
    let gi = gl_GlobalInvocationID.x
    sct_y[gi] = gi * sct_scale
    sct_local[gi] = gl_LocalInvocationID.x
}

var @ssbo @binding = 0 idp_a : array<uint>
var @ssbo @binding = 1 idp_b : array<uint>
var @ssbo @binding = 2 idp_y : array<int>

[compute_shader(local_size_x=64, name="idp_spv")]
def idp_kernel {
    let gi = gl_GlobalInvocationID.x
    idp_y[gi] = sdot4(idp_a[gi], idp_b[gi])
}

var @ssbo @binding = 0 wmd_hi : array<uint>
var @ssbo @binding = 1 wmd_lo : array<uint>
var @ssbo @binding = 2 wmd_div : array<uint>
var @ssbo @binding = 3 wmd_y : array<uint>

[compute_shader(local_size_x=64, name="wmd_spv")]
def wmd_kernel {
    let gi = gl_GlobalInvocationID.x
    wmd_y[gi * 2u] = umulhi(wmd_hi[gi], wmd_lo[gi])
    wmd_y[gi * 2u + 1u] = umod64(wmd_hi[gi], wmd_lo[gi], wmd_div[gi])
}

var @ssbo @binding = 0 cmt_a : array<float16>   // 16x16 A, row-major
var @ssbo @binding = 1 cmt_b : array<float16>   // 16x16 B, column-major
var @ssbo @binding = 2 cmt_c : array<float>     // 16x16 C, column-major

// wg 64 covers both subgroup widths: two 32-wide subgroups compute the same tile (benign), one 64-wide computes it once
[compute_shader(local_size_x=64, name="cmt_spv")]
def cmt_kernel {
    var a : coopmatA_f16_16x16
    var b : coopmatB_f16_16x16
    var acc : coopmatAcc_f32_16x16
    coopmatLoad(a, cmt_a, 0, 16, 0)
    coopmatLoad(b, cmt_b, 0, 16, 1)
    acc = coopmatMulAdd(a, b, acc)
    coopmatStore(acc, cmt_c, 0, 16, 1)
}

var @ssbo @binding = 0 cma_a : array<float16>   // 16x16 A, row-major
var @ssbo @binding = 1 cma_b : array<float16>   // 16x16 B, column-major
var @ssbo @binding = 2 cma_c : array<float16>   // 16x16 C, column-major: the f16 accumulator

//! the f16-accumulator twin of cmt_kernel: how the device rounds a
//! 16-product dot into an f16 accumulator
[compute_shader(local_size_x=64, name="cma_spv")]
def cma_kernel {
    var a : coopmatA_f16_16x16
    var b : coopmatB_f16_16x16
    var acc : coopmatAcc_f16_16x16
    coopmatLoad(a, cma_a, 0, 16, 0)
    coopmatLoad(b, cma_b, 0, 16, 1)
    acc = coopmatMulAdd(a, b, acc)
    coopmatStore(acc, cma_c, 0, 16, 1)
}

//! packs to 34 bytes: f16 ``d`` at +0, 32 int8 ``qs`` at +2
struct GBlockQ8 {
    d  : float16
    qs : int8[32]
}

var @ssbo @binding = 0 gq8_blocks : array<GBlockQ8>
var @ssbo @binding = 1 gq8_y : array<float>

[compute_shader(local_size_x=64, name="gq8_spv")]
def gq8_kernel {
    let b = gl_GlobalInvocationID.x
    var acc = 0.0
    var i = 0u
    while (i < 32u) {
        acc += float(int(gq8_blocks[b].qs[i]))
        i++
    }
    gq8_y[b] = acc * float(gq8_blocks[b].d)
}

// the store counterpart to gq8_*: narrowing casts and 8/16-bit stores
var @ssbo @binding = 0 gst_blocks : array<GBlockQ8>
var @ssbo @binding = 1 gst_i16 : array<int16>
var @ssbo @binding = 2 gst_u16 : array<uint16>
var @ssbo @binding = 3 gst_src : array<int>
var @ssbo @binding = 4 gst_i8 : array<int8>   // one byte per invocation: four adjacent lanes share each dword

[compute_shader(local_size_x=64, name="gst_spv")]
def gst_kernel {
    let gi = gl_GlobalInvocationID.x
    let v = gst_src[gi]
    gst_i8[gi] = int8(v)
    gst_i16[gi] = int16(v)
    gst_u16[gi] = uint16(uint(v) * 3u)
    if (gi < 16u) {
        gst_blocks[gi].d = float16(0.25 * float(1u + gi % 3u))
        var k = 0u
        while (k < 32u) {
            gst_blocks[gi].qs[int(k)] = int8(int(gi * 32u + k) - 200)
            k++
        }
    }
}

//! the int8 workgroup tiles under coopmatScaleAcc: two 32-deep k
//! windows, each window's s32 product folded into the f32 accumulator
//! by that window's row and column scales off the shared arrays
class Cm2ScaleAcc {
    @ssbo @binding = 0 a8 : array<int8>     //! A 64x64 row-major s8
    @ssbo @binding = 1 b8 : array<int8>     //! B transposed: (n, k) at n * 64 + k
    @ssbo @binding = 2 row_scales : array<float>    //! two windows x 64
    @ssbo @binding = 3 col_scales : array<float>    //! 16 pad entries, then two windows x 64
    @ssbo @binding = 4 c : array<float>             //! C 64x64 row-major
    @workgroup wg_row_scales : float[128]
    @workgroup wg_col_scales : float[144]

    [spirv_kernel(local_size_x = 128, name = "csa_spv")]
    def run {
        let tid = gl_LocalInvocationID.x
        wg_row_scales[tid] = row_scales[tid]
        wg_col_scales[tid] = col_scales[tid]
        if (tid < 16u) {
            wg_col_scales[128u + tid] = col_scales[128u + tid]
        }
        barrier()
        var tl : tensorLayout2D
        tensorLayoutCreate(tl)
        tensorLayoutSetDimension(tl, 64u, 64u)
        tensorLayoutSetStride(tl, 64u, 1u)
        var tv : tensorView2Dt
        tensorViewCreate(tv)
        var facc : coopmatWgAcc_f32_64x64
        var k = 0u
        while (k < 64u) {
            var at : coopmatWgA_s8_64x32
            var bt : coopmatWgB_s8_32x64
            var sacc : coopmatWgAcc_s32_64x64
            coopmatLoadTensor(at, a8, 0u, tl, 0u, 64u, k, 32u)
            coopmatLoadTensor(bt, b8, 0u, tl, 0u, 64u, k, 32u, tv)
            sacc = coopmatMulAdd(at, bt, sacc)
            coopmatScaleAcc(facc, sacc, wg_row_scales, (k / 32u) * 64u,
                wg_col_scales, 16u + (k / 32u) * 64u)
            k += 32u
        }
        coopmatStoreTensor(facc, c, 0u, tl, 0u, 64u, 0u, 64u)
    }
}

// ===== a multi-SSBO compute runner =====

// One coherent STORAGE buffer per binding, bufs[i] -> binding i, read
// back into `bufs`; empty `spec` = plain pipeline; `subgroup` pins
// the stage's width (0 = own); gate flags on probe_support() first.
def run_multi(var words : array<uint>; var bufs : array<array<uint8>>; groups : uint;   // nolint:STYLE038 - flat command-record run
              spec : array<SpecConstantValue>; storage_8_16 : bool; int_dot : bool = false;
              coopmat : bool = false; coopmat2 : bool = false; subgroup : uint = 0u) {
    if (volkInitialize() != 0) {
        panic("no Vulkan loader")
    }
    let nb = length(bufs)
    var inscope instance <- create_instance("dasVulkan test", make_api_version(1u, 3u, 0u))
    volkLoadInstance(boost_value_to_vk(instance))
    let phys = select_physical_device(instance)
    let gfx = select_graphics_queue_family(phys)
    var inscope device <- (coopmat2 ? create_device_storage_8_16_int_dot_coopmat2(phys, gfx)
        : (coopmat ? create_device_storage_8_16_int_dot_coopmat(phys, gfx)
        : (int_dot ? create_device_storage_8_16_int_dot(phys, gfx)
        : (storage_8_16 ? create_device_storage_8_16(phys, gfx)
        : create_device(phys, gfx)))))
    volkLoadDevice(boost_value_to_vk(device))
    let dev = boost_value_to_vk(device)
    let queue = get_device_queue(device, gfx, 0u)

    var buffers : array<Buffer>
    var memories : array<DeviceMemory>
    buffers |> reserve(nb)
    memories |> reserve(nb)
    for (bi in range(nb)) {
        var bci : BufferCreateInfo
        bci.size = uint64(long_length(bufs[bi]))
        bci.usage.storage_buffer = true
        var buffer <- create_buffer(device, bci)
        var req : VkMemoryRequirements
        vkGetBufferMemoryRequirements(dev, boost_value_to_vk(buffer), req)
        var want : VkMemoryPropertyFlags
        want.host_visible = true
        want.host_coherent = true
        let mai = MemoryAllocateInfo(allocationSize = req.size,
            memoryTypeIndex = find_memory_type(phys, req.memoryTypeBits, want))
        var memory <- allocate_memory(device, mai)
        vk_check(vkBindBufferMemory(dev, boost_value_to_vk(buffer), boost_value_to_vk(memory), 0ul), null)
        var mapped : void? = null
        let mf : VkMemoryMapFlags
        unsafe {
            vk_check(vkMapMemory(dev, boost_value_to_vk(memory), 0ul, uint64(long_length(bufs[bi])), mf, addr(mapped)), null)
            memcpy(mapped, addr<void?>(bufs[bi][0]), long_length(bufs[bi]))
        }
        vkUnmapMemory(dev, boost_value_to_vk(memory))
        buffers |> emplace(buffer)
        memories |> emplace(memory)
    }

    var dslci : DescriptorSetLayoutCreateInfo
    dslci.pBindings |> reserve(nb)
    for (bi in range(nb)) {
        var b0 = DescriptorSetLayoutBinding(binding = uint(bi),
            descriptorType = VkDescriptorType.STORAGE_BUFFER, descriptorCount = 1u)
        b0.stageFlags.compute = true
        dslci.pBindings |> emplace(b0)
    }
    var inscope set_layout <- create_descriptor_set_layout(device, dslci)

    var dpci : DescriptorPoolCreateInfo
    dpci.maxSets = 1u
    var psize = DescriptorPoolSize(type_ = VkDescriptorType.STORAGE_BUFFER, descriptorCount = uint(nb))
    dpci.pPoolSizes |> push(psize)
    var inscope desc_pool <- create_descriptor_pool(device, dpci)

    var dsai = VkDescriptorSetAllocateInfo()
    dsai.descriptorPool = boost_value_to_vk(desc_pool)
    dsai.descriptorSetCount = 1u
    var raw_set_layout = boost_value_to_vk(set_layout)
    var raw_set : VkDescriptorSet
    unsafe {
        dsai.pSetLayouts = addr(raw_set_layout)
        vk_check(vkAllocateDescriptorSets(dev, dsai, addr(raw_set)), null)
    }

    var writes : array<WriteDescriptorSet>
    writes |> reserve(nb)
    for (bi in range(nb)) {
        var write = WriteDescriptorSet(dstSet = vk_value_to_boost(raw_set), dstBinding = uint(bi),
            descriptorType = VkDescriptorType.STORAGE_BUFFER, descriptorCount = 1u)
        var binfo = DescriptorBufferInfo(buffer = weak_copy(buffers[bi]), range_ = uint64(long_length(bufs[bi])))
        write.pBufferInfo |> push(binfo)
        writes |> emplace(write)
    }
    let no_copies : array<CopyDescriptorSet>
    update_descriptor_sets(device, writes, no_copies)

    var inscope shader <- create_shader_module(device, words)
    var plci : PipelineLayoutCreateInfo
    plci.pSetLayouts <- [weak_copy(set_layout)]
    var inscope pipe_layout <- create_pipeline_layout(device, plci)
    var inscope pipeline <- (subgroup != 0u
        ? create_compute_pipeline_subgroup(device, pipe_layout, shader, subgroup)
        : (empty(spec)
            ? create_compute_pipeline(device, pipe_layout, shader)
            : create_compute_pipeline(device, pipe_layout, shader, spec)))

    var cpci : CommandPoolCreateInfo
    cpci.queueFamilyIndex = gfx
    var inscope pool <- create_command_pool(device, cpci)
    run_cmd_sync(device, pool, queue) $(cmd) {
        cmd_bind_pipeline(cmd, pipeline, VkPipelineBindPoint.COMPUTE)
        vkCmdBindDescriptorSets(boost_value_to_vk(cmd), VkPipelineBindPoint.COMPUTE, boost_value_to_vk(pipe_layout), 0u, 1u, unsafe(addr(raw_set)), 0u, null)
        cmd_dispatch(cmd, groups, 1u, 1u)
    }

    for (bi in range(nb)) {
        var mapped : void? = null
        let mf : VkMemoryMapFlags
        unsafe {
            vk_check(vkMapMemory(dev, boost_value_to_vk(memories[bi]), 0ul, uint64(long_length(bufs[bi])), mf, addr(mapped)), null)
            memcpy(addr<void?>(bufs[bi][0]), mapped, long_length(bufs[bi]))
        }
        vkUnmapMemory(dev, boost_value_to_vk(memories[bi]))
    }
    delete buffers
    delete memories
}

// device-support probe with a throwaway instance (tests soft-skip on false)
def probe_support() {
    if (volkInitialize() != 0) {
        return (subgroups = false, storage = false, int_dot = false, shader_int64 = false,
            coopmat = false, coopmat2 = false, pin = (lo = 0u, hi = 0u, compute = false))
    }
    var inscope instance <- create_instance("dasVulkan probe", make_api_version(1u, 3u, 0u))
    volkLoadInstance(boost_value_to_vk(instance))
    let phys = select_physical_device(instance)
    return (subgroups = subgroup_compute_ops_supported(phys), storage = storage_8_16_supported(phys),
        int_dot = integer_dot_product_supported(phys),
        shader_int64 = shader_int64_supported(phys),
        coopmat = cooperative_matrix_supported(phys),
        coopmat2 = cooperative_matrix2_supported(phys),
        pin = subgroup_size_control_range(phys))
}

//! the subgroup kernel pinned at `width` lanes: every invocation
//! reads that `gl_SubgroupSize`, and the sum the lanes the 64-wide
//! workgroup fills of it
def pinned_width_run(t : T?; width : uint) {
    let n = 256
    var bufs : array<array<uint8>>
    bufs |> reserve(4)
    for (_bi in range(4)) {
        var inscope b : array<uint8>
        b |> resize(n * 4)
        bufs |> emplace(b)
    }
    var words <- clone_to_move(sgt_spv)
    let no_spec : array<SpecConstantValue>
    run_multi(words, bufs, uint(n / 64), no_spec, true, true, false, false, width)
    var bad_size = 0
    var bad_sum = 0
    for (i in range(n)) {
        if (u32_of(bufs[1], i) != width) {
            bad_size++
        }
        if (unsafe(reinterpret<float>(u32_of(bufs[0], i))) != float(min(width, 64u))) {
            bad_sum++
        }
    }
    t |> success(bad_size == 0,
        "pinned at {width}: gl_SubgroupSize reads {width} on every invocation ({bad_size} wrong)")
    t |> success(bad_sum == 0,
        ("pinned at {width}: subgroupAdd(1.0) == the lanes of {width} a 64-wide workgroup fills "
            + "({bad_sum} wrong)"))
    delete words
    delete bufs
}

[test(description = "a compute pipeline pinned to a required subgroup width runs at exactly that width", timeout = 1200)]
def test_subgroup_pin_gpu(t : T?) {
    let sup = probe_support()
    if (!sup.subgroups || !sup.storage || !sup.int_dot || !sup.pin.compute) {
        feint("device lacks subgroup ops, 8/16-bit storage, int dot or the pin; skipping\n")
        return
    }
    pinned_width_run(t, sup.pin.lo)
    if (sup.pin.hi != sup.pin.lo) {
        pinned_width_run(t, sup.pin.hi)
    }
    var inscope instance <- create_instance("dasVulkan probe", make_api_version(1u, 3u, 0u))
    volkLoadInstance(boost_value_to_vk(instance))
    let phys = select_physical_device(instance)
    t |> success(compute_subgroup_size_pinnable(phys, sup.pin.lo),
        "the range's floor {sup.pin.lo} is pinnable")
    t |> success(compute_subgroup_size_pinnable(phys, sup.pin.hi),
        "the range's ceiling {sup.pin.hi} is pinnable")
    t |> success(!compute_subgroup_size_pinnable(phys, sup.pin.hi * 2u),
        "{sup.pin.hi * 2u} lanes sit past the range: not pinnable")
    if (sup.pin.hi != sup.pin.lo && sup.pin.lo >= 2u) {
        let odd = sup.pin.lo + sup.pin.lo / 2u
        t |> success(!compute_subgroup_size_pinnable(phys, odd),
            "{odd} lanes sit inside {sup.pin.lo}..{sup.pin.hi}, not a power of two: not pinnable")
    }
}

def put_u32(var buf : array<uint8>; elem : int; bits : uint) {
    for (b in range(4)) {
        buf[elem * 4 + b] = uint8((bits >> uint(b * 8)) & 0xFFu)
    }
}

def put_f32(var buf : array<uint8>; elem : int; v : float) {
    put_u32(buf, elem, unsafe(reinterpret<uint>(v)))
}

def u32_of(buf : array<uint8>; i : int) : uint {
    return (uint(buf[i * 4]) | (uint(buf[i * 4 + 1]) << 8u)
        | (uint(buf[i * 4 + 2]) << 16u) | (uint(buf[i * 4 + 3]) << 24u))
}

def put_half(var buf : array<uint8>; elem : int; v : float) {
    let bits = packHalf2x16(float2(v, 0.0)) & 0xFFFFu
    buf[elem * 2] = uint8(bits & 0xFFu)
    buf[elem * 2 + 1] = uint8((bits >> 8u) & 0xFFu)
}

def f16_ref(buf : array<uint8>; elem : int) : float {
    let lo = uint(buf[elem * 2]) | (uint(buf[elem * 2 + 1]) << 8u)
    return unpackHalf2x16(lo).x
}

[test(description = "subgroup arithmetic, ballot and shuffle give the lane-derived answer on every invocation", timeout = 1200)]
def test_subgroup_gpu(t : T?) {
    let sup = probe_support()
    if (!sup.subgroups) {
        feint("device lacks compute subgroup basic+arithmetic+shuffle+ballot; skipping\n")
        return
    }
    let n = 256
    var bufs : array<array<uint8>>
    bufs |> reserve(4)
    for (_bi in range(4)) {
        var inscope b : array<uint8>
        b |> resize(n * 4)
        bufs |> emplace(b)
    }
    var words <- clone_to_move(sgt_spv)
    let no_spec : array<SpecConstantValue>
    run_multi(words, bufs, uint(n / 64), no_spec, false)
    var bad_sum = 0
    var bad_shf = 0
    for (i in range(n)) {
        let sz = u32_of(bufs[1], i)
        let active = min(sz, 64u)                    // wg=64: a subgroup wider than the wg runs partial
        let sum = unsafe(reinterpret<float>(u32_of(bufs[0], i)))
        if (sum != float(active)) {
            bad_sum++
        }
        let lane = u32_of(bufs[3], i)
        if (u32_of(bufs[2], i) != (lane ^ 1u)) {
            bad_shf++
        }
    }
    t |> success(bad_sum == 0, "subgroupAdd(1.0) == active lane count on every invocation ({bad_sum} wrong)")
    t |> success(bad_shf == 0, "subgroupShuffleXor(lane, 1) == lane^1 on every invocation ({bad_shf} wrong)")
    delete words
    delete bufs
}

[test(description = "specialization constants override the scale and the workgroup size while the defaults hold without them", timeout = 1200)]
def test_spec_constants_gpu(t : T?) {
    let n = 256
    // run 1: defaults (scale=1, wg-x=64)
    var bufs1 : array<array<uint8>>
    bufs1 |> reserve(2)
    for (_bi in range(2)) {
        var inscope b : array<uint8>
        b |> resize(n * 4)
        bufs1 |> emplace(b)
    }
    var words <- clone_to_move(sct_spv)
    let no_spec : array<SpecConstantValue>
    run_multi(words, bufs1, uint(n / 64), no_spec, false)
    var ok1 = 0
    var max_local1 = 0u
    for (i in range(n)) {
        if (u32_of(bufs1[0], i) == uint(i)) {
            ok1++
        }
        max_local1 = max(max_local1, u32_of(bufs1[1], i))
    }
    t |> success(ok1 == n, "default pipeline: y[i] == i (scale default 1)")
    t |> equal(max_local1, 63u)
    // run 2: override wg-x (SpecId 0) to 32 and scale (SpecId 1) to 7 on the SAME shader module
    var bufs2 : array<array<uint8>>
    bufs2 |> reserve(2)
    for (_bi in range(2)) {
        var inscope b : array<uint8>
        b |> resize(n * 4)
        bufs2 |> emplace(b)
    }
    var words2 <- clone_to_move(sct_spv)
    var spec <- [SpecConstantValue(id = 0u, value = 32u), SpecConstantValue(id = 1u, value = 7u)]
    run_multi(words2, bufs2, uint(n / 32), spec, false)
    var ok2 = 0
    var max_local2 = 0u
    for (i in range(n)) {
        if (u32_of(bufs2[0], i) == uint(i) * 7u) {
            ok2++
        }
        max_local2 = max(max_local2, u32_of(bufs2[1], i))
    }
    t |> success(ok2 == n, "specialized pipeline: y[i] == i*7 (SpecId 1 override applied)")
    t |> equal(max_local2, 31u)     // the WorkgroupSize builtin override actually resized the workgroup
    delete words
    delete words2
    delete bufs1
    delete bufs2
    delete spec
}

[test(description = "q8_0 blocks read through 8 and 16 bit SSBO storage dequantize to the host-computed values", timeout = 1200)]
def test_storage_8_16_gpu(t : T?) {
    let sup = probe_support()
    if (!sup.storage) {
        feint("device lacks 8/16-bit SSBO storage features; skipping\n")
        return
    }
    let nblocks = 64
    // host-pack block_q8_0 bytes: float16 d at +0, int8 qs[32] at +2, stride 34 (std430)
    var blocks : array<uint8>
    blocks |> resize(nblocks * 34)
    var expected : array<float>
    expected |> resize(nblocks)
    for (b in range(nblocks)) {
        let scale = 0.5 * float(1 + (b % 3))                        // 0.5 / 1.0 / 1.5 -- f16-exact
        let dbits = packHalf2x16(float2(scale, 0.0)) & 0xFFFFu
        blocks[b * 34] = uint8(dbits & 0xFFu)
        blocks[b * 34 + 1] = uint8((dbits >> 8u) & 0xFFu)
        var qsum = 0
        for (k in range(32)) {
            let q = ((b * 7 + k * 3) % 31) - 15                     // -15..15 int8 pattern
            qsum += q
            blocks[b * 34 + 2 + k] = uint8(q & 0xFF)
        }
        expected[b] = float(qsum) * scale
    }
    var bufs : array<array<uint8>>
    bufs |> emplace(blocks)
    var yb : array<uint8>
    yb |> resize(nblocks * 4)
    bufs |> emplace(yb)
    var words <- clone_to_move(gq8_spv)
    let no_spec : array<SpecConstantValue>
    run_multi(words, bufs, uint(nblocks / 64), no_spec, true)
    var bad = 0
    for (b in range(nblocks)) {
        let got = unsafe(reinterpret<float>(u32_of(bufs[1], b)))
        if (got != expected[b]) {
            bad++
        }
    }
    t |> success(bad == 0, "GPU dequant of host-packed block_q8_0 bytes == CPU ({bad} of {nblocks} wrong)")
    delete words
    delete bufs
    delete expected
}

[test(description = "int8 and int16 element stores from adjacent invocations land exact bytes in the SSBO", timeout = 1200)]
def test_storage_8_16_store_gpu(t : T?) {
    let sup = probe_support()
    if (!sup.storage) {
        feint("device lacks 8/16-bit SSBO storage features; skipping\n")
        return
    }
    let n = 64
    var bufs : array<array<uint8>>
    var blocks : array<uint8>
    blocks |> resize(16 * 34)
    bufs |> emplace(blocks)
    var i16b : array<uint8>
    i16b |> resize(n * 2)
    bufs |> emplace(i16b)
    var u16b : array<uint8>
    u16b |> resize(n * 2)
    bufs |> emplace(u16b)
    var srcb : array<uint8>
    srcb |> resize(n * 4)
    for (i in range(n)) {
        let v = uint(i * 517 + 3)
        srcb[i * 4] = uint8(v & 0xFFu)
        srcb[i * 4 + 1] = uint8((v >> 8u) & 0xFFu)
        srcb[i * 4 + 2] = uint8((v >> 16u) & 0xFFu)
        srcb[i * 4 + 3] = uint8((v >> 24u) & 0xFFu)
    }
    bufs |> emplace(srcb)
    var i8b : array<uint8>
    i8b |> resize(n)
    bufs |> emplace(i8b)
    var words <- clone_to_move(gst_spv)
    let no_spec : array<SpecConstantValue>
    run_multi(words, bufs, 1u, no_spec, true)
    var bad16 = 0
    for (i in range(n)) {
        let v = uint(i * 517 + 3)
        let want16 = v & 0xFFFFu
        let got16 = uint(bufs[1][i * 2]) | (uint(bufs[1][i * 2 + 1]) << 8u)
        let wantu = (v * 3u) & 0xFFFFu
        let gotu = uint(bufs[2][i * 2]) | (uint(bufs[2][i * 2 + 1]) << 8u)
        if (got16 != want16 || gotu != wantu) {
            bad16++
        }
    }
    t |> success(bad16 == 0, "int16/uint16 element stores land exact bytes ({bad16} of {n} wrong)")
    var badblk = 0
    for (b in range(16)) {
        let dbits = packHalf2x16(float2(0.25 * float(1 + b % 3), 0.0)) & 0xFFFFu
        if (uint(bufs[0][b * 34]) != (dbits & 0xFFu) || uint(bufs[0][b * 34 + 1]) != ((dbits >> 8u) & 0xFFu)) {
            badblk++
        }
        for (k in range(32)) {
            if (int(bufs[0][b * 34 + 2 + k]) != ((b * 32 + k - 200) & 0xFF)) {
                badblk++
            }
        }
    }
    t |> success(badblk == 0, "int8/f16 struct-member stores land exact bytes ({badblk} wrong)")
    var bad8 = 0
    for (i in range(n)) {
        if (int(bufs[4][i]) != ((i * 517 + 3) & 0xFF)) {
            bad8++
        }
    }
    t |> success(bad8 == 0, "int8 element stores from adjacent invocations land exact bytes ({bad8} of {n} wrong)")
    delete words
    delete bufs
}

[test(description = "a 16x16 cooperative-matrix multiply-accumulate equals the exact CPU product", timeout = 1200)]
def test_coopmat_gpu(t : T?) {
    let sup = probe_support()
    if (!sup.storage || !sup.int_dot || !sup.coopmat) {
        feint("device lacks cooperative matrix (+8/16-bit storage, int-dot); skipping\n")
        return
    }
    // A row-major, B/C column-major; small f16-exact values -> the f32 MMA result is exact vs CPU
    var a_bytes : array<uint8>
    a_bytes |> resize(256 * 2)
    var b_bytes : array<uint8>
    b_bytes |> resize(256 * 2)
    for (m in range(16)) {
        for (k in range(16)) {
            put_half(a_bytes, m * 16 + k, 0.5 * float((m + k) % 4))
        }
    }
    for (n in range(16)) {
        for (k in range(16)) {
            put_half(b_bytes, n * 16 + k, 0.25 * float((n * 3 + k) % 5))
        }
    }
    var expected : array<float>
    expected |> resize(256)
    for (m in range(16)) {
        for (n in range(16)) {
            var acc = 0.0
            for (k in range(16)) {
                acc += f16_ref(a_bytes, m * 16 + k) * f16_ref(b_bytes, n * 16 + k)
            }
            expected[n * 16 + m] = acc
        }
    }
    var yb : array<uint8>
    yb |> resize(256 * 4)
    var bufs <- [ <- a_bytes, <- b_bytes, <- yb]
    var words <- clone_to_move(cmt_spv)
    let no_spec : array<SpecConstantValue>
    run_multi(words, bufs, 1u, no_spec, true, true, true)
    var bad = 0
    for (i in range(256)) {
        let got = unsafe(reinterpret<float>(u32_of(bufs[2], i)))
        if (got != expected[i]) {
            bad++
        }
    }
    t |> success(bad == 0, "16x16 f16 coopmat MMA == CPU f32 reference on every element ({bad} of 256 wrong)")
    delete words
    delete bufs
    delete expected
}

//! an f16 accumulator's rounding of [2048, 1 x 15], [1024, 0.5 x 15]:
//! any form between a sequential f16 sum (2048/1024) and a single
//! rounding of the exact sum (2064/1032) passes, lavapipe's included
[test(description = "an f16 cooperative-matrix accumulator rounds between a sequential f16 sum and one rounding of the exact sum", timeout = 1200)]
def test_coopmat_f16_acc_rounding_gpu(t : T?) {
    let sup = probe_support()
    if (!sup.storage || !sup.int_dot || !sup.coopmat) {
        feint("device lacks cooperative matrix (+8/16-bit storage, int-dot); skipping\n")
        return
    }
    var a_bytes : array<uint8>
    a_bytes |> resize(256 * 2)
    var b_bytes : array<uint8>
    b_bytes |> resize(256 * 2)
    for (k in range(16)) {
        put_half(a_bytes, k, k == 0 ? 2048.0 : 1.0)
        //! row 1: exact 1031.5 - once to even 1032, once toward zero 1031,
        //! a pairwise f16 tree 1030, lavapipe's tree 1028, sequential 1024
        put_half(a_bytes, 16 + k, k == 0 ? 1024.0 : 0.5)
        put_half(b_bytes, k, 1.0)
    }
    var yb : array<uint8>
    yb |> resize(256 * 2)
    var bufs <- [ <- a_bytes, <- b_bytes, <- yb]
    var words <- clone_to_move(cma_spv)
    let no_spec : array<SpecConstantValue>
    run_multi(words, bufs, 1u, no_spec, true, true, true)
    let got = f16_ref(bufs[2], 0)
    let got1 = f16_ref(bufs[2], 1)
    let form = (got1 == 1032.0 ? "once to nearest-even"
        : (got1 == 1031.0 ? "once toward zero"
        : (got1 == 1030.0 ? "a pairwise f16 tree"
        : (got1 == 1028.0 ? "a wider f16 partial-sum tree"
        : (got1 == 1024.0 ? "a sequential f16 sum" : "another form")))))
    to_log(LOG_INFO, ("f16 coopmat accumulator: 2048 + 15 x 1 reads {got}, "
        + "1024 + 15 x 0.5 reads {got1} - {form}\n"))
    let bounded = got >= 2048.0 && got <= 2064.0 && got1 >= 1024.0 && got1 <= 1032.0
    t |> success(bounded, ("the f16 accumulator's rounding lands between a sequential f16 sum "
        + "and one rounding of the exact sum ({got} and {got1}: {form})"))
    delete words
    delete bufs
}

def csa_a(i : int) : int => (i * 5 + 3) % 7 - 3
def csa_b(i : int) : int => (i * 3 + 1) % 7 - 3
def csa_row_scale(i : int) : float => 0.5 + 0.125 * float(i)
def csa_col_scale(i : int) : float => 1.0 + 0.0625 * float(i)

//! per-index scales and the column pad make a swapped index or offset
//! move the sum; every value is exact in f32, so == holds
[test(description = "the NV cooperative-matrix2 per-index scale and accumulate equals the exact CPU sum", timeout = 1200)]
def test_coopmat2_scale_acc_gpu(t : T?) {
    let sup = probe_support()
    if (!sup.storage || !sup.int_dot || !sup.coopmat || !sup.coopmat2) {
        feint("device lacks NV_cooperative_matrix2 (+cooperative matrix, "
            + "8/16-bit storage, int-dot); skipping\n")
        return
    }
    var a_bytes, b_bytes : array<uint8>
    a_bytes |> resize(64 * 64)
    b_bytes |> resize(64 * 64)
    for (i in range(64 * 64)) {
        a_bytes[i] = uint8(csa_a(i) & 0xFF)
        b_bytes[i] = uint8(csa_b(i) & 0xFF)
    }
    var rs_bytes, cs_bytes : array<uint8>
    rs_bytes |> resize(128 * 4)
    cs_bytes |> resize(144 * 4)
    for (i in range(128)) {
        put_f32(rs_bytes, i, csa_row_scale(i))
    }
    for (i in range(144)) {
        put_f32(cs_bytes, i, csa_col_scale(i))
    }
    var expected : array<float>
    expected |> resize(64 * 64)
    for (r in range(64)) {
        for (n in range(64)) {
            var want = 0.0
            for (w in range(2)) {
                var s = 0
                for (k in range(32)) {
                    s += csa_a(r * 64 + w * 32 + k) * csa_b(n * 64 + w * 32 + k)
                }
                want += float(s) * csa_row_scale(w * 64 + r) * csa_col_scale(16 + w * 64 + n)
            }
            expected[r * 64 + n] = want
        }
    }
    var cb : array<uint8>
    cb |> resize(64 * 64 * 4)
    var bufs <- [ <- a_bytes, <- b_bytes, <- rs_bytes, <- cs_bytes, <- cb]
    var words <- clone_to_move(csa_spv)
    let no_spec : array<SpecConstantValue>
    run_multi(words, bufs, 1u, no_spec, true, true, true, true)
    var bad = 0
    for (i in range(64 * 64)) {
        if (unsafe(reinterpret<float>(u32_of(bufs[4], i))) != expected[i]) {
            bad++
        }
    }
    t |> success(bad == 0, "64x64x64 int8 cm2 GEMM, each 32-deep window scaled by "
        + "coopmatScaleAcc == CPU reference ({bad} of 4096 wrong)")
    delete words
    delete bufs
    delete expected
}

[test(description = "sdot4 on packed int8 words gives the same result on the GPU as its CPU body", timeout = 1200)]
def test_integer_dot_gpu(t : T?) {
    let sup = probe_support()
    if (!sup.storage || !sup.int_dot) {
        feint("device lacks 8/16-bit storage + shaderIntegerDotProduct; skipping\n")
        return
    }
    let n = 256
    // packed 4x int8 words, both signs in every lane position; expected via the SAME sdot4
    // builtin's real CPU body (CPU == GPU exactly — integer math)
    var wa, wb : array<uint8>
    wa |> resize(n * 4)
    wb |> resize(n * 4)
    var expected : array<int>
    expected |> resize(n)
    for (i in range(n)) {
        for (k in range(4)) {
            wa[i * 4 + k] = uint8((i * 4 + k) * 37 + 11)
            wb[i * 4 + k] = uint8((i * 4 + k) * 101 + 190)
        }
        expected[i] = sdot4(u32_of(wa, i), u32_of(wb, i))
    }
    var yb : array<uint8>
    yb |> resize(n * 4)
    var bufs <- [ <- wa, <- wb, <- yb]
    var words <- clone_to_move(idp_spv)
    let no_spec : array<SpecConstantValue>
    run_multi(words, bufs, uint(n / 64), no_spec, true, true)
    var bad = 0
    for (i in range(n)) {
        if (int(u32_of(bufs[2], i)) != expected[i]) {
            bad++
        }
    }
    t |> success(bad == 0, "GPU sdot4 == CPU sdot4 on every packed word pair ({bad} of {n} wrong)")
    delete words
    delete bufs
    delete expected
}

//! runs `wmd_spv` on a device from the creator `coopmat` and
//! `coopmat2` pick and asserts its words against the CPU bodies
def wide_integer_run(t : T?; coopmat, coopmat2 : bool) {
    let n = 64
    let edge_hi = [0u, 1u, 0xFFFFFFFFu, 0x12345678u, 0x80000000u, 0xFFFFFFFFu]
    let edge_lo = [0xFFFFFFFFu, 0xFFFFFFFFu, 0xFFFFFFFFu, 0u, 1u, 0u]
    let edge_div = [1u, 1000003u, 0xFFFFFFFFu, 1u, 1000003u, 7u]
    var bh, bl, bd, by : array<uint8>
    bh |> resize(n * 4)
    bl |> resize(n * 4)
    bd |> resize(n * 4)
    by |> resize(n * 8)
    var expected : array<uint>
    expected |> resize(n * 2)
    for (i in range(n)) {
        let e = i < length(edge_hi)
        let hi = e ? edge_hi[i] : uint(i) * 0x9E3779B1u
        let lo = e ? edge_lo[i] : uint(i) * 0x85EBCA77u + 0xC2B2AE3Du
        let dv = e ? edge_div[i] : (i % 2 == 0 ? 1000003u : uint(i) * 0x27D4EB2Fu + 1u)
        put_u32(bh, i, hi)
        put_u32(bl, i, lo)
        put_u32(bd, i, dv)
        expected[i * 2] = umulhi(hi, lo)
        expected[i * 2 + 1] = umod64(hi, lo, dv)
    }
    var bufs <- [ <- bh, <- bl, <- bd, <- by]
    var words <- clone_to_move(wmd_spv)
    let no_spec : array<SpecConstantValue>
    run_multi(words, bufs, 1u, no_spec, true, true, coopmat, coopmat2)
    var bad = 0
    for (k in range(n * 2)) {
        if (u32_of(bufs[3], k) != expected[k]) {
            bad++
        }
    }
    t |> success(bad == 0, "GPU umulhi / umod64 == their CPU bodies ({bad} of {n * 2} words wrong)")
    delete words
    delete bufs
    delete expected
}

[test(description = "umulhi and umod64 give the same words on the GPU as their CPU bodies, on a device from the int-dot, cooperative-matrix and cooperative-matrix2 creators each.", timeout = 1200)]
def test_wide_integer_gpu(t : T?) {
    let sup = probe_support()
    if (!sup.storage || !sup.int_dot || !sup.shader_int64) {
        feint("device lacks 8/16-bit storage + shaderIntegerDotProduct + shaderInt64; skipping\n")
        return
    }
    t |> run("int-dot creator") <| @(t : T?) {
        wide_integer_run(t, false, false)
    }
    if (sup.coopmat) {
        t |> run("cooperative-matrix creator") <| @(t : T?) {
            wide_integer_run(t, true, false)
        }
    } else {
        feint("device lacks cooperativeMatrix; the coopmat creator's shaderInt64 is not run\n")
    }
    if (sup.coopmat && sup.coopmat2) {
        t |> run("cooperative-matrix2 creator") <| @(t : T?) {
            wide_integer_run(t, false, true)
        }
    } else {
        feint("device lacks cooperativeMatrix2; the coopmat2 creator's shaderInt64 is not run\n")
    }
}
