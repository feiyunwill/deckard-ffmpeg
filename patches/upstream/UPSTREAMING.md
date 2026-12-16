# Upstreaming Standalone Patches to FFmpeg

All patches in `patches/upstream/` are **strictly LGPL-2.1+**, self-contained, verified **bit-exact** with upstream FFmpeg's own `tests/checkasm/checkasm`, and tested with `git apply --check` directly on clean upstream `FFmpeg/FFmpeg` `release/9.1` (`0cad0744d7`).

| Patch | Subsystem | Summary | Unmodified `checkasm --bench` Verification |
|---|---|---|---|
| `0001-swscale-x86-fix-yuv2nv12cX-avx2-dither-and-overrun.patch` | `libswscale/x86` | Fixes upstream AVX2 `NV12`/`NV21` UV dither corruption (`290,059` wrong UV bytes on 4K -> 1080p) and up to 14-byte row overruns (`151` OOB bytes), widened to 16-wide YMM | `yuv2nv12cX_4_512 = 1,028.1 cyc` (`15.49x` vs C), `40/40` parity PASS (`0` diffs, `0` OOB) |
| `0002-x86-h264qpel-add-avx2-8bit-10bit-qpel16.patch` | `libavcodec/x86/h264` | Adds 256-bit YMM AVX2 8-bit & 10-bit `qpel16` (`mc01..mc33`, `put`/`avg`) + fused XMM VEX `qpel8_mc01/03` | Linux GCC (Xeon 6975P-C, zero PGO): **`1.56x–1.99x`** (8-bit) and **`1.93x–2.43x`** (10-bit) vs upstream SSSE3/SSE2 ASM |
| `0003-x86-h264dsp-add-avx2-10bit-v-deblock-and-idct8.patch` | `libavcodec/x86/h264` | Adds 256-bit YMM AVX2 10-bit `v_loop_filter_luma`, 10-bit `idct8_add`, pure-XMM 8-bit `idct8_dc_add` (eliminating 1997 MMX), and dual-block 8-bit `idct8_add4` | Linux GCC (Xeon 6975P-C, zero PGO): **`2.04x`** on `idct8_dc_add_8bpp`, **`1.41x`** on `v_loop_filter_luma_10bpp`, **`1.07x`** on `idct8_add_10bpp` |
| `0004-x86-hevc-add-avx2-16x16-32x32-idct.patch` | `libavcodec/x86/hevc` | Adds 256-bit YMM AVX2 8/10-bit `hevc_idct_{16x16,32x32}` honoring `col_limit` | Linux GCC (Xeon 6975P-C, zero PGO): **`1.99x`** vs AVX on `16x16_10` (`13.62x` vs C), **`1.88x`** vs AVX on `32x32_10` (`17.67x` vs C) |
| `0005-aarch64-neon-prores-10-12bit-idct-and-p010-input.patch` | `libavcodec/aarch64`, `libswscale/aarch64` | First AArch64 NEON 10/12-bit ProRes IDCT + `LD2` NEON `P010LE`/`P012LE`/`P016LE` `swscale` inputs | Apple Silicon M1 (`macos-15` CI): **`3.67x`** (`104.9 -> 28.1 ns`) on 10-bit, **`2.78x`** (`88.0 -> 31.7 ns`) on 12-bit, 3/3 SHA-256 exact |

## Submitting to Upstream FFmpeg

### Option A — `code.ffmpeg.org` (Forgejo Pull Request)
```bash
git clone https://code.ffmpeg.org/FFmpeg/FFmpeg.git ffmpeg-upstream
cd ffmpeg-upstream
git checkout -b fix/swscale-avx2-nv12-overrun
git am -s /path/to/deckard-ffmpeg/patches/upstream/0001-swscale-x86-fix-yuv2nv12cX-avx2-dither-and-overrun.patch
# Verify cleanly on upstream:
./configure && make -j$(nproc) tests/checkasm/checkasm
./tests/checkasm/checkasm --test=sw_scale --bench
# Push to your code.ffmpeg.org fork and open a PR!
```

### Option B — `ffmpeg-devel@ffmpeg.org` Mailing List
```bash
git send-email --to=ffmpeg-devel@ffmpeg.org \
  patches/upstream/0001-swscale-x86-fix-yuv2nv12cX-avx2-dither-and-overrun.patch
```
