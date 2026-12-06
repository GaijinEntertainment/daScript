#!/usr/bin/env python3
# Cut an MLX safetensors snapshot of a decoder to its first N blocks:
# the token table, the first N blocks, the final norm and the head,
# every kept tensor's bytes as the source holds them, in one
# `model.safetensors`; `config.json` with the block count, the
# per-block layer types and the per-module quantization entries
# shortened to N; the tokenizer files copied. The vision tower and
# the block drafter (the `dflash2/` folder) are left out, and so is
# the draft head unless a fourth argument `head` asks for it: its own
# file (`mtp.safetensors`) and the pack's runtime record beside it
# (`mtplx_runtime.json`) copied whole. A cut of a large pack is the
# small snapshot a per-PR test loads in its place (model_specs.das
# names each cut's source and N in its recipe). Standard library only:
#
#   python3 mlx_cut_layers.py <src snapshot dir> <dst dir> <blocks> [head]
import json
import os
import re
import shutil
import struct
import sys

LAYER = re.compile(r'^language_model\.model\.layers\.(\d+)\.')
COPIED = ('tokenizer.json', 'tokenizer_config.json', 'chat_template.jinja', 'generation_config.json',
          'merges.txt', 'vocab.json', 'special_tokens_map.json', 'added_tokens.json')
HEAD_FILES = ('mtp.safetensors', 'mtplx_runtime.json')
CHUNK = 64 << 20


def kept(name: str, blocks: int) -> bool:
    if not name.startswith('language_model.'):
        return False
    layer = LAYER.match(name)
    return layer is None or int(layer.group(1)) < blocks


def shard_header(path: str) -> tuple[dict, int]:
    with open(path, 'rb') as f:
        (n,) = struct.unpack('<Q', f.read(8))
        return json.loads(f.read(n)), 8 + n


def cut_config(src: str, dst: str, blocks: int) -> None:
    with open(os.path.join(src, 'config.json')) as f:
        config = json.load(f)
    text = config['text_config']
    have = text['num_hidden_layers']
    if not 0 < blocks < have:
        sys.exit(f'{src} has {have} blocks: the cut keeps between 1 and {have - 1}')
    text['num_hidden_layers'] = blocks
    if isinstance(text.get('layer_types'), list):
        text['layer_types'] = text['layer_types'][:blocks]
    for key in [k for k in config if k.startswith('mtplx_') or k == 'mlx_lm_extra_tensors']:
        del config[key]
    for table in ('quantization', 'quantization_config'):
        entries = config.get(table)
        if isinstance(entries, dict):
            config[table] = {k: v for k, v in entries.items() if not isinstance(v, dict) or kept(k + '.', blocks)}
    with open(os.path.join(dst, 'config.json'), 'w') as f:
        json.dump(config, f, indent=2)


def cut(src: str, dst: str, blocks: int, head: bool) -> None:
    os.makedirs(dst, exist_ok=True)
    cut_config(src, dst, blocks)
    with open(os.path.join(src, 'model.safetensors.index.json')) as f:
        index = json.load(f)
    shards = sorted(set(index['weight_map'].values()))
    header: dict = {}
    plan: list[tuple[str, int, int]] = []   # (shard path, absolute begin, bytes), in the order written
    at = 0
    for shard in shards:
        path = os.path.join(src, shard)
        entries, base = shard_header(path)
        if '__metadata__' in entries and '__metadata__' not in header:
            header['__metadata__'] = entries['__metadata__']
        for name, entry in sorted(entries.items(), key=lambda e: e[1]['data_offsets'][0] if e[0] != '__metadata__' else -1):
            if name == '__metadata__' or not kept(name, blocks):
                continue
            begin, end = entry['data_offsets']
            header[name] = {'dtype': entry['dtype'], 'shape': entry['shape'], 'data_offsets': [at, at + end - begin]}
            plan.append((path, base + begin, end - begin))
            at += end - begin
    text = json.dumps(header, separators=(',', ':')).encode()
    text += b' ' * (-(8 + len(text)) % 8)
    with open(os.path.join(dst, 'model.safetensors'), 'wb') as out:
        out.write(struct.pack('<Q', len(text)))
        out.write(text)
        for path, begin, size in plan:
            with open(path, 'rb') as f:
                f.seek(begin)
                while size > 0:
                    block = f.read(min(CHUNK, size))
                    out.write(block)
                    size -= len(block)
    names = [n for n in header if n != '__metadata__']
    with open(os.path.join(dst, 'model.safetensors.index.json'), 'w') as f:
        json.dump({'metadata': {'total_size': at}, 'weight_map': {n: 'model.safetensors' for n in names}}, f, indent=2)
    if head and not os.path.exists(os.path.join(src, HEAD_FILES[0])):
        sys.exit(f'{src} holds no {HEAD_FILES[0]}: the cut has no draft head to keep')
    for name in COPIED + (HEAD_FILES if head else ()):
        if os.path.exists(os.path.join(src, name)):
            shutil.copyfile(os.path.join(src, name), os.path.join(dst, name))
    print(f'{dst}: {len(names)} tensors of {blocks} blocks, {at} bytes{", the draft head kept" if head else ""}')


if __name__ == '__main__':
    if len(sys.argv) not in (4, 5) or (len(sys.argv) == 5 and sys.argv[4] != 'head'):
        sys.exit(__doc__ or 'usage: mlx_cut_layers.py <src snapshot dir> <dst dir> <blocks> [head]')
    cut(sys.argv[1], sys.argv[2], int(sys.argv[3]), len(sys.argv) == 5)
