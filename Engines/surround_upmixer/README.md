# 🎵 2TO5.1-OR-2TO7.1（macOS ARM64 / Python 3.9 適配版）

將普通立體聲（2.0）音訊透過 AI 音源分離與參考級去相關混音引擎，轉換為 **5.1** 或 **7.1** 聲道 FLAC 無損環繞聲的 Web GUI 工具。

本版本基於 [ChanTrail/2TO5.1-OR-2TO7.1](https://github.com/ChanTrail/2TO5.1-OR-2TO7.1)（v4.0.0）改寫與配置，專為 **Apple Silicon（macOS ARM64）** 與 **Python 3.9** 環境最佳化，支援 Apple Silicon MPS 加速與 CPU 推理。

---

## ✨ 功能特色

- **Vue 3 Web GUI**：提供設定精靈與即時混音介面，支援逐聲道音量調整、靜音 / 獨奏、即時電平表與配置槽儲存（`config/`）。
- **多模型音源分離**：
  - **音樂六軌（`music`）**：BS-RoFormer 模型，分離為 `vocals`、`bass`、`drums`、`guitar`、`piano`、`other`。
  - **影視劇三分離（`cinematic`）**：Bandit v2 DnR、DBS-TIGER DnR、SFC-LoCoformer Medium DnR，分離為 `speech`、`music`、`sfx`。
- **參考級混音與重採樣**：分離階段依模型原生採樣率（44.1 kHz / 48 kHz），混音與匯出統一使用 `soxr` 重採樣至 48 kHz；LFE 採用 120 Hz 低通濾波，環繞聲道採用相位隨機化 FIR 去相關處理，並輸出標準多聲道 FLAC。
- **macOS 原生體驗適配**：
  - 使用原生 Finder（AppleScript）資料夾選擇對話框。
  - 自動避開 macOS AirPlay Receiver 預設佔用的 `5000` 埠（自動切換至 `5050` 等可用埠）。
  - 自動注入 Homebrew（`/opt/homebrew/bin`、`/usr/local/bin`）路徑以找到 `ffmpeg`。

---

## 💻 系統需求

| 項目 | 需求 |
| :--- | :--- |
| 作業系統 | macOS（Apple Silicon ARM64，M1 / M2 / M3 / M4） |
| Python | 3.9+（已驗證 Python 3.9.13） |
| 系統工具 | FFmpeg（建議透過 Homebrew 安裝：`brew install ffmpeg`） |
| 硬體加速 | Apple Silicon MPS（`torch.backends.mps`）或 CPU 模式 |
| 前端建置 | 已內建預建置產物 `frontend/dist/`，日常使用無需安裝 Node.js / pnpm |

---

## 🚀 快速開始

### 方式一：一鍵啟動（推薦）

在 Finder 雙擊 `start_macos.command`，或在終端機執行：

```bash
cd /Users/heguoxiong/Downloads/gemini/gemini/2TO5.1-OR-2TO7.1-macos
./start_macos.command
```

腳本會自動啟用 `.venv`（若不存在則自動以 Python 3.9 建立並安裝 `requirements-macos-py39.txt`），啟動 Flask Web GUI 並自動開啟瀏覽器。

### 方式二：手動啟動與環境檢查

```bash
# 啟用虛擬環境
source .venv/bin/activate

# 驗證 Python、FFmpeg、PyTorch 與專案檔案
python -X utf8 scripts/check_env.py

# 啟動 Web GUI
python -X utf8 main.py
```

若需要從頭手動重建 `.venv`：

```bash
/usr/local/bin/python3.9 -m venv .venv
source .venv/bin/activate
python -m pip install --upgrade pip
pip install -r requirements-macos-py39.txt
```

---

## 🤖 內建模型與授權說明

所有模型權重位於 `separator/models/`，設定檔位於 `separator/configs/`，註冊於 `models.yaml`：

| 模型 | 佈局 | 輸出 Stem | 權重檔 | 授權 |
| :--- | :--- | :--- | :--- | :--- |
| BS-RoFormer SW Fixed / Logic | `music` | `vocals`, `bass`, `drums`, `guitar`, `piano`, `other` | `BS-Rofo-SW-Fixed.ckpt` 等 | 依上游發布授權 |
| Bandit v2 DnR | `cinematic` | `speech`, `music`, `sfx` | `bandit_v2_multi.ckpt` | CC BY-SA 4.0 |
| DBS-TIGER DnR | `cinematic` | `music`, `sfx`, `speech` | `dbs_tiger_dnr.safetensors` | Apache-2.0 |
| SFC-LoCoformer Medium DnR | `cinematic` | `speech`, `music`, `sfx` | `sfc_locoformer_medium_dnr.pth` | 代碼 MIT / 權重 **CC BY-NC-SA 4.0（僅限非商業用途）** |

---

## 🛠️ 針對 macOS 與 Python 3.9 的改動摘要

- **語法與依賴相容**：在 `bandit.py`、`bandit_split.py`、`crossattn_enc_dec.py`、`enc_dec_base.py`、`losses.py` 補上 `from __future__ import annotations` 以支援 Python 3.9；將 `separator/utils/settings.py` 的 `wandb` 改為可選匯入；新增 `requirements-macos-py39.txt`（採用 PyTorch 2.8.0 macOS ARM64、NumPy `<2.1`、SciPy `<1.14` 等相容版本）。
- **Web 層跨平台調整（`web_mixer.py`）**：
  - `sys.platform == "darwin"` 時改用 `osascript` 原生資料夾選擇器，不依賴 `tkinter`。
  - 新增 `_find_available_port()` 自動避開 macOS 5000 埠衝突。
  - 自動將 `/opt/homebrew/bin` 與 `/usr/local/bin` 加入 `PATH`。
- **環境檢查腳本（`scripts/check_env.py`）**：在 macOS 上允許 Python 3.9+、支援偵測 Homebrew / `.venv` 中的 FFmpeg 與 Apple Silicon MPS 狀態，並將訓練／CUDA 專用套件列為可選模組。

---

## 📄 授權條款

本專案主體採用 **GPL-3.0** 授權（詳見 `LICENSE`）。各第三方分離模型與權重仍受其原始授權條款約束；使用 **SFC-LoCoformer** 權重時請務必遵守 CC BY-NC-SA 4.0 非商業授權規範。
