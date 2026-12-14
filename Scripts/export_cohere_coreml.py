#!/usr/bin/env python3
"""Legacy v1 Core ML exporter for Cohere Transcribe 2.0 Nano (superseded).

Sussurro now uses the Whisper Notes v2 Core ML conversion
(`WhisperNotesHQ/cohere-transcribe-2-nano-coreml`, Apache 2.0) via
`Scripts/fetch_cohere_coreml.sh` and `CohereCoreMLInstaller.downloadAndInstall(...)`,
adding 5/15/35 s adaptive encoder shapes, `prefill` + `main` decoder functions,
and 10 ms word-level CTC + boundary alignment. This script is retained only for
legacy v1 reference.

Reads exported fp16/fp32 weights from `~/.cache/cohere-metal/nano` (produced by
`../cohere-metal/tools/export.py`, or `--cohere-metal-dir`) and exports:
  - CohereNanoEncoder.mlpackage  (int8 per-channel, mel [1, 3504, 128] -> cross_k/v [4, 8, 438, 128])
  - CohereNanoDecoder.mlpackage  (int8 per-channel, external token_embed [1, 1, 1024], max_decode_tokens=256)
  - embed_tokens_16384x1024_i8.bin
  - embed_scales_16384_f16.bin
  - dec_rope_cos_256x128_f16.bin
  - dec_rope_sin_256x128_f16.bin
  - mel_filters_128x257_f32.bin
  - tokenizer.json
  - metadata.json
  - LICENSES.md
and optionally packages a deterministic ZIP + SHA-256 manifest for `CohereCoreMLInstaller`.

Usage:
  PYTHONDONTWRITEBYTECODE=1 python3 Scripts/export_cohere_coreml.py \
    --out-dir ./build/cohere-nano-v1 \
    --zip-out ./build/CohereTranscribe2Nano-v1-int8.zip \
    --verify-pytorch /path/to/test.wav
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import shutil
import wave
import zipfile
from pathlib import Path
from typing import Any

T_MEL = 3504
T_ENC = 438
MEL_BINS = 128
N_FFT = 512
N_FREQS = 257
VOCAB_SIZE = 16384
EMBED_DIM = 1024
DECODER_LAYERS = 4
KV_HEADS = 4
CROSS_HEADS = 8
HEAD_DIM = 128
MAX_DECODE_TOKENS = 256
DEFAULT_MODEL_ID = "CohereLabs/cohere-transcribe-2.0-nano"
DEFAULT_COHERE_METAL_DIR = Path(os.environ.get("COHERE_METAL_DIR", Path.home() / ".cache/cohere-metal/nano"))


def _require_torch_numpy() -> tuple[Any, Any]:
    try:
        import numpy as np
        import torch
    except ImportError as exc:
        raise SystemExit(f"Missing torch/numpy dependency ({exc}).") from exc
    return torch, np


def _require_coremltools() -> Any:
    try:
        import coremltools as ct
    except ImportError as exc:
        raise SystemExit(
            f"Missing coremltools>=9.0 dependency for Core ML conversion ({exc})."
        ) from exc
    return ct


class ExportedWeights:
    """Loads fp16/fp32/i8/q4 tensors from `cohere-metal`'s `index.json` + `weights.bin`."""

    def __init__(self, folder: Path = DEFAULT_COHERE_METAL_DIR) -> None:
        torch, np = _require_torch_numpy()
        index_path = folder / "index.json"
        weights_path = folder / "weights.bin"
        if not index_path.exists() or not weights_path.exists():
            raise FileNotFoundError(
                f"Missing exported weights at {folder}. Run `tools/export.py` in ../cohere-metal first."
            )
        meta = json.loads(index_path.read_text(encoding="utf-8"))
        self.folder = folder
        self.config: dict[str, Any] = meta["config"]
        raw = np.memmap(weights_path, dtype=np.uint8, mode="r")
        entries = meta["tensors"]

        def _read(name: str, dtype: Any, shape: list[int]) -> Any:
            return np.frombuffer(
                raw, dtype=dtype, count=int(np.prod(shape)), offset=entries[name]["offset"]
            ).reshape(shape)

        self.tensors: dict[str, Any] = {}
        for name, entry in entries.items():
            shape, kind = entry["shape"], entry["dtype"]
            if kind == "i8":
                arr = _read(name, np.int8, shape).astype(np.float32) * _read(name + ".s", np.float32, [shape[0], 1])
            elif kind == "q4":
                rows, k = shape
                packed = _read(name, np.uint8, [rows, k // 32, 16])
                q = np.concatenate([packed & 15, packed >> 4], axis=-1).astype(np.float32)
                sm = _read(name + ".s", np.float16, [rows, k // 32, 2]).astype(np.float32)
                arr = (q * sm[..., :1] + sm[..., 1:]).reshape(rows, k)
            elif kind in ("f16", "f32"):
                arr = _read(name, np.float16 if kind == "f16" else np.float32, shape).astype(np.float32)
            else:
                raise ValueError(f"{name} has unknown type {kind}")
            self.tensors[name] = torch.from_numpy(arr)

    def __getitem__(self, key: str) -> Any:
        return self.tensors[key]


def _rms_norm(x: Any, weight: Any, eps: float) -> Any:
    torch, _ = _require_torch_numpy()
    return x * torch.rsqrt(x.pow(2).mean(-1, keepdim=True) + eps) * weight


def _apply_rope(x: Any, cos: Any, sin: Any) -> Any:
    torch, _ = _require_torch_numpy()
    half = x.shape[-1] // 2
    x1, x2 = x[..., :half], x[..., half:]
    return x * cos + torch.cat([-x2, x1], dim=-1) * sin


def build_encoder_module(W: ExportedWeights, dtype: Any) -> Any:
    torch, _ = _require_torch_numpy()
    import torch.nn.functional as F

    class EncoderWrapper(torch.nn.Module):
        def __init__(self) -> None:
            super().__init__()
            ec = W.config["encoder"]
            dc = W.config["decoder"]
            self.enc_layers = ec["layers"]
            self.enc_dim = ec["dim"]
            self.enc_heads = ec["heads"]
            self.enc_hd = self.enc_dim // self.enc_heads
            self.enc_eps = float(ec["eps"])
            self.dec_layers = dc["layers"]
            self.dec_heads = dc["heads"]
            self.dec_hd = dc["head_dim"]
            self.dec_eps = float(dc["eps"])

            def reg(name: str, tensor: Any) -> None:
                self.register_buffer(name.replace(".", "__"), tensor.to(dtype).contiguous())

            for name, tensor in W.tensors.items():
                if name.startswith("sub.") or name.startswith("enc.") or (
                    name.startswith("dec.") and (".cross.kv.w" in name or ".cross.kn" in name)
                ):
                    reg(name, tensor)

            inv = 1.0 / (float(ec["rope_theta"]) ** (torch.arange(0, self.enc_hd, 2, dtype=torch.float32) / self.enc_hd))
            pos = torch.arange(T_ENC, dtype=torch.float32)[:, None] * inv[None]
            freqs = torch.cat([pos, pos], dim=-1)
            self.register_buffer("enc_rope_cos", freqs.cos()[None, None, :, :].to(dtype))
            self.register_buffer("enc_rope_sin", freqs.sin()[None, None, :, :].to(dtype))

        def buf(self, name: str) -> Any:
            return getattr(self, name.replace(".", "__"))

        def forward(
            self,
            mel: Any,
            sub_mask1: Any,
            sub_mask2: Any,
            sub_mask3: Any,
            enc_mask: Any,
        ) -> tuple[Any, Any]:
            x = mel.unsqueeze(1)  # [1, 1, T_MEL, 128]
            x = F.silu(F.conv2d(x, self.buf("sub.conv0.w").reshape(256, 1, 3, 3), self.buf("sub.conv0.b"), stride=2, padding=1))
            x = x * sub_mask1
            for idx, sm in (("1", sub_mask2), ("2", sub_mask3)):
                x = F.conv2d(x, self.buf(f"sub.dw{idx}.w").reshape(256, 1, 3, 3), self.buf(f"sub.dw{idx}.b"), stride=2, padding=1, groups=256)
                x = F.silu(F.conv2d(x, self.buf(f"sub.pw{idx}.w").reshape(256, 256, 1, 1), self.buf(f"sub.pw{idx}.b")))
                x = x * sm
            # [1, 256, 438, 16] -> [1, 438, 16 * 256]
            x = x.permute(0, 2, 3, 1).reshape(1, T_ENC, -1)
            x = F.linear(x, self.buf("sub.out.w"), self.buf("sub.out.b"))
            enc_mask_col = enc_mask.unsqueeze(-1)
            x = x * enc_mask_col
            attn_bias = (1.0 - enc_mask[:, None, None, :]) * (-10000.0)
            scale = self.enc_hd ** -0.5

            for i in range(self.enc_layers):
                p = f"enc.{i}."
                h = F.linear(_rms_norm(x, self.buf(p + "norm_feed_forward1"), self.enc_eps), self.buf(p + "ff1.gu.w"), self.buf(p + "ff1.gu.b"))
                g, u = h.chunk(2, dim=-1)
                x = x + 0.5 * F.linear(F.silu(g) * u, self.buf(p + "ff1.down.w"), self.buf(p + "ff1.down.b"))

                h = F.linear(_rms_norm(x, self.buf(p + "norm_self_att"), self.enc_eps), self.buf(p + "attn.qkv.w"))
                q, k, v = (t.reshape(1, T_ENC, self.enc_heads, self.enc_hd).transpose(1, 2) for t in h.chunk(3, dim=-1))
                q = _apply_rope(_rms_norm(q, self.buf(p + "attn.qn"), self.enc_eps), self.enc_rope_cos, self.enc_rope_sin)
                k = _apply_rope(_rms_norm(k, self.buf(p + "attn.kn"), self.enc_eps), self.enc_rope_cos, self.enc_rope_sin)
                scores = torch.matmul(q, k.transpose(-1, -2)) * scale + attn_bias
                a = torch.matmul(torch.softmax(scores.float(), dim=-1).to(dtype), v)
                x = x + F.linear(a.transpose(1, 2).reshape(1, T_ENC, self.enc_dim), self.buf(p + "attn.o.w"), self.buf(p + "attn.o.b"))

                h = F.linear(_rms_norm(x, self.buf(p + "norm_conv"), self.enc_eps), self.buf(p + "conv.pw1.w"), self.buf(p + "conv.pw1.b"))
                cg = (h[..., : self.enc_dim] * torch.sigmoid(h[..., self.enc_dim:])) * enc_mask_col
                cg = F.conv1d(cg.transpose(1, 2), self.buf(p + "conv.dw.w")[:, None, :], self.buf(p + "conv.dw.b"), padding=4, groups=self.enc_dim).transpose(1, 2)
                x = x + F.linear(F.silu(cg), self.buf(p + "conv.pw2.w"), self.buf(p + "conv.pw2.b"))

                h = F.linear(_rms_norm(x, self.buf(p + "norm_feed_forward2"), self.enc_eps), self.buf(p + "ff2.gu.w"), self.buf(p + "ff2.gu.b"))
                g, u = h.chunk(2, dim=-1)
                x = x + 0.5 * F.linear(F.silu(g) * u, self.buf(p + "ff2.down.w"), self.buf(p + "ff2.down.b"))
                x = x * enc_mask_col

            enc = _rms_norm(x, self.buf("enc.out_norm"), self.enc_eps) * enc_mask_col
            ks, vs = [], []
            for i in range(self.dec_layers):
                kv = F.linear(enc, self.buf(f"dec.{i}.cross.kv.w"))
                k, v = (t.reshape(1, T_ENC, self.dec_heads, self.dec_hd).transpose(1, 2) for t in kv.chunk(2, dim=-1))
                k = _rms_norm(k, self.buf(f"dec.{i}.cross.kn"), self.dec_eps)
                ks.append(k)
                vs.append(v)
            return torch.cat(ks, dim=0), torch.cat(vs, dim=0)

    return EncoderWrapper().eval()


def build_decoder_module(W: ExportedWeights, dtype: Any) -> Any:
    torch, _ = _require_torch_numpy()
    import torch.nn.functional as F

    class DecoderStepWrapper(torch.nn.Module):
        def __init__(self) -> None:
            super().__init__()
            dc = W.config["decoder"]
            self.dec_layers = dc["layers"]
            self.heads = dc["heads"]
            self.kv_heads = dc["kv_heads"]
            self.gqa_rep = self.heads // self.kv_heads
            self.hd = dc["head_dim"]
            self.eps = float(dc["eps"])

            for name, tensor in W.tensors.items():
                if name.startswith("dec.") and not name.endswith(".s") and ".cross.kv.w" not in name and ".cross.kn" not in name:
                    self.register_buffer(name.replace(".", "__"), tensor.to(dtype).contiguous())

        def buf(self, name: str) -> Any:
            return getattr(self, name.replace(".", "__"))

        def forward(
            self,
            token_embed: Any,
            rope_cos: Any,
            rope_sin: Any,
            self_k_cache: Any,
            self_v_cache: Any,
            self_attn_bias: Any,
            cross_k: Any,
            cross_v: Any,
            cross_attn_bias: Any,
        ) -> tuple[Any, Any, Any]:
            x = token_embed
            scale = self.hd ** -0.5
            new_ks, new_vs = [], []

            for i in range(self.dec_layers):
                p = f"dec.{i}."
                h = F.linear(_rms_norm(x, self.buf(p + "input_layernorm"), self.eps), self.buf(p + "self.qkv.w"))
                q, k, v = h.split([self.heads * self.hd, self.kv_heads * self.hd, self.kv_heads * self.hd], dim=-1)
                q = _apply_rope(_rms_norm(q.reshape(1, 1, self.heads, self.hd).transpose(1, 2), self.buf(p + "self.qn"), self.eps), rope_cos, rope_sin)
                k = _apply_rope(_rms_norm(k.reshape(1, 1, self.kv_heads, self.hd).transpose(1, 2), self.buf(p + "self.kn"), self.eps), rope_cos, rope_sin)
                v = v.reshape(1, 1, self.kv_heads, self.hd).transpose(1, 2)
                new_ks.append(k.squeeze(0))
                new_vs.append(v.squeeze(0))

                kk = torch.cat([self_k_cache[i : i + 1], k], dim=2).repeat_interleave(self.gqa_rep, dim=1)
                vv = torch.cat([self_v_cache[i : i + 1], v], dim=2).repeat_interleave(self.gqa_rep, dim=1)
                s = torch.matmul(q, kk.transpose(-1, -2)) * scale + self_attn_bias
                a = torch.matmul(torch.softmax(s.float(), dim=-1).to(dtype), vv)
                x = x + F.linear(a.transpose(1, 2).reshape(1, 1, self.heads * self.hd), self.buf(p + "self.o.w"))

                qc = _rms_norm(
                    F.linear(_rms_norm(x, self.buf(p + "post_attention_layernorm"), self.eps), self.buf(p + "cross.q.w"))
                    .reshape(1, 1, self.heads, self.hd)
                    .transpose(1, 2),
                    self.buf(p + "cross.qn"),
                    self.eps,
                )
                sc = torch.matmul(qc, cross_k[i : i + 1].transpose(-1, -2)) * scale + cross_attn_bias
                ac = torch.matmul(torch.softmax(sc.float(), dim=-1).to(dtype), cross_v[i : i + 1])
                x = x + F.linear(ac.transpose(1, 2).reshape(1, 1, self.heads * self.hd), self.buf(p + "cross.o.w"))

                mh = F.linear(_rms_norm(x, self.buf(p + "final_layernorm"), self.eps), self.buf(p + "mlp.gu.w"))
                mg, mu = mh.chunk(2, dim=-1)
                x = x + F.linear(F.silu(mg) * mu, self.buf(p + "mlp.down.w"))

            head_weight = self.buf("dec.head.w") if hasattr(self, "dec__head__w") else self.buf("dec.embed")
            logits = F.linear(_rms_norm(x, self.buf("dec.norm"), self.eps), head_weight).reshape(VOCAB_SIZE)
            return torch.stack(new_ks, dim=0), torch.stack(new_vs, dim=0), logits

    return DecoderStepWrapper().eval()


def export_sidecars(W: ExportedWeights, cohere_dir: Path, out_dir: Path) -> dict[str, Any]:
    torch, np = _require_torch_numpy()

    with torch.no_grad():
        emb = W["dec.embed"].to(torch.float32)
        assert tuple(emb.shape) == (VOCAB_SIZE, EMBED_DIM), f"unexpected dec.embed shape {tuple(emb.shape)}"
        max_abs = emb.abs().amax(dim=1, keepdim=True).clamp(min=1e-8)
        scales = (max_abs / 127.0).squeeze(1)
        quant = torch.round(emb / (max_abs / 127.0)).clamp(-127, 127).to(torch.int8)

    (out_dir / "embed_tokens_16384x1024_i8.bin").write_bytes(quant.numpy().tobytes())
    (out_dir / "embed_scales_16384_f16.bin").write_bytes(scales.to(torch.float16).numpy().tobytes())

    theta = float(W.config["decoder"]["rope_theta"])
    inv_freq = 1.0 / (theta ** (np.arange(0, HEAD_DIM, 2, dtype=np.float32) / HEAD_DIM))
    positions = np.arange(MAX_DECODE_TOKENS, dtype=np.float32)[:, None]
    freqs = positions * inv_freq[None, :]
    emb_freqs = np.concatenate([freqs, freqs], axis=-1)
    (out_dir / "dec_rope_cos_256x128_f16.bin").write_bytes(np.cos(emb_freqs).astype(np.float16).tobytes())
    (out_dir / "dec_rope_sin_256x128_f16.bin").write_bytes(np.sin(emb_freqs).astype(np.float16).tobytes())

    mel_filters = W["mel.filters"].numpy().astype(np.float32)
    assert mel_filters.shape == (MEL_BINS, N_FREQS), f"unexpected mel.filters shape {mel_filters.shape}"
    (out_dir / "mel_filters_128x257_f32.bin").write_bytes(mel_filters.tobytes())

    tokenizer_src = cohere_dir / "tokenizer.json"
    if not tokenizer_src.exists():
        vocab_src = cohere_dir / "vocab.json"
        if not vocab_src.exists():
            raise FileNotFoundError(f"Missing tokenizer.json (or vocab.json) in {cohere_dir}")
        vocab_list = json.loads(vocab_src.read_text(encoding="utf-8"))
        vocab_map = {tok: idx for idx, tok in enumerate(vocab_list)}
        (out_dir / "tokenizer.json").write_text(json.dumps({"model": {"vocab": vocab_map}}, ensure_ascii=False), encoding="utf-8")
    else:
        shutil.copy2(tokenizer_src, out_dir / "tokenizer.json")

    (out_dir / "LICENSES.md").write_text(
        "# Cohere Transcribe 2.0 Nano\n\n"
        "- Model: CohereLabs/cohere-transcribe-2.0-nano\n"
        "- License: Apache License 2.0\n",
        encoding="utf-8",
    )

    metadata = {
        "model_id": DEFAULT_MODEL_ID,
        "t_mel": T_MEL,
        "t_enc": T_ENC,
        "mel_bins": MEL_BINS,
        "vocab_size": VOCAB_SIZE,
        "embed_dim": EMBED_DIM,
        "decoder_layers": DECODER_LAYERS,
        "kv_heads": KV_HEADS,
        "cross_heads": CROSS_HEADS,
        "head_dim": HEAD_DIM,
        "max_decode_tokens": MAX_DECODE_TOKENS,
        "quantization": "int8_per_channel",
    }
    (out_dir / "metadata.json").write_text(json.dumps(metadata, indent=2) + "\n", encoding="utf-8")
    return metadata


def export_coreml_models(W: ExportedWeights, out_dir: Path) -> None:
    torch, _ = _require_torch_numpy()
    ct = _require_coremltools()
    import coremltools.optimize as cto

    dtype = torch.float32
    opt_cfg = cto.coreml.OptimizationConfig(
        global_config=cto.coreml.OpLinearQuantizerConfig(
            mode="linear_symmetric",
            dtype="int8",
            granularity="per_channel",
        )
    )

    enc_module = build_encoder_module(W, dtype)
    enc_inputs = (
        torch.zeros(1, T_MEL, MEL_BINS, dtype=dtype),
        torch.ones(1, 1, T_MEL // 2, 1, dtype=dtype),
        torch.ones(1, 1, T_MEL // 4, 1, dtype=dtype),
        torch.ones(1, 1, T_MEL // 8, 1, dtype=dtype),
        torch.ones(1, T_ENC, dtype=dtype),
    )
    with torch.no_grad():
        traced_enc = torch.jit.trace(enc_module, enc_inputs)
    ml_enc = ct.convert(
        traced_enc,
        inputs=[
            ct.TensorType(name="mel", shape=(1, T_MEL, MEL_BINS), dtype=ct.converters.mil.mil.types.fp16),
            ct.TensorType(name="sub_mask1", shape=(1, 1, T_MEL // 2, 1), dtype=ct.converters.mil.mil.types.fp16),
            ct.TensorType(name="sub_mask2", shape=(1, 1, T_MEL // 4, 1), dtype=ct.converters.mil.mil.types.fp16),
            ct.TensorType(name="sub_mask3", shape=(1, 1, T_MEL // 8, 1), dtype=ct.converters.mil.mil.types.fp16),
            ct.TensorType(name="enc_mask", shape=(1, T_ENC), dtype=ct.converters.mil.mil.types.fp16),
        ],
        outputs=[
            ct.TensorType(name="cross_k", dtype=ct.converters.mil.mil.types.fp16),
            ct.TensorType(name="cross_v", dtype=ct.converters.mil.mil.types.fp16),
        ],
        minimum_deployment_target=ct.target.iOS18,
        compute_precision=ct.precision.FLOAT16,
    )
    ml_enc = cto.coreml.linear_quantize_weights(ml_enc, config=opt_cfg)
    ml_enc.save(str(out_dir / "CohereNanoEncoder.mlpackage"))

    dec_module = build_decoder_module(W, dtype)
    dec_inputs = (
        torch.zeros(1, 1, EMBED_DIM, dtype=dtype),
        torch.ones(1, 1, 1, HEAD_DIM, dtype=dtype),
        torch.zeros(1, 1, 1, HEAD_DIM, dtype=dtype),
        torch.zeros(DECODER_LAYERS, KV_HEADS, MAX_DECODE_TOKENS, HEAD_DIM, dtype=dtype),
        torch.zeros(DECODER_LAYERS, KV_HEADS, MAX_DECODE_TOKENS, HEAD_DIM, dtype=dtype),
        torch.zeros(1, 1, 1, MAX_DECODE_TOKENS + 1, dtype=dtype),
        torch.zeros(DECODER_LAYERS, CROSS_HEADS, T_ENC, HEAD_DIM, dtype=dtype),
        torch.zeros(DECODER_LAYERS, CROSS_HEADS, T_ENC, HEAD_DIM, dtype=dtype),
        torch.zeros(1, 1, 1, T_ENC, dtype=dtype),
    )
    with torch.no_grad():
        traced_dec = torch.jit.trace(dec_module, dec_inputs)
    ml_dec = ct.convert(
        traced_dec,
        inputs=[
            ct.TensorType(name="token_embed", shape=(1, 1, EMBED_DIM), dtype=ct.converters.mil.mil.types.fp16),
            ct.TensorType(name="rope_cos", shape=(1, 1, 1, HEAD_DIM), dtype=ct.converters.mil.mil.types.fp16),
            ct.TensorType(name="rope_sin", shape=(1, 1, 1, HEAD_DIM), dtype=ct.converters.mil.mil.types.fp16),
            ct.TensorType(name="self_k_cache", shape=(DECODER_LAYERS, KV_HEADS, MAX_DECODE_TOKENS, HEAD_DIM), dtype=ct.converters.mil.mil.types.fp16),
            ct.TensorType(name="self_v_cache", shape=(DECODER_LAYERS, KV_HEADS, MAX_DECODE_TOKENS, HEAD_DIM), dtype=ct.converters.mil.mil.types.fp16),
            ct.TensorType(name="self_attn_bias", shape=(1, 1, 1, MAX_DECODE_TOKENS + 1), dtype=ct.converters.mil.mil.types.fp16),
            ct.TensorType(name="cross_k", shape=(DECODER_LAYERS, CROSS_HEADS, T_ENC, HEAD_DIM), dtype=ct.converters.mil.mil.types.fp16),
            ct.TensorType(name="cross_v", shape=(DECODER_LAYERS, CROSS_HEADS, T_ENC, HEAD_DIM), dtype=ct.converters.mil.mil.types.fp16),
            ct.TensorType(name="cross_attn_bias", shape=(1, 1, 1, T_ENC), dtype=ct.converters.mil.mil.types.fp16),
        ],
        outputs=[
            ct.TensorType(name="new_self_k", dtype=ct.converters.mil.mil.types.fp16),
            ct.TensorType(name="new_self_v", dtype=ct.converters.mil.mil.types.fp16),
            ct.TensorType(name="logits", dtype=ct.converters.mil.mil.types.fp16),
        ],
        minimum_deployment_target=ct.target.iOS18,
        compute_precision=ct.precision.FLOAT16,
    )
    ml_dec = cto.coreml.linear_quantize_weights(ml_dec, config=opt_cfg)
    ml_dec.save(str(out_dir / "CohereNanoDecoder.mlpackage"))


def verify_pytorch_equivalence(W: ExportedWeights, wav_path: Path, language: str = "en", mode: str = "clean") -> None:
    """Proves token-for-token equivalence between our Core ML wrapper modules and `cohere-metal/tools/reference.py`."""
    import sys

    torch, np = _require_torch_numpy()
    tools_dir = Path(__file__).resolve().parents[2] / "cohere-metal" / "tools"
    sys.path.insert(0, str(tools_dir))
    import reference as ref  # type: ignore

    with wave.open(str(wav_path), "rb") as wf:
        audio = np.frombuffer(wf.readframes(wf.getnframes()), dtype="<i2").astype(np.float32) / 32768.0

    ref_weights = ref.Weights(W.folder)
    feats = ref.mel(ref_weights, audio)
    valid_mel = feats.shape[0]
    assert valid_mel <= T_MEL, f"wav exceeds 35 s ({valid_mel} frames)"
    prompt = list(W.config["prompts"][language][mode])
    ref_enc = ref.encoder(ref_weights, feats)
    ref_tokens = ref.decode(ref_weights, ref_enc, prompt)

    enc_mod = build_encoder_module(W, torch.float32)
    dec_mod = build_decoder_module(W, torch.float32)

    l1 = (valid_mel + 2 - 3) // 2 + 1
    l2 = (l1 + 2 - 3) // 2 + 1
    l3 = (l2 + 2 - 3) // 2 + 1
    mel_pad = torch.zeros(1, T_MEL, MEL_BINS, dtype=torch.float32)
    mel_pad[0, :valid_mel] = feats
    m1 = torch.zeros(1, 1, T_MEL // 2, 1); m1[0, 0, :l1, 0] = 1.0
    m2 = torch.zeros(1, 1, T_MEL // 4, 1); m2[0, 0, :l2, 0] = 1.0
    m3 = torch.zeros(1, 1, T_MEL // 8, 1); m3[0, 0, :l3, 0] = 1.0
    em = torch.zeros(1, T_ENC); em[0, :l3] = 1.0

    with torch.no_grad():
        cross_k, cross_v = enc_mod(mel_pad, m1, m2, m3, em)
        cb = torch.full((1, 1, 1, T_ENC), -10000.0)
        cb[0, 0, 0, :l3] = 0.0
        sk = torch.zeros(DECODER_LAYERS, KV_HEADS, MAX_DECODE_TOKENS, HEAD_DIM)
        sv = torch.zeros(DECODER_LAYERS, KV_HEADS, MAX_DECODE_TOKENS, HEAD_DIM)

        theta = float(W.config["decoder"]["rope_theta"])
        inv = 1.0 / (theta ** (torch.arange(0, HEAD_DIM, 2, dtype=torch.float32) / HEAD_DIM))
        pos = torch.arange(MAX_DECODE_TOKENS, dtype=torch.float32)[:, None] * inv[None]
        rope_cos_all = torch.cat([pos, pos], dim=-1).cos()
        rope_sin_all = torch.cat([pos, pos], dim=-1).sin()

        wrap_tokens = list(prompt)
        last_logits = None
        for step, tid in enumerate(prompt):
            sb = torch.full((1, 1, 1, MAX_DECODE_TOKENS + 1), -10000.0)
            sb[0, 0, 0, :step] = 0.0
            sb[0, 0, 0, MAX_DECODE_TOKENS] = 0.0
            nk, nv, last_logits = dec_mod(
                W["dec.embed"][tid].reshape(1, 1, EMBED_DIM),
                rope_cos_all[step].reshape(1, 1, 1, HEAD_DIM),
                rope_sin_all[step].reshape(1, 1, 1, HEAD_DIM),
                sk,
                sv,
                sb,
                cross_k,
                cross_v,
                cb,
            )
            sk[:, :, step, :] = nk[:, :, 0, :]
            sv[:, :, step, :] = nv[:, :, 0, :]

        nxt = int(last_logits.argmax())
        step = len(prompt)
        while nxt != W.config["eos"] and step < MAX_DECODE_TOKENS:
            wrap_tokens.append(nxt)
            sb = torch.full((1, 1, 1, MAX_DECODE_TOKENS + 1), -10000.0)
            sb[0, 0, 0, :step] = 0.0
            sb[0, 0, 0, MAX_DECODE_TOKENS] = 0.0
            nk, nv, logits = dec_mod(
                W["dec.embed"][nxt].reshape(1, 1, EMBED_DIM),
                rope_cos_all[step].reshape(1, 1, 1, HEAD_DIM),
                rope_sin_all[step].reshape(1, 1, 1, HEAD_DIM),
                sk,
                sv,
                sb,
                cross_k,
                cross_v,
                cb,
            )
            sk[:, :, step, :] = nk[:, :, 0, :]
            sv[:, :, step, :] = nv[:, :, 0, :]
            nxt = int(logits.argmax())
            step += 1
        if nxt == W.config["eos"]:
            wrap_tokens.append(nxt)

    assert wrap_tokens == ref_tokens, f"Mismatch!\nref:  {ref_tokens}\nwrap: {wrap_tokens}"
    print(f"PASS: Core ML PyTorch wrapper matches reference.py token-for-token ({len(ref_tokens)} tokens)")


def build_deterministic_zip(out_dir: Path, zip_path: Path) -> tuple[int, str]:
    zip_path.parent.mkdir(parents=True, exist_ok=True)
    fixed_time = (2026, 1, 1, 0, 0, 0)
    files = sorted(p for p in out_dir.rglob("*") if p.is_file())
    with zipfile.ZipFile(zip_path, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=6) as zf:
        for file_path in files:
            rel = file_path.relative_to(out_dir).as_posix()
            info = zipfile.ZipInfo(rel, date_time=fixed_time)
            info.compress_type = zipfile.ZIP_DEFLATED
            info.external_attr = 0o100644 << 16
            zf.writestr(info, file_path.read_bytes())

    h = hashlib.sha256()
    with zip_path.open("rb") as fh:
        while chunk := fh.read(1 << 20):
            h.update(chunk)
    return zip_path.stat().st_size, h.hexdigest()


def main() -> None:
    parser = argparse.ArgumentParser(description="Export Cohere Transcribe 2.0 Nano to Core ML int8 bundle.")
    parser.add_argument("--cohere-metal-dir", type=Path, default=DEFAULT_COHERE_METAL_DIR)
    parser.add_argument("--out-dir", type=Path, default=None)
    parser.add_argument("--zip-out", type=Path, default=None)
    parser.add_argument("--verify-pytorch", type=Path, default=None, help="Path to 16 kHz mono WAV to check token parity.")
    parser.add_argument("--language", default="en")
    parser.add_argument("--mode", default="clean")
    args = parser.parse_args()

    W = ExportedWeights(args.cohere_metal_dir)
    if args.verify_pytorch is not None:
        verify_pytorch_equivalence(W, args.verify_pytorch, language=args.language, mode=args.mode)
        if args.out_dir is None:
            return

    if args.out_dir is None:
        parser.error("--out-dir is required unless only --verify-pytorch is passed.")

    args.out_dir.mkdir(parents=True, exist_ok=True)
    export_sidecars(W, args.cohere_metal_dir, args.out_dir)
    export_coreml_models(W, args.out_dir)

    if args.zip_out:
        byte_len, digest = build_deterministic_zip(args.out_dir, args.zip_out)
        manifest = {"asset": args.zip_out.name, "bytes": byte_len, "sha256": digest}
        (args.out_dir / "release-manifest.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
        print(json.dumps(manifest, indent=2))


if __name__ == "__main__":
    main()
