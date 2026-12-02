options gen2
options indenting = 4
options _dasllama_internal = true

require dastest/testing_boost public
require dasllama/dasllama_common   // Model
require _cpu_gpu_model   // ModelForm, metal_form, alone_pass_of, same_cpu_load
require _metal_prefill_cells   // PrefillRow, prefill_parity_*
require _metal_matrix_cells   // the support-matrix rows
require _metal_mtp_cells   // mtp_parity_metal, mtp_verify_metal
require _metal_format_census_cells   // format_census_*
require _kernel_coverage_cells   // coverage_zoo_metal

// The Metal home's rows ride each file's block: the blob twin's
// census, coverage zoo, support-matrix and prefill cells, their
// controls on the portable CPU form after it, the served image's
// NextN and verify cells, the compares after the block (`MetalRows`).

//! the Metal coverage zoo row a file's blob twin runs
enum MetalZoo {
    none
    qwen2moe   //! C14, the Qwen1.5-MoE Q8_0 cut
    qwen3moe   //! C12, the Qwen3-30B Q4_K_M cut
}

//! the Metal home's rows of one model file and the CPU form their
//! controls run on (`cpu`)
struct MetalRows {
    cpu : ModelForm = ModelForm()
    zoo : MetalZoo
    prefill : bool
    pf : PrefillRow
    census : bool
    cs : CensusRow
    family : bool
    fam : MatrixFamilyRow = MatrixFamilyRow()
    hybrid : bool
    hy : MatrixHybridRow
    qwen2moe : bool
    verify : bool
    vr : MtpVerifyRow = MtpVerifyRow()
    mtp : bool
    mp : MtpParityRow = MtpParityRow()
}

//! what a file's Metal cells keep for their controls and compares
struct MetalKept {
    prefill : PrefillKept
    census : CensusKept
    family : MatrixFamilyKept
    hybrid : MatrixHybridKept
    qwen2moe : MatrixQwen2moeKept
}

//! the rows' controls on a CPU form, else none
def metal_rows_cpu(r : MetalRows) : bool => (r.prefill || r.census || r.family
    || r.hybrid || r.qwen2moe)

//! the rows' blob twin cells, else none
def metal_rows_twin(r : MetalRows) : bool => metal_rows_cpu(r) || r.zoo != MetalZoo.none

//! the forms `r` asks onto `forms`: the blob twin at `ctx` where the
//! arm filter reaches one of `arms`, and on a das_metal build the CPU
//! form of its controls where it reaches one of `cpu_arms` - a skipped
//! cell on `t` naming the build where it is no das_metal one; the
//! served image where a NextN or verify row runs, the verify's only
//! where the filter reaches its arms
def metal_rows_forms(t : T?; var forms : array<ModelForm>; r : MetalRows; ctx : int64;
                     arms, cpu_arms : array<string>) {
    if (metal_rows_twin(r) && any_arm_on(arms)) {
        forms |> push(metal_form(ctx = ctx, iq3s_serve = r.cpu.iq3s_serve))
    }
    if (metal_rows_cpu(r) && any_arm_on(cpu_arms)) {
        let why = metal_build_why()
        if (empty(why)) {
            forms |> push(r.cpu)
        } else {
            skip_cell(t, "the Metal rows' CPU control form ({form_name(r.cpu)}): {why}")
        }
    }
    var inscope verify_arms <- mtp_verify_arms(r.vr.tag)
    if (r.mtp || (r.verify && any_arm_on(verify_arms))) {
        forms |> push(metal_form(image = true, ctx = METAL_MTP_CELLS_CTX))
    }
}

//! the rows' Metal cells on a Metal form `form`: the served image's,
//! or the twin's - the prefill row last, as it shuts the drivers down
def metal_rows_cells(t : T?; var m : Model; form : ModelForm; r : MetalRows;
                     var kept : MetalKept) {
    if (form.metal_image) {
        if (r.verify) {
            mtp_verify_metal(t, m, form, r.vr)
        }
        if (r.mtp) {
            mtp_parity_metal(t, m, form, r.mp)
        }
        return
    }
    if (r.zoo == MetalZoo.qwen2moe) {
        coverage_zoo_metal(t, m, form, cov_zoo_c14_qwen2moe())
    } elif (r.zoo == MetalZoo.qwen3moe) {
        coverage_zoo_metal(t, m, form, cov_zoo_c12_qwen3moe())
    }
    if (r.census) {
        format_census_metal(t, m, form, r.cs, kept.census)
    }
    metal_rows_matrix(t, m, form, r, kept)
    if (r.prefill) {
        prefill_parity_metal(t, m, form, r.pf, kept.prefill)
    }
}

//! the rows' support-matrix cells on the blob twin
def metal_rows_matrix(t : T?; var m : Model; form : ModelForm; r : MetalRows;
                      var kept : MetalKept) {
    if (r.family) {
        matrix_family_metal(t, m, form, r.fam, kept.family)
    }
    if (r.hybrid) {
        matrix_hybrid_metal(t, m, form, r.hy, kept.hybrid)
    }
    if (r.qwen2moe) {
        matrix_qwen2moe_metal(t, m, form, kept.qwen2moe)
    }
}

//! the rows' controls on the pass of their CPU form that stands alone
def metal_rows_controls(t : T?; var m : Model; form : ModelForm; r : MetalRows;
                        var kept : MetalKept) {
    return if (!metal_rows_cpu(r) || !alone_pass_of(form, r.cpu))
    if (r.census) {
        format_census_cpu(t, m, form, r.cs, kept.census)
    }
    if (r.family) {
        matrix_family_cpu(t, m, form, r.fam, kept.family)
    }
    if (r.hybrid) {
        matrix_hybrid_cpu(t, m, form, r.hy, kept.hybrid)
    }
    if (r.qwen2moe) {
        matrix_qwen2moe_cpu(t, m, form, kept.qwen2moe)
    }
    if (r.prefill) {
        prefill_parity_cpu(t, m, form, kept.prefill)
    }
}

//! the rows' compares after the block, `kept` freed
def metal_rows_verdict(t : T?; r : MetalRows; var kept : MetalKept) {
    if (r.census) {
        format_census_verdict(t, r.cs, kept.census)
    }
    if (r.family) {
        matrix_family_verdict(t, r.fam, kept.family)
    }
    if (r.hybrid) {
        matrix_hybrid_verdict(t, r.hy, kept.hybrid)
    }
    if (r.qwen2moe) {
        matrix_qwen2moe_verdict(t, kept.qwen2moe)
    }
    if (r.prefill) {
        prefill_parity_verdict(t, kept.prefill)
    }
    delete kept
}

//! a block's pass on the rows `r`: a Metal form's cells, the controls
//! on their CPU form; true where the pass was the rows' alone
def metal_rows_pass(t : T?; var m : Model; form : ModelForm; r : MetalRows;
                    var kept : MetalKept) : bool {
    if (form.on_metal) {
        metal_rows_cells(t, m, form, r, kept)
        return true
    }
    metal_rows_controls(t, m, form, r, kept)
    return !form.on_gpu && metal_rows_cpu(r) && same_cpu_load(form, r.cpu)
}
