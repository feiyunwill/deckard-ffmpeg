# Upstreaming Standalone Patches to FFmpeg

All **20 standalone patches** in `patches/upstream/` are **strictly LGPL-2.1+**, self-contained, verified **bit-exact** with upstream FFmpeg's own unmodified `tests/checkasm/checkasm`, and tested with `git apply --check` (**`20/20` clean, UTF-8 without BOM**) directly on clean upstream `FFmpeg/FFmpeg` `release/9.1` (`0cad0744d7`).

### Same-ISA Hall-of-Fame Proof Series (`0006`–`0020`): Beating Existing Human-Written `INIT_YMM avx2` with Better `INIT_YMM avx2`

Patches `0006`–`0020` do **not** target missing SIMD or legacy MMX/SSE2/SSSE3 code — every single target already shipped hand-tuned **`INIT_YMM avx2`** assembly in upstream FFmpeg 9.1 (including brand-new **2024–2026 FFmpeg 8/9 VVC/H.266, Samsung APV, `libswscale` `ops_int`, `bitpacked`, VC-1, VP9, HEVC, and Intel `vf_gblur` / `vf_blend` assembly**).

Every speedup below was measured under **identical Linux GCC, ZERO PGO, ZERO LTO, `--affinity=0`, unmodified upstream `checkasm --bench`** directly comparing clean upstream `0cad0744d7` against `deckard-9.1-p8` across **AMD EPYC 9V45 (Zen 5)**, **AMD EPYC 9V74 (Zen 4)**, **AMD EPYC 7763 (Zen 3)**, **Intel Xeon 6975P-C (Granite Rapids)**, and **Intel Core i7-7800X (Skylake-X)**:

| Patch | Subsystem | Upstream `INIT_YMM avx2` Author / Era | Same-ISA Result (Linux GCC Zero-PGO, Exact Same ISA) |
|---|---|---|---|
| `0019-x86-vf-gblur-avx2-avx512-8strip-verti-horiz.patch` | `libavfilter/x86` | **Intel / Wu Jianhua** `vf_gblur` AVX2 & AVX-512 | **`16.07x`** `verti_slice_avx2` (**`6.09x`** `verti_slice_avx512`, **`1.93x`** `horiz_slice_avx2`) on AMD Zen 5 (**`9.61x`** Zen 4; **`5.40x`** AVX2 / **`2.85x`** AVX-512 on Skylake-X) — **0-ULP IEEE-754 bit-exact** (`8/8` PASS; pure AVX2 beats upstream AVX-512 by **`6.00x`** on Zen 5!) |
| `0010-x86-vp9dsp-avx2-tm32-dconly-sparse-idct.patch` | `libavcodec/x86` | **Henrik Gramner** (Sep 2025) & **Ronald S. Bultje** VP9 AVX2 | **`3.96x`** `32x32_sub2` on Zen 4 (**`3.68x`** Zen 5, **`3.97x`** Skylake-X), **`1.58x`** `8x8_sub2`/`sub4`, **`1.38x`** `32x32_sub1` (**`1.73x`** Skylake-X), **`1.22x`** `16x16_sub1` (**`1.42x`** Skylake-X), **`1.22x`** `tm_32x32` (`1,144/1,144` PASS) |
| `0006-x86-h2656_sao-optimize-avx2-8-10-12bit-sao-vpshufb.patch` | `libavcodec/x86/h26x` | **Lepere / Almer / Loo / Nuo Mi** HEVC + VVC SAO AVX2 | **35/35 kernels faster:** **`3.74x`** `vvc_sao_band_128_8` (Xeon 6975P-C), **`3.67x`** `hevc_sao_band_16_8`, **`3.61x`** `hevc_sao_band_64_8` (Zen 4/5), **`2.59x`** `hevc_sao_edge_64_10`, **`2.56x`** `vvc_sao_edge_128_10`, **`1.81x`** `hevc_sao_band_32_12` (`127/127` PASS) |
| `0020-x86-vf-blend-avx2-native-width-blend-modes.patch` | `libavfilter/x86` | **Paul B Mahol / Henrik Gramner / Jokyo Images** `vf_blend` AVX2 | Zero-shuffle native-width 8/16-bit algebra across 15+ modes + 2-op `paddusb+pcmpeqb` `hardmix` + 2× unroll: **`2.95x`** `grainextract`, **`2.92x`** `extremity`, **`2.67x`** `grainextract_16`, **`2.15x`** `negation_16`, **`2.00x`** `negation`, **`1.71x`** `difference_16` (**`2.10x`** Skylake-X), **`1.45x`** `hardmix`, **`1.43x`** `screen`, **`1.33x`** `multiply` (`65/65` PASS) |
| `0016-x86-vvc-sad-avx2-unrolled-16bit.patch` | `libavcodec/x86/vvc` | **Stone Chen** (2024) VVC/H.266 DMVR SAD AVX2 | **`2.31x`** `sad_16x16` (Zen 5; **`2.17x`** Zen 4; **`1.92x`** Skylake-X), **`2.01x`** `sad_16x8` (Zen 4; **`1.93x`** Zen 5), **`1.37x`** `sad_8x16` (`3,251/3,251` PASS) |
| `0013-x86-bitpacked-avx2-unpack-yuv422p10.patch` | `libavcodec/x86` | **Devin Heitmueller** (2026) RFC 4175 Bitpacked AVX2 | **`2.60x`** Skylake-X (`3,604 -> 1,385` cyc), **`1.87x`** Zen 4 (`1,772 -> 947`), **`1.67x`** Zen 5 (`1,040 -> 622`) — 2-load direct deinterleave cutting port-5 shuffles `16 -> 5` (`2/2` PASS) |
| `0017-x86-vvc-intra-avx2-planar-8bit.patch` | `libavcodec/x86/vvc` | **2025–2026 VVC/H.266** 8-bit Planar Intra AVX2 | **`1.89x`** `64x64` Skylake-X (**`1.69x`** Zen 4; **`1.35x`** Zen 5), **`1.71x`** `32x32` (**`1.63x`** Zen 4; **`1.57x`** Zen 5), **`1.48x`** `16x16`, **`1.46x`** `8x8`, **`1.28x`** `4x4` (`35/35` PASS) |
| `0008-x86-h2656_inter-hevc-mc-even-odd-avx2.patch` | `libavcodec/x86/h26x`, `hevc` | **Lepere / Nuo Mi / Wu Jianhua** HEVC + VVC MC AVX2 | Unified zero-`SBUTTERFLY` even/odd H/HV + 2-row interleaved sliding-pair vertical bi-pred EPEL/QPEL: **`1.76x`** `qpel_bi_h32_8` (Zen 3), **`1.69x`** `qpel_bi_v64_8` (Skylake-X), **`1.63x`** `epel_bi_v32_8` (Zen 5), **`1.54x`** `qpel_bi_v32_8` (Zen 4), **`1.48x`** `qpel_h32_8` (Xeon 6975P-C), **`1.44x`** `qpel_bi_hv16_10` (`4,310/4,310` PASS) |
| `0018-x86-vvc-alf-avx2-classify-8-10-12bit.patch` | `libavcodec/x86/vvc` | **Nuo Mi & Wu Jianhua** (2024) VVC ALF Classify AVX2 | **`1.67x`** `128x128_8` Skylake-X (**`1.41x`** Zen 4; **`1.39x`** Zen 5), **`1.49x`** `64x64_8` (**`1.36x`** Zen 4), **`1.36x`** `32x32_8`, **`1.07x`** 10/12-bit (Zen 4 & Skylake-X) — cuts 8-bit port-5 shuffles `58 -> 13` (`3,264/3,264` PASS; applies cleanly standalone AND alongside `0007`) |
| `0007-x86-vvc-alf-distributive-tap-pairing-avx2.patch` | `libavcodec/x86/vvc` | **Nuo Mi & Wu Jianhua** (2024) VVC ALF Filter AVX2 | **24/24 kernels faster** (`16x16..128x128`, 8/10/12-bit luma & chroma): **`1.25x–1.36x`** Xeon 6975P-C, **`1.27x–1.34x`** Zen 5, **`1.25x–1.30x`** Zen 4, **`1.20x–1.66x`** Skylake-X (`3,264/3,264` PASS) |
| `0011-x86-h264pred-pred16x16-tm-vp8-avx2.patch` | `libavcodec/x86` | **H.264/VP8** `pred16x16_tm_vp8_8_avx2` | **`2.19x`** Skylake-X (`43.5 -> 19.9`), **`1.29x`** Zen 4 (`18.3 -> 14.2`), **`1.27x`** Zen 5 (`11.6 -> 9.1`) — branchless 8-bit `paddusb`/`psubusb` (`94/94` PASS) |
| `0012-x86-apv-dsp-avx2-butterfly-dequant.patch` | `libavcodec/x86` | **Samsung APV** (2025–2026) `apv_dsp.asm` AVX2 | **`1.32x`** Skylake-X, **`1.30x`** Zen 4 (`88.9 -> 68.6`), **`1.24x`** Zen 5 (`60.1 -> 48.4`) — replaces 24× `vphaddd` matrix multiply with in-lane transpose + butterfly & 1-uop `vpsravd`/`vpsllvd` (`1/1` PASS) |
| `0015-x86-swscale-avx2-u8-scale-pmullw.patch` | `libswscale/x86` | **Niklas Haas** (2025–2026) `libswscale` `ops_int.asm` | **`1.31x`** E2E incl. read+write on Zen 4 (`281.4 -> 214.1`), **`1.19x`** Skylake-X (`405.5 -> 340.3`), **`1.12x`** Zen 5 (`171.1 -> 153.2`) — 38 insns -> 4 `pmullw`, 0 shuffles (`731/731` PASS) |
| `0009-x86-vp9mc-even-odd-h-and-sliding-window-v-avx2.patch` | `libavcodec/x86` | **Ronald S. Bultje** VP9 8/10/12-bit 8-tap MC AVX2 | Zero-`SBUTTERFLY` even/odd H + 2-row sliding-window V solving `; FIXME maybe reuse loads`: **`1.29x`** `avg_32h_8bpp`, **`1.28x`** `put_32v_8bpp` & `avg_64h_8bpp` (Xeon 6975P-C), **`1.16x`** Zen 4 (`486/486` PASS) |
| `0014-x86-vc1dsp-avx2-inv-trans-8x8.patch` | `libavcodec/x86` | **Marcos Ashton Iglesias** (Sep 2026) VC-1 AVX2 | **`1.22x`** Skylake-X (`93.1 -> 76.6`), **`1.19x`** Zen 4 (`87.8 -> 74.0`), **`1.16x`** Zen 5 (`58.2 -> 50.0`) — eliminates STLF stalls & middle `vpermq` (`73/73` PASS) |

### Earlier Standalone Patches (`0001`–`0005`): Bug Fixes, AVX2 Upgrades & First ARM64 NEON ProRes

| Patch | Subsystem | Summary | Unmodified `checkasm --bench` Verification |
|---|---|---|---|
| `0001-swscale-x86-fix-yuv2nv12cX-avx2-dither-and-overrun.patch` | `libswscale/x86` | Fixes upstream AVX2 `NV12`/`NV21` UV dither corruption (`290,059` wrong UV bytes on 4K -> 1080p) and up to 14-byte row overruns (`151` OOB bytes), widened to 16-wide YMM | `yuv2nv12cX_4_512 = 1,028.1 cyc` (`15.49x` vs C), `40/40` parity PASS (`0` diffs, `0` OOB) |
| `0002-x86-h264qpel-add-avx2-8bit-10bit-qpel16.patch` | `libavcodec/x86/h264` | Adds 256-bit YMM AVX2 8-bit & 10-bit `qpel16` (`mc01..mc33`, `put`/`avg`) + fused XMM VEX `qpel8_mc01/03` | Linux GCC (Xeon 6975P-C, zero PGO): **`1.56x–1.99x`** (8-bit) and **`1.93x–2.43x`** (10-bit) vs upstream SSSE3/SSE2 ASM |
| `0003-x86-h264dsp-add-avx2-10bit-v-deblock-and-idct8.patch` | `libavcodec/x86/h264` | Adds 256-bit YMM AVX2 10-bit `v_loop_filter_luma`, 10-bit `idct8_add`, pure-XMM 8-bit `idct8_dc_add` (eliminating 1997 MMX), and dual-block 8-bit `idct8_add4` | Linux GCC (Xeon 6975P-C, zero PGO): **`2.04x`** on `idct8_dc_add_8bpp`, **`1.41x`** on `v_loop_filter_luma_10bpp`, **`1.07x`** on `idct8_add_10bpp` |
| `0004-x86-hevc-add-avx2-16x16-32x32-idct.patch` | `libavcodec/x86/hevc` | Adds 256-bit YMM AVX2 8/10-bit `hevc_idct_{16x16,32x32}` honoring `col_limit` | Linux GCC (Xeon 6975P-C, zero PGO): **`1.99x`** vs AVX on `16x16_10` (`13.62x` vs C), **`1.88x`** vs AVX on `32x32_10` (`17.67x` vs C) |
| `0005-aarch64-neon-prores-10-12bit-idct-and-p010-input.patch` | `libavcodec/aarch64`, `libswscale/aarch64` | First AArch64 NEON 10/12-bit ProRes IDCT + `LD2` NEON `P010LE`/`P012LE`/`P016LE` `swscale` inputs | Apple Silicon M1 (`macos-15` CI): **`3.67x`** (`104.9 -> 28.1 ns`) on 10-bit, **`2.78x`** (`88.0 -> 31.7 ns`) on 12-bit, 3/3 SHA-256 exact |

> **Note on `tests/checkasm/proresdsp.c` in patch `0005`:** Upstream FFmpeg 9.1 has no `checkasm` test for `proresdsp` at all; `tests/checkasm/proresdsp.c` was newly authored in `0005` to verify ARM64 NEON. When enabled on x86_64 CI, upstream's own x86 `proresdsp.asm` (`pw_88 = 0x2008`) overflows 16-bit intermediate products on illegal full-range `int16_t` inputs (`src_block * qmat`), so bounding `src_qmat` to `1..63` and `src_block` to `-128..128` keeps products within valid 10-bit ProRes DCT range (`<= 8,064`) for bit-exact compatibility with upstream x86 SSE2/AVX.

## Submitting to Upstream FFmpeg

### Option A — `code.ffmpeg.org` (Forgejo Pull Request)
```bash
git clone https://code.ffmpeg.org/FFmpeg/FFmpeg.git ffmpeg-upstream
cd ffmpeg-upstream
git checkout -b opt/vf-gblur-8strip-avx2
git am -s /path/to/deckard-ffmpeg/patches/upstream/0019-x86-vf-gblur-avx2-avx512-8strip-verti-horiz.patch
# Verify cleanly on upstream:
./configure && make -j$(nproc) tests/checkasm/checkasm
./tests/checkasm/checkasm --test=vf_gblur --bench
# Push to your code.ffmpeg.org fork and open a PR!
```

### Option B — `ffmpeg-devel@ffmpeg.org` Mailing List
```bash
git send-email --to=ffmpeg-devel@ffmpeg.org \
  patches/upstream/0019-x86-vf-gblur-avx2-avx512-8strip-verti-horiz.patch
```
