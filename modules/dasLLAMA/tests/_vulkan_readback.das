options gen2
options _dasllama_internal = true

module _vulkan_readback shared public

require dastest/testing_boost
require dasllama/dasllama_gpu_knee   // vk_live_card
require dasllama/dasllama_gpu_rail   // RailBuf
require dasllama/dasllama_vulkan_common public
require vulkan

//! a stretch of card memory as the host sees it, once every command ahead is done
def download(from : RailBuf; elem : auto(TT)) : array<TT -const> {
    var inscope out : array<TT -const>
    out |> resize(from.bytes / int64(typeinfo sizeof(type<TT>)))
    let host = make_host_buf(from.bytes, false, true)
    cmd_one_shot() $(raw : VkCommandBuffer; var h : VkHaz) {
        cmd_full_barrier(raw)
        cmd_copy_range(raw, from.dev, from.off, host.buf, 0l, from.bytes)
    }
    host_buf_read(host, unsafe(addr<void?>(out[0])), from.bytes)
    destroy_host_buf(host)
    return <- out
}

//! the Vulkan device up, else the cell skipped
def vk_up(t : T?) : bool {
    if (vk_moe_init()) {
        t |> equal(vk_live_card(), vk_card(), "the device's start names the card its races are of")
        return true
    }
    t |> skip("no Vulkan device")
    return false
}
