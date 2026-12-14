# Deckard FFmpeg (`deckard-ffmpeg`)

**A performance-engineered, strictly LGPL-2.1+, drop-in ABI-compatible fork of upstream FFmpeg `release/9.1`** — built for [Deckard Player](https://deckardplayer.com/ffmpeg/) and published openly for the community.

- **Website & Interactive Benchmarks:** https://deckardplayer.com/ffmpeg/
- **Latest Release:** [`deckard-9.1-p2.2`](https://github.com/timsoret/deckard-ffmpeg/releases/tag/deckard-9.1-p2.2) (18 atomic, upstreamable commits on top of `release/9.1` `0cad074`)
- **Full Technical Reference & Patch Stack:** [`DECKARD.md`](DECKARD.md)
- **Standalone Benchmark & Parity Harness:** [`bench/`](bench/)
- **Full Diff vs Upstream FFmpeg 9.1:** [`compare/release/9.1...deckard/9.1`](https://github.com/timsoret/deckard-ffmpeg/compare/release/9.1...deckard/9.1)

---

## What `deckard-ffmpeg` Does Compared to Upstream FFmpeg

Upstream FFmpeg is designed to cover every codec and container ever created, but real-time high-bitrate playback, scrubbing, and instant file switching expose measurable bottlenecks in container indexing, hardware seek pipelines, 8K ProRes decoding, long-GOP AV1 seeking, and 10/12-bit color conversion.

`deckard-ffmpeg` targets those exact hot paths while staying **100% drop-in ABI-compatible**, **bit-exact**, **strictly LGPL-2.1+** (`--disable-gpl`), and **safe on pre-AVX2 CPUs** (all new AVX2/BMI2 kernels use runtime CPUID dispatch with zero global `/arch:AVX2`):

1. **Instant Cold Open & Large-Container Demux (`libavformat`)**
   - Eliminates redundant probe stalls (`FF_CODEC_CAP_SKIP_FRAME_FILL_PARAM` for `h264dec`; skips `first_dts` wait on pre-indexed exact-BPS PCM tracks).
   - Bulk-buffers MP4 index boxes (`stco`/`co64`/`stsc`/`stts`/`ctts`), byteswaps 32-bit `stsz` directly, eliminates per-sample `realloc`s, double-buffering, and trace-call storms in `mov.c`, and uses O(1) sorted append in `ff_add_index_entry`.
   - Adds a bounded direct EBML `Cues` scanner for multi-tens-of-GB Matroska files (`matroskadec.c`) and lazily armed pooled large heap-backed packet buffers (`avio.c`, `utils.c`, zero setup cost on 1-packet open probes).
2. **2x Faster Long-GOP 4K AV1 Seeking + `dav1d` Scan Optimization (`libavcodec` + `patches/dav1d`)**
   - Honors dynamic per-seek `AVCodecContext.skip_frame` (`AVDISCARD_NONREF..ALL`) in `libdav1d` via sequence-header tracking and OBU uncompressed-header filtering (`refresh_frame_flags`), dropping decoded frames per ~6.8 s long-GOP 4K AV1 exact seek from **`164` to `6`** while keeping every reference slot 100% bit-exact.
   - Fixes a `libdav1d` stall where skipping a packet previously called `dav1d_get_picture()` without `dav1d_send_data()`, accidentally triggering `dav1d`'s internal drain on every skipped non-reference frame.
   - Ships an optional BSD-2-Clause `dav1d` patch (`patches/dav1d/0001-packed-2d-scan-descriptors.patch`) precomputing packed 16-bit 2D coefficient scan descriptors.
3. **8K ProRes 422 / 4444 10-bit & 12-bit SIMD & Threading (`libavcodec` + `libavutil`)**
   - Runtime-dispatched AVX2 dual-block **10-bit** (`ff_prores_idct_put2_10_avx2`) and **12-bit** (`ff_prores_idct_put2_12_avx2`) IDCTs processing two 8x8 blocks simultaneously across YMM registers.
   - Fused AC Rice/Exp-Golomb lookup tables, register-cached bitstream state, and a runtime-dispatched **BMI2 dual-stream AC decoder** (`proresdec.c`).
   - 64-byte cache-line separated, two-phase batched slice-thread dispatch in `libavutil/slicethread.c`.
4. **Up to 5.4x Faster 4K 10/12-bit `libswscale` + Upstream NV12 Bug Fix (`libswscale/x86`)**
   - New runtime-dispatched AVX2 kernels for 10/12-bit `yuv2rgb` (full-chroma and half-chroma), planar-to-`P010LE` conversion, gather-free 10/12-bit 4-tap/8-tap horizontal scaling (`ff_hscale{10,12}to15_{4,8}_avx2`), a verified contiguous 2:1 `[1,3,3,1]/8` streaming bilinear downscaler (`ff_hscale10to15_4_half_avx2`), and 16-wide full-YMM vertical luma scaling (`ff_yuv2planeX_8_avx2`).
   - **Fixes an upstream FFmpeg 8.1/9.1 correctness & memory-safety bug** in `ff_yuv2nv{12,21}cX_avx2` (wrong interleaved UV dither ordering causing up to `158` UV pixel diffs even under `SWS_BITEXACT`, plus up to `14`-byte row overruns on non-mod-8 chroma widths) and upgrades it to a **16-wide full-YMM AVX2 kernel** (`1.72x` faster end-to-end on 4K 10-bit -> 1080p NV12 while completely bug-free).
5. **Low-Latency Hardware Scrubbing (`libavutil` + `d3d11va`)**
   - Switches hardware frame pools (`av_buffer_pool`) to **FIFO rotation**, preventing LIFO GPU fence stalls when reusing freshly submitted D3D11VA textures.
   - Preserves `h264dec` context/tables/pools across `avcodec_flush_buffers` when geometry is unchanged and skips unused software MB/ER/refstruct setup under active hwaccel.
   - Replaces coarse Win32 `av_usleep(2000)` (~15.6 ms timer quantum) on D3D11VA `DecoderBeginFrame` `E_PENDING` with an adaptive `SwitchToThread()` -> `150 us` -> `500 us` high-resolution waitable timer, and fixes an unlock leak on staging allocation failure.
6. **Smaller, Hardened, Reproducible Windows x64 LGPL Builds (`scripts/build_win64_msvc.ps1`)**
   - Native MSVC `--enable-lto` (`/GL` + `/LTCG`) plus cinema-trained per-DLL PGO (`/USEPROFILE:PGD=...,AGGRESSIVE`), paired with `dav1d` and `zlib-ng`.
   - Deterministic PE output (`/Brepro`), ASLR/High-Entropy VA/DEP hardening, neutral `/pathmap`, and **zero local filesystem path or `.pdb` leaks**.

---

## Verified 3-Way Benchmarks (`deckard-9.1-p2.2` vs Stock FFmpeg 8.1 & 9.1 — Zero Regressions)

Measured via interleaved 5-run uncontended benchmarks (`bench_ffmpeg` with display-ready D3D11VA target-frame GPU sync & pre-flush ghost-frame guard, plus `bench_swscale`) on **Windows 11 x64** (Intel Core i7-7800X 6C/12T @ 3.5 GHz, NVIDIA GTX 1070 D3D11VA at locked P0 boost), comparing official LGPL **FFmpeg 8.1**, stock MSVC `-O2` **FFmpeg 9.1** (`0cad074`) + `dav1d 1.5.5` + `zlib 1.3.1`, and **`deckard-9.1-p2.2`** (MSVC LTCG + PGO-AGGRESSIVE).

### Cinema Cold Open, Scrubbing, AV1 & 8K ProRes

| Workload | Metric | FFmpeg 8.1 | FFmpeg 9.1 | `deckard-9.1-p2.2` | Speedup (vs 9.1 / vs 8.1) |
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

### 4K 10/12-bit `libswscale` (Single-Threaded, 9/9 Faster vs Both 8.1 & 9.1)

| Conversion Path | FFmpeg 8.1 | FFmpeg 9.1 | `deckard-9.1-p2.2` | Speedup (vs 9.1 / vs 8.1) |
|---|---:|---:|---:|---:|
| `1080p YUV420P10LE -> 4K BGRA` (full-chroma bilinear) | `54.25 ms` | `52.23 ms` | **`10.06 ms`** (**`99.4 fps`**) | **`5.19x`** / **`5.39x`** |
| `4K YUV420P10LE -> 4K BGRA` (full-chroma bilinear) | `54.29 ms` | `54.36 ms` | **`13.33 ms`** (**`75.0 fps`**) | **`4.08x`** / **`4.07x`** |
| `4K YUV420P10LE -> 1080p BGRA` (full-chroma bicubic) | `26.39 ms` | `26.27 ms` | **`6.81 ms`** (**`146.8 fps`**) | **`3.86x`** / **`3.87x`** |
| `4K YUV444P12LE -> 1080p BGRA` (full-chroma bicubic) | `39.63 ms` | `39.09 ms` | **`11.21 ms`** (**`89.2 fps`**) | **`3.49x`** / **`3.54x`** |
| `4K YUV420P10LE -> 1080p BGRA` (full-chroma Lanczos) | `32.44 ms` | `33.18 ms` | **`9.58 ms`** (**`104.4 fps`**) | **`3.46x`** / **`3.39x`** |
| `4K YUV422P10LE -> 1080p P010LE` (bicubic) | `26.86 ms` | `26.59 ms` | **`7.85 ms`** (**`127.4 fps`**) | **`3.39x`** / **`3.42x`** |
| `4K YUV420P10LE -> 4K P010LE` (unscaled) | `7.78 ms` | `7.83 ms` | **`3.26 ms`** (**`306.7 fps`**) | **`2.40x`** / **`2.39x`** |
| `4K YUV420P10LE -> 1080p BGRA` (half-chroma bicubic) | `15.52 ms` | `16.13 ms` | **`7.39 ms`** (**`135.3 fps`**) | **`2.18x`** / **`2.10x`** |
| `4K YUV420P10LE -> 1080p NV12` (bilinear, full AVX2) | `5.05 ms` *(corrupt + OOB)* | `5.05 ms` *(corrupt + OOB)* | **`2.93 ms`** (**`341.3 fps`, `0` diffs, `0` OOB**) | **`1.72x`** / **`1.72x`** + bug fixed |

### Binary Footprint, Bit-Exact Verification & Security Hygiene

| Gate | Stock FFmpeg 9.1 | `deckard-9.1-p2.2` |
|---|---:|---:|
| Total 6-DLL Footprint (`avcodec`/`avformat`/`avutil`/`swscale`/`swresample`/`avfilter`) | `11.54 MiB` (`12,102,144 B`) | **`10.58 MiB`** (`11,095,552 B`, **`-8.3%`**) |
| Decoded Pixel Parity (3-way FNV-64 across 10 clips: FFmpeg 8.1 == 9.1 == Deckard) | Baseline | **`10/10` exact match** |
| End-to-End 4K `ffmpeg` Scale SHA-256 (`-cpuflags 0` pure C vs full AVX2: NV12 bilin/bicub, BGRA, P010LE) | NV12 **FAIL** | **`4/4` exact match** |
| `libswscale` 40-Case Parity + Canary Row-Overrun Suite (incl. full 4K -> 1080p NV12) | `6/6` NV12/NV21 **FAIL** | **`40 / 40` PASS** (`0` diffs, `0` OOB) |
| Local Path & `.pdb` String Leaks / Deterministic PE (`/Brepro`) | `228` leaks / `False` | **`0` leaks** / **`True`** (`9/9` binaries) |

---

## Building & Staying Synced with Upstream

```powershell
# Reproducible LGPL-2.1+ Windows x64 LTO build (fetches pinned dav1d + applies patches/dav1d + zlib-ng)
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\build_win64_msvc.ps1 -Jobs 6

# Optional 2-step PGO build (defaults to /USEPROFILE:PGD=...,AGGRESSIVE on PgoUse)
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\build_win64_msvc.ps1 -PgoMode PgoGen -OutSubdir pgo-gen -Jobs 6
# ... train with bench_ffmpeg / ffmpeg / ffprobe & merge *.pgc via pgomgr ...
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\build_win64_msvc.ps1 -PgoMode PgoUse -Jobs 6
```

Every upstream FFmpeg release branch gets a matching `deckard/<version>` branch (`deckard/9.1`, `deckard/9.2`, `deckard/10.0`, ...) merged cleanly from `upstream/release/<version>`. See [`DECKARD.md`](DECKARD.md) for the complete 18-commit patch breakdown, LGPL-2.1+ relinking details, and third-party notices, and [`bench/README.md`](bench/README.md) to reproduce every number above.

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
