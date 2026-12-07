#!/usr/bin/env python3
"""Per-stage GigaAM oracle dump: the specification the das family is tested against.

Runs the upstream `gigaam` package on CPU in fp32 activations over the weights the GGUF carrier holds, and writes one
.npy per stage plus the transcript. One script serves the family's two encoders, told apart by the checkpoint's encoder
class: v3's Conformer and the Zapformer of GigaAM-v4 and GigaAM-Multilingual-v2.

  .venv-gigaam/bin/python -I gigaam_oracle.py --variant v4_e2e_rnnt --wav corpus/ru_short.wav \
      --out $DASLLAMA_MODELS_DIR/asr_oracle/gigaam/ru_short_v4_e2e_rnnt

The tests read the dumps from `asr_oracle/gigaam/<clip>_<variant>/` under the model root (tests/_model_tier.das,
asr_oracle_dir), the clips from the corpus setup_asr_rig.das fetches.

Variants - the dump folder's suffix, the checkpoint the package loads (by its full name: the package's short names
mean v4) and the head the carrier keeps:
  e2e_rnnt e2e_ctc rnnt ctc          v3_<variant>, its one head
  v4_{e2e,raw}_{rnnt,ctc}            v4_rnnt / v4_ctc, head e2e or raw
  multilingual_v2_{e2e,raw}_rnnt     multilingual_v2_rnnt, head e2e or raw; --language picks the conditioning

Weights: the carrier's reduced-precision tensors are rounded through f16 before the forward, and only those. v3: the
encoder and head GEMMs and depthwise taps (the subsample convs, norms and biases stay f32). Zapformer, as CrispASR's
convert-gigaam-v4-to-gguf.py writes it: every 2-D weight inside the stacks (each stack's `proj`, stored a second time
transposed as `proj_t`, and the layer GEMMs) and the RoPE table; the front, norms, biases, depthwise taps, scalars,
language tensors and heads stay f32. The checkpoints hold their whole Zapformer encoder at f16, so there the rounding
changes no value.

Stages (float32; time-major, C-order unless noted):
  v3        mel [T, 64]; front [T/4, 768]; layer_NN [T/4, 768] (front and layer_NN Fortran-order); encoded [T/4, 768]
  Zapformer mel [T, 64]
            front_conv1, front_conv2, front_conv3 [T', C, F]  each conv after its activation (and the length mask)
            front_convnext [T/4, C, F]; front [T/4, D]        the ConvNeXt block's output; the front's output projection
            stackS_in [T_s, ds*D]                             the stack's input, frames folded by its downsampling
            stackS_proj [T_s, dim]; stackS_bypass [T_s, dim]  proj(in); the bypass sum entering proj_t
            stackS_proj_t [T_s, ds*D]; stackS_out [T_s, ds*D] proj_t(bypass); in + proj_t(bypass), before the unfold
            layer_NN [T_s, dim]                               every layer's output, global index (before FiLM)
            sSl0_* [T_s, ...]                                 the first layer of stack S, piece by piece (zap_layer_taps)
            out_norm [T/4, D]; encoded [T/4, D]               the final RmsNorm; what the head reads
            film_NN [T_s, dim]                                Multilingual-v2: layer NN after its FiLM
            lang_vector [32]; lang_embedding [128]            Multilingual-v2: the language slots and their embedding
            fusion_in [T/4, D+128]; fusion_hidden [T/4, 2048]; fusion_delta [T/4, D]   Multilingual-v2: the late fusion
  ctc_logprobs [T/4, C]       CTC heads
  joint_logprobs [N, C]       RNN-T heads: the joint's log-probs at each emitted token's step, in emission order
  tokens.json                 ids, frames, text, and how the dump was made
"""
import argparse
import json
import os
import ssl
import sys
import urllib.request
import warnings

import numpy as np
import torch
import torch.nn.functional as F

warnings.filterwarnings("ignore")

V3_VARIANTS = ("e2e_rnnt", "e2e_ctc", "rnnt", "ctc")
ZAPFORMER_VARIANTS = {
    f"{family}_{head}_{kind}": (f"{family}_{kind}", head)
    for family, kinds in (("v4", ("rnnt", "ctc")), ("multilingual_v2", ("rnnt",)))
    for kind in kinds
    for head in ("e2e", "raw")
}


def checkpoint_of(variant):
    if variant in V3_VARIANTS:
        return f"v3_{variant}", None
    if variant in ZAPFORMER_VARIANTS:
        return ZAPFORMER_VARIANTS[variant]
    raise SystemExit(f"unknown variant {variant!r}: {', '.join(V3_VARIANTS + tuple(ZAPFORMER_VARIANTS))}")


def trust_certifi():
    """The package downloads through urllib; its CDN chains to a root some OS stores lack and certifi's bundle has."""
    import certifi

    ctx = ssl.create_default_context()
    ctx.load_verify_locations(cafile=certifi.where())
    urllib.request.install_opener(urllib.request.build_opener(urllib.request.HTTPSHandler(context=ctx)))


def round_f16(model):
    with torch.no_grad():
        for name, p in model.encoder.named_parameters():
            if name.endswith(".bias") or "norm" in name or name.startswith("pre_encode"):
                continue
            if p.dim() <= 1:
                continue
            p.copy_(p.half().float())
        if hasattr(model, "head"):
            for name, p in model.head.named_parameters():
                if name.endswith(".bias") or p.dim() <= 1:
                    continue
                p.copy_(p.half().float())


def zap_carrier_f16(name, p):
    in_stacks = name.startswith("encoder.encoder.encoders.") and name.endswith(".weight") and p.dim() == 2
    return in_stacks or ".rope_bank." in name


def round_zap_f16(model):
    """Rounds the carrier's f16 tensors; returns how many tensors that is and how many values it moved."""
    tensors = moved = 0
    with torch.no_grad():
        for name, p in model.named_parameters():
            if zap_carrier_f16(name, p):
                r = p.half().float()
                moved += int((r != p).sum())
                p.copy_(r)
                tensors += 1
    return {"tensors": tensors, "values_moved": moved}


def exact_rope(model):
    """Replaces every RoPE table with the exact cos / sin of the f32 angles RoPETable builds (base 10000)."""
    with torch.no_grad():
        for table in model.encoder.encoder.rope_bank.tables.values():
            n, half = table.cos.shape[-2], table.cos.shape[-1]
            dim = 2 * half
            inv_freq = 1.0 / 10000.0 ** (torch.arange(0, dim, 2, dtype=torch.float32) / dim)
            angles = torch.outer(torch.arange(n, dtype=torch.float32), inv_freq).double()
            table.cos.copy_(angles.cos().float()[None, None])
            table.sin.copy_(angles.sin().float()[None, None])


def save(out, name, t):
    a = t.detach().float().cpu().numpy() if isinstance(t, torch.Tensor) else t
    np.save(os.path.join(out, f"{name}.npy"), np.ascontiguousarray(a))


def joint_logprobs(head, encoded, ids, frames):
    """The joint at each emitted token's step: the prediction net fed the tokens before it, the encoder row it fired on."""
    x = encoded[0].T
    g, hidden = head.decoder.predict(None, None, batch_size=1)
    rows = []
    for token, frame in zip(ids, frames):
        lp = head.joint.joint(x[frame][None, None], g)[0, 0, 0]
        if int(lp.argmax()) != token:
            raise SystemExit(f"joint replay: frame {frame} argmax {int(lp.argmax())}, the decode emitted {token}")
        rows.append(lp)
        g, hidden = head.decoder.predict(torch.tensor([[token]]), hidden, batch_size=1)
    return torch.stack(rows) if rows else torch.zeros(0, head.joint.joint_net[-1].out_features)


def decode_head(head, decoding, encoded, enc_len, out):
    text, ids, frames = decoding.decode(head, encoded, enc_len)[0]
    ids, frames = [int(x) for x in ids], [int(x) for x in frames]
    if hasattr(head, "joint"):
        save(out, "joint_logprobs", joint_logprobs(head, encoded, ids, frames))
    else:
        save(out, "ctc_logprobs", head(encoder_output=encoded)[0])
    return text, ids, frames


def dump_conformer(model, wav, length, out):
    taps = {}

    def tap(name):
        def hook(_m, _i, o):
            t = o[0] if isinstance(o, tuple) else o
            taps[name] = t.detach().float().cpu().numpy()
        return hook

    enc = model.encoder
    enc.pre_encode.register_forward_hook(tap("front"))
    for i, layer in enumerate(enc.layers):
        layer.register_forward_hook(tap(f"layer_{i:02d}"))

    with torch.no_grad():
        mel, mel_len = model.preprocessor(wav, length)
        np.save(os.path.join(out, "mel.npy"), mel[0].T.contiguous().numpy())
        encoded, enc_len = enc(mel, mel_len)
        np.save(os.path.join(out, "encoded.npy"), encoded[0].T.contiguous().numpy())
        np.save(os.path.join(out, "front.npy"), taps["front"][0])
        for i in range(len(enc.layers)):
            np.save(os.path.join(out, f"layer_{i:02d}.npy"), taps[f"layer_{i:02d}"][0])
        if str(model.cfg.get("model_class", "")) == "ctc":
            lp = model.head(encoder_output=encoded)
            np.save(os.path.join(out, "ctc_logprobs.npy"), lp[0].numpy())
        res = model.decoding.decode(model.head, encoded, enc_len)[0]
        text, ids, frames = res[0], [int(x) for x in res[1]], [int(x) for x in res[2]]
        if hasattr(model.head, "joint"):
            save(out, "joint_logprobs", joint_logprobs(model.head, encoded, ids, frames))
    return {"n_mel_frames": int(mel_len[0]), "n_enc_frames": int(enc_len[0]), "text": text, "ids": ids,
            "frames": frames}


def zap_layer_taps(layer, x, cos, sin, valid, allowed, chunk_size=None):
    """ZapformerLayer.forward on the offline path (gigaam/encoder.py), each piece kept; returns (pieces, layer output)."""
    from gigaam.encoder import apply_rope

    if chunk_size is not None and chunk_size > 0:
        raise SystemExit("a chunked layer: the oracle dumps the offline encoder")
    taps = {"in": x}
    b, n, _ = x.shape
    x0 = x
    taps["ff1"] = ff1 = layer.feed_forward1(x)
    x = x0 + ff1
    mask = ~allowed[None] | ~valid[:, None]
    att = layer.self_attn
    taps["qk_norm"] = qk_in = att.in_norm(x0)
    q, k = att.qk_in_proj(qk_in).chunk(2, -1)
    taps["q"], taps["k"] = q, k
    q, k = [apply_rope(z.reshape(b, n, att.heads, att.qdim).transpose(1, 2), cos.to(z.dtype), sin.to(z.dtype))
            for z in (q, k)]
    taps["q_rope"], taps["k_rope"] = [z.transpose(1, 2).reshape(b, n, -1) for z in (q, k)]
    taps["vg"] = vg = att.vg_in_proj(x)
    v, gate_in, gate_out = vg.chunk(3, -1)
    taps["v_gated"] = v = v * gate_in.sigmoid()
    v = v.reshape(b, n, att.heads, att.vdim).transpose(1, 2)
    all_masked = mask.all(-1, keepdim=True)[:, None]
    if att.torch_sdpa_attn:
        core = F.scaled_dot_product_attention(q.masked_fill(all_masked, 0), k, v, attn_mask=~mask[:, None] | all_masked)
    else:
        scores = (q * (att.qdim ** -0.5)) @ k.transpose(-1, -2)
        core = F.softmax(scores.masked_fill(mask[:, None], -10000.0), dim=-1) @ v
    taps["attn_core"] = core = core.transpose(1, 2).reshape(b, n, att.heads * att.vdim)
    taps["attn_out"] = attn = att.out_proj(core * gate_out.sigmoid())
    x = x + attn
    conv = layer.conv_module
    if conv is not None:
        u, gate = conv.in_proj(x).chunk(2, -1)
        taps["conv_u"], taps["conv_gate"] = u, gate
        u = u * valid.unsqueeze(-1)
        context = ~mask
        mean = (context.to(torch.float32) @ u.float()) / context.sum(-1, keepdim=True).clamp_min(1)
        taps["conv_mean"] = mean = mean * conv.weighted_mean.weights
        taps["conv_dw"] = y = F.conv1d(u.transpose(1, 2), conv.depthwise_conv.weight, conv.depthwise_conv.bias,
                                       padding=conv.context, groups=u.shape[-1]).transpose(1, 2)
        taps["conv_gated"] = gated = (y + mean) * gate.sigmoid()
        taps["conv_act"] = conv.out_proj.activation(gated)
        taps["conv_out"] = c = conv.out_proj(gated)
        x = x + c
    if layer.feed_forward2 is not None:
        taps["ff2"] = ff2 = layer.feed_forward2(x)
        x = x + ff2
    taps["mix"] = mix = x0 + 0.25 * (x - x0)
    return taps, layer.norm(mix)


def dump_zapformer(model, head_name, wav, length, language, out):
    enc = model.encoder
    fe = enc.encoder_embed
    stages = {}
    convs = []
    first = {}

    def keep(name, t):
        stages[name] = t.detach()

    def on(module, fn, **kw):
        module.register_forward_hook(fn, **kw)

    on(model.preprocessor, lambda m, a, o: keep("mel", o[0][0].T))
    on(fe.activation, lambda m, a, o: convs.append(o[0].transpose(0, 1)))
    on(fe.convnext, lambda m, a, o: keep("front_convnext", o[0].transpose(0, 1)))
    on(fe, lambda m, a, o: keep("front", o[0][0]))
    on(enc.encoder.out_norm, lambda m, a, o: keep("out_norm", o[0]))
    n_layer = 0
    for s, stack in enumerate(enc.encoder.encoders):
        def stack_hook(m, a, o, s=s):
            keep(f"stack{s}_in", a[0][0])
            keep(f"stack{s}_out", o[0])

        on(stack, stack_hook)

        def proj_hook(m, a, kw, o, s=s):
            if kw.get("transpose"):
                keep(f"stack{s}_bypass", a[0][0])
                keep(f"stack{s}_proj_t", o[0])
            else:
                keep(f"stack{s}_proj", o[0])

        on(stack.proj, proj_hook, with_kwargs=True)
        for i, layer in enumerate(stack.layers):
            def layer_hook(m, a, o, n=n_layer, s=s, i=i):
                keep(f"layer_{n:02d}", o[0])
                if i == 0:
                    first[s] = (m, a, o)

            on(layer, layer_hook)
            n_layer += 1
    if enc.language_film is not None:
        film = enc.language_film

        def film_hook(m, a, o):
            if str(a[1]) in film.projections:
                keep(f"film_{a[1]:02d}", o[0])

        on(film, film_hook)
    if model.language_fusion is not None:
        kernel = model.language_fusion.kernel
        on(kernel[0], lambda m, a, o: keep("fusion_in", a[0][0]))
        on(kernel[1], lambda m, a, o: keep("fusion_hidden", o[0]))
        on(kernel[3], lambda m, a, o: keep("fusion_delta", o[0]))

    meta = {}
    with torch.no_grad():
        if model.language_embedding is not None:
            tag = language if language is not None else model.language_embedding.default
            keep("lang_vector", model.language_embedding.encode_tags(tag)[0])
            keep("lang_embedding", model.encode_language(tag, 1)[0])
            meta["language"] = tag
        encoded, enc_len = model.forward(wav, length, language)
        keep("encoded", encoded[0].T)
        for i, t in enumerate(convs):
            keep(f"front_conv{i + 1}", t)
        layer0 = {}
        for s, (layer, args, got) in first.items():
            taps, want = zap_layer_taps(layer, *args)
            layer0[s] = float((want - got).abs().max())
            if layer0[s] > 1e-4 * float(got.abs().max()):
                raise SystemExit(f"stack {s} layer 0: the replica misses the layer's output by {layer0[s]}")
            for name, t in taps.items():
                keep(f"s{s}l0_{name}", t[0])
        text, ids, frames = decode_head(model.heads[head_name], model.decodings[head_name], encoded, enc_len, out)
    for name, t in stages.items():
        save(out, name, t)
    meta.update({"n_mel_frames": int(stages["mel"].shape[0]), "n_front_frames": int(stages["front"].shape[0]),
                 "n_enc_frames": int(enc_len[0]), "text": text, "ids": ids, "frames": frames,
                 "layer0_replica_max_abs": layer0, "stages": sorted(stages)})
    return meta


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--variant", default="e2e_rnnt", help=" | ".join(V3_VARIANTS + tuple(ZAPFORMER_VARIANTS)))
    ap.add_argument("--wav", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--language", default=None,
                    help="Multilingual-v2's language tag (ru, en, auto, ru-en ...); unset = the model's default")
    ap.add_argument("--rope", default="stored", choices=["stored", "exact"],
                    help="Zapformer: the checkpoint's RoPE table (upstream's forward), or exact cos/sin of its f32 angles")
    ap.add_argument("--no-f16", action="store_true", help="keep the fp32 weights (not the carrier's precision)")
    args = ap.parse_args()

    import gigaam

    trust_certifi()
    checkpoint, head = checkpoint_of(args.variant)
    torch.set_num_threads(max(1, os.cpu_count() // 2))
    model = gigaam.load_model(checkpoint, device="cpu", fp16_encoder=False)
    model.eval()
    os.makedirs(args.out, exist_ok=True)
    wav, length = model.prepare_wav(args.wav)
    info = {"variant": args.variant, "checkpoint": checkpoint, "head": head, "wav": args.wav,
            "f16_weights": not args.no_f16}
    if head is None:
        if not args.no_f16:
            round_f16(model)
        info.update(dump_conformer(model, wav, length, args.out))
    else:
        if not args.no_f16:
            info["f16_rounding"] = round_zap_f16(model)
        if args.rope == "exact":
            exact_rope(model)
        info["rope"] = args.rope
        info.update(dump_zapformer(model, head, wav, length, args.language, args.out))

    with open(os.path.join(args.out, "tokens.json"), "w", encoding="utf-8") as f:
        json.dump(info, f, ensure_ascii=False, indent=1)
    sys.stdout.reconfigure(encoding="utf-8")
    print(info["text"])


if __name__ == "__main__":
    main()
