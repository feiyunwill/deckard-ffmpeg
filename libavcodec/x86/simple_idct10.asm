;******************************************************************************
;* x86-SIMD-optimized IDCT for prores
;* this is identical to "simple" IDCT written by Michael Niedermayer
;* except for the clip range
;*
;* Copyright (c) 2011 Ronald S. Bultje <rsbultje@gmail.com>
;* Copyright (c) 2015 Christophe Gisquet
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

cextern pw_2
cextern pw_16
cextern pw_32
cextern pw_1023
cextern pw_4095
pd_round_11: times 4 dd 1<<(11-1)
pd_round_12: times 4 dd 1<<(12-1)
pd_round_15: times 4 dd 1<<(15-1)
pd_round_19: times 4 dd 1<<(19-1)
pd_round_20: times 4 dd 1<<(20-1)

%macro CONST_DEC  3
const %1
times 4 dw %2, %3
%endmacro

%define W1sh2 22725 ; W1 = 90901 = 22725<<2 + 1
%define W2sh2 21407 ; W2 = 85627 = 21407<<2 - 1
%define W3sh2 19265 ; W3 = 77062 = 19265<<2 + 2
%define W4sh2 16384 ; W4 = 65535 = 16384<<2 - 1
%define W3sh2_lo 19266
%define W4sh2_lo 16383
%define W5sh2 12873 ; W5 = 51491 = 12873<<2 - 1
%define W6sh2  8867 ; W6 = 35468 =  8867<<2
%define W7sh2  4520 ; W7 = 18081 =  4520<<2 + 1

CONST_DEC  w4_plus_w2_hi,   W4sh2, +W2sh2
CONST_DEC  w4_min_w2_hi,    W4sh2, -W2sh2
CONST_DEC  w4_plus_w6_hi,   W4sh2, +W6sh2
CONST_DEC  w4_min_w6_hi,    W4sh2, -W6sh2
CONST_DEC  w1_plus_w3_hi,   W1sh2, +W3sh2
CONST_DEC  w3_min_w1_hi,    W3sh2, -W1sh2
CONST_DEC  w7_plus_w3_hi,   W7sh2, +W3sh2
CONST_DEC  w3_min_w7_hi,    W3sh2, -W7sh2
CONST_DEC  w1_plus_w5,   W1sh2, +W5sh2
CONST_DEC  w5_min_w1,    W5sh2, -W1sh2
CONST_DEC  w5_plus_w7,   W5sh2, +W7sh2
CONST_DEC  w7_min_w5,    W7sh2, -W5sh2
CONST_DEC  w4_plus_w2_lo,   W4sh2_lo, +W2sh2
CONST_DEC  w4_min_w2_lo,    W4sh2_lo, -W2sh2
CONST_DEC  w4_plus_w6_lo,   W4sh2_lo, +W6sh2
CONST_DEC  w4_min_w6_lo,    W4sh2_lo, -W6sh2
CONST_DEC  w1_plus_w3_lo,   W1sh2,    +W3sh2_lo
CONST_DEC  w3_min_w1_lo,    W3sh2_lo, -W1sh2
CONST_DEC  w7_plus_w3_lo,   W7sh2,    +W3sh2_lo
CONST_DEC  w3_min_w7_lo,    W3sh2_lo, -W7sh2

%include "libavcodec/x86/simple_idct10_template.asm"

SECTION .text

%macro STORE_HI_LO 12
    movq   %1, %9
    movq   %3, %10
    movq   %5, %11
    movq   %7, %12
    movhps %2, %9
    movhps %4, %10
    movhps %6, %11
    movhps %8, %12
%endmacro

%macro LOAD_ZXBW_8 16
    pmovzxbw %1, %9
    pmovzxbw %2, %10
    pmovzxbw %3, %11
    pmovzxbw %4, %12
    pmovzxbw %5, %13
    pmovzxbw %6, %14
    pmovzxbw %7, %15
    pmovzxbw %8, %16
%endmacro

%macro LOAD_ZXBW_4 9
    movh %1, %5
    movh %2, %6
    movh %3, %7
    movh %4, %8
    punpcklbw %1, %9
    punpcklbw %2, %9
    punpcklbw %3, %9
    punpcklbw %4, %9
%endmacro

%define PASS4ROWS(base, stride, stride3) \
    [base], [base + stride], [base + 2*stride], [base + stride3]

%macro idct_fn 0

define_constants _lo

cglobal simple_idct8, 1, 1, 16, block
    IDCT_FN    "", 11, pw_32, 20, "store"
RET

cglobal simple_idct8_put, 3, 4, 16, pixels, lsize, block
    IDCT_FN    "", 11, pw_32, 20
    lea       r3, [3*lsizeq]
    lea       r2, [pixelsq + r3]
    packuswb  m8, m0
    packuswb  m1, m2
    packuswb  m4, m11
    packuswb  m9, m10
    STORE_HI_LO PASS8ROWS(pixelsq, r2, lsizeq, r3), m8, m1, m4, m9
RET

cglobal simple_idct8_add, 3, 4, 16, pixels, lsize, block
    IDCT_FN    "", 11, pw_32, 20
    lea r2, [3*lsizeq]
    %if cpuflag(sse4)
        lea r3, [pixelsq + r2]
        LOAD_ZXBW_8 m3, m5, m6, m7, m12, m13, m14, m15, PASS8ROWS(pixelsq, r3, lsizeq, r2)
        paddsw m8, m3
        paddsw m0, m5
        paddsw m1, m6
        paddsw m2, m7
        paddsw m4, m12
        paddsw m11, m13
        paddsw m9, m14
        paddsw m10, m15
    %else
        pxor m12, m12
        LOAD_ZXBW_4 m3, m5, m6, m7, PASS4ROWS(pixelsq, lsizeq, r2), m12
        paddsw m8, m3
        paddsw m0, m5
        paddsw m1, m6
        paddsw m2, m7
        lea r3, [pixelsq + 4*lsizeq]
        LOAD_ZXBW_4 m3, m5, m6, m7, PASS4ROWS(r3, lsizeq, r2), m12
        paddsw m4, m3
        paddsw m11, m5
        paddsw m9, m6
        paddsw m10, m7
        lea r3, [pixelsq + r2]
    %endif
    packuswb  m8, m0
    packuswb  m1, m2
    packuswb  m4, m11
    packuswb  m9, m10
    STORE_HI_LO PASS8ROWS(pixelsq, r3, lsizeq, r2), m8, m1, m4, m9
RET

define_constants _hi

cglobal simple_idct10, 1, 1, 14, block
    IDCT_FN    "", 12, "", 19, "store"
    RET

cglobal simple_idct10_put, 3, 3, 14, pixels, lsize, block
    IDCT_FN    "", 12, "", 19, "put", 0, pw_1023
    RET

cglobal simple_idct12, 1, 1, 14, block
    ; coeffs are already 15bits, adding the offset would cause
    ; overflow in the input
    IDCT_FN    "", 15, pw_2, 16, "store"
    RET

cglobal simple_idct12_put, 3, 3, 14, pixels, lsize, block
    ; range isn't known, so the C simple_idct range is used
    ; Also, using a bias on input overflows, so use the bias
    ; on output of the first butterfly instead
    IDCT_FN    "", 15, pw_2, 16, "put", 0, pw_4095
    RET
%endmacro

INIT_XMM sse2
idct_fn
%if HAVE_AVX_EXTERNAL
INIT_XMM avx
idct_fn
%endif

%if HAVE_AVX2_EXTERNAL

SECTION_RODATA 32

align 32
pw_2_y:         times 16 dw 2
pw_1023_y:      times 16 dw 1023
pw_4095_y:      times 16 dw 4095
pd_round_12_y:  times 8 dd 1<<(12-1)
pd_round_15_y:  times 8 dd 1<<(15-1)
pd_round_19_y:  times 8 dd 1<<(19-1)
w4_plus_w4_y:   times 8 dw 16384,  16384
w4_min_w4_y:    times 8 dw 16384, -16384
w2_plus_w6_y:   times 8 dw 21407,   8867
w6_min_w2_y:    times 8 dw  8867, -21407
w1_plus_w3_y:   times 8 dw 22725,  19265
w3_min_w1_y:    times 8 dw 19265, -22725
w7_plus_w3_y:   times 8 dw  4520,  19265
w3_min_w7_y:    times 8 dw 19265,  -4520
w1_plus_w5_y:   times 8 dw 22725,  12873
w5_min_w1_y:    times 8 dw 12873, -22725
w5_plus_w7_y:   times 8 dw 12873,   4520
w7_min_w5_y:    times 8 dw  4520, -12873

SECTION .text

%macro LOAD_DUAL_BLK_YMM 2 ; reg_num, byte_off
    vmovdqa     xm%1, [blk0q + %2]
    vinserti128 m%1,  m%1, [blk1q + %2], 1
%endmacro

%macro SIDCT_EVEN_YMM 1 ; round_label (or "" for none)
    SBUTTERFLY3 wd,  0,  1, 10, 13
    SBUTTERFLY3 wd, 10, 13,  8, 12
    pmaddwd     m4,  m0, [w4_min_w4_y]
    pmaddwd     m5,  m1, [w4_min_w4_y]
    pmaddwd     m0, [w4_plus_w4_y]
    pmaddwd     m1, [w4_plus_w4_y]
%ifnstr %1
    vmovdqa     m14, [%1]
    paddd       m0,  m14
    paddd       m1,  m14
    paddd       m4,  m14
    paddd       m5,  m14
%endif
    pmaddwd     m2, m10, [w6_min_w2_y]
    pmaddwd     m3, m13, [w6_min_w2_y]
    pmaddwd     m8, m10, [w2_plus_w6_y]
    pmaddwd     m9, m13, [w2_plus_w6_y]
    psubd       m6,  m0,  m8
    psubd       m7,  m1,  m9
    paddd       m0,  m8
    paddd       m1,  m9
    paddd       m8,  m4,  m2
    paddd       m9,  m5,  m3
    psubd       m4,  m2
    psubd       m5,  m3

    mova [rsp+  0], m0
    mova [rsp+ 32], m1
    mova [rsp+ 64], m8
    mova [rsp+ 96], m9
    mova [rsp+128], m4
    mova [rsp+160], m5
    mova [rsp+192], m6
    mova [rsp+224], m7
%endmacro

%macro SIDCT_ODD_SHPK_YMM 1 ; shift
    SBUTTERFLY3 wd,  0,  1, 10,  8
    pmaddwd     m2,  m0, [w3_min_w7_y]
    pmaddwd     m3,  m1, [w3_min_w7_y]
    pmaddwd     m4,  m0, [w5_min_w1_y]
    pmaddwd     m5,  m1, [w5_min_w1_y]
    pmaddwd     m6,  m0, [w7_min_w5_y]
    pmaddwd     m7,  m1, [w7_min_w5_y]
    pmaddwd     m0, [w1_plus_w3_y]
    pmaddwd     m1, [w1_plus_w3_y]

    SBUTTERFLY3 wd,  8,  9, 13, 11
    pmaddwd     m10, m8, [w1_plus_w5_y]
    pmaddwd     m11, m9, [w1_plus_w5_y]
    pmaddwd     m12, m8, [w5_plus_w7_y]
    pmaddwd     m13, m9, [w5_plus_w7_y]
    psubd       m2,  m10
    psubd       m3,  m11
    paddd       m0,  m12
    paddd       m1,  m13
    pmaddwd     m12, m8, [w7_plus_w3_y]
    pmaddwd     m13, m9, [w7_plus_w3_y]
    pmaddwd     m8, [w3_min_w1_y]
    pmaddwd     m9, [w3_min_w1_y]
    paddd       m4,  m12
    paddd       m5,  m13
    paddd       m6,  m8
    paddd       m7,  m9

    mova        m8,  [rsp+  0]
    mova        m9,  [rsp+ 32]
    SUMSUB_SHPK m8,  m9,  m10, m11, m0,  m1,  %1
    mova        m0,  [rsp+ 64]
    mova        m1,  [rsp+ 96]
    SUMSUB_SHPK m0,  m1,  m9,  m11, m2,  m3,  %1
    mova        m1,  [rsp+128]
    mova        m2,  [rsp+160]
    SUMSUB_SHPK m1,  m2,  m11, m3,  m4,  m5,  %1
    mova        m2,  [rsp+192]
    mova        m3,  [rsp+224]
    SUMSUB_SHPK m2,  m3,  m4,  m5,  m6,  m7,  %1
%endmacro

; Dual-block 256-bit AVX2 simple IDCT put (zeros blk0 & blk1 on exit)
; %1=bitdepth, %2=row_round, %3=row_shift, %4=col_bias_w ("" or label),
; %5=col_round ("" or label), %6=col_shift, %7=max_pix_label
%macro SIMPLE_IDCT_PUT2_AVX2 7
cglobal simple_idct%1_put2, 5, 6, 15, 384, out0, out1, lsize, blk0, blk1, lsize3
    LOAD_DUAL_BLK_YMM 10,  0
    LOAD_DUAL_BLK_YMM  8, 32
    LOAD_DUAL_BLK_YMM 13, 64
    LOAD_DUAL_BLK_YMM 12, 96
    SIDCT_EVEN_YMM %2

    LOAD_DUAL_BLK_YMM 10,  16
    LOAD_DUAL_BLK_YMM  8,  48
    LOAD_DUAL_BLK_YMM 13,  80
    LOAD_DUAL_BLK_YMM 11, 112
    SIDCT_ODD_SHPK_YMM %3

    TRANSPOSE8x8W 8, 0, 1, 2, 4, 11, 9, 10, 3
    mova [rsp+256], m0
    mova [rsp+288], m2
    mova [rsp+320], m11
    mova [rsp+352], m10
    SWAP 8, 10
    SWAP 1, 8
    SWAP 4, 13
    SWAP 9, 12

%ifnstr %4
    paddw m10, [%4]
%endif
    SIDCT_EVEN_YMM %5

    mova m10, [rsp+256]
    mova m8,  [rsp+288]
    mova m13, [rsp+320]
    mova m11, [rsp+352]
    SIDCT_ODD_SHPK_YMM %6

    vpxor   m3, m3, m3
    vmovdqa m5, [%7]
    pmaxsw  m8,  m3
    pmaxsw  m0,  m3
    pmaxsw  m1,  m3
    pmaxsw  m2,  m3
    pmaxsw  m4,  m3
    pmaxsw  m11, m3
    pmaxsw  m9,  m3
    pmaxsw  m10, m3
    pminsw  m8,  m5
    pminsw  m0,  m5
    pminsw  m1,  m5
    pminsw  m2,  m5
    pminsw  m4,  m5
    pminsw  m11, m5
    pminsw  m9,  m5
    pminsw  m10, m5

    lea          lsize3q, [lsizeq * 3]
    vmovdqu      [out0q],              xm8
    vmovdqu      [out0q + lsizeq],     xm0
    vmovdqu      [out0q + lsizeq * 2], xm1
    vmovdqu      [out0q + lsize3q],    xm2
    vextracti128 [out1q],              m8, 1
    vextracti128 [out1q + lsizeq],     m0, 1
    vextracti128 [out1q + lsizeq * 2], m1, 1
    vextracti128 [out1q + lsize3q],    m2, 1

    lea          out0q, [out0q + lsizeq * 4]
    lea          out1q, [out1q + lsizeq * 4]
    vmovdqu      [out0q],              xm4
    vmovdqu      [out0q + lsizeq],     xm11
    vmovdqu      [out0q + lsizeq * 2], xm9
    vmovdqu      [out0q + lsize3q],    xm10
    vextracti128 [out1q],              m4, 1
    vextracti128 [out1q + lsizeq],     m11, 1
    vextracti128 [out1q + lsizeq * 2], m9, 1
    vextracti128 [out1q + lsize3q],    m10, 1

    vpxor   m14, m14, m14
    vmovdqa [blk0q +  0], m14
    vmovdqa [blk0q + 32], m14
    vmovdqa [blk0q + 64], m14
    vmovdqa [blk0q + 96], m14
    vmovdqa [blk1q +  0], m14
    vmovdqa [blk1q + 32], m14
    vmovdqa [blk1q + 64], m14
    vmovdqa [blk1q + 96], m14
    RET
%endmacro

INIT_YMM avx2
SIMPLE_IDCT_PUT2_AVX2 10, pd_round_12_y, 12, "",     pd_round_19_y, 19, pw_1023_y
SIMPLE_IDCT_PUT2_AVX2 12, pd_round_15_y, 15, pw_2_y, "",            16, pw_4095_y

%endif ; HAVE_AVX2_EXTERNAL

%endif
