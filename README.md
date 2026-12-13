# Deckard FFmpeg (`deckard-ffmpeg`)

**A performance-engineered, strictly LGPL-2.1+, drop-in ABI-compatible fork of upstream FFmpeg `release/9.1`** — built for [Deckard Player](https://deckardplayer.com/ffmpeg/) and published openly for the community.

- **Website & Interactive Benchmarks:** https://deckardplayer.com/ffmpeg/
- **Latest Release:** [`deckard-9.1-p2`](https://github.com/timsoret/deckard-ffmpeg/releases/tag/deckard-9.1-p2) (12 atomic, upstreamable commits on top of `release/9.1` `0cad074`)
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
   - Adds a bounded direct EBML `Cues` scanner for multi-tens-of-GB Matroska files (`matroskadec.c`) and pooled large heap-backed packet buffers (`avio.c`, `utils.c`).
2. **2x Faster Long-GOP 4K AV1 Seeking + `dav1d` Scan Optimization (`libavcodec` + `patches/dav1d`)**
   - Honors dynamic per-seek `AVCodecContext.skip_frame` (`AVDISCARD_NONREF..ALL`) in `libdav1d` via sequence-header tracking and OBU uncompressed-header filtering (`refresh_frame_flags`), dropping decoded frames per ~6.8 s long-GOP 4K AV1 exact seek from **`164` to `6`** while keeping every reference slot 100% bit-exact.
   - Fixes a `libdav1d` stall where skipping a packet previously called `dav1d_get_picture()` without `dav1d_send_data()`, accidentally triggering `dav1d`'s internal drain on every skipped non-reference frame.
   - Ships an optional BSD-2-Clause `dav1d` patch (`patches/dav1d/0001-packed-2d-scan-descriptors.patch`) precomputing packed 16-bit 2D coefficient scan descriptors.
3. **8K ProRes 422 / 4444 10-bit & 12-bit SIMD & Threading (`libavcodec` + `libavutil`)**
   - Runtime-dispatched AVX2 dual-block **10-bit** (`ff_prores_idct_put2_10_avx2`) and **12-bit** (`ff_prores_idct_put2_12_avx2`) IDCTs processing two 8x8 blocks simultaneously across YMM registers.
   - Fused AC Rice/Exp-Golomb lookup tables, register-cached bitstream state, and a runtime-dispatched **BMI2 dual-stream AC decoder** (`proresdec.c`).
   - 64-byte cache-line separated, two-phase batched slice-thread dispatch in `libavutil/slicethread.c`.
4. **2x–5.3x Faster 4K 10/12-bit `libswscale` + Upstream NV12 Bug Fix (`libswscale/x86`)**
   - New runtime-dispatched AVX2 kernels for 10/12-bit `yuv2rgb` (full-chroma and half-chroma) and planar-to-`P010LE` conversion (`swscale/x86`).
   - **Fixes an upstream FFmpeg 9.1 correctness & memory-safety bug** in `ff_yuv2nv{12,21}cX_avx2` that caused wrong interleaved UV dither ordering (up to `158` UV pixel diffs even under `SWS_BITEXACT`) and overwrote up to `14` bytes past the row width on non-mod-8 chroma widths.
5. **Low-Latency Hardware Scrubbing (`libavutil` + `d3d11va`)**
   - Switches hardware frame pools (`av_buffer_pool`) to **FIFO rotation**, preventing LIFO GPU fence stalls when reusing freshly submitted D3D11VA textures.
   - Preserves `h264dec` context/tables/pools across `avcodec_flush_buffers` when geometry is unchanged and skips unused software MB/ER/refstruct setup under active hwaccel.
   - Replaces coarse Win32 `av_usleep(2000)` (~15.6 ms timer quantum) on D3D11VA `DecoderBeginFrame` `E_PENDING` with a 0.5 ms high-resolution waitable timer, and fixes an unlock leak on staging allocation failure.
6. **Smaller, Hardened, Reproducible Windows x64 LGPL Builds (`scripts/build_win64_msvc.ps1`)**
   - Native MSVC `--enable-lto` (`/GL` + `/LTCG`) plus cinema-trained per-DLL PGO (`/USEPROFILE:PGD=...,AGGRESSIVE`), paired with `dav1d` and `zlib-ng`.
   - Deterministic PE output (`/Brepro`), ASLR/High-Entropy VA/DEP hardening, neutral `/pathmap`, and **zero local filesystem path or `.pdb` leaks**.

---

## Verified Benchmarks (`deckard-9.1-p2` vs Stock FFmpeg 9.1)

Measured via paired interleaved 5-run uncontended benchmarks (`bench_ffmpeg` & `bench_swscale`) on **Windows 11 x64** (Intel Core i7-7800X 6C/12T @ 3.5 GHz, NVIDIA GTX 1070 D3D11VA), comparing stock MSVC `-O2` FFmpeg `release/9.1` (`0cad074`) + `dav1d 1.5.5` + `zlib 1.3.1` against `deckard-9.1-p2` (MSVC LTCG + PGO-AGGRESSIVE).

### Cinema Cold Open, Scrubbing, AV1 & 8K ProRes

| Workload | Metric | Stock FFmpeg 9.1 | `deckard-ffmpeg` (`9.1-p2`) | Speedup |
|---|---|---:|---:|---:|
| 4K H.264 MP4 (199 MB, D3D11VA) | Cold Open (`OPEN+FSI`) | `112.98 ms` | **`3.90 ms`** | **`29.0x` faster** |
| 13.9 GB 1080p H.264 MKV (D3D11VA) | Cold Open (`OPEN+FSI`) | `19.00 ms` | **`2.62 ms`** | **`7.25x` faster** |
| 10.3 GB 4K H.264 MKV (D3D11VA) | Cold Open (`OPEN+FSI`) | `8.92 ms` | **`1.23 ms`** | **`7.25x` faster** |
| 26.4 GB 2K H.264 MP4 (181k index entries) | Cold Open (`OPEN+FSI`) | `52.09 ms` | **`17.47 ms`** | **`2.98x` faster** |
| 60.8 GB 4K HEVC 10-bit HDR MKV (D3D11VA) | Cold Open / KF Seek | `8.71` / `11.56 ms` | **`5.01`** / **`9.43 ms`** | **`1.74x`** / **`1.23x`** |
| 15.5 GB 4K 10-bit AV1 HDR MKV (~6.8 s GOP, SW) | Exact Seek (med / p95) | `1297.7` / `2419.8 ms` | **`630.2`** / **`1212.6 ms`** | **`2.06x` faster** |
| 15.5 GB 4K 10-bit AV1 HDR MKV (~6.8 s GOP, SW) | Backward Scrub (med / p95) | `930.7` / `3069.1 ms` | **`488.8`** / **`1415.7 ms`** | **`1.90x`** / **`2.17x`** |
| 8K ProRes 4444 12-bit MOV (7680x4320) | Sequential Decode | `38.04 fps` | **`59.54 fps`** *(max `60.14`)* | **`+56.5%`** *(**`3.62x`** vs 8.1)* |
| 8K ProRes 4444 12-bit MOV (7680x4320) | Exact Seek / Back Scrub | `27.17` / `26.30 ms` | **`17.16`** / **`16.57 ms`** | **`1.58x`** / **`1.59x`** |
| 8K ProRes 422 HQ 10-bit MOV (7680x4320) | Sequential Decode | `65.60 fps` | **`95.17 fps`** | **`+45.1%`** |
| 4K ProRes 422 HQ 10-bit MOV (3840x2160) | Sequential Decode | `241.34 fps` | **`340.37 fps`** | **`+41.0%`** |
| 1080p ProRes 422 HQ 10-bit MOV (4.1 GB) | Sequential Decode | `1364.83 fps` | **`2093.65 fps`** | **`+53.4%`** |

### 4K 10/12-bit `libswscale` (Single-Threaded)

| Conversion Path | Stock FFmpeg 9.1 | `deckard-ffmpeg` (`9.1-p2`) | Speedup |
|---|---:|---:|---:|
| `1080p YUV420P10LE -> 4K BGRA` (full-chroma bilinear) | `53.91 ms` (`18.5 fps`) | **`10.17 ms`** (**`98.3 fps`**) | **`5.30x` faster** |
| `4K YUV420P10LE -> 4K BGRA` (full-chroma bilinear) | `56.39 ms` (`17.7 fps`) | **`13.86 ms`** (**`72.1 fps`**) | **`4.07x` faster** |
| `4K YUV420P10LE -> 1080p BGRA` (full-chroma bicubic) | `31.75 ms` (`31.5 fps`) | **`8.33 ms`** (**`120.0 fps`**) | **`3.81x` faster** |
| `4K YUV420P10LE -> 1080p BGRA` (full-chroma Lanczos) | `35.55 ms` (`28.1 fps`) | **`10.74 ms`** (**`93.1 fps`**) | **`3.31x` faster** |
| `4K YUV422P10LE -> 1080p P010LE` (bicubic) | `28.48 ms` (`35.1 fps`) | **`9.51 ms`** (**`105.1 fps`**) | **`2.99x` faster** |
| `4K YUV444P12LE -> 1080p BGRA` (full-chroma bicubic) | `41.00 ms` (`24.4 fps`) | **`14.20 ms`** (**`70.4 fps`**) | **`2.89x` faster** |
| `4K YUV420P10LE -> 4K P010LE` (unscaled) | `7.88 ms` (`126.9 fps`) | **`3.51 ms`** (**`285.2 fps`**) | **`2.25x` faster** |
| `4K YUV420P10LE -> 1080p BGRA` (half-chroma bicubic) | `16.97 ms` (`58.9 fps`) | **`8.83 ms`** (**`113.3 fps`**) | **`1.92x` faster** |
| `4K YUV420P10LE -> 1080p NV12` (bilinear) | `5.54 ms` *(corrupt + OOB)* | **`5.80 ms`** (**`0` diffs, `0` OOB**) | **Bug + OOB fixed** |

### Binary Footprint, Bit-Exact Verification & Security Hygiene

| Gate | Stock FFmpeg 9.1 | `deckard-ffmpeg` (`9.1-p2`) |
|---|---:|---:|
| Total 6-DLL Footprint (`avcodec`/`avformat`/`avutil`/`swscale`/`swresample`/`avfilter`) | `11.54 MiB` (`12,102,144 B`) | **`10.61 MiB`** (`11,128,832 B`, **`-8.0%`**) |
| Decoded Pixel Parity (`rawvideo` SHA-256: `-cpuflags all` & `-avx-avx2` across 10 clips) | Baseline | **`10/10` exact match** |
| Demux Metadata (`ffprobe` JSON) & 120-Frame Post-Seek AV1 Continuation | Baseline | **`7/7`** & **`6/6` exact match** |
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

Every upstream FFmpeg release branch gets a matching `deckard/<version>` branch (`deckard/9.1`, `deckard/9.2`, `deckard/10.0`, ...) merged cleanly from `upstream/release/<version>`. See [`DECKARD.md`](DECKARD.md) for the complete 12-commit patch breakdown, LGPL-2.1+ relinking details, and third-party notices, and [`bench/README.md`](bench/README.md) to reproduce every number above.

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
