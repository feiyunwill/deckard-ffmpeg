# deckard-ffmpeg

Performance-optimized, strictly **LGPL-2.1+** fork of [FFmpeg](https://ffmpeg.org/), maintained for [Deckard Player](https://deckardplayer.com/ffmpeg/) and published openly for the community.

- **Web & Interactive Benchmarks:** https://deckardplayer.com/ffmpeg/
- **Upstream Base:** `release/9.1` (`0cad0744d7`)
- **Active Branch:** `deckard/9.1`
- **Latest Release Tag:** [`deckard-9.1-p8`](https://github.com/timsoret/deckard-ffmpeg/releases/tag/deckard-9.1-p8) (previous: [`deckard-9.1-p7`](https://github.com/timsoret/deckard-ffmpeg/releases/tag/deckard-9.1-p7), [`deckard-9.1-p6`](https://github.com/timsoret/deckard-ffmpeg/releases/tag/deckard-9.1-p6), [`deckard-9.1-p5`](https://github.com/timsoret/deckard-ffmpeg/releases/tag/deckard-9.1-p5), [`deckard-9.1-p4`](https://github.com/timsoret/deckard-ffmpeg/releases/tag/deckard-9.1-p4), [`deckard-9.1-p3`](https://github.com/timsoret/deckard-ffmpeg/releases/tag/deckard-9.1-p3), [`deckard-9.1-p2.4`](https://github.com/timsoret/deckard-ffmpeg/releases/tag/deckard-9.1-p2.4), [`deckard-9.1-p2.3`](https://github.com/timsoret/deckard-ffmpeg/releases/tag/deckard-9.1-p2.3), [`deckard-9.1-p2.2`](https://github.com/timsoret/deckard-ffmpeg/releases/tag/deckard-9.1-p2.2), [`deckard-9.1-p2.1`](https://github.com/timsoret/deckard-ffmpeg/releases/tag/deckard-9.1-p2.1), [`deckard-9.1-p2`](https://github.com/timsoret/deckard-ffmpeg/releases/tag/deckard-9.1-p2), [`deckard-9.1-p1`](https://github.com/timsoret/deckard-ffmpeg/releases/tag/deckard-9.1-p1))
- **Clean Diff vs Upstream:** [`compare/release/9.1...deckard/9.1`](https://github.com/timsoret/deckard-ffmpeg/compare/release/9.1...deckard/9.1)
- **Standalone Benchmarks & Parity Suite:** [`bench/README.md`](bench/README.md)

---

## License & Corresponding Source (LGPL v2.1+)

This repository contains the customized FFmpeg source code (`deckard-ffmpeg`, branch `deckard/9.1`) dynamically linked by Deckard Player, configured with `--disable-gpl` and distributed under the **GNU Lesser General Public License, Version 2.1 or later** ([`COPYING.LGPLv2.1`](COPYING.LGPLv2.1)).

- **Upstream Base:** `release/9.1` (`0cad0744d7`)
- **Release Tag:** `deckard-9.1-p8`
- **Statically Linked Third-Party Dependencies:**
  - `dav1d` (commit `12da134`, BSD-2-Clause): https://code.videolan.org/videolan/dav1d — built with optional BSD-2-Clause patches [`patches/dav1d/0001-packed-2d-scan-descriptors.patch`](patches/dav1d/0001-packed-2d-scan-descriptors.patch) and [`patches/dav1d/0002-inline-msac-bool-equi.patch`](patches/dav1d/0002-inline-msac-bool-equi.patch) (applied automatically by `scripts/build_win64_msvc.ps1`)
  - `zlib-ng` (`2.3.3`, zlib License): https://github.com/zlib-ng/zlib-ng
- **Reproducing & Relinking:** Build compatible Windows x64 LGPL DLLs directly from this repository using [`scripts/build_win64_msvc.ps1`](scripts/build_win64_msvc.ps1) (or with the exact `./configure` flags reported by `ffmpeg.exe -buildconf`). Recipients may replace the Deckard Player FFmpeg `.dll` binaries (`avcodec-63.dll`, `avformat-63.dll`, `avutil-61.dll`, `swscale-10.dll`, `swresample-7.dll`, `avfilter-12.dll`) with modified LGPL builds for their own use.

---

## Complete Patch Stack (`release/9.1` -> `deckard-9.1-p8`)

All modifications are isolated as clean, atomic, upstreamable commits with zero public ABI breaks, zero GPL code, and runtime CPUID dispatch (zero global `/arch:AVX2`):

### Phase 1 (`deckard-9.1-p1`)
1. **`d637ff34b4` — `build: support --enable-lto (/GL + /LTCG) cleanly under MSVC toolchain`:** Enables whole-program LTCG under MSVC (`cl.exe` / `link.exe`) and adds minimal LGPL dead-code guards, paired with `dav1d` (`12da134`), `zlib-ng` (`2.3.3`), `/Brepro`, `/pathmap`, and runtime CPUID dispatch.
2. **`84b17cd338` — `avcodec/libdav1d: support dynamic skip_frame via OBU header filtering`:** Honors per-seek `AVCodecContext.skip_frame` (`AVDISCARD_NONREF..ALL`) after `libdav1d_init()` by tracking the active `Dav1dSequenceHeader` and parsing OBU uncompressed headers (`refresh_frame_flags`), reducing decoded frames per ~6.8 s long-GOP 4K AV1 exact seek from `164` to `6` while preserving 100% bit-exact reference slots.
3. **`f22117c895` — `avcodec/avformat: slash cold open, find_stream_info, and first-seek Cues latency`:** Adds `FF_CODEC_CAP_SKIP_FRAME_FILL_PARAM` to `h264dec`, skips `first_dts` probe wait on pre-indexed exact-BPS PCM streams, bulk-buffers MP4 index box reads (`stco`/`co64`/`stsc`/`stts`/`ctts`) + 32-bit `stsz` direct byteswap, adds O(1) sorted append in `ff_add_index_entry`, and adds a bounded direct EBML `Cues` scanner in `matroskadec.c`.
4. **`303a126591` — `avcodec/h264dec,dxva2,hwcontext_d3d11va: cut seek flush churn and E_PENDING stalls`:** Preserves `h264dec` context/tables/pools across `avcodec_flush_buffers` when geometry is unchanged, skips unused software MB/ER/refstruct setup under active hwaccel, replaces coarse Win32 `av_usleep(2000)` (~15.6 ms quantum) on `DecoderBeginFrame` `E_PENDING` with a high-resolution waitable timer, and fixes a `device_hwctx->unlock` leak on staging texture failure.
5. **`52bdfa8848` — `avutil/slicethread,avcodec/prores: guided batch dispatch, register AC decode, and AVX2 dual-block 10-bit IDCT`:** Separates hot atomics across 64-byte cache lines with two-phase batched dispatch in `libavutil/slicethread.c`, adds runtime-dispatched `ff_prores_idct_put2_10_avx2` processing two 8x8 10-bit blocks across 256-bit YMM registers, replaces per-block clear loops with `memset`, and caches AC bitstream state in local registers.

### Phase 2 (`deckard-9.1-p2` -> `deckard-9.1-p2.4`)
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
16. **`5b04f9dc1d` — `swscale/x86: add AVX2 10/12-bit hscale, 2:1 bilinear streaming fast path, and yuv2planeX_8`:** Adds gather-free AVX2 `ff_hscale{10,12}to15_{4,8}_avx2` for 10/12-bit horizontal scaling, a per-tap-verified contiguous 2:1 `[1,3,3,1]/8` streaming bilinear downscaler (`ff_hscale10to15_4_half_avx2`), and 16-wide full-YMM `ff_yuv2planeX_8_avx2` with exact byte-safe tails for semi-planar `NV12`/`NV21` and `SWS_BITEXACT` 8-bit luma output — dropping `4K_420p10 -> 1080p_NV12` to `2.93 ms` (`1.72x` faster than both FFmpeg 8.1 and 9.1) while boosting 10/12-bit bicubic RGB/P010LE paths by an additional `15-25%`.
17. **`096819f2d8` — `bench,scripts: guard pre-flush stale frames, expand 40-case swscale parity, and harden PGO relink key`:** Rejects pre-flush ghost frames in `bench_ffmpeg.cpp` (reporting `stale_dropped=N`, catching upstream FFmpeg 8.1's un-flushed HEVC output FIFO bug fixed in `2df6dab386`), expands `bench_swscale.cpp` to 40 strict parity cases including full 4K -> 1080p NV12, and hashes PGO mode, `-NoPgoAggressive`, linker flags, and `.pgd` files in `scripts/build_win64_msvc.ps1`.
18. **`9b8b05a89b` — `swscale/x86: fused pure-AVX2 half-chroma RGB32 kernel (16 px/iter)`:** Replaces the 2-pass stack-buffered vertical filter + scalar LUT loop in `yuv2rgbx32_X_avx2()` with a fused 16-pixel/iter pure-AVX2 kernel (`ff_yuv2{bgrx,rgbx,xbgr,xrgb}32_half_X_avx2`) using 256-bit vertical luma loads and exact algebraic integer arithmetic mirroring `y_table32[]` bit-for-bit (`0` diffs vs C and non-AVX2 across all 4 RGB32 formats), completing a 9/9 `libswscale` sweep over official BtbN GCC 16.2.0.

### Phase 3 (`deckard-9.1-p3`)
19. **`4b83a9b0a7` — `avcodec/hevc,h2645: reciprocal-LUT CABAC bypass, hwaccel array bypass, O(1) NALFF non-ref skip`:** Replaces 64-bit integer `DIV` (`x / r`, `x % r`) in `hevc/cabac.c` with an exact 0-error 1 KB `hevc_cabac_inv_range[256]` reciprocal LUT, defers per-frame `memset`s (`2.6–10.4 MB/frame`) past `ff_thread_finish_setup()`, skips `pic_arrays_init`/`tab_mvf_pool`/`memset`s completely under active `hwaccel` (`-130 to -800 MB` RAM), skips `is_pcm` `memset` when PCM is disabled, and adds O(1) NALFF non-ref skip (`H2645_FLAG_SKIP_NONREF`) in `h2645_parse.c`.
20. **`229328f473` — `avcodec,avutil: waiter-aware ThreadProgress/pthread_frame and GSS spin-wake slicethread`:** Adds Dekker-fenced waiter-aware `atomic_int min_awaited` + 64B cache-line padding to `ThreadProgress` and `progress_waiters` + 64B padding to `pthread_frame.c` (eliminating zero-waiter lock/broadcast storms), and upgrades `libavutil/slicethread.c` with 64B-padded `WorkerContext`, Guided Self-Scheduling (`16 -> 1`), and an adaptive spin-wake `dispatch_epoch` barrier. Together with Patch 19, beats official BtbN GCC 16.2.0 (even with GNU inline CABAC asm) on 4K60 HEVC 10-bit SW (`156.4` vs `143.8 fps`, `+8.8%`) and 8K60 HEVC 10-bit SW (`38.5` vs `38.0 fps`, exact seek `526.0` vs `571.8 ms`).
21. **`bbd3c87b16` — `avformat/mov,avcodec: preserve RLE tts_data, O(1)/O(log N) mov_seek_stream, and SKIP_FRAME_FILL_PARAM for libdav1d/vp9/dnxhd`:** Preserves compact RLE `tts_data` when `!ctts` (with lazy flat-expansion guard for hybrid `moov+moof`), adds O(1) single-run `tts` seek and O(log N) binary search for `open_key_samples` & lazy `stsc_first_sample[]` (`5x` faster `av_seek_frame` on 25+ GB MP4s), and adds `FF_CODEC_CAP_SKIP_FRAME_FILL_PARAM` to `libdav1d`, `vp9`, and `dnxhd` (`9.3x` faster DNxHR MOV cold open).
22. **`af2a0afa0c` — `avcodec/libdav1d,dav1d: inline scalar MSAC bool_equi/bools and skip film grain on discarded seek frames`:** Ships BSD-2-Clause `patches/dav1d/0002-inline-msac-bool-equi.patch` (inline 10-op scalar `dav1d_msac_decode_bool_equi_inline` + register-cached `bools`), and opens `dav1d` with `s.apply_grain = 0` so `libdav1d.c` applies display-only film-grain synthesis lazily via standard public `dav1d_apply_grain()` ONLY on non-discarded frames (portable across Windows/Linux/macOS with zero `dav1d` ABI changes) — pushing 4K60 AV1 SW 1T to `35.88` vs `34.53 fps` and 8K60 AV1 SW to `100.3` vs `88.5 fps` (`+13.3%`, `1.72x` exact seek).
23. **`2e5de03bcb` — `libswscale: AVX2 streaming 1:1/2:1/1:2 and X4 10/12-bit hscale, P010/P012/P016 AVX2 input, and MT sws_scale()`:** Adds pure-AVX2 1:1 identity (`32 px/iter`), 2:1 streaming 8/12-tap bicubic & Lanczos, 1:2 period-2 chroma upsample, and general arbitrary-tap `X4` 10/12-bit horizontal scaling kernels (killing SSSE3 fallback — `4K 10b -> 1080p BGRA Lanczos` drops to `5.91 ms` / `169.3 fps` = `5.45x` vs BtbN!), AVX2 `P010LE`/`P012LE`/`P016LE` input readers (`2.12x` E2E on `4K P010LE -> 1080p BGRA`), and multi-threaded full-frame `sws_scale()` dispatch (`40/40` parity PASS, `0` diffs, `0` OOB).
24. **`95c4162d67` — `avcodec/prores: horizontal chroma pairing, 8-row strips, and zero-memset consume-and-zero IDCT`:** Adds `ff_prores_idct_put2h_{10,12}_avx2` writing two horizontal 8x8 blocks (32B contiguous rows) while clearing both source coefficient blocks in-place right after reading them, reorders luma & chroma output into 2 contiguous 8-row strips, and reuses persistent 8 KB/thread L1D-hot scratch across luma and chroma (eliminating `12.2 MB/frame` of `memset` on 8K 4444 and killing `__chkstk` probes) — reaching `119.3 fps` (`+62.1%`) on 8K ProRes 422 HQ and `86.7 fps` (`+57.4%`) on 8K ProRes 4444 12-bit.
25. **`96f7671f9b` — `avformat/matroska,file: O(log N) Cue-less MKV seek, SimpleBlock skip, direct delivery, and lock-free pread/ReadFile`:** Caches `fstat()` size (0-syscall `AVSEEK_SIZE`), tracks logical `read_pos` for 0-syscall `file_seek()` and 1-syscall lock-free Win32 `ReadFile(OVERLAPPED)` / POSIX `pread()` in `file.c`; adds inline 1-byte EBML track-number fast path (skipping 240B stack `FFIOContext` `memset`), direct single-frame packet delivery bypassing `matroska->queue`, header-peek `SimpleBlock` fast-skip via `avio_skip()`, and O(log N) Cluster-synced binary search (`0x1F43B675` + `0xE7`) for Cue-less, partial-Cue, and tail-end MKV/WebM seeks (`120.9 -> 14.5 ms` = `8.34x` E2E / `>40x` pure seek on Cue-less 140 MB 4K60 HEVC MKV).

### Phase 4 (`deckard-9.1-p4`)
26. **`674eccb29f` — `aarch64/neon: add 10/12-bit ProRes IDCT and P010LE/P012LE/P016LE swscale input`:** Adds the first AArch64 NEON ProRes IDCT assembly in FFmpeg (`ff_prores_idct_put_10_neon` and `ff_prores_idct_put_12_neon` in `libavcodec/aarch64/proresdsp_neon.S`, zero stack spills, full 8x8 transpose + parallel 8-row/8-col NEON IDCT, branchless bit-exact 12-bit DC shortcut) — verified bit-exact on real Apple Silicon (`macos-15` CI) at **`3.67x`** (`104.9 -> 28.1 ns`, 10-bit) and **`2.78x`** (`88.0 -> 31.7 ns`, 12-bit) vs C; adds 16-px/iter `LD2` NEON `P010LE`/`P012LE`/`P016LE` `swscale` input readers (`libswscale/aarch64/input.S`) verified bit-exact vs C on Apple Silicon.
27. **`921b7a65ca` — `x86/hevc: add 256-bit YMM AVX2 16x16 and 32x32 8/10-bit IDCT honoring col_limit`:** Implements `ff_hevc_idct_16x16_{8,10}_avx2` and `ff_hevc_idct_32x32_{8,10}_avx2` processing 8 columns/iter in-lane with 8x8 YMM tile transposes and pass-1 `col_limit` trailing-strip skipping — **`1.70x`** faster than upstream AVX (`16.21x` vs C) on `16x16` and **`1.65x`** faster (`20.55x` vs C) on `32x32` in Linux x86_64 `checkasm --bench`, adding `+3.3%` pure per-core 4K60 HEVC HDR10 gain over `p3`.
28. **`8f98b7baed` — `vp9/d3d11va: gate Vulkan-only CBS parsing, fast-skip show_existing_frame, and user-mode D3D11VA lock`:** Lazily initializes and invokes `ff_cbs_read_packet` in `libavcodec/vp9.c` only when Vulkan hwaccel is active (eliminating redundant bitstream re-parsing and refstruct allocations on 100% of SW/D3D11VA/DXVA2/VAAPI/VideoToolbox VP9 frames), fast-skips `show_existing_frame` await/output under `AVDISCARD_NONREF`, replaces the default D3D11VA kernel `CreateMutex` lock with a user-mode recursive `CRITICAL_SECTION` (spin count `4000`) + cached staging `D3D11_TEXTURE2D_DESC`, and prunes unused software `aac`/`mpeg4` encoders from Win64 builds (`-377 KB`).
29. **`037a1aa19c` — `x86/dnxhd: add 256-bit dual-block AVX2 simple_idct{10,12}_put2 and fused AC decode`:** Adds `ff_simple_idct{10,12}_put2_avx2` in `libavcodec/x86/simple_idct10.asm` (two 8x8 blocks simultaneously in 256-bit YMM, half the even-butterfly multiplies, fused block zeroing on exit) plus 11-bit AC/run VLC tables and branchless precomputed per-qscale dequant addends in `libavcodec/dnxhddec.c` — delivering `+12.6%` 1T / `+55.7%` MT (`265.9 fps`) on 4K DNxHR HQX 10-bit and `+19.4%` 1T / `+35.6%` MT (`176.3 fps`) on 4K DNxHR 4:4:4 10-bit vs BtbN GCC 16.2.0.
30. **`cc960e6463` — `vp9: prevent MSVC PGO stack overflow and shrink avcodec binary by 294 KB`:** Marks `mc_{luma,chroma}_{unscaled,scaled}` in `libavcodec/vp9recon.c` `av_noinline` and hoists `uint8_t cache[1024]` in `libavcodec/vp9block.c`, eliminating a 1.01 MB (`0xFD090`) MSVC `/USEPROFILE,AGGRESSIVE` indirect-call devirtualization stack overflow in `inter_pred_8bpp` while cutting **294 KB** of duplicated inline code from `avcodec-63.dll` (total Win64 LGPL DLL footprint down to **`10.11 MiB`**, `-12.5%` vs stock MSVC 9.1).

### Phase 5 (`deckard-9.1-p5`)
31. **`c6173bd974` — `x86/h264qpel: add 256-bit YMM AVX2 8-bit/10-bit qpel16 and fused qpel8_v_l2`:** Adds 64 runtime-dispatched AVX2 H.264 motion-compensation kernels (all 30 8-bit `qpel16` + all 30 10-bit `qpel16` `mc01..mc33` in 256-bit YMM, plus 4 pure-XMM VEX fused `qpel8_v_lowpass_l2` `mc01/03` eliminating stack temp round-trips). Verified bit-exact in unmodified Linux x86_64 GCC `checkasm --test=h264qpel --bench` (Intel Xeon 6975P-C, zero PGO) at **`1.56x–1.99x`** (8-bit) and **`1.93x–2.43x`** (10-bit) faster than upstream hand-written SSSE3/SSE2 assembly (`mc00_10` and 2-row-packed `qpel8_h/hv2` were empirically pruned for zero regressions).
32. **`eaa640b5f0` — `x86/h264dsp: add AVX2 10-bit v_deblock, 10-bit idct8, and 8-bit idct8_dc/add4`:** Adds single-pass 256-bit YMM 10-bit `deblock_v_luma_10_avx2` (`34.2 -> 24.2`, **`1.41x`** vs AVX), zero-stack-spill 256-bit YMM 10-bit `idct8_add_10_avx2` (`67.2 -> 63.1`, **`1.07x`** vs AVX), pure-XMM 8-bit `idct8_dc_add_8_avx2` (`10.2 -> 5.0`, **`2.04x`** vs 1997 MMXEXT), and dual-block 256-bit YMM 8-bit `idct8_add4_8_avx2`. Zero-PGO identical-binary real 4K H.264 8-bit `-threads 1` decode: **`+2.1%`** on Linux GCC Xeon 6975P-C (`jf_4k_avc_40m.mp4`) and **`+7.0%`** on Win64 Intel i7-7800X (100 Mbps 4K H.264), bit-exact SHA-256 parity. See [`patches/upstream/UPSTREAMING.md`](patches/upstream/UPSTREAMING.md) for all 5 standalone upstreamable patches.

### Phase 6 (`deckard-9.1-p6`)
33. **`6365435f29` — `build: enable LGPL vc1/wmv3 decoders, vc1 parser, and D3D11VA/D3D12VA/DXVA2 hwaccels`:** Enables native strictly-LGPL-2.1+ Blu-ray `vc1` (`WVC1`) and `wmv3` decoders (sharing 100% of VC-1's object code), `vc1` parser, and all 8 `vc1`/`wmv3` `d3d11va`/`d3d11va2`/`d3d12va`/`dxva2` hardware accelerators (`+123.3 KiB` compressed ZIP, `10.46 MiB` total uncompressed 6-DLL footprint).

### Phase 7 (`deckard-9.1-p7` — Same-ISA AVX2-vs-AVX2 Proof, Zero PGO)
34. **`ed274a30ce` — `x86/h2656_sao: optimize AVX2 8/10/12-bit SAO band and edge filters via vpshufb LUTs`:** Beats upstream HEVC + VVC `INIT_YMM avx2` SAO across **35/35 kernels** (`127/127` `checkasm` PASS) on identical Linux GCC Intel Xeon 6975P-C (zero PGO): up to **`3.74x`** (`vvc_sao_band_128_8`), **`3.67x`** (`hevc_sao_band_16_8`), **`3.49x`** (`hevc_sao_band_64_8`), **`2.59x`** (`hevc_sao_edge_64_10`), **`2.56x`** (`vvc_sao_edge_128_10`), **`1.81x`** (`hevc_sao_band_32_12`), **`1.26x`** (`vvc_sao_edge_64_8`).
35. **`6cc236dd2a` — `x86/vvc/alf: pair ALF taps via distributive pmaddwd to halve multiplies and shuffles in AVX2`:** Beats upstream 2023–2024 VVC (H.266) `INIT_YMM avx2` Adaptive Loop Filter across **24/24 kernels** (`3,264/3,264` `checkasm` PASS) at **`1.25x–1.36x`** on Xeon 6975P-C (**`1.20x–1.66x`** on Skylake-X) by halving `vpmaddwd` multiplies (`24->12` luma / `12->6` chroma) and cutting port-5 shuffles (`60->24` luma / `30->9` chroma).
36. **`9ecdd5bb88` — `x86/h2656_inter,hevc/mc: eliminate redundant AVX2 SBUTTERFLY and cross-lane shuffles via even/odd filtering`:** Beats upstream HEVC + VVC `INIT_YMM avx2` MC (`4,310/4,310` `checkasm` PASS) at up to **`1.48x`** (`qpel_bi_h32_8`, `qpel_h32_8`), **`1.44x`** (`qpel_bi_hv16_10`), **`1.41x`** (`epel_bi_h32_8`), **`1.39x`** (`epel_bi_h16_10`), **`1.33x`** (`qpel_bi_h16_10`; **`1.50x`** Skylake-X), and **`1.32x`** (`qpel_bi_v32_8`), delivering **`+1.93%`** (4K60 HEVC 10-bit HDR10) and **`+1.29%`** (4K60 HEVC 8-bit) end-to-end 1T speedups on real footage with zero PGO on Linux GCC.
37. **`27fcd088f0` — `x86/vp9mc: optimize AVX2 8-tap H (zero-SBUTTERFLY even/odd) and V (2-row sliding window)`:** Beats Ronald S. Bultje's VP9 `INIT_YMM avx2` MC (`486/486` `checkasm` PASS) at up to **`1.29x`** (`avg_32h_8bpp`), **`1.28x`** (`put_32v_8bpp`, `avg_64h_8bpp`), **`1.25x`** (`put_32hv_8bpp`), **`1.18x`** (`put_32v_10bpp`), and **`1.17x`** (`put_32v_12bpp`), solving upstream's `; FIXME maybe reuse loads from previous rows` with 8× fewer L1D reads.

### Phase 8 (`deckard-9.1-p8` — "Hall of Fame" Same-ISA AVX2-vs-AVX2 Wave, Zero PGO)
38. **`7fab8f8027` — `x86/vp9dsp: optimize AVX2 32x32 TM intra, DC-only, and sparse 8x8/32x32 IDCTs`:** Beats Henrik Gramner's Sep 2025 / Ronald S. Bultje's VP9 AVX2 (`1,144/1,144` PASS): **`3.96x`** Zen 4 / **`3.68x`** Zen 5 / **`3.97x`** Skylake-X on `32x32_sub2` (rank-1 separable 32×32 IDCT), **`1.58x`** on `8x8_sub2`/`sub4` (pure-`pmulhrsw`), **`1.38x`** (`1.73x` Skylake-X) on `32x32_sub1`, **`1.22x`** (`1.42x` Skylake-X) on `16x16_sub1` (2-byte `vpbroadcastw [cq]` eliminating 16-byte STLF stalls), and **`1.22x`** (`1.38x` Skylake-X) on `tm_32x32`.
39. **`9ff6a9c139` — `x86/h264pred: optimize pred16x16_tm_vp8_8_avx2 with 8-bit saturated arithmetic`:** Branchless 8-bit `paddusb`/`psubusb` in 128-bit AVX2 XMM (zero `vzeroupper`, zero Win64 callee saves, 3× fewer port-5 shuffles) — **`2.19x`** Skylake-X, **`1.29x`** Zen 4, **`1.27x`** Zen 5 (`94/94` PASS).
40. **`737d9615e4` — `x86/hevc/mc: sliding-pair vertical pipeline for AVX2 bi-pred EPEL/QPEL`:** 2-row interleaved sliding-pair vertical pipeline replacing 4–8× per-row window reloads across all 16 vertical bi-pred HEVC AVX2 kernels — **`1.15x–1.69x`** Skylake-X, **`1.16x–1.54x`** Zen 4, **`1.13x–1.55x`** Zen 5 (`1,059/1,059` PASS), pushing Zero-PGO Linux GCC real 4K60 HEVC 1T decode to **`+6.81%`** (Zen 4 HDR10) and **`+4.04%`** (Zen 5 8-bit).
41. **`8bc9dbf7ed` — `x86/apv_dsp: replace Pass-2 vphaddd matrix multiply with butterfly and 2-row dequant`:** Beats 2025–2026 Samsung APV AVX2 (`1/1` PASS) via 2-row 32B dequant with 1-uop `vpsravd`/`vpsllvd` (killing 24 port-5 uops) and in-lane transpose butterfly eliminating 24× `vphaddd` — **`1.32x`** Skylake-X, **`1.30x`** Zen 4, **`1.24x`** Zen 5.
42. **`8bae147a4b` — `x86/bitpacked: 2-load direct-deinterleave AVX2 unpack_yuv422p10`:** Beats Devin Heitmueller's 2026 RFC 4175 AVX2 (`2/2` PASS) via 2 overlapping 32B loads (0 over-read) and `por` merge cutting port-5 shuffles `16 -> 5` — **`2.60x`** Skylake-X, **`1.87x`** Zen 4, **`1.67x`** Zen 5.
43. **`b0de7161ba` — `x86/vc1dsp: eliminate STLF stalls and middle vpermq in vc1_inv_trans_8x8_avx2`:** Beats Marcos Ashton Iglesias's Sep 2026 VC-1 AVX2 (`73/73` PASS) by eliminating stack STLF stalls and cross-lane `vpermq` — **`1.22x`** Skylake-X, **`1.19x`** Zen 4, **`1.16x`** Zen 5.
44. **`ba3de4eb52` — `x86/swscale: eliminate unpack/pack in U8 SCALE via direct packed pmullw`:** Beats Niklas Haas's 2025–2026 `libswscale` `ops_int.asm` (`731/731` PASS), collapsing 38 insns to 4 `pmullw` with 0 shuffles — **`1.31x`** Zen 4, **`1.19x`** Skylake-X, **`1.12x`** Zen 5 E2E incl. read+write.
45. **`1e34fe992a` — `x86/vvc/sad: unrolled 16-bit psubw/pabsw/paddw tree with zero callee saves`:** Beats Stone Chen's 2024 VVC DMVR SAD AVX2 (`3,251/3,251` PASS) — **`2.31x`** `sad_16x16` Zen 5 (**`2.17x`** Zen 4, **`1.92x`** Skylake-X), **`2.01x`** `sad_16x8`, **`1.37x`** `sad_8x16`.
46. **`8b85937a6d` — `x86/vvc/intra: hoist planar shifts, fold B_const, and use pmulhrsw in AVX2 planar`:** Beats 2025–2026 VVC 8-bit planar AVX2 (`35/35` PASS, incl. `h==1` ISP guard) — up to **`1.89x`** `64x64` Skylake-X (**`1.69x`** Zen 4, **`1.57x`** `32x32` Zen 5).
47. **`b60ea1e445` — `x86/vvc/alf: 32x2 zero-unpack 8-bit gradient and 16-bit row-sum classify AVX2`:** Beats Nuo Mi & Wu Jianhua's 2024 VVC ALF classify AVX2 (`3,264/3,264` PASS), cutting 8-bit port-5 shuffles `58 -> 13` and replacing 4× `phaddw` with `pmaddwd+packusdw` — **`1.67x`** Skylake-X, **`1.41x`** Zen 4, **`1.39x`** Zen 5 (`128x128_8`).
48. **`a0e1e6e621` — `x86/vf_gblur: 8-strip 0-ULP verti_slice and zero-spill prefix-scan horiz_slice`:** Beats Intel / Wu Jianhua's `vf_gblur` AVX2 & AVX-512 (`8/8` PASS, **0-ULP IEEE-754 exact**) via 8-strip column interleaving hiding the 8-cycle `mulps+addps` recurrence + 24-shuffle zero-spill prefix-scan `horiz_slice` — **`16.07x`** `verti_slice_avx2` & **`6.09x`** `verti_slice_avx512` & **`1.93x`** `horiz_slice_avx2` on AMD Zen 5 (**`9.61x`** Zen 4; **`5.40x`** AVX2 / **`2.85x`** AVX-512 on Skylake-X).
49. **`e627e73c4c` — `x86/vf_blend: zero-shuffle native-width 8/16-bit AVX2 for blend modes`:** Beats Paul B Mahol / Henrik Gramner / Jokyo Images's `vf_blend` AVX2 (`65/65` PASS) via native-width 0-shuffle 8/16-bit algebra (`psubs(a^MID,b^MID)^MID`, `psubus|psubus`, `((a*b+1)*257)>>16`, 2-op `paddusb+pcmpeqb` `hardmix`) + `ALIGN 32` 2× unroll + VEX-folded loads — up to **`2.95x`** `grainextract`, **`2.92x`** `extremity`, **`2.15x`** `negation_16`, **`1.45x`** `hardmix`, **`1.43x`** `screen` on Zen 5 (**`1.21x–2.10x`** on Skylake-X).
50. **`9e388ec2de` — `build(win64): enable LGPL cfhd, utvideo, and jpeg2000 mezzanine decoders`:** Enables native LGPL-2.1+ GoPro CineForm (`cfhd`), UtVideo (`utvideo`), and JPEG 2000 (`jpeg2000` decoder, parser, and `image_j2k_pipe` demuxer) in the Win64 SDK. All 20 standalone upstream patches (`0001`–`0020`) are documented in [`patches/upstream/UPSTREAMING.md`](patches/upstream/UPSTREAMING.md).

### Build & Profile-Guided Optimization (`scripts/build_win64_msvc.ps1`)
- Per-DLL `/GENPROFILE:PGD=...` -> multi-workload training -> `/USEPROFILE:PGD=...,AGGRESSIVE`.
- Using `,AGGRESSIVE` is critical for large multi-codec DLLs like `avcodec-63.dll`: under default `/USEPROFILE`, MSVC's speed budget compiled only 0.73% of `avcodec` functions for speed and downgraded the rest to `/Os`. `,AGGRESSIVE` expands speed optimization across ~49% of `avcodec` functions, eliminating regressions while still shrinking the 6-DLL footprint by `-8.0%` vs stock FFmpeg 9.1.

---

## Verified Phase 2.2 Benchmarks (3-Way Interleaved 5-Run Medians, Windows x64 — Zero Regressions)

Hardware: **Intel Core i7-7800X (6C/12T @ 3.5 GHz), NVIDIA GTX 1070 (D3D11VA, locked P0 boost), Windows 10 x64**.  
Baselines: **Official LGPL FFmpeg 8.1** (`avcodec-62`) and **Stock MSVC `-O2` FFmpeg `release/9.1` (`0cad0744d7`) + `dav1d 1.5.5` + `zlib 1.3.1`**.

### Cinema Playback, Cold Open, Scrubbing, AV1 & ProRes

| Clip Profile | Metric | FFmpeg 8.1 | FFmpeg 9.1 | `deckard-9.1-p2.2` (PGO) | Improvement (vs 9.1 / vs 8.1) |
|---|---|---:|---:|---:|---:|
| 4K H.264 MP4 (199 MB, D3D11VA) | `OPEN+FSI` / `KF` / `EXACT` / `BACK` | `103.55` / `18.08` / `43.06` / `76.21 ms` | `105.78` / `17.02` / `42.62` / `75.59 ms` | **`3.16`** / **`14.30`** / **`39.19`** / **`71.42 ms`** | **`33.5x`** / **`32.8x`** Open |
| 60.8 GB 4K HEVC 10-bit HDR MKV (D3D11VA) | `OPEN+FSI` / `KF` / `BACK` / `SEQ` | `12.51` / `13.54` / `73.82* ms` / `168.3 fps` | `8.95` / `12.97` / `73.71 ms` / `167.8 fps` | **`4.88`** / **`12.92`** / **`73.65 ms`** / **`167.8 fps`** | **`1.83x`** / **`2.56x`** Open |
| 26.4 GB 2K H.264 MP4 (181k index entries) | `OPEN+FSI` / `KF` / `EXACT` / `BACK` | `67.10` / `4.83` / `21.08` / `28.06 ms` | `51.09` / `4.39` / `18.96` / `32.44 ms` | **`18.86`** / **`2.99`** / **`15.63`** / **`21.52 ms`** | **`2.71x`** / **`3.56x`** Open |
| 13.9 GB 1080p H.264 MKV (D3D11VA) | `OPEN+FSI` / `KF` / `EXACT` / `SEQ` | `33.42` / `5.28` / `15.56 ms` / `631.7 fps` | `24.99` / `5.10` / `16.54 ms` / `600.8 fps` | **`2.67`** / **`2.47`** / **`8.21 ms`** / **`634.3 fps`** | **`9.36x`** / **`12.5x`** Open |
| 10.3 GB 4K H.264 Long-GOP MKV (~6.7 s GOP) | `OPEN+FSI` / `KF` / `EXACT` / `BACK` | `9.07` / `7.69` / `512.96` / `197.10 ms` | `8.91` / `6.74` / `517.26` / `192.65 ms` | **`0.97`** / **`5.17`** / **`511.86`** / **`186.25 ms`** | **`9.19x`** / **`9.35x`** Open |
| 15.5 GB 4K 10-bit AV1 HDR MKV (~6.8 s GOP, SW) | `EXACT_SEEK` / `BACK_SCRUB` / `SEQ` | `1247.9` / `1116.6 ms` / `61.9 fps` | `2310.5` / `953.1 ms` / `70.5 fps` | **`577.5`** / **`471.8 ms`** / **`75.8 fps`** | **`4.00x`** / **`2.16x`** Exact |
| 1080p ProRes 422 HQ MOV (4.1 GB) | `SEQ` / `KF` / `EXACT` / `BACK` | `1315.97 fps` / `2.16` / `4.53` / `2.20 ms` | `1378.26 fps` / `2.04` / `3.77` / `2.04 ms` | **`1834.99 fps`** / **`1.32`** / **`2.65`** / **`1.21 ms`** | **`+33.1%`** / **`+39.4%`** |
| 4K ProRes 422 HQ MOV (3840x2160) | `SEQ` / `KF` / `EXACT` / `BACK` | `245.52 fps` / `3.80` / `7.26` / `3.84 ms` | `246.11 fps` / `4.37` / `7.65` / `3.86 ms` | **`376.74 fps`** / **`2.62`** / **`4.75`** / **`2.51 ms`** | **`+53.1%`** / **`+53.4%`** |
| 8K ProRes 422 HQ MOV (7680x4320) | `SEQ` / `KF` / `EXACT` / `BACK` | `56.13 fps` / `16.14` / `33.58` / `17.45 ms` | `59.03 fps` / `17.16` / `33.44` / `18.72 ms` | **`105.32 fps`** / **`9.57`** / **`20.71`** / **`10.06 ms`** | **`+78.4%`** / **`+87.6%`** |
| 8K ProRes 4444 12-bit MOV (7680x4320) | `SEQ` / `KF` / `EXACT` / `BACK` | `24.63 fps` / `44.57` / `50.05` / `43.42 ms` | `36.32 fps` / `24.14` / `25.26` / `23.84 ms` | **`60.03 fps`** / **`17.18`** / **`17.91`** / **`18.81 ms`** | **`+65.3%`** / **`+143.7%`** |

### 4K 10/12-bit `libswscale` Single-Threaded Benchmarks (9/9 Faster vs Both 8.1 & 9.1)

| Conversion Path (`bench_swscale.exe`) | FFmpeg 8.1 | FFmpeg 9.1 | `deckard-9.1-p2.2` | Speedup (vs 9.1 / vs 8.1) |
|---|---:|---:|---:|---:|
| `1080p YUV420P10LE -> 4K BGRA` (full-chroma bilinear, `_full_2`) | `54.25 ms` | `52.23 ms` | **`10.06 ms`** (`99.4 fps`) | **`5.19x`** / **`5.39x`** |
| `4K YUV420P10LE -> 4K BGRA` (full-chroma bilinear, `_full_1`) | `54.29 ms` | `54.36 ms` | **`13.33 ms`** (`75.0 fps`) | **`4.08x`** / **`4.07x`** |
| `4K YUV420P10LE -> 1080p BGRA` (full-chroma bicubic, `_full_X`) | `26.39 ms` | `26.27 ms` | **`6.81 ms`** (`146.8 fps`) | **`3.86x`** / **`3.87x`** |
| `4K YUV444P12LE -> 1080p BGRA` (full-chroma bicubic, `_full_X`) | `39.63 ms` | `39.09 ms` | **`11.21 ms`** (`89.2 fps`) | **`3.49x`** / **`3.54x`** |
| `4K YUV420P10LE -> 1080p BGRA` (full-chroma Lanczos, `_full_X`) | `32.44 ms` | `33.18 ms` | **`9.58 ms`** (`104.4 fps`) | **`3.46x`** / **`3.39x`** |
| `4K YUV422P10LE -> 1080p P010LE` (bicubic) | `26.86 ms` | `26.59 ms` | **`7.85 ms`** (`127.4 fps`) | **`3.39x`** / **`3.42x`** |
| `4K YUV420P10LE -> 4K P010LE` (unscaled) | `7.78 ms` | `7.83 ms` | **`3.26 ms`** (`306.7 fps`) | **`2.40x`** / **`2.39x`** |
| `4K YUV420P10LE -> 1080p BGRA` (half-chroma bicubic, `yuv2rgbx32_half_X`) | `15.52 ms` | `15.46 ms` | **`6.36 ms`** (`157.1 fps`) | **`2.43x`** / **`2.44x`** (`1.20x` vs BtbN GCC `7.61 ms`) |
| `4K YUV420P10LE -> 1080p NV12` (bilinear, full AVX2) | `5.05 ms` *(corrupt + OOB)* | `5.05 ms` *(corrupt + OOB)* | **`2.93 ms`** (`341.3 fps`, `0` diffs, `0` OOB) | **`1.72x`** / **`1.72x`** + Fixed |

### Phase 4 Verified Benchmarks (`deckard-9.1-p4`, Real Footage & Cross-Platform CI)

- **Apple Silicon (`macos-15` M1, ARM64 Clang `checkasm --bench`):**
  - `prores_idct_put_10_neon`: `104.9 ns` (C) -> **`28.1 ns`** (**`3.67x`**)
  - `prores_idct_put_12_neon`: `88.0 ns` (C) -> **`31.7 ns`** (**`2.78x`**; `29.9 ns` on repeat run)
  - `P010LE` / `P012LE` / `P016LE` NEON `swscale` inputs: **3/3 bit-exact SHA-256 parity PASS**
- **Linux x86_64 (`checkasm --bench`):**
  - `hevc_idct_16x16_8` / `16x16_10`: `373.5` / `373.2` (AVX) -> **`219.3`** / **`219.9`** (AVX2, **`1.70x`** vs AVX, **`15.99x`** / **`16.21x`** vs C)
  - `hevc_idct_32x32_8` / `32x32_10`: `2058.5` / `2052.4` (AVX) -> **`1238.1`** / **`1241.2`** (AVX2, **`1.66x`** / **`1.65x`** vs AVX, **`20.92x`** / **`20.55x`** vs C)
- **Windows x64 Real Footage (`deckard-9.1-p4` PGO-AGGRESSIVE, exact FNV-64 across every clip):**
  - **4K DNxHR HQX 10-bit:** `170.7 fps` (BtbN) / `240.0 fps` (`p3`) -> **`265.9 fps`** (**`+55.7%`** vs BtbN, **`+10.8%`** vs `p3`); 1T kernel CPU-time `19.1` -> **`21.5 cpu-fps`** (**`+12.6%`**)
  - **4K DNxHR 4:4:4 10-bit:** `130.0 fps` (BtbN) / `140.1 fps` (`p3`) -> **`176.3 fps`** (**`+35.6%`** vs BtbN, **`+25.8%`** vs `p3`); 1T kernel CPU-time `11.9` -> **`14.2 cpu-fps`** (**`+19.4%`**)
  - **FATE DNxHR HQX 12-bit:** `989.7 fps` (BtbN) -> **`1,093.5 fps`** (**`+10.5%`**)
  - **1080p60 VP9 WebM (*Big Buck Bunny*):** 1T kernel CPU-time `186.4` -> **`200.0 cpu-fps`** (**`+7.3%`** vs BtbN, **`+5.2%`** vs `p3`), MT SW clean idle **`1,773.5 fps`** vs `1,548.5 fps` BtbN (**`+14.5%`**), D3D11VA Cold Open `3.21 -> 1.29 ms` (**`2.49x`**)
  - **4K60 / 8K60 HEVC 10-bit HDR10 SW:** **`+3.3%`** / **`+1.7%`** 1T kernel CPU-fps over `p3` (FNV-64 exact)

### Binary Footprint, Parity & PE Hardening (`deckard-9.1-p4`)

- **Total 6-DLL Footprint (`avcodec`, `avformat`, `avutil`, `swscale`, `swresample`, `avfilter`):** **`10.11 MiB` (`10,599,424 B`, `avcodec-63.dll = 7,345,664 B`)** PGO-AGGRESSIVE vs Stock MSVC FFmpeg 9.1 `11.55 MiB` (`12,102,144 B`) — **`-12.5%` (`-1.44 MiB`)**, `-3.9%` vs `p3` (`10.52 MiB`), and `~8.8x` smaller than BtbN GCC, after pruning unused software `aac`/`mpeg4` encoders (`-377 KB`) and fixing the MSVC `/USEPROFILE,AGGRESSIVE` `vp9recon.c` `1.01 MB` stack-frame inlining blowup (`-294 KB`).
- **Bit-Exact Parity & `checkasm`:** **3/3 GREEN CI** (`Windows x64`, `Linux x86_64`, `macOS Apple Silicon M1`), `40/40` `libswscale` parity + canary overrun checks (`0` diffs, `0` OOB vs `29/40` on official BtbN GCC 9.1 which has `290,059` UV pixel diffs on 4K -> 1080p NV12 and up to `151` OOB bytes), `5/5` x86 + `3/3` ARM64 end-to-end `ffmpeg` scale SHA-256 parity (`-cpuflags 0` pure C vs full SIMD), and `100%` bit-exact FNV-64 pixel hashes across the entire public & cinema corpus.
- **Full Research Catalog & Empirical Rejections:** See [`RESEARCH.md`](RESEARCH.md) for all 28 first-principles findings, empirically disproved hypotheses, upstream bugs uncovered, and the open Phase 5 roadmap.
- **Security & Reproducibility:** `0` local path or `.pdb` leaks (vs `228` in stock MSVC builds), `/DYNAMICBASE`, `/HIGHENTROPYVA`, `/NXCOMPAT`, `/Brepro=True`, zero `pgort140.dll` runtime dependency across all 10 emitted binaries.

---

## Reproducing the Windows x64 LGPL Build

Prerequisites: Visual Studio 2022 (MSVC x64 C/C++ tools + CMake + Ninja), Git Bash (`bash.exe`), Python 3 + `meson`, `nasm`, and GNU `make`.

```powershell
# Standard LTO Release build (fetches pinned dav1d 12da134 + applies patches/dav1d + zlib-ng 2.3.3 automatically)
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\build_win64_msvc.ps1 -Jobs 6

# Optional 2-step Profile-Guided Optimization (PGO-AGGRESSIVE enabled by default on PgoUse; pass -NoPgoAggressive for size-biased PGO)
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\build_win64_msvc.ps1 -PgoMode PgoGen -OutSubdir pgo-gen -Jobs 6
# ... run representative decoding/probing/scaling workloads using out\pgo-gen\bin\ffmpeg.exe, ffprobe.exe, and bench_ffmpeg.exe,
#     then merge *.pgc via pgomgr /merge into <BuildRoot>\pgd\<dll>.pgd ...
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

---

*FFmpeg is a trademark of Fabrice Bellard, originator of the FFmpeg project. `deckard-ffmpeg` is an independent, unofficial open-source fork and is not affiliated with or endorsed by the FFmpeg project.*
