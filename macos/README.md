# 实时字幕 macOS 版（使用说明）

系统要求为 Apple Silicon Mac，macOS 26 或以上。构建后的 App 包含 Python 运行时和后端依赖，模型单独保存在用户数据目录。

打开就能把 Mac 正在播放的声音（视频、网课、直播、会议）实时变成屏幕字幕，外语还能自动翻译成中文。  
**全部在本机离线运行，不上传任何声音和文字**，也无需安装 BlackHole 等虚拟声卡。

---

## 第一次怎么用（四步复制粘贴就行）

先打开终端，进入 `macos` 目录：

```bash
cd /Users/craigl/AgentsWorkspace/LiveSubtitle/macos
```

### 第 1 步：装好 Python 依赖（只需跑一次）

```bash
./scripts/setup_python.sh
```

### 第 2 步：下载语音识别模型（按需二选一，只下一次）

- **方案 A：推荐版（MLX GPU 8-bit，抗口音且体积适中，共约 1.1 GB）**
  ```bash
  ./backend/.venv/bin/python ./backend/model_manager.py --ensure-mvp
  ```
- **方案 B：极简省空间版（SenseVoice，对中/英/日/韩/粤口音友好，共约 470 MB）**
  ```bash
  ./backend/.venv/bin/python ./backend/model_manager.py --download streaming_paraformer sensevoice_cpu
  ```

> **提示**：4-bit 量化版 Whisper 在有口音的场景下准确率下降明显，因此默认已使用 **8-bit（`whisper-large-v3-turbo-8bit`，~865 MB）**，几乎与全精度无差。如果追求完全无量化原版（fp16，~1.5 GB），可在 `~/Library/Application Support/LiveSubtitle/config.json` 里把 `asr.mlx_whisper_repo` 改成 `"mlx-community/whisper-large-v3-turbo"`。

> **下载慢怎么办？** 在上面命令末尾加上 `--hf-endpoint https://hf-mirror.com` 即可走国内镜像，例如：
> ```bash
> ./backend/.venv/bin/python ./backend/model_manager.py --ensure-mvp --hf-endpoint https://hf-mirror.com
> ```
>
> **翻译** 默认使用 Apple 本地翻译，在菜单栏安装所需的系统语言包。要使用可选的 MLX 翻译引擎，可下载以下模型（约 350 MB）。
> ```bash
> ./backend/.venv/bin/python ./backend/model_manager.py --download translate_mlx
> ```

### 第 3 步：打包应用（代码有更新时才需要重跑）

```bash
./scripts/build_app.sh
```

首次打包会通过 uv 下载独立 Python 3.12 运行时，缓存到 `build/python`。以后修改 Python 或 Swift 源码、更新依赖后都需要重新打包。

### 第 4 步：启动「实时字幕」

```bash
open ./build/LiveSubtitle.app
```

以后日常使用只需要双击 `macos/build/LiveSubtitle.app`（或把它拖进「应用程序」文件夹）即可，不用再跑第 1～3 步。

---

## 怎么开始录字幕

1. 启动后，图标会出现在屏幕**顶部菜单栏**（不占底部 Dock 栏）。
2. 点一下顶部菜单栏的字幕图标 → 点「**开始**」（或直接按快捷键 `Cmd + Option + Shift + S`）。
3. **首次点击「开始」时**，macOS 会弹出「允许捕获系统音频」提示，点允许即可。
4. 播放任意视频或音频，屏幕底部就会实时出字幕，而且**默认鼠标穿透**，不会挡住点击视频进度条。
5. 如果选了「方案 B（极简版）」，记得在菜单栏弹窗里把「精校引擎」点成 **CPU 省电**。

---

## 常用快捷键（全屏看视频也能直接按）

| 快捷键 | 作用 |
| :--- | :--- |
| `Cmd + Option + Shift + S` | 开始 / 停止录字幕 |
| `Cmd + Option + Shift + L` | 切换「底部短字幕」/「右侧长文面板」 |
| `Cmd + Option + Shift + T` | 开启 / 关闭 外语自动翻译 |
| `Cmd + Option + Shift + M` | 开启 / 关闭 鼠标穿透 |
| `Cmd + Option + Shift + Q` | 停止录制并隐藏悬浮窗 |
| `Cmd + Option + Shift + O` | 打开「历史记录 / 术语表 / 模型管理」窗口 |

---

## 全部可选模型一览（都可在软件里一键管理）

点菜单栏图标 →「**管理历史 / 术语 / 模型…**」→「**模型与引擎**」可随时查看已装模型和占用空间：

| 模型名称 | 命令参数 | 约占空间 | 说明 |
| :--- | :--- | ---: | :--- |
| 流式预览（中英） | `streaming_paraformer` | ~230 MB | 边说边出字（必装） |
| 多语种 MLX 精校 | `mlx_whisper` | ~865 MB | 推荐默认，8-bit 兼顾抗口音与体积 |
| CPU 省电精校 | `sensevoice_cpu` | ~240 MB | 极简省空间 / 自动兜底 |
| 离线翻译（外→中） | `translate_mlx` | ~350 MB | 可选，开启翻译时才需要 |
| 纯英语极速 MLX | `parakeet_en` | ~1.2 GB | 可选，看纯英文视频/课程专用 |

---

## 常见问题

1. **有声音，但屏幕上不出字？**
   - 确认「系统设置 → 隐私与安全性 → 录屏与系统录音」里已勾选「实时字幕」。
   - 可以播放一段声音，然后运行 5 秒自检，看到非零 `rms` 就说明抓音正常：
     ```bash
     ./build/LiveSubtitle.app/Contents/MacOS/LiveSubtitleApp --test-tap
     ```
   - 打开「管理历史 / 术语 / 模型…」确认已下载至少 1 个流式/精校模型。

2. **某个专有名词一直认错或翻错？**
   - 打开「管理历史 / 术语 / 模型…」→「**术语表**」，填上「错词 → 正确词」，马上生效。

3. **录完的字幕在哪里？怎么看实时文本日志、错误日志或导出 Word？**
   - **实时文本日志**（默认开启）：每次开始录制会自动在 `~/Library/Application Support/LiveSubtitle/logs/` 新建一个 `LiveSubtitle_日期_时间.txt`，**每次断句立即写入带时间戳的一行**（格式：`[当前时间] [录制时长] 识别文本`，开启翻译时会紧跟 `↳ 译文`）。点菜单栏弹窗左下角「**打开日志**」即可直接定位文件。
   - **错误日志**：若遇到模型加载或识别异常，完整错误堆栈会自动记录在 `~/Library/Application Support/LiveSubtitle/logs/backend_error.log`，弹窗报错条右下角点「**查看错误日志**」即可一键打开。
   - **历史记录与 Word 导出**：每次点「停止」会自动存一条记录，在菜单栏弹窗的「最近历史」或历史窗口点「**导出 Word**」即可生成 `.docx`。

4. **怎么彻底卸载？**
   - 删掉 `macos/build/LiveSubtitle.app`，再删掉数据目录 `~/Library/Application Support/LiveSubtitle/`（里面存放配置、模型、历史记录和导出的 Word）即可。

5. **（开发者可选）每次重新打包都要重新点一次系统录音授权？**
   - 运行 `./scripts/setup_cert.sh` 按 30 秒提示建一张免费本地签名证书，以后重打包就不会重复弹窗。
