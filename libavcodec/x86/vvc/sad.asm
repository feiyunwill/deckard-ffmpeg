; /*
; * Provide SIMD DMVR SAD functions for VVC decoding
; *
; * Copyright (c) 2024 Stone Chen
; *
; * This file is part of FFmpeg.
; *
; * FFmpeg is free software; you can redistribute it and/or
; * modify it under the terms of the GNU Lesser General Public
; * License as published by the Free Software Foundation; either
; * version 2.1 of the License, or (at your option) any later version.
; *
; * FFmpeg is distributed in the hope that it will be useful,
; * but WITHOUT ANY WARRANTY; without even the implied warranty of
; * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
; * Lesser General Public License for more details.
; *
; * You should have received a copy of the GNU Lesser General Public
; * License along with FFmpeg; if not, write to the Free Software
; * Foundation, Inc., 51 Franklin Street, Fifth Floor, Boston, MA 02110-1301 USA
; */

%include "libavutil/x86/x86util.asm"
%define MAX_PB_SIZE 128
%define ROWS 2

SECTION_RODATA 32

pw_1: times 16 dw 1

; DMVR SAD is only calculated on even rows to reduce complexity
; Additionally the only valid sizes are 8x16, 16x8, and 16x16
SECTION .text

%macro HORIZ_ADD 3  ; xm0, xm1, m1
    vextracti128     %1, %3, q0001  ;        3        2      1          0
    paddd            %1, %2         ; xm0 (7 + 3) (6 + 2) (5 + 1)   (4 + 0)
    pshufd           %2, %1, q0032  ; xm1    -      -     (7 + 3)   (6 + 2)
    paddd            %1, %1, %2     ; xm0    _      _     (5 1 7 3) (4 0 6 2)
    pshufd           %2, %1, q0001  ; xm1    _      _     (5 1 7 3) (5 1 7 3)
    paddd            %1, %1, %2     ;                               (01234567)
%endmacro

%if ARCH_X86_64
%if HAVE_AVX2_EXTERNAL

INIT_YMM avx2

; int ff_vvc_sad_avx2(const int16_t *src1, const int16_t *src2,
;                     int dx, int dy, int block_w, int block_h)
; Simplified offsets:
;   src1 += (dy << 8) + dx * 2
;   src2 += ((4 - dy) << 8) - dx * 2 + 8
; Zero callee-saved GPRs and zero callee-saved XMMs on Win64 & UNIX64.
cglobal vvc_sad, 6, 6, 6, src1, src2, dx, dy, block_w, block_h
    movsxdifnidn    dxq, dxd
    movsxdifnidn    dyq, dyd

    shl             dyq, 8
    lea           src1q, [src1q + dyq]
    lea           src1q, [src1q + dxq * 2]
    neg             dyq
    neg             dxq
    lea           src2q, [src2q + dyq + 4 * 256 + 8]
    lea           src2q, [src2q + dxq * 2]

    pxor             m5, m5
    cmp        block_wd, 16
    je .sad_16

    ; block_w == 8, block_h == 16 (8 even rows = 4 YMM pairs, zero pmaddwd in loop)
.loop_8:
    movu            xm0, [src1q]
    vinserti128      m0, m0, [src1q + MAX_PB_SIZE * ROWS * 2], 1
    movu            xm1, [src2q]
    vinserti128      m1, m1, [src2q + MAX_PB_SIZE * ROWS * 2], 1
    psubw            m0, m1
    pabsw            m0, m0

    movu            xm2, [src1q + 2 * MAX_PB_SIZE * ROWS * 2]
    vinserti128      m2, m2, [src1q + 3 * MAX_PB_SIZE * ROWS * 2], 1
    movu            xm3, [src2q + 2 * MAX_PB_SIZE * ROWS * 2]
    vinserti128      m3, m3, [src2q + 3 * MAX_PB_SIZE * ROWS * 2], 1
    psubw            m2, m3
    pabsw            m2, m2

    paddw            m0, m2
    paddw            m5, m0

    add           src1q, 4 * MAX_PB_SIZE * ROWS * 2
    add           src2q, 4 * MAX_PB_SIZE * ROWS * 2
    sub        block_hd, 8
    jg .loop_8

    pmaddwd          m5, [pw_1]
    HORIZ_ADD       xm0, xm5, m5
    movd            eax, xm0
    RET

    ; block_w == 16, block_h == 8 or 16 (4 or 8 even rows, 4 rows per iter)
.sad_16:
.loop_16:
    movu             m0, [src1q + 0 * MAX_PB_SIZE * ROWS * 2]
    movu             m1, [src1q + 1 * MAX_PB_SIZE * ROWS * 2]
    movu             m2, [src1q + 2 * MAX_PB_SIZE * ROWS * 2]
    movu             m3, [src1q + 3 * MAX_PB_SIZE * ROWS * 2]
    psubw            m0, [src2q + 0 * MAX_PB_SIZE * ROWS * 2]
    psubw            m1, [src2q + 1 * MAX_PB_SIZE * ROWS * 2]
    psubw            m2, [src2q + 2 * MAX_PB_SIZE * ROWS * 2]
    psubw            m3, [src2q + 3 * MAX_PB_SIZE * ROWS * 2]
    pabsw            m0, m0
    pabsw            m1, m1
    pabsw            m2, m2
    pabsw            m3, m3
    paddw            m0, m1
    paddw            m2, m3
    paddw            m0, m2
    paddw            m5, m0

    add           src1q, 4 * MAX_PB_SIZE * ROWS * 2
    add           src2q, 4 * MAX_PB_SIZE * ROWS * 2
    sub        block_hd, 8
    jg .loop_16

    pmaddwd          m5, [pw_1]
    HORIZ_ADD       xm0, xm5, m5
    movd            eax, xm0
    RET

%endif
%endif
