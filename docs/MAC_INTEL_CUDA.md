# Strata on Intel macOS with NVIDIA CUDA

This build runs the Qwen4 engine on Intel macOS through Hackintosh CUDA.
The macOS 26 desktop and command-line packages include native `sm_86` and
`sm_120` engines. The launcher queries the selected CUDA device at startup.
The RTX 3080 selects `sm_86`, and the RTX 5060 selects `sm_120`. Both packages
require a working NVIDIA macOS driver and include the NVK renderer from
Hackintosh CUDA v0.2.8. The binaries use ad-hoc signatures.

The packaged CUDA Runtime selects the kernel image after detecting the GPU.
The CUDA library supplies the same default virtual address reservation as
the launcher, including when the engine is launched directly.

## Install the desktop app

Download the macOS Intel ZIP from [Releases](https://github.com/GeekAudio/Strata/releases),
extract it, and move `Strata.app` to Applications. The app includes the
tokenizer and starts a local chat server at `127.0.0.1:8097`. Copy the two
model files listed below to `~/Library/Caches/GeekAudio/Strata/Qwen4-35B-A3B/`
before sending a message. The app uses the system language when available.
Change the chat language from **About → Settings → Language**.

### Enable MTP draft decoding

Place [the Qwen4 MTP draft file](https://huggingface.co/strata-engine/Qwen4-35B-A3B-Strata/resolve/main/Qwen4-35B-A3B-MTP-ptq-e45bb9529f2e.strata)
next to the Compact model and name it `Qwen4-35B-A3B-MTP.strata`. In
`Strata.app`, choose **Strata → MTP Speculative Decoding** and reopen
the app. MTP attempts one draft token per round. Plain decode
is the default and remains available in the same menu. If the sidecar
is missing or the available VRAM cannot hold it, the app uses plain
decode.

The command-line engine accepts the same draft file via
`--mtp /path/to/Qwen4-35B-A3B-MTP.strata --spec 1`. Use the same model,
context, prompt and output length for a comparison. The desktop service
reports draft counts in `/v1/status` under `last_timings`, including
`draft_n` and `draft_n_accepted` after a request.

On Ampere `sm_86`, set `STRATA_Q4_MTP_NARROW=1` when launching the
engine to try adaptive verification for one-draft greedy decoding.
It skips the second target position when the draft has low confidence.
For the desktop app, enable MTP, quit the app, and launch it from Terminal
with `STRATA_Q4_MTP_NARROW=1 /Applications/Strata.app/Contents/MacOS/Strata`.

## Install the command-line engine and check the GPU

Extract the ZIP and run `bash install.sh` from the extracted directory.
The installer verifies the file digests, leaves other Strata installs in
place, and creates the command `~/.local/bin/strata-nvk`. The launcher
uses the packaged renderer. Set `CUDA_VK_ICD_LIBRARY` to select a
different compatible renderer for that process.

```sh
~/.local/bin/strata-nvk --version
~/.local/bin/strata-nvk --gpu-arch --device 0
~/.local/bin/strata-nvk --device 0 --mtp-q4-selftest
```

The GPU self-test computes the Q4 draft head's matrix-vector products and
checks the results against CPU references. The RTX 3080 also passed the
upstream GDN and sparse-attention tests against FP64 references. The latter
matched all 320 indexer selections. GDN prefill uses GPU window kernels
for the CUDA compatibility runtime.

## Qwen4 model files

The Compact model uses `Qwen4-35B-A3B-Compact.strata` and
`Qwen4-35B-A3B-PLE-Q4.gguf`, available from the
[Strata model repository](https://huggingface.co/strata-engine/Qwen4-35B-A3B-Strata).
The files total about 23 GB. Both files were verified against their
published SHA-256 checksums and used for a full local model run.
The desktop app memory-maps the PLE table so the first request can
load rows on demand. Use `--ple-io mmap` for the same mode in the CLI.

## RTX 5060 results

On an RTX 5060 8 GB with macOS 26.7.3 and NVIDIA macOS driver 3.3, the
updated CUDA libraries passed all 16 Q4 MTP numerical checks. Qwen4-35B-A3B
Compact loaded and generated eight identical token IDs at both expert
fractions in a 2,048-token context.

| Expert fraction | Expert weights in VRAM | Model load | Plain decode |
| --- | ---: | ---: | ---: |
| `0.10` | 0.80 GiB | 15.5 s | 25.63 tokens/s |
| `0.15` | 1.20 GiB | 15.0 s | 29.65 tokens/s |

The community measurements used the command-line engine with the two CUDA
libraries shipped in this release. They measure plain decode. The MTP
self-test checks numerical accuracy for the draft head.

## RTX 3080 results

With the packaged renderer and the per-query sparse-attention scorer,
the Compact model decoded at 30.3–35.7 tokens/s in command-line tests, up from about
5.4 tokens/s with the older renderer. Both runs used the same RTX 3080 and 2,048-token context.
All 48 generated greedy token IDs matched. Automatic expert placement
uses up to 1.5 GiB of VRAM for experts to stay within the BAR1 mapping
budget. Other experts are read from pinned system memory.

On drivers
that expose only the NVAccel graphics memory counter, the Monitor labels
it as graphics VRAM and the About page shows the engine's expert counts
for VRAM and system memory.

## Build from source

Use the patched CMake, Clang and staged NVIDIA headers described in the
[Hackintosh CUDA toolchain guide](https://github.com/GeekAudio/Hackintosh-cuda/blob/codex/cuda-cudnn-acceptance/cuda/experiments/PYTORCH-TOOLCHAIN.md).
Build one Qwen4 engine per architecture with the same NVK SDK. Pass the
two build directories to `tools/macos-intel/package.sh` in 86, 120 order.
The script verifies and installs the same CUDA runtime archive used in
the RTX 5060 retest. Pass a copy of that ZIP as the optional seventh
argument for offline packaging.

```sh
export NVK_CUDA_COMPILE_OBJECT="$CUDA_SDK/bin/compile-cu-object"
export NVK_CUDA_HOST_CXX="$(xcrun --find clang++)"
for arch in 86 120; do
  "$CMAKE_BIN" -S engine/src/q4lite -B "build-intel-sm_$arch" -G Ninja \
    -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_ARCHITECTURES=x86_64 \
    -DCMAKE_OSX_SYSROOT="$MACOS_SYSROOT" -DCMAKE_CUDA_COMPILER="$CLANG" \
    -DCUDAToolkit_ROOT="$CUDA_TOOLKIT_ROOT" -DQ4LITE_NVKCuda=ON \
    -DQ4LITE_NVK_SDK="$CUDA_SDK" -DQ4LITE_CUDA_ARCH="$arch" \
    -DQ4LITE_VENDORED_ZSTD=ON
  "$CMAKE_BIN" --build "build-intel-sm_$arch" --target strata-q4-lite
done
```

# Intel macOS 上的 Strata CUDA 版

此版本通过 Hackintosh CUDA 在 Intel macOS 上运行 Strata 的 Qwen4 引擎。
macOS 26 Intel 桌面包和命令行包同时包含 `sm_86`、`sm_120` 原生引擎。
启动器查询选中的 CUDA 设备，RTX 3080 自动选择 `sm_86`，RTX 5060 自动选择
`sm_120`。两种包都需要可用的 NVIDIA macOS 驱动，并随包提供 Hackintosh CUDA
v0.2.8 的 NVK 渲染库。二进制使用临时签名。

随包 CUDA Runtime 在识别显卡后选择内核镜像。直接启动引擎时，CUDA 库也会使用与
启动器一致的默认虚拟地址保留区。

从 [Releases](https://github.com/GeekAudio/Strata/releases) 下载 macOS Intel
桌面包，解压后将 `Strata.app` 移到「应用程序」。应用内含分词器，并在
`127.0.0.1:8097` 启动本地聊天服务。首次发送消息前，将下方的两份模型
文件放到 `~/Library/Caches/GeekAudio/Strata/Qwen4-35B-A3B/`。界面默认
跟随系统语言，也可从「关于 → 设置 → 语言」手动切换。

### 启用 MTP 投机解码

将 [Qwen4 草稿模型](https://huggingface.co/strata-engine/Qwen4-35B-A3B-Strata/resolve/main/Qwen4-35B-A3B-MTP-ptq-e45bb9529f2e.strata)
放到 Compact 模型同目录，命名为 `Qwen4-35B-A3B-MTP.strata`。在菜单栏选择
「Strata → MTP 投机解码」，然后重新打开应用。MTP 每轮尝试 1 个草稿 token。
默认使用普通解码，可在同一菜单关闭 MTP。草稿文件缺失或可用显存不足时，应用使用普通解码。

命令行可传入 `--mtp /path/to/Qwen4-35B-A3B-MTP.strata --spec 1`。
对比时保持模型、上下文、提示词和生成长度一致。桌面端完成请求后，可从本地
`/v1/status` 的 `last_timings` 查看草稿数 `draft_n` 和接受数 `draft_n_accepted`。

在 Ampere `sm_86` 上，启动引擎时设置 `STRATA_Q4_MTP_NARROW=1`，
可在单草稿贪心解码中试用自适应验证。草稿置信度较低时，引擎会跳过主模型的第二个位置。
桌面版可先开启 MTP 并退出应用，再从终端运行
`STRATA_Q4_MTP_NARROW=1 /Applications/Strata.app/Contents/MacOS/Strata`。

命令行包解压后，在压缩包目录执行 `bash install.sh`。安装脚本验证文件摘要，并创建
`~/.local/bin/strata-nvk`。可用 `~/.local/bin/strata-nvk --gpu-arch --device 0` 查看所选架构，
用 `~/.local/bin/strata-nvk --device 0 --mtp-q4-selftest` 验证 Q4 MTP 矩阵向量乘法。GDN 与稀疏注意力也已对照 CPU FP64
参考通过。稀疏注意力的 320 项索引选择全部一致。GDN 预填充使用 GPU 窗口内核。

Compact 主模型与必需的 PLE 文件合计约 23 GB，可从
[Strata 模型仓库](https://huggingface.co/strata-engine/Qwen4-35B-A3B-Strata)
取得。两份文件均通过官方 SHA-256 校验，并已用于完整模型推理。
桌面版通过内存映射按需读取 PLE 表。命令行可用 `--ple-io mmap` 选择相同模式。

## RTX 5060 实测

RTX 5060 8 GB 在 macOS 26.7.3、NVIDIA macOS 驱动 3.3 下通过了全部 16 组 Q4 MTP
数值自检。Qwen4-35B-A3B Compact 在 2,048 token 上下文中，两组显存比例均成功加载，
生成的 8 个 token ID 完全一致。

| 专家显存比例 | 专家权重占用显存 | 模型加载 | 普通解码 |
| --- | ---: | ---: | ---: |
| `0.10` | 0.80 GiB | 15.5 秒 | 25.63 token/s |
| `0.15` | 1.20 GiB | 15.0 秒 | 29.65 token/s |

社区测试使用命令行引擎及本版随包的两份 CUDA 库。表中速度为普通解码实测值。
MTP 自检验证草稿头的数值精度。

## RTX 3080 实测

打包版使用更新的 NVK renderer 和逐查询稀疏注意力评分。在同一张 RTX 3080
上、2048 token 上下文中，Compact 模型的命令行实测生成速度从约 5.4 提升到 30.3–35.7 token/s，
两次生成的 48 个贪心采样 token ID 完全一致。专家权重自动使用最多 1.5 GiB
显存，以留出 BAR1 映射空间。其余专家权重从锁页系统内存读取。

驱动只提供 NVAccel 图形显存计数时，
监控页会标明读数口径。关于页会分别显示驻留显存和系统内存的专家数量。

## 从源码构建

按上方命令用同一份 NVK SDK 分别构建 `sm_86` 和 `sm_120`。
打包时将两个构建目录按 86、120 的顺序传给 `tools/macos-intel/package.sh`。
脚本会校验并安装 RTX 5060 真机复测时使用的 CUDA 运行库。离线打包时可将对应
ZIP 文件作为可选的第七个参数传入。
