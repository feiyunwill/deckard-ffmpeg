# Deckard `libdav1d 1.5.5` Final Boss Patch Series (BSD-2-Clause)

Nine self-contained, strictly **BSD-2-Clause** patches against upstream VideoLAN **`libdav1d 1.5.5`** (base commit `12da134`), verified **100% bit-exact** across:
- **Linux x86-64 GCC** (`ubuntu-24.04` CI, Intel Xeon 6975P-C Granite Rapids, **AVX-512 ICL + AVX2**): **`7,836 / 7,836` `checkasm` tests PASS across 3 random seeds** (`-Dtrim_dsp=false`, zero PGO, zero regressions across all 49 benchmarked kernels!)
- **macOS Apple Silicon M1** (`macos-15` CI, Apple Clang, **ARM64 NEON**): **Full ARM64 `checkasm` PASS across 3 random seeds** (`-Dtrim_dsp=false`, zero PGO)
- **Windows x64 MSVC LTO** (`windows-2022` CI + local Intel Core i7-7800X Skylake-X): **`6,013 / 6,013` `checkasm` tests PASS across 5 random seeds** + **bit-exact 4K 10-bit HDR10 AV1 real-footage MD5 parity** (`75695337369173f788a23e264c4682ed`)

---

## 1. Same-ISA x86-64 AVX2-vs-AVX2 & New ISA Upgrade (`0003`–`0007`)

Measured with **ZERO PGO**, unmodified upstream `dav1d` `checkasm --bench --csv --affinity=0` directly comparing clean upstream `12da134` against patched `12da134` on **Intel Xeon 6975P-C (Granite Rapids, Linux GCC CI)** and **Intel Core i7-7800X (Skylake-X, Windows MSVC)**:

### Exact Same-ISA AVX2-vs-AVX2 (Beating Hand-Written `libdav1d` AVX2 with Better AVX2)

| Patch | Target (`libdav1d 1.5.5` AVX2) | Intel Xeon 6975P-C (Linux GCC, Zero PGO) | Intel i7-7800X (Win64, Zero PGO) | Microarchitectural Upgrade |
|---|---|---:|---:|---|
| `0003-x86-resize-avx2.patch` | `mc_8bpc` `resize_8bpc_avx2` | **`4.83x`** (`70,542 -> 14,594` cyc) | **`3.05x–3.75x`** | 32-row strip-tiled transposed traversal hoisting filter weights & 1-load `vbroadcasti128` + `pshufb` replacing 8-gather per row |
| `0003-x86-resize-avx2.patch` | `mc_16bpc` `resize_16bpc_avx2` | **`2.84x`** (`81,564 -> 28,728` cyc) | **`1.86x–2.00x`** | 32-row strip-tiled hoisting of 16-bit filter & edge-emulation masks + zero-`phaddd` unpack/add reduction |
| `0004-x86-lf-mask-avx2.patch` | `lfmask` `mask_edges_inter_outer_w{1..32}_avx2` | **6/6 wins: `4.17x`** (`w32`), **`3.10x`** (`w16`), **`2.30x`** (`w8`), **`2.13x`** (`w4`), **`1.45x`** (`w2`), **`1.10x`** (`w1`) | **`1.18x–1.94x`** | Gather-free GPR parallel tree packing + full AVX2 `pminub`/`pmovmskb` vectorization for left edges (`h4=4..32`) and `w4=4` top edges |
| `0005-x86-filmgrain-avx2.patch` | `filmgrain_8bpc` `gen_grain_{y,uv}_ar{0..3}_8bpc` (**16/16 wins**) | **`2.21x`** (`y_ar2`), **`2.15x`** (`uv_ar2_422`), **`2.14x`** (`uv_ar2_444`), **`2.12x`** (`y_ar3`), **`1.97x–2.10x`** (all AR2/3), **`1.52x–1.68x`** (AR0), **`1.27x–1.29x`** (AR1) | **`1.12x–1.94x`** | 4-step/8-step parallel GPR LFSR (zero XMM-to-GPR stalls) + pre-folded `noise << shift` off critical path + scalar GPR AR recurrence eliminating XMM-domain `pblendw`/`psrad` chains |
| `0005-x86-filmgrain-avx2.patch` | `filmgrain_16bpc` `gen_grain_{y,uv}_ar{0..3}_16bpc` (**16/16 wins**) | **`1.96x`** (`uv_ar2_422`), **`1.93x`** (`uv_ar2_420`), **`1.92x`** (`uv_ar2_444`), **`1.90x`** (`y_ar2`), **`1.80x–1.89x`** (AR3), **`1.46x–1.67x`** (AR0), **`1.28x–1.30x`** (AR1) | **`1.12x–1.90x`** | Same parallel GPR LFSR + pre-folded `noise << shift` + unrolled 4-pixel scalar AR recurrence for 10/12-bit grain |
| `0006-x86-cdef16-avx2.patch` | `cdef_16bpc` `cdef_filter_8x8_{01,10,11}_16bpc` (**3/3 8×8 wins**) | **`1.12x`** (`01`), **`1.11x`** (`11`), **`1.09x`** (`10`) (`4x4`/`4x8` `0.99x–1.00x` untouched) | **`1.09x–1.21x`** | Direction-specialized jump-table kernels with pre-padded dual-row YMM buffers & `pmulhuw` reciprocal shift replacing variable `psrlw` |

### New ISA Upgrade (Explicitly Separated from Same-ISA: New AVX2 vs Upstream SSE4.1)

| Patch | Target (`libdav1d 1.5.5`) | Intel Xeon 6975P-C (Linux GCC, Zero PGO) | Intel i7-7800X (Win64, Zero PGO) | Implementation |
|---|---|---:|---:|---|
| `0007-x86-refmvs-load-tmvs-avx2.patch` | `refmvs` `load_tmvs_avx2` (upstream stops at `sse4`) | **`1.27x–1.34x`** vs SSE4.1 (**`1.92x–2.06x`** vs C, 3 seeds) | **`2.39x–2.67x`** vs SSE4.1 (**`3.57x`** vs C) | 8-block aligned superblock AVX2 temporal MV projection with uniform-chunk fast path & 32-block YMM `inv_mv_pat` init (`ALIGN 64` preserved for `save_tmvs_avx512icl`) |

---

## 2. Same-ISA ARM64 NEON-vs-NEON on Apple Silicon M1 (`0008`–`0009`)

Measured with **ZERO PGO**, unmodified `dav1d` `checkasm --bench --csv` across 3 independent CI runs on **Apple Silicon M1 (`macos-15`, Apple Clang)** directly beating Martin Storsjö's hand-written `libdav1d` ARM64 NEON assembly under the **exact same baseline ARMv8.0 NEON ISA**:

| Patch | Target (`libdav1d 1.5.5` ARM64 NEON) | Apple Silicon M1 (Zero PGO, `checkasm --csv`) | Microarchitectural Upgrade |
|---|---|---|---|
| `0009-arm64-wiener16-neon.patch` | `looprestoration_16bpc` `wiener_{5,7}tap_{10,12}bpc_neon` (**4/4 unanimous wins across 3 runs**) | **`wiener_7tap_10bpc` `1.12x–1.35x`**, **`wiener_7tap_12bpc` `1.13x–1.22x`**, **`wiener_5tap_12bpc` `1.11x–1.23x`**, **`wiener_5tap_10bpc` `1.12x–1.14x`** | Fused symmetric tap pairing & reduced narrowing/widening overhead in 10/12-bit horizontal + vertical Wiener filter |
| `0008-arm64-ipred-paeth-neon.patch` | `ipred_8bpc` & `ipred_16bpc` `intra_pred_paeth_w*_neon` | **`w64_8bpc` `1.37x`** (`142–156 -> 102–114 ns`), **`w32_16bpc` `1.28x–1.41x`**, **`w64_16bpc` `1.12x–1.37x`**, **`w16_16bpc` `1.05x–1.27x`**, **`w16_8bpc` up to `1.21x`** | Algebraic sign/magnitude Paeth eliminating 16-bit `usubl`/`uaddw`/`sqxtun` widening on 8-bit; hoisted `A`/`ldiff` & `negB`/`tdiff` + dedicated hoisted `w16` `stp` loop on 16-bit |

---

## 3. Portable C Entropy & Coefficient Decoding (`0001`–`0002`)

| Patch | Target | Description |
|---|---|---|
| `0001-packed-2d-scan-descriptors.patch` | `src/scan.c`, `src/recon_tmpl.c`, `src/lib.c` | Pre-packs `(rc \| (lo_ctx_offset << 10) \| (hi_flag << 15))` into 16-bit `dav1d_scan_ctx[tx]` tables initialized via `pthread_once`, eliminating per-coefficient 2D coordinate extraction and lookup indirection in `decode_coefs()` |
| `0002-inline-msac-bool-equi.patch` | `src/msac.c`, `src/msac.h`, `src/x86/msac.h` | Inlines 10-op scalar `dav1d_msac_decode_bool_equi_inline` and register-cached `dav1d_msac_decode_bools` with cold `dav1d_msac_refill_c` call on x86-64 |

---

## 4. Real-Footage End-to-End 4K 10-bit HDR10 AV1 Cinema Decode Proof

Measured with identical MSVC Release builds of upstream `dav1d 1.5.5` (`12da134`) vs patched `dav1d 1.5.5` (`0001`–`0009`), **ZERO PGO**, **pure AVX2**, 5-run interleaved median on **Intel Core i7-7800X (6C/12T)** decoding **438 real frames** of a **4K 10-bit HDR10 (`yuv420p10le`, BT.2020 PQ) Blu-ray AV1** cinema clip (`-c:v copy` stream extract):

- **Bit-exact decoded MD5 parity (all 438 frames):** `75695337369173f788a23e264c4682ed == 75695337369173f788a23e264c4682ed` (**0 byte differences**)
- **1-Thread (pure SW):** `19.634 s (22.31 fps)` -> **`19.071 s (22.97 fps)` = `+2.95%`**
- **6-Thread (pure SW):** `7.391 s (59.26 fps)` -> **`6.988 s (62.68 fps)` = `+5.77%`** *(crosses 60 fps real-time 4K 10-bit HDR10 AV1 pure software decode on a 6-core CPU)*

## Applying & Verifying Standalone

```bash
git clone https://code.videolan.org/videolan/dav1d.git && cd dav1d
git checkout 12da134
for p in /path/to/deckard-ffmpeg/patches/dav1d/*.patch; do git apply "$p"; done
meson setup build --buildtype=release -Dtrim_dsp=false -Denable_tests=true
ninja -C build tests/checkasm
./build/tests/checkasm 1
./build/tests/checkasm --bench --csv --test=mc_8bpc --function="resize*"
```
