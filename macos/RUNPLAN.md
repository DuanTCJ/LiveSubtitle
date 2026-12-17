# LiveSubtitle macOS (MLX + SwiftUI Native) Two-Phase Runplan

> **目标环境**：Apple Silicon（已确认本机为 Apple M5 / 24GB RAM / macOS 27.4 / Swift 6.4.4 / CommandLineTools / `uv` / Python 3.12）
> **架构路线（最高质量 + 精简 UI）**：
> - **前端 & 系统层（原生 SwiftUI + AppKit + Core Audio）**：菜单栏常驻小弹窗（`MenuBarExtra(.window)`）+ 原生悬浮字幕条/长文面板（`NSPanel` 全屏置顶、不抢焦点、真鼠标穿透）+ 原生 Core Audio Process Tap 系统内录（无需 BlackHole、无需屏幕录制权限）+ 原生 Carbon 全局热键（无需辅助功能权限）。
> - **AI 推理 & 数据层（Python 3.12 + MLX）**：复用 Windows 版验证过的「**流式预览 + 句末异步精校**」双阶段架构，精校与离线翻译全面走 Apple MLX 加速。
> - **签名策略（非付费开发者证书）**：使用本机自签名代码签名证书（或 `codesign -s -` ad-hoc），零付费即可正常申请 TCC 音频捕获权限并稳定运行。

---

## 当前实现进度（2026-12-17 更新）

**状态：Phase 1 & Phase 2 核心代码已全部完成，已通过后端单测、MLX 双引擎端到端语音测试与 `LiveSubtitle.app` 打包签名。**

- [x] **Python 3.12 + MLX 后端环境**：已通过 `scripts/setup_python.sh` 建立 `backend/.venv`（`mlx 0.32.5` GPU、`mlx-whisper`、`parakeet-mlx`、`mlx-lm`、`sherpa-onnx`、`websockets`、`python-docx`）。
- [x] **模型管理与轻量 8-bit 默认**：`model_manager.py` 支持 5 组模型按需下载、国内 `HF_ENDPOINT` 镜像与实时已下载 MB 轮询；默认多语种精校调整为 `mlx-community/whisper-large-v3-turbo-8bit`（~865 MB，兼顾抗口音与体积），翻译模型默认 `Qwen2.5-0.5B-Instruct-4bit`（~350 MB）；`RefineMLXWhisper` 自动兼容 `model.safetensors` → `weights.safetensors`。
- [x] **双阶段 ASR + MLX 翻译 + 实时文本日志 + 错误日志**：
  - `asr_pipeline.py` 已修复 MLX 0.32 线程局部 Stream 约束（预加载与推理统一在 `LiveSubtitle-Refiner` 单线程执行），实测 `mlx-whisper` 与 `parakeet-en` 端到端语音识别零报错。
  - 新增 `backend/transcript_logger.py`：每次录制在 `logs/LiveSubtitle_YYYYMMDD_HHMMSS.txt` 按断句实时写入带系统时间与相对时间戳的文本日志（含译文）。
  - 新增 `logs/backend_error.log`：同时记录 Python 异常堆栈与子进程 `stderr`，菜单栏报错条支持一键「查看错误日志」。
- [x] **历史记录与 Word 导出**：`history.py` + `exporter.py`（`PingFang SC` + 时间轴）完成并通过单测。
- [x] **原生 SwiftUI + AppKit + Core Audio 应用**：
  - Core Audio Process Tap 内录（含 `--test-tap` 自检）、Carbon 全局热键、非激活全屏穿透 `NSPanel`（短字幕条 + 右侧长文面板）、单实例保护、`URLSession` 绕过本地回环代理全部完成。
  - 菜单栏弹窗按本地已安装模型动态过滤精校引擎与离线翻译开关，未下载模型不在主控台误显。
- [x] **打包与文档**：`scripts/build_app.sh`、`scripts/setup_cert.sh` 与面向用户的傻瓜式 `macos/README.md` 已完成，已产出并验签 `macos/build/LiveSubtitle.app`。
- [ ] **待用户实机全场景验收**：全屏视频穿透体验、多语种/口音实听调优、可选创建本地自签名证书避免重编译重弹权限。

---

## 总体目录结构规划

所有 macOS 代码放在 `/Users/craigl/AgentsWorkspace/LiveSubtitle/macos/` 下，不改动原有 `实时字幕/` 目录：

```text
macos/
├── RUNPLAN.md                      # 本文档
├── config.default.json             # 默认配置（对齐原版字段 + MLX 引擎配置）
├── scripts/
│   ├── setup_python.sh             # 用 uv 创建 Python 3.12 虚拟环境并装依赖
│   ├── setup_cert.sh               # 可选：引导/检查本机自签名证书（避免每次重编译重弹权限）
│   └── build_app.sh                # swift build -> 打包 LiveSubtitle.app -> codesign
├── backend/                        # Python 3.12 + MLX 推理与数据服务
│   ├── pyproject.toml
│   ├── server.py                   # 本地 WebSocket 服务（127.0.0.1 随机端口 + token）
│   ├── asr_pipeline.py             # 双阶段 ASR：sherpa-onnx 流式 + MLX/CPU 异步精校 + 去重/术语替换
│   ├── engines/
│   │   ├── __init__.py
│   │   ├── streaming_paraformer.py # sherpa-onnx OnlineRecognizer (中英流式)
│   │   ├── refine_mlx_whisper.py   # mlx-whisper (whisper-large-v3-turbo 4bit/8bit 多语种精校)
│   │   ├── refine_parakeet_mlx.py  # parakeet-mlx (parakeet-tdt-0.6b-v2 纯英语极速精校)
│   │   └── refine_sensevoice.py    # sherpa-onnx SenseVoice int8 (CPU 省电兜底)
│   ├── translator.py               # MLX 离线翻译（mlx-lm 小模型，带缓存、中文跳过、术语表注入）
│   ├── model_manager.py            # 模型状态检测与后台下载（支持 HF_ENDPOINT 镜像）
│   ├── history.py                  # 会话持久化（JSON，复用原版结构）
│   ├── transcript_logger.py        # 实时断句文本日志（logs/LiveSubtitle_*.txt，带时间戳）
│   └── exporter.py                 # python-docx Word 导出（PingFang SC + 时间轴 + 摘要）
└── app/                            # SwiftPM 原生 macOS 应用（macOS 14.2+）
    ├── Package.swift
    ├── Resources/
    │   └── Info.plist              # LSUIElement=true, NSAudioCaptureUsageDescription
    └── Sources/LiveSubtitleApp/
        ├── LiveSubtitleApp.swift   # @main 入口 + MenuBarExtra(.window)
        ├── AppState.swift          # 全局状态、配置读写、事件分发
        ├── Audio/
        │   └── SystemAudioTap.swift # Core Audio Process Tap -> 16kHz Float32 PCM
        ├── Bridge/
        │   └── BackendClient.swift # 拉起 Python 后端子进程 + WebSocket 双向通信
        ├── Hotkeys/
        │   └── GlobalHotkeyManager.swift # Carbon RegisterEventHotKey 全局热键
        └── UI/
            ├── MenuBarPopoverView.swift  # 精简菜单栏小弹窗（主控台 + 快捷设置 + 最近历史）
            ├── SubtitlePanel.swift       # 原生 NSPanel 控制器（置顶/全屏可见/鼠标穿透/不抢焦点）
            ├── CaptionOverlayView.swift  # 短字幕模式视图（双语原译文 + 红点状态）
            ├── LongOverlayView.swift     # 长文滚动模式视图（时间轴 + 滚轮/跟随到底）
            └── HistoryGlossarySheet.swift # 轻量独立小窗（历史详情/导出、术语表编辑、模型管理）
```

---

## 通信协议约定（Swift ↔ Python，Phase 1 起冻结）

Swift 启动 Python 后端时通过命令行传入 `--port <free_port> --token <random_uuid> --data-dir <app_support_dir>`。
Python 在 `ws://127.0.0.1:<port>/ws?token=<token>` 提供 WebSocket 服务，并在 `stdout` 打印一行 `{"ready": true, "port": <port>}` 通知 Swift 连接。

1. **Swift → Python（二进制帧）**：
   - 原始 little-endian `float32` 单声道 16000Hz PCM 字节流（每帧约 20ms~50ms，即 320~800 samples）。
2. **Swift → Python（JSON 文本帧）**：
   - `{"cmd": "start", "engine": "mlx-whisper" | "parakeet-en" | "sensevoice-cpu", "translate": true}`
   - `{"cmd": "stop"}`
   - `{"cmd": "update_config", "config": { ... }}`
   - `{"cmd": "list_history"}` / `{"cmd": "get_history", "id": "..."}` / `{"cmd": "delete_history", "id": "..."}` / `{"cmd": "export_docx", "id": "..."}`
   - `{"cmd": "check_models"}` / `{"cmd": "download_models", "targets": [...]}`
3. **Python → Swift（JSON 文本帧）**：
   - `{"type": "state", "recording": true, "engine": "...", "refine_ready": true}`
   - `{"type": "partial", "idx": 1, "t": 12.4, "text": "..."}`
   - `{"type": "final", "idx": 1, "t": 12.4, "text": "..."}`
   - `{"type": "refined", "idx": 1, "text": "..."}`
   - `{"type": "translated", "idx": 1, "translation": "..."}`
   - `{"type": "model_progress", "name": "...", "percent": 45.2, "status": "downloading" | "ready" | "error"}`
   - `{"type": "history_list", "items": [...]}` / `{"type": "exported", "path": "..."}`
   - `{"type": "error", "message": "..."}`

---

## Phase 1：核心链路 MVP（系统内录 → MLX 双阶段识别 → 菜单栏小弹窗 + 原生悬浮字幕条）

**Phase 1 目标**：跑通端到端可用版本——点击菜单栏图标弹出精简控制面板，点「开始」即可实时抓取系统声音，屏幕底部浮现不抢焦点、可鼠标穿透、全屏视频上方可见的实时字幕，支持 **流式即时出字 + MLX 句末精校**（含多语种与纯英语极速两档）。

### Step 1.1：初始化 Python 3.12 + MLX 后端环境
1. 创建 `macos/backend/pyproject.toml` 和 `macos/scripts/setup_python.sh`。
2. 在 `setup_python.sh` 中使用 `/opt/homebrew/bin/uv venv --python 3.12 macos/backend/.venv`，安装依赖：
   - 核心服务：`websockets`, `numpy`, `pydantic`
   - 流式与兜底：`sherpa-onnx`
   - MLX STT：`mlx`, `mlx-whisper`, `parakeet-mlx`（若 `parakeet-mlx` 依赖冲突则记录版本并优先确保 `mlx-whisper` + `parakeet-mlx` 兼容安装）
   - 导出与工具：`python-docx`, `huggingface_hub`
3. **验证命令**：
   - 运行 `macos/backend/.venv/bin/python -c "import mlx.core as mx, mlx_whisper, sherpa_onnx; print(mx.default_device())"`，确认输出 `Device(gpu, 0)`。

### Step 1.2：实现模型管理与自动下载（`backend/model_manager.py`）
1. 统一模型存储目录：`~/Library/Application Support/LiveSubtitle/models/`（支持环境变量 `LIVESUBTITLE_DATA_DIR` 覆盖便于测试）。
2. 管理 4 组模型状态检查与下载（默认支持 `HF_ENDPOINT`，国内环境兼容 `https://hf-mirror.com`）：
   - `streaming_paraformer`：`csukuangfj/sherpa-onnx-streaming-paraformer-bilingual-zh-en`（`encoder.int8.onnx`, `decoder.int8.onnx`, `tokens.txt`）
   - `mlx_whisper`：`mlx-community/whisper-large-v3-turbo`（或 4-bit 量化变体，通过 `huggingface_hub.snapshot_download` 拉取）
   - `parakeet_en`：`mlx-community/parakeet-tdt-0.6b-v2`（纯英语极速档）
   - `sensevoice_cpu`：`csukuangfj/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-2024-07-17`（`model.int8.onnx`, `tokens.txt`）
3. 提供 CLI 测试入口 `python model_manager.py --ensure-mvp`，先拉取 `streaming_paraformer` 与默认精校模型。

### Step 1.3：实现双阶段 ASR 管道（`backend/asr_pipeline.py` & `backend/engines/`）
1. `engines/streaming_paraformer.py`：封装 `sherpa_onnx.OnlineRecognizer.from_paraformer`（16kHz、`greedy_search`、`enable_endpoint_detection=True`、`rule1=2.4`, `rule2=1.6`）。
2. `engines/refine_mlx_whisper.py`：封装 `mlx_whisper.transcribe(audio_16k_f32, path_or_hf_repo=..., condition_on_previous_text=False)`，首次加载后常驻内存。
3. `engines/refine_parakeet_mlx.py`：封装 `parakeet_mlx.from_pretrained(...)`，单句 16kHz 音频推理。
4. `engines/refine_sensevoice.py`：封装 `sherpa_onnx.OfflineRecognizer.from_sense_voice`（`use_itn=True`, `language="auto"`）作为 CPU 兜底。
5. `asr_pipeline.py`（严格复刻 Windows 版 `Capture` 断句与精校逻辑）：
   - 接收 16kHz float32 PCM chunk；
   - 计算 RMS 能量与阈值 `speech_th`（默认 `0.008`），配合 `silence`（默认 `0.65s`）、`max_seg`（默认 `8.0s`）和 Paraformer `is_endpoint` 触发断句；
   - 识别过程中节流推送 `partial` 事件，断句时推送 `final` 事件，同时把该句完整 audio buffer（最短 >0.15s）投递至后台精校队列 `rjobs`；
   - 后台精校线程完成识别后执行 **边界重叠字去重（`_dedupe`，检查 4/3/2/1 字重叠）** + **术语表替换（`_apply_replace`）**，推送 `refined` 事件；若 MLX 引擎加载或推理失败，自动回落到 `sensevoice_cpu` 并通知前端。
6. **离线单测验证**：
   - 用一段本地测试 wav（中文 + 英文，可用 `say -o test.aiff` + `afconvert` 生成 16kHz wav）喂给 `asr_pipeline.py`，验证能按顺序输出 `partial` → `final` → `refined`，并打印 MLX 精校耗时（应 < 300ms/句）。

### Step 1.4：实现本地 WebSocket 后端服务（`backend/server.py`）
1. 基于 `websockets` 实现异步服务，监听 `127.0.0.1:<port>`，校验 URL query 中的 `token`。
2. 收到二进制帧直接送入 `asr_pipeline.feed_pcm(bytes)`；收到 JSON 控制指令执行 `start`/`stop`/`update_config`/`check_models`。
3. 进程退出或父进程关闭 stdin 时优雅清理线程和释放模型。
4. **验证**：用 Python 测试脚本连上 `server.py`，发送 `start` + 测试音频 PCM 帧，验证收到完整事件流。

### Step 1.5：搭建 SwiftPM 原生 macOS App 骨架与 Core Audio Process Tap（`app/`）
1. 创建 `macos/app/Package.swift`（`platforms: [.macOS(.v14)]`，executable target `LiveSubtitleApp`，链接 `CoreAudio`, `AudioToolbox`, `AVFoundation`, `AppKit`, `SwiftUI`, `Carbon`）。
2. 创建 `macos/app/Resources/Info.plist`：
   - `CFBundleIdentifier`: `com.local.LiveSubtitle`
   - `LSUIElement`: `true`（纯菜单栏应用，不占 Dock 图标）
   - `NSAudioCaptureUsageDescription`: `"实时字幕需要捕获系统播放的音频，用于本机离线语音识别，不会上传任何数据。"`
3. 实现 `Audio/SystemAudioTap.swift`：
   - 使用 `CATapDescription(stereoGlobalTapButExcludeProcesses: [])`（排除自身 PID，避免回环）+ `AudioHardwareCreateProcessTap` 创建全局系统音频 Tap；
   - 创建私有 Aggregate Device 绑定该 Tap，注册 Core Audio IOProc 回调；
   - 在回调内将任意采样率/双声道音频混成单声道并用 `AVAudioConverter`（或高效线性重采样）转为 **16000Hz Float32 PCM**，每 ~40ms（640 samples）通过 callback 输出 `Data`；
   - 停止时完整销毁 IOProc、Aggregate Device 和 Process Tap（防止系统音频路由残留）。
4. **验证**：编写独立调试开关 `--test-tap`，打包签名后运行 5 秒，播放一段声音，确认控制台打印非零 RMS 音量与稳定的 16kHz 采样率。

### Step 1.6：实现 Swift ↔ Python 桥接、精简菜单栏弹窗与原生悬浮字幕条
1. `Bridge/BackendClient.swift`：
   - 启动 `macos/backend/.venv/bin/python server.py --port <free> --token <uuid>`，读取 `ready` 行后用 `URLSessionWebSocketTask` 建立连接；
   - 将 `SystemAudioTap` 的 PCM `Data` 作为 WebSocket binary message 发送；解析后端 JSON 更新 `AppState`（`@MainActor`）。
2. `UI/SubtitlePanel.swift` + `UI/CaptionOverlayView.swift`：
   - 继承 `NSPanel`，配置：
     - `styleMask = [.borderless, .nonactivatingPanel]`
     - `level = .floating`（或 `.statusBar` 确保压在普通和全屏视频之上）
     - `collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]`
     - `isOpaque = false`, `backgroundColor = .clear`, `hasShadow = false`
     - `ignoresMouseEvents = true`（支持随时切换鼠标穿透）
   - 底部居中半透明圆角胶囊（支持配置宽度占比、高度、字号、透明度、底边距），左侧录制状态红点 + 实时流式原文（精校到达后平滑替换）。
3. `UI/MenuBarPopoverView.swift` + `LiveSubtitleApp.swift`：
   - 使用 SwiftUI `MenuBarExtra`（`.menuBarExtraStyle(.window)`），宽度约 320pt，包含：
     - 顶部状态栏 + **开始 / 停止录制** 主按钮；
     - **引擎快速切换**：多语种 MLX（Whisper Turbo） / 纯英语极速（Parakeet MLX） / CPU 省电（SenseVoice）；
     - **模式切换**：短字幕条 / 长文面板（Phase 2 完善长文）+ **鼠标穿透开关**；
     - **外观滑块**：字号、透明度实时预览；
     - 底部状态提示（模型就绪状态、当前后端连接状态、退出按钮）。

### Step 1.7：打包 `.app` 与非付费证书签名脚本（`scripts/build_app.sh`）
1. `scripts/build_app.sh` 执行：
   - `swift build -c release`；
   - 组装 `macos/build/LiveSubtitle.app/Contents/{MacOS/LiveSubtitleApp, Info.plist, Resources}`；
   - 检查本机钥匙串是否存在自定义代码签名证书（如 `LiveSubtitle Local Dev`）：若存在则 `codesign --force --deep --sign "LiveSubtitle Local Dev"`，否则回落到 `codesign --force --deep --sign -`（ad-hoc）；
   - 打印提示：若想避免每次重编译重弹音频权限，运行一次 `scripts/setup_cert.sh`（或用钥匙串访问创建一张本地自签名代码签名证书）。
2. **Phase 1 验收标准（DoD）**：
   - [ ] 启动 `LiveSubtitle.app` 后仅在顶部菜单栏出现图标，无 Dock 图标；
   - [ ] 点击菜单栏图标弹出精简小弹窗，点「开始」首次正常弹出系统音频捕获权限弹窗，授权后开始抓音；
   - [ ] 播放中文与英文视频（包括全屏播放），屏幕底部实时出现字幕且不抢焦点、点击字幕区域可穿透操作下方视频；
   - [ ] 流式出字后 0.5 秒内可见 MLX 精校结果更新，切换「多语种 MLX」与「纯英语极速」均可正常工作。

---

## Phase 2：功能完整对齐原版（MLX 离线翻译 + 长文面板 + 全局热键 + 历史记录/术语表/Word 导出）

**Phase 2 目标**：补齐 Windows 版全部高频实用能力，保持菜单栏小弹窗精简克制，复杂管理（历史详情、术语表）按需弹出轻量副窗。

### Step 2.1：MLX 离线翻译模块（`backend/translator.py`）
1. 依赖补充：`mlx-lm`（安装到 `backend/.venv`）。
2. 实现 `MLXTranslator` + 独立后台 `TranslationWorker` 线程：
   - 默认模型：`mlx-community/Qwen2.5-1.5B-Instruct-4bit`（或 `Qwen3-0.6B-4bit` / `Qwen2.5-0.5B-Instruct-4bit` 可配置，体积极小、M5 延迟 <100ms）；
   - 保留原版三大优化：**懒加载**（开启翻译且首次遇到外语句子才加载）、**中文检测直接跳过**（CJK 比例 > 50% 不翻译）、**句子级 LRU 缓存**（容量 4000，命中直接返回）；
   - **升级点**：将用户配置的术语表（`asr.replace` / `translate.glossary`）动态注入翻译 system prompt，确保专有名词（如 F1 车手名、技术缩写）译法一致。
3. 在 `asr_pipeline.py` 中：当 `final` 或 `refined` 产出且翻译开启时，异步投递给 `TranslationWorker`，产出后推送 `{"type": "translated", "idx": ..., "translation": ...}`。
4. **验证**：单测英→中、日→中、纯中文跳过、缓存命中耗时（<1ms）。

### Step 2.2：历史记录与 Word 导出（`backend/history.py` & `backend/exporter.py`）
1. `history.py`：每次停止录制且有有效句段时自动保存一条 JSON 到 `~/Library/Application Support/LiveSubtitle/history/<id>.json`（含时间、时长、引擎、每段 `t`/`text`/`translation`、已导出 `docx` 路径）。
2. `exporter.py`：使用 `python-docx` 生成带标题、时长字数摘要、时间轴 `[MM:SS]` 原文 + 译文的 `.docx` 到 `~/Library/Application Support/LiveSubtitle/exports/`，中文字体使用 `PingFang SC`。
3. 在 `server.py` 中接通 `list_history`、`get_history`、`delete_history`、`export_docx` 指令，导出完成后返回文件路径供 Swift 调用 `NSWorkspace.shared.activateFileViewerSelecting` 或直接打开。

### Step 2.3：长文悬浮面板 & 双语字幕渲染（`app/Sources/LiveSubtitleApp/UI/`）
1. 升级 `CaptionOverlayView.swift`：
   - 当存在译文时自动两行展示（主行译文、副行原文，或按配置排序），自动根据 `width_pct` / `font` / `alpha` / `bottom_margin` 实时响应调整。
2. 实现 `LongOverlayView.swift`（右侧长文滚动面板）：
   - 复用 `SubtitlePanel` 机制，切换到长文模式时平滑调整窗口几何到右侧（`width`, `height_pct`, `right_margin`）；
   - 显示带时间戳的完整流式对话列表，支持自动滚底（`follow`）与向上翻阅（关闭鼠标穿透或热键翻页）。

### Step 2.4：原生全局热键（`app/Sources/LiveSubtitleApp/Hotkeys/GlobalHotkeyManager.swift`）
1. 使用 Carbon `RegisterEventHotKey` + `InstallApplicationEventHandler` 注册全局快捷键（**优势：无需申请「辅助功能 Accessibility」权限**）。
2. 默认热键映射到 macOS 习惯（均可在配置修改）：
   - `Cmd + Option + Shift + S`：开始 / 停止录字幕
   - `Cmd + Option + Shift + L`：短字幕 / 长文面板切换
   - `Cmd + Option + Shift + T`：翻译 开 / 关
   - `Cmd + Option + Shift + M`：鼠标穿透 开 / 关
   - `Cmd + Option + Shift + Q`：停止并隐藏悬浮窗
   - `Cmd + Option + Shift + O`：打开/唤出历史与设置小窗
3. 热键冲突时在 `AppState` 记录告警，在菜单栏小弹窗中温和提示而不崩溃。

### Step 2.5：完善菜单栏小弹窗与轻量管理副窗（`MenuBarPopoverView.swift` & `HistoryGlossarySheet.swift`）
1. **菜单栏小弹窗（保持精简）**：
   - 新增「翻译开关」、最近 3 条历史记录快捷入口（点击一键复制全文或导出 Word）、「管理历史 / 术语 / 模型…」按钮。
2. **按需打开的轻量独立窗口（`HistoryGlossarySheet.swift`，3 个极简 Tab）**：
   - **历史记录**：左侧列表 + 右侧双语全文 +「复制全文」「导出 Word」「删除」按钮；
   - **术语表**：左右两列（原词 → 替换词）增删即刻生效并同步 `config.json` 与后端；
   - **模型与引擎**：查看 4 个模型 + 翻译模型下载状态、磁盘占用，支持一键下载（实时进度条）和自定义 `HF_ENDPOINT` 镜像。

### Step 2.6：单实例保护、配置持久化与完整验收
1. Swift 启动时检查 `NSRunningApplication.runningApplications(withBundleIdentifier:)`，若已有实例在运行则直接激活并退出新进程。
2. 完整持久化 `~/Library/Application Support/LiveSubtitle/config.json`（外观、引擎、翻译、热键、术语表）。
3. **Phase 2 验收标准（DoD）**：
   - [ ] 播放英文或日文视频时，悬浮字幕实时显示原文 + MLX 离线中文译文；播放中文视频时自动跳过翻译不占算力；
   - [ ] 全局热键在任意前台应用（含全屏视频播放器）中均可秒切开始/停止、长短模式、翻译开关、鼠标穿透；
   - [ ] 停止录制后自动写入历史记录，可在弹窗或历史窗口中查看全文并一键导出为排版正常的 `.docx`；
   - [ ] 在术语表添加纠错词后，新识别句子与翻译结果立即生效；
   - [ ] 重新运行 `scripts/build_app.sh` 产出完整 `LiveSubtitle.app`，退出应用后无残留 Python 子进程。
