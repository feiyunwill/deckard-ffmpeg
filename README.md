# Deckard FFmpeg (`deckard-ffmpeg`)

[![CI — Cross-Platform Build, checkasm & Releases](https://github.com/timsoret/deckard-ffmpeg/actions/workflows/ci.yml/badge.svg?branch=deckard/9.1)](https://github.com/timsoret/deckard-ffmpeg/actions/workflows/ci.yml)

**A performance-engineered, strictly LGPL-2.1+, drop-in ABI-compatible fork of upstream FFmpeg `release/9.1`** — built for [Deckard Player](https://deckardplayer.com/ffmpeg/) and published openly for the community.

- **Website & Interactive Benchmarks:** https://deckardplayer.com/ffmpeg/ (Daily Progress Log: https://deckardplayer.com/ffmpeg/?tab=progress)
- **Latest Release & Prebuilt Win64 LGPL Zip:** [`deckard-9.1-p9.1`](https://github.com/timsoret/deckard-ffmpeg/releases/tag/deckard-9.1-p9.1) (**Native LGPL NVENC + CUVID + CUDA-LLVM Filters + Final Bosses + Phase 9 Wave** — adds runtime-loaded MIT `ffnvcodec` `h264_nvenc`/`hevc_nvenc`/`av1_nvenc`, NVDEC/CUVID, and all 11 open-source CUDA-LLVM filters (`scale_cuda`, `transpose_cuda`, `hwupload_cuda`, etc.) to the standalone Win64 LGPL CLI release while keeping zero GPL/nonfree code and zero static NVIDIA DLL dependencies; plus `O(1)` DSD64..DSD1024 `.dsf`/`.dff` seeking, `CVE-2026-151021` `vf_v360` bounds clamp, and all `p9` Final Boss wins: beats **VideoLAN `libdav1d 1.5.5`** Same-ISA AVX2 by up to **`4.83x`** & **`4.17x`** on `lf_mask` & **`2.21x`** across 32/32 film-grain kernels + **`+5.77%`** real 4K 10-bit HDR AV1 6T decode; beats **`libdav1d 1.5.5` ARM64 NEON** on Apple M1 by up to **`1.35x`** Wiener / **`1.41x`** Paeth; beats **FFmpeg 9.1 ARM64 NEON** on Apple M1 by up to **`2.60x`** VVC ALF / **`2.24x`** `vf_nlmeans` / **`1.97x`** SAO; plus 4 new 2024–2026 x86-64 AVX2-vs-AVX2 FFmpeg kernels up to **`2.33x`** across 5 x86-64 CPUs, zero PGO!)
- **Full Technical Reference & Patch Stack:** [`DECKARD.md`](DECKARD.md)
- **Complete Research Catalog (28 Findings, 9 Rejected/Fixed Experiments & Roadmap):** [`RESEARCH.md`](RESEARCH.md)
- **Standalone Upstreamable Patch Series (27 Verified FFmpeg Patches + 9 Verified `libdav1d` Patches):** [`patches/upstream/UPSTREAMING.md`](patches/upstream/UPSTREAMING.md) · [`patches/dav1d/README.md`](patches/dav1d/README.md)
- **Independent Multi-CPU Replication:** [Submit Your Intel / AMD / Apple Silicon Benchmark](https://github.com/timsoret/deckard-ffmpeg/issues/new?template=benchmark-replication.yml)
- **Real-Footage Public Repro Suite (zero synthetic files, zero private media):** [`bench/run_public_bench.ps1`](bench/run_public_bench.ps1) (Win64) · [`bench/run_public_bench.sh`](bench/run_public_bench.sh) (Linux/macOS) · [`bench/README.md`](bench/README.md)
- **Full Diff vs Upstream FFmpeg 9.1:** [`compare/release/9.1...deckard/9.1`](https://github.com/timsoret/deckard-ffmpeg/compare/release/9.1...deckard/9.1)

> **Platform scope:** All demux (`mov`, `matroska`, `file`, `demux`, `avio`), HEVC/H.264 CABAC & threading (`hevc/cabac`, `threadprogress`, `pthread_frame`), `libdav1d` dynamic `skip_frame` + lazy `dav1d_apply_grain()`, VP9 Vulkan-only CBS gate + `show_existing_frame` discard, and `libavutil` (`slicethread`, FIFO `buffer`) optimizations are portable C and CI-verified on **Linux x86_64**, **macOS Apple Silicon (ARM64)**, and **Windows x64**. As of **`deckard-9.1-p9`**, `deckard-ffmpeg` ships **27 standalone upstreamable FFmpeg patches** (19 Same-ISA x86-64 AVX2-vs-AVX2 patches + 3 Same-ISA Apple Silicon ARM64 NEON-vs-NEON patches + ProRes ARM64 NEON + H.264/HEVC AVX2 + upstream `swscale` NV12 bug fix) **AND 9 standalone BSD-2-Clause `libdav1d 1.5.5` Final Boss patches** (`patches/dav1d/`, beating `libdav1d`'s hand-written x86-64 AVX2 by up to **`4.83x`** and ARM64 NEON by up to **`1.41x`** under zero-PGO CI with **`7,836/7,836` Linux x86-64** and **full Apple M1 ARM64** `checkasm` verification)!

---

## What `deckard-ffmpeg` Does Compared to Upstream FFmpeg

Upstream FFmpeg is designed to cover every codec and container ever created, but real-time high-bitrate playback, scrubbing, and instant file switching expose measurable bottlenecks in container indexing, hardware seek pipelines, 8K ProRes decoding, long-GOP AV1 seeking, and 10/12-bit color conversion.

`deckard-ffmpeg` targets those exact hot paths while staying **100% drop-in ABI-compatible**, **bit-exact**, **strictly LGPL-2.1+** (`--disable-gpl`), and **safe on pre-AVX2 CPUs** (all new AVX2/BMI2 kernels use runtime CPUID dispatch with zero global `/arch:AVX2`):

1. **Instant Cold Open, Large-Container Demux & Lock-Free Local I/O (`libavformat`)**
   - Eliminates redundant probe stalls (`FF_CODEC_CAP_SKIP_FRAME_FILL_PARAM` for `h264dec`, `libdav1d`, `vp9`, and `dnxhd` — `9.3x` faster DNxHR MOV open, `18.6x–30.3x` faster H.264 MP4 open; skips `first_dts` wait on pre-indexed exact-BPS PCM tracks).
   - Bulk-buffers MP4 index boxes (`stco`/`co64`/`stsc`/`stts`/`ctts`), preserves compact RLE `tts_data` (avoiding 4+ MB flat expansion), uses O(1)/O(log N) `mov_seek_stream` (`stsc_first_sample[]` + `open_key_samples` binary search, `5x` faster `av_seek_frame` on 25+ GB MP4s), byteswaps 32-bit `stsz` directly, eliminates per-sample `realloc`s/double-buffering/trace storms in `mov.c`, and uses O(1) sorted append in `ff_add_index_entry`.
   - Matroska overhaul (`matroskadec.c`): bounded direct EBML `Cues` scanner, inline 1-byte EBML track-number fast path (skipping 240B stack `FFIOContext` `memset`), direct single-frame packet delivery bypassing `matroska->queue` `malloc`/`free`, header-peek `SimpleBlock` fast-skip for discarded/pre-seek frames, and **O(log N) Cluster-synced binary search (`0x1F43B675` + `0xE7`)** for Cue-less, partial-Cue, and tail-end MKV/WebM seeks (`8.34x` E2E / `>40x` pure seek on Cue-less 140 MB 4K60 HEVC MKV).
   - Local file I/O (`file.c`): cached `fstat()` size (0-syscall `AVSEEK_SIZE`), 0-syscall logical `file_seek()`, and 1-syscall lock-free Win32 `ReadFile(OVERLAPPED)` / POSIX `pread()` on read-only regular local files, plus lazily armed pooled large heap-backed packet buffers (`avio.c`, `utils.c`).
2. **Faster 4K/8K AV1 Decoding & Seeking (`libavcodec` + `patches/dav1d`)**
   - Honors dynamic per-seek `AVCodecContext.skip_frame` (`AVDISCARD_NONREF..ALL`) in `libdav1d` via sequence-header tracking and OBU uncompressed-header filtering (`refresh_frame_flags`), dropping decoded frames per ~6.8 s long-GOP 4K AV1 exact seek from **`164` to `6`** while keeping every reference slot 100% bit-exact, and avoids accidental `dav1d` drain on skipped packets.
   - Applies display-only AV1 film-grain synthesis lazily via public `dav1d_apply_grain()` only on non-discarded frames (portable across Windows/Linux/macOS with zero `dav1d` ABI changes).
   - Ships two clean BSD-2-Clause `dav1d` patches (`patches/dav1d/0001-packed-2d-scan-descriptors.patch` and `0002-inline-msac-bool-equi.patch` inlining 10-op scalar `dav1d_msac_decode_bool_equi_inline` + register-cached `bools`), pushing single-threaded 4K60 AV1 SW (`35.88` vs `34.53 fps`) and multi-threaded 8K60 AV1 SW (`100.3` vs `88.5 fps`, `+13.3%`, `1.72x` exact seek) past BtbN GCC 16.2.0.
3. **4K/8K 10-bit HEVC SW & Concurrency Overhaul (`libavcodec` + `libavutil`)**
   - Exact 0-error 1 KB `hevc_cabac_inv_range[256]` reciprocal LUT replacing 64-bit `DIV` (`x / r`, `x % r`) in `hevc/cabac.c`, O(1) NALFF non-ref skip (`H2645_FLAG_SKIP_NONREF`) in `h2645_parse.c`, deferred per-frame `memset`s past `ff_thread_finish_setup()`, and full SW array / `tab_mvf_pool` bypass under active `hwaccel` (`-130 to -800 MB` RAM on 4K/8K HW HEVC).
   - **256-bit YMM AVX2 16x16 & 32x32 8/10-bit HEVC IDCT honoring `col_limit`** (`libavcodec/x86/hevc/idct.asm`, `dsp_init.c`): processes 8 columns per iteration in-lane with 8x8 YMM tile transposes and skips zero trailing strips in pass 1 — **`1.70x` faster than upstream AVX (`16.21x` vs C)** on `hevc_idct_16x16_10` and **`1.65x` faster than upstream AVX (`20.55x` vs C)** on `hevc_idct_32x32_10` in `checkasm --bench`, adding another `+3.3%` pure per-core speedup on real 4K60 HEVC HDR10.
   - Waiter-aware Dekker-fenced `ThreadProgress` (`min_awaited`) & `pthread_frame` (`progress_waiters`) eliminating zero-waiter lock/broadcast storms, plus 64B cache-line padded **Guided Self-Scheduling (GSS) + adaptive spin-wake barrier** in `libavutil/slicethread.c` — beating official BtbN GCC 16.2.0 on **both 4K60 and 8K60 HEVC 10-bit SW**.
4. **8K ProRes (x86_64 AVX2/BMI2 + Apple Silicon ARM64 NEON) & 4K DNxHR 10/12-bit SIMD (`libavcodec`)**
   - **x86_64 ProRes:** Runtime-dispatched AVX2 dual-block horizontal IDCT (`ff_prores_idct_put2h_{10,12}_avx2`) with 2 contiguous 8-row strips and **in-place consume-and-zero** over persistent 8 KB/thread L1D-hot scratch (eliminating `12.2 MB/frame` of `memset` on 8K 4444), paired with fused AC Rice/Exp-Golomb LUTs and a runtime-dispatched **BMI2 dual-stream AC decoder** — delivering **`+62.1%`** on 8K ProRes 422 HQ and **`+57.4%`** on 8K ProRes 4444 12-bit vs BtbN GCC 16.2.0.
   - **Apple Silicon ARM64 NEON ProRes (`libavcodec/aarch64/proresdsp_neon.S`):** Upstream FFmpeg 9.1 ships zero AArch64 NEON assembly for ProRes. `deckard-ffmpeg` adds full 8x8 transpose + parallel 8-row/8-col NEON IDCT for both 10-bit (`ff_prores_idct_put_10_neon`: **`3.67x` vs C**, `104.9 -> 28.1 ns` on Apple M1 CI) and 12-bit (`ff_prores_idct_put_12_neon`: **`2.78x` vs C**, `88.0 -> 31.7 ns`, bit-exact branchless DC shortcut), plus 16-px/iter `LD2` NEON **`P010LE`/`P012LE`/`P016LE`** `swscale` inputs (`libswscale/aarch64/input.S`) accelerating VideoToolbox HDR frames on macOS.
   - **4K DNxHR / DNxHD 10-bit & 12-bit (`libavcodec/dnxhddec.c`, `x86/simple_idct10.asm`):** 11-bit primary AC/run VLC tables, branchless precomputed per-qscale dequant addends, and runtime-dispatched 256-bit dual-block AVX2 `ff_simple_idct{10,12}_put2_avx2` (halving even-butterfly multiplies and fusing block zeroing) — **`+12.6%` 1T / `+55.7%` MT** (`265.9 fps`) on 4K DNxHR HQX 10-bit and **`+19.4%` 1T / `+35.6%` MT** (`176.3 fps`) on 4K DNxHR 4:4:4 10-bit vs BtbN GCC 16.2.0.
   - **VP9 Decode & Seek Overhaul (`libavcodec/vp9.c`, `vp9block.c`, `vp9recon.c`):** Gates Vulkan-only `ff_cbs_read_packet` / `ff_cbs_init` away from SW/D3D11VA/DXVA2/VAAPI/VideoToolbox, fast-skips `show_existing_frame` await/output under `AVDISCARD_NONREF`, hoists `cache[1024]`, and prevents MSVC PGO indirect-call devirtualization stack-frame bloat (`-294 KB` smaller `avcodec-63.dll`!) — **`+7.3%` 1T / `+14.5%` MT** on 1080p60 VP9 SW and **`2.49x`–`3.11x`** faster WebM open vs BtbN.
5. **Up to `5.45x` Faster 4K 10/12-bit `libswscale` (9/9 Sweep vs BtbN GCC 16.2.0) + Upstream NV12 Bug Fix (`libswscale/x86`)**
   - New runtime-dispatched AVX2 kernels for 10/12-bit `yuv2rgb` (full-chroma and fused 16-px/iter pure-AVX2 half-chroma `ff_yuv2{bgrx,rgbx,xbgr,xrgb}32_half_X_avx2`), planar-to-`P010LE` conversion, **`P010LE`/`P012LE`/`P016LE` AVX2 input readers** (`2.12x` E2E on 4K `P010LE -> 1080p BGRA`), streaming 1:1 identity (`32 px/iter`), 2:1 bicubic/Lanczos (`8`/`12`-tap), 1:2 period-2 chroma upsample, and general arbitrary-tap `X4` AVX2 `hscale` (killing SSSE3 fallback — **`4K 10b -> 1080p BGRA Lanczos` hits `5.91 ms` / `169.3 fps` = `5.45x` vs BtbN!**), 16-wide full-YMM `ff_yuv2planeX_8_avx2`, and **multi-threaded full-frame `sws_scale()` dispatch**.
   - **Fixes an upstream FFmpeg 8.1/9.1 correctness & memory-safety bug** in `ff_yuv2nv{12,21}cX_avx2` (wrong interleaved UV dither ordering causing up to `290,059` UV pixel diffs even under `SWS_BITEXACT`, plus up to `14`-byte row overruns on non-mod-8 chroma widths) and upgrades it to a **16-wide full-YMM AVX2 kernel** (`1.85x` faster end-to-end on 4K 10-bit -> 1080p NV12 while completely bug-free: **`40/40` parity PASS vs `29/40` on BtbN**).
6. **Low-Latency Hardware Scrubbing (`libavutil` + `d3d11va`)**
   - Switches hardware frame pools (`av_buffer_pool`) to **FIFO rotation**, preventing LIFO GPU fence stalls when reusing freshly submitted D3D11VA textures.
   - Replaces the default D3D11VA kernel `CreateMutex`/`WaitForSingleObjectEx`/`ReleaseMutex` device lock with a user-mode recursive `CRITICAL_SECTION` (spin count `4000`) and caches `staging_texture`'s `D3D11_TEXTURE2D_DESC` (`libavutil/hwcontext_d3d11va.c`).
   - Preserves `h264dec` context/tables/pools across `avcodec_flush_buffers` when geometry is unchanged and skips unused software MB/ER/refstruct setup under active hwaccel.
   - Replaces coarse Win32 `av_usleep(2000)` (~15.6 ms timer quantum) on D3D11VA `DecoderBeginFrame` `E_PENDING` with an adaptive `SwitchToThread()` -> `150 us` -> `500 us` high-resolution waitable timer, and fixes an unlock leak on staging allocation failure.
7. **Smaller, Hardened, Reproducible Windows x64 LGPL Builds (`scripts/build_win64_msvc.ps1`)**
   - Native MSVC `--enable-lto` (`/GL` + `/LTCG`) plus real-footage-trained per-DLL PGO (`/USEPROFILE:PGD=...,AGGRESSIVE`), paired with `dav1d` and `zlib-ng`, with unused software `aac`/`mpeg4` encoders pruned — **`10.11 MiB`** total 6-DLL footprint (**`-12.5%`** smaller than stock MSVC 9.1, **~8.8x smaller** than BtbN GCC!).
   - Deterministic PE output (`/Brepro`), ASLR/High-Entropy VA/DEP hardening, neutral `/pathmap`, and **zero local filesystem path or `.pdb` leaks**.

---

## Verified 3-Way Benchmarks (`deckard-9.1-p2.4` vs Stock FFmpeg 8.1 & 9.1 — Zero Regressions)

Measured via interleaved 5-run uncontended benchmarks (`bench_ffmpeg` with display-ready D3D11VA target-frame GPU sync & pre-flush ghost-frame guard, plus `bench_swscale`) on **Windows 10 x64** (Intel Core i7-7800X 6C/12T @ 3.5 GHz, NVIDIA GTX 1070 D3D11VA at locked P0 boost), comparing official LGPL **FFmpeg 8.1**, stock MSVC `-O2` **FFmpeg 9.1** (`0cad074`) + `dav1d 1.5.5` + `zlib 1.3.1`, and **`deckard-9.1-p2.4`** (MSVC LTCG + PGO-AGGRESSIVE).

### Cinema Cold Open, Scrubbing, AV1 & 8K ProRes

| Workload | Metric | FFmpeg 8.1 | FFmpeg 9.1 | `deckard-9.1-p2.4` | Speedup (vs 9.1 / vs 8.1) |
|---|---|---:|---:|---:|---:|
| 4K H.264 MP4 (199 MB, D3D11VA) | Cold Open (`OPEN+FSI`) | `103.55 ms` | `105.78 ms` | **`3.16 ms`** | **`33.5x`** / **`32.8x`** |
| 4K H.264 MP4 (199 MB, D3D11VA) | Keyframe / Exact Seek | `18.08` / `43.06 ms` | `17.02` / `42.62 ms` | **`14.30`** / **`39.19 ms`** | **`-16.0%`** / **`-20.9%`** KF |
| 10.3 GB 4K H.264 Long-GOP MKV (D3D11VA) | Cold Open / Keyframe Seek | `9.07` / `7.69 ms` | `8.91` / `6.74 ms` | **`0.97`** / **`5.17 ms`** | **`9.19x`** / **`9.35x`** Open |
| 13.9 GB 1080p H.264 MKV (D3D11VA) | Cold Open / KF / Exact | `33.42` / `5.28` / `15.56 ms` | `24.99` / `5.10` / `16.54 ms` | **`2.67`** / **`2.47`** / **`8.21 ms`** | **`9.36x`** / **`12.5x`** Open |
| 26.4 GB 2K H.264 MP4 (181k index entries) | Cold Open / KF / Exact | `67.10` / `4.83` / `21.08 ms` | `51.09` / `4.39` / `18.96 ms` | **`18.86`** / **`2.99`** / **`15.63 ms`** | **`2.71x`** / **`3.56x`** Open |
| 60.8 GB 4K HEVC 10-bit HDR MKV (D3D11VA) | Cold Open / KF / Back | `12.51` / `13.54` / `73.82* ms` | `8.95` / `12.97` / `73.71 ms` | **`4.88`** / **`12.92`** / **`73.65 ms`** | **`1.83x`** / **`2.56x`** Open |
| 15.5 GB 4K 10-bit AV1 HDR MKV (~6.8 s GOP, SW) | Exact Seek / Back Scrub | `1247.9` / `1116.6 ms` | `2310.5` / `953.1 ms` | **`577.5`** / **`471.8 ms`** | **`4.00x`** / **`2.16x`** Exact |
| 8K ProRes 4444 12-bit MOV (7680x4320) | Sequential / Exact Seek | `24.63 fps` / `50.05 ms` | `36.32 fps` / `25.26 ms` | **`60.03 fps`** / **`17.91 ms`** | **`+65.3%`** / **`+143.7%`** |
| 8K ProRes 422 HQ 10-bit MOV (7680x4320) | Sequential / Exact Seek | `56.13 fps` / `33.58 ms` | `59.03 fps` / `33.44 ms` | **`105.32 fps`** / **`20.71 ms`** | **`+78.4%`** / **`+87.6%`** |
| 4K ProRes 422 HQ 10-bit MOV (3840x2160) | Sequential / Exact Seek | `245.52 fps` / `7.26 ms` | `246.11 fps` / `7.65 ms` | **`376.74 fps`** / **`4.75 ms`** | **`+53.1%`** / **`+53.4%`** |
| 1080p ProRes 422 HQ 10-bit MOV (4.1 GB) | Sequential / Exact Seek | `1315.97 fps` / `4.53 ms` | `1378.26 fps` / `3.77 ms` | **`1834.99 fps`** / **`2.65 ms`** | **`+33.1%`** / **`+39.4%`** |

*\*On 4K HEVC MKV backward scrubbing, upstream FFmpeg 8.1 lacked commit `2df6dab386` (draining `HEVCContext::output_fifo` on flush) and emitted 6 stale pre-flush frames from `+1.5..1.7 s` ahead in `0.25 ms`; `bench_ffmpeg` discards pre-flush ghost frames so all three builds are timed on the actual requested frame.*

### 4K 10/12-bit `libswscale` (Single-Threaded, 9/9 Sweep vs FFmpeg 8.1, Stock MSVC 9.1, AND Official BtbN GCC 16.2.0)

| Conversion Path | FFmpeg 8.1 | FFmpeg 9.1 (MSVC) | BtbN GCC 16.2.0 (`9.1`) | `deckard-9.1-p3` | Speedup (vs BtbN / vs MSVC 9.1) |
|---|---:|---:|---:|---:|---:|
| `4K YUV420P10LE -> 1080p BGRA` (full-chroma Lanczos) | `32.44 ms` | `33.70 ms` | `32.19 ms` | **`5.91 ms`** (**`169.3 fps`**) | **`5.45x`** / **`5.70x`** |
| `4K YUV420P10LE -> 1080p BGRA` (full-chroma bicubic) | `26.39 ms` | `27.11 ms` | `25.99 ms` | **`5.43 ms`** (**`184.3 fps`**) | **`4.79x`** / **`4.99x`** |
| `4K YUV444P12LE -> 1080p BGRA` (full-chroma bicubic) | `39.63 ms` | `39.57 ms` | `37.32 ms` | **`9.15 ms`** (**`109.3 fps`**) | **`4.08x`** / **`4.32x`** |
| `4K YUV422P10LE -> 1080p P010LE` (bicubic) | `26.86 ms` | `26.88 ms` | `24.77 ms` | **`6.28 ms`** (**`159.2 fps`**) | **`3.94x`** / **`4.28x`** |
| `1080p YUV420P10LE -> 4K BGRA` (full-chroma bilinear) | `54.25 ms` | `51.92 ms` | `34.88 ms` | **`10.32 ms`** (**`96.9 fps`**) | **`3.38x`** / **`5.03x`** |
| `4K YUV420P10LE -> 4K BGRA` (full-chroma bilinear) | `54.29 ms` | `55.04 ms` | `35.03 ms` | **`11.31 ms`** (**`88.4 fps`**) | **`3.10x`** / **`4.87x`** |
| `4K YUV420P10LE -> 1080p NV12` (bilinear, full AVX2) | `5.05 ms` *(corrupt + OOB)* | `5.10 ms` *(290k diffs!)* | `5.71 ms` *(290k diffs!)* | **`3.08 ms`** (**`324.8 fps`, `0` diffs, `0` OOB**) | **`1.85x`** / **`1.66x`** + bug fixed |
| `4K YUV420P10LE -> 1080p BGRA` (half-chroma bicubic) | `15.52 ms` | `15.46 ms` | `7.67 ms` | **`5.37 ms`** (**`186.1 fps`**) | **`1.43x`** / **`2.88x`** |
| `4K YUV420P10LE -> 4K P010LE` (unscaled) | `7.78 ms` | `7.86 ms` | `4.38 ms` | **`3.40 ms`** (**`294.3 fps`**) | **`1.29x`** / **`2.31x`** |
| Real-Frame `4K P010LE -> 1080p BGRA` (bicubic E2E) | — | — | `30.70 ms` | **`14.46 ms`** (`0` diffs) | **`2.12x`** vs BtbN |

### Attribution: Patches vs Compiler/PGO (Head-to-Head vs Official BtbN GCC 16.2.0 FFmpeg 9.1)

To separate our C/AVX2/BMI2 code optimizations from MSVC LTO+PGO — and to benchmark directly against the official **BtbN GCC 16.2.0** FFmpeg 9.1 (`0cad0744d7`) Win64 LGPL build that most Windows users actually run — we measured all four builds interleaved on the same machine (`6/6` 4-way bit-exact pixel hashes):

| Workload | Metric | BtbN GCC 16.2.0 (`9.1`) | Stock MSVC `-O2` (`9.1`) | Deckard Patches + LTO **(No PGO)** | Deckard Patches + LTO **+ PGO** |
|---|---|---:|---:|---:|---:|
| 4K H.264 MP4 (199 MB) | Cold Open (`OPEN+FSI`) | `88.59 ms` | `119.06 ms` | **`3.14 ms`** (`28.2x` vs BtbN) | **`3.80 ms`** (`23.3x`) |
| 26.4 GB 2K MP4 (181k entries) | Cold Open (`OPEN+FSI`) | `60.28 ms` | `67.73 ms` | **`22.33 ms`** (`2.70x`) | **`20.63 ms`** (`2.92x`) |
| 15.5 GB 4K AV1 HDR (~6.8 s GOP) | Exact Seek / Back Scrub | `1374.8` / `1233.5 ms` | `1442.8` / `1110.0 ms` | **`583.7`** / **`432.5 ms`** (`2.36x` / `2.85x`) | **`664.9`** / **`536.6 ms`** (`2.07x` / `2.30x`) |
| 4K ProRes 422 HQ (CPU) | Sequential / KF Seek | `222.4 fps` / `7.15 ms` | `226.5 fps` / `4.67 ms` | **`313.7 fps`** (`+41.1%`) / **`3.17 ms`** | **`278.8 fps`** / **`3.19 ms`** |
| 8K ProRes 422 HQ (CPU) | Sequential | `72.4 fps` | `59.9 fps` | **`91.0 fps`** (`+25.7%` vs BtbN) | **`97.2 fps`** (`+34.3%`) |
| 8K ProRes 4444 12-bit (CPU) | Sequential | `32.2 fps` | `30.3 fps` | **`51.0 fps`** (`+58.4%` vs BtbN) | **`57.1 fps`** (`+77.2%`) |
| `4K 10-bit -> 1080p BGRA` (full bicub) | Single-threaded `swscale` | `28.63 ms` | `29.04 ms` | **`8.02 ms`** (`3.57x`) | **`7.72 ms`** (`3.71x`) |
| `4K 10-bit -> 1080p BGRA` (half bicub) | Single-threaded `swscale` | `7.61 ms` | `15.46 ms` | **Pure AVX2** (no inline MMX) | **`6.36 ms`** (`1.20x` vs BtbN / `2.43x` vs MSVC) |
| `4K 10-bit -> 1080p P010LE` (bicub) | Single-threaded `swscale` | `27.68 ms` | `30.79 ms` | **`9.44 ms`** (`2.93x`) | **`8.63 ms`** (`3.21x`) |
| `4K 10-bit -> 1080p NV12` (bilin) | Single-threaded `swscale` | `6.91 ms` *(290k UV diffs!)* | `6.27 ms` *(290k UV diffs!)* | **`3.67 ms`** (`1.88x`, `0` diffs) | **`3.46 ms`** (`2.00x`, `0` diffs) |

**Result:** **9 / 9 `libswscale` sweep** and **100% win rate across all demux, AV1 seek, ProRes, and 10/12-bit scaling benchmarks** against official BtbN GCC 16.2.0 FFmpeg 9.1, Stock MSVC 9.1, and FFmpeg 8.1 — with zero regressions and zero asterisks.

### 100% Publicly Reproducible Multi-Codec Real-Footage Corpus (`deckard-9.1-p3`, Zero Synthetic Files)

Anyone can reproduce these exact numbers on the exact same legally public, SHA-256-verified footage from **`repo.jellyfin.org/test-videos/`** (1080p/4K/8K 60 fps SDR & HDR10), **Wikimedia Commons** (*Big Buck Bunny* 1080p60 VP9 WebM), and **`fate-suite.ffmpeg.org`** (DNxHR 12-bit) via `bench/run_public_bench.ps1 -DownloadBtbN -Include8K` (all **14/14** clips verified **bit-exact FNV-64 pixel hash match** against official BtbN GCC 16.2.0 `9.1`):

| Public Real Clip (`7` Codecs · `1080p` / `4K` / `8K` · `MP4`/`MKV`/`WebM`/`MOV`) | Metric | BtbN GCC 16.2.0 (`9.1`) | `deckard-9.1-p3` | Speedup vs BtbN |
|---|---|---:|---:|---:|
| `1080p60 H.264` MP4 (10M, `sha=8046bfa7`) | Cold Open / Seq | `9.1 ms` / `800.8 fps` | **`1.3 ms`** / **`803.4 fps`** | **`7.00x`** Open |
| `4K60 H.264` MP4 (40M, `sha=24751129`) | Cold Open / Exact / Seq | `24.2` / `48.0 ms` / `215.1 fps` | **`1.3`** / **`46.5 ms`** / **`215.9 fps`** | **`18.6x`** Open |
| `1080p60 AV1 10-bit` MP4 (10M, SW, `sha=f4acf3be`) | Exact Seek / Seq | `438.7 ms` / `443.0 fps` | **`330.9 ms`** / **`476.2 fps`** | **`1.33x`** Exact / **`+7.5%`** Seq |
| `4K60 AV1 10-bit HDR10` MP4 (40M, SW, `sha=b103cb6d`) | Exact Seek / 1T SW / MT | `1030.0 ms` / `34.53` / `198.5 fps` | **`736.5 ms`** / **`35.88`** / **`200.0 fps`** | **`1.40x`** Exact / **`+3.9%`** 1T |
| `4K60 AV1 10-bit HDR10` MKV (40M, SW remux) | Cold Open / Exact / Seq | `0.6` / `1041.0 ms` / `205.1 fps` | **`0.3`** / **`745.2 ms`** / **`217.6 fps`** | **`2.00x`** Open / **`1.40x`** Exact / **`+6.1%`** Seq |
| `8K60 AV1 10-bit HDR10` MP4 (100M, SW, `sha=ae3cc22f`) | Exact Seek / Seq | `2396.9 ms` / `88.5 fps` | **`1393.5 ms`** / **`100.3 fps`** | **`1.72x`** Exact / **`+13.3%`** Seq |
| `4K60 HEVC 10-bit HDR10` MP4 (40M, CPU SW, `sha=da108da4`) | Exact Seek `p95` / Seq | `189.5 ms` / `143.8 fps` | **`156.5 ms`** / **`156.4 fps`** | **`+8.8%`** Seq / **`-17.4%`** `p95` |
| `8K60 HEVC 10-bit HDR10` MP4 (150M, CPU SW, `sha=b2c33a72`) | Exact Seek / Seq | `571.8 ms` / `38.0 fps` (`33.5` MSVC) | **`526.0 ms`** / **`38.5 fps`** | **`1.09x`** Exact / **`+14.8%`** vs MSVC |
| `4K ProRes 422 HQ 10-bit` MOV (real 4K HDR10 src) | Sequential / Exact Seek | `252.6 fps` / `3.4 ms` | **`365.9 fps`** / **`2.2 ms`** | **`+44.9%`** Seq / **`1.55x`** Seek |
| `8K ProRes 422 HQ 10-bit` MOV (real 8K HDR10 src) | Sequential / Exact Seek | `73.6 fps` / `13.0 ms` | **`119.3 fps`** / **`8.4 ms`** | **`+62.1%`** Seq / **`1.55x`** Seek |
| `8K ProRes 4444 12-bit` MOV (real 8K HDR10 src) | Sequential / Exact Seek | `55.1 fps` / `18.4 ms` | **`86.7 fps`** / **`11.9 ms`** | **`+57.4%`** Seq / **`1.55x`** Seek |
| `1080p60 VP9` WebM (*BBB* 10m34s, `sha=0f128af1`) | Cold Open / Seq | `3.7 ms` / `938.2 fps` | **`1.3 ms`** / **`947.4 fps`** | **`2.85x`** Open / exact hash |
| `1080p DNxHR HQX 12-bit` MOV (`fate-suite`, `sha=8126766c`) | Cold Open / Seq | `5.6 ms` / `1110.6 fps` | **`0.6 ms`** / **`1377.0 fps`** | **`9.33x`** Open / **`+24.0%`** Seq |
| `Cue-less 4K60 HEVC` MKV (140.6 MB, `-ss 25 -c copy`) | O(log N) Cluster Seek | `120.9 ms` | **`14.5 ms`** | **`8.34x`** E2E (**`>40x`** pure seek) |

*Real cinema large-container verification (external HDD / local SSD, anonymous sizes): **4K H.264 MP4 (199 MB)** Cold Open `97.70 -> 3.22 ms` (**`30.3x`**), KF `18.14 -> 14.68 ms` (`-19.1%`); **25.8 GB MP4 (181k entries)** Cold Open `49.96 -> 15.25 ms` (**`3.28x`**), KF `3.92 -> 2.74 ms` (`av_seek_frame 0.25 -> 0.05 ms` = **`5.0x`**); **59.4 GB 4K HEVC MKV** Cold Open `6.61 -> 4.89 ms` (**`1.35x`**), KF/Exact `seek=0.00 ms`. On high-entropy film-grain 8K ProRes masters (`5.8–6.9 Gbps`), Deckard's AC entropy + horizontal dual-block consume-and-zero IDCT lead scales even further (`2.3x–2.6x` vs BtbN GCC 16.2.0).*

**Real-Frame 4K HDR10 `ffmpeg` CLI `libswscale` E2E (30 real frames from `jf_4k_hevc_hdr10_40m.mp4` `-ss 10`, zero synthetic pixels):**
- `4K10 -> 1080p NV12 (bilinear)`: BtbN `682.0 ms` (**`194,637` corrupted UV bytes vs pure C!**) -> Deckard **`440.9 ms`** (**`0` diffs, `1.55x` E2E**)
- `4K10 -> 1080p BGRA (full bicubic)`: BtbN `762.1 ms` -> Deckard **`489.2 ms`** (**`0` diffs, `1.56x` E2E**)
- `4K10 -> 1080p BGRA (half bicubic)`: BtbN `707.7 ms` *(MMXEXT differs from C by `4.16M` bytes)* -> Deckard **`479.8 ms`** (**`0` diffs vs C, `1.47x` E2E**)
- `4K10 -> 1080p P010LE (bicubic)` / `4K BGRA (full bilinear)`: **`1.55x`** / **`1.57x`** E2E with **`0` diffs**

### Phase 9 + Final Bosses — Beating VideoLAN `libdav1d 1.5.5` (x86-64 AVX2 & ARM64 NEON) AND Apple Silicon FFmpeg 9.1 ARM64 NEON (`deckard-9.1-p9`, Zero PGO)

Critics fairly asked two final-boss questions: ***(1) Can you beat VideoLAN `libdav1d` — widely considered the single most hand-tuned assembly codec on Earth?*** and ***(2) Can you beat existing hand-written ARM64 NEON assembly on real Apple Silicon under the exact same baseline NEON ISA?***

**`deckard-9.1-p9`** answers both directly on live CI hardware (**ZERO PGO**, unmodified upstream `checkasm --bench`, strictly separating Same-ISA from ISA upgrades):

#### Final Boss #1 — VideoLAN `libdav1d 1.5.5` x86-64 (Linux GCC Intel Xeon 6975P-C Granite Rapids CI + Win64 Skylake-X, Zero PGO, `7,836/7,836` tests × 3 seeds PASS, ZERO regressions across all 49 benchmarked kernels)

| `libdav1d 1.5.5` Kernel (`patches/dav1d/`) | Comparison Class | Intel Xeon 6975P-C (Linux GCC, Zero PGO) | Intel i7-7800X (Win64, Zero PGO) | Algorithmic / Microarchitectural Upgrade |
|---|---|---:|---:|---|
| **`mc_8bpc`** `resize_8bpc_avx2` | **Same-ISA AVX2-vs-AVX2** | **`4.83x`** (`70,542 -> 14,594` cyc) | **`3.05x–3.75x`** | 32-row strip-tiled traversal hoisting filter weights + 1-load `vbroadcasti128` + `pshufb` |
| **`lfmask`** `mask_edges_inter_outer_w{1..32}_avx2` | **Same-ISA AVX2-vs-AVX2 (6/6)** | **`4.17x`** (`w32`), **`3.10x`** (`w16`), **`2.30x`** (`w8`), **`2.13x`** (`w4`), **`1.45x`** (`w2`), **`1.10x`** (`w1`) | **`1.18x–1.94x`** | Gather-free GPR tree packing + full AVX2 `pminub`/`pmovmskb` vectorization |
| **`mc_16bpc`** `resize_16bpc_avx2` | **Same-ISA AVX2-vs-AVX2** | **`2.84x`** (`81,564 -> 28,728` cyc) | **`1.86x–2.00x`** | Strip-tiled hoisted 16-bit filter & edge masks + zero-`phaddd` unpack/add tree |
| **`filmgrain_8bpc`** `gen_grain_{y,uv}_ar{0..3}` | **Same-ISA AVX2-vs-AVX2 (16/16)** | **`2.21x`** (`y_ar2`), **`2.15x`** (`uv_ar2_422`), **`2.12x`** (`y_ar3`), **`1.52x–1.68x`** (AR0), **`1.27x–1.29x`** (AR1) | **`1.12x–1.94x`** | 4/8-step parallel GPR LFSR + pre-folded `noise << shift` + scalar GPR AR recurrence |
| **`filmgrain_16bpc`** `gen_grain_{y,uv}_ar{0..3}` | **Same-ISA AVX2-vs-AVX2 (16/16)** | **`1.96x`** (`uv_ar2_422`), **`1.93x`** (`uv_ar2_420`), **`1.90x`** (`y_ar2`), **`1.80x–1.89x`** (AR3), **`1.46x–1.67x`** (AR0) | **`1.12x–1.90x`** | Same parallel GPR LFSR + pre-folded 10/12-bit AR recurrence |
| **`cdef_16bpc`** `cdef_filter_8x8_{01,10,11}_16bpc` | **Same-ISA AVX2-vs-AVX2 (3/3)** | **`1.12x`** (`01`), **`1.11x`** (`11`), **`1.09x`** (`10`) | **`1.09x–1.21x`** | Direction-specialized jump-table kernels + `pmulhuw` reciprocal shift |
| **`refmvs`** `load_tmvs_avx2` | *New AVX2 vs Upstream SSE4.1* | **`1.27x–1.34x`** vs SSE4.1 (**`1.92x–2.06x`** vs C) | **`2.39x–2.67x`** vs SSE4.1 (**`3.57x`** vs C) | 8-block aligned superblock AVX2 temporal MV projection + uniform-chunk fast path |

**Real-Footage 4K 10-bit HDR10 AV1 Cinema Decode (`dav1d.exe`, 438 real Blu-ray HDR10 frames, pure AVX2, zero PGO, 5-run interleaved median, bit-exact MD5 `75695337369173f788a23e264c4682ed`):**
- **1-Thread:** `19.634s (22.31 fps)` -> **`19.071s (22.97 fps)` (`+2.95%`)**
- **6-Thread:** `7.391s (59.26 fps)` -> **`6.988s (62.68 fps)` (`+5.77%`, crossing 60 fps real-time 4K 10-bit HDR AV1 pure-SW decode on 6 cores)**

#### Final Boss #2 — Apple Silicon M1 ARM64 Same-ISA NEON-vs-NEON (`macos-15` CI, Zero PGO, 3/3 Consecutive Green Runs)

| Subsystem & Kernel (Exact Same Baseline ARMv8.0 NEON ISA) | Codebase | Apple Silicon M1 (Zero PGO, `checkasm`) | Microarchitectural Upgrade |
|---|---|---|---|
| **`vvc_alf`** `vvc_alf_filter_chroma_{4x4..128x128}_{8,10,12}_neon` | FFmpeg 9.1 (`0027`) | **18/18 wins: `1.34x–2.60x`** (`64x64_10`: `7260 -> 2871 ns`, `128x128_10`: `28856 -> 12144 ns`) | Full-block NEON traversal + packed `(h<<32)\|w` Darwin ABI eliminating per-4×4 call overhead |
| **`vvc_alf`** `vvc_alf_filter_luma_{8x8..128x128}_{8,10,12}_neon` | FFmpeg 9.1 (`0027`) | **15/15 wins: `1.21x–1.82x`** (`128x128_10`: `44898 -> 24641 ns`) | Full-block Luma ALF with transposed filter application & zero stack spill |
| **`vf_nlmeans`** `ssd_integral_image_neon` / `compute_weights_line_neon` | FFmpeg 9.1 (`0025`) | **2/2 wins: `1.99x–2.24x`** / **`1.10x–1.17x`** | Telescoping 2D integral image recurrence eliminating redundant row passes |
| **`hevc_sao` & `vvc_sao`** `sao_band` & `sao_edge` NEON | FFmpeg 9.1 (`0026`) | 8-bit band **`1.15x–1.97x`** (`hevc_sao_band_8_8`: **`1.73x–1.97x`**, `vvc_sao_band_128_8`: **`1.71x–1.77x`**); 8-bit edge **`1.12x–1.67x`** | Zero-stack 1-reg pos/neg `tbl` + zero-widening 8-bit + dual-row `zip1` eliminating `ld1` false deps |
| **`looprestoration_16bpc`** `wiener_{5,7}tap_{10,12}bpc_neon` | **`libdav1d 1.5.5`** (`0009`) | **4/4 wins across 3 runs: `1.12x–1.35x`** (`7tap_10`: `1.12x–1.35x`, `5tap_12`: `1.11x–1.23x`, `7tap_12`: `1.13x–1.22x`) | Symmetric tap pairing + reduced widening/narrowing in 10/12-bit Wiener filter |
| **`ipred_{8,16}bpc`** `intra_pred_paeth_w*_neon` | **`libdav1d 1.5.5`** (`0008`) | **`w64_8bpc` `1.37x`**, **`w32_16bpc` `1.28x–1.41x`**, **`w64_16bpc` `1.12x–1.37x`**, **`w16_16bpc` `1.05x–1.27x`** | Zero-widening algebraic 8-bit Paeth + hoisted `A`/`ldiff` & dedicated `w16` `stp` loop on 16-bit |

#### Phase 9 — 4 Additional 2024–2026 FFmpeg 9.1 x86-64 Same-ISA AVX2-vs-AVX2 Kernels (`0021`–`0024`, Zero PGO, 5 x86-64 CPUs)

| Same-ISA Kernel (`patches/upstream/0021`–`0024`) | Intel Granite Rapids | Intel Emerald Rapids | Intel Skylake-X | AMD Zen 4/5 | Microarchitectural Upgrade |
|---|---:|---:|---:|---:|---|
| **`sw_ops`** `u16_read_planar_fh_*_sinc_*` (Niklas Haas, 2025–2026) | **`1.43x–1.46x`** | **`1.52x`** | **`2.14x–2.33x`** | **`1.71x–1.76x`** | 256-bit YMM lane-paired 8-pixel horizontal filter (`[px0..3 \| px4..7]`) |
| **`v210enc`** `v210_planar_pack_10_avx2` (Kieran Kunhya) | **`1.22x–1.23x`** | **`1.11x`** | **`1.37x`** | **`1.44x–1.58x`** | Full 256-bit YMM 10-bit packing (within 2% of AVX-512 on Skylake-X!) |
| **`vvc_mc`** `dmvr_{h,v,hv}_{8,10,12}_avx2` (Nuo Mi, 2024) | **`1.23x–1.56x`** | **`1.10x–1.40x`** | **`1.09x–1.57x`** | **`1.06x–1.33x`** | Algebraic single-mul 10-bit `pmulhrsw` + zero-`pmovzxbw` 8-bit `pmaddubsw` + packed `.w4` |
| **`vvc_mc`** `apply_bdof_{8,10,12}_avx2` (Nuo Mi, 2024) | **9/9 `1.25x–1.37x`** | **9/9 `1.28x–1.36x`** | **9/9 `1.21x–1.55x`** | **9/9 `1.15x–1.32x`** | Vertical-first transposed gradient & motion-offset pipeline |

### Phase 8 — "Hall of Fame" Same-ISA Proof: Beating 2024–2026 Hand-Written FFmpeg AVX2 Assembly (`deckard-9.1-p8`, Zero PGO)

Built as a statement of **AI × Human collaborative systems engineering** standing on the shoulders of FFmpeg's legendary assembly authors, **`deckard-9.1-p8`** takes **12 additional modern, active `INIT_YMM avx2` kernels** — including code written in **2024, 2025, and 2026** for FFmpeg 8/9 — and beats them under the **exact same ISA, identical Linux GCC compiler, ZERO PGO, ZERO LTO, pinned to core 0 (`--affinity=0`)** using **unmodified upstream `tests/checkasm/checkasm --bench`** (**9,727/9,727** `checkasm` tests PASS; all packaged as standalone upstreamable patches `0006`–`0020` in [`patches/upstream/UPSTREAMING.md`](patches/upstream/UPSTREAMING.md)):

| Same-ISA Kernel (Exact Same ISA, Zero PGO) | Upstream Author / Era | AMD EPYC 9V45 (Zen 5) | AMD EPYC 9V74 (Zen 4) | Intel i7-7800X (Skylake-X) | Microarchitectural Upgrade |
|---|---|---:|---:|---:|---|
| **`vf_gblur`** `verti_slice_avx2` | Intel / Wu Jianhua | **`16.07x`** (`159611->9932`) | **`9.61x`** (`158831->16521`) | **`5.40x`** (`136118->25230`) | 8-strip column interleaving hides 8-cycle `mulps+addps` recurrence (**0-ULP IEEE-754 exact**; AVX2 beats upstream AVX-512 by **`6.00x`** on Zen 5!) |
| **`vf_gblur`** `verti_slice_avx512` / `horiz_slice_avx2` | Intel / Wu Jianhua | **`6.09x`** / **`1.93x`** | — / **`1.78x`** | **`2.85x`** / **`1.25x`** | 0-ULP 8-strip AVX-512 + 24-shuffle zero-spill prefix-scan `horiz_slice_avx2` (matches upstream AVX-512!) |
| **VP9 IDCT** `vp9_inv_dct_dct_32x32_sub2_add_8_avx2` | Henrik Gramner / Bultje | **`3.68x`** (`336.6->91.5`) | **`3.96x`** (`513.4->129.5`) | **`3.97x`** (`738.2->185.8`) | Rank-1 separable 32×32 IDCT computing `odd_x`/`odd_y` in 1 YMM + 8-bit `paddusb`/`psubusb` |
| **VP9 IDCT/Intra** `8x8_sub2/4` / `32x32_sub1` / `tm_32x32` | Henrik Gramner (Sep 2025) | **`1.58x`** / **`1.38x`** / **`1.13x`** | **`1.42x`** / — / **`1.22x`** | **`1.23x`** / **`1.73x`** / **`1.38x`** | Pure-`pmulhrsw` sparse 4×4->8×8, 2-byte `vpbroadcastw [cq]` zero-STLF DC, branchless 8-bit TM |
| **`vf_blend`** `grainextract` / `extremity` / `negation` / `difference` | Mahol / Gramner / Jokyo | **`2.95x`** / **`2.92x`** / **`2.15x`** / **`1.71x`** | **`1.47x`** / **`1.72x`** / **`1.80x`** / **`1.71x`** | **`1.84x`** / **`1.86x`** / **`1.87x`** / **`2.10x`** | Native-width 0-shuffle algebra (`psubs(a^MID,b^MID)^MID`, `psubus|psubus`), 2-op `hardmix` (`1.45x`), `multiply`/`screen` (`1.33x`/`1.43x`) |
| **2024 VVC SAD** `sad_16x16` / `sad_16x8` / `sad_8x16` | Stone Chen (2024) | **`2.31x`** / **`1.93x`** / **`1.27x`** | **`2.17x`** / **`2.01x`** / **`1.37x`** | **`1.92x`** / **`1.65x`** / **`1.19x`** | Unrolled 16-bit `psubw`/`pabsw`/`paddw` tree with zero Win64 callee saves |
| **2026 Bitpacked** `bitpacked_unpack_yuv422p10_avx2` | Devin Heitmueller (2026) | **`1.67x`** (`1040->622`) | **`1.87x`** (`1772->947`) | **`2.60x`** (`3604->1385`) | 2 overlapping 32B loads (0 over-read) + `por` merge cutting port-5 shuffles `16 -> 5` |
| **2025–2026 VVC Intra** `vvc_pred_planar_64x64` / `32x32` / `16x16` | FFmpeg 8/9 VVC | **`1.35x`** / **`1.57x`** / **`1.44x`** | **`1.69x`** / **`1.63x`** / **`1.48x`** | **`1.89x`** / **`1.71x`** / **`1.39x`** | Hoisted shifts, folded `B_const`, `pmulhrsw` rounding, 2-row unroll + `h==1` ISP guard |
| **HEVC Bi-Pred V** `epel_bi_v32_8` / `qpel_bi_v64_8` / `qpel_bi_v64_10` | Lepere / Almer | **`1.55x`** / **`1.37x`** / **`1.28x`** | **`1.54x`** / **`1.51x`** / **`1.40x`** | **`1.59x`** / **`1.69x`** / **`1.39x`** | 2-row sliding-pair vertical pipeline (1 load + 2 unpacks/row vs 4–8× reloads), all 16 kernels faster |
| **2024 VVC ALF Classify** `128x128_8` / `64x64_8` / `128x128_10` | Nuo Mi & Wu Jianhua (2024) | **`1.39x`** / **`1.32x`** / **`1.02x`** | **`1.41x`** / **`1.36x`** / **`1.07x`** | **`1.67x`** / **`1.49x`** / **`1.07x`** | 32×2 raw-byte `pand`/`psrlw` gradient (`58 -> 13` port-5 shuffles) + `pmaddwd` replacing `phaddw` |
| **H.264/VP8 Intra** `pred16x16_tm_vp8_avx2` | FFmpeg H.264/VP8 | **`1.27x`** (`11.6->9.1`) | **`1.29x`** (`18.3->14.2`) | **`2.19x`** (`43.5->19.9`) | Branchless 8-bit `paddusb`/`psubusb` in 128-bit AVX2 XMM (zero `vzeroupper`, zero saves) |
| **2025–2026 Samsung APV** `decode_transquant_10_avx2` | Samsung APV (2025–2026) | **`1.24x`** (`60.1->48.4`) | **`1.30x`** (`88.9->68.6`) | **`1.32x`** (`149.2->113.0`) | 2-row dequant with 1-uop `vpsravd`/`vpsllvd` + in-lane transpose butterfly killing 24× `vphaddd` |
| **2025–2026 `libswscale` Ops** `u8_scale_xyz_x86_avx2` | Niklas Haas (2025–2026) | **`1.12x`** (`171.1->153.2`) | **`1.31x`** (`281.4->214.1`) | **`1.19x`** (`405.5->340.3`) | Direct packed 16-bit `pmullw` eliminating unpack/pack (`38` insns -> `4` `pmullw`, 0 shuffles) |
| **Sep 2026 VC-1 IDCT** `vc1_inv_trans_8x8_avx2` | Marcos Ashton Iglesias (2026) | **`1.16x`** (`58.2->50.0`) | **`1.19x`** (`87.8->74.0`) | **`1.22x`** (`93.1->76.6`) | Eliminated stack STLF stalls & middle `vpermq` cross-lane shuffles |

**Zero-PGO, Identical-Compiler Real-Footage 4K60 HEVC Decode (`deckard-9.1-p8` vs Clean Upstream `0cad0744d7`, Linux GCC, `-threads 1`, 5-run interleaved median):**
- **AMD EPYC 9V74 (Zen 4):** **4K60 HEVC 10-bit HDR10** `36.39 -> 38.86 fps` (**`+6.81%`**) · **4K60 HEVC 8-bit (`-cpuflags -avx512`)** `38.38 -> 38.87 fps` (**`+1.28%`**)
- **AMD EPYC 9V45 (Zen 5):** **4K60 HEVC 8-bit (`-cpuflags -avx512`)** `54.54 -> 56.75 fps` (**`+4.04%`**) · **4K60 HEVC 10-bit HDR10** `56.75 -> 58.10 fps` (**`+2.37%`**)
- **100% bit-exact SHA-256 parity** (`5e6107d268bf0265` HDR10, `57590ae6f3f6b6a9` 8-bit) on every run.

### Phase 7 — Same-ISA Proof: Beating Human-Written `INIT_YMM avx2` with Better `INIT_YMM avx2` (`deckard-9.1-p7`, Zero PGO)

Upgrading 2001 SSE2 or 2006 SSSE3 to 256-bit AVX2 widens register throughput — a valid optimization, but not a same-constraints test. **`deckard-9.1-p7` answers the strictest possible test:** taking modern, active, already hand-tuned **`INIT_YMM avx2`** assembly in upstream FFmpeg 9.1 — including **2023–2024 FFmpeg 8/9 H.266/VVC kernels** and **Ronald S. Bultje's VP9 AVX2** — and beating it **under the exact same AVX2 ISA, identical Linux GCC compiler, ZERO PGO, ZERO LTO, pinned to the exact same physical CPU core (`--affinity=0`) on Intel Xeon 6975P-C (Granite Rapids CI)** using **unmodified upstream `tests/checkasm/checkasm --bench`** (`9,628/9,628` local tests PASS; 1 slower `hevc_add_residual_32_8_avx2` experiment caught at `0.94x` and reverted — see [`RESEARCH.md`](RESEARCH.md)):

| Same-ISA Kernel (Exact Same `INIT_YMM avx2` ISA) | Upstream `0cad0744d7` AVX2 | `deckard-9.1-p7` AVX2 | Same-ISA Speedup | Upstream AVX2 Authorship & Algorithmic Upgrade |
|---|---:|---:|---:|---|
| **VVC 8-bit** `vvc_sao_band_128_8_avx2` | `3,675.7` | **`981.9`** | **`3.74x`** | Lepere / Almer / Nuo Mi — byte modular-wrap + dual `vpshufb` pos/neg LUT (`29->10` ops) |
| **HEVC 8-bit** `hevc_sao_band_16_8_avx2` / `64_8_avx2` | `123.8` / `915.6` | **`33.7`** / **`262.6`** | **`3.67x`** / **`3.49x`** | Zero 16-bit unpack/pack, 8 YMMs total (zero x86-32 spills, 35/35 SAO kernels faster) |
| **HEVC 10/12-bit** `hevc_sao_edge_64_10_avx2` / `64_12_avx2` | `1,834.8` / `1,825.2` | **`708.6`** / **`706.3`** | **`2.59x`** / **`2.58x`** | Port-balanced `vpshufb` byte-dup + single-`vpshufb` full `int16_t` LUT (`31->15` ops) |
| **VVC 10-bit** `vvc_sao_edge_128_10_avx2` | `7,050.2` | **`2,750.7`** | **`2.56x`** | Register-resident `pw_mask`, zero in-loop memory constant loads |
| **HEVC 12/10-bit** `hevc_sao_band_32_12_avx2` / `64_10_avx2` | `258.1` / `967.7` | **`142.8`** / **`557.4`** | **`1.81x`** / **`1.74x`** | Full 16-bit `int16_t` range-safe modular-wrap `vpshufb` LUT (`17->11` ops) |
| **HEVC 8-bit** `put_hevc_qpel_bi_h32_8_avx2` / `qpel_h32_8_avx2` | `315.4` / `250.3` | **`212.9`** / **`169.5`** | **`1.48x`** / **`1.48x`** | Zero-`SBUTTERFLY` even/odd H (`8->1` `vpshufb`) + zero pre-mul `vperm2i128` (`1.57x` Skylake-X) |
| **HEVC 10-bit** `put_hevc_qpel_bi_hv16_10_avx2` | `336.8` | **`233.5`** | **`1.44x`** | Full 7-row vertical sliding window kept in even/odd order + folded `[src+off]` `vpmaddwd` |
| **HEVC 8/10-bit** `put_hevc_epel_bi_h32_8` / `epel_bi_h16_10` | `187.8` / `84.7` | **`133.3`** / **`60.9`** | **`1.41x`** / **`1.39x`** | Even/odd zero-`SBUTTERFLY` 4-tap + dead `vpermq` removed in `BI_COMPUTE` |
| **2024 VVC ALF** `vvc_alf_filter_chroma_16x16_12` / `32x32_10` | `438.1` / `1,797.9` | **`321.5`** / **`1,321.3`** | **`1.36x`** / **`1.36x`** | Nuo Mi / Wu Jianhua (2024) — distributive tap-pairing halves `pmaddwd` (`1.20x–1.66x` Skylake-X) |
| **2024 VVC ALF** `vvc_alf_filter_luma_32x32_10` / `128x128_12` | `3,490.0` / `55,053.8` | **`2,662.8`** / **`42,887.6`** | **`1.31x`** / **`1.28x`** | **24/24 VVC ALF kernels faster** (`16x16..128x128`, 8/10/12-bit luma & chroma, `60->24` shuffles) |
| **HEVC 10/8-bit** `put_hevc_qpel_bi_h16_10` / `qpel_bi_v32_8` | `128.9` / `312.8` | **`96.8`** / **`236.2`** | **`1.33x`** / **`1.32x`** | Folded `[src+off]` `vpmaddwd` (`1.50x` Skylake-X) + direct lane-matched `vinserti128` `src2` |
| **VP9 8-bit** `vp9_avg_8tap_smooth_32h_8bpp` / `64h_8bpp` | `237.9` / `954.8` | **`183.8`** / **`747.2`** | **`1.29x`** / **`1.28x`** | Ronald S. Bultje's VP9 AVX2 — zero-`SBUTTERFLY` even/odd 8-tap H (`8->1` `vpshufb`) |
| **VP9 8-bit** `vp9_put_8tap_smooth_32v_8bpp` / `32hv_8bpp` | `223.3` / `478.2` | **`173.8`** / **`381.9`** | **`1.28x`** / **`1.25x`** | 2-row sliding-pair V solving Ronald's `; FIXME maybe reuse loads` (8× fewer L1D reads) |
| **VP9 10/12-bit** `vp9_put_8tap_smooth_32v_10bpp` / `32v_12bpp` | `490.3` / `486.5` | **`415.8`** / **`414.4`** | **`1.18x`** / **`1.17x`** | 2-row interleaved 16bpp sliding window in 16 YMMs (`1.11x–1.18x` across all 10/12b V) |

**Zero-PGO, Identical-Compiler End-to-End Real 4K60 HEVC Decode on Linux GCC (`ubuntu-24.04` CI, Upstream `0cad0744d7` vs `deckard-9.1-p7`, `-threads 1`, 5-run interleaved median):**
- **AMD EPYC 7763 (Zen 3, Linux GCC, zero PGO):**
  - **4K60 HEVC 10-bit HDR10 (40 Mbps, pure AVX2):** Upstream `4.479s (40.19 fps)` -> Deckard **`4.347s (41.41 fps)` = `+3.02%`**, bit-exact SHA-256 (`5e6107d268bf0265`).
  - **4K60 HEVC 8-bit (40 Mbps, pure AVX2 `-cpuflags -avx512`):** Upstream `4.489s (40.10 fps)` -> Deckard **`4.382s (41.08 fps)` = `+2.45%`**, bit-exact SHA-256 (`57590ae6f3f6b6a9`).
  - **Same-ISA AVX2-vs-AVX2 peaks on AMD Zen 3:** `vvc_sao_band_64_8` **`3.47x`**, `hevc_sao_band_64_8` **`3.46x`**, `put_hevc_qpel_bi_h32_8` **`1.76x`**, `epel_bi_h32_8` **`1.73x`**, `epel_bi_v32_8` **`1.67x`**, `epel_bi_h16_10` **`1.48x`**, `vvc_alf` 24/24 kernels **`1.24x–1.31x`**, `vp9dsp` **`1.12x–1.17x`**.
- **Intel Xeon 6975P-C (Granite Rapids, Linux GCC, zero PGO):**
  - **4K60 HEVC 10-bit HDR10 (40 Mbps, pure AVX2):** Upstream `3.403s (52.89 fps)` -> Deckard **`3.339s (53.91 fps)` = `+1.93%`**, bit-exact SHA-256 (`5e6107d268bf0265`).
  - **4K60 HEVC 8-bit (40 Mbps, pure AVX2 `-cpuflags -avx512`):** Upstream `3.509s (51.30 fps)` -> Deckard **`3.464s (51.96 fps)` = `+1.29%`**, bit-exact SHA-256 (`57590ae6f3f6b6a9`).
- *(On Linux GCC, upstream already uses x86 GNU inline CABAC assembly, so all four real-footage wins across both AMD Zen 3 and Intel Granite Rapids come purely from Deckard's AVX2 SIMD + algorithmic improvements with zero PGO and zero LTO.)*

### Phase 5 — Zero-PGO, Identical-Compiler Hot-Codec Assembly Proof (`deckard-9.1-p5`, H.264 & HEVC)

To separate **pure algorithmic & hand-written SIMD gains** from compiler/PGO tuning, every kernel below is measured with **ZERO PGO** on **identical Linux x86_64 GCC (`ubuntu-24.04` CI, Intel Xeon 6975P-C Granite Rapids)** using **upstream FFmpeg's own unmodified `tests/checkasm/checkasm --bench`** — directly beating FFmpeg 9.1's hand-written x264/FFmpeg SSSE3, SSE2, AVX, and MMXEXT assembly (all **67 shipped H.264 AVX2 functions** strictly faster; 3 slower/flat experiments were empirically caught and pruned — see [`RESEARCH.md`](RESEARCH.md)):

| Unmodified Upstream `checkasm --bench` Kernel | Upstream Hand-Tuned ASM | `deckard-9.1-p5` AVX2 | Speedup vs Upstream ASM | vs C |
|---|---:|---:|---:|---:|
| **H.264 10-bit** `put_h264_qpel_16_mc20_10` (H) | `144.3` (SSSE3) | **`59.3`** | **`2.43x`** | `7.42x` |
| **H.264 10-bit** `put_h264_qpel_16_mc10_10` (H+L2) | `154.6` (SSSE3) | **`65.6`** | **`2.36x`** | `7.21x` |
| **H.264 10-bit** `put_h264_qpel_16_mc02_10` (V) | `109.2` (SSE2) | **`48.3`** | **`2.26x`** | `13.11x` |
| **H.264 10-bit** `put_h264_qpel_16_mc11_10` / `mc22_10` | `245.1` / `314.7` (SSE2) | **`112.9`** / **`149.5`** | **`2.17x`** / **`2.11x`** | `9.79x` / `5.15x` |
| **H.264 8-bit** `idct8_dc_add_8bpp` (8×8 DC, kills 1997 MMX) | `10.2` (MMXEXT) | **`5.0`** | **`2.04x`** | `11.25x` |
| **H.264 8-bit** `put_h264_qpel_16_mc22_8` (2D HV) | `241.6` (SSSE3) / `189.7` (SSE2) | **`121.3`** | **`1.99x`** vs SSSE3 (**`1.56x`** vs SSE2) | `9.19x` |
| **H.264 8-bit** `put_h264_qpel_16_mc01_8` / `mc02_8` (V) | `93.7` / `84.7` (SSE2) | **`49.7`** / **`45.3`** | **`1.89x`** / **`1.87x`** | `13.01x` / `13.60x` |
| **H.264 8-bit** `put_h264_qpel_16_mc21_8` / `mc12_8` | `384.4` / `260.8` (SSSE3) | **`208.1`** / **`141.8`** | **`1.85x`** / **`1.84x`** | `8.22x` / `12.23x` |
| **H.264 8-bit** `put_h264_qpel_16_mc11_8` / `mc20_8` / `mc10_8` | `229.7` / `143.1` / `142.9` (SSSE3) | **`130.5`** / **`82.3`** / **`82.7`** | **`1.76x`** / **`1.74x`** / **`1.73x`** | `9.38x` / `7.03x` / `7.47x` |
| **H.264 10-bit** `v_loop_filter_luma_10bpp` (Deblock V) | `34.2` (AVX) | **`24.2`** | **`1.41x`** | `4.82x` |
| **H.264 8-bit** `put_h264_qpel_8_mc01_8` (fused XMM V+L2) | `26.0` (SSE2) | **`22.7`** | **`1.15x`** | `7.31x` |
| **H.264 10-bit** `idct8_add_10bpp` (8×8 IDCT) | `67.2` (AVX) | **`63.1`** | **`1.07x`** | `2.84x` |
| **HEVC 10-bit** `hevc_idct_16x16_10` / `32x32_10` (`col_limit`) | `443.3` / `2245.9` (AVX) | **`223.2`** / **`1196.5`** | **`1.99x`** / **`1.88x`** | `13.62x` / `17.67x` |

**Zero-PGO, Identical-Binary End-to-End Real 4K H.264 8-bit (`-threads 1`, `-cpuflags -avx2` vs AVX2):**
- **Linux x86_64 GCC (Intel Xeon 6975P-C, zero PGO):** Public Jellyfin 4K60 H.264 (`jf_4k_avc_40m.mp4`, SHA-256 `247511299989ae9d`): `3.017s` -> **`2.954s` (`+2.1%`)**, bit-exact SHA-256 (`7c7751874c9befad`).
- **Windows x64 MSVC (Intel Core i7-7800X, zero PGO):** Real 4K 100 Mbps H.264 camera master: `24.000s` (`12.50 cpu-fps`) -> **`22.422s` (`13.38 cpu-fps`, `+7.0%`)**, bit-exact SHA-256 (`EC8E0BEC81A53A8B == BtbN == Stock == Deckard`).

### Multi-Architecture Verification Matrix (Community Replications Welcome!)

| CPU / Microarchitecture | OS & Compiler (Build Mode) | Verified Highlights (Bit-Exact Parity) |
|---|---|---|
| **AMD EPYC 9V45** (Zen 5, full AVX-512) | Ubuntu 24.04, GCC (zero PGO, CI) | **Same-ISA:** `vf_gblur` **`16.07x`** AVX2 / **`6.09x`** AVX-512, VP9 `32x32_sub2` **`3.68x`**, HEVC/VVC SAO **`3.54x–3.62x`**, `vf_blend` **`2.95x`**, VVC SAD **`2.31x`**, `sw_ops` FH **`1.76x`**, `bitpacked` **`1.67x`**, `v210enc` **`1.58x`**, VVC BDOF **`1.32x`**, 4K HEVC 8b/HDR10 1T **`+4.04%`/`+2.37%`** |
| **AMD EPYC 9V74** (Zen 4) | Ubuntu 24.04, GCC (zero PGO, CI) | **Same-ISA:** `vf_gblur` **`9.67x`**, VP9 `32x32_sub2` **`4.00x`**, HEVC/VVC SAO **`3.58x–3.61x`**, VVC SAD **`2.17x`**, `bitpacked` **`1.92x`**, `sw_ops` FH **`1.71x`**, `v210enc` **`1.44x`**, VVC DMVR **`1.33x`**, VVC BDOF **`1.32x`**, 4K HEVC HDR10/8b 1T **`+6.81%`/`+1.28%`** |
| **Intel Xeon 6975P-C** (Granite Rapids) | Ubuntu 24.04, GCC (zero PGO, CI) | **`libdav1d 1.5.5` (`7,836/7,836` PASS):** `resize_8bpc` **`4.83x`**, `lf_mask` **`4.17x`**, `resize_16bpc` **`2.84x`**, `filmgrain` 32/32 **`1.27x–2.21x`**, `cdef16` **`1.12x`**, `load_tmvs` **`1.34x`** vs SSE4; **FFmpeg Same-ISA:** SAO **`3.75x`**, VVC DMVR **`1.56x`**, `sw_ops` FH **`1.46x`**, VVC BDOF **`1.37x`**, `v210enc` **`1.23x`**, 4K HEVC HDR10/8b 1T **`+1.92%`/`+1.32%`** |
| **Intel Xeon Platinum 8573C** (Emerald Rapids) | Ubuntu 24.04, GCC (zero PGO, CI) | **Same-ISA:** `vf_gblur` **`4.35x`**, SAO **`3.81x`**, VP9 `32x32_sub2` **`3.36x`**, VVC SAD **`2.33x`**, `vf_blend` **`2.20x`**, VVC Planar **`2.19x`**, `sw_ops` FH **`1.52x`**, VVC DMVR **`1.40x`**, VVC BDOF **`1.36x`**, 4K HEVC HDR10/8b 1T **`+2.69%`/`+0.92%`** |
| **AMD EPYC 7763** (Zen 3) | Ubuntu 24.04, GCC (zero PGO, CI) | **Same-ISA:** HEVC/VVC SAO **`3.46x–3.47x`**, 2024 VVC ALF **`1.24x–1.31x`**, HEVC MC **`1.48x–1.76x`**, VP9 MC **`1.12x–1.17x`**, 4K HEVC HDR10/8b 1T **`+3.02%`/`+2.45%`**; plus H.264 10b QPel16 **`2.53x–3.28x`**, 4K H.264 1T **`+1.09%`** |
| **Intel Core i7-7800X** (Skylake-X) | Windows 10 x64, MSVC (zero PGO & PGO) | **`libdav1d 1.5.5`:** `resize_8bpc` **`3.75x`**, `load_tmvs` **`2.67x`** vs SSE4, 4K 10-bit HDR AV1 6T **`+5.77%`** (`62.68 fps`); **FFmpeg Same-ISA:** `vf_gblur` **`5.40x`**, VP9 **`3.97x`**, SAO **`3.78x`**, `bitpacked` **`2.60x`**, `sw_ops` FH **`2.33x`**, VVC DMVR **`1.57x`**, VVC BDOF **`1.55x`**, `v210enc` **`1.37x`**; 4K H.264 open **`33.5x`**, 4K10 Lanczos **`5.45x`**, 8K ProRes **`+62.1%`** |
| **Apple M1** (ARM64) | macOS 15, Apple Clang (zero PGO, CI) | **Same-ISA NEON-vs-NEON (3/3 runs):** FFmpeg VVC ALF Chroma **`2.60x`** / Luma **`1.82x`**, `vf_nlmeans` **`2.24x`**, SAO **`1.97x`**; **`libdav1d 1.5.5`** Wiener 10/12-bit **`1.12x–1.35x`** (4/4) & Paeth **`1.41x`**; plus ProRes 10/12-bit NEON **`3.67x`/`2.78x`** vs C |
| **Intel Raptor/Arrow Lake · Apple M2/M3/M4** | *Open for independent verification!* | [Submit your 1-command replication via GitHub Issue ->](https://github.com/timsoret/deckard-ffmpeg/issues/new?template=benchmark-replication.yml) |

### Phase 4 Cross-Platform & Codec Highlights (`deckard-9.1-p4`, Verified Real Footage & CI `checkasm`)

All Phase 4 commits (`674eccb29f` -> `cc960e6463`) are verified **3/3 GREEN in CI** across Windows x64, Linux x86_64, and real Apple Silicon (`macos-15` M1) with **bit-exact FNV-64 / SHA-256 parity**:

| Platform / Real-Footage Target | Metric | Baseline | `deckard-9.1-p4` | Proved Gain |
|---|---|---:|---:|---:|
| **Apple Silicon (`macos-15` M1)** `prores_idct_put_10_neon` | `checkasm --bench` | `104.9 ns` (C) | **`28.1 ns`** (NEON) | **`3.67x`** |
| **Apple Silicon (`macos-15` M1)** `prores_idct_put_12_neon` | `checkasm --bench` | `88.0 ns` (C) | **`31.7 ns`** (`29.9 ns` run 2) | **`2.78x`** |
| **Apple Silicon (`macos-15` M1)** `P010LE`/`P012LE`/`P016LE` | `swscale` NEON `LD2` | Pure C | **3/3 SHA-256 exact** | 16 px/iter NEON |
| **x86_64 AVX2** `hevc_idct_16x16_10` (`col_limit`) | `checkasm --bench` | `373.2` AVX (`3576.6` C) | **`219.9`** (AVX2) | **`1.70x`** vs AVX (**`16.21x`** vs C) |
| **x86_64 AVX2** `hevc_idct_32x32_10` (`col_limit`) | `checkasm --bench` | `2052.4` AVX (`25595.6` C) | **`1241.2`** (AVX2) | **`1.65x`** vs AVX (**`20.55x`** vs C) |
| **4K DNxHR HQX 10-bit** (`real_4k_dnxhr_hqx10.mov`) | MT / 1T CPU-fps | `170.7` / `19.1` (BtbN) | **`265.9`** / **`21.5`** | **`+55.7%`** MT / **`+12.6%`** 1T |
| **4K DNxHR 4:4:4 10-bit** (`real_4k_dnxhr_444_10.mov`) | MT / 1T CPU-fps | `130.0` / `11.9` (BtbN) | **`176.3`** / **`14.2`** | **`+35.6%`** MT / **`+19.4%`** 1T |
| **1080p60 VP9 WebM** (*Big Buck Bunny* 10m34s) | 1T CPU-fps / MT SW / Open | `186.4` / `1548.5` / `3.21 ms` | **`200.0`** / **`1773.5`** / **`1.29 ms`** | **`+7.3%`** 1T / **`+14.5%`** MT / **`2.49x`** Open |
| **4K60 / 8K60 HEVC 10-bit HDR10 SW** | 1T CPU-fps vs `p3` | `14.6` / `3.9 cpu-fps` | **`15.1`** / **`4.0 cpu-fps`** | **`+3.3%`** / **`+1.7%`** over `p3` |
| **MSVC PGO VP9 Stack-Overflow Fix (`cc960e6463`)** | `inter_pred_8bpp` stack / size | `1.01 MB` stack overflow | **`0` crash, `-294 KB`** | Total 6-DLLs **`10.11 MiB`** (`-12.5%`) |

### Official FFmpeg `checkasm`, Binary Footprint & Security Hygiene

| Gate | Official BtbN / Stock 9.1 | `deckard-9.1-p4` |
|---|---|---|
| Cross-Platform CI (`Windows x64`, `Linux x86_64`, `macOS Apple Silicon M1`) | Baseline | **3 / 3 GREEN** (full `checkasm` + 40-case `swscale` parity) |
| Upstream FFmpeg `checkasm` (x86_64 AVX2 + ARM64 NEON) | Baseline | **`100%` PASS** (`hevc_idct_32x32_10_avx2` **`20.55x`** vs C; `prores_idct_put_10_neon` **`3.67x`** vs C on M1) |
| `checkasm --bench` (`yuv2yuvX_8_4_0_512_accurate` / `yuv2nv12cX_4_512`) | `559.7 cyc` AVX / Corrupt NV12 | **`329.7 cyc`** (**`18.02x`** vs C) / **`1,028.1 cyc`** (**`15.49x`** vs C) |
| Total 6-DLL Footprint (`avcodec`/`avformat`/`avutil`/`swscale`/`swresample`/`avfilter`) | `11.55 MiB` (`12,102,144 B` MSVC) | **`10.11 MiB`** (`10,599,424 B`, **`-12.5%`** vs Stock MSVC; `~8.8x` smaller than BtbN) |
| Decoded Pixel Parity (FNV-64 across all public + cinema clips) | Baseline | **`100%` EXACT match** (`BtbN == Stock == Deckard`) |
| End-to-End 4K `ffmpeg` Scale SHA-256 (`-cpuflags 0` pure C vs full AVX2/NEON) | x86 NV12 **FAIL** | **x86 `5/5` + ARM64 `3/3` exact match** |
| `libswscale` 40-Case Parity + Canary Row-Overrun Suite (incl. 4K -> 1080p NV12) | `29 / 40` (**`11` FAIL**, `290,059` UV diffs, `151` OOB) | **`40 / 40` PASS** (`0` diffs, `0` OOB) |
| Local Path & `.pdb` String Leaks / Deterministic PE (`/Brepro`) | `228` leaks / `False` | **`0` leaks** / **`True`** (`10/10` binaries, zero `pgort` dep) |

---

## Reproduce on Your Own Machine with the Exact Same Public Real Footage (No Synthetic Files)

**Windows x64:** Download the prebuilt Win64 LGPL `.zip` from [Releases](https://github.com/timsoret/deckard-ffmpeg/releases/tag/deckard-9.1-p8) (or build from source below) and run:

```powershell
# Auto-downloads official BtbN FFmpeg 9.1 (GCC) + SHA-256-verified real 1080p/4K public corpus
# (repo.jellyfin.org/test-videos + fate-suite.ffmpeg.org), runs 40-case swscale parity/canary +
# 9 4K swscale benchmarks + real-footage open/seek/scrub/decode & 3-way FNV-64 hash parity:
powershell -NoProfile -ExecutionPolicy Bypass -File bench\run_public_bench.ps1 -DeckardBin .\bin -DownloadBtbN

# Full multi-resolution corpus including native 8K60 AV1 HDR10, 8K60 HEVC HDR10,
# real-source 8K ProRes 422 HQ & 4444 12-bit, and 1080p60 VP9 WebM (Big Buck Bunny):
powershell -NoProfile -ExecutionPolicy Bypass -File bench\run_public_bench.ps1 -DeckardBin .\bin -DownloadBtbN -Include8K
```

**Linux / macOS:** Build with standard `./configure && make -j$(nproc) ffmpeg tests/checkasm/checkasm` and run:

```bash
# Default real 1080p/4K corpus + real-frame 4K HDR10 swscale parity & timing (set INCLUDE_8K=1 for 8K):
bash bench/run_public_bench.sh ./build
```

---

## Evaluating `deckard-ffmpeg` in Professional Applications

`deckard-ffmpeg` is **strictly LGPL-2.1+** (`--disable-gpl`), preserves **100% drop-in ABI compatibility** with upstream FFmpeg `9.1` (`avcodec-63`, `avformat-63`, `avutil-61`, `swscale-10`, `swresample-7`, `avfilter-12`), and uses **runtime CPUID dispatch only** (zero `/arch:AVX2` or `-mavx2` build flags).

Media players, NLEs, broadcast pipelines, and transcoders (**mpv**, **VLC**, **OBS Studio**, **Jellyfin**, **Blender VSE**, **Kdenlive**, **Shotcut**, **HandBrake**) can evaluate `deckard-ffmpeg` directly:
- **Linux / macOS:** Build `deckard/9.1` with your standard upstream `./configure` flags — all portable C demux/threading/VP9/HEVC improvements and x86_64 AVX2 / ARM64 NEON SIMD activate automatically via runtime CPUID.
- **Windows x64:** Drop the 6 LGPL DLLs from [Releases](https://github.com/timsoret/deckard-ffmpeg/releases/tag/deckard-9.1-p9.1) beside any FFmpeg 9.1-linked binary (standalone Win64 releases include native LGPL `h264_nvenc`/`hevc_nvenc`/`av1_nvenc`, NVDEC/CUVID, and all 11 open-source `*_cuda` filters compiled via `--enable-cuda-llvm`), or build with your own codec matrix via `scripts/build_win64_msvc.ps1`.
- **Upstreaming:** Prefer cherry-picking individual fixes into upstream FFmpeg? See [`patches/upstream/UPSTREAMING.md`](patches/upstream/UPSTREAMING.md) for our **27 standalone, `checkasm`-verified FFmpeg patches** and [`patches/dav1d/README.md`](patches/dav1d/README.md) for our **9 standalone BSD-2-Clause `libdav1d` patches**.

## Building & Staying Synced with Upstream

```powershell
# Reproducible minimal LGPL-2.1+ Windows x64 LTO build (fetches pinned dav1d + applies patches/dav1d + zlib-ng)
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\build_win64_msvc.ps1 -Jobs 6

# Standalone CLI LGPL-2.1+ build with native NVENC + CUVID + CUDA-LLVM filters (requires MSYS2 Clang with NVPTX target)
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\build_win64_msvc.ps1 -EnableNvidiaCuda -Jobs 6

# Optional 2-step PGO build (defaults to /USEPROFILE:PGD=...,AGGRESSIVE on PgoUse)
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\build_win64_msvc.ps1 -PgoMode PgoGen -OutSubdir pgo-gen -Jobs 6
# ... train with bench_ffmpeg / ffmpeg / ffprobe & merge *.pgc via pgomgr ...
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\build_win64_msvc.ps1 -PgoMode PgoUse -Jobs 6
```

Every upstream FFmpeg release branch gets a matching `deckard/<version>` branch (`deckard/9.1`, `deckard/9.2`, `deckard/10.0`, ...) merged cleanly from `upstream/release/<version>`. See [`DECKARD.md`](DECKARD.md) for the complete patch breakdown, LGPL-2.1+ relinking details, and third-party notices, and [`bench/README.md`](bench/README.md) to reproduce every number above.

*FFmpeg is a trademark of Fabrice Bellard, originator of the FFmpeg project. `deckard-ffmpeg` is an independent, unofficial open-source fork and is not affiliated with or endorsed by the FFmpeg project.*

---

# FFmpeg README

FFmpeg is a collection of libraries and tools to process multimedia content
such as audio, video, subtitles and related metadata.

## Libraries

* `libavcodec` provides implementation of a wider range of codecs.
* `libavformat` implements streaming protocols, container formats and basic I/O access.
* `libavutil` includes hashers, decompressors and miscellaneous utility functions.
* `libavfilter` provides means to alter decoded audio and video through a directed graph of connected filters.
* `libavdevice` provides an abstraction to access capture and playback devices.
* `libswresample` implements audio mixing and resampling routines.
* `libswscale` implements color conversion and scaling routines.

## Tools

* [ffmpeg](https://ffmpeg.org/ffmpeg.html) is a command line toolbox to
  manipulate, convert and stream multimedia content.
* [ffplay](https://ffmpeg.org/ffplay.html) is a minimalistic multimedia player.
* [ffprobe](https://ffmpeg.org/ffprobe.html) is a simple analysis tool to inspect
  multimedia content.
* Additional small tools such as `aviocat`, `ismindex` and `qt-faststart`.

## Documentation

The offline documentation is available in the **doc/** directory.

The online documentation is available in the main [website](https://ffmpeg.org)
and in the [wiki](https://trac.ffmpeg.org).

### Examples

Coding examples are available in the **doc/examples** directory.

## License

FFmpeg codebase is mainly LGPL-licensed with optional components licensed under
GPL. Please refer to the LICENSE file for detailed information.

## Contributing

Patches should be submitted to [Forgejo](https://code.ffmpeg.org/FFmpeg/FFmpeg/pulls) or the [ffmpeg-devel mailing list](https://lists.ffmpeg.org/mailman3/lists/ffmpeg-devel.ffmpeg.org/) using `git format-patch` or `git send-email`. Github pull requests should be avoided because they are not part of our review process and **will be ignored**.

See [https://ffmpeg.org/developer.html](https://ffmpeg.org/developer.html) for more information.
