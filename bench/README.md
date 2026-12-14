# deckard-ffmpeg Standalone Benchmark & Parity Suite

Standalone Windows x64 C++ benchmark and correctness harnesses for verifying `deckard-ffmpeg` against stock upstream FFmpeg `release/9.1` builds.

- **`bench_ffmpeg.cpp`** — Measures real-world playback and scrubbing latency on any local media files:
  - Cold header open (`OPEN_HDR_MS`) and `avformat_open_input` + `avformat_find_stream_info` (`OPEN+FSI_MS`)
  - Keyframe seek latency (`KEYFRAME_SEEK`) with seek / flush / decode breakdown
  - Frame-accurate long-GOP seek latency (`EXACT_SEEK`), optionally exercising Deckard-style `AVDISCARD_NONREF` lead-in frame skipping (disable with `--no-refine-skip`)
  - Backward scrubbing burst latency (`BACKWARD_SCRUB`)
  - Sequential decode throughput (`SEQ_DECODE_FPS`)
  - Deterministic 24-frame software-decoded FNV-64 pixel hash (`BITEXACT_HASH`) for bit-exact parity verification
  - Optional D3D11VA hardware acceleration (`--hw auto|d3d11va|sw`) with target-frame display-ready GPU completion synchronization (disable with `--no-gpu-sync` for raw async CPU-submit profiling) and I/O call tracing (`--trace-io`)
- **`bench_swscale.cpp`** — Verifies and benchmarks `libswscale` 10-bit / 12-bit YUV-to-RGB, P010LE, and NV12/NV21 conversion paths:
  - 40-case parity matrix comparing active CPU SIMD against both pure C (`-cpuflags 0`) and non-AVX2 (`-avx-avx2`), including full 4K -> 1080p NV12 (`3,110,400` bytes), `SWS_BITEXACT`, and `SWS_FULL_CHR_H_INT`
  - Heap/row-overrun canary checks (`0xA5` sentinel padding past every destination row width)
  - 9 single-threaded 4K / 1080p throughput benchmarks (median ms and FPS)
- **`run_public_bench.ps1`** — 1-command self-contained 60-second Windows verifier requiring zero private media files (auto-downloads official BtbN FFmpeg 9.1 with `-DownloadBtbN`, runs `bench_swscale`, and synthesizes deterministic 4K/8K ProRes 422 HQ & 4444 MOV test clips).
- **`run_public_bench.sh`** — 1-command self-contained 60-second Linux/macOS POSIX verifier requiring zero private media files (runs `checkasm --bench`, synthetic 4K 10-bit NV12/BGRA full+half scaling, and 8K ProRes 4444 decode vs system `ffmpeg`).

## Building on Windows x64 (MSVC)

Run from a **Visual Studio 2022 x64 Native Tools Command Prompt** (or after calling `vcvars64.bat`), pointing `FF_OUT` at a built SDK directory (for example, the output of `scripts\build_win64_msvc.ps1`):

```powershell
$FF_OUT = "path\to\deckard-ffmpeg-out"   # must contain include/, bin/, and imports/ (or lib/)

# Compile bench_ffmpeg.exe
cl /nologo /O2 /EHsc /MD /std:c++17 `
   /I"$FF_OUT\include" `
   bench\bench_ffmpeg.cpp `
   /Fe:"$FF_OUT\bin\bench_ffmpeg.exe" `
   /link /LIBPATH:"$FF_OUT\imports" `
   avcodec.lib avformat.lib avutil.lib swscale.lib d3d11.lib ole32.lib

# Compile bench_swscale.exe
cl /nologo /O2 /EHsc /MD /std:c++17 `
   /I"$FF_OUT\include" `
   bench\bench_swscale.cpp `
   /Fe:"$FF_OUT\bin\bench_swscale.exe" `
   /link /LIBPATH:"$FF_OUT\imports" `
   swscale.lib avutil.lib
```

*(Place the compiled `.exe` binaries next to the target build's `avcodec-63.dll`, `avformat-63.dll`, `avutil-61.dll`, and `swscale-10.dll`, or add `$FF_OUT\bin` to `PATH`.)*

## Running Benchmarks & Parity Checks

### 1. Media Open, Seek, Scrub & Sequential Decode

```powershell
# Default 5-run benchmark with D3D11VA auto-detection and 24-frame bit-exact hash
.\bench_ffmpeg.exe --runs 5 --seq-frames 120 "path\to\clip_4k_hevc.mkv" "path\to\clip_8k_prores.mov"

# Force pure software decoding (e.g., to compare libdav1d / ProRes / CPU decoders directly)
.\bench_ffmpeg.exe --runs 5 --hw sw "path\to\clip_4k_av1.mkv"

# Trace exact AVIO read/seek counts during cold open
.\bench_ffmpeg.exe --runs 5 --trace-io "path\to\large_container.mp4"
```

Compare two builds fairly by interleaving runs on an idle system and verifying that every clip's `BITEXACT_HASH` matches identically between stock FFmpeg 9.1 and `deckard-ffmpeg`.

### 2. `libswscale` Parity, Canary Overrun & 4K Throughput

```powershell
# Full 40-case bit-exact + canary overrun check followed by 9 single-threaded 4K benchmarks
.\bench_swscale.exe

# Parity & canary check only (exit code 0 = all 40 cases pass with 0 pixel diffs and 0 OOB writes)
.\bench_swscale.exe --parity-only

# Benchmarks only
.\bench_swscale.exe --bench-only
```

### 3. Pre-AVX2 Fallback & End-to-End Bit-Exact Verification

Verify runtime CPUID dispatch produces byte-identical decoded pixels on both AVX2 and pre-AVX2 paths using the built `ffmpeg.exe`:

```powershell
.\ffmpeg.exe -v error -cpuflags all        -i "clip.mov" -frames:v 8 -f rawvideo - | certutil -hashfile - SHA256
.\ffmpeg.exe -v error -cpuflags -avx-avx2  -i "clip.mov" -frames:v 8 -f rawvideo - | certutil -hashfile - SHA256
```
