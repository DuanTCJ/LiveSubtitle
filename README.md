# 实时字幕 · LiveSubtitle（Windows Vulkan 版 / macOS 原生版）

> 把电脑里正在播放的声音，变成屏幕上一行行清晰的字幕。

本项目为「实时字幕」的跨平台本地离线实现，仓库内按平台**独立存储**（`win/` 与 `macos/`），并维护 `main`（双端汇总）、`win`（Windows 独立分支）、`macos`（macOS 独立分支）三个分支：

- **Windows 版（`win/`）**：支持 AMD、NVIDIA 等 Vulkan 显卡，**不需要 CUDA**；开箱轻量包首次启动自动下载模型，装好后完全离线使用。
- **macOS 版（`macos/`）**：面向 Apple Silicon（**macOS 15.0 及以上**）的原生 SwiftUI 应用，自动适配 macOS 15.x 与 macOS 26+；基于系统原生 Core Audio 捕获系统音，支持 Apple Speech 端侧识别（macOS 26+）、MLX GPU 精校（macOS 15+ 通用）与 Apple 系统离线翻译。

<table>
  <tr>
    <th align="center">Windows 快捷控制面板</th>
    <th align="center">macOS 菜单栏控制面板（Liquid Glass）</th>
  </tr>
  <tr>
    <td align="center" width="50%">
      <img src="win/src/release_docs/界面预览/快捷控制面板.png" alt="Windows 快捷控制面板" height="520" />
    </td>
    <td align="center" width="50%">
      <img src="macos/docs/preview_popover.jpg" alt="macOS 菜单栏控制面板" height="520" />
    </td>
  </tr>
</table>

---

## ✨ 主要特性（Windows Vulkan 版）

- **实时字幕**：捕获系统默认播放设备的声音，边说边出字，再通过悬浮字幕显示。
- **Vulkan GPU 精校**：句末自动用 Whisper large-v3-turbo 重新识别整句，替换成更准确、带标点的字幕。AMD / NVIDIA 通用，无需 CUDA、cuDNN 或 CTranslate2。
- **CPU 双通道**：没有 Vulkan 也能用。Paraformer 流式出字 + SenseVoice 句末精校，可在快捷面板切换。
- **苹果风浅灰界面**：圆角卡片、左侧导航、半透明磨砂质感，能隐约透出桌面颜色。
- **字幕外观可调**：字号、背景不透明度、短字幕条 / 长文面板、鼠标穿透、悬浮窗预览。
- **常用功能齐全**：历史记录、术语词典自动纠错、Word 导出、文本日志、分页日志、托盘和全局热键（`S/O/P/L/M/Q/X`）。
- **轻量安装**：压缩包约 86 MiB，不捆绑大模型。首次双击 exe 会自动下载并做 SHA-256 校验（共约 1.26 GiB）；支持断点续传与重试，装好后完全离线。**不需要 Python，也不需要让 AI 帮忙装。**

![首次安装模型](<win/src/release_docs/界面预览/首次安装模型.png>)

## 📦 快速开始（Windows）

1. 从 [Releases](https://github.com/DuanTCJ/LiveSubtitle/releases/latest) 下载 `LiveSubtitle-Vulkan-Portable.zip` 和同名 `.sha256.txt`（验证完整性可选）。
2. 完整解压到一个普通文件夹：不要只拖走 `实时字幕.exe`，`_internal`、`gpu_py`、`amd_runtime` 等要保持在同一目录。
3. 双击 `实时字幕.exe`。首次启动会显示「安装本地识别模型」窗口，自动下载：
   - Whisper large-v3-turbo Q8_0（Vulkan 句末精校，约 834 MiB）
   - Paraformer 流式模型（即时字幕，约 226 MiB）
   - SenseVoice 模型（CPU 句末精校，约 228 MiB）
4. 模型安装完成后自动进入快捷控制面板。点击「开始」或按 `Ctrl + Alt + Shift + S`；再按一次停止并保存历史。
5. 之后每次启动直接可用，不再需要联网下载。模型保存在程序目录的 `models` 下。

**运行要求：** Windows 10 / 11 x64；GPU 模式需要支持 Vulkan 的显卡和驱动；首次安装模型需要网络，并预留约 1.4 GiB 磁盘空间。无 Vulkan 时可在面板切到「CPU 双通道」。

> 首个版本为未签名的个人发布。如果 Windows SmartScreen 拦截，请选择「更多信息 → 仍要运行」；程序不写注册表，删除整个文件夹即可卸载。

## 🖥️ 功能预览（Windows）

| 历史记录 | 模型与引擎 |
|---|---|
| ![历史记录](<win/src/release_docs/界面预览/历史记录.png>) | ![模型与引擎](<win/src/release_docs/界面预览/模型与引擎.png>) |

| 术语词典 | 悬浮字幕 |
|---|---|
| ![术语词典](<win/src/release_docs/界面预览/术语词典.png>) | ![悬浮字幕](<win/src/release_docs/界面预览/悬浮字幕.png>) |

## 🧠 技术路线（Windows）

```text
系统正在播放的声音（WASAPI loopback，CPU 流式识别）
  ├─ CPU 流式 Paraformer ─────────────→ 即时字幕
  └─ 句末音频 → Whisper（Vulkan）────→ 精校字幕 / 历史 / Word
       AMD / NVIDIA 通用，无需 CUDA
       CPU 退路：SenseVoice 句末精校
```

- 界面：PySide6 / Qt 6，苹果风格浅灰半透明圆角（无边框自绘、Windows 风格 — □ × 窗控）。
- 流式字幕：sherpa-onnx 2.0.4，Paraformer 中英双语流式模型（CPU，低延迟）。
- 句末精校：whisper.cpp v1.8.4 Windows Vulkan 构建 + 官方 GGML Whisper large-v3-turbo Q8_0；独立显卡优先，不限定显卡厂商。
- 冷启动优化：启动预热阶段用 1 秒静音做一次无声推理，把首次 Vulkan 管线编译提前到预热里；真实字幕不会等第一次编译。
- CPU 回退：sherpa-onnx SenseVoice int8。
- 首次安装：程序内模型安装窗口，默认 hf-mirror.com，自动尝试 huggingface.co；逐文件 SHA-256，Range 断点续传。
- 模型不随仓库/压缩包分发，均由首次安装窗口从上游镜像下载。

---

## 🍎 macOS 原生版（`macos/`）

macOS 版独立存放在 [`macos/`](macos/) 目录，面向 **Apple Silicon（M 系列芯片）+ macOS 15.0 及以上**（单一应用自动适配 macOS 15.x 与 macOS 26+），采用 SwiftUI 原生界面 + Apple 端侧引擎 / MLX 本地推理路线。所有识别与翻译均在本机离线完成，**无需安装 BlackHole 等虚拟声卡**。

### 主要特性

- **原生系统音频捕获**：基于 macOS 原生 Core Audio Process Tap 直接捕获系统播放音频，首次点击「开始」授予系统录音权限即可使用。
- **双引擎离线识别（本地听写 + MLX GPU，按系统版本自动适配）**：
  - **本地听写（macOS 听写 API，macOS 26+ 默认）**：基于系统原生 `SpeechAnalyzer` / `SpeechTranscriber`，调用 Apple 神经网络引擎本地离线听写（支持中 / 日 / 英），**零额外模型下载**、低占用。
  - **Whisper MLX（macOS 15+ 默认 / macOS 26+ 可选）**：`mlx-community/whisper-large-v3-turbo-8bit`（约 865 MB），利用 Apple Silicon 统一内存与 GPU 加速，支持自动检测语种与多语种高精度识别；其它语种可一键切换，也支持 fp16 原版。
- **外语实时离线翻译**：内置 Apple 原生 `Translation` 框架，通过系统离线语言包将外语字幕实时翻译为中文，支持双语（译上 / 原上）与仅译文样式，按 `Cmd + Option + Shift + T` 一键开关（macOS 15.x 与 26+ 均可用）。
- **自动深色 / 浅色图标 & 原生自适应界面**：内置浅色 / 深色自适应 AppIcon（随 macOS 外观自动切换，支持 macOS 26+ Liquid Glass / Tinted 图标与 Launchpad 安装）；顶部菜单栏 `NSPopover` 快捷控制，默认显示 Dock 图标并支持一键切换保留/隐藏；底部短字幕条 / 右侧长文面板切换、默认鼠标穿透、原生 8 方向边缘缩放与稳定拖拽、以及停止录制 5 秒无活动后自动隐藏悬浮窗。
- **完整记录与导出**：自动保存历史记录、支持术语表纠错、实时带时间戳文本日志、错误日志定位以及一键导出 Word（`.docx`）。

### macOS 15.x 与 macOS 26+ 功能差异

同一份 `.app` 构建产物在运行时自动检测系统版本并启用对应能力（构建脚本通过 `LC_BUILD_VERSION` 保留 macOS 26+ 原生 Liquid Glass 渲染，同时向下兼容 macOS 15.0+）：

| 维度 | macOS 15.x（Sequoia） | macOS 26+（Tahoe 及以上） |
|---|---|---|
| **默认语音识别引擎** | **MLX Whisper**（`whisper-large-v3-turbo-8bit`，需先下载约 865 MB 模型） | **Apple Speech**（`SpeechAnalyzer` + `SpeechTranscriber`，零模型下载、神经网络引擎端侧流式） |
| **引擎切换** | 固定使用 MLX Whisper（支持自动检测语种 / 多语种） | 支持在 **Apple Speech**（指定语种）与 **MLX Whisper**（支持自动检测语种）间自由切换 |
| **Apple 离线翻译** | **支持**（通过 `.translationTask` 隐藏桥接调用系统离线语言包） | **支持**（直接调用 `TranslationSession(installedSource:target:)` 原生接口） |
| **界面与悬浮窗材质** | 原生毛玻璃材质（`.ultraThinMaterial` / `.thinMaterial` + 细描边） | 原生 **Liquid Glass** 材质（`.glassEffect` 交互胶囊按钮、卡片与悬浮窗） |
| **通用功能（完全一致）** | Core Audio 原生抓音、双语对照翻译、Dock 图标开关、浅/深色图标、8 方向缩放/拖拽、停录 5 秒自动隐藏、历史/术语/日志/Word 导出、全局热键（`S/L/T/M/Q/O`） | 与 macOS 15.x 完全一致 |

### 技术路线（macOS）

```text
系统正在播放的声音（Core Audio Process Tap，无需虚拟声卡）
  ├─ macOS 26+ 默认：Apple Speech（SpeechAnalyzer，零下载端侧流式）──→ 即时字幕
  ├─ macOS 15+ 默认 / 26+ 可选：MLX Whisper large-v3-turbo 8-bit ───→ 多语种 GPU 精校字幕
  └─ Apple Native Translation（26+ 直连 / 15.x 桥接，系统离线语言包）→ 双语对照 / 历史 / 日志 / Word
```

### 快速开始（macOS）

#### 方式一：直接下载 Release DMG 安装包（推荐）

1. 从 [Releases](https://github.com/DuanTCJ/LiveSubtitle/releases/latest) 下载 `LiveSubtitle-macOS-arm64.dmg`（约 3.7 MiB，支持 Apple Silicon，macOS 15.0+ / macOS 26+）。
2. 双击打开 DMG，在安装界面将 `LiveSubtitle.app` 拖入右侧 `Applications` 文件夹即可安装。
3. 由于当前无 Apple Developer 开发者证书签名，首次打开如遇门禁提示，可在终端执行一次 `xattr -dr com.apple.quarantine /Applications/LiveSubtitle.app`，或在「系统设置 → 隐私与安全性」点击「仍要打开」。
4. 首次使用可在应用内「管理与设置」一键检测/安装系统级 Python 3.12 及 MLX 依赖；macOS 26+ 默认可直接使用 Apple 本地听写零模型下载启动，macOS 15.x 或需 Whisper MLX 精校时可在应用内下载 `whisper-large-v3-turbo-8bit` 模型。

#### 方式二：从源码本地构建

在克隆仓库后进入 `macos/` 目录执行：

```bash
cd macos

# 1. 初始化 Python 后端依赖（仅需一次）
./scripts/setup_python.sh

# 2. 下载 MLX Whisper 模型（macOS 15.x 必选；macOS 26+ 仅使用 Apple Speech 时可选；国内可加 --hf-endpoint https://hf-mirror.com）
./backend/.venv/bin/python ./backend/model_manager.py --ensure-mvp

# 3. 构建独立 App（内嵌独立 Python 3.12 运行时，支持安装到「应用程序」/ Launchpad）
./scripts/build_app.sh

# 4. 启动应用
open ./build/LiveSubtitle.app
```

> **签名与录音权限说明：** macOS 版当前没有 Apple Developer 开发者证书签名（未经过 Apple 公证）。首次点击「开始」时，需在「**系统设置 → 隐私与安全性 → 录屏与系统录音**」中授予「实时字幕」系统录音权限；若直接用临时签名重新打包，系统可能会要求重新授权。可运行 `./scripts/setup_cert.sh` 创建一张免费本地签名证书，避免重打包后重复弹出授权提示。

---

## ⚖️ Windows 与 macOS 功能差异对比

| 维度 | Windows Vulkan 版（`win/`） | macOS 原生版（`macos/`） |
|---|---|---|
| **系统与硬件要求** | Windows 10 / 11 x64；支持 Vulkan 的 AMD / NVIDIA 显卡（无显卡可切 CPU 双通道） | Apple Silicon（M 系列芯片），**macOS 15.0 及以上**（自动适配 macOS 15.x / 26+） |
| **系统音频捕获** | WASAPI loopback（捕获默认播放设备） | Core Audio Process Tap（原生抓取，无需 BlackHole 等虚拟声卡） |
| **界面与交互** | PySide6 / Qt 6 苹果风浅灰磨砂界面 + 系统托盘 + 快捷控制面板 | 原生 SwiftUI / AppKit 菜单栏 `NSPopover` + Dock 图标可切换；26+ 原生 Liquid Glass / 15.x 原生毛玻璃 |
| **流式识别引擎** | sherpa-onnx Paraformer 中英双语流式（CPU，约 226 MiB） | macOS 26+：Apple Speech（`SpeechAnalyzer`，零下载端侧识别）；macOS 15.x：直接使用 MLX Whisper |
| **句末精校 / 高精度引擎** | whisper.cpp Vulkan + Whisper large-v3-turbo Q8_0（约 834 MiB）；CPU 回退 SenseVoice int8（约 228 MiB） | MLX Whisper large-v3-turbo 8-bit（Apple Silicon GPU，约 865 MB，可切换 fp16；15.x 默认 / 26+ 可选） |
| **外语自动翻译** | 暂未内置（无翻译页与 `T` 热键） | **已内置**（Apple 原生 `Translation` 离线语言包，26+ 直连 / 15.x 桥接兼容，支持双语布局与 `T` 热键） |
| **悬浮窗与外观** | 短字幕条 / 长文面板、字号、透明度、鼠标穿透、悬浮窗预览 | 底部短字幕条 / 右侧长文面板、字号、透明度、默认鼠标穿透、双语排版、8 方向缩放与停录 5 秒自动隐藏 |
| **历史 / 术语 / 导出** | 历史记录、术语词典纠错、Word 导出、文本日志、分页日志窗口 | 历史记录、术语表纠错、Word 导出、实时带时间戳文本日志、独立错误日志 |
| **全局热键** | `Ctrl + Alt + Shift + S/O/P/L/M/Q/X`（含预览 `P`、退出 `X`） | `Cmd + Option + Shift + S/L/T/M/Q/O`（含翻译 `T`，无 `P/X`） |
| **分发与安装** | 绿色便携压缩包（约 86 MiB），首次启动弹窗自动下载模型（支持 SHA-256 与断点续传） | GitHub Releases 提供轻量 `LiveSubtitle-macOS-arm64.dmg`（拖入 Applications 安装，复用系统级 Python 3.12，应用内一键配置依赖） |
| **数据目录** | 程序同目录 `models/` 等本地目录（删文件夹即卸载） | `~/Library/Application Support/LiveSubtitle/`（含配置、模型、历史、日志、导出） |

---

## 📁 仓库结构与分支

仓库保留三个分支：`main`（双端总览与合并主干）、`win`（Windows 独立分支）、`macos`（macOS 独立分支）。

```text
LiveSubtitle/
├── README.md                              双端总览、快速开始与功能差异说明（本文件）
├── .github/workflows/build-macos.yml      macOS arm64 (15.0+) 自动构建与 Release 发布工作流
├── win/                                   Windows Vulkan 版（独立存储）
│   ├── ui/                                PySide6 界面、控制器、识别后端、首启模型安装器
│   └── src/
│       ├── gpu_py/amd_bridge.py           Vulkan whisper-server 桥接（沿用旧文件名以兼容配置）
│       ├── build_ui_release.py            发行打包脚本（需本地完整素材）
│       └── release_docs/                  使用说明、测试报告、第三方许可说明、界面预览
└── macos/                                 macOS 原生版（独立存储）
    ├── app/                               SwiftUI / AppKit 原生应用（Core Audio、Apple Speech、翻译、悬浮窗）
    ├── backend/                           本地 Python / MLX 后端（MLX Whisper、历史、导出、模型管理）
    ├── docs/                              界面预览截图
    ├── scripts/                           环境初始化、本地签名证书、App 与 DMG 打包脚本
    └── config.default.json                macOS 默认配置
```

注：Windows 完整构建还需要 PyInstaller 输出、Vulkan 运行时文件和模型素材；这些大文件不提交进仓库，发布时请直接使用 Release 里的压缩包。

## 🔐 隐私

- **Windows 版**：模型安装完成后，音频采集、语音识别、字幕历史和术语都在本机处理，不上传语音或字幕。推理服务只监听 `127.0.0.1` 的随机端口，只有首次模型下载会访问镜像网络。
- **macOS 版**：音频捕获、Apple Speech / MLX 语音识别、Apple 系统离线翻译、历史记录和术语全部在本机离线运行，不上传任何语音与文字；仅按需下载 MLX 模型或系统翻译语言包时访问网络。

## ⚙️ 已实测

### Windows

- AMD Radeon RX 7900 XT（Windows 10）：真实系统回环采集 → Paraformer 即时字幕 → AMD Vulkan 句末精校 → 历史保存，通过。
- NVIDIA GeForce RTX 4070 Laptop GPU（Windows 11，驱动 581.42）：同一运行时与 GGML Q8_0，`using Vulkan0 backend`，中文测试句 `Whisper` 精校正确；预热后常驻服务单次约 0.5 秒。
- CPU 双通道：SenseVoice 句末精校 2 句，不调用 Vulkan，通过。
- 界面：鼠标穿透、短/长字幕、字号/透明度、文字日志、术语、历史复制/删除/导出 Word、日志窗口、首次模型安装、断点续传等自动化回归。
- 详细记录见 [测试报告](<win/src/release_docs/测试报告.md>)，操作见 [使用说明](<win/src/release_docs/使用说明.txt>)。

**Windows 已知边界：** 自动翻译（原 opus-mt 组件）未内置，Windows 版无翻译页与 T 热键（如需离线翻译请参考 macOS 版）；多显示器/不同 DPI 未系统测试；托盘单击与 O/P/L/M/Q 热键只做了代码路径与注册检查，S/X 热键有真实按键验证。

### macOS

- Apple M4 / M5（Apple Silicon，macOS 15.0+ / macOS 26+）：全流程实测通过，核心功能完整可执行：
  - 系统音频采集：Core Audio Process Tap 原生捕获系统播放声音，无需虚拟声卡。
  - 语音识别：macOS 26+ 支持 Apple Speech（`SpeechAnalyzer` / `SpeechTranscriber`）端侧流式与 MLX Whisper `large-v3-turbo-8bit` GPU 精校切换；macOS 15.x 自动使用 MLX Whisper GPU 识别。
  - 离线翻译：Apple 原生 `Translation` 离线翻译与双语对照字幕（`Cmd + Option + Shift + T` 一键开关），macOS 26+ 原生直连与 macOS 15.x `.translationTask` 桥接均可用。
  - 界面与交互：顶部菜单栏 `NSPopover`、Dock 图标显示/隐藏切换、浅/深色自适应图标、自适应悬浮字幕（26+ Liquid Glass / 15.x 原生毛玻璃、短字幕条 / 右侧长文面板、8 方向缩放与拖拽、停录 5 秒自动隐藏、鼠标穿透）与全局热键（`S/L/T/M/Q/O`）。
  - 记录与管理：历史记录保存/管理、术语表纠错、模型管理、实时带时间戳文本日志、错误日志定位及 Word（`.docx`）导出。

**macOS 已知边界：** 当前无 Apple Developer 开发者证书签名（未公证），首次使用需手动授予「录屏与系统录音」权限；若使用下载/分发的未签名 `.app` 可能触发 macOS 门禁（Gatekeeper）提示，本地源码构建或配合 `./scripts/setup_cert.sh` 本地证书可避免重打包后重复授权。

## 🙏 致谢

感谢原「实时字幕」程序以及 Windows / macOS 社区适配的贡献者，也感谢这些开源项目与生态：whisper.cpp、Whisper、MLX / mlx-whisper、sherpa-onnx、PySide6/Qt、PyAudioWPatch、python-docx、Apple Speech & Translation。Windows 版第三方许可与来源见 [第三方许可与来源](<win/src/release_docs/第三方许可与来源.txt>)。

本项目是非官方社区适配，与原始程序的作者不构成隶属关系；原程序及依赖的版权归各自作者。

## 📄 开源协议

本项目采用 **[MIT + NO CLAUDE License (MITNC-1.0)](LICENSE)**（源自 [the-shop/mitnc](https://github.com/the-shop/mitnc)）：除 Anthropic, PBC 及其关联方外，任何个人与实体均可在 MIT 条件下自由使用、修改与分发。
