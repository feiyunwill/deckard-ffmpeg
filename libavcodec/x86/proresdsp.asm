;******************************************************************************
;* x86-SIMD-optimized IDCT for prores
;* this is identical to "simple" IDCT written by Michael Niedermayer
;* except for the clip range
;*
;* Copyright (c) 2011 Ronald S. Bultje <rsbultje@gmail.com>
;*
;* This file is part of FFmpeg.
;*
;* FFmpeg is free software; you can redistribute it and/or
;* modify it under the terms of the GNU Lesser General Public
;* License as published by the Free Software Foundation; either
;* version 2.1 of the License, or (at your option) any later version.
;*
;* FFmpeg is distributed in the hope that it will be useful,
;* but WITHOUT ANY WARRANTY; without even the implied warranty of
;* MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
;* Lesser General Public License for more details.
;*
;* You should have received a copy of the GNU Lesser General Public
;* License along with FFmpeg; if not, write to the Free Software
;* 51, Inc., Foundation Franklin Street, Fifth Floor, Boston, MA 02110-1301 USA
;******************************************************************************

%include "libavutil/x86/x86util.asm"

%if ARCH_X86_64

SECTION_RODATA

pw_88:      times 8 dw 0x2008
cextern pw_1
cextern pw_4
cextern pw_1019
; Below are defined in simple_idct10.asm built from selecting idctdsp
cextern w4_plus_w2_hi
cextern w4_min_w2_hi
cextern w4_plus_w6_hi
cextern w4_min_w6_hi
cextern w1_plus_w3_hi
cextern w3_min_w1_hi
cextern w7_plus_w3_hi
cextern w3_min_w7_hi
cextern w1_plus_w5
cextern w5_min_w1
cextern w5_plus_w7
cextern w7_min_w5

%include "libavcodec/x86/simple_idct10_template.asm"

%if HAVE_AVX2_EXTERNAL
align 32
pd_w1_12: times 8 dd 45451
align 32
pd_w2_12: times 8 dd 42813
align 32
pd_w3_12: times 8 dd 38531
align 32
pd_w4_12: times 8 dd 32767
align 32
pd_w5_12: times 8 dd 25746
align 32
pd_w6_12: times 8 dd 17734
align 32
pd_w7_12: times 8 dd  9041
align 32
pd_round_row12: times 8 dd 1<<(16-1)
pw_col_bias_12: times 8 dw 8192
pd_col_round12: times 8 dd 2
pw_4091:    times 8 dw 4091
align 32
pw_1_256:       times 16 dw 1
pw_88_256:      times 16 dw 0x2008
pw_4_256:       times 16 dw 4
pw_1019_256:    times 16 dw 1019
w4_plus_w4_10:  times 8 dw 16384,  16384
w4_min_w4_10:   times 8 dw 16384, -16384
w2_plus_w6_10:  times 8 dw 21407,   8867
w6_min_w2_10:   times 8 dw  8867, -21407
w1_plus_w3_256: times 8 dw 22725,  19265
w3_min_w1_256:  times 8 dw 19265, -22725
w7_plus_w3_256: times 8 dw  4520,  19265
w3_min_w7_256:  times 8 dw 19265,  -4520
w1_plus_w5_256: times 8 dw 22725,  12873
w5_min_w1_256:  times 8 dw 12873, -22725
w5_plus_w7_256: times 8 dw 12873,   4520
w7_min_w5_256:  times 8 dw  4520, -12873
pd_hi16_mask:       times 8 dd 0xFFFF0000
pd_col_round12_w4:  times 8 dd 65534
pw_col_bias_12_256: times 16 dw 8192
pw_4091_256:        times 16 dw 4091
w4_plus_w4_12:      times 8 dw  32767,  32767
w4_min_w4_12:       times 8 dw  32767, -32767
w2m_plus_w6_12:     times 8 dw -22723,  17734
w6_plus_w2m_12:     times 8 dw  17734,  22723
w1m_plus_w3m_12:    times 8 dw -20085, -27005
w3m_min_w7_12:      times 8 dw -27005,  -9041
w5_plus_w1m_12:     times 8 dw  25746,  20085
w7_min_w5_12:       times 8 dw   9041, -25746
w5_plus_w7_12:      times 8 dw  25746,   9041
w1m_min_w5_12:      times 8 dw  20085, -25746
w7_plus_w3m_12:     times 8 dw   9041, -27005
w3m_plus_w1m_12:    times 8 dw -27005,  20085
prores_run_cb_tbl:  dw 2<<8, 2<<8, 1<<8, 1<<8, 0<<8, 5<<8, 5<<8, 5<<8, 5<<8, 4<<8, 4<<8, 4<<8, 4<<8, 4<<8, 4<<8, 6<<8
prores_lev_cb_tbl:  dw 0<<10, 3<<10, 1<<10, 2<<10, 0<<10, 4<<10, 4<<10, 4<<10, 4<<10, 6<<10
%endif

SECTION .text

define_constants _hi

%macro idct_fn 0
cglobal prores_idct_put_10, 4, 4, 14, pixels, lsize, block, qmat
    IDCT_FN    pw_1, 15, pw_88, 18, "put", pw_4, pw_1019, r3
    RET
%endmacro

INIT_XMM sse2
idct_fn
%if HAVE_AVX_EXTERNAL
INIT_XMM avx
idct_fn
%endif

%if HAVE_AVX2_EXTERNAL
%macro IDCT10_EVEN_YMM 1 ; rsp_base
    SBUTTERFLY3 wd,  0,  1, 10, 13
    SBUTTERFLY3 wd, 10, 13,  8, 12
    pmaddwd     m4,  m0, [w4_min_w4_10]
    pmaddwd     m5,  m1, [w4_min_w4_10]
    pmaddwd     m0, [w4_plus_w4_10]
    pmaddwd     m1, [w4_plus_w4_10]
    pmaddwd     m2, m10, [w6_min_w2_10]
    pmaddwd     m3, m13, [w6_min_w2_10]
    pmaddwd     m8, m10, [w2_plus_w6_10]
    pmaddwd     m9, m13, [w2_plus_w6_10]
    psubd       m6,  m0,  m8
    psubd       m7,  m1,  m9
    paddd       m0,  m8
    paddd       m1,  m9
    paddd       m8,  m4,  m2
    paddd       m9,  m5,  m3
    psubd       m4,  m2
    psubd       m5,  m3

    mova [rsp+%1+  0], m0
    mova [rsp+%1+ 32], m1
    mova [rsp+%1+ 64], m8
    mova [rsp+%1+ 96], m9
    mova [rsp+%1+128], m4
    mova [rsp+%1+160], m5
    mova [rsp+%1+192], m6
    mova [rsp+%1+224], m7
%endmacro

%macro IDCT10_ODD_SHPK_YMM 2 ; rsp_base, shift
    SBUTTERFLY3 wd,  0,  1, 10,  8
    pmaddwd     m2,  m0, [w3_min_w7_256]
    pmaddwd     m3,  m1, [w3_min_w7_256]
    pmaddwd     m4,  m0, [w5_min_w1_256]
    pmaddwd     m5,  m1, [w5_min_w1_256]
    pmaddwd     m6,  m0, [w7_min_w5_256]
    pmaddwd     m7,  m1, [w7_min_w5_256]
    pmaddwd     m0, [w1_plus_w3_256]
    pmaddwd     m1, [w1_plus_w3_256]

    SBUTTERFLY3 wd,  8,  9, 13, 11
    pmaddwd     m10, m8, [w1_plus_w5_256]
    pmaddwd     m11, m9, [w1_plus_w5_256]
    pmaddwd     m12, m8, [w5_plus_w7_256]
    pmaddwd     m13, m9, [w5_plus_w7_256]
    psubd       m2,  m10
    psubd       m3,  m11
    paddd       m0,  m12
    paddd       m1,  m13
    pmaddwd     m12, m8, [w7_plus_w3_256]
    pmaddwd     m13, m9, [w7_plus_w3_256]
    pmaddwd     m8, [w3_min_w1_256]
    pmaddwd     m9, [w3_min_w1_256]
    paddd       m4,  m12
    paddd       m5,  m13
    paddd       m6,  m8
    paddd       m7,  m9

    mova        m8,  [rsp+%1+  0]
    mova        m9,  [rsp+%1+ 32]
    SUMSUB_SHPK m8,  m9,  m10, m11, m0,  m1,  %2
    mova        m0,  [rsp+%1+ 64]
    mova        m1,  [rsp+%1+ 96]
    SUMSUB_SHPK m0,  m1,  m9,  m11, m2,  m3,  %2
    mova        m1,  [rsp+%1+128]
    mova        m2,  [rsp+%1+160]
    SUMSUB_SHPK m1,  m2,  m11, m3,  m4,  m5,  %2
    mova        m2,  [rsp+%1+192]
    mova        m3,  [rsp+%1+224]
    SUMSUB_SHPK m2,  m3,  m4,  m5,  m6,  m7,  %2
%endmacro

%macro LOAD_DUAL_QMAT 2 ; reg_num, row_byte_off (for xm before SWAP!)
    mova           xm%1, [blockq + %2]
    vinserti128    m%1, m%1, [blockq + %2 + 128], 1
    vbroadcasti128 m14, [qmatq + %2]
    pmullw         m%1, m14
%endmacro

%macro LOAD_DUAL2_QMAT 2 ; reg_num, row_byte_off (separate blk0/blk1 pointers)
    mova           xm%1, [blk0q + %2]
    vinserti128    m%1, m%1, [blk1q + %2], 1
    vbroadcasti128 m14, [qmatq + %2]
    pmullw         m%1, m14
%endmacro

%macro ZERO_DUAL2_BLOCKS 0
    vpxor          m14, m14, m14
    vmovdqa [blk0q +  0], m14
    vmovdqa [blk0q + 32], m14
    vmovdqa [blk0q + 64], m14
    vmovdqa [blk0q + 96], m14
    vmovdqa [blk1q +  0], m14
    vmovdqa [blk1q + 32], m14
    vmovdqa [blk1q + 64], m14
    vmovdqa [blk1q + 96], m14
%endmacro

INIT_YMM avx2
cglobal prores_idct_put2_10, 5, 6, 15, 384, out0, out1, lsize, block, qmat, lsize3
    LOAD_DUAL_QMAT 10,  0
    LOAD_DUAL_QMAT  8, 32
    LOAD_DUAL_QMAT 13, 64
    LOAD_DUAL_QMAT 12, 96
    paddw          m10, [pw_1_256]

    IDCT10_EVEN_YMM 0

    LOAD_DUAL_QMAT 10,  16
    LOAD_DUAL_QMAT  8,  48
    LOAD_DUAL_QMAT 13,  80
    LOAD_DUAL_QMAT 11, 112

    IDCT10_ODD_SHPK_YMM 0, 15

    TRANSPOSE8x8W 8, 0, 1, 2, 4, 11, 9, 10, 3
    mova   [rsp +  0], m0
    mova   [rsp + 32], m2
    mova   [rsp + 64], m11
    mova   [rsp + 96], m10
    SWAP         8, 10
    SWAP         1,  8
    SWAP         4, 13
    SWAP         9, 12

    paddw  m10, [pw_88_256]
    IDCT10_EVEN_YMM 128

    mova   m10, [rsp +  0]
    mova   m8,  [rsp + 32]
    mova   m13, [rsp + 64]
    mova   m11, [rsp + 96]
    IDCT10_ODD_SHPK_YMM 128, 18

    mova   m3, [pw_4_256]
    mova   m5, [pw_1019_256]
    pmaxsw m8,  m3
    pmaxsw m0,  m3
    pmaxsw m1,  m3
    pmaxsw m2,  m3
    pmaxsw m4,  m3
    pmaxsw m11, m3
    pmaxsw m9,  m3
    pmaxsw m10, m3
    pminsw m8,  m5
    pminsw m0,  m5
    pminsw m1,  m5
    pminsw m2,  m5
    pminsw m4,  m5
    pminsw m11, m5
    pminsw m9,  m5
    pminsw m10, m5

    lea         lsize3q, [lsizeq * 3]
    lea         blockq,  [out0q + 16]
    cmp         blockq,  out1q
    je .horiz

    vextracti128 [out0q           ], m8,  0
    vextracti128 [out1q           ], m8,  1
    vextracti128 [out0q + lsizeq  ], m0,  0
    vextracti128 [out1q + lsizeq  ], m0,  1
    vextracti128 [out0q + lsizeq*2], m1,  0
    vextracti128 [out1q + lsizeq*2], m1,  1
    vextracti128 [out0q + lsize3q ], m2,  0
    vextracti128 [out1q + lsize3q ], m2,  1
    lea          out0q, [out0q + lsizeq * 4]
    lea          out1q, [out1q + lsizeq * 4]
    vextracti128 [out0q           ], m4,  0
    vextracti128 [out1q           ], m4,  1
    vextracti128 [out0q + lsizeq  ], m11, 0
    vextracti128 [out1q + lsizeq  ], m11, 1
    vextracti128 [out0q + lsizeq*2], m9,  0
    vextracti128 [out1q + lsizeq*2], m9,  1
    vextracti128 [out0q + lsize3q ], m10, 0
    vextracti128 [out1q + lsize3q ], m10, 1
    RET

.horiz:
    movu [out0q           ], m8
    movu [out0q + lsizeq  ], m0
    movu [out0q + lsizeq*2], m1
    movu [out0q + lsize3q ], m2
    lea  out0q, [out0q + lsizeq * 4]
    movu [out0q           ], m4
    movu [out0q + lsizeq  ], m11
    movu [out0q + lsizeq*2], m9
    movu [out0q + lsize3q ], m10
    RET

INIT_YMM avx2
cglobal prores_idct_put2h_10, 5, 6, 15, 384, out, lsize, blk0, blk1, qmat, lsize3
    LOAD_DUAL2_QMAT 10,  0
    LOAD_DUAL2_QMAT  8, 32
    LOAD_DUAL2_QMAT 13, 64
    LOAD_DUAL2_QMAT 12, 96
    paddw          m10, [pw_1_256]

    IDCT10_EVEN_YMM 0

    LOAD_DUAL2_QMAT 10,  16
    LOAD_DUAL2_QMAT  8,  48
    LOAD_DUAL2_QMAT 13,  80
    LOAD_DUAL2_QMAT 11, 112
    ZERO_DUAL2_BLOCKS

    IDCT10_ODD_SHPK_YMM 0, 15

    TRANSPOSE8x8W  8, 0, 1, 2, 4, 11, 9, 10, 3
    mova           [rsp + 256], m0
    mova           [rsp + 288], m2
    mova           [rsp + 320], m11
    mova           [rsp + 352], m10
    SWAP           8, 10
    SWAP           1,  8
    SWAP           4, 13
    SWAP           9, 12

    paddw          m10, [pw_88_256]
    IDCT10_EVEN_YMM 0

    mova           m10, [rsp + 256]
    mova           m8,  [rsp + 288]
    mova           m13, [rsp + 320]
    mova           m11, [rsp + 352]
    IDCT10_ODD_SHPK_YMM 0, 18

    mova   m3, [pw_4_256]
    mova   m5, [pw_1019_256]
    pmaxsw m8,  m3
    pmaxsw m0,  m3
    pmaxsw m1,  m3
    pmaxsw m2,  m3
    pmaxsw m4,  m3
    pmaxsw m11, m3
    pmaxsw m9,  m3
    pmaxsw m10, m3
    pminsw m8,  m5
    pminsw m0,  m5
    pminsw m1,  m5
    pminsw m2,  m5
    pminsw m4,  m5
    pminsw m11, m5
    pminsw m9,  m5
    pminsw m10, m5

    lea         lsize3q, [lsizeq * 3]
    movu [outq           ], m8
    movu [outq + lsizeq  ], m0
    movu [outq + lsizeq*2], m1
    movu [outq + lsize3q ], m2
    lea  outq, [outq + lsizeq * 4]
    movu [outq           ], m4
    movu [outq + lsizeq  ], m11
    movu [outq + lsizeq*2], m9
    movu [outq + lsize3q ], m10
    RET

%macro IDCT12_EVEN_YMM 2 ; rsp_base, round_const
    SBUTTERFLY3 wd,  0,  1, 10, 13
    SBUTTERFLY3 wd, 10, 13,  8, 12
    mova        m14, [%2]
    pmaddwd     m4,  m0, [w4_min_w4_12]
    pmaddwd     m5,  m1, [w4_min_w4_12]
    pmaddwd     m0, [w4_plus_w4_12]
    pmaddwd     m1, [w4_plus_w4_12]
    paddd       m4,  m14
    paddd       m5,  m14
    paddd       m0,  m14
    paddd       m1,  m14

    mova        m14, [pd_hi16_mask]
    pslld       m8,  m10, 16
    pslld       m9,  m13, 16
    pand        m12, m10, m14
    pand        m15, m13, m14
    pmaddwd     m2,  m10, [w6_plus_w2m_12]
    pmaddwd     m3,  m13, [w6_plus_w2m_12]
    pmaddwd     m10, [w2m_plus_w6_12]
    pmaddwd     m13, [w2m_plus_w6_12]
    paddd       m10, m8
    paddd       m13, m9
    psubd       m2,  m12
    psubd       m3,  m15

    psubd       m6,  m0,  m10
    psubd       m7,  m1,  m13
    paddd       m0,  m10
    paddd       m1,  m13
    paddd       m8,  m4,  m2
    paddd       m9,  m5,  m3
    psubd       m4,  m2
    psubd       m5,  m3

    mova [rsp+%1+  0], m0
    mova [rsp+%1+ 32], m1
    mova [rsp+%1+ 64], m8
    mova [rsp+%1+ 96], m9
    mova [rsp+%1+128], m4
    mova [rsp+%1+160], m5
    mova [rsp+%1+192], m6
    mova [rsp+%1+224], m7
%endmacro

%macro IDCT12_ODD_SHPK_YMM 2 ; rsp_base, shift
    SBUTTERFLY3 wd,  0,  1, 10,  8
    SBUTTERFLY3 wd,  8,  9, 13, 11

    mova        m14, [pd_hi16_mask]
    pslld       m10, m0, 16
    pslld       m11, m1, 16
    pand        m12, m0, m14
    pand        m13, m1, m14

    pmaddwd     m6,  m0, [w7_min_w5_12]
    pmaddwd     m7,  m1, [w7_min_w5_12]
    pmaddwd     m2,  m0, [w3m_min_w7_12]
    pmaddwd     m3,  m1, [w3m_min_w7_12]
    paddd       m2,  m10
    paddd       m3,  m11
    pmaddwd     m4,  m0, [w5_plus_w1m_12]
    pmaddwd     m5,  m1, [w5_plus_w1m_12]
    psubd       m4,  m12
    psubd       m5,  m13
    pmaddwd     m0, [w1m_plus_w3m_12]
    pmaddwd     m1, [w1m_plus_w3m_12]
    paddd       m10, m12
    paddd       m11, m13
    paddd       m0,  m10
    paddd       m1,  m11

    pmaddwd     m10, m8, [w5_plus_w7_12]
    pmaddwd     m11, m9, [w5_plus_w7_12]
    paddd       m0,  m10
    paddd       m1,  m11

    pslld       m10, m8, 16
    pslld       m11, m9, 16
    pand        m12, m8, m14
    pand        m13, m9, m14

    pmaddwd     m14, m8, [w1m_min_w5_12]
    pmaddwd     m15, m9, [w1m_min_w5_12]
    psubd       m14, m10
    psubd       m15, m11
    paddd       m2,  m14
    paddd       m3,  m15

    pmaddwd     m14, m8, [w7_plus_w3m_12]
    pmaddwd     m15, m9, [w7_plus_w3m_12]
    paddd       m14, m12
    paddd       m15, m13
    paddd       m4,  m14
    paddd       m5,  m15

    pmaddwd     m8,  [w3m_plus_w1m_12]
    pmaddwd     m9,  [w3m_plus_w1m_12]
    psubd       m10, m12
    psubd       m11, m13
    paddd       m8,  m10
    paddd       m9,  m11
    paddd       m6,  m8
    paddd       m7,  m9

    mova        m8,  [rsp+%1+  0]
    mova        m9,  [rsp+%1+ 32]
    SUMSUB_SHPK m8,  m9,  m10, m11, m0,  m1,  %2
    mova        m0,  [rsp+%1+ 64]
    mova        m1,  [rsp+%1+ 96]
    SUMSUB_SHPK m0,  m1,  m9,  m11, m2,  m3,  %2
    mova        m1,  [rsp+%1+128]
    mova        m2,  [rsp+%1+160]
    SUMSUB_SHPK m1,  m2,  m11, m3,  m4,  m5,  %2
    mova        m2,  [rsp+%1+192]
    mova        m3,  [rsp+%1+224]
    SUMSUB_SHPK m2,  m3,  m4,  m5,  m6,  m7,  %2
%endmacro

INIT_YMM avx2
cglobal prores_idct_put2_12, 5, 6, 16, 384, out0, out1, lsize, block, qmat, lsize3
    LOAD_DUAL_QMAT 10,  0
    LOAD_DUAL_QMAT  8, 32
    LOAD_DUAL_QMAT 13, 64
    LOAD_DUAL_QMAT 12, 96

    paddw          m15, m10, [pw_1_256]
    psraw          m15, 1
    mova           [rsp + 288], m15
    por            m15, m8, m13
    por            m15, m15, m12
    mova           [rsp + 256], m15

    IDCT12_EVEN_YMM 0, pd_round_row12

    LOAD_DUAL_QMAT 10,  16
    LOAD_DUAL_QMAT  8,  48
    LOAD_DUAL_QMAT 13,  80
    LOAD_DUAL_QMAT 11, 112

    por            m15, m10, m8
    por            m15, m15, m13
    por            m15, m15, m11
    por            m15, m15, [rsp + 256]
    pxor           m14, m14
    pcmpeqw        m15, m14
    mova           [rsp + 256], m15

    IDCT12_ODD_SHPK_YMM 0, 16

    mova           m14, [rsp + 256]
    mova           m15, [rsp + 288]
    pblendvb       m8,  m8,  m15, m14
    pblendvb       m0,  m0,  m15, m14
    pblendvb       m1,  m1,  m15, m14
    pblendvb       m2,  m2,  m15, m14
    pblendvb       m4,  m4,  m15, m14
    pblendvb       m11, m11, m15, m14
    pblendvb       m9,  m9,  m15, m14
    pblendvb       m10, m10, m15, m14

    TRANSPOSE8x8W  8, 0, 1, 2, 4, 11, 9, 10, 3
    mova           [rsp + 256], m0
    mova           [rsp + 288], m2
    mova           [rsp + 320], m11
    mova           [rsp + 352], m10
    SWAP           8, 10
    SWAP           1,  8
    SWAP           4, 13
    SWAP           9, 12

    paddw          m10, [pw_col_bias_12_256]
    IDCT12_EVEN_YMM 0, pd_col_round12_w4

    mova           m10, [rsp + 256]
    mova           m8,  [rsp + 288]
    mova           m13, [rsp + 320]
    mova           m11, [rsp + 352]
    IDCT12_ODD_SHPK_YMM 0, 17

    mova           m3, [pw_4_256]
    mova           m5, [pw_4091_256]
    pmaxsw         m8,  m3
    pmaxsw         m0,  m3
    pmaxsw         m1,  m3
    pmaxsw         m2,  m3
    pmaxsw         m4,  m3
    pmaxsw         m11, m3
    pmaxsw         m9,  m3
    pmaxsw         m10, m3
    pminsw         m8,  m5
    pminsw         m0,  m5
    pminsw         m1,  m5
    pminsw         m2,  m5
    pminsw         m4,  m5
    pminsw         m11, m5
    pminsw         m9,  m5
    pminsw         m10, m5

    lea            lsize3q, [lsizeq * 3]
    lea            blockq,  [out0q + 16]
    cmp            blockq,  out1q
    je .horiz

    vextracti128   [out0q           ], m8,  0
    vextracti128   [out1q           ], m8,  1
    vextracti128   [out0q + lsizeq  ], m0,  0
    vextracti128   [out1q + lsizeq  ], m0,  1
    vextracti128   [out0q + lsizeq*2], m1,  0
    vextracti128   [out1q + lsizeq*2], m1,  1
    vextracti128   [out0q + lsize3q ], m2,  0
    vextracti128   [out1q + lsize3q ], m2,  1
    lea            out0q, [out0q + lsizeq * 4]
    lea            out1q, [out1q + lsizeq * 4]
    vextracti128   [out0q           ], m4,  0
    vextracti128   [out1q           ], m4,  1
    vextracti128   [out0q + lsizeq  ], m11, 0
    vextracti128   [out1q + lsizeq  ], m11, 1
    vextracti128   [out0q + lsizeq*2], m9,  0
    vextracti128   [out1q + lsizeq*2], m9,  1
    vextracti128   [out0q + lsize3q ], m10, 0
    vextracti128   [out1q + lsize3q ], m10, 1
    RET

.horiz:
    movu           [out0q           ], m8
    movu           [out0q + lsizeq  ], m0
    movu           [out0q + lsizeq*2], m1
    movu           [out0q + lsize3q ], m2
    lea            out0q, [out0q + lsizeq * 4]
    movu           [out0q           ], m4
    movu           [out0q + lsizeq  ], m11
    movu           [out0q + lsizeq*2], m9
    movu           [out0q + lsize3q ], m10
    RET

INIT_YMM avx2
cglobal prores_idct_put2h_12, 5, 6, 16, 384, out, lsize, blk0, blk1, qmat, lsize3
    LOAD_DUAL2_QMAT 10,  0
    LOAD_DUAL2_QMAT  8, 32
    LOAD_DUAL2_QMAT 13, 64
    LOAD_DUAL2_QMAT 12, 96

    paddw          m15, m10, [pw_1_256]
    psraw          m15, 1
    mova           [rsp + 288], m15
    por            m15, m8, m13
    por            m15, m15, m12
    mova           [rsp + 256], m15

    IDCT12_EVEN_YMM 0, pd_round_row12

    LOAD_DUAL2_QMAT 10,  16
    LOAD_DUAL2_QMAT  8,  48
    LOAD_DUAL2_QMAT 13,  80
    LOAD_DUAL2_QMAT 11, 112
    ZERO_DUAL2_BLOCKS

    por            m15, m10, m8
    por            m15, m15, m13
    por            m15, m15, m11
    por            m15, m15, [rsp + 256]
    pxor           m14, m14
    pcmpeqw        m15, m14
    mova           [rsp + 256], m15

    IDCT12_ODD_SHPK_YMM 0, 16

    mova           m14, [rsp + 256]
    mova           m15, [rsp + 288]
    pblendvb       m8,  m8,  m15, m14
    pblendvb       m0,  m0,  m15, m14
    pblendvb       m1,  m1,  m15, m14
    pblendvb       m2,  m2,  m15, m14
    pblendvb       m4,  m4,  m15, m14
    pblendvb       m11, m11, m15, m14
    pblendvb       m9,  m9,  m15, m14
    pblendvb       m10, m10, m15, m14

    TRANSPOSE8x8W  8, 0, 1, 2, 4, 11, 9, 10, 3
    mova           [rsp + 256], m0
    mova           [rsp + 288], m2
    mova           [rsp + 320], m11
    mova           [rsp + 352], m10
    SWAP           8, 10
    SWAP           1,  8
    SWAP           4, 13
    SWAP           9, 12

    paddw          m10, [pw_col_bias_12_256]
    IDCT12_EVEN_YMM 0, pd_col_round12_w4

    mova           m10, [rsp + 256]
    mova           m8,  [rsp + 288]
    mova           m13, [rsp + 320]
    mova           m11, [rsp + 352]
    IDCT12_ODD_SHPK_YMM 0, 17

    mova           m3, [pw_4_256]
    mova           m5, [pw_4091_256]
    pmaxsw         m8,  m3
    pmaxsw         m0,  m3
    pmaxsw         m1,  m3
    pmaxsw         m2,  m3
    pmaxsw         m4,  m3
    pmaxsw         m11, m3
    pmaxsw         m9,  m3
    pmaxsw         m10, m3
    pminsw         m8,  m5
    pminsw         m0,  m5
    pminsw         m1,  m5
    pminsw         m2,  m5
    pminsw         m4,  m5
    pminsw         m11, m5
    pminsw         m9,  m5
    pminsw         m10, m5

    lea            lsize3q, [lsizeq * 3]
    movu           [outq           ], m8
    movu           [outq + lsizeq  ], m0
    movu           [outq + lsizeq*2], m1
    movu           [outq + lsize3q ], m2
    lea            outq, [outq + lsizeq * 4]
    movu           [outq           ], m4
    movu           [outq + lsizeq  ], m11
    movu           [outq + lsizeq*2], m9
    movu           [outq + lsize3q ], m10
    RET
%endif

%if HAVE_AVX2_EXTERNAL
%macro AB_TERMS_12_AVX2 1
    pmulld      m8, m0, [pd_w4_12]
%if %1
    paddd       m8, [pd_round_row12]
%endif
    pmulld      m9, m2, [pd_w2_12]
    paddd       m8, m9
    pmulld      m9, m4, [pd_w4_12]
    paddd       m8, m9
    pmulld      m9, m6, [pd_w6_12]
    paddd       m8, m9

    pmulld      m10, m0, [pd_w4_12]
%if %1
    paddd       m10, [pd_round_row12]
%endif
    pmulld      m9, m2, [pd_w6_12]
    paddd       m10, m9
    pmulld      m9, m4, [pd_w4_12]
    psubd       m10, m9
    pmulld      m9, m6, [pd_w2_12]
    psubd       m10, m9

    pmulld      m11, m0, [pd_w4_12]
%if %1
    paddd       m11, [pd_round_row12]
%endif
    pmulld      m9, m2, [pd_w6_12]
    psubd       m11, m9
    pmulld      m9, m4, [pd_w4_12]
    psubd       m11, m9
    pmulld      m9, m6, [pd_w2_12]
    paddd       m11, m9

    pmulld      m12, m0, [pd_w4_12]
%if %1
    paddd       m12, [pd_round_row12]
%endif
    pmulld      m9, m2, [pd_w2_12]
    psubd       m12, m9
    pmulld      m9, m4, [pd_w4_12]
    paddd       m12, m9
    pmulld      m9, m6, [pd_w6_12]
    psubd       m12, m9

    pmulld      m13, m1, [pd_w1_12]
    pmulld      m9,  m3, [pd_w3_12]
    paddd       m13, m9
    pmulld      m9,  m5, [pd_w5_12]
    paddd       m13, m9
    pmulld      m9,  m7, [pd_w7_12]
    paddd       m13, m9

    pmulld      m14, m1, [pd_w3_12]
    pmulld      m9,  m3, [pd_w7_12]
    psubd       m14, m9
    pmulld      m9,  m5, [pd_w1_12]
    psubd       m14, m9
    pmulld      m9,  m7, [pd_w5_12]
    psubd       m14, m9

    pmulld      m15, m1, [pd_w5_12]
    pmulld      m9,  m3, [pd_w1_12]
    psubd       m15, m9
    pmulld      m9,  m5, [pd_w7_12]
    paddd       m15, m9
    pmulld      m9,  m7, [pd_w3_12]
    paddd       m15, m9

    pmulld      m0, m1, [pd_w7_12]
    pmulld      m9, m3, [pd_w5_12]
    psubd       m0, m9
    pmulld      m9, m5, [pd_w3_12]
    paddd       m0, m9
    pmulld      m9, m7, [pd_w1_12]
    psubd       m0, m9
%endmacro

%macro COMBINE_PACK_ROW_REG_12 6
    paddd        m%4, %1, %2
    psrad        m%4, %3
    psubd        m%5, %1, %2
    psrad        m%5, %3
    vextracti128 xm%6, m%4, 1
    packssdw     xm%4, xm%6
    vextracti128 xm%6, m%5, 1
    packssdw     xm%5, xm%6
%endmacro

%macro COMBINE_PACK_CLIP_PUT_12 5
    paddd        m1, %1, %2
    psubd        m2, %1, %2
    psrad        m1, %3
    psrad        m2, %3
    vextracti128 xm3, m1, 0
    vextracti128 xm4, m1, 1
    packssdw     xm3, xm4
    pmaxsw       xm3, [pw_4]
    pminsw       xm3, [pw_4091]
    imul         r4, lsizeq, %4
    mova         [pixelsq+r4], xm3
    vextracti128 xm3, m2, 0
    vextracti128 xm4, m2, 1
    packssdw     xm3, xm4
    pmaxsw       xm3, [pw_4]
    pminsw       xm3, [pw_4091]
    imul         r4, lsizeq, %5
    mova         [pixelsq+r4], xm3
%endmacro

INIT_YMM avx2
cglobal prores_idct_put_12, 4, 5, 16, 32, pixels, lsize, block, qmat
    movu        xm0,[blockq+0*16]
    pmullw      xm0,[qmatq+0*16]
    movu        xm1,[blockq+1*16]
    pmullw      xm1,[qmatq+1*16]
    movu        xm2,[blockq+2*16]
    pmullw      xm2,[qmatq+2*16]
    movu        xm3,[blockq+3*16]
    pmullw      xm3,[qmatq+3*16]
    movu        xm4,[blockq+4*16]
    pmullw      xm4,[qmatq+4*16]
    movu        xm5,[blockq+5*16]
    pmullw      xm5,[qmatq+5*16]
    movu        xm6,[blockq+6*16]
    pmullw      xm6,[qmatq+6*16]
    movu        xm7,[blockq+7*16]
    pmullw      xm7,[qmatq+7*16]

    por         xm14, xm1, xm2
    por         xm14, xm14, xm3
    por         xm14, xm14, xm4
    por         xm14, xm14, xm5
    por         xm14, xm14, xm6
    por         xm14, xm14, xm7
    pxor        xm9, xm9
    pcmpeqw     xm14, xm9
    paddw       xm15, xm0, [pw_1]
    psraw       xm15, 1
    mova        [rsp+0], xm14
    mova        [rsp+16], xm15

    vpmovsxwd   m0, xm0
    vpmovsxwd   m1, xm1
    vpmovsxwd   m2, xm2
    vpmovsxwd   m3, xm3
    vpmovsxwd   m4, xm4
    vpmovsxwd   m5, xm5
    vpmovsxwd   m6, xm6
    vpmovsxwd   m7, xm7

    AB_TERMS_12_AVX2 1

    COMBINE_PACK_ROW_REG_12 m8, m13, 16, 9, 7, 3
    COMBINE_PACK_ROW_REG_12 m10,m14, 16, 1, 6, 3
    COMBINE_PACK_ROW_REG_12 m11,m15, 16, 2, 5, 3
    COMBINE_PACK_ROW_REG_12 m12,m0,  16, 3, 4, 0

    mova        xm8, [rsp+0]
    mova        xm10,[rsp+16]
    pand        xm10, xm8
    pandn       xm9, xm8, xm9
    por         xm9, xm10
    pandn       xm1, xm8, xm1
    por         xm1, xm10
    pandn       xm2, xm8, xm2
    por         xm2, xm10
    pandn       xm3, xm8, xm3
    por         xm3, xm10
    pandn       xm4, xm8, xm4
    por         xm4, xm10
    pandn       xm5, xm8, xm5
    por         xm5, xm10
    pandn       xm6, xm8, xm6
    por         xm6, xm10
    pandn       xm7, xm8, xm7
    por         xm7, xm10
    mova        xm0, xm9

    mova        [blockq+0*16], xm0
    mova        [blockq+1*16], xm1
    mova        [blockq+2*16], xm2
    mova        [blockq+3*16], xm3
    mova        [blockq+4*16], xm4
    mova        [blockq+5*16], xm5
    mova        [blockq+6*16], xm6
    mova        [blockq+7*16], xm7

    INIT_XMM avx
    mova        xm0,[blockq+0*16]
    mova        xm1,[blockq+1*16]
    mova        xm2,[blockq+2*16]
    mova        xm3,[blockq+3*16]
    mova        xm4,[blockq+4*16]
    mova        xm5,[blockq+5*16]
    mova        xm6,[blockq+6*16]
    mova        xm7,[blockq+7*16]
    TRANSPOSE8x8W 0,1,2,3,4,5,6,7,8
    mova        [blockq+0*16],xm0
    mova        [blockq+1*16],xm1
    mova        [blockq+2*16],xm2
    mova        [blockq+3*16],xm3
    mova        [blockq+4*16],xm4
    mova        [blockq+5*16],xm5
    mova        [blockq+6*16],xm6
    mova        [blockq+7*16],xm7
    INIT_YMM avx2

    movu        xm0,[blockq+0*16]
    paddw       xm0,[pw_col_bias_12]
    vpmovsxwd   m0, xm0
    paddd       m0, [pd_col_round12]
    movu        xm1,[blockq+1*16]
    vpmovsxwd   m1, xm1
    movu        xm2,[blockq+2*16]
    vpmovsxwd   m2, xm2
    movu        xm3,[blockq+3*16]
    vpmovsxwd   m3, xm3
    movu        xm4,[blockq+4*16]
    vpmovsxwd   m4, xm4
    movu        xm5,[blockq+5*16]
    vpmovsxwd   m5, xm5
    movu        xm6,[blockq+6*16]
    vpmovsxwd   m6, xm6
    movu        xm7,[blockq+7*16]
    vpmovsxwd   m7, xm7

    AB_TERMS_12_AVX2 0

    COMBINE_PACK_CLIP_PUT_12 m8, m13, 17, 0, 7
    COMBINE_PACK_CLIP_PUT_12 m10,m14, 17, 1, 6
    COMBINE_PACK_CLIP_PUT_12 m11,m15, 17, 2, 5
    COMBINE_PACK_CLIP_PUT_12 m12,m0,  17, 3, 4
    RET

;-----------------------------------------------------------------------------
; int ff_prores_decode_ac_dual{5,4}_avx2_bmi2(ProresAcDualState *st)
; Zero-spill dual-stream interleaved AC decoder using 1-uop BMI2 shlx/shrx.
;-----------------------------------------------------------------------------
%macro PRORES_AC_DUAL_FN 1 ; log2_blocks (4 or 5)
%assign BLOCK_MASK  (1 << %1) - 1
%assign MAX_COEFFS  64 << %1
INIT_XMM avx2, bmi2
cglobal prores_decode_ac_dual%1, 1, 15, 0, 96, t0, t1, t2, bba, bbb, ptra, ptrb, va, vb, posa, posb, rcba, lcba, rcbb, lcbb
    mov     [rsp + 0], t0q
    mov     t1q, [t0q + 8]
    mov     [rsp + 8], t1q             ; safe_a
    mov     t1q, [t0q + 24]
    mov     [rsp + 16], t1q            ; safe_b
    mov     t1q, [t0q + 72]
    mov     [rsp + 24], t1q            ; run_lut
    mov     t1q, [t0q + 80]
    mov     [rsp + 32], t1q            ; lev_lut
    mov     t1q, [t0q + 48]
    mov     [rsp + 40], t1q            ; out_a
    mov     t1q, [t0q + 56]
    mov     [rsp + 48], t1q            ; out_b
    mov     t1q, [t0q + 64]
    mov     [rsp + 56], t1q            ; scatter
    mov     t1q, [t0q + 88]
    mov     [rsp + 64], t1q            ; run_q_lut
    mov     t1q, [t0q + 96]
    mov     [rsp + 72], t1q            ; lev_q_lut

    mov     bbaq,  [t0q + 32]          ; bb_a
    mov     bbbq,  [t0q + 40]          ; bb_b
    mov     ptraq, [t0q + 0]           ; ptr_a
    mov     ptrbq, [t0q + 16]          ; ptr_b
    mov     vad,   [t0q + 104]         ; va
    mov     vbd,   [t0q + 108]         ; vb
    mov     posad, [t0q + 112]         ; pos_a
    mov     posbd, [t0q + 116]         ; pos_b
    mov     rcbad, [t0q + 120]         ; run_cb_a
    shl     rcbad, 8
    mov     lcbad, [t0q + 124]         ; lev_cb_a
    shl     lcbad, 10
    mov     rcbbd, [t0q + 128]         ; run_cb_b
    shl     rcbbd, 8
    mov     lcbbd, [t0q + 132]         ; lev_cb_b
    shl     lcbbd, 10

.loop:
    cmp     ptraq, [rsp + 8]
    jae     .done
    cmp     ptrbq, [rsp + 16]
    jae     .done

    cmp     vad, 18
    jb      .refill_a
.after_refill_a:
    cmp     vbd, 18
    jb      .refill_b
.after_refill_b:

    ; Parallel 8-bit run LUT lookups for stream A and B
    mov     t0q, bbaq
    shr     t0q, 56
    mov     t2q, bbbq
    shr     t2q, 56
    mov     t1q, [rsp + 24]            ; run_lut
    add     t0q, rcbaq
    add     t2q, rcbbq
    movzx   t0d, word [t1q + t0q*2]
    movzx   t2d, word [t1q + t2q*2]

    test    t0d, t0d
    jz      .esc_run_a
    mov     t1d, t0d
    and     t1d, 0xF
    shlx    bbaq, bbaq, t1q
    sub     vad, t1d
    mov     rcbad, t0d
    and     rcbad, 0xF0
    shl     rcbad, 4                   ; next_run_cb_a << 8
    shr     t0d, 8
    add     posad, t0d
.after_run_a:

    test    t2d, t2d
    jz      .esc_run_b
    mov     t1d, t2d
    and     t1d, 0xF
    shlx    bbbq, bbbq, t1q
    sub     vbd, t1d
    mov     rcbbd, t2d
    and     rcbbd, 0xF0
    shl     rcbbd, 4                   ; next_run_cb_b << 8
    shr     t2d, 8
    add     posbd, t2d
.after_run_b:

    mov     t0d, posad
    or      t0d, posbd
    cmp     t0d, MAX_COEFFS
    jae     .error

    ; Parallel 10-bit fused level+sign LUT lookups for stream A and B
    mov     t0q, bbaq
    shr     t0q, 54
    mov     t2q, bbbq
    shr     t2q, 54
    mov     t1q, [rsp + 32]            ; lev_lut
    add     t0q, lcbaq
    add     t2q, lcbbq
    movzx   t0d, word [t1q + t0q*2]
    movzx   t2d, word [t1q + t2q*2]

    test    t0d, t0d
    jz      .esc_lev_a
    mov     t1d, t0d
    and     t1d, 0xF
    shlx    bbaq, bbaq, t1q
    sub     vad, t1d
    mov     lcbad, t0d
    and     lcbad, 0xF0
    shl     lcbad, 6                   ; next_lev_cb_a << 10
    shr     t0d, 8
    movsx   t0d, t0b
    mov     [rsp + 80], t0w            ; slev_a
.after_lev_a:

    test    t2d, t2d
    jz      .esc_lev_b
    mov     t1d, t2d
    and     t1d, 0xF
    shlx    bbbq, bbbq, t1q
    sub     vbd, t1d
    mov     lcbbd, t2d
    and     lcbbd, 0xF0
    shl     lcbbd, 6                   ; next_lev_cb_b << 10
    shr     t2d, 8
    movsx   t2d, t2b                   ; slev_b in t2w
.do_stores:
    ; Store B & A via precomputed scatter table (uint16_t scatter[pos])
    mov     t1q, [rsp + 56]            ; scatter (uint16_t*)
    movzx   t0d, word [t1q + posbq*2]
    mov     t1q, [rsp + 48]            ; out_b
    mov     [t1q + t0q*2], t2w

    mov     t1q, [rsp + 56]            ; scatter (uint16_t*)
    movzx   t0d, word [t1q + posaq*2]
    mov     t1q, [rsp + 40]            ; out_a
    movzx   t2d, word [rsp + 80]
    mov     [t1q + t0q*2], t2w
    jmp     .loop

.refill_a:
    mov     t0q, [ptraq]
    bswap   t0q
    shr     t0q, 24
    mov     t1d, 24
    sub     t1d, vad
    shlx    t0q, t0q, t1q
    or      bbaq, t0q
    add     ptraq, 5
    add     vad, 40
    jmp     .after_refill_a

.refill_b:
    mov     t0q, [ptrbq]
    bswap   t0q
    shr     t0q, 24
    mov     t1d, 24
    sub     t1d, vbd
    shlx    t0q, t0q, t1q
    or      bbbq, t0q
    add     ptrbq, 5
    add     vbd, 40
    jmp     .after_refill_b

.esc_run_a:
    mov     [rsp + 84], t2d
    cmp     vad, 32
    jae     .esc_run_a_ok
    mov     t0d, [ptraq]
    bswap   t0d
    mov     t1d, 32
    sub     t1d, vad
    shlx    t0q, t0q, t1q
    or      bbaq, t0q
    add     ptraq, 4
    add     vad, 32
.esc_run_a_ok:
    mov     t0q, bbaq
    shr     t0q, 32
    or      t0d, 1
    bsr     t0d, t0d
    mov     t1d, rcbad
    shr     t1d, 3                     ; run_cb_a << 5
    add     t0d, t1d
    mov     t1q, [rsp + 64]            ; run_q_lut
    movzx   t0d, word [t1q + t0q*2]
    mov     t1d, t0d
    and     t1d, 0xFF
    test    t1d, t1d
    jz      .error
    mov     t2d, 64
    sub     t2d, t1d
    shrx    t2q, bbaq, t2q
    shlx    bbaq, bbaq, t1q
    sub     vad, t1d
    shr     t0d, 8
    movsx   t0d, t0b
    add     t0d, t2d                   ; run_val
    lea     posad, [posaq + t0q + 1]
    cmp     t0d, 15
    mov     t1d, 15
    cmova   t0d, t1d
    lea     t1q, [rel prores_run_cb_tbl]
    movzx   rcbad, word [t1q + t0q*2]
    cmp     vad, 10
    jae     .esc_run_a_ret
    mov     t0d, [ptraq]
    bswap   t0d
    mov     t1d, 32
    sub     t1d, vad
    shlx    t0q, t0q, t1q
    or      bbaq, t0q
    add     ptraq, 4
    add     vad, 32
.esc_run_a_ret:
    mov     t2d, [rsp + 84]
    jmp     .after_run_a

.esc_run_b:
    cmp     vbd, 32
    jae     .esc_run_b_ok
    mov     t0d, [ptrbq]
    bswap   t0d
    mov     t1d, 32
    sub     t1d, vbd
    shlx    t0q, t0q, t1q
    or      bbbq, t0q
    add     ptrbq, 4
    add     vbd, 32
.esc_run_b_ok:
    mov     t0q, bbbq
    shr     t0q, 32
    or      t0d, 1
    bsr     t0d, t0d
    mov     t1d, rcbbd
    shr     t1d, 3                     ; run_cb_b << 5
    add     t0d, t1d
    mov     t1q, [rsp + 64]            ; run_q_lut
    movzx   t0d, word [t1q + t0q*2]
    mov     t1d, t0d
    and     t1d, 0xFF
    test    t1d, t1d
    jz      .error
    mov     t2d, 64
    sub     t2d, t1d
    shrx    t2q, bbbq, t2q
    shlx    bbbq, bbbq, t1q
    sub     vbd, t1d
    shr     t0d, 8
    movsx   t0d, t0b
    add     t0d, t2d                   ; run_val
    lea     posbd, [posbq + t0q + 1]
    cmp     t0d, 15
    mov     t1d, 15
    cmova   t0d, t1d
    lea     t1q, [rel prores_run_cb_tbl]
    movzx   rcbbd, word [t1q + t0q*2]
    cmp     vbd, 10
    jae     .after_run_b
    mov     t0d, [ptrbq]
    bswap   t0d
    mov     t1d, 32
    sub     t1d, vbd
    shlx    t0q, t0q, t1q
    or      bbbq, t0q
    add     ptrbq, 4
    add     vbd, 32
    jmp     .after_run_b

.esc_lev_a:
    mov     [rsp + 84], t2d
    cmp     vad, 32
    jae     .esc_lev_a_ok
    mov     t0d, [ptraq]
    bswap   t0d
    mov     t1d, 32
    sub     t1d, vad
    shlx    t0q, t0q, t1q
    or      bbaq, t0q
    add     ptraq, 4
    add     vad, 32
.esc_lev_a_ok:
    mov     t0q, bbaq
    shr     t0q, 32
    or      t0d, 1
    bsr     t0d, t0d
    mov     t1d, lcbad
    shr     t1d, 5                     ; lev_cb_a << 5
    add     t0d, t1d
    mov     t1q, [rsp + 72]            ; lev_q_lut
    movzx   t0d, word [t1q + t0q*2]
    mov     t1d, t0d
    and     t1d, 0xFF
    test    t1d, t1d
    jz      .error
    mov     t2d, 63
    sub     t2d, t1d
    shrx    t2q, bbaq, t2q             ; raw = [cw | sign]
    inc     t1d
    shlx    bbaq, bbaq, t1q
    sub     vad, t1d
    shr     t0d, 8
    movsx   t0d, t0b                   ; bias + 1
    mov     t1d, t2d
    shr     t1d, 1
    add     t1d, t0d                   ; lev_val
    and     t2d, 1
    neg     t2d                        ; sign
    mov     t0d, t1d
    xor     t0d, t2d
    sub     t0d, t2d
    mov     [rsp + 80], t0w            ; slev_a
    cmp     t1d, 9
    mov     t0d, 9
    cmova   t1d, t0d
    lea     t0q, [rel prores_lev_cb_tbl]
    movzx   lcbad, word [t0q + t1q*2]
    mov     t2d, [rsp + 84]
    jmp     .after_lev_a

.esc_lev_b:
    cmp     vbd, 32
    jae     .esc_lev_b_ok
    mov     t0d, [ptrbq]
    bswap   t0d
    mov     t1d, 32
    sub     t1d, vbd
    shlx    t0q, t0q, t1q
    or      bbbq, t0q
    add     ptrbq, 4
    add     vbd, 32
.esc_lev_b_ok:
    mov     t0q, bbbq
    shr     t0q, 32
    or      t0d, 1
    bsr     t0d, t0d
    mov     t1d, lcbbd
    shr     t1d, 5                     ; lev_cb_b << 5
    add     t0d, t1d
    mov     t1q, [rsp + 72]            ; lev_q_lut
    movzx   t0d, word [t1q + t0q*2]
    mov     t1d, t0d
    and     t1d, 0xFF
    test    t1d, t1d
    jz      .error
    mov     t2d, 63
    sub     t2d, t1d
    shrx    t2q, bbbq, t2q             ; raw = [cw | sign]
    inc     t1d
    shlx    bbbq, bbbq, t1q
    sub     vbd, t1d
    shr     t0d, 8
    movsx   t0d, t0b                   ; bias + 1
    mov     t1d, t2d
    shr     t1d, 1
    add     t1d, t0d                   ; lev_val
    and     t2d, 1
    neg     t2d                        ; sign
    mov     t0d, t1d
    xor     t0d, t2d
    sub     t0d, t2d                   ; slev_b
    cmp     t1d, 9
    mov     t2d, 9
    cmova   t1d, t2d
    lea     t2q, [rel prores_lev_cb_tbl]
    movzx   lcbbd, word [t2q + t1q*2]
    mov     t2d, t0d                   ; slev_b in t2w
    jmp     .do_stores

.done:
    mov     t0q, [rsp + 0]
    mov     [t0q + 0], ptraq
    mov     [t0q + 16], ptrbq
    mov     [t0q + 32], bbaq
    mov     [t0q + 40], bbbq
    mov     [t0q + 104], vad
    mov     [t0q + 108], vbd
    mov     [t0q + 112], posad
    mov     [t0q + 116], posbd
    shr     rcbad, 8
    shr     lcbad, 10
    shr     rcbbd, 8
    shr     lcbbd, 10
    mov     [t0q + 120], rcbad
    mov     [t0q + 124], lcbad
    mov     [t0q + 128], rcbbd
    mov     [t0q + 132], lcbbd
    xor     eax, eax
    RET

.error:
    mov     eax, -1
    RET
%endmacro

PRORES_AC_DUAL_FN 5
PRORES_AC_DUAL_FN 4
%endif

%endif
