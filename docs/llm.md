# Local LLMs on the 8T

The phone runs llama.cpp as an OpenAI-compatible server. Two builds exist: a CPU build on the four big cores (the default) and a Vulkan build on the Adreno 650 through Mesa's Turnip driver. Both are llama.cpp with the patches in `llm/patches/`.

## Numbers

All runs use `taskset -c 4-7` and `-t 4`, with `--prio 2` on the GPU and the same model file for CPU and GPU. GPU clock capped at 925 MHz. Tokens per second, 64-token generation (tg64) and 512-token prompt (pp512):

| Model | GPU tg64 / pp512 | CPU tg64 / pp512 |
|---|---|---|
| Ling-3.0-tiny Q4_0 (pure) | 26.8 / 86.9 | 29.96 / 86.7 |
| LFM2.5-8B-A1B Q4_0 (q4_0 head) | 25.7 / 75.1 | 24.77 / 61.4 |
| Qwen3.5-9B Q4_0 (pure) | 4.96 / 14.5 (`-fa 0`), previous GPU build | 5.16 / 20.9 |

The GPU figures for Ling and LFM2.5 are from the current GPU build (patches up to `gpu-14`), averaged over two rounds. Qwen3.5-9B was not re-measured on it; its GPU figures are from the build before `gpu-12`.

Through `llama-server`, the CPU build answered a chat request with Ling-3.0-tiny at 29.2 t/s. The current GPU server, given two Ling chat prompts of 2475 and 2577 tokens, generated at 20.8 and 20.5 t/s and read the prompt at 76.9 t/s, with no GPU errors or hangs.

Where these started: at the beginning of the work Vulkan managed 4.73 t/s on LFM2.5 at 587 MHz and crashed on Ling-3.0-tiny at the first decode.

Decode is limited by memory bandwidth. The 8T has LPDDR4X with 33.5 GB/s theoretical and about 29 GB/s measured. The GPU's matrix-vector kernels reach 26 to 28 GB/s; the rest goes on dispatch and barrier overhead, 530 to 1000 dispatches per token. That is why the CPU stays level with or ahead of the GPU on these small mixture-of-experts models.

Quality check, perplexity on GPL-3 text at context 256 (10 chunks; Qwen 3 chunks). `-ub 1` is the single-token decode path, `-ub 256` batched prefill:

| Model | GPU `-ub 1` | GPU `-ub 256` | CPU `-ub 1` | CPU `-ub 256` |
|---|---|---|---|---|
| LFM2.5 | 14.489 | 14.465 | 14.51 | 14.61 |
| Ling-3.0-tiny | 4.644 | 4.666 | 4.597 | 4.674 |
| Qwen3.5-9B (previous GPU build) | 1.0549 | 1.0550 | 1.0546 | |

Before `gpu-14`, the GPU's batched prefill perplexity for LFM2.5 was 13.94, about 4 % below both its own decode value and the CPU. A perplexity that is too low in prefill only looks like an improvement but is an error: the batched matmul for repacked q4_0 expert weights accumulated in f16, while every other q4_0 path accumulates in f32. Each operation stayed inside test-backend-ops' tolerance, but across all layers it moved the result. `gpu-14` makes that matmul accumulate in f32 too (prompt processing about 1.6 % slower) and adds tighter tests for the repacked matmuls. If GPU `-ub 256` perplexity is well below `-ub 1` on your build, suspect this first.

## Default setup

`llama-server.service` serves Ling-3.0-tiny on the CPU at port 8080. `llama-gpu.service` serves the same model on the GPU at port 8081 and is installed but not enabled. There is not enough RAM for both, so the GPU unit stops the CPU one. The dashboard on the screen reads `/metrics` and `/slots` from whichever is running.

Both listen on 127.0.0.1 only, since llama-server has no authentication. To reach them from your network (Open WebUI on another machine, say), add one line and restart:

```sh
echo LLAMA_HOST=0.0.0.0 > /etc/default/llama-server && systemctl restart llama-server
```

Anyone on that network can then use the server.

Both units expect:

- the CPU build in `/opt/llama/cpu/` (`llama-server` and its shared libraries);
- the GPU build in `/opt/llama/gpu/`, and Mesa with Turnip in `/opt/mesa-fd/`;
- the model at `/models/Ling-3.0-tiny-Q4_0-pure.gguf`.

They do not start until those files exist.

## Model

The model file is a "pure" Q4_0 made from inclusionAI's bf16 release of [Ling-3.0-tiny](https://huggingface.co/inclusionAI/Ling-3.0-tiny-GGUF) with bartowski's importance matrix ([bartowski/Ling-3.0-tiny-GGUF](https://huggingface.co/bartowski/Ling-3.0-tiny-GGUF)). `output` and `token_embd` had no imatrix data and were quantised plainly. Make it on a bigger machine:

```sh
llama-quantize --allow-requantize --pure --imatrix ling3.imatrix.gguf Ling-3.0-tiny-bf16.gguf Ling-3.0-tiny-Q4_0-pure.gguf Q4_0
```

## Building

Build on another aarch64 machine and copy the binaries over. Do not compile on the phone.

CPU. `llm/patches/cpu-01-ling-cpu.patch` updates the gated delta net state in place (+8 % decode). Building without OpenMP, so ggml uses its own thread pool, adds another 3 to 5 %. Together that is +10.9 % over the unpatched build, with identical perplexity:

```sh
cmake -B build -DGGML_NATIVE=OFF -DGGML_CPU_ARM_ARCH=armv8.2-a+dotprod+fp16 -DGGML_OPENMP=OFF
cmake --build build -j --target llama-server
```

GPU (apply `gpu-01` to `gpu-14` in order; `gpu-11` caps the softmax workgroup for long prompts, `gpu-12` to `gpu-14` are the wave64 changes below):

```sh
cmake -B build -DGGML_VULKAN=ON -DBUILD_SHARED_LIBS=OFF -DGGML_NATIVE=OFF \
      -DGGML_CPU_ARM_ARCH=armv8.2-a+dotprod+fp16
cmake --build build -j --target llama-server llama-bench
```

Mesa: build Mesa main with only the Turnip Vulkan driver into `/opt/mesa-fd`. Use a recent `glslc` (shaderc) for the llama.cpp shaders.

The patches were made against llama.cpp `918fe468` (28 November 2026). Newer master will likely need a rebase.

## Adreno 650 and Turnip notes

- Do not set `FD_DEV_FEATURES=supports_double_threadsize=0` any more. It forces wave64 on every shader, and with it Turnip's subgroup operations (ballot, shuffle, subgroupAdd and subgroup arithmetic) gave wrong results, which is why `gpu-03` to `gpu-08` carried shared-memory workarounds. `gpu-12` instead asks for wave64 per pipeline through `VK_EXT_subgroup_size_control` and puts llama.cpp's own subgroup kernels back. Against the old build with the variable, that was 2.4 % faster generation on LFM2.5 and 5.1 % on Ling-3.0-tiny, and 8 % and 17 % faster prompt processing, with the same decode perplexity.
- The softmax workgroup stays capped at 256 threads (`gpu-11`). At 512 Turnip rejects the shader on long prompts ("impossible to have enough concurrent waves") and the server crashed on a 2.6k-token prompt.
- Integer dot product gives wrong results on Turnip because of a register parity problem in `dp2acc`. `gpu-02` turns it off; `llm/patches/mesa-ir3-sudot.patch` fixes it in Mesa but only gained 1.5 %. llama.cpp PR #33922 proposes the same gate upstream.
- Compute shaders that compile to about 43 or more registers hang the GPU. Keep them at 32 or fewer (check with `IR3_SHADER_DEBUG=cs`).
- `maxStorageBufferRange` is 128 MiB, so large weights are split into chunks, and the default 262k context aborts. Use `-c 65536` or less.
- The kernel kills GPU submits that run longer than about 250 ms. The GPU unit raises `hangcheck_period_ms` to 4000 for large prompts.
- Always check perplexity with `-ub 1` as well. `-ub 256` hides bugs that only affect single-token decode.
- 925 MHz is the top GPU clock. 855 MHz gives most of the gain; 925 MHz reached 79.5 °C in a soak test. `gpu-cap.sh` sets 925 MHz. To run cooler, put `GPU_MAX_HZ=<Hz>` in `/etc/default/gpu-cap`, using a value from `/sys/class/devfreq/3d00000.gpu/available_frequencies`.

## Tried and dropped

Vendor Qualcomm OpenCL on mainline (works, 5 to 13 t/s on LFM2.5), rusticl, the Hexagon DSP (the v66 cDSP is HTA, not HTP), splitting experts between CPU and GPU (17 to 20 t/s), 2-bit and q3_K experts, fewer active experts (12 to 15 % worse perplexity), speculative decoding on the GPU, and runtime knobs such as THP, governor and IRQ pinning (all within noise).
