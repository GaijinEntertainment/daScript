options gen2

require dastest/testing_boost public
require dasllama/dasllama
require ?das_metal _qwen35_image_cells

[test(description = "a baked Qwen3.5 image holds every plane where its layout says, and one of another file, or no image at all, is not served")]
def test_qwen35_image(t : T?) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        image_round(t)
    } else {
        t->skip("a build with no Metal")
    }
}
