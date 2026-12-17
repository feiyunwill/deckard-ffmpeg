; /*
; * Provide AVX2 luma optical flow functions for VVC decoding
; * Copyright (c) 2024 Nuo Mi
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

%define MAX_PB_SIZE             128
%define SRC_STRIDE              (MAX_PB_SIZE * 2)
%define SRC_PS                  2                                                       ; source pixel size, sizeof(int16_t)
%define BDOF_STACK_SIZE         10                                                      ; (4 + 1) * 2, 4 lines + the first line, *2 for h and v
%define bdof_stack_offset(line) ((line) * 2 % BDOF_STACK_SIZE * 32)
%define BDOF_ACC_OFF            (10 * 32)
%define BDOF_OVL_OFF            (15 * 32)
%define BDOF_TOTAL_STACK        640
%define SHIFT                   6
%define SHIFT2                  4

SECTION_RODATA 32
pd_15                   times 8 dd 15
pd_m15                  times 8 dd -15

pb_shuffle     times 2 db   0, 1, 0xff, 0xff, 8, 9, 0xff, 0xff, 6, 7, 0xff, 0xff, 14, 15, 0xff, 0xff
pd_perm_w16            dd   0, 1, 2, 4, 3, 5, 6, 7
pb_sgxgy_pack  times 2 db  -1,-1, -1,-1,  0, 1, -1,-1,  -1,-1, -1,-1,  2, 3, -1,-1

%if ARCH_X86_64

%if HAVE_AVX2_EXTERNAL

SECTION .text

; Vertical-first linearity optimization:
; All 6x6 sub-block sums (sgx2, sgy2, sgxdi, sgydi, sgxgy) are exact mod-2^16
; linear additions (paddw), so vertical summation across the 6 rows of each 4x4
; sub-block band commutes identically with the 6-tap horizontal reduction.
; Accumulating vertically first eliminates 75% of all horizontal shuffles,
; permutes, and blend/pack sequences (4 band reductions instead of 16 per-line
; reductions), while splitting w==16 (YMM) vs w==8 (XMM) once at entry removes
; all 48+ per-line width/bitdepth runtime branches.

; dst = (src0 >> shift) - (src1 >> shift)
%macro DIFF 5 ; dst, src0, src1, shift, tmp
    psraw   %1, %2, %4
    psraw   %5, %3, %4
    psubw   %1, %5
%endmacro

%macro LOAD_GRAD_H 4 ; dst, src, off, tmp
    movu    %1, [%2 + %3 + 2 * SRC_PS]
    movu    %4, [%2 + %3]
    DIFF    %1, %1, %4, SHIFT, %4
%endmacro

%macro SUM_GRAD 2 ; (dst/grad0, grad1)
    paddw   %1, %2
    psraw   %1, 1    ; shift3
%endmacro

%macro APPLY_BDOF_MIN_BLOCK_LINE 5 ; dst, vx, vy, tmp, line_num
%define off bdof_stack_offset(%5)
    pmullw  %1, %2, [rsp + off + 0 * 32]
    pmullw  %4, %3, [rsp + off + 1 * 32]
    paddw   %1, [src0q + (%5 + 1) * SRC_STRIDE + SRC_PS]
    paddw   %4, [src1q + (%5 + 1) * SRC_STRIDE + SRC_PS]
    paddsw  %1, %4
    pmulhrsw %1, m11
%endmacro

%macro SAVE_LINE_8 2 ; dst, src_reg_num
    packuswb m%2, m%2
%if mmsize == 32
    vpermq   m%2, m%2, q0020
    movu     %1, xm%2
%else
    movq     %1, xm%2
%endif
%endmacro

%macro SAVE_LINE_16 2 ; dst, src_reg_num
    CLIPW    m%2, m9, m10
    movu     %1, m%2
%endmacro

%macro APPLY_BDOF_2LINES 6 ; base_line, vx, vy, dst_off0, dst_off1, is_8bit
%define off0 bdof_stack_offset(%1)
%define off1 bdof_stack_offset(%1 + 1)
    pmullw    m6, %2, [rsp + off0 + 0 * 32]
    pmullw    m7, %3, [rsp + off0 + 1 * 32]
    pmullw    m8, %2, [rsp + off1 + 0 * 32]
    pmullw   m14, %3, [rsp + off1 + 1 * 32]
    paddw     m6, [src0q + (%1 + 1) * SRC_STRIDE + SRC_PS]
    paddw     m7, [src1q + (%1 + 1) * SRC_STRIDE + SRC_PS]
    paddw     m8, [src0q + (%1 + 2) * SRC_STRIDE + SRC_PS]
    paddw    m14, [src1q + (%1 + 2) * SRC_STRIDE + SRC_PS]
    paddsw    m6, m7
    paddsw    m8, m14
    pmulhrsw  m6, m11
    pmulhrsw  m8, m11
%if %6
    SAVE_LINE_8  [dstq + %4], 6
    SAVE_LINE_8  [dstq + %5], 8
%else
    SAVE_LINE_16 [dstq + %4], 6
    SAVE_LINE_16 [dstq + %5], 8
%endif
%endmacro

; Apply BDOF to 4 rows of band %1 using vx=%2, vy=%3.
; Preserves m0..m5 (rolling src0/src1 >> 4 cache).
%macro APPLY_BDOF_MIN_BLOCK 3-4 "" ; block_num, vx, vy, jump_target
    pxor            m9, m9
    movd          xm10, pixel_maxd
    vpbroadcastw   m10, xm10
    lea          tmp0d, [pixel_maxd + 1]
    movd          xm11, tmp0d
    vpbroadcastw   m11, xm11
    cmp     pixel_maxd, 255
    je %%save8

    APPLY_BDOF_2LINES (%1) * 4 + 0, %2, %3, 0 * dsq, 1 * dsq, 0
    APPLY_BDOF_2LINES (%1) * 4 + 2, %2, %3, 2 * dsq, ds3q,    0
%ifnidn %4, ""
    jmp %4
%else
    jmp %%done
%endif

%%save8:
    APPLY_BDOF_2LINES (%1) * 4 + 0, %2, %3, 0 * dsq, 1 * dsq, 1
    APPLY_BDOF_2LINES (%1) * 4 + 2, %2, %3, 2 * dsq, ds3q,    1
%ifnidn %4, ""
    jmp %4
%endif
%%done:
%endmacro

%macro SUM_MIN_BLOCK 4 ; src/dst, shuffle, perm, tmp
    pshufb  %4, %1, %2
%if mmsize == 32
    vpermd  %4, %3, %4
%endif
    paddw   %1, %4
%endmacro

; Compute gradients for one line and vertically accumulate raw per-pixel
; (sgx2, sgy2, sgxdi, sgydi, sgxgy) into (m11, m12, m13, m14, m15).
; mode: 0 = add, 1 = assign, 2 = assign 2x (top pad), 3 = add 2x (bottom pad)
%macro BDOF_LINE_ACC 2 ; line_no, mode
%assign i0 (%1 + 0) % 3
%assign j0 (%1 + 1) % 3
%assign k0 (%1 + 2) % 3
%assign i1 3 + (%1 + 0) % 3
%assign j1 3 + (%1 + 1) % 3
%assign k1 3 + (%1 + 2) % 3
%define t0 m %+ i0
%define c0 m %+ j0
%define b0 m %+ k0
%define t1 m %+ i1
%define c1 m %+ j1
%define b1 m %+ k1
%define off bdof_stack_offset(%1)

    movu        b0, [src0q + (%1 + 2) * SRC_STRIDE + SRC_PS]
    movu        b1, [src1q + (%1 + 2) * SRC_STRIDE + SRC_PS]
    psraw       b0, SHIFT2
    psraw       b1, SHIFT2

    ; gradient_v[0], gradient_v[1]: (src >> 4) >> 2 === src >> 6 for all int16!
    DIFF        m6, b0, t0, (SHIFT - SHIFT2), m8
    DIFF        m7, b1, t1, (SHIFT - SHIFT2), m9
    psubw      m10, m6, m7
    mova [rsp + off + 32], m10
    SUM_GRAD    m6, m7                      ; m6 = tempv

    ; gradient_h[0], gradient_h[1] (t0, t1 are now dead scratch regs)
    LOAD_GRAD_H m8, src0q, (%1 + 1) * SRC_STRIDE, t0
    LOAD_GRAD_H m9, src1q, (%1 + 1) * SRC_STRIDE, t1
    psubw      m10, m8, m9
    mova [rsp + off], m10
    SUM_GRAD    m8, m9                      ; m8 = temph

    psubw       m7, c1, c0                  ; m7 = -diff = (c1 >> 4) - (c0 >> 4) (0 shifts!)
    psignw      m9, m7, m8                  ; sgxdi
    psignw     m10, m7, m6                  ; sgydi
    psignw      t0, m8, m6                  ; sgxgy
    pabsw       m8, m8                      ; sgx2
    pabsw       m6, m6                      ; sgy2

%if %2 == 0
    paddw      m11, m8
    paddw      m12, m6
    paddw      m13, m9
    paddw      m14, m10
    paddw      m15, t0
%elif %2 == 1
    mova       m11, m8
    mova       m12, m6
    mova       m13, m9
    mova       m14, m10
    mova       m15, t0
%elif %2 == 2
    paddw      m11, m8, m8
    paddw      m12, m6, m6
    paddw      m13, m9, m9
    paddw      m14, m10, m10
    paddw      m15, t0, t0
%else ; %2 == 3 (bottom pad: add 2x)
    paddw       m8, m8
    paddw       m6, m6
    paddw       m9, m9
    paddw      m10, m10
    paddw       t0, t0
    paddw      m11, m8
    paddw      m12, m6
    paddw      m13, m9
    paddw      m14, m10
    paddw      m15, t0
%endif
%endmacro

%macro LOG2 3 ; dst, src, tmp
    cvtdq2ps    %1, %2
    pcmpeqd     %3, %3
    psrld       %3, 25                      ; pd_127
    psrld       %1, 23
    psubd       %1, %3
%endmacro

; Horizontal 6-tap reduction of vertical band sums (m11..m15) -> (vx in m12, vy in m13).
; Preserves m0..m5.
%macro BDOF_REDUCE_AND_VX_VY 0
    mova         m6, [pb_shuffle]
%if mmsize == 32
    mova         m7, [pd_perm_w16]
%endif
    SUM_MIN_BLOCK m11, m6, m7, m8           ; sgx2
    SUM_MIN_BLOCK m12, m6, m7, m8           ; sgy2
    SUM_MIN_BLOCK m13, m6, m7, m8           ; sgxdi
    SUM_MIN_BLOCK m14, m6, m7, m8           ; sgydi
    SUM_MIN_BLOCK m15, m6, m7, m8           ; sgxgy

    phaddw       m8, m11, m12
    phaddw       m8, m8, m8
    pshuflw      m8, m8, q3120
    phaddw       m9, m13, m14
    phaddw       m9, m9, m9
    pshuflw      m9, m9, q3120
    phaddw      m15, m15, m15
    phaddw      m15, m15, m15
    pshufb      m15, [pb_sgxgy_pack]        ; [0, 0, s0, 0, 0, 0, s1, 0 | ...]
%if mmsize == 32
    vpermq       m8, m8, q3120              ; xm8 = 4x (sgx2, sgy2)
    vpermq       m9, m9, q3120              ; xm9 = 4x (sgxdi, sgydi)
%endif

    pmovzxwd     m8, xm8
    pmovsxwd     m9, xm9
    LOG2        m10, m8, m7                 ; log2(sgx2), log2(sgy2)

    pslld        m9, 2
    vpsravd     m11, m9, m10
    CLIPD       m11, [pd_m15], [pd_15]      ; (vx, junk)

    pshuflw     m12, m11, q0000
    pshufhw     m12, m12, q0000             ; m12 = 4x vx per sub-block

    pmaddwd     m15, m12                    ; (0, vx * sgxgy)
    psrad       m15, 1
    psubd        m9, m15                    ; (junk, (sgydi << 2) - (vx * sgxgy >> 1))

    vpsravd     m13, m9, m10
    CLIPD       m13, [pd_m15], [pd_15]      ; (junk, vy)

    pshuflw     m13, m13, q2222
    pshufhw     m13, m13, q2222             ; m13 = 4x vy per sub-block
%endmacro

%macro SAVE_ACC_5 1 ; base_off
    mova [rsp + %1 + 0 * 32], m11
    mova [rsp + %1 + 1 * 32], m12
    mova [rsp + %1 + 2 * 32], m13
    mova [rsp + %1 + 3 * 32], m14
    mova [rsp + %1 + 4 * 32], m15
%endmacro

%macro LOAD_ACC_5 1 ; base_off
    mova m11, [rsp + %1 + 0 * 32]
    mova m12, [rsp + %1 + 1 * 32]
    mova m13, [rsp + %1 + 2 * 32]
    mova m14, [rsp + %1 + 3 * 32]
    mova m15, [rsp + %1 + 4 * 32]
%endmacro

%macro ADD_ACC_5 1 ; base_off
    paddw m11, [rsp + %1 + 0 * 32]
    paddw m12, [rsp + %1 + 1 * 32]
    paddw m13, [rsp + %1 + 2 * 32]
    paddw m14, [rsp + %1 + 3 * 32]
    paddw m15, [rsp + %1 + 4 * 32]
%endmacro

%macro BDOF_MINI_BLOCKS 2 ; block_num, last_block
%if (%1) == 0
    movu         m0, [src0q + 0 * SRC_STRIDE + SRC_PS]
    movu         m1, [src0q + 1 * SRC_STRIDE + SRC_PS]
    movu         m3, [src1q + 0 * SRC_STRIDE + SRC_PS]
    movu         m4, [src1q + 1 * SRC_STRIDE + SRC_PS]
    psraw        m0, SHIFT2
    psraw        m1, SHIFT2
    psraw        m3, SHIFT2
    psraw        m4, SHIFT2
    BDOF_LINE_ACC 0, 2                      ; top pad (2x line 0)
%endif

%if (%1) != 1
    BDOF_LINE_ACC %1 * 4 + 1, 0
    BDOF_LINE_ACC %1 * 4 + 2, 0
%endif

%if (%2)
    BDOF_LINE_ACC %1 * 4 + 3, 3             ; bottom pad (add 2x last line)
    BDOF_REDUCE_AND_VX_VY
%if UNIX64
    APPLY_BDOF_MIN_BLOCK %1, m12, m13
%else
    APPLY_BDOF_MIN_BLOCK %1, m12, m13, .end
%endif
%else
    SAVE_ACC_5 BDOF_ACC_OFF
    BDOF_LINE_ACC %1 * 4 + 3, 1             ; start overlap sum (line 4b+3)
    BDOF_LINE_ACC %1 * 4 + 4, 0             ; finish overlap sum (line 4b+4)
    SAVE_ACC_5 BDOF_OVL_OFF
    ADD_ACC_5  BDOF_ACC_OFF
    BDOF_REDUCE_AND_VX_VY
    APPLY_BDOF_MIN_BLOCK %1, m12, m13
    lea        dstq, [dstq + 4 * dsq]
    LOAD_ACC_5 BDOF_OVL_OFF
%endif
%endmacro

%macro BDOF_BODY 1 ; suffix
    BDOF_MINI_BLOCKS 0, 0
    BDOF_LINE_ACC    5, 0
    BDOF_LINE_ACC    6, 0

    cmp          hd, 16
    je .h16_%1
    BDOF_MINI_BLOCKS 1, 1
%if UNIX64
    RET
%else
    jmp .end
%endif

.h16_%1:
    BDOF_MINI_BLOCKS 1, 0
    BDOF_MINI_BLOCKS 2, 0
    BDOF_MINI_BLOCKS 3, 1
%endmacro

%macro BDOF_WRAPPER 2 ; bpp, is_nonadjacent
;void ff_vvc_apply_bdof_%1(uint8_t *dst, const ptrdiff_t dst_stride, const int16_t *src0,
;                          const int16_t *src1, const int w, const int h)
cglobal vvc_apply_bdof_%1
    ; r6 is not used for parameter passing and is volatile both on UNIX64
    ; and Win64, so it can be freely used
    mov                    r6d, (1<<%1)-1
%if %2
    jmp        vvc_apply_bdof_ %+ cpuname
%endif
%endmacro

INIT_YMM avx2
BDOF_WRAPPER 12, 1
BDOF_WRAPPER  8, 1
BDOF_WRAPPER 10, 0

vvc_apply_bdof_avx2:
PROLOGUE 6, 9, 16, BDOF_TOTAL_STACK, dst, ds, src0, src1, w, h, pixel_max, ds3, tmp0
    lea                   ds3q, [dsq * 3]
    sub                  src0q, SRC_STRIDE + SRC_PS
    sub                  src1q, SRC_STRIDE + SRC_PS

    cmp                     wd, 16
    jne .w8_path

    BDOF_BODY w16
%if UNIX64
    RET
%else
    jmp .end
%endif

.w8_path:
INIT_XMM avx2
    BDOF_BODY w8

INIT_YMM avx2
.end:
    RET

%endif ; HAVE_AVX2_EXTERNAL

%endif ; ARCH_X86_64
