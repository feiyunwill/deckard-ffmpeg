;************************************************************************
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

SECTION_RODATA 32

; Pre-splatted 256-bit constant pairs for 1-D DCT butterfly (fused memory loads).
; Even pairs: (0,4), (2,6). Odd pairs: (1,5), (3,7).
tmatrix_col:
    times 8 dw  64,  64
    times 8 dw  64, -64
    times 8 dw  84,  35
    times 8 dw  35, -84
    times 8 dw  89,  50
    times 8 dw  75,  18
    times 8 dw  75, -89
    times 8 dw -18, -50
    times 8 dw  50,  18
    times 8 dw -89,  75
    times 8 dw  18,  75
    times 8 dw -50, -89

pd_524288: times 8 dd 524288

cextern pd_1
cextern pd_64

SECTION .text

; Dequantise two consecutive 8-word rows at offset %2 using 32-byte loads and
; single-shift vpsravd (when bd_shift > qp_shift) -> Output: m%1 = [rowA | rowB].
%macro DEQUANT_2ROWS_SHR 2 ; (dst_reg, byte_offset)
    movu           m0, [inputq   + %2]
    movu           m1, [qmatrixq + %2]
    vpmullw        m2, m0, m1
    vpmulhw        m0, m0, m1
    vpunpcklwd     m1, m2, m0
    vpunpckhwd     m2, m2, m0
    vpaddd         m1, m1, m10
    vpaddd         m2, m2, m10
    vpsravd        m1, m1, m9
    vpsravd        m2, m2, m9
    vpackssdw      m%1, m1, m2
%endmacro

%macro DEQUANT_2ROWS_SHL 2 ; (dst_reg, byte_offset)
    movu           m0, [inputq   + %2]
    movu           m1, [qmatrixq + %2]
    vpmullw        m2, m0, m1
    vpmulhw        m0, m0, m1
    vpunpcklwd     m1, m2, m0
    vpunpckhwd     m2, m2, m0
    vpsllvd        m1, m1, m9
    vpsllvd        m2, m2, m9
    vpackssdw      m%1, m1, m2
%endmacro

; 8-point 1-D APV inverse DCT butterfly on interleaved pairs
; m12=(0,4), m13=(2,6), m14=(1,5), m15=(3,7) -> outputs m0..m7 (int32).
; tmpq must point to tmatrix_col.
%macro APV_DCT8_1D 0
    vpmaddwd  m4,  m12, [tmpq + 0x00]
    vpmaddwd  m5,  m12, [tmpq + 0x20]
    vpmaddwd  m6,  m13, [tmpq + 0x40]
    vpmaddwd  m7,  m13, [tmpq + 0x60]
    vpaddd    m8,  m4,  m6
    vpaddd    m9,  m5,  m7
    vpsubd    m10, m5,  m7
    vpsubd    m11, m4,  m6

    vpmaddwd  m0,  m14, [tmpq + 0x80]
    vpmaddwd  m1,  m15, [tmpq + 0xa0]
    vpmaddwd  m2,  m14, [tmpq + 0xc0]
    vpmaddwd  m3,  m15, [tmpq + 0xe0]
    vpaddd    m12, m0,  m1
    vpaddd    m13, m2,  m3

    vpmaddwd  m4,  m14, [tmpq + 0x100]
    vpmaddwd  m5,  m15, [tmpq + 0x120]
    vpmaddwd  m6,  m14, [tmpq + 0x140]
    vpmaddwd  m7,  m15, [tmpq + 0x160]
    vpaddd    m14, m4,  m5
    vpaddd    m15, m6,  m7

    vpaddd    m0,  m8,  m12
    vpaddd    m1,  m9,  m13
    vpaddd    m2,  m10, m14
    vpaddd    m3,  m11, m15
    vpsubd    m4,  m11, m15
    vpsubd    m5,  m10, m14
    vpsubd    m6,  m9,  m13
    vpsubd    m7,  m8,  m12
%endmacro

; void ff_apv_decode_transquant_avx2(void *output,
;                                    ptrdiff_t pitch,
;                                    const int16_t *input,
;                                    const int16_t *qmatrix,
;                                    int bit_depth,
;                                    int qp_shift);

INIT_YMM avx2

cglobal apv_decode_transquant, 5, 7, 16, output, pitch, input, qmatrix, bit_depth, qp_shift, tmp

    ; Collapse ((a << qp_shift) + (1 << (bd_shift - 1))) >> bd_shift
    ; into a single net shift d = (bit_depth - 2) - qp_shift:
    ;   d > 0: (a + (1 << (d - 1))) >> d
    ;   d <= 0: a << (-d)
    lea       tmpd, [bit_depthd - 2]
    sub       tmpd, qp_shiftm
    jle .dequant_shl

    vpbroadcastd  m10, [pd_1]
    movd      xm9, tmpd
    vpslld    m10, m10, xm9
    vpsrld    m10, m10, 1
    vpbroadcastd  m9, xm9

    DEQUANT_2ROWS_SHR 3, 0x00       ; m3 = [r0 | r1]
    DEQUANT_2ROWS_SHR 4, 0x20       ; m4 = [r2 | r3]
    DEQUANT_2ROWS_SHR 5, 0x40       ; m5 = [r4 | r5]
    DEQUANT_2ROWS_SHR 6, 0x60       ; m6 = [r6 | r7]
    jmp .dequant_done

.dequant_shl:
    neg       tmpd
    movd      xm9, tmpd
    vpbroadcastd  m9, xm9

    DEQUANT_2ROWS_SHL 3, 0x00
    DEQUANT_2ROWS_SHL 4, 0x20
    DEQUANT_2ROWS_SHL 5, 0x40
    DEQUANT_2ROWS_SHL 6, 0x60

.dequant_done:

    ; Pair (r0,r4), (r1,r5), (r2,r6), (r3,r7) directly without vpermq/vpshufb
    vpunpcklwd  m0, m3, m5          ; [(r0,r4)[0..3] | (r1,r5)[0..3]]
    vpunpckhwd  m1, m3, m5          ; [(r0,r4)[4..7] | (r1,r5)[4..7]]
    vpunpcklwd  m2, m4, m6          ; [(r2,r6)[0..3] | (r3,r7)[0..3]]
    vpunpckhwd  m3, m4, m6          ; [(r2,r6)[4..7] | (r3,r7)[4..7]]
    vinserti128 m12, m0, xm1, 1     ; (r0, r4)
    vperm2i128  m14, m0, m1, 0x31   ; (r1, r5)
    vinserti128 m13, m2, xm3, 1     ; (r2, r6)
    vperm2i128  m15, m2, m3, 0x31   ; (r3, r7)

    ; Pass 1: 1-D column transform butterfly
    lea       tmpq, [tmatrix_col]
    APV_DCT8_1D

    ; Mid-transform normalisation (pack 2 rows per YMM -> 4 YMMs)
    vpbroadcastd  m8, [pd_64]
    vpaddd    m0, m0, m8
    vpaddd    m1, m1, m8
    vpaddd    m2, m2, m8
    vpaddd    m3, m3, m8
    vpaddd    m4, m4, m8
    vpaddd    m5, m5, m8
    vpaddd    m6, m6, m8
    vpaddd    m7, m7, m8
    vpsrad    m0, m0, 7
    vpsrad    m1, m1, 7
    vpsrad    m2, m2, 7
    vpsrad    m3, m3, 7
    vpsrad    m4, m4, 7
    vpsrad    m5, m5, 7
    vpsrad    m6, m6, 7
    vpsrad    m7, m7, 7
    vpackssdw m0, m0, m1
    vpackssdw m1, m2, m3
    vpackssdw m2, m4, m5
    vpackssdw m3, m6, m7

    ; 8x8 word transpose directly into Pass 2 pairs (c0,c4),(c2,c6),(c1,c5),(c3,c7)
    ; with lane order [r0,r2,r4,r6 | r1,r3,r5,r7] (zero vpermq, zero vpshufb!)
    vpunpcklwd  m4, m0, m1
    vpunpckhwd  m5, m0, m1
    vpunpcklwd  m6, m2, m3
    vpunpckhwd  m7, m2, m3
    vpunpckldq  m0, m4, m6          ; [c0,c1(r0,2,4,6) | c4,c5(r0,2,4,6)]
    vpunpckhdq  m1, m4, m6          ; [c2,c3(r0,2,4,6) | c6,c7(r0,2,4,6)]
    vpunpckldq  m2, m5, m7          ; [c0,c1(r1,3,5,7) | c4,c5(r1,3,5,7)]
    vpunpckhdq  m3, m5, m7          ; [c2,c3(r1,3,5,7) | c6,c7(r1,3,5,7)]
    vinserti128 m4, m0, xm2, 1      ; [c0,c1(r0,2,4,6) | c0,c1(r1,3,5,7)]
    vperm2i128  m5, m0, m2, 0x31    ; [c4,c5(r0,2,4,6) | c4,c5(r1,3,5,7)]
    vinserti128 m6, m1, xm3, 1      ; [c2,c3(r0,2,4,6) | c2,c3(r1,3,5,7)]
    vperm2i128  m7, m1, m3, 0x31    ; [c6,c7(r0,2,4,6) | c6,c7(r1,3,5,7)]
    vpunpcklwd  m12, m4, m5         ; (c0, c4)
    vpunpckhwd  m14, m4, m5         ; (c1, c5)
    vpunpcklwd  m13, m6, m7         ; (c2, c6)
    vpunpckhwd  m15, m6, m7         ; (c3, c7)

    ; Pass 2: 1-D row transform butterfly (zero vphaddd!)
    APV_DCT8_1D

    ; Renormalise with folded (1<<19) DC bias, 1-uop vpsravd, vpackusdw + vpminuw
    vpbroadcastd  m14, [pd_1]
    mov       tmpd, 20
    sub       tmpd, bit_depthd
    movd      xm9, tmpd
    dec       tmpd
    movd      xm13, tmpd
    movd      xm15, bit_depthd
    vpslld    m8,  m14, xm13
    vpaddd    m8,  m8,  [pd_524288]
    vpslld    m12, m14, xm15
    vpsubd    m12, m12, m14
    vpackusdw m12, m12, m12
    vpbroadcastd  m9, xm9

    vpaddd    m0, m0, m8
    vpaddd    m1, m1, m8
    vpaddd    m2, m2, m8
    vpaddd    m3, m3, m8
    vpaddd    m4, m4, m8
    vpaddd    m5, m5, m8
    vpaddd    m6, m6, m8
    vpaddd    m7, m7, m8
    vpsravd   m0, m0, m9
    vpsravd   m1, m1, m9
    vpsravd   m2, m2, m9
    vpsravd   m3, m3, m9
    vpsravd   m4, m4, m9
    vpsravd   m5, m5, m9
    vpsravd   m6, m6, m9
    vpsravd   m7, m7, m9
    vpackusdw m0, m0, m1
    vpackusdw m1, m2, m3
    vpackusdw m2, m4, m5
    vpackusdw m3, m6, m7
    vpminuw   m0, m0, m12
    vpminuw   m1, m1, m12
    vpminuw   m2, m2, m12
    vpminuw   m3, m3, m12

    ; Final 8x8 word transpose (12 single-cycle in-lane punpcks -> rows 0|1, 2|3, 4|5, 6|7)
    vpunpcklwd  m4, m0, m1
    vpunpckhwd  m5, m0, m1
    vpunpcklwd  m6, m2, m3
    vpunpckhwd  m7, m2, m3
    vpunpcklwd  m0, m4, m5
    vpunpckhwd  m1, m4, m5
    vpunpcklwd  m2, m6, m7
    vpunpckhwd  m3, m6, m7
    vpunpcklqdq m4, m0, m2          ; [row 0 | row 1]
    vpunpckhqdq m5, m0, m2          ; [row 2 | row 3]
    vpunpcklqdq m6, m1, m3          ; [row 4 | row 5]
    vpunpckhqdq m7, m1, m3          ; [row 6 | row 7]

    lea       tmpq,   [outputq + 4*pitchq]
    lea       inputq, [pitchq*3]
    mova          [outputq           ], xm4
    vextracti128  [outputq + pitchq  ], m4, 1
    mova          [outputq + pitchq*2], xm5
    vextracti128  [outputq + inputq  ], m5, 1
    mova          [tmpq              ], xm6
    vextracti128  [tmpq    + pitchq  ], m6, 1
    mova          [tmpq    + pitchq*2], xm7
    vextracti128  [tmpq    + inputq  ], m7, 1

    RET

%endif ; ARCH_X86_64
