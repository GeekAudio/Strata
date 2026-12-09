# Strata on Intel macOS with NVIDIA CUDA

This build runs the Qwen4 engine on Intel macOS through Hackintosh CUDA.
The tested GPU is a GeForce RTX 3080 10 GB (`sm_86`), using macOS 26.7.4.
The ZIP contains the `strata-q4-lite` engine, its CUDA runtime libraries,
and an installer. A working NVIDIA macOS driver and its NVK renderer are
required. The binary is ad-hoc signed.

## Install and check the GPU

Extract the ZIP and run `bash install.sh` from the extracted directory.
The installer verifies the file digests, leaves other Strata installs in
place, and creates the command `~/.local/bin/strata-nvk`. The launcher
uses the renderer from an installed Hackintosh CUDA SDK if available.
Set `CUDA_VK_ICD_LIBRARY` to select a different compatible renderer.

```sh
~/.local/bin/strata-nvk --version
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
The files total about 23 GB. The GPU kernel tests use generated weights.
Full pretrained generation is a separate hardware test.

## Build from source

Use the patched CMake, Clang and staged NVIDIA headers described in the
[Hackintosh CUDA toolchain guide](https://github.com/GeekAudio/Hackintosh-cuda/blob/codex/cuda-cudnn-acceptance/cuda/experiments/PYTORCH-TOOLCHAIN.md).
Configure the Qwen4 engine with the NVK SDK and CUDA architecture 86.

```sh
export NVK_CUDA_COMPILE_OBJECT="$CUDA_SDK/bin/compile-cu-object"
export NVK_CUDA_HOST_CXX="$(xcrun --find clang++)"
"$CMAKE_BIN" -S engine/src/q4lite -B build-intel-cuda -G Ninja \
  -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_ARCHITECTURES=x86_64 \
  -DCMAKE_OSX_SYSROOT="$MACOS_SYSROOT" -DCMAKE_CUDA_COMPILER="$CLANG" \
  -DCUDAToolkit_ROOT="$CUDA_TOOLKIT_ROOT" -DQ4LITE_NVKCuda=ON \
  -DQ4LITE_NVK_SDK="$CUDA_SDK" -DQ4LITE_CUDA_ARCH=86 \
  -DQ4LITE_VENDORED_ZSTD=ON
"$CMAKE_BIN" --build build-intel-cuda --target strata-q4-lite q4_attn_test
```

# Intel macOS 上的 Strata CUDA 版

此版本通过 Hackintosh CUDA 在 Intel macOS 上运行 Strata 的 Qwen4 引擎。
已验证的设备为 macOS 26.7.4 上的 RTX 3080 10 GB（`sm_86`）。
压缩包内含命令行引擎、CUDA 运行库和安装脚本。运行需要可用的 NVIDIA
macOS 驱动及 NVK renderer。二进制使用临时签名。

解压后在压缩包目录执行 `bash install.sh`。安装脚本验证文件摘要，并创建
`~/.local/bin/strata-nvk`。执行 `~/.local/bin/strata-nvk --device 0 --mtp-q4-selftest`
可在 RTX 上验证 Q4 MTP 矩阵向量乘法。GDN 与稀疏注意力也已对照 CPU FP64
参考通过。稀疏注意力的 320 项索引选择全部一致。GDN 预填充使用 GPU 窗口内核。

Compact 主模型与必需的 PLE 文件合计约 23 GB，可从
[Strata 模型仓库](https://huggingface.co/strata-engine/Qwen4-35B-A3B-Strata)
取得。GPU 内核测试使用生成权重。完整预训练模型生成需要单独实测。
