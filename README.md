# Deckard FFmpeg (`deckard-ffmpeg`)

**A performance-engineered, strictly LGPL-2.1+, drop-in ABI-compatible fork of upstream FFmpeg `release/9.1`** — built for [Deckard Player](https://deckardplayer.com/ffmpeg/) and published openly for the community.

- **Website & Interactive Benchmarks:** https://deckardplayer.com/ffmpeg/
- **Latest Release:** [`deckard-9.1-p2.1`](https://github.com/timsoret/deckard-ffmpeg/releases/tag/deckard-9.1-p2.1) (15 atomic, upstreamable commits on top of `release/9.1` `0cad074`)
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
4. **Up to 5x Faster 4K 10/12-bit `libswscale` + Upstream NV12 Bug Fix (`libswscale/x86`)**
   - New runtime-dispatched AVX2 kernels for 10/12-bit `yuv2rgb` (full-chroma and half-chroma) and planar-to-`P010LE` conversion (`swscale/x86`).
   - **Fixes an upstream FFmpeg 9.1 correctness & memory-safety bug** in `ff_yuv2nv{12,21}cX_avx2` (wrong interleaved UV dither ordering causing up to `158` UV pixel diffs even under `SWS_BITEXACT`, plus up to `14`-byte row overruns on non-mod-8 chroma widths) and upgrades it to a **16-wide full-YMM AVX2 kernel** that is faster than stock while completely bug-free.
5. **Low-Latency Hardware Scrubbing (`libavutil` + `d3d11va`)**
   - Switches hardware frame pools (`av_buffer_pool`) to **FIFO rotation**, preventing LIFO GPU fence stalls when reusing freshly submitted D3D11VA textures.
   - Preserves `h264dec` context/tables/pools across `avcodec_flush_buffers` when geometry is unchanged and skips unused software MB/ER/refstruct setup under active hwaccel.
   - Replaces coarse Win32 `av_usleep(2000)` (~15.6 ms timer quantum) on D3D11VA `DecoderBeginFrame` `E_PENDING` with an adaptive `SwitchToThread()` -> `150 us` -> `500 us` high-resolution waitable timer, and fixes an unlock leak on staging allocation failure.
6. **Smaller, Hardened, Reproducible Windows x64 LGPL Builds (`scripts/build_win64_msvc.ps1`)**
   - Native MSVC `--enable-lto` (`/GL` + `/LTCG`) plus cinema-trained per-DLL PGO (`/USEPROFILE:PGD=...,AGGRESSIVE`), paired with `dav1d` and `zlib-ng`.
   - Deterministic PE output (`/Brepro`), ASLR/High-Entropy VA/DEP hardening, neutral `/pathmap`, and **zero local filesystem path or `.pdb` leaks**.

---

## Verified Benchmarks (`deckard-9.1-p2.1` vs Stock FFmpeg 9.1 — Zero Regressions)

Measured via paired interleaved 5-run uncontended benchmarks (`bench_ffmpeg` with display-ready D3D11VA target-frame GPU sync & `bench_swscale`) on **Windows 11 x64** (Intel Core i7-7800X 6C/12T @ 3.5 GHz, NVIDIA GTX 1070 D3D11VA), comparing stock MSVC `-O2` FFmpeg `release/9.1` (`0cad074`) + `dav1d 1.5.5` + `zlib 1.3.1` against `deckard-9.1-p2.1` (MSVC LTCG + PGO-AGGRESSIVE).

### Cinema Cold Open, Scrubbing, AV1 & 8K ProRes

| Workload | Metric | Stock FFmpeg 9.1 | `deckard-ffmpeg` (`9.1-p2.1`) | Speedup |
|---|---|---:|---:|---:|
| 4K H.264 MP4 (199 MB, D3D11VA) | Cold Open (`OPEN+FSI`) | `103.27 ms` | **`2.88 ms`** | **`35.9x` faster** |
| 4K H.264 MP4 (199 MB, D3D11VA) | Keyframe Seek / Exact Seek | `17.93` / `42.25 ms` | **`14.40`** / **`40.67 ms`** | **`-19.7%`** / **`-3.7%`** |
| 10.3 GB 4K H.264 Long-GOP MKV (D3D11VA) | Cold Open / Keyframe Seek | `10.41` / `6.96 ms` | **`1.02`** / **`4.89 ms`** | **`10.2x`** / **`-29.7%`** |
| 13.9 GB 1080p H.264 MKV (D3D11VA) | Cold Open / KF / Exact Seek | `17.19` / `3.58` / `10.66 ms` | **`2.46`** / **`2.62`** / **`10.36 ms`** | **`6.99x`** / **`-26.8%`** / **`-2.8%`** |
| 26.4 GB 2K H.264 MP4 (181k index entries) | Cold Open / KF / Exact Seek | `53.72` / `4.18` / `17.60 ms` | **`18.71`** / **`2.94`** / **`15.98 ms`** | **`2.87x`** / **`-29.7%`** / **`-9.2%`** |
| 60.8 GB 4K HEVC 10-bit HDR MKV (D3D11VA) | Cold Open / KF Seek | `7.02` / `14.07 ms` | **`4.93`** / **`13.41 ms`** | **`1.42x`** / **`-4.7%`** |
| 15.5 GB 4K 10-bit AV1 HDR MKV (~6.8 s GOP, SW) | Exact Seek (med / p95) | `1270.5` / `2885.5 ms` | **`675.8`** / **`1295.8 ms`** | **`1.88x`** / **`2.23x`** |
| 15.5 GB 4K 10-bit AV1 HDR MKV (~6.8 s GOP, SW) | Backward Scrub (med / p95) | `1021.1` / `3185.4 ms` | **`541.9`** / **`1487.3 ms`** | **`1.88x`** / **`2.14x`** |
| 8K ProRes 4444 12-bit MOV (7680x4320) | Sequential / Exact Seek | `35.35 fps` / `28.02 ms` | **`54.01 fps`** / **`19.24 ms`** | **`+52.8%`** *(3.28x vs 8.1)* / **`1.46x`** |
| 8K ProRes 422 HQ 10-bit MOV (7680x4320) | Sequential / Exact Seek | `60.95 fps` / `32.35 ms` | **`92.07 fps`** / **`20.91 ms`** | **`+51.1%`** / **`1.55x`** |
| 4K ProRes 422 HQ 10-bit MOV (3840x2160) | Sequential / Exact Seek | `237.59 fps` / `7.84 ms` | **`324.39 fps`** / **`5.17 ms`** | **`+36.5%`** / **`1.52x`** |
| 1080p ProRes 422 HQ 10-bit MOV (4.1 GB) | Sequential / Exact Seek | `1505.57 fps` / `3.78 ms` | **`1929.40 fps`** / **`2.42 ms`** | **`+28.2%`** / **`1.56x`** |

### 4K 10/12-bit `libswscale` (Single-Threaded, 9/9 Faster)

| Conversion Path | Stock FFmpeg 9.1 | `deckard-ffmpeg` (`9.1-p2.1`) | Speedup |
|---|---:|---:|---:|
| `1080p YUV420P10LE -> 4K BGRA` (full-chroma bilinear) | `53.88 ms` (`18.6 fps`) | **`10.81 ms`** (**`92.5 fps`**) | **`4.98x` faster** |
| `4K YUV420P10LE -> 4K BGRA` (full-chroma bilinear) | `59.59 ms` (`16.8 fps`) | **`15.01 ms`** (**`66.6 fps`**) | **`3.97x` faster** |
| `4K YUV420P10LE -> 1080p BGRA` (full-chroma bicubic) | `28.80 ms` (`34.7 fps`) | **`7.77 ms`** (**`128.6 fps`**) | **`3.70x` faster** |
| `4K YUV420P10LE -> 1080p BGRA` (full-chroma Lanczos) | `37.17 ms` (`26.9 fps`) | **`10.20 ms`** (**`98.0 fps`**) | **`3.64x` faster** |
| `4K YUV444P12LE -> 1080p BGRA` (full-chroma bicubic) | `41.86 ms` (`23.9 fps`) | **`13.66 ms`** (**`73.2 fps`**) | **`3.06x` faster** |
| `4K YUV422P10LE -> 1080p P010LE` (bicubic) | `27.68 ms` (`36.1 fps`) | **`9.41 ms`** (**`106.2 fps`**) | **`2.94x` faster** |
| `4K YUV420P10LE -> 4K P010LE` (unscaled) | `7.97 ms` (`125.4 fps`) | **`3.37 ms`** (**`297.0 fps`**) | **`2.37x` faster** |
| `4K YUV420P10LE -> 1080p BGRA` (half-chroma bicubic) | `16.73 ms` (`59.8 fps`) | **`8.53 ms`** (**`117.3 fps`**) | **`1.96x` faster** |
| `4K YUV420P10LE -> 1080p NV12` (bilinear, 16-wide AVX2) | `5.45 ms` *(corrupt + OOB)* | **`5.02 ms`** (**`199.4 fps`, `0` diffs, `0` OOB**) | **`1.09x` + bug fixed** |

### Binary Footprint, Bit-Exact Verification & Security Hygiene

| Gate | Stock FFmpeg 9.1 | `deckard-ffmpeg` (`9.1-p2.1`) |
|---|---:|---:|
| Total 6-DLL Footprint (`avcodec`/`avformat`/`avutil`/`swscale`/`swresample`/`avfilter`) | `11.54 MiB` (`12,102,144 B`) | **`10.61 MiB`** (`11,128,832 B`, **`-8.0%`**) |
| Decoded Pixel Parity (`rawvideo` SHA-256: `-cpuflags all` & `-avx-avx2` across 10 clips) | Baseline | **`10/10` exact match** |
| End-to-End 4K `ffmpeg` Scale SHA-256 (BGRA full/half, P010LE, NV12 vs non-AVX2 ref) | NV12 **FAIL** | **`4/4` exact match** |
| `libswscale` 33-Case Parity + Canary Row-Overrun Stress (50 iterations) | `6/6` NV12/NV21 **FAIL** | **`1,650 / 1,650` PASS** (`0` diffs, `0` OOB) |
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

Every upstream FFmpeg release branch gets a matching `deckard/<version>` branch (`deckard/9.1`, `deckard/9.2`, `deckard/10.0`, ...) merged cleanly from `upstream/release/<version>`. See [`DECKARD.md`](DECKARD.md) for the complete 15-commit patch breakdown, LGPL-2.1+ relinking details, and third-party notices, and [`bench/README.md`](bench/README.md) to reproduce every number above.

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
