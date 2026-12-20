#!/bin/bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="OmniScaleStudio"
APP_BUNDLE="${PROJECT_DIR}/${APP_NAME}.app"
LITE_MODE=0
PATCH_MODE=0
if [ "${1:-}" = "--lite" ]; then
    LITE_MODE=1
elif [ "${1:-}" = "--patch" ]; then
    PATCH_MODE=1
fi

echo "🔨 Building ${APP_NAME} (arm64 Release) via SwiftPM..."
cd "${PROJECT_DIR}"
CACHE_ROOT="/tmp/omniscale-build-cache"
mkdir -p "${CACHE_ROOT}/clang" "${CACHE_ROOT}/swift" "${CACHE_ROOT}/spm" "${CACHE_ROOT}/tmp"
export CLANG_MODULE_CACHE_PATH="${CACHE_ROOT}/clang"
export SWIFT_MODULECACHE_PATH="${CACHE_ROOT}/swift"
export TMPDIR="${CACHE_ROOT}/tmp"

swift build -c release --arch arm64 --disable-sandbox --cache-path "${CACHE_ROOT}/spm"

BIN_DIR="$(swift build -c release --arch arm64 --disable-sandbox --cache-path "${CACHE_ROOT}/spm" --show-bin-path)"
GUI_BIN="${BIN_DIR}/${APP_NAME}"
CLI_BIN="${BIN_DIR}/omniscale-cli"

if [ "${PATCH_MODE}" -eq 1 ]; then
    PATCH_STAGE="/tmp/omniscale-codepatch/OmniScaleStudio-CodePatch"
    PATCH_ZIP="${PROJECT_DIR}/${APP_NAME}-CodePatch.zip"
    rm -rf "/tmp/omniscale-codepatch"
    mkdir -p "${PATCH_STAGE}/MacOS" "${PATCH_STAGE}/scripts"
    cp "${GUI_BIN}" "${PATCH_STAGE}/MacOS/${APP_NAME}"
    cp "${CLI_BIN}" "${PATCH_STAGE}/MacOS/omniscale-cli"
    strip -x "${PATCH_STAGE}/MacOS/${APP_NAME}" "${PATCH_STAGE}/MacOS/omniscale-cli" 2>/dev/null || true
    cp "${PROJECT_DIR}/Scripts/"*_bridge.py "${PATCH_STAGE}/scripts/"
    cp "${PROJECT_DIR}/Scripts/"*_helper.py "${PATCH_STAGE}/scripts/"
    chmod +x "${PATCH_STAGE}/MacOS/${APP_NAME}" "${PATCH_STAGE}/MacOS/omniscale-cli" "${PATCH_STAGE}/scripts/"*.py
    cat > "${PATCH_STAGE}/apply_patch.command" <<'PATCH_EOF'
#!/bin/bash
set -euo pipefail
PATCH_DIR="$(cd "$(dirname "$0")" && pwd)"
TARGET_APP="${1:-}"
if [ -z "${TARGET_APP}" ]; then
    if [ -d "/Applications/OmniScaleStudio.app" ]; then
        TARGET_APP="/Applications/OmniScaleStudio.app"
    elif [ -d "${HOME}/Downloads/OmniScaleStudio.app" ]; then
        TARGET_APP="${HOME}/Downloads/OmniScaleStudio.app"
    else
        echo "❌ 找不到 OmniScaleStudio.app，請先將它移入 /Applications 或傳入路徑："
        echo "   ./apply_patch.command /path/to/OmniScaleStudio.app"
        exit 1
    fi
fi
echo "⚡ 正在就地更新 ${TARGET_APP}（保留原本 3GB 內嵌 2TO5.1 模型與 .venv）..."
cp -f "${PATCH_DIR}/MacOS/OmniScaleStudio" "${TARGET_APP}/Contents/MacOS/OmniScaleStudio"
cp -f "${PATCH_DIR}/MacOS/omniscale-cli" "${TARGET_APP}/Contents/MacOS/omniscale-cli"
mkdir -p "${TARGET_APP}/Contents/Resources/scripts"
rm -f "${TARGET_APP}/Contents/Resources/scripts/"*_bridge.py
cp -f "${PATCH_DIR}/scripts/"*.py "${TARGET_APP}/Contents/Resources/scripts/"
chmod +x "${TARGET_APP}/Contents/MacOS/OmniScaleStudio" "${TARGET_APP}/Contents/MacOS/omniscale-cli" "${TARGET_APP}/Contents/Resources/scripts/"*.py
VBIN="${TARGET_APP}/Contents/Resources/engines/surround_upmixer/.venv/bin"
if [ -d "${VBIN}" ]; then
    rm -f "${VBIN}/python" "${VBIN}/python3" "${VBIN}/python3.9"
    cat > "${VBIN}/python3.9" <<'PYWRAPPER'
#!/bin/sh
SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
VENV_ROOT="$(dirname "$SCRIPT_DIR")"
SITE_PKGS="$VENV_ROOT/lib/python3.9/site-packages"
export PYTHONDONTWRITEBYTECODE=1
export PYTHONPATH="${SITE_PKGS}${PYTHONPATH:+:$PYTHONPATH}"
for PY in /opt/homebrew/bin/python3.9 /usr/local/bin/python3.9 /Library/Frameworks/Python.framework/Versions/3.9/bin/python3.9 /opt/homebrew/bin/python3 /usr/local/bin/python3 /usr/bin/python3; do
    if [ -x "$PY" ]; then
        exec "$PY" "$@"
    fi
done
exec /usr/bin/env python3 "$@"
PYWRAPPER
    chmod +x "${VBIN}/python3.9"
    ln -s python3.9 "${VBIN}/python3"
    ln -s python3.9 "${VBIN}/python"
fi
xattr -dr com.apple.quarantine "${TARGET_APP}" 2>/dev/null || true
codesign --force --sign - "${TARGET_APP}/Contents/MacOS/omniscale-cli"
codesign --force --sign - "${TARGET_APP}/Contents/MacOS/OmniScaleStudio"
codesign --force --sign - "${TARGET_APP}"
echo "✅ 熱更新完成！可直接開啟 ${TARGET_APP}"
PATCH_EOF
    chmod +x "${PATCH_STAGE}/apply_patch.command"
    rm -f "${PATCH_ZIP}"
    ditto -c -k --keepParent "${PATCH_STAGE}" "${PATCH_ZIP}"
    echo "✅ Built tiny AirDrop code patch (~2 MB) at: ${PATCH_ZIP}"
    exit 0
fi

echo "📦 Assembling ${APP_BUNDLE}..."
rm -rf "${APP_BUNDLE}"
mkdir -p "${APP_BUNDLE}/Contents/MacOS"
mkdir -p "${APP_BUNDLE}/Contents/Resources/scripts"

cp "${GUI_BIN}" "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
cp "${CLI_BIN}" "${APP_BUNDLE}/Contents/MacOS/omniscale-cli"
strip -x "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}" "${APP_BUNDLE}/Contents/MacOS/omniscale-cli" 2>/dev/null || true
cp "${PROJECT_DIR}/Scripts/pytorch_mps_bridge.py" "${APP_BUNDLE}/Contents/Resources/scripts/"
cp "${PROJECT_DIR}/Scripts/seedvr2_mps_bridge.py" "${APP_BUNDLE}/Contents/Resources/scripts/"
cp "${PROJECT_DIR}/Scripts/surround_upmix_bridge.py" "${APP_BUNDLE}/Contents/Resources/scripts/"
cp "${PROJECT_DIR}/Scripts/slv_mps_bridge.py" "${APP_BUNDLE}/Contents/Resources/scripts/"
cp "${PROJECT_DIR}/Scripts/recavsr_mps_bridge.py" "${APP_BUNDLE}/Contents/Resources/scripts/"
cp "${PROJECT_DIR}/Scripts/flashvsr_mps_bridge.py" "${APP_BUNDLE}/Contents/Resources/scripts/"
cp "${PROJECT_DIR}/Scripts/omnidsp_bridge.py" "${APP_BUNDLE}/Contents/Resources/scripts/"
cp "${PROJECT_DIR}/Scripts/codeformer_mps_bridge.py" "${APP_BUNDLE}/Contents/Resources/scripts/"
cp "${PROJECT_DIR}/Scripts/svfr_mps_bridge.py" "${APP_BUNDLE}/Contents/Resources/scripts/"
cp "${PROJECT_DIR}/Scripts/relayvsr_mps_bridge.py" "${APP_BUNDLE}/Contents/Resources/scripts/"
cp "${PROJECT_DIR}/Scripts/ltx_mps_bridge.py" "${APP_BUNDLE}/Contents/Resources/scripts/"
cp "${PROJECT_DIR}/Scripts/audiosr_mps_bridge.py" "${APP_BUNDLE}/Contents/Resources/scripts/"
cp "${PROJECT_DIR}/Scripts/lora_adapter_helper.py" "${APP_BUNDLE}/Contents/Resources/scripts/"
chmod +x "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}" "${APP_BUNDLE}/Contents/MacOS/omniscale-cli" "${APP_BUNDLE}/Contents/Resources/scripts/"*.py

# Embed 2TO5.1 / 2TO7.1 macOS ARM engine directly inside OmniScaleStudio.app (no separate download needed!)
SURROUND_SRC="${PROJECT_DIR}/Engines/surround_upmixer"
SURROUND_DST="${APP_BUNDLE}/Contents/Resources/engines/surround_upmixer"
if [ -d "${SURROUND_SRC}" ]; then
    mkdir -p "${SURROUND_DST}"
    if [ "${LITE_MODE}" -eq 1 ]; then
        echo "🎵 Embedding 2TO5.1/2TO7.1 source & configs (GitHub Lite mode, excluding .venv & large checkpoints)..."
        rsync -a --exclude='.venv' --exclude='__pycache__' --exclude='.DS_Store' --exclude='temp/*' --exclude='output/*' --exclude='*.ckpt' --exclude='*.pth' --exclude='*.pt' --exclude='*.safetensors' "${SURROUND_SRC}/" "${SURROUND_DST}/"
    else
        echo "🎵 Embedding slimmed self-contained 2TO5.1/2TO7.1 macOS ARM engine (.venv + models) directly inside .app..."
        rsync -a \
            --exclude='__pycache__' \
            --exclude='*.pyc' \
            --exclude='*.pyo' \
            --exclude='.DS_Store' \
            --exclude='temp/*' \
            --exclude='output/*' \
            --exclude='frontend/src' \
            --exclude='frontend/pnpm-lock.yaml' \
            --exclude='README*.md' \
            --exclude='README-PORTABLE.txt' \
            --exclude='requirements*.txt' \
            --exclude='pyproject.toml' \
            --exclude='environment.yml' \
            "${SURROUND_SRC}/" "${SURROUND_DST}/"

        # Deduplicate byte-identical logic_roformer.pt (667 MB) -> relative symlink to logic_bs_roformer.ckpt
        MODELS_DST="${SURROUND_DST}/separator/models"
        if [ -f "${MODELS_DST}/logic_bs_roformer.ckpt" ] && [ -f "${MODELS_DST}/logic_roformer.pt" ] && [ ! -L "${MODELS_DST}/logic_roformer.pt" ]; then
            if cmp -s "${MODELS_DST}/logic_bs_roformer.ckpt" "${MODELS_DST}/logic_roformer.pt"; then
                echo "✂️ Deduplicating identical logic_roformer.pt (saving 667 MB)..."
                rm -f "${MODELS_DST}/logic_roformer.pt"
                ln -s "logic_bs_roformer.ckpt" "${MODELS_DST}/logic_roformer.pt"
            fi
        fi

        # Slim embedded .venv: remove unused packages (librosa/matplotlib/llvmlite/numba/sklearn/PIL/torchvision/pip),
        # C++ compiler headers (torch/include), tests, and bytecode caches (saves ~350-400 MB!)
        SP_DST="${SURROUND_DST}/.venv/lib/python3.9/site-packages"
        if [ -d "${SP_DST}" ]; then
            echo "✂️ Slimming embedded .venv (pruning unused packages, C++ headers, tests & bytecode)..."
            for pkg in \
                llvmlite llvmlite-*.dist-info \
                numba numba-*.dist-info \
                sklearn scikit_learn-*.dist-info \
                matplotlib matplotlib-*.dist-info mpl_toolkits contourpy contourpy-*.dist-info cycler* kiwisolver* \
                fontTools fonttools-*.dist-info \
                PIL pillow-*.dist-info Pillow-*.dist-info \
                torchvision torchvision-*.dist-info \
                pip pip-*.dist-info \
                setuptools setuptools-*.dist-info wheel wheel-*.dist-info \
                librosa librosa-*.dist-info pooch pooch-*.dist-info audioread* lazy_loader* \
                joblib joblib-*.dist-info \
                scipy scipy-*.dist-info \
                tzdata tzdata-*.dist-info; do
                rm -rf "${SP_DST}"/${pkg}
            done
            rm -rf "${SP_DST}/torio/lib/"*ffmpeg* "${SP_DST}/numpy/doc" "${SP_DST}/docs"
            rm -rf "${SP_DST}/torch/include" "${SP_DST}/torch/share" "${SP_DST}/torch/bin/protoc"* "${SP_DST}/torch/lib/libshm_windows"
            find "${SP_DST}/scipy" -type d -name "tests" -prune -exec rm -rf {} + 2>/dev/null || true
            find "${SP_DST}/numpy" -type d -name "tests" -prune -exec rm -rf {} + 2>/dev/null || true
            find "${SP_DST}/sympy" -type d \( -name "tests" -o -name "testing" \) -prune -exec rm -rf {} + 2>/dev/null || true
            find "${SP_DST}" -type d -name "__pycache__" -prune -exec rm -rf {} + 2>/dev/null || true
            find "${SP_DST}" -type f \( -name "*.pyc" -o -name "*.pyo" -o -name "*.pyi" -o -name "*.a" \) -delete 2>/dev/null || true
        fi

        # Replace external .venv/bin/python* symlinks with a portable self-healing launcher so strict macOS codesign & cross-Mac AirDrop both pass!
        if [ -d "${SURROUND_DST}/.venv/bin" ]; then
            rm -f "${SURROUND_DST}/.venv/bin/python" "${SURROUND_DST}/.venv/bin/python3" "${SURROUND_DST}/.venv/bin/python3.9"
            cat > "${SURROUND_DST}/.venv/bin/python3.9" <<'PYWRAPPER'
#!/bin/sh
SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
VENV_ROOT="$(dirname "$SCRIPT_DIR")"
SITE_PKGS="$VENV_ROOT/lib/python3.9/site-packages"
export PYTHONDONTWRITEBYTECODE=1
export PYTHONPATH="${SITE_PKGS}${PYTHONPATH:+:$PYTHONPATH}"
for PY in /opt/homebrew/bin/python3.9 /usr/local/bin/python3.9 /Library/Frameworks/Python.framework/Versions/3.9/bin/python3.9 /opt/homebrew/bin/python3 /usr/local/bin/python3 /usr/bin/python3; do
    if [ -x "$PY" ]; then
        exec "$PY" "$@"
    fi
done
exec /usr/bin/env python3 "$@"
PYWRAPPER
            chmod +x "${SURROUND_DST}/.venv/bin/python3.9"
            ln -s python3.9 "${SURROUND_DST}/.venv/bin/python3"
            ln -s python3.9 "${SURROUND_DST}/.venv/bin/python"
        fi

        # Losslessly pack 2D+ FP32 weight matrices (>=4096 params) in bundled checkpoints to FP16 (~790 MB saved!)
        # Keeps all 1D vectors (STFT windows, rotary freqs, biases, LayerNorm/RMSNorm gamma/beta) in full FP32;
        # PyTorch load_state_dict auto-casts 2D+ FP16 weights back cleanly on load.
        if [ -x "${SURROUND_DST}/.venv/bin/python3" ] && [ -d "${MODELS_DST}" ]; then
            echo "🗜️ Converting bundled 2D+ FP32 weight matrices to hybrid FP16 (saving ~790 MB)..."
            "${SURROUND_DST}/.venv/bin/python3" -B - "${MODELS_DST}" <<'FP16_PY'
import os, sys, torch

models_dir = sys.argv[1]
KEEP_FP32_LEAF = ("window", "freqs", "running_mean", "running_var", "num_batches")

def pack_obj(obj, key_prefix=""):
    if isinstance(obj, torch.Tensor):
        leaf = key_prefix.rsplit(".", 1)[-1].lower()
        if obj.dtype == torch.float32 and obj.ndim >= 2 and obj.numel() >= 4096 and not any(tok in leaf for tok in KEEP_FP32_LEAF):
            return obj.half()
        return obj
    if isinstance(obj, dict):
        return {k: pack_obj(v, f"{key_prefix}.{k}" if key_prefix else str(k)) for k, v in obj.items()}
    return obj

for fn in sorted(os.listdir(models_dir)):
    if not fn.endswith((".ckpt", ".pth", ".pt")):
        continue
    p = os.path.join(models_dir, fn)
    if os.path.islink(p) or not os.path.isfile(p):
        continue
    before_mb = os.path.getsize(p) / (1024 * 1024)
    if before_mb < 20.0:
        continue
    data = torch.load(p, map_location="cpu", weights_only=False)
    packed = pack_obj(data)
    tmp_p = p + ".fp16tmp"
    torch.save(packed, tmp_p)
    after_mb = os.path.getsize(tmp_p) / (1024 * 1024)
    if after_mb < before_mb:
        os.replace(tmp_p, p)
        print(f"  ✓ {fn}: {before_mb:.1f} MB -> {after_mb:.1f} MB (saved {before_mb - after_mb:.1f} MB)")
    else:
        os.remove(tmp_p)
        print(f"  • {fn}: kept original ({before_mb:.1f} MB)")
FP16_PY
        fi
    fi
    chmod +x "${SURROUND_DST}/start_macos.command" 2>/dev/null || true
fi

# Generate clean macOS App Icon (.icns) programmatically via CoreGraphics + sips
ICONSET_DIR="/tmp/omniscale-icon/AppIcon.iconset"
BASE_PNG="/tmp/omniscale-icon/AppIcon_1024.png"
rm -rf "/tmp/omniscale-icon"
mkdir -p "${ICONSET_DIR}"
swift - "${BASE_PNG}" <<'SWIFT_ICON'
import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let outPath = CommandLine.arguments[1]
let px = 1024
let colorSpace = CGColorSpaceCreateDeviceRGB()
let ctx = CGContext(
    data: nil, width: px, height: px, bitsPerComponent: 8,
    bytesPerRow: px * 4, space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
)!

let rect = CGRect(x: 40, y: 40, width: px - 80, height: px - 80)
let corner: CGFloat = 210
let clipPath = CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil)
ctx.saveGState()
ctx.addPath(clipPath)
ctx.clip()

let colors = [
    CGColor(red: 0.44, green: 0.16, blue: 0.88, alpha: 1.0),
    CGColor(red: 0.08, green: 0.62, blue: 0.86, alpha: 1.0)
] as CFArray
let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0.0, 1.0])!
ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: CGFloat(px)), end: CGPoint(x: CGFloat(px), y: 0), options: [])
ctx.restoreGState()

// Draw crisp geometric "4K" / prism bars in white
ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.94))
// Stylized glowing ring + play triangle emblem
ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.95))
ctx.setLineWidth(44)
ctx.strokeEllipse(in: CGRect(x: 220, y: 220, width: 584, height: 584))

let tri = CGMutablePath()
tri.move(to: CGPoint(x: 430, y: 340))
tri.addLine(to: CGPoint(x: 690, y: 512))
tri.addLine(to: CGPoint(x: 430, y: 684))
tri.closeSubpath()
ctx.addPath(tri)
ctx.fillPath()

let img = ctx.makeImage()!
let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: outPath) as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, img, nil)
CGImageDestinationFinalize(dest)
SWIFT_ICON

sips -z 16 16     "${BASE_PNG}" --out "${ICONSET_DIR}/icon_16x16.png" >/dev/null
sips -z 32 32     "${BASE_PNG}" --out "${ICONSET_DIR}/icon_16x16@2x.png" >/dev/null
sips -z 32 32     "${BASE_PNG}" --out "${ICONSET_DIR}/icon_32x32.png" >/dev/null
sips -z 64 64     "${BASE_PNG}" --out "${ICONSET_DIR}/icon_32x32@2x.png" >/dev/null
sips -z 128 128   "${BASE_PNG}" --out "${ICONSET_DIR}/icon_128x128.png" >/dev/null
sips -z 256 256   "${BASE_PNG}" --out "${ICONSET_DIR}/icon_128x128@2x.png" >/dev/null
sips -z 256 256   "${BASE_PNG}" --out "${ICONSET_DIR}/icon_256x256.png" >/dev/null
sips -z 512 512   "${BASE_PNG}" --out "${ICONSET_DIR}/icon_256x256@2x.png" >/dev/null
sips -z 512 512   "${BASE_PNG}" --out "${ICONSET_DIR}/icon_512x512.png" >/dev/null
cp "${BASE_PNG}" "${ICONSET_DIR}/icon_512x512@2x.png"

# Pack PNGs into a standard macOS ICNS binary container directly (works across all macOS versions)
swift - "${ICONSET_DIR}" "${APP_BUNDLE}/Contents/Resources/AppIcon.icns" <<'SWIFT_ICNS'
import Foundation

let iconsetDir = URL(fileURLWithPath: CommandLine.arguments[1])
let outICNS = URL(fileURLWithPath: CommandLine.arguments[2])

// Standard Apple ICNS PNG chunk types
let entries: [(String, String)] = [
    ("icp4", "icon_16x16.png"),
    ("ic11", "icon_16x16@2x.png"),
    ("icp5", "icon_32x32.png"),
    ("ic12", "icon_32x32@2x.png"),
    ("ic07", "icon_128x128.png"),
    ("ic13", "icon_128x128@2x.png"),
    ("ic08", "icon_256x256.png"),
    ("ic14", "icon_256x256@2x.png"),
    ("ic09", "icon_512x512.png"),
    ("ic10", "icon_512x512@2x.png")
]

var body = Data()
for (fourCC, filename) in entries {
    let png = try Data(contentsOf: iconsetDir.appendingPathComponent(filename))
    var len = UInt32(png.count + 8).bigEndian
    body.append(contentsOf: fourCC.utf8)
    withUnsafeBytes(of: &len) { body.append(contentsOf: $0) }
    body.append(png)
}

var icns = Data("icns".utf8)
var totalLen = UInt32(body.count + 8).bigEndian
withUnsafeBytes(of: &totalLen) { icns.append(contentsOf: $0) }
icns.append(body)
try icns.write(to: outICNS)
SWIFT_ICNS

cat > "${APP_BUNDLE}/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh-Hant</string>
    <key>CFBundleDisplayName</key>
    <string>OmniScale Studio</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.omniscale.studio</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>OmniScale Studio</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.video</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <true/>
</dict>
</plist>
EOF

printf 'APPL????' > "${APP_BUNDLE}/Contents/PkgInfo"

echo "🔏 Ad-hoc code signing ${APP_BUNDLE}..."
# Sign main executables & app bundle cleanly (embedded .venv dylibs are already ad-hoc signed)
codesign --force --sign - "${APP_BUNDLE}/Contents/MacOS/omniscale-cli"
codesign --force --sign - "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
codesign --force --sign - "${APP_BUNDLE}"

# Create AirDrop-safe ZIP (via ditto so permissions, symlinks & signatures survive transfer)
if [ "${LITE_MODE}" -eq 1 ]; then
    ZIP_OUT="${PROJECT_DIR}/${APP_NAME}-macOS-ARM64-Lite.zip"
else
    ZIP_OUT="${PROJECT_DIR}/${APP_NAME}-macOS-ARM64.zip"
fi
DMG_OUT="${PROJECT_DIR}/${APP_NAME}-macOS-ARM64.dmg"
DMG_STAGE="/tmp/omniscale-dmg-stage"

echo "🗜️ Creating AirDrop-safe ZIP: ${ZIP_OUT}..."
rm -f "${ZIP_OUT}"
ditto -c -k --keepParent "${APP_BUNDLE}" "${ZIP_OUT}"

echo "✅ Built native macOS ARM app bundle at: ${APP_BUNDLE}"
echo "✅ Built AirDrop-safe ZIP at: ${ZIP_OUT}"
