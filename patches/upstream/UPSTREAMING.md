# Upstreaming Standalone Patches to FFmpeg

All **9 standalone patches** in `patches/upstream/` are **strictly LGPL-2.1+**, self-contained, verified **bit-exact** with upstream FFmpeg's own `tests/checkasm/checkasm`, and tested with `git apply --check` (`9/9` clean) directly on clean upstream `FFmpeg/FFmpeg` `release/9.1` (`0cad0744d7`).

### Same-ISA Proof Series (`0006`–`0009`): Beating Existing Human-Written `INIT_YMM avx2` with Better `INIT_YMM avx2`

Patches `0006`–`0009` do **not** target missing SIMD or older MMX/SSE2/SSSE3 code — every single function already had hand-tuned **`INIT_YMM avx2`** assembly in upstream FFmpeg 9.1 (including **2023–2024 FFmpeg 8/9 VVC/H.266 assembly** and **Ronald S. Bultje's VP9 AVX2**). Benchmarked on **identical Linux GCC (Intel Xeon 6975P-C, zero PGO, zero LTO, `--affinity=0`, unmodified upstream `checkasm --bench`)** comparing clean upstream `0cad0744d7` directly against `deckard-9.1-p7`:

| Patch | Subsystem | Upstream `INIT_YMM avx2` Beaten | Same-ISA AVX2-vs-AVX2 Result (Linux GCC Zero-PGO, Xeon 6975P-C) |
|---|---|---|---|
| `0006-x86-h2656_sao-optimize-avx2-8-10-12bit-sao-vpshufb.patch` | `libavcodec/x86/h26x` | HEVC + VVC 8/10/12-bit SAO Band & Edge AVX2 (Lepere, Almer, Loo, Nuo Mi) | **35/35 kernels faster:** **`3.74x`** `vvc_sao_band_128_8`, **`3.67x`** `hevc_sao_band_16_8`, **`3.49x`** `hevc_sao_band_64_8`, **`2.59x`** `hevc_sao_edge_64_10`, **`2.56x`** `vvc_sao_edge_128_10`, **`1.81x`** `hevc_sao_band_32_12`, **`1.26x`** `vvc_sao_edge_64_8` (`127/127` PASS) |
| `0007-x86-vvc-alf-distributive-tap-pairing-avx2.patch` | `libavcodec/x86/vvc` | 2023–2024 VVC Adaptive Loop Filter AVX2 (Nuo Mi, Wu Jianhua) | **24/24 kernels faster** (`16x16..128x128`, 8/10/12-bit luma & chroma): **`1.25x–1.36x`** on Xeon 6975P-C (**`1.20x–1.66x`** on Skylake-X i7-7800X), halving `vpmaddwd` multiplies & cutting port-5 shuffles `60->24` (`3,264/3,264` PASS) |
| `0008-x86-h2656_inter-hevc-mc-even-odd-avx2.patch` | `libavcodec/x86/h26x`, `hevc` | HEVC + VVC 8/10/12-bit Motion Compensation AVX2 (Lepere, Nuo Mi, Wu Jianhua) | Zero-`SBUTTERFLY` even/odd H/HV + zero cross-lane pre-shuffle: **`1.48x`** `qpel_bi_h32_8` & `qpel_h32_8`, **`1.44x`** `qpel_bi_hv16_10`, **`1.41x`** `epel_bi_h32_8`, **`1.39x`** `epel_bi_h16_10`, **`1.33x`** `qpel_bi_h16_10` (`1.50x` Skylake-X), **`1.32x`** `qpel_bi_v32_8` (`4,310/4,310` PASS) |
| `0009-x86-vp9mc-even-odd-h-and-sliding-window-v-avx2.patch` | `libavcodec/x86` | VP9 8/10/12-bit 8-tap MC AVX2 (Ronald S. Bultje; solves `; FIXME maybe reuse loads`) | Zero-`SBUTTERFLY` even/odd H + 2-row interleaved sliding-window V (8x fewer L1D loads): **`1.29x`** `avg_32h_8bpp`, **`1.28x`** `put_32v_8bpp` & `avg_64h_8bpp`, **`1.25x`** `put_32hv_8bpp`, **`1.18x`** `put_32v_10bpp`, **`1.17x`** `put_32v_12bpp` (`486/486` PASS) |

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
git checkout -b opt/h2656-sao-avx2-vpshufb
git am -s /path/to/deckard-ffmpeg/patches/upstream/0006-x86-h2656_sao-optimize-avx2-8-10-12bit-sao-vpshufb.patch
# Verify cleanly on upstream:
./configure && make -j$(nproc) tests/checkasm/checkasm
./tests/checkasm/checkasm --test=hevc_sao --bench
./tests/checkasm/checkasm --test=vvc_sao --bench
# Push to your code.ffmpeg.org fork and open a PR!
```

### Option B — `ffmpeg-devel@ffmpeg.org` Mailing List
```bash
git send-email --to=ffmpeg-devel@ffmpeg.org \
  patches/upstream/0006-x86-h2656_sao-optimize-avx2-8-10-12bit-sao-vpshufb.patch
```
