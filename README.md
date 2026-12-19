# 实时字幕 · Windows Vulkan 版

> 把电脑里正在播放的声音，变成屏幕上一行行清晰的字幕。

一个面向 Windows 的本地实时字幕工具：苹果风格的浅灰半透明界面，支持 AMD、NVIDIA 等 Vulkan 显卡，**不需要 CUDA**；识别、字幕、术语和历史都在本机完成，装好后即可离线使用。

本项目是「实时字幕」的 Windows 社区适配版。macOS 版本由我的朋友另行完成，使用 Apple MLX 路线；Windows 版重新实现了界面和推理接入，并针对通用 Vulkan 显卡与首次安装体验做了适配。

![快捷控制面板](<src/release_docs/界面预览/快捷控制面板.png>)

## ✨ 主要特性

- **实时字幕**：捕获系统默认播放设备的声音，边说边出字，再通过悬浮字幕显示。
- **Vulkan GPU 精校**：句末自动用 Whisper large-v3-turbo 重新识别整句，替换成更准确、带标点的字幕。AMD / NVIDIA 通用，无需 CUDA、cuDNN 或 CTranslate2。
- **CPU 双通道**：没有 Vulkan 也能用。Paraformer 流式出字 + SenseVoice 句末精校，可在快捷面板切换。
- **苹果风浅灰界面**：圆角卡片、左侧导航、半透明磨砂质感，能隐约透出桌面颜色。
- **字幕外观可调**：字号、背景不透明度、短字幕条 / 长文面板、鼠标穿透、悬浮窗预览。
- **常用功能齐全**：历史记录、术语词典自动纠错、Word 导出、文本日志、分页日志、托盘和全局热键（`S/O/P/L/M/Q/X`）。
- **轻量安装**：压缩包约 86 MiB，不捆绑大模型。首次双击 exe 会自动下载并做 SHA-256 校验（共约 1.26 GiB）；支持断点续传与重试，装好后完全离线。**不需要 Python，也不需要让 AI 帮忙装。**

![首次安装模型](<src/release_docs/界面预览/首次安装模型.png>)

## 📦 快速开始

1. 从 [Releases](../../releases/latest) 下载 `LiveSubtitle-Vulkan-Portable.zip` 和同名 `.sha256.txt`（验证完整性可选）。
2. 完整解压到一个普通文件夹：不要只拖走 `实时字幕.exe`，`_internal`、`gpu_py`、`amd_runtime` 等要保持在同一目录。
3. 双击 `实时字幕.exe`。首次启动会显示「安装本地识别模型」窗口，自动下载：
   - Whisper large-v3-turbo Q8_0（Vulkan 句末精校，约 834 MiB）
   - Paraformer 流式模型（即时字幕，约 226 MiB）
   - SenseVoice 模型（CPU 句末精校，约 228 MiB）
4. 模型安装完成后自动进入快捷控制面板。点击「开始」或按 `Ctrl + Alt + Shift + S`；再按一次停止并保存历史。
5. 之后每次启动直接可用，不再需要联网下载。模型保存在程序目录的 `models` 下。

**运行要求：** Windows 10 / 11 x64；GPU 模式需要支持 Vulkan 的显卡和驱动；首次安装模型需要网络，并预留约 1.4 GiB 磁盘空间。无 Vulkan 时可在面板切到「CPU 双通道」。

> 首个版本为未签名的个人发布。如果 Windows SmartScreen 拦截，请选择「更多信息 → 仍要运行」；程序不写注册表，删除整个文件夹即可卸载。

## 🖥️ 功能预览

| 历史记录 | 模型与引擎 |
|---|---|
| ![历史记录](<src/release_docs/界面预览/历史记录.png>) | ![模型与引擎](<src/release_docs/界面预览/模型与引擎.png>) |

| 术语词典 | 悬浮字幕 |
|---|---|
| ![术语词典](<src/release_docs/界面预览/术语词典.png>) | ![悬浮字幕](<src/release_docs/界面预览/悬浮字幕.png>) |

## 🧠 技术路线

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

## 📁 仓库结构

```text
ui/                              PySide6 界面、控制器、识别后端、首启模型安装器
src/gpu_py/amd_bridge.py         Vulkan whisper-server 桥接（内部沿用旧文件名以兼容配置）
src/build_ui_release.py          发行打包脚本（需本地完整素材）
src/release_docs/                使用说明、测试报告、第三方许可说明、界面预览
```

注：完整构建还需要 PyInstaller 输出、Vulkan 运行时文件和模型素材；这些大文件不提交进仓库，发布时请直接使用 Release 里的压缩包。

## 🍎 Mac 版

macOS 版本由我的朋友另行适配，使用 Apple MLX 本地推理路线，不在本仓库内。Mac 与 Windows 版本的界面风格和功能保持相近；由于 MLX 不支持 Windows，Windows 版采用跨厂商的 Vulkan 方案。

## 🔐 隐私

模型安装完成后，音频采集、语音识别、字幕历史和术语都在本机处理，不上传语音或字幕。推理服务只监听 `127.0.0.1` 的随机端口。只有首次模型下载会访问镜像网络。

## ⚙️ 已实测

- AMD Radeon RX 7900 XT（Windows 10）：真实系统回环采集 → Paraformer 即时字幕 → AMD Vulkan 句末精校 → 历史保存，通过。
- NVIDIA GeForce RTX 4070 Laptop GPU（Windows 11，驱动 581.42）：同一运行时与 GGML Q8_0，`using Vulkan0 backend`，中文测试句 `Whisper` 精校正确；预热后常驻服务单次约 0.5 秒。
- CPU 双通道：SenseVoice 句末精校 2 句，不调用 Vulkan，通过。
- 界面：鼠标穿透、短/长字幕、字号/透明度、文字日志、术语、历史复制/删除/导出 Word、日志窗口、首次模型安装、断点续传等自动化回归。
- 详细记录见 [测试报告](<src/release_docs/测试报告.md>)，操作见 [使用说明](<src/release_docs/使用说明.txt>)。

**已知边界：** 自动翻译（原 opus-mt 组件）未内置，本版无翻译页与 T 热键；多显示器/不同 DPI 未系统测试；托盘单击与 O/P/L/M/Q 热键只做了代码路径与注册检查，S/X 热键有真实按键验证。

## 🙏 致谢

感谢原「实时字幕」程序及 macOS 适配的作者，也感谢这些开源项目：whisper.cpp、Whisper、sherpa-onnx、PySide6/Qt、PyAudioWPatch、python-docx。第三方许可与来源见 [第三方许可与来源](<src/release_docs/第三方许可与来源.txt>)。

本项目是非官方社区适配，与原始程序的作者不构成隶属关系；原程序及依赖的版权归各自作者。
