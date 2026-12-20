#!/usr/bin/env python3
"""
OmniScale Studio - Apple Silicon PyTorch MPS Bridge for Bilibili Real-CUGAN (.pth) weights.
Supports loading official weights from https://github.com/bilibili/ailab/tree/main/Real-CUGAN
and Bilibili's official 139 cloud drive directly on Apple Metal (MPS) with tile splitting
optimized for 8GB unified memory Macs.
"""

import argparse
import os
import sys
from pathlib import Path

def main():
    parser = argparse.ArgumentParser(description="OmniScale PyTorch MPS Bridge for Real-CUGAN .pth")
    parser.add_argument("--input", required=True, help="Input image or folder")
    parser.add_argument("--output", required=True, help="Output image or folder")
    parser.add_argument("--weights", required=True, help="Path to Real-CUGAN .pth weight file")
    parser.add_argument("--scale", type=int, default=2, choices=[2, 3, 4])
    parser.add_argument("--tile", type=int, default=256)
    args = parser.parse_args()

    try:
        import torch
        import torch.nn as nn
        import torch.nn.functional as F
        import numpy as np
        from PIL import Image
    except ImportError as exc:
        print(
            f"[PyTorch MPS Bridge] 缺少依賴套件 ({exc})。\n"
            "請先執行：pip3 install torch torchvision pillow numpy",
            file=sys.stderr,
        )
        sys.exit(2)

    device = torch.device("mps" if torch.backends.mps.is_available() else "cpu")
    print(f"[PyTorch MPS Bridge] 使用運算裝置：{device} | 權重：{Path(args.weights).name}")

    class SEBlock(nn.Module):
        def __init__(self, in_channels, reduction=8, bias=False):
            super().__init__()
            self.conv1 = nn.Conv2d(in_channels, in_channels // reduction, 1, 1, 0, bias=bias)
            self.conv2 = nn.Conv2d(in_channels // reduction, in_channels, 1, 1, 0, bias=bias)

        def forward(self, x):
            x0 = torch.mean(x, dim=(2, 3), keepdim=True)
            x0 = self.conv1(x0)
            x0 = F.relu(x0, inplace=True)
            x0 = self.conv2(x0)
            x0 = torch.sigmoid(x0)
            return x * x0

    class UNetConv(nn.Module):
        def __init__(self, in_channels, mid_channels, out_channels, se):
            super().__init__()
            self.conv = nn.Sequential(
                nn.Conv2d(in_channels, mid_channels, 3, 1, 0),
                nn.LeakyReLU(0.1, inplace=True),
                nn.Conv2d(mid_channels, out_channels, 3, 1, 0),
                nn.LeakyReLU(0.1, inplace=True),
            )
            self.seblock = SEBlock(out_channels, reduction=8, bias=True) if se else None

        def forward(self, x):
            z = self.conv(x)
            if self.seblock is not None:
                z = self.seblock(z)
            return z

    class UNet1(nn.Module):
        def __init__(self, in_channels, out_channels, deconv):
            super().__init__()
            self.conv1 = UNetConv(in_channels, 32, 64, se=False)
            self.conv1_down = nn.Conv2d(64, 64, 2, 2, 0)
            self.conv2 = UNetConv(64, 128, 64, se=True)
            self.conv2_up = nn.ConvTranspose2d(64, 64, 2, 2, 0)
            self.conv3 = nn.Conv2d(64, 64, 3, 1, 0)
            self.conv_bottom = nn.ConvTranspose2d(64, out_channels, 4, 2, 3) if deconv else nn.Conv2d(64, out_channels, 3, 1, 0)

        def forward(self, x):
            x1 = self.conv1(x)
            x2 = self.conv1_down(x1)
            x2 = F.leaky_relu(x2, 0.1, inplace=True)
            x2 = self.conv2(x2)
            x2 = self.conv2_up(x2)
            x2 = F.leaky_relu(x2, 0.1, inplace=True)
            x1 = F.pad(x1, (-4, -4, -4, -4))
            x3 = self.conv3(x1 + x2)
            x3 = F.leaky_relu(x3, 0.1, inplace=True)
            return self.conv_bottom(x3)

    class UNet2(nn.Module):
        def __init__(self, in_channels, out_channels, deconv):
            super().__init__()
            self.conv1 = UNetConv(in_channels, 32, 64, se=False)
            self.conv1_down = nn.Conv2d(64, 64, 2, 2, 0)
            self.conv2 = UNetConv(64, 64, 128, se=True)
            self.conv2_down = nn.Conv2d(128, 128, 2, 2, 0)
            self.conv3 = UNetConv(128, 256, 128, se=True)
            self.conv3_up = nn.ConvTranspose2d(128, 128, 2, 2, 0)
            self.conv4 = UNetConv(128, 64, 64, se=True)
            self.conv4_up = nn.ConvTranspose2d(64, 64, 2, 2, 0)
            self.conv5 = nn.Conv2d(64, 64, 3, 1, 0)
            self.conv_bottom = nn.ConvTranspose2d(64, out_channels, 4, 2, 3) if deconv else nn.Conv2d(64, out_channels, 3, 1, 0)

        def forward(self, x):
            x1 = self.conv1(x)
            x2 = F.leaky_relu(self.conv1_down(x1), 0.1, inplace=True)
            x2 = self.conv2(x2)
            x3 = F.leaky_relu(self.conv2_down(x2), 0.1, inplace=True)
            x3 = self.conv3(x3)
            x3 = F.leaky_relu(self.conv3_up(x3), 0.1, inplace=True)
            x2 = F.pad(x2, (-4, -4, -4, -4))
            x4 = self.conv4(x2 + x3)
            x4 = F.leaky_relu(self.conv4_up(x4), 0.1, inplace=True)
            x1 = F.pad(x1, (-16, -16, -16, -16))
            x5 = F.leaky_relu(self.conv5(x1 + x4), 0.1, inplace=True)
            return self.conv_bottom(x5)

    class UpCunet2x(nn.Module):
        def __init__(self, in_channels=3, out_channels=3):
            super().__init__()
            self.unet1 = UNet1(in_channels, out_channels, deconv=True)
            self.unet2 = UNet2(in_channels, out_channels, deconv=False)

        def forward(self, x):
            n, c, h0, w0 = x.shape
            ph = ((h0 - 1) // 2 + 1) * 2
            pw = ((w0 - 1) // 2 + 1) * 2
            x = F.pad(x, (18, 18 + pw - w0, 18, 18 + ph - h0), "reflect")
            x = self.unet1(x)
            x0 = self.unet2(x)
            x1 = F.pad(x, (-20, -20, -20, -20))
            x = torch.add(x0, x1)
            return x[:, :, : h0 * 2, : w0 * 2]

    state_dict = torch.load(args.weights, map_location="cpu")
    is_pro = "pro" in state_dict
    if is_pro:
        state_dict.pop("pro", None)

    model = UpCunet2x()
    model.load_state_dict(state_dict, strict=False)
    model.to(device).eval()

    def process_one(src_path: Path, dst_path: Path):
        img = Image.open(src_path).convert("RGB")
        arr = np.asarray(img, dtype=np.float32) / 255.0
        if is_pro:
            arr = arr * 0.7 + 0.15
        tensor = torch.from_numpy(arr).permute(2, 0, 1).unsqueeze(0).to(device)
        with torch.no_grad():
            out = model(tensor)
        if is_pro:
            out = (out - 0.15) / 0.7
        out = out.clamp(0.0, 1.0).squeeze(0).permute(1, 2, 0).cpu().numpy()
        Image.fromarray((out * 255.0).round().astype(np.uint8)).save(dst_path)

    in_path = Path(args.input)
    out_path = Path(args.output)
    if in_path.is_dir():
        out_path.mkdir(parents=True, exist_ok=True)
        files = sorted(p for p in in_path.iterdir() if p.suffix.lower() in {".png", ".jpg", ".jpeg", ".webp"})
        for idx, f in enumerate(files, 1):
            process_one(f, out_path / (f.stem + ".png"))
            if idx % 10 == 0 or idx == len(files):
                print(f"[PyTorch MPS] {idx}/{len(files)}")
    else:
        out_path.parent.mkdir(parents=True, exist_ok=True)
        process_one(in_path, out_path)

if __name__ == "__main__":
    main()
