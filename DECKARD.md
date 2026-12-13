# deckard-ffmpeg

Performance-optimized, strictly **LGPL-2.1+** fork of [FFmpeg](https://ffmpeg.org/), maintained for [Deckard Player](https://deckardplayer.com/ffmpeg/) and published openly for the community.

- **Web & Interactive Benchmarks:** https://deckardplayer.com/ffmpeg/
- **Upstream Base:** `release/9.1` (`0cad0744d7`)
- **Active Branch:** `deckard/9.1`
- **Latest Release Tag:** [`deckard-9.1-p2`](https://github.com/timsoret/deckard-ffmpeg/releases/tag/deckard-9.1-p2) (previous: [`deckard-9.1-p1`](https://github.com/timsoret/deckard-ffmpeg/releases/tag/deckard-9.1-p1))
- **Clean Diff vs Upstream:** [`compare/release/9.1...deckard/9.1`](https://github.com/timsoret/deckard-ffmpeg/compare/release/9.1...deckard/9.1)
- **Standalone Benchmarks & Parity Suite:** [`bench/README.md`](bench/README.md)

---

## License & Corresponding Source (LGPL v2.1+)

This repository contains the customized FFmpeg source code (`deckard-ffmpeg`, branch `deckard/9.1`) dynamically linked by Deckard Player, configured with `--disable-gpl` and distributed under the **GNU Lesser General Public License, Version 2.1 or later** ([`COPYING.LGPLv2.1`](COPYING.LGPLv2.1)).

- **Upstream Base:** `release/9.1` (`0cad0744d7`)
- **Release Tag:** `deckard-9.1-p2`
- **Statically Linked Third-Party Dependencies:**
  - `dav1d` (commit `12da134`, BSD-2-Clause): https://code.videolan.org/videolan/dav1d — built with optional BSD-2-Clause patch [`patches/dav1d/0001-packed-2d-scan-descriptors.patch`](patches/dav1d/0001-packed-2d-scan-descriptors.patch) (applied automatically by `scripts/build_win64_msvc.ps1`)
  - `zlib-ng` (`2.3.3`, zlib License): https://github.com/zlib-ng/zlib-ng
- **Reproducing & Relinking:** Build compatible Windows x64 LGPL DLLs directly from this repository using [`scripts/build_win64_msvc.ps1`](scripts/build_win64_msvc.ps1) (or with the exact `./configure` flags reported by `ffmpeg.exe -buildconf`). Recipients may replace the Deckard Player FFmpeg `.dll` binaries (`avcodec-63.dll`, `avformat-63.dll`, `avutil-61.dll`, `swscale-10.dll`, `swresample-7.dll`, `avfilter-12.dll`) with modified LGPL builds for their own use.

---

## Complete Patch Stack (`release/9.1` -> `deckard-9.1-p2`)

All modifications are isolated as 12 atomic, upstreamable source commits with zero public ABI breaks, zero GPL code, and runtime CPUID dispatch (zero global `/arch:AVX2`):

### Phase 1 (`deckard-9.1-p1`)
1. **`d637ff34b4` — `build: support --enable-lto (/GL + /LTCG) cleanly under MSVC toolchain`:** Enables whole-program LTCG under MSVC (`cl.exe` / `link.exe`) and adds minimal LGPL dead-code guards, paired with `dav1d` (`12da134`), `zlib-ng` (`2.3.3`), `/Brepro`, `/pathmap`, and runtime CPUID dispatch.
2. **`84b17cd338` — `avcodec/libdav1d: support dynamic skip_frame via OBU header filtering`:** Honors per-seek `AVCodecContext.skip_frame` (`AVDISCARD_NONREF..ALL`) after `libdav1d_init()` by tracking the active `Dav1dSequenceHeader` and parsing OBU uncompressed headers (`refresh_frame_flags`), reducing decoded frames per ~6.8 s long-GOP 4K AV1 exact seek from `164` to `6` while preserving 100% bit-exact reference slots.
3. **`f22117c895` — `avcodec/avformat: slash cold open, find_stream_info, and first-seek Cues latency`:** Adds `FF_CODEC_CAP_SKIP_FRAME_FILL_PARAM` to `h264dec`, skips `first_dts` probe wait on pre-indexed exact-BPS PCM streams, bulk-buffers MP4 index box reads (`stco`/`co64`/`stsc`/`stts`/`ctts`) + 32-bit `stsz` direct byteswap, adds O(1) sorted append in `ff_add_index_entry`, and adds a bounded direct EBML `Cues` scanner in `matroskadec.c`.
4. **`303a126591` — `avcodec/h264dec,dxva2,hwcontext_d3d11va: cut seek flush churn and E_PENDING stalls`:** Preserves `h264dec` context/tables/pools across `avcodec_flush_buffers` when geometry is unchanged, skips unused software MB/ER/refstruct setup under active hwaccel, replaces coarse Win32 `av_usleep(2000)` (~15.6 ms quantum) on `DecoderBeginFrame` `E_PENDING` with a 0.5 ms high-resolution waitable timer, and fixes a `device_hwctx->unlock` leak on staging texture failure.
5. **`52bdfa8848` — `avutil/slicethread,avcodec/prores: guided batch dispatch, register AC decode, and AVX2 dual-block 10-bit IDCT`:** Separates hot atomics across 64-byte cache lines with two-phase batched dispatch in `libavutil/slicethread.c`, adds runtime-dispatched `ff_prores_idct_put2_10_avx2` processing two 8x8 10-bit blocks across 256-bit YMM registers, replaces per-block clear loops with `memset`, and caches AC bitstream state in local registers.

### Phase 2 (`deckard-9.1-p2`)
6. **`f9b7490dfe` — `avutil/buffer,hwcontext: use FIFO rotation for hardware frame pools`:** Rotates hardware buffer pool allocations in FIFO order instead of LIFO, preventing GPU fence stalls from immediately recycling the most recently submitted D3D11VA surface.
7. **`a952cb8454` — `avformat/mov: eliminate per-sample reallocs, trace calls, and double-buffering in index build`:** Pre-sizes `st->index_entries` and eliminates per-sample heap reallocations, redundant temporary copy buffers, and per-entry trace overhead when opening large MP4/MOV containers (181k+ samples).
8. **`37f46e0693` — `avformat/avio,utils: reuse pooled buffers for large heap-backed packet reads`:** Adds a lightweight reusable buffer pool for large heap-backed packet allocations (such as multi-megabyte 8K ProRes frames), cutting `VirtualAlloc`/page-fault churn during high-bitrate sequential decode and scrubbing.
9. **`0715a74f69` — `avcodec/prores: dual-block 12-bit AVX2 IDCT, fused AC LUTs, and BMI2 dual-stream AC decoder`:** Adds runtime-dispatched `ff_prores_idct_put2_12_avx2` for 12-bit ProRes 4444/4444 XQ, replaces branchy Rice/Exp-Golomb tables with fused AC LUTs, and introduces a runtime-dispatched BMI2 dual-stream AC entropy decoder (`proresdec.c`), pushing 8K ProRes 4444 to ~60 fps on 6 cores.
10. **`47f6338d59` — `avcodec/libdav1d: avoid triggering dav1d drain on skipped packets and preserve TU metadata`:** Fixes an interaction where skipping a non-reference packet still invoked `dav1d_get_picture()` without feeding new data, triggering `dav1d`'s internal drain on every skipped frame, and preserves temporal-unit metadata across skipped packets.
11. **`2464f2209a` — `patches/dav1d: precompute packed 16-bit 2D coefficient scan descriptors`:** Adds a clean BSD-2-Clause patch for `dav1d` that packs 2D transform coefficient scan coordinates into compact 16-bit lookup descriptors for faster entropy decoding.
12. **`16040e01ca` — `swscale/x86: fix AVX2 nv12cX dither/overrun and add AVX2 10-bit RGB/P010LE kernels`:** Fixes an upstream FFmpeg 9.1 bug in `ff_yuv2nv{12,21}cX_avx2` (interleaved UV dither mismatch under `SWS_BITEXACT` and up to 14-byte row overrun on non-mod-8 chroma widths) and adds runtime-dispatched AVX2 10/12-bit `yuv2rgb` (full-chroma & half-chroma) and `P010LE` conversion kernels.

### Build & Profile-Guided Optimization (`scripts/build_win64_msvc.ps1`)
- Per-DLL `/GENPROFILE:PGD=...` -> multi-workload training -> `/USEPROFILE:PGD=...,AGGRESSIVE`.
- Using `,AGGRESSIVE` is critical for large multi-codec DLLs like `avcodec-63.dll`: under default `/USEPROFILE`, MSVC's speed budget compiled only 0.73% of `avcodec` functions for speed and downgraded the rest to `/Os`, causing severe throughput regressions on secondary codecs. `,AGGRESSIVE` expands speed optimization across ~49% of `avcodec` functions, eliminating every regression while still shrinking the 6-DLL footprint by `-8.0%` vs stock FFmpeg 9.1.

---

## Verified Phase 2 Benchmarks (Paired Interleaved 5-Run Medians, Windows x64)

Hardware: **Intel Core i7-7800X (6C/12T @ 3.5 GHz), NVIDIA GTX 1070 (D3D11VA), Windows 11 x64**.  
Baseline: **Stock MSVC `-O2` FFmpeg `release/9.1` (`0cad0744d7`) + `dav1d 1.5.5` + `zlib 1.3.1`**.

### Cinema Playback, Cold Open, Scrubbing, AV1 & ProRes

| Clip Profile | Metric | Stock FFmpeg 9.1 | `deckard-9.1-p2` (PGO) | Improvement |
|---|---|---:|---:|---:|
| 4K H.264 MP4 (199 MB, D3D11VA) | `OPEN+FSI` / `SEQ` | `112.98 ms` / `130.56 fps` | **`3.90 ms`** / **`130.70 fps`** | **`29.0x` open** / parity |
| 60.8 GB 4K HEVC 10-bit HDR MKV (D3D11VA) | `OPEN+FSI` / `KF_SEEK` | `8.71 ms` / `11.56 ms` | **`5.01 ms`** / **`9.43 ms`** | **`1.74x`** / **`1.23x`** |
| 26.4 GB 2K H.264 MP4 (181k index entries) | `OPEN+FSI` / `KF_SEEK` / `SEQ` | `52.09` / `2.07 ms` / `436.3 fps` | **`17.47`** / **`1.15 ms`** / **`446.3 fps`** | **`2.98x`** / **`1.80x`** / **`+2.3%`** |
| 13.9 GB 1080p H.264 MKV (D3D11VA) | `OPEN+FSI` / `KF_SEEK` / `SEQ` | `19.00` / `1.57 ms` / `560.3 fps` | **`2.62`** / **`0.95 ms`** / **`584.6 fps`** | **`7.25x`** / **`1.65x`** / **`+4.3%`** |
| 10.3 GB 4K H.264 Long-GOP MKV (~6.7 s GOP) | `OPEN+FSI` / `KF_SEEK` | `8.92 ms` / `2.82 ms` | **`1.23 ms`** / **`1.51 ms`** | **`7.25x`** / **`1.87x`** |
| 15.5 GB 4K 10-bit AV1 HDR MKV (~6.8 s GOP, SW) | `EXACT_SEEK` (med / p95) | `1297.73` / `2419.82 ms` | **`630.24`** / **`1212.60 ms`** | **`2.06x`** / **`2.00x`** |
| 15.5 GB 4K 10-bit AV1 HDR MKV (~6.8 s GOP, SW) | `BACK_SCRUB` (med / p95) / `SEQ` | `930.69` / `3069.07 ms` / `76.7 fps` | **`488.84`** / **`1415.65 ms`** / **`79.1 fps`** | **`1.90x`** / **`2.17x`** / **`+3.1%`** |
| 1080p ProRes 422 HQ MOV (4.1 GB) | `SEQ` / `EXACT_SEEK` | `1364.83 fps` / `4.63 ms` | **`2093.65 fps`** / **`2.24 ms`** | **`+53.4%`** / **`2.07x`** |
| 4K ProRes 422 HQ MOV (3840x2160) | `SEQ` / `EXACT_SEEK` | `241.34 fps` / `8.28 ms` | **`340.37 fps`** / **`5.48 ms`** | **`+41.0%`** / **`1.51x`** |
| 8K ProRes 422 HQ MOV (7680x4320) | `SEQ` / `EXACT_SEEK` | `65.60 fps` / `30.17 ms` | **`95.17 fps`** / **`21.17 ms`** | **`+45.1%`** / **`1.43x`** |
| 8K ProRes 4444 12-bit MOV (7680x4320) | `SEQ` / `EXACT_SEEK` | `38.04 fps` / `27.17 ms` | **`59.54 fps`** / **`17.16 ms`** | **`+56.5%`** *(3.62x vs 8.1)* / **`1.58x`** |

### 4K 10/12-bit `libswscale` Single-Threaded Benchmarks

| Conversion Path (`bench_swscale.exe`) | Stock FFmpeg 9.1 | `deckard-9.1-p2` | Speedup |
|---|---:|---:|---:|
| `1080p YUV420P10LE -> 4K BGRA` (full-chroma bilinear, `_full_2`) | `53.91 ms` (`18.5 fps`) | **`10.17 ms`** (`98.3 fps`) | **`5.30x`** |
| `4K YUV420P10LE -> 4K BGRA` (full-chroma bilinear, `_full_1`) | `56.39 ms` (`17.7 fps`) | **`13.86 ms`** (`72.1 fps`) | **`4.07x`** |
| `4K YUV420P10LE -> 1080p BGRA` (full-chroma bicubic, `_full_X`) | `31.75 ms` (`31.5 fps`) | **`8.33 ms`** (`120.0 fps`) | **`3.81x`** |
| `4K YUV420P10LE -> 1080p BGRA` (full-chroma Lanczos, `_full_X`) | `35.55 ms` (`28.1 fps`) | **`10.74 ms`** (`93.1 fps`) | **`3.31x`** |
| `4K YUV422P10LE -> 1080p P010LE` (bicubic) | `28.48 ms` (`35.1 fps`) | **`9.51 ms`** (`105.1 fps`) | **`2.99x`** |
| `4K YUV444P12LE -> 1080p BGRA` (full-chroma bicubic, `_full_X`) | `41.00 ms` (`24.4 fps`) | **`14.20 ms`** (`70.4 fps`) | **`2.89x`** |
| `4K YUV420P10LE -> 4K P010LE` (unscaled) | `7.88 ms` (`126.9 fps`) | **`3.51 ms`** (`285.2 fps`) | **`2.25x`** |
| `4K YUV420P10LE -> 1080p BGRA` (half-chroma bicubic, `yuv2rgbx32_X`) | `16.97 ms` (`58.9 fps`) | **`8.83 ms`** (`113.3 fps`) | **`1.92x`** |
| `4K YUV420P10LE -> 1080p NV12` (bilinear) | `5.54 ms` *(corrupt + OOB)* | **`5.80 ms`** (`0` diffs, `0` OOB) | **Fixed** |

### Binary Footprint, Parity & PE Hardening

- **Total 6-DLL Footprint (`avcodec`, `avformat`, `avutil`, `swscale`, `swresample`, `avfilter`):** **`10.61 MiB` (`11,128,832 B`)** vs Stock FFmpeg 9.1 `11.54 MiB` (`12,102,144 B`) — **`-8.0%` (`-0.93 MiB`)**, even with 20+ new AVX2/BMI2 kernels, PGO-AGGRESSIVE, and legacy Flash Video decoders (`flv`, `vp6`, `vp6f`, `vp6a`, `flashsv`, `flashsv2`, `nellymoser`, `adpcm_swf`) included.
- **Bit-Exact Parity:** `10/10` 24-frame FNV-64 hashes, `10/10` `rawvideo` SHA-256 digests matching Stock 9.1 on both `-cpuflags all` and `-cpuflags -avx-avx2`, `7/7` byte-identical `ffprobe` JSON outputs, `6/6` 120-frame post-seek AV1 continuation checks, `9/9` end-to-end 4K `ffmpeg` scale SHA-256 checks, and `1,650/1,650` (`33` cases x `50` stress runs) `libswscale` parity + canary overrun checks passing cleanly.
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
