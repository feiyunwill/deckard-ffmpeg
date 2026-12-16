# Deckard FFmpeg — Engineering Research Catalog & Empirical Log

**Current Release:** [`deckard-9.1-p7`](https://github.com/timsoret/deckard-ffmpeg/releases/tag/deckard-9.1-p7) (37 atomic LGPL-2.1+ commits on top of upstream FFmpeg `release/9.1` `0cad0744d7`)  
**Methodology:** First-principles profiling and static/assembly audits across four orthogonal tracks — **Demux & I/O**, **Intra-Frame Codecs & Threading**, **Inter-Frame Decoders & Concurrency**, and **`libswscale`, GPU Interop & Cross-Platform SIMD**. Every shipped optimization is gated on **real multi-codec footage** (zero synthetic benchmarks), **bit-exact FNV-64 / SHA-256 parity**, and **zero regressions**.

This document publishes:
1. **Upstream FFmpeg bugs & compiler edge cases** uncovered and fixed along the way.
2. **All 28 architectural findings** from the Phase 3–4 audit (distinguishing **Shipped & Proved** from **Open Phase 5+ Research Roadmap**).
3. **Empirically killed hypotheses** — ideas that looked great on paper, were implemented and A/B tested on real footage, and were **rejected** because real hardware proved them slower.

---

## 1. Upstream Bugs & Compiler Edge Cases Uncovered & Fixed

| # | Subsystem | Root Cause | Verified Fix & Impact |
|---|---|---|---|
| 1 | `libswscale/x86/output.asm` (`yuv2nv12cX_avx2`) | Upstream FFmpeg 9.1's AVX2 `NV12`/`NV21` vertical chroma mixer corrupts UV planes on real 4K -> 1080p downscales (**`290,059`** wrong UV bytes in 40-case parity, **`194,637`** wrong bytes on real 4K HDR10 frames) and overreads up to **32 bytes** past row buffers (`151` OOB canary violations across 11/40 cases). | Fixed AVX2 `yuv2nv12cX` row bounds, packing, and canary safety: **`40/40` parity PASS (`0` diffs, `0` OOB)** and **`1.85x`** faster (`5.71 -> 3.08 ms`). |
| 2 | `libavcodec/vp9recon.c` & `vp9block.c` (MSVC `/USEPROFILE,AGGRESSIVE`) | Under aggressive MSVC PGO, speculative devirtualization inlined 4.5 KB stack-buffered filter loops through 54 `av_always_inline mc_*` call sites inside `inter_pred_8bpp` without sharing stack slots — producing a **`1.01 MB`** (`0xFD090`) single-function stack frame (`mov eax, 0FD090h; call __chkstk`) and crashing with `0xC00000FD` (`STATUS_STACK_OVERFLOW`). | Marked `mc_{luma,chroma}_{unscaled,scaled}` `av_noinline` and hoisted `uint8_t cache[1024]` in `decode_coeffs()` (`cc960e6463`). Zero crashes AND trimmed **294 KB** of duplicated inline code from `avcodec-63.dll`. |
| 3 | `tests/checkasm/proresdsp.c` (10-bit coefficient range) | Upstream FFmpeg 9.1 had no `proresdsp` `checkasm` test; we newly authored `tests/checkasm/proresdsp.c` for ARM64 NEON verification. When enabled on x86_64 CI, full-range random `(int16_t)rnd()` inputs triggered out-of-range 16-bit intermediate wrap (`src_block * qmat`) inside upstream's own x86 `proresdsp.asm` (`pw_88 = 0x2008`). | Bounded 10-bit `src_qmat` (`1..63`) and `src_block` (`-128..128`) so products stay within legal 10-bit ProRes DCT range (`<= 8,064`, commit `674eccb29f`) and `checkasm --test=proresdsp` passes bit-exact on both x86_64 and ARM64. |
| 4 | `libavcodec/vp9.c` (Vulkan-only CBS overhead) | Upstream ran `ff_cbs_init()` and `ff_cbs_read_packet()` unconditionally for VP9 decode even when Vulkan HWAccel was not active, paying per-packet coded-bitstream parsing and allocation cost on SW, D3D11VA, DXVA2, VAAPI, and VideoToolbox. | Gated CBS initialization and packet parsing lazily behind active Vulkan HWAccel (`8f98b7baed`), delivering **`+7.3%` 1T / `+14.5%` MT** on real 1080p60 VP9 WebM. |

---

## 2. Empirically Killed Hypotheses (Tested on Real Footage & Rejected)

Not every clever micro-optimization survives contact with real silicon and real cinema bitstreams. We explicitly log rejected A/B experiments so engineers do not repeat dead ends:

| Experiment | Theory | Measured Reality on Real Footage | Decision |
|---|---|---|---|
| **9-bit fused `(run+level+sign)` dual-stream BMI2 ProRes AC table (`B1`)** | Collapse 2-step Rice/Exp-Golomb decode into one L1D-resident 12 KB closed 12-state LUT. | Joint dual-stream hit rate on high-entropy real 4K/8K ProRes was only `~50–60%`, causing unpredictable branch mispredictions — **`-15%` slower** than our existing `97.5%`-hit 2-step dual-stream BMI2 decoder. | **Rejected** |
| **Non-temporal streaming stores (`vmovntdq`) in ProRes IDCT (`B3`)** | Bypass L3 cache pollution when writing 8K 4:4:4 12-bit planes (~200 MB/frame). | ProRes writes `8x32B` half-cache-line strided rows; partial-line NT stores thrashed x86-64 Write Combining Buffers (**`-27%` to `-34%` slower**). | **Rejected** — kept clean `movu` + 8 KB L1D-hot consume-and-zero scratch (**`+16.3%`** on 8K 4444). |
| **128 KiB `file.c` read buffer bump (`A5`)** | Larger sequential reads reduce syscall count on 60 GB cinema files. | Added **`+0.9 ms`** on 200 MB/s external HDD random header seeks (`4.54 -> 5.47 ms`) due to wasted read-ahead bytes on short probes. | **Rejected** — kept 32 KiB buffer while keeping 0-syscall `AVSEEK_SIZE`/`file_seek` + lock-free 1-syscall `ReadFile(OVERLAPPED)`/`pread`. |
| **2-row-packed YMM AVX2 8-bit `qpel8_h` / `qpel8_hv2`** | Pack 2 rows of 8 pixels (`16` words) into 1 YMM register to halve loop iterations on 8×8 H.264 partitions. | Measured in unmodified Linux GCC `checkasm --bench` (Xeon 6975P-C): `put_h264_qpel_8_mc20_8` regressed **`35.8 -> 37.6`** and `mc12_8` regressed **`78.9 -> 79.9`** because `movq`+`movhps`+`pmovzxbw` gather/scatter + `vzeroupper` exceeded 8-wide SSSE3 `palignr`, and triggered YMM license overhead on Skylake-X (`i7-7800X`). | **Rejected** — pruned; kept pure-XMM fused `qpel8_v_lowpass_l2_avx2` (`26.0 -> 22.7`, **`1.15x`**, zero YMM penalty) and all 60/60 `qpel16` YMM kernels (**`1.56x–2.43x`**). |
| **256-bit YMM AVX2 10-bit `h_loop_filter_luma_10`** | Load rows `0..7` into lane 0 and `8..15` into lane 1 via `vinserti128` to deblock all 16 horizontal rows in 1 pass. | Measured in unmodified Linux GCC `checkasm --bench`: **`57.6` vs `57.7` AVX (flat)** because 16-row `vinserti128` + `movhps` scatter/gather dominated the transpose. | **Rejected** — pruned; kept contiguous-row `v_loop_filter_luma_10_avx2` (**`34.2 -> 24.2`**, **`1.41x`**). |
| **256-bit YMM AVX2 10-bit `qpel16_mc00_10`** | Copy 16×16 10-bit block (512 bytes) with 32B YMM loads/stores. | Measured in unmodified Linux GCC `checkasm --bench`: **`13.4` vs `11.0` SSE2** due to `vzeroupper` overhead on a tiny 512-byte copy. | **Rejected** — kept `mc00_10_sse2` (`11.0` cyc) so 100% of shipped `qpel16` kernels are strict wins. |
| **7-op YMM `hevc_add_residual_32_8_avx2` (`pmovzxbw` ×2 + `packuswb` + `vpermq`)** | Replace upstream's 12-op `punpck` + 4×16B load + 2× `vinserti128 [mem]` loop with 7 instructions using 32B residual loads. | Passed 11/11 `checkasm`, **but measured `115.0 -> 122.2` cyc (`0.94x`, `-6%` slower)** on Skylake-X (`i7-7800X`): `vinserti128 [mem]` executes on ports 0/1/5 (leaving upstream at 3 port-5 ops/row), whereas `2× pmovzxbw + packuswb + vpermq` hit **4 port-5 ops/row** (`4 × 32 = 128 cyc`). | **Rejected** — reverted `libavcodec/x86/hevc/add_res.asm` immediately. |

### Phase 7 — Pure Same-ISA Proof (`deckard-9.1-p7`: Beating Human `INIT_YMM avx2` with Better `INIT_YMM avx2`, Zero PGO)

All four Phase 7 kernels replace **existing, active upstream `INIT_YMM avx2` assembly** — including **2023–2024 FFmpeg 8/9 H.266/VVC code** and **Ronald S. Bultje's VP9 AVX2** — measured under **identical Linux GCC, zero PGO, zero LTO, `--affinity=0` on Intel Xeon 6975P-C** (and independently on Skylake-X `i7-7800X`) using unmodified `checkasm --bench`:

| Patch / Commit | Target Codec & Human `INIT_YMM avx2` Baseline | Algorithmic / Microarchitectural Upgrade | Verified Same-ISA AVX2-vs-AVX2 Result (Xeon 6975P-C Linux GCC, Zero PGO) |
|---|---|---|---|
| `0006` (`ed274a30ce`) | **HEVC + VVC** 8/10/12-bit SAO Band & Edge (`h2656_sao*.asm`) | Byte-level modular wrap + dual `vpshufb` pos/neg LUT + `paddusb`/`psubusb` (8-bit: `29 -> 10` ops/32px, zero 16-bit unpack/pack, 8 YMMs total); port-balanced `vpshufb` byte-dup + single-`vpshufb` full `int16_t` LUT (10/12-bit: `31 -> 15` ops/16px). | **35/35 kernels faster (`127/127` PASS):** up to **`3.74x`** (`vvc_sao_band_128_8`), **`3.67x`** (`hevc_sao_band_16_8`), **`3.49x`** (`hevc_sao_band_64_8`), **`2.59x`** (`hevc_sao_edge_64_10`), **`2.56x`** (`vvc_sao_edge_128_10`), **`1.81x`** (`hevc_sao_band_32_12`), **`1.26x`** (`vvc_sao_edge_64_8`). |
| `0007` (`6cc236dd2a`) | **2023–2024 VVC (H.266)** Adaptive Loop Filter (`vvc/alf.asm`) | Distributive tap-pairing (`FILTER_PAIR`): pairs adjacent taps `(2k, 2k+1)` inside `vpmaddwd`, halving multiplies (`24->12` luma, `12->6` chroma), halving `paddd`, cutting port-5 shuffles (`60->24` luma / `30->9` chroma), and removing all 12 `param_shuffe` loads. | **24/24 kernels faster (`3,264/3,264` PASS):** **`1.25x–1.36x`** across all block sizes (`16x16..128x128`), 8/10/12-bit, luma & chroma on Xeon 6975P-C (**`1.20x–1.66x`** on Skylake-X). |
| `0008` (`9ecdd5bb88`) | **HEVC + VVC** 8/10/12-bit Motion Compensation (`h2656_inter.asm`, `hevc/mc.asm`) | Zero-`SBUTTERFLY` even/odd 8-tap & 4-tap H/HV (`8 -> 1` `vpshufb`/row; full 7-row/3-row HV sliding window kept in even/odd order); folded `[src+off]` `vpmaddwd` loads on 10/12-bit; removed 8 pre-multiply cross-lane `vperm2i128` shuffles + dead `vpermq` in `BI_COMPUTE`. | Up to **`1.48x`** (`qpel_bi_h32_8`, `qpel_h32_8`), **`1.44x`** (`qpel_bi_hv16_10`), **`1.41x`** (`epel_bi_h32_8`), **`1.39x`** (`epel_bi_h16_10`), **`1.33x`** (`qpel_bi_h16_10`, **`1.50x`** Skylake-X), **`1.32x`** (`qpel_bi_v32_8`), **`1.29x`** (`qpel_uni_h16_10`). `4,310/4,310` PASS. |
| `0009` (`27fcd088f0`) | **VP9** 8/10/12-bit 8-tap MC (`vp9mc.asm`, `vp9mc_16bpp.asm`, Ronald S. Bultje) | Zero-`SBUTTERFLY` even/odd `8tap_1d_h` (`8 -> 1` `vpshufb`/row) + 2-row interleaved sliding-pair `8tap_1d_v` in 16 YMMs solving upstream's `; FIXME maybe reuse loads from previous rows` (8× fewer L1D reads). | **`1.29x`** (`avg_32h_8bpp`), **`1.28x`** (`put_32v_8bpp`, `avg_64h_8bpp`), **`1.25x`** (`put_32hv_8bpp`), **`1.18x`** (`put_32v_10bpp`), **`1.17x`** (`put_32v_12bpp`), **`1.16x`** (`put_64v_12bpp`). `486/486` PASS. |

**Real-Footage End-to-End Zero-PGO Linux GCC Proof (Xeon 6975P-C, Upstream `0cad0744d7` vs Deckard, 1T, 5-run interleaved median):**
- **4K60 HEVC 10-bit HDR10 (`jf_4k_hevc_hdr10_40m.mp4`, pure AVX2):** `3.403s (52.89 fps)` -> **`3.339s (53.91 fps)` = `+1.93%`**, SHA-256 `5e6107d268bf0265` bit-exact.
- **4K60 HEVC 8-bit (`jf_4k_hevc_8bit_40m.mp4`, pure AVX2 `-cpuflags -avx512`):** `3.509s (51.30 fps)` -> **`3.464s (51.96 fps)` = `+1.29%`**, SHA-256 `57590ae6f3f6b6a9` bit-exact.

---

## 3. Complete Catalog of 28 First-Principles Findings (Tracks A–D)

### Track A — Demux, Cold-Open, Seeking & I/O

| ID | Target | Mechanism | Status & Proved Result |
|---|---|---|---|
| `A1A` | `libavformat/mov.c` | Preserve compact RLE `tts_data` (stop expanding 1-entry `stts` into 355k structs / 4.26 MB) + `O(1)`/`O(log N)` `mov_seek_stream` (`stsc_first_sample[]` prefix bsearch + `open_key_samples` bsearch). | **SHIPPED (`p3`)** — 25.8 GB MP4 `av_seek_frame` `0.25 -> 0.05 ms` (**`5.0x`**), cold open `49.96 -> 15.25 ms` (**`3.28x`**). |
| `A1B` | `libavformat/mov.c`, `seek.c` | Virtualized per-track streaming cursor + lazy `AVIndexEntry` materialization (`FFStream.index_entries` is private). | **Open Roadmap (Phase 5)** — target: further reduce 25+ GB MP4 `OPEN_HDR` and RSS. |
| `A2` | `libdav1d.c`, `vp9.c`, `dnxhddec.c`, `h264dec.c` | Header-only `FF_CODEC_CAP_SKIP_FRAME_FILL_PARAM` so `avformat_find_stream_info` stops software-decoding full 4K/8K keyframes during open. | **SHIPPED (`p1`–`p3`)** — 4K H.264 cold open **`33.5x`** (`105.8 -> 3.16 ms`), 1080p DNxHR MOV **`9.33x`** (`5.6 -> 0.6 ms`), VP9 WebM **`2.49x–3.11x`**. |
| `A3` | `libavformat/matroskadec.c` | Header-peek fast-skip for discarded and pre-seek `SimpleBlock`s via `avio_skip`. | **SHIPPED (`p3`)** — skips allocating/reading megabyte discarded MKV frames during seek-refine. |
| `A4` | `libavformat/matroskadec.c` | `O(log N)` Cluster-synced binary search (`0x1F43B675` + `0xE7`) for Cue-less, partial-Cue, and tail-end MKV/WebM seeks. | **SHIPPED (`p3`)** — Cue-less 140.6 MB 4K60 HEVC MKV `-ss 25 -c copy`: `120.9 -> 14.5 ms` (**`8.34x`** E2E, **`>40x`** pure seek). |
| `A5` | `libavformat/file.c` | Cached `fstat()` size (0-syscall `AVSEEK_SIZE`) + 0-syscall `file_seek()` + 1-syscall lock-free Win32 `ReadFile(OVERLAPPED)` / POSIX `pread()`. | **SHIPPED (`p3`)** — eliminates CRT lock + `SetFilePointerEx`/`lseek` syscalls on Windows/Linux/macOS. |
| `A6` | `libavformat/seek.c`, `demux.c`, `mov.c` | Preserve parsers across `ff_read_frame_flush` + direct 1-in-1-out `parse_packet` + cached `next_dts_us` in `mov_find_next_sample`. | **Open Roadmap (Phase 5)** — eliminates per-packet `PacketListEntry` malloc/free churn. |
| `A7` | `libavformat/matroskadec.c` | Single-frame direct packet delivery (bypasses `matroska->queue` malloc/free) + inline 1-byte EBML track-num (skips 240B `FFIOContext` memset). | **SHIPPED (`p3`)** — 4K60 AV1 MKV cold open **`2.00x`** (`0.6 -> 0.3 ms`), Exact Seek **`1.40x`**, Seq **`+6.1%`**. |

### Track B — ProRes, DNxHR, MJPEG & Slice Threading

| ID | Target | Mechanism | Status & Proved Result |
|---|---|---|---|
| `B1` | `proresdec.c`, `x86/proresdsp.asm` | 9-bit fused `(run+level+sign)` dual-stream BMI2 AC table. | **A/B Rejected (`-15%`)** — see Section 2. |
| `B2` | `dnxhddec.c`, `x86/simple_idct10.asm` | Runtime-dispatched 256-bit dual-block AVX2 `ff_simple_idct{10,12}_put2_avx2` + 11-bit primary AC/run VLC tables + branchless precomputed per-qscale dequant addends + fused block zeroing. | **SHIPPED (`p4`, `037a1aa19c`)** — Real 4K DNxHR HQX 10-bit **`+55.7%`** MT (`265.9 fps`) / **`+12.6%`** 1T; Real 4K DNxHR 4:4:4 10-bit **`+35.6%`** MT (`176.3 fps`) / **`+19.4%`** 1T; FATE 12-bit **`+10.5%`**. |
| `B3` | `proresdec.c`, `x86/proresdsp.asm` | Horizontal chroma pairing + 8-row strip loop reorder (`idct_put2h_{10,12}_avx2`) using clean `movu` (rejected `vmovntdq`). | **SHIPPED (`p3`)** — Combined with `B4`: 8K ProRes 422 HQ **`+62.1%`** (`119.3 fps`), 8K ProRes 4444 12-bit **`+57.4%`** (`86.7 fps`), 4K ProRes 422 HQ **`+44.9%`** (`365.9 fps`) vs BtbN GCC 16.2.0. |
| `B4` | `proresdec.c`, `x86/proresdsp.asm` | Persistent 8 KB/thread L1D-hot scratch (2×4 KB reused Luma->Chroma) + in-place consume-and-zero inside `idct_put2h` (zero `memset`, removes 12.2 MB/frame zeroing on 8K 4444 + eliminates `__chkstk`). | **SHIPPED (`p3`)** — see `B3` above. |
| `B5` | `libavutil/slicethread.c` | 64B-padded `WorkerContext` + `atomic_uint epoch` adaptive spin-wake barrier (`<2 us`) + Guided Self-Scheduling (GSS). | **SHIPPED (`p3`, `26d52ef4b7`)** — 4K ProRes Exact Seek `p95` **`-27.6%`** (`8.40 -> 6.08 ms`). |
| `B6` | `libavcodec/mjpegdec.c` | AVX2 `0xFF` DRI/RST pre-scan + slice/frame threading + 64-bit Huffman + dual-block AVX2 IDCT. | **Open Roadmap (Phase 5)**. |
| `B7` | `libavcodec/proresdec.c` | Branchless dual-stream BMI2 DC decoder fused into AC preamble + zero-copy AVX2 `unpack_alpha`. | **Open Roadmap (Phase 5)**. |

### Track C — Inter-Frame Decoders (`HEVC`, `H.264`, `VP9`, `AV1/dav1d`) & Concurrency

| ID | Target | Mechanism | Status & Proved Result |
|---|---|---|---|
| `C1` | `libavcodec/hevc/cabac.c`, `cabac_functions.h` | Exact 0-error 1 KB `uint32_t inv_range[256]` reciprocal LUT replacing 35–88 cyc 64-bit `DIV` (`x / r`, `x % r`) + 1-bin `prefix==0` fast path + branchless MSVC `get_cabac_bypass`. | **SHIPPED (`p3`, `4b83a9b0a7`)** — 4K60 HEVC 10-bit SW **`+8.8%`** over BtbN GCC 16.2.0 (`156.4 fps`), 8K60 HEVC SW **`+14.8%`** vs Stock MSVC (`38.5 fps`, beats BtbN). |
| `C2` | `libavcodec/threadprogress.{h,c}`, `pthread_frame.c` | Dekker-fenced waiter-aware `atomic_int min_awaited` eliminating ~489k/s zero-waiter `SRWLOCK`/`WakeAllConditionVariable` storms + 64B cache-line padding. | **SHIPPED (`p3`, `26d52ef4b7`)** — eliminates Windows multi-thread decode jitter; 4K60 HEVC Exact Seek `p95` **`-17.4%`**. |
| `C3` | `libavcodec/x86/hevc/idct.asm`, `dsp_init.c` | Runtime-dispatched 256-bit YMM AVX2 `ff_hevc_idct_{16x16,32x32}_{8,10}_avx2` (8 cols/iter in-lane, 8×8 YMM tile transposes, honoring `col_limit` in pass 1). | **SHIPPED (`p4`, `921b7a65ca`)** — `checkasm --bench`: **`1.70x`** vs AVX (**`16.21x`** vs C) on `16x16_10`, **`1.65x`** vs AVX (**`20.55x`** vs C) on `32x32_10`; real 4K60/8K60 HEVC HDR10 **`+3.3%` / `+1.7%`** 1T CPU-fps over `p3`. |
| `C4` | `libavcodec/hevc/hevcdec.c`, `refs.c`, `h2645_parse.c` | Defer 5 `memset`s (`2.6–10.4 MB/frame`) past `ff_thread_finish_setup()`; skip SW `pic_arrays_init`/`tab_mvf_pool` (`125–800 MB`) & `memset`s under active HWAccel; skip `is_pcm` `memset` when PCM disabled; `O(1)` NALFF non-ref skip. | **SHIPPED (`p3`, `4b83a9b0a7`)** — validated bit-exact on D3D11VA HEVC HW & SW (`0` errors, massive RSS/L3 savings). |
| `C5` | `libavcodec/vp9.c`, `vp9recon.c`, `vp9block.c` | Lazy Vulkan-only `ff_cbs_init`/`ff_cbs_read_packet` + instant `show_existing_frame` discard under `AVDISCARD_NONREF` + MSVC PGO `1.01 MB` stack-overflow fix (`av_noinline` on `mc_*`). *(Future part 2: full `AVDISCARD_NONREF` zero-recon pass.)* | **SHIPPED Part 1 (`p4`, `8f98b7baed` + `cc960e6463`)** — 1080p60 VP9 WebM **`+7.3%`** 1T / **`+14.5%`** MT (`1,773.5 fps`), `2.49x`–`3.11x` WebM cold open, `-294 KB` `avcodec-63.dll`. |
| `C6` | `patches/dav1d` (`src/x86/msac.h`, `src/msac.h`) | Inline 10-op scalar `msac_decode_bool_equi` + register-cached `msac_decode_bools` (eliminating Win64 ABI calls on every AC sign bit). | **SHIPPED (`p3`)** — 8K60 AV1 10-bit HDR10 SW **`+13.3%`** (`100.3 fps`), Exact Seek **`1.72x`** (`2396.9 -> 1393.5 ms`); 4K60 AV1 1T **`+3.9%`**, Exact Seek **`1.40x`**. |
| `C7` | `patches/dav1d` (`src/lib.c`), `libavcodec/libdav1d.c` | Skip display-only film-grain synthesis on `AVDISCARD_NONREF` seek-discarded frames via lazy public `dav1d_apply_grain()` (cross-platform: Windows/Linux/macOS). | **SHIPPED (`p3`)** — skips 100% of wasted film-grain synthesis on discarded AV1 seek frames. |

### Track D — `libswscale`, GPU Interop, ARM64 NEON & Toolchain

| ID | Target | Mechanism | Status & Proved Result |
|---|---|---|---|
| `D1` | `libswscale/x86/scale_avx2.asm`, `swscale.c` | Shift-invariant 2:1 streaming 8/12-tap AVX2 `hscale` (bicubic/Lanczos), 1:1 identity, 1:2 period-2 upsample, general `X4` AVX2, plus AVX2 `yuv2rgbx32_full/half`, `yuv2yuvX`, and fixed `yuv2nv12cX`. | **SHIPPED (`p2`–`p3`)** — **9/9 sweep** over BtbN GCC 16.2.0 (`5.45x` 4K10 Lanczos, `4.79x` Bicubic, `4.08x` 12-bit 4:4:4, `3.94x` 422p10->P010LE) with **`40/40` parity PASS (`0` diffs, `0` OOB)**. |
| `D2` | `libswscale/x86/input.asm`, `swscale_unscaled.c` | Runtime-dispatched AVX2 `P010LE`/`P012LE`/`P016LE` input unpackers (`p010LEToY`/`ToUV`). | **SHIPPED (`p3`)** — Real-frame 4K `P010LE -> 1080p BGRA (Bicubic)` E2E **`2.12x`** vs BtbN GCC (`30.70 -> 14.46 ms`). |
| `D3` | `libavcodec/hevc/hevcdec.c`, `refs.c` | *(Converged with `C4`)* Skip SW arrays, `tab_mvf_pool`, and per-frame `memset`s under active HWAccel. | **SHIPPED (`p3`, `4b83a9b0a7`)**. |
| `D4` | `libswscale/swscale.c`, `utils.c` | Multi-threaded full-frame `sws_scale()` dispatch via `slicethread`. | **SHIPPED (`p3`)**. |
| `D5` | `libavutil/hwcontext_d3d11va.c`, `hwcontext_d3d12va.c`, `d3d12va_decode.c` | User-mode recursive `CRITICAL_SECTION` (spin 4000) replacing kernel `CreateMutex` + cached staging `D3D11_TEXTURE2D_DESC`. *(Future part 2: lock-released D3D11VA readback copy + D3D12VA persistent upload map / single-signal fence.)* | **SHIPPED Part 1 (`p4`, `8f98b7baed`)**; Part 2 in **Open Roadmap (Phase 5)**. |
| `D6` | `libavcodec/aarch64/proresdsp_neon.S`, `libswscale/aarch64/input.S` | First AArch64 NEON 10/12-bit ProRes IDCT in FFmpeg (zero stack spills, 8×8 transpose + parallel 8-row/8-col NEON IDCT) + 16-px/iter `LD2` NEON `P010LE`/`P012LE`/`P016LE` `swscale` inputs. *(Future part 2: ARM64 NEON 10/12-bit `yuv2rgb` & `hscale`/`vscale`.)* | **SHIPPED Part 1 (`p4`, `674eccb29f`)** — Real Apple Silicon M1 `checkasm --bench`: **`3.67x`** (`104.9 -> 28.1 ns`) on 10-bit ProRes, **`2.78x`** (`88.0 -> 31.7 ns`) on 12-bit ProRes, **3/3 SHA-256 exact** on `P010LE`/`P012LE`/`P016LE`. Part 2 in **Open Roadmap (Phase 5)**. |
| `D7` | `scripts/build_win64_msvc.ps1` | Parallel `clang-cl` + `lld-link` ThinLTO + LLVM PGO A/B option (unlocking `HAVE_INLINE_ASM=1` CABAC on Win64). | **Open Roadmap (Phase 5)**. |

---

## 4. Verification Discipline

Every shipped number in `README.md`, `DECKARD.md`, and this document obeys four non-negotiable rules:
1. **Real footage only** — zero synthetic `testsrc2` / `yuvtestsrc` benchmarks. All public corpus clips are SHA-256 verified from `repo.jellyfin.org/test-videos/`, Wikimedia Commons (*Big Buck Bunny*), and `fate-suite.ffmpeg.org`.
2. **Bit-exact parity** — every decoder commit must match official upstream FFmpeg FNV-64 pixel hashes (`BtbN == Stock == Deckard`), and every `libswscale` commit must pass `40/40` parity + canary OOB overrun checks plus end-to-end `-cpuflags 0` pure-C SHA-256 comparisons.
3. **Runtime CPUID dispatch only** — no global `/arch:AVX2` or `-mavx2` flags; older CPUs safely fall back to SSE2/SSSE3/AVX/C while AVX2/BMI2 and ARM64 NEON systems run at full speed.
4. **Strictly LGPL-2.1+** (`--disable-gpl`), reproducible PE hardening (`/DYNAMICBASE`, `/HIGHENTROPYVA`, `/NXCOMPAT`, `/Brepro`, `0` local path/PDB leaks), and full cross-platform CI (`Windows x64`, `Linux x86_64`, `macOS Apple Silicon`).
