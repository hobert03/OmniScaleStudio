#!/usr/bin/env python3
from __future__ import annotations
"""
OmniScale Studio - Universal LoRA / IC-LoRA Adapter Helper (Apple Silicon MPS).
Supports:
- Parsing `--lora-json` payloads passed by OmniScaleCore across LTX, RelayVSR, ReCaVSR, FlashVSR+, SeedVR2, and SVFR.
- Emitting native upstream CLI flags (`--detailing-lora`, `--lora-paths`, `--lora-scale`, `--lora`) based on probed `--help`.
- Merging / fusing standard Kohya / Diffusers / LyCORIS / PEFT `.safetensors` LoRA weights (`W + scale * alpha/rank * (B @ A)`)
  cleanly onto PyTorch models on Apple Silicon MPS / CPU when running inside custom Python bridges.
- 100% read-only `.app` safe (all caches redirected to ~/Library/Caches/OmniScaleStudio/).
"""

import json
import os
from dataclasses import dataclass
from pathlib import Path
from typing import Iterable


@dataclass
class LoRASpec:
    name: str
    path: str
    strength: float = 0.8
    role: str = "detailer"
    trigger: str = ""
    fuse: bool = True

    @property
    def is_local_file(self) -> bool:
        p = Path(self.path).expanduser()
        return p.exists() and p.is_file()


def parse_lora_json(raw_json: str | None) -> list[LoRASpec]:
    if not raw_json or not raw_json.strip():
        return []
    try:
        items = json.loads(raw_json)
    except json.JSONDecodeError as exc:
        print(f"⚠️ [LoRA] 無法解析 --lora-json：{exc}", flush=True)
        return []
    if not isinstance(items, list):
        return []
    result: list[LoRASpec] = []
    for entry in items:
        if not isinstance(entry, dict):
            continue
        path = str(entry.get("path", "")).strip()
        if not path:
            continue
        strength = max(0.0, min(2.0, float(entry.get("strength", 0.8))))
        if strength <= 0.001:
            continue
        name = str(entry.get("name", "")).strip() or Path(path).stem
        result.append(
            LoRASpec(
                name=name,
                path=str(Path(path).expanduser()) if path.startswith(("~", "/")) else path,
                strength=strength,
                role=str(entry.get("role", "detailer")),
                trigger=str(entry.get("trigger", "")).strip(),
                fuse=bool(entry.get("fuse", True)),
            )
        )
    return result


def validate_and_log_loras(loras: list[LoRASpec], engine_label: str) -> list[LoRASpec]:
    valid: list[LoRASpec] = []
    for item in loras:
        p = Path(item.path)
        looks_like_hf_id = ("/" in item.path and not item.path.startswith("/") and not p.suffix)
        if p.exists() or looks_like_hf_id:
            valid.append(item)
            print(
                f"🧩 [{engine_label} · LoRA] 已掛載：{item.name} (強度={item.strength:.2f} · 角色={item.role}"
                f"{' · MPS 融合' if item.fuse else ''})",
                flush=True,
            )
        else:
            print(f"⚠️ [{engine_label} · LoRA] 找不到權重檔（已略過）：{item.path}", flush=True)
    return valid


def merge_trigger_prompts(base_prompt: str, loras: Iterable[LoRASpec]) -> str:
    parts = [base_prompt.strip()] if base_prompt and base_prompt.strip() else []
    for item in loras:
        if item.trigger and item.trigger.lower() not in " ".join(parts).lower():
            parts.append(item.trigger)
    return ", ".join(parts)


def build_lora_cli_args(loras: list[LoRASpec], help_text: str) -> list[str]:
    """Maps unified OmniScale LoRA specs to whichever CLI flags an upstream script supports."""
    if not loras:
        return []
    args: list[str] = []

    # 1. Dedicated LTX-2.5 DFR / IC-LoRA detailing flag
    detailing = next((l for l in loras if l.role in {"ic_lora_upscaler", "detailer"}), None)
    if detailing and "--detailing-lora" in help_text:
        args += ["--detailing-lora", detailing.path]
    elif detailing and "--detailing_lora" in help_text:
        args += ["--detailing_lora", detailing.path]

    # 2. Multi-LoRA or single-LoRA path/scale flags
    if "--lora-paths" in help_text:
        args += ["--lora-paths", *[l.path for l in loras]]
    elif "--lora_paths" in help_text:
        args += ["--lora_paths", *[l.path for l in loras]]
    elif "--lora-path" in help_text:
        args += ["--lora-path", loras[0].path]
    elif "--lora_path" in help_text:
        args += ["--lora_path", loras[0].path]
    elif "--lora" in help_text and "--detailing-lora" not in args:
        # LTX-2 pipelines often accept `--lora <path> <strength>` or `--lora <path>`
        for l in loras:
            args += ["--lora", l.path]

    if "--lora-scales" in help_text:
        args += ["--lora-scales", *[f"{l.strength:.2f}" for l in loras]]
    elif "--lora-scale" in help_text:
        args += ["--lora-scale", f"{loras[0].strength:.2f}"]
    elif "--lora_scale" in help_text:
        args += ["--lora_scale", f"{loras[0].strength:.2f}"]
    elif "--lora-weight" in help_text:
        args += ["--lora-weight", f"{loras[0].strength:.2f}"]

    return args


def build_lora_env_overlay(loras: list[LoRASpec]) -> dict[str, str]:
    """Exports structured LoRA env vars so custom hooks / Comfy / diffusers adapters can read them too."""
    if not loras:
        return {}
    payload = [
        {
            "name": l.name,
            "path": l.path,
            "strength": l.strength,
            "role": l.role,
            "trigger": l.trigger,
            "fuse": l.fuse,
        }
        for l in loras
    ]
    return {
        "OMNISCALE_LORA_JSON": json.dumps(payload, ensure_ascii=False),
        "OMNISCALE_LORA_PATHS": os.pathsep.join(l.path for l in loras),
        "OMNISCALE_LORA_SCALES": ",".join(f"{l.strength:.3f}" for l in loras),
    }


def apply_safetensors_lora_to_torch_model(model, loras: list[LoRASpec], device: str = "cpu") -> int:
    """
    Optional in-process LoRA weight fusion for diffusers / PyTorch modules on Apple Silicon MPS:
    Supports standard `.safetensors` pairs (`lora_A`/`lora_B` and `lora_down`/`lora_up`) with optional `.alpha`.
    Returns the number of matched linear/conv weight tensors fused.
    """
    if not loras:
        return 0
    import torch

    try:
        from safetensors.torch import load_file as load_safetensors
    except ImportError:
        load_safetensors = None

    named_params = dict(model.named_parameters())
    fused_count = 0

    for spec in loras:
        p = Path(spec.path)
        if not p.is_file():
            continue
        if p.suffix.lower() == ".safetensors" and load_safetensors is not None:
            sd = load_safetensors(str(p), device="cpu")
        else:
            raw = torch.load(str(p), map_location="cpu", weights_only=True)
            sd = raw.get("state_dict", raw) if isinstance(raw, dict) else {}

        # Group down/A and up/B tensors by base module key
        pairs: dict[str, dict[str, object]] = {}
        for key, tensor in sd.items():
            for suffix, slot in (
                (".lora_down.weight", "down"),
                (".lora_up.weight", "up"),
                (".lora_A.weight", "down"),
                (".lora_B.weight", "up"),
                (".lora_A.default.weight", "down"),
                (".lora_B.default.weight", "up"),
                (".alpha", "alpha"),
            ):
                if key.endswith(suffix):
                    base = key[: -len(suffix)]
                    pairs.setdefault(base, {})[slot] = tensor
                    break

        with torch.no_grad():
            for base, entry in pairs.items():
                down = entry.get("down")
                up = entry.get("up")
                if down is None or up is None:
                    continue
                rank = float(down.shape[0])
                alpha_t = entry.get("alpha")
                alpha = float(alpha_t.item()) if alpha_t is not None else rank
                scale = (alpha / max(1.0, rank)) * spec.strength

                # Normalize diffusers / kohya prefixes to match target parameter key
                candidates = [
                    f"{base}.weight",
                    f"{base.replace('diffusion_model.', '')}.weight",
                    f"{base.replace('transformer.', '')}.weight",
                    f"{base.replace('_', '.')}.weight",
                ]
                target_param = None
                for cand in candidates:
                    if cand in named_params:
                        target_param = named_params[cand]
                        break
                if target_param is None:
                    continue

                down_f = down.to(dtype=torch.float32)
                up_f = up.to(dtype=torch.float32)
                if down_f.ndim == 4 and up_f.ndim == 4:
                    delta = torch.einsum("oi...,ij...->oj...", up_f, down_f)
                else:
                    delta = up_f @ down_f
                if delta.shape == target_param.shape:
                    target_param.add_(delta.to(device=target_param.device, dtype=target_param.dtype) * scale)
                    fused_count += 1

    return fused_count
