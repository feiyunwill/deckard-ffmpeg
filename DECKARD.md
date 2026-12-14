# deckard-ffmpeg

Performance-optimized, strictly **LGPL-2.1+** fork of [FFmpeg](https://ffmpeg.org/), maintained for [Deckard Player](https://deckardplayer.com/ffmpeg/) and published openly for the community.

- **Web & Interactive Benchmarks:** https://deckardplayer.com/ffmpeg/
- **Upstream Base:** `release/9.1` (`0cad0744d7`)
- **Active Branch:** `deckard/9.1`
- **Latest Release Tag:** [`deckard-9.1-p2.1`](https://github.com/timsoret/deckard-ffmpeg/releases/tag/deckard-9.1-p2.1) (previous: [`deckard-9.1-p2`](https://github.com/timsoret/deckard-ffmpeg/releases/tag/deckard-9.1-p2), [`deckard-9.1-p1`](https://github.com/timsoret/deckard-ffmpeg/releases/tag/deckard-9.1-p1))
- **Clean Diff vs Upstream:** [`compare/release/9.1...deckard/9.1`](https://github.com/timsoret/deckard-ffmpeg/compare/release/9.1...deckard/9.1)
- **Standalone Benchmarks & Parity Suite:** [`bench/README.md`](bench/README.md)

---

## License & Corresponding Source (LGPL v2.1+)

This repository contains the customized FFmpeg source code (`deckard-ffmpeg`, branch `deckard/9.1`) dynamically linked by Deckard Player, configured with `--disable-gpl` and distributed under the **GNU Lesser General Public License, Version 2.1 or later** ([`COPYING.LGPLv2.1`](COPYING.LGPLv2.1)).

- **Upstream Base:** `release/9.1` (`0cad0744d7`)
- **Release Tag:** `deckard-9.1-p2.1`
- **Statically Linked Third-Party Dependencies:**
  - `dav1d` (commit `12da134`, BSD-2-Clause): https://code.videolan.org/videolan/dav1d — built with optional BSD-2-Clause patch [`patches/dav1d/0001-packed-2d-scan-descriptors.patch`](patches/dav1d/0001-packed-2d-scan-descriptors.patch) (applied automatically by `scripts/build_win64_msvc.ps1`)
  - `zlib-ng` (`2.3.3`, zlib License): https://github.com/zlib-ng/zlib-ng
- **Reproducing & Relinking:** Build compatible Windows x64 LGPL DLLs directly from this repository using [`scripts/build_win64_msvc.ps1`](scripts/build_win64_msvc.ps1) (or with the exact `./configure` flags reported by `ffmpeg.exe -buildconf`). Recipients may replace the Deckard Player FFmpeg `.dll` binaries (`avcodec-63.dll`, `avformat-63.dll`, `avutil-61.dll`, `swscale-10.dll`, `swresample-7.dll`, `avfilter-12.dll`) with modified LGPL builds for their own use.

---

## Complete Patch Stack (`release/9.1` -> `deckard-9.1-p2.1`)

All modifications are isolated as clean, atomic, upstreamable commits with zero public ABI breaks, zero GPL code, and runtime CPUID dispatch (zero global `/arch:AVX2`):

### Phase 1 (`deckard-9.1-p1`)
1. **`d637ff34b4` — `build: support --enable-lto (/GL + /LTCG) cleanly under MSVC toolchain`:** Enables whole-program LTCG under MSVC (`cl.exe` / `link.exe`) and adds minimal LGPL dead-code guards, paired with `dav1d` (`12da134`), `zlib-ng` (`2.3.3`), `/Brepro`, `/pathmap`, and runtime CPUID dispatch.
2. **`84b17cd338` — `avcodec/libdav1d: support dynamic skip_frame via OBU header filtering`:** Honors per-seek `AVCodecContext.skip_frame` (`AVDISCARD_NONREF..ALL`) after `libdav1d_init()` by tracking the active `Dav1dSequenceHeader` and parsing OBU uncompressed headers (`refresh_frame_flags`), reducing decoded frames per ~6.8 s long-GOP 4K AV1 exact seek from `164` to `6` while preserving 100% bit-exact reference slots.
3. **`f22117c895` — `avcodec/avformat: slash cold open, find_stream_info, and first-seek Cues latency`:** Adds `FF_CODEC_CAP_SKIP_FRAME_FILL_PARAM` to `h264dec`, skips `first_dts` probe wait on pre-indexed exact-BPS PCM streams, bulk-buffers MP4 index box reads (`stco`/`co64`/`stsc`/`stts`/`ctts`) + 32-bit `stsz` direct byteswap, adds O(1) sorted append in `ff_add_index_entry`, and adds a bounded direct EBML `Cues` scanner in `matroskadec.c`.
4. **`303a126591` — `avcodec/h264dec,dxva2,hwcontext_d3d11va: cut seek flush churn and E_PENDING stalls`:** Preserves `h264dec` context/tables/pools across `avcodec_flush_buffers` when geometry is unchanged, skips unused software MB/ER/refstruct setup under active hwaccel, replaces coarse Win32 `av_usleep(2000)` (~15.6 ms quantum) on `DecoderBeginFrame` `E_PENDING` with a high-resolution waitable timer, and fixes a `device_hwctx->unlock` leak on staging texture failure.
5. **`52bdfa8848` — `avutil/slicethread,avcodec/prores: guided batch dispatch, register AC decode, and AVX2 dual-block 10-bit IDCT`:** Separates hot atomics across 64-byte cache lines with two-phase batched dispatch in `libavutil/slicethread.c`, adds runtime-dispatched `ff_prores_idct_put2_10_avx2` processing two 8x8 10-bit blocks across 256-bit YMM registers, replaces per-block clear loops with `memset`, and caches AC bitstream state in local registers.

### Phase 2 (`deckard-9.1-p2` -> `deckard-9.1-p2.1`)
6. **`f9b7490dfe` — `avutil/buffer,hwcontext: use FIFO rotation for hardware frame pools`:** Rotates hardware buffer pool allocations in FIFO order instead of LIFO, preventing GPU fence stalls from immediately recycling the most recently submitted D3D11VA surface.
7. **`a952cb8454` — `avformat/mov: eliminate per-sample reallocs, trace calls, and double-buffering in index build`:** Pre-sizes `st->index_entries` and eliminates per-sample heap reallocations, redundant temporary copy buffers, and per-entry trace overhead when opening large MP4/MOV containers (181k+ samples).
8. **`37f46e0693` — `avformat/avio,utils: reuse pooled buffers for large heap-backed packet reads`:** Adds a lightweight reusable buffer pool for large heap-backed packet allocations (such as multi-megabyte 8K ProRes frames), cutting `VirtualAlloc`/page-fault churn during high-bitrate sequential decode and scrubbing.
9. **`0715a74f69` — `avcodec/prores: dual-block 12-bit AVX2 IDCT, fused AC LUTs, and BMI2 dual-stream AC decoder`:** Adds runtime-dispatched `ff_prores_idct_put2_12_avx2` for 12-bit ProRes 4444/4444 XQ, replaces branchy Rice/Exp-Golomb tables with fused AC LUTs, and introduces a runtime-dispatched BMI2 dual-stream AC entropy decoder (`proresdec.c`).
10. **`47f6338d59` — `avcodec/libdav1d: avoid triggering dav1d drain on skipped packets and preserve TU metadata`:** Fixes an interaction where skipping a non-reference packet still invoked `dav1d_get_picture()` without feeding new data, triggering `dav1d`'s internal drain on every skipped frame, and preserves temporal-unit metadata across skipped packets.
11. **`2464f2209a` — `patches/dav1d: precompute packed 16-bit 2D coefficient scan descriptors`:** Adds a clean BSD-2-Clause patch for `dav1d` that packs 2D transform coefficient scan coordinates into compact 16-bit lookup descriptors for faster entropy decoding.
12. **`16040e01ca` — `swscale/x86: fix AVX2 nv12cX dither/overrun and add AVX2 10-bit RGB/P010LE kernels`:** Fixes an upstream FFmpeg 9.1 bug in `ff_yuv2nv{12,21}cX_avx2` (interleaved UV dither mismatch under `SWS_BITEXACT` and up to 14-byte row overrun on non-mod-8 chroma widths) and adds runtime-dispatched AVX2 10/12-bit `yuv2rgb` (full-chroma & half-chroma) and `P010LE` conversion kernels.
13. **`e91531d5e4` — `avcodec/dxva2,avformat/utils: adaptive E_PENDING backoff and lazy packet pool arming`:** Yields via `SwitchToThread()` on the first 4 D3D11VA `E_PENDING` retries before stepping up to 150 us and 500 us high-resolution timers (eliminating 500 us timer oversleep when NVDEC is microseconds from completing), and defers `AVBufferPool` creation in `append_packet_chunked()` until the 2nd large packet so 1-packet open/probe calls pay zero pool setup overhead.
14. **`c4dba9375d` — `swscale/x86: 16-wide full-YMM AVX2 yuv2nv{12,21}cX with zero lane crossings`:** Upgrades `ff_yuv2nv{12,21}cX_avx2` to 16-wide full-YMM loads (32 interleaved UV bytes per iteration) with paired-lane dither broadcast, in-lane `pmaddwd` odd-tap handling, and exact `packssdw`+`packuswb` `[0..255]` saturation — beating stock FFmpeg 9.1 while remaining 100% bit-exact and OOB-free.
15. **`c1a3df193e` — `bench: synchronize D3D11VA target frame to eliminate async GPU queue aliasing`:** Synchronizes the reached target `AV_PIX_FMT_D3D11` frame via a 16x16 staging readback (with `--no-gpu-sync` opt-out) so D3D11VA seek/scrub metrics reflect true display-ready hardware completion rather than async CPU submission queue depth.

### Build & Profile-Guided Optimization (`scripts/build_win64_msvc.ps1`)
- Per-DLL `/GENPROFILE:PGD=...` -> multi-workload training -> `/USEPROFILE:PGD=...,AGGRESSIVE`.
- Using `,AGGRESSIVE` is critical for large multi-codec DLLs like `avcodec-63.dll`: under default `/USEPROFILE`, MSVC's speed budget compiled only 0.73% of `avcodec` functions for speed and downgraded the rest to `/Os`. `,AGGRESSIVE` expands speed optimization across ~49% of `avcodec` functions, eliminating regressions while still shrinking the 6-DLL footprint by `-8.0%` vs stock FFmpeg 9.1.

---

## Verified Phase 2.1 Benchmarks (Paired Interleaved 5-Run Medians, Windows x64 — Zero Regressions)

Hardware: **Intel Core i7-7800X (6C/12T @ 3.5 GHz), NVIDIA GTX 1070 (D3D11VA), Windows 11 x64**.  
Baseline: **Stock MSVC `-O2` FFmpeg `release/9.1` (`0cad0744d7`) + `dav1d 1.5.5` + `zlib 1.3.1`**.

### Cinema Playback, Cold Open, Scrubbing, AV1 & ProRes

| Clip Profile | Metric | Stock FFmpeg 9.1 | `deckard-9.1-p2.1` (PGO) | Improvement |
|---|---|---:|---:|---:|
| 4K H.264 MP4 (199 MB, D3D11VA) | `OPEN+FSI` / `KF` / `EXACT` / `BACK` | `103.27` / `17.93` / `42.25` / `78.80 ms` | **`2.88`** / **`14.40`** / **`40.67`** / **`76.47 ms`** | **`35.9x`** / **`-19.7%`** / **`-3.7%`** / **`-3.0%`** |
| 60.8 GB 4K HEVC 10-bit HDR MKV (D3D11VA) | `OPEN+FSI` / `KF` / `BACK` / `SEQ` | `7.02` / `14.07` / `79.76 ms` / `155.8 fps` | **`4.93`** / **`13.41`** / **`79.65 ms`** / **`155.7 fps`** | **`1.42x`** / **`-4.7%`** / parity / parity |
| 26.4 GB 2K H.264 MP4 (181k index entries) | `OPEN+FSI` / `KF` / `EXACT` / `BACK` | `53.72` / `4.18` / `17.60` / `22.31 ms` | **`18.71`** / **`2.94`** / **`15.98`** / **`20.80 ms`** | **`2.87x`** / **`-29.7%`** / **`-9.2%`** / **`-6.8%`** |
| 13.9 GB 1080p H.264 MKV (D3D11VA) | `OPEN+FSI` / `KF` / `EXACT` / `SEQ` | `17.19` / `3.58` / `10.66 ms` / `534.7 fps` | **`2.46`** / **`2.62`** / **`10.36 ms`** / **`551.4 fps`** | **`6.99x`** / **`-26.8%`** / **`-2.8%`** / **`+3.1%`** |
| 10.3 GB 4K H.264 Long-GOP MKV (~6.7 s GOP) | `OPEN+FSI` / `KF` / `EXACT` / `BACK` | `10.41` / `6.96` / `453.86` / `166.59 ms` | **`1.02`** / **`4.89`** / **`450.24`** / **`163.76 ms`** | **`10.2x`** / **`-29.7%`** / **`-0.8%`** / **`-1.7%`** |
| 15.5 GB 4K 10-bit AV1 HDR MKV (~6.8 s GOP, SW) | `EXACT_SEEK` (med / p95) | `1270.54` / `2885.52 ms` | **`675.83`** / **`1295.83 ms`** | **`1.88x`** / **`2.23x`** |
| 15.5 GB 4K 10-bit AV1 HDR MKV (~6.8 s GOP, SW) | `BACK_SCRUB` (med / p95) / `KF` | `1021.07` / `3185.38` / `31.48 ms` | **`541.85`** / **`1487.26`** / **`21.49 ms`** | **`1.88x`** / **`2.14x`** / **`-31.7%`** |
| 1080p ProRes 422 HQ MOV (4.1 GB) | `SEQ` / `KF` / `EXACT` / `BACK` | `1505.57 fps` / `1.87` / `3.78` / `2.08 ms` | **`1929.40 fps`** / **`1.08`** / **`2.42`** / **`1.20 ms`** | **`+28.2%`** / **`-42.2%`** / **`-36.0%`** / **`-42.3%`** |
| 4K ProRes 422 HQ MOV (3840x2160) | `SEQ` / `KF` / `EXACT` / `BACK` | `237.59 fps` / `4.14` / `7.84` / `4.37 ms` | **`324.39 fps`** / **`2.61`** / **`5.17`** / **`2.71 ms`** | **`+36.5%`** / **`-37.0%`** / **`-34.1%`** / **`-38.0%`** |
| 8K ProRes 422 HQ MOV (7680x4320) | `SEQ` / `KF` / `EXACT` / `BACK` | `60.95 fps` / `16.18` / `32.35` / `15.73 ms` | **`92.07 fps`** / **`10.06`** / **`20.91`** / **`10.29 ms`** | **`+51.1%`** / **`-37.8%`** / **`-35.4%`** / **`-34.6%`** |
| 8K ProRes 4444 12-bit MOV (7680x4320) | `SEQ` / `KF` / `EXACT` / `BACK` | `35.35 fps` / `27.88` / `28.02` / `27.27 ms` | **`54.01 fps`** / **`17.87`** / **`19.24`** / **`18.08 ms`** | **`+52.8%`** *(3.28x vs 8.1)* / **`-35.9%`** / **`-31.3%`** / **`-33.7%`** |

### 4K 10/12-bit `libswscale` Single-Threaded Benchmarks (9/9 Faster)

| Conversion Path (`bench_swscale.exe`) | Stock FFmpeg 9.1 | `deckard-9.1-p2.1` | Speedup |
|---|---:|---:|---:|
| `1080p YUV420P10LE -> 4K BGRA` (full-chroma bilinear, `_full_2`) | `53.88 ms` (`18.6 fps`) | **`10.81 ms`** (`92.5 fps`) | **`4.98x`** |
| `4K YUV420P10LE -> 4K BGRA` (full-chroma bilinear, `_full_1`) | `59.59 ms` (`16.8 fps`) | **`15.01 ms`** (`66.6 fps`) | **`3.97x`** |
| `4K YUV420P10LE -> 1080p BGRA` (full-chroma bicubic, `_full_X`) | `28.80 ms` (`34.7 fps`) | **`7.77 ms`** (`128.6 fps`) | **`3.70x`** |
| `4K YUV420P10LE -> 1080p BGRA` (full-chroma Lanczos, `_full_X`) | `37.17 ms` (`26.9 fps`) | **`10.20 ms`** (`98.0 fps`) | **`3.64x`** |
| `4K YUV444P12LE -> 1080p BGRA` (full-chroma bicubic, `_full_X`) | `41.86 ms` (`23.9 fps`) | **`13.66 ms`** (`73.2 fps`) | **`3.06x`** |
| `4K YUV422P10LE -> 1080p P010LE` (bicubic) | `27.68 ms` (`36.1 fps`) | **`9.41 ms`** (`106.2 fps`) | **`2.94x`** |
| `4K YUV420P10LE -> 4K P010LE` (unscaled) | `7.97 ms` (`125.4 fps`) | **`3.37 ms`** (`297.0 fps`) | **`2.37x`** |
| `4K YUV420P10LE -> 1080p BGRA` (half-chroma bicubic, `yuv2rgbx32_X`) | `16.73 ms` (`59.8 fps`) | **`8.53 ms`** (`117.3 fps`) | **`1.96x`** |
| `4K YUV420P10LE -> 1080p NV12` (bilinear, 16-wide AVX2) | `5.45 ms` *(corrupt + OOB)* | **`5.02 ms`** (`199.4 fps`, `0` diffs, `0` OOB) | **`1.09x` + Fixed** |

### Binary Footprint, Parity & PE Hardening

- **Total 6-DLL Footprint (`avcodec`, `avformat`, `avutil`, `swscale`, `swresample`, `avfilter`):** **`10.61 MiB` (`11,128,832 B`)** vs Stock FFmpeg 9.1 `11.54 MiB` (`12,102,144 B`) — **`-8.0%` (`-0.93 MiB`)**, even with 20+ new AVX2/BMI2 kernels, PGO-AGGRESSIVE, and legacy Flash Video decoders (`flv`, `vp6`, `vp6f`, `vp6a`, `flashsv`, `flashsv2`, `nellymoser`, `adpcm_swf`) included.
- **Bit-Exact Parity:** `10/10` 24-frame FNV-64 hashes, `10/10` `rawvideo` SHA-256 digests matching Stock 9.1 on both `-cpuflags all` and `-cpuflags -avx-avx2`, `4/4` end-to-end 4K `ffmpeg` scale SHA-256 pipelines (including 16-wide AVX2 `nv12` matching non-AVX2 reference byte-for-byte), `7/7` byte-identical `ffprobe` JSON outputs, `6/6` 120-frame post-seek AV1 continuation checks, and `1,650/1,650` (`33` cases x `50` stress runs) `libswscale` parity + canary overrun checks passing cleanly.
- **Security & Reproducibility:** `0` local path or `.pdb` leaks (vs `228` in stock MSVC builds), `/DYNAMICBASE`, `/HIGHENTROPYVA`, `/NXCOMPAT`, `/Brepro=True`, zero `pgort140.dll` runtime dependency across all 9 emitted binaries.

---

## Reproducing the Windows x64 LGPL Build

Prerequisites: Visual Studio 2022 (MSVC x64 C/C++ tools + CMake + Ninja), Git Bash (`bash.exe`), Python 3 + `meson`, `nasm`, and GNU `make`.

```powershell
# Standard LTO Release build (fetches pinned dav1d 12da134 + applies patches/dav1d + zlib-ng 2.3.3 automatically)
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\build_win64_msvc.ps1 -Jobs 6

# Optional 2-step Profile-Guided Optimization (PGO-AGGRESSIVE enabled by default on PgoUse; pass -NoPgoAggressive for size-biased PGO)
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\build_win64_msvc.ps1 -PgoMode PgoGen -OutSubdir pgo-gen -Jobs 6
# ... run representative decoding/probing/scaling workloads using out\pgo-gen\bin\ffmpeg.exe, ffprobe.exe, and bench_ffmpeg.exe,
#     then merge *.pgc via pgomgr /merge into C:\b\ff\pgd\<dll>.pgd ...
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\build_win64_msvc.ps1 -PgoMode PgoUse -Jobs 6
```

### Tracking Upstream FFmpeg Releases

Every upstream FFmpeg release branch gets a matching `deckard/<version>` branch (`deckard/9.1`, `deckard/9.2`, `deckard/10.0`, ...):

```bash
git remote add upstream https://github.com/FFmpeg/FFmpeg.git
git fetch upstream
git checkout deckard/9.1
git merge upstream/release/9.1
```
