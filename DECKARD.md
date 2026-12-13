# deckard-ffmpeg

Performance-optimized, strictly **LGPL-2.1+** fork of [FFmpeg](https://ffmpeg.org/), maintained for [Deckard Player](https://deckardplayer.com/ffmpeg/) and published openly for the community.

- **Web & Interactive Benchmarks:** https://deckardplayer.com/ffmpeg/
- **Upstream Base:** `release/9.1` (`0cad074`)
- **Active Branch:** `deckard/9.1`
- **Phase 1 Release Tag:** [`deckard-9.1-p1`](https://github.com/timsoret/deckard-ffmpeg/releases/tag/deckard-9.1-p1) (`52bdfa8`)
- **Clean Diff vs Upstream:** [`compare/release/9.1...deckard/9.1`](https://github.com/timsoret/deckard-ffmpeg/compare/release/9.1...deckard/9.1)

---

## License & Corresponding Source (LGPL v2.1+)

This repository contains the customized FFmpeg source code (`deckard-ffmpeg`, branch `deckard/9.1`) dynamically linked by Deckard Player, configured with `--disable-gpl` and distributed under the **GNU Lesser General Public License, Version 2.1 or later** ([`COPYING.LGPLv2.1`](COPYING.LGPLv2.1)).

- **Upstream Base:** `release/9.1` (`0cad074`)
- **Release Tag:** `deckard-9.1-p1` (`52bdfa8`)
- **Statically Linked Third-Party Dependencies:**
  - `dav1d` (commit `12da134`, BSD-2-Clause): https://code.videolan.org/videolan/dav1d
  - `zlib-ng` (`2.3.3`, zlib License): https://github.com/zlib-ng/zlib-ng
- **Reproducing & Relinking:** Build compatible Windows x64 LGPL DLLs directly from this repository using [`scripts/build_win64_msvc.ps1`](scripts/build_win64_msvc.ps1) (or with the exact `./configure` flags reported by `ffmpeg.exe -buildconf`). Recipients may replace the Deckard Player FFmpeg `.dll` binaries (`avcodec-63.dll`, `avformat-63.dll`, `avutil-61.dll`, `swscale-10.dll`, `swresample-7.dll`, `avfilter-12.dll`) with modified LGPL builds for their own use.

---

## Phase 1 Patch Stack (`release/9.1` -> `deckard/9.1`)

All modifications are isolated as clean, atomic, upstreamable commits with zero public ABI breaks and zero GPL code:

1. **`d637ff3` — MSVC `--enable-lto` (`/GL` + `/LTCG`) & minimal LGPL dead-code guards:** Enables whole-program LTCG under MSVC (`cl.exe` / `link.exe`), paired with `dav1d` (`12da134`), `zlib-ng` (`2.3.3`), `/Brepro`, `/pathmap`, and runtime CPUID dispatch (zero global `/arch:AVX2`).
2. **`84b17cd` — `avcodec/libdav1d` dynamic `skip_frame` via OBU header filtering:** Honors per-seek `AVCodecContext.skip_frame` (`AVDISCARD_NONREF..ALL`) after `libdav1d_init()` by tracking the active `Dav1dSequenceHeader` and parsing OBU uncompressed headers (`refresh_frame_flags`), dropping decoded frames per long-GOP 4K AV1 exact seek from `164` to `6` while keeping reference slots 100% bit-exact.
3. **`f22117c` — Cold open, `find_stream_info`, and first-seek MKV `Cues` latency:** Adds `FF_CODEC_CAP_SKIP_FRAME_FILL_PARAM` to `h264dec`, skips `first_dts` probe wait on pre-indexed exact-BPS PCM streams, bulk-buffers MP4 index box reads (`stco`/`co64`/`stsc`/`stts`/`ctts`) + 32-bit `stsz` direct byteswap, adds O(1) sorted append in `ff_add_index_entry`, and adds a bounded direct EBML `Cues` scanner in `matroskadec.c`.
4. **`303a126` — D3D11VA long-GOP seek flush churn & `E_PENDING` stalls:** Preserves `h264dec` context/tables/pools across `avcodec_flush_buffers` when geometry is unchanged, skips unused software MB/ER/refstruct setup under active hwaccel, replaces coarse Win32 `av_usleep(2000)` (~15.6 ms quantum) on `DecoderBeginFrame` `E_PENDING` with a 0.5 ms high-resolution waitable timer, and fixes a `device_hwctx->unlock` leak on staging texture failure in `hwcontext_d3d11va.c`.
5. **`52bdfa8` — 8K ProRes slice threading, register AC decode, and AVX2 dual-block 10-bit IDCT:** Separates hot atomics across 64-byte cache lines with two-phase batched dispatch in `libavutil/slicethread.c`, adds runtime-dispatched `ff_prores_idct_put2_10_avx2` processing two 8x8 10-bit blocks across 256-bit YMM registers, replaces per-block clear loops with `memset`, and keeps AC bitstream state in local registers via `prores_read_codeword`.
6. **Cinema-Trained Per-DLL MSVC PGO (`scripts/build_win64_msvc.ps1`):** Per-DLL `/GENPROFILE:PGD=...` -> training across 10 cinema, scrubbing, probing, and scaling workloads -> `/USEPROFILE:PGD=...` compiling hot functions for speed and cold paths for compact instruction-cache footprint.

---

## Verified Phase 1 Benchmarks (5-Run Uncontended Medians, Windows x64)

Compared against stock MSVC `-O2` FFmpeg `release/9.1` (`0cad074`) + `dav1d 1.5.5` + `zlib 1.3.1`:

| Metric / Workload | Stock FFmpeg 9.1 | `deckard-ffmpeg` (PGO) | Improvement |
|---|---:|---:|---:|
| Total 6-DLL Footprint | `11.54 MiB` (`12,102,144 B`) | **`9.77 MiB`** (`10,243,584 B`) | **`-15.4%`** (`-1.86 MB`) |
| Cold Open — 4K H.264 MP4 (`C0115.MP4`) | `115.43 ms` | **`3.06 ms`** | **`37.7x` faster** |
| Cold Open — 13.9 GB 1080p MKV | `21.46 ms` | **`2.11 ms`** | **`10.2x` faster** |
| Cold Open — 10.3 GB 4K x264 MKV | `9.31 ms` | **`1.07 ms`** | **`8.7x` faster** |
| Cold Open — 26.4 GB MP4 (181k index entries) | `64.23 ms` | **`36.15 ms`** | **`1.78x` faster** |
| 4K 10-bit AV1 Exact Seek (~6.8s GOP, SW `libdav1d`) | `2456.20 ms` | **`999.32 ms`** | **`2.46x` faster** |
| 4K 10-bit AV1 Backward Scrub (`libdav1d`) | `1646.70 ms` | **`824.53 ms`** | **`2.00x` faster** |
| 4K 10-bit AV1 Sequential Decode (`libdav1d`) | `72.69 fps` | **`92.03 fps`** | **`+26.6%`** |
| 8K ProRes 4444 Sequential / Exact Seek | `31.88 fps` / `47.71 ms` | **`43.02 fps` / `23.80 ms`** | **`+34.9%` / `2.00x`** |
| 8K ProRes 422 HQ Sequential / Exact Seek | `58.88 fps` / `38.28 ms` | **`82.51 fps` / `25.00 ms`** | **`+40.1%` / `-34.7%`** |
| 4K ProRes 422 HQ Sequential Decode | `219.92 fps` | **`304.60 fps`** | **`+38.5%`** |
| 1080p ProRes Sequential Decode | `1113.24 fps` | **`1832.80 fps`** | **`+64.6%`** |
| Bit-Exact Parity (10 clips + `-cpuflags -avx-avx2` + `ffprobe`) | Baseline | **`10/10` / `10/10` / `7/7`** | **0 pixel/metadata diffs** |
| Local Path & `.pdb` Leaks (`SEC-072`) / `/Brepro` | `228` leaks / `False` | **`0` leaks / `True`** | **Clean deterministic PE** |

*(Note: Builds including the Option A Flash Video decoder set — `flv`, `vp6`, `vp6f`, `vp6a`, `flashsv`, `flashsv2`, `nellymoser`, `adpcm_swf` — total `9.83 MiB` raw / `+34.1 KB` ZIP.)*

---

## Reproducing the Windows x64 LGPL Build

Prerequisites: Visual Studio 2022 (MSVC x64 C/C++ tools + CMake + Ninja), Git Bash (`bash.exe`), Python 3 + `meson`, `nasm`, and GNU `make`.

```powershell
# Standard LTO Release build (fetches pinned dav1d 12da134 & zlib-ng 2.3.3 automatically)
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\build_win64_msvc.ps1 -Jobs 6

# Optional 2-step Profile-Guided Optimization (PGO)
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\build_win64_msvc.ps1 -PgoMode PgoGen -OutSubdir pgo-gen -Jobs 6
# ... run representative decoding/probing workloads using out\pgo-gen\bin\ffmpeg.exe & ffprobe.exe, then merge *.pgc via pgomgr /merge into C:\b\ff\pgd\<dll>.pgd ...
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
