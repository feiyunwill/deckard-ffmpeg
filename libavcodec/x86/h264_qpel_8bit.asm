;*****************************************************************************
;* MMX/SSE2/SSSE3-optimized H.264 QPEL code
;*****************************************************************************
;* Copyright (c) 2004-2005 Michael Niedermayer, Loren Merritt
;* Copyright (C) 2012 Daniel Kang
;*
;* Authors: Daniel Kang <daniel.d.kang@gmail.com>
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
;* Foundation, Inc., 51 Franklin Street, Fifth Floor, Boston, MA 02110-1301 USA
;******************************************************************************

%include "libavutil/x86/x86util.asm"

cextern pw_16
cextern pw_5
cextern pb_0

SECTION .text

; void ff_avg_pixels4_mmxext(uint8_t *block, const uint8_t *pixels,
;                            ptrdiff_t line_size)
INIT_MMX mmxext
cglobal avg_pixels4, 3,4
    lea          r3, [r2*3]
    movh         m0, [r1]
    movh         m1, [r1+r2]
    movh         m2, [r1+r2*2]
    movh         m3, [r1+r3]
    pavgb        m0, [r0]
    pavgb        m1, [r0+r2]
    pavgb        m2, [r0+r2*2]
    pavgb        m3, [r0+r3]
    movh       [r0], m0
    movh    [r0+r2], m1
    movh  [r0+r2*2], m2
    movh    [r0+r3], m3
    RET

%macro op_avgh 3
    movh   %3, %2
    pavgb  %1, %3
    movh   %2, %1
%endmacro

%macro op_avg 2-3
    pavgb  %1, %2
    mova   %2, %1
%endmacro

%macro op_puth 2-3
    movh   %2, %1
%endmacro

%macro op_put 2-3
    mova   %2, %1
%endmacro

; void ff_put/avg_pixels4x4_l2_mmxext(uint8_t *dst, const uint8_t *src1, const uint8_t *src2,
;                                     ptrdiff_t stride)
%macro PIXELS4_L2 1
%define OP op_%1h
cglobal %1_pixels4x4_l2, 4,4
    mova         m0, [r1]
    mova         m1, [r1+r3]
    lea          r1, [r1+2*r3]
    pavgb        m0, [r2]
    pavgb        m1, [r2+4]
    OP           m0, [r0], m3
    OP           m1, [r0+r3], m3
    lea          r0, [r0+2*r3]
    mova         m0, [r1]
    mova         m1, [r1+r3]
    pavgb        m0, [r2+8]
    pavgb        m1, [r2+12]
    OP           m0, [r0], m3
    OP           m1, [r0+r3], m3
    RET
%endmacro

INIT_MMX mmxext
PIXELS4_L2 put
PIXELS4_L2 avg

%macro QPEL4_H_LOWPASS_OP 1
cglobal %1_h264_qpel4_h_lowpass, 4,5 ; dst, src, dstStride, srcStride
    pxor          m7, m7
    mova          m4, [pw_5]
    mova          m5, [pw_16]
    mov          r4d, 4
.loop:
    movh          m1, [r1-1]
    movh          m2, [r1+0]
    movh          m3, [r1+1]
    movh          m0, [r1+2]
    punpcklbw     m1, m7
    punpcklbw     m2, m7
    punpcklbw     m3, m7
    punpcklbw     m0, m7
    paddw         m1, m0
    paddw         m2, m3
    movh          m0, [r1-2]
    movh          m3, [r1+3]
    punpcklbw     m0, m7
    punpcklbw     m3, m7
    paddw         m0, m3
    psllw         m2, 2
    psubw         m2, m1
    pmullw        m2, m4
    paddw         m0, m5
    paddw         m0, m2
    psraw         m0, 5
    packuswb      m0, m0
    op_%1h        m0, [r0], m6
    add           r0, r2
    add           r1, r3
    dec          r4d
    jg         .loop
    RET
%endmacro

INIT_MMX mmxext
QPEL4_H_LOWPASS_OP put
QPEL4_H_LOWPASS_OP avg

%macro QPEL8_H_LOWPASS_OP_XMM 1
cglobal %1_h264_qpel8_h_lowpass, 4,5,8 ; dst, src, dstStride, srcStride
    mov          r4d, 8
    pxor          m7, m7
    mova          m6, [pw_5]
.loop:
    movu          m1, [r1-2]
    mova          m0, m1
    punpckhbw     m1, m7
    punpcklbw     m0, m7
    mova          m2, m1
    mova          m3, m1
    mova          m4, m1
    mova          m5, m1
    palignr       m4, m0, 2
    palignr       m3, m0, 4
    palignr       m2, m0, 6
    palignr       m1, m0, 8
    palignr       m5, m0, 10
    paddw         m0, m5
    paddw         m2, m3
    paddw         m1, m4
    psllw         m2, 2
    psubw         m2, m1
    paddw         m0, [pw_16]
    pmullw        m2, m6
    paddw         m2, m0
    psraw         m2, 5
    packuswb      m2, m2
    op_%1h        m2, [r0], m4
    add           r1, r3
    add           r0, r2
    dec          r4d
    jne        .loop
    RET
%endmacro

INIT_XMM ssse3
QPEL8_H_LOWPASS_OP_XMM put
QPEL8_H_LOWPASS_OP_XMM avg


%macro QPEL4_H_LOWPASS_L2_OP 1
cglobal %1_h264_qpel4_h_lowpass_l2, 5,6 ; dst, src, src2, dstStride, srcStride
    pxor          m7, m7
    mova          m4, [pw_5]
    mova          m5, [pw_16]
    mov          r5d, 4
.loop:
    movh          m1, [r1-1]
    movh          m2, [r1+0]
    movh          m3, [r1+1]
    movh          m0, [r1+2]
    punpcklbw     m1, m7
    punpcklbw     m2, m7
    punpcklbw     m3, m7
    punpcklbw     m0, m7
    paddw         m1, m0
    paddw         m2, m3
    movh          m0, [r1-2]
    movh          m3, [r1+3]
    punpcklbw     m0, m7
    punpcklbw     m3, m7
    paddw         m0, m3
    psllw         m2, 2
    psubw         m2, m1
    pmullw        m2, m4
    paddw         m0, m5
    paddw         m0, m2
    movh          m3, [r2]
    psraw         m0, 5
    packuswb      m0, m0
    pavgb         m0, m3
    op_%1h        m0, [r0], m6
    add           r0, r3
    add           r1, r3
    add           r2, r4
    dec          r5d
    jg         .loop
    RET
%endmacro

INIT_MMX mmxext
QPEL4_H_LOWPASS_L2_OP put
QPEL4_H_LOWPASS_L2_OP avg


%macro QPEL8_H_LOWPASS_L2_OP 1
cglobal %1_h264_qpel8_h_lowpass_l2, 5,6,6 ; dst, src, src2, dstStride, srcStride
    mova          m3, [pw_16]
    mov          r5d, 8
    pxor          m5, m5
    mova          m4, [pw_5]
.loop:
    movh          m0, [r1]
    movh          m1, [r1+1]
    punpcklbw     m0, m5
    punpcklbw     m1, m5
    paddw         m0, m1
    psllw         m0, 2
    movh          m1, [r1-1]
    movh          m2, [r1+2]
    punpcklbw     m1, m5
    punpcklbw     m2, m5
    paddw         m1, m2
    psubw         m0, m1
    pmullw        m0, m4
    movh          m1, [r1-2]
    movh          m2, [r1+3]
    punpcklbw     m1, m5
    punpcklbw     m2, m5
    paddw         m0, m1
    paddw         m0, m2
    paddw         m0, m3
    psraw         m0, 5
    packuswb      m0, m5
    movh          m2, [r2]
    pavgb         m0, m2
    op_%1h        m0, [r0], m2
    add           r0, r3
    add           r1, r3
    add           r2, r4
    dec          r5d
    jg         .loop
    RET
%endmacro

INIT_XMM sse2
QPEL8_H_LOWPASS_L2_OP put
QPEL8_H_LOWPASS_L2_OP avg


%macro QPEL16_H_LOWPASS_L2 1
%if ARCH_X86_64
cglobal %1_h264_qpel16_h_lowpass_l2, 5,6,9 ; dst, src, src2, dstStride, srcStride
    mova          m8, [pw_16]
%define PW_16 m8
%else
cglobal %1_h264_qpel16_h_lowpass_l2, 5,6,8 ; dst, src, src2, dstStride, srcStride
%define PW_16 [pw_16]
%endif
    mov          r5d, 16
    pxor          m7, m7
    mova          m6, [pw_5]
.loop:
    movu          m0, [r1]
    movu          m2, [r1+1]
    mova          m1, m0
    mova          m3, m2
    punpcklbw     m0, m7
    punpcklbw     m2, m7
    punpckhbw     m1, m7
    punpckhbw     m3, m7
    paddw         m0, m2
    paddw         m1, m3
    psllw         m0, 2
    psllw         m1, 2
    movu          m2, [r1-1]
    movu          m4, [r1+2]
    mova          m3, m2
    mova          m5, m4
    punpcklbw     m2, m7
    punpcklbw     m4, m7
    punpckhbw     m3, m7
    punpckhbw     m5, m7
    paddw         m2, m4
    paddw         m3, m5
    psubw         m0, m2
    psubw         m1, m3
    pmullw        m0, m6
    pmullw        m1, m6
    movu          m2, [r1-2]
    movu          m4, [r1+3]
    mova          m3, m2
    mova          m5, m4
    punpcklbw     m2, m7
    punpcklbw     m4, m7
    punpckhbw     m3, m7
    punpckhbw     m5, m7
    paddw         m2, m4
    paddw         m3, m5
    paddw         m0, m2
    paddw         m1, m3
    paddw         m0, PW_16
    paddw         m1, PW_16
    psraw         m0, 5
    psraw         m1, 5
    packuswb      m0, m1
    movu          m4, [r2]
    pavgb         m0, m4
    op_%1         m0, [r0], m4
    add           r0, r3
    add           r1, r3
    add           r2, r4
    dec          r5d
    jg         .loop
    RET
%endmacro

INIT_XMM sse2
QPEL16_H_LOWPASS_L2 put
QPEL16_H_LOWPASS_L2 avg


%macro QPEL8_H_LOWPASS_L2_OP_XMM 1
cglobal %1_h264_qpel8_h_lowpass_l2, 5,6,8 ; dst, src, src2, dstStride, src2Stride
    mov          r5d, 8
    pxor          m7, m7
    mova          m6, [pw_5]
.loop:
    lddqu         m1, [r1-2]
    mova          m0, m1
    punpckhbw     m1, m7
    punpcklbw     m0, m7
    mova          m2, m1
    mova          m3, m1
    mova          m4, m1
    mova          m5, m1
    palignr       m4, m0, 2
    palignr       m3, m0, 4
    palignr       m2, m0, 6
    palignr       m1, m0, 8
    palignr       m5, m0, 10
    paddw         m0, m5
    paddw         m2, m3
    paddw         m1, m4
    psllw         m2, 2
    movh          m3, [r2]
    psubw         m2, m1
    paddw         m0, [pw_16]
    pmullw        m2, m6
    paddw         m2, m0
    psraw         m2, 5
    packuswb      m2, m2
    pavgb         m2, m3
    op_%1h        m2, [r0], m4
    add           r1, r3
    add           r0, r3
    add           r2, r4
    dec          r5d
    jg         .loop
    RET
%endmacro

INIT_XMM ssse3
QPEL8_H_LOWPASS_L2_OP_XMM put
QPEL8_H_LOWPASS_L2_OP_XMM avg


; All functions that call this are required to have function arguments of
; dst, src, dstStride, srcStride
%macro FILT_V 1-2
%ifnidn %2, last
    mova      m6, m2
%else
    SWAP       6, 2
%endif
    movh      m5, [r1]
    paddw     m6, m3
    psllw     m6, 2
    psubw     m6, m1
    psubw     m6, m4
    punpcklbw m5, m7
    pmullw    m6, [pw_5]
    paddw     m0, [pw_16]
    add       r1, r3
    paddw     m0, m5
    paddw     m6, m0
    psraw     m6, 5
    packuswb  m6, m6
    op_%1h    m6, [r0], m0 ; 1
%ifnidn %2, last
    add       r0, r2
%endif
    SWAP       0, 1, 2, 3, 4, 5
%endmacro

%macro QPEL4_V_LOWPASS_OP 1
cglobal %1_h264_qpel4_v_lowpass, 4,4 ; dst, src, dstStride, srcStride
    sub           r1, r3
    sub           r1, r3
    pxor          m7, m7
    movh          m0, [r1]
    movh          m1, [r1+r3]
    lea           r1, [r1+2*r3]
    movh          m2, [r1]
    movh          m3, [r1+r3]
    lea           r1, [r1+2*r3]
    movh          m4, [r1]
    add           r1, r3
    punpcklbw     m0, m7
    punpcklbw     m1, m7
    punpcklbw     m2, m7
    punpcklbw     m3, m7
    punpcklbw     m4, m7
    FILT_V        %1
    FILT_V        %1
    FILT_V        %1
    FILT_V        %1, last
    RET
%endmacro

INIT_MMX mmxext
QPEL4_V_LOWPASS_OP put
QPEL4_V_LOWPASS_OP avg



%macro QPEL8OR16_V_LOWPASS_OP 1
cglobal %1_h264_qpel8or16_v_lowpass, 5,5,8 ; dst, src, dstStride, srcStride, h
    sub           r1, r3
    sub           r1, r3
    pxor          m7, m7
    movh          m0, [r1]
    movh          m1, [r1+r3]
    lea           r1, [r1+2*r3]
    movh          m2, [r1]
    movh          m3, [r1+r3]
    lea           r1, [r1+2*r3]
    movh          m4, [r1]
    add           r1, r3
    punpcklbw     m0, m7
    punpcklbw     m1, m7
    punpcklbw     m2, m7
    punpcklbw     m3, m7
    punpcklbw     m4, m7
    FILT_V        %1
    FILT_V        %1
    FILT_V        %1
    FILT_V        %1
    FILT_V        %1
    FILT_V        %1
    FILT_V        %1
    FILT_V        %1
    cmp          r4d, 16
    jne         .end
    FILT_V        %1
    FILT_V        %1
    FILT_V        %1
    FILT_V        %1
    FILT_V        %1
    FILT_V        %1
    FILT_V        %1
    FILT_V        %1, last
.end:
    RET
%endmacro

INIT_XMM sse2
QPEL8OR16_V_LOWPASS_OP put
QPEL8OR16_V_LOWPASS_OP avg


; All functions that use this are required to have args:
; src, tmp, srcSize
%macro FILT_HV 1-2 ; offset, last
%ifnidn %2, last
    mova           m6, m2
%else
    SWAP            2, 6
%endif
    movh           m5, [r0]
    paddw          m6, m3
    psllw          m6, 2
    paddw          m0, [pw_16]
    psubw          m6, m1
    psubw          m6, m4
    punpcklbw      m5, m7
    pmullw         m6, [pw_5]
    paddw          m0, m5
%ifnidn %2, last
    add            r0, r2
%endif
    paddw          m6, m0
    mova      [r1+%1], m6
    SWAP            0, 1, 2, 3, 4, 5
%endmacro

INIT_MMX mmxext
cglobal put_h264_qpel4_hv_lowpass_v, 3,5 ; src, tmp, srcStride
    mov          r4d, 3
    mov           r3, r0
    pxor          m7, m7
.loop:
    movh          m0, [r0]
    movh          m1, [r0+r2]
    lea           r0, [r0+2*r2]
    movh          m2, [r0]
    movh          m3, [r0+r2]
    lea           r0, [r0+2*r2]
    movh          m4, [r0]
    add           r0, r2
    punpcklbw     m0, m7
    punpcklbw     m1, m7
    punpcklbw     m2, m7
    punpcklbw     m3, m7
    punpcklbw     m4, m7
    FILT_HV       0*24
    FILT_HV       1*24
    FILT_HV       2*24
    FILT_HV       3*24, last
    add           r3, 4
    add           r1, 8
    mov           r0, r3
    dec          r4d
    jnz        .loop
    RET

%macro QPEL4_HV1_LOWPASS_OP 1
cglobal %1_h264_qpel4_hv_lowpass_h, 3,4 ; tmp, dst, dstStride
    mov          r3d, 4
.loop:
    mova          m0, [r0]
    paddw         m0, [r0+10]
    mova          m1, [r0+2]
    paddw         m1, [r0+8]
    mova          m2, [r0+4]
    paddw         m2, [r0+6]
    psubw         m0, m1
    psraw         m0, 2
    psubw         m0, m1
    paddsw        m0, m2
    psraw         m0, 2
    paddw         m0, m2
    psraw         m0, 6
    packuswb      m0, m0
    op_%1h        m0, [r1], m7
    add           r0, 24
    add           r1, r2
    dec          r3d
    jnz        .loop
    RET
%endmacro

INIT_MMX mmxext
QPEL4_HV1_LOWPASS_OP put
QPEL4_HV1_LOWPASS_OP avg

INIT_XMM sse2
cglobal put_h264_qpel8or16_hv1_lowpass_op, 4,4,8 ; src, tmp, srcStride, size
    pxor          m7, m7
    movh          m0, [r0]
    movh          m1, [r0+r2]
    lea           r0, [r0+2*r2]
    movh          m2, [r0]
    movh          m3, [r0+r2]
    lea           r0, [r0+2*r2]
    movh          m4, [r0]
    add           r0, r2
    punpcklbw     m0, m7
    punpcklbw     m1, m7
    punpcklbw     m2, m7
    punpcklbw     m3, m7
    punpcklbw     m4, m7
    FILT_HV     0*48
    FILT_HV     1*48
    FILT_HV     2*48
    FILT_HV     3*48
    FILT_HV     4*48
    FILT_HV     5*48
    FILT_HV     6*48
    FILT_HV     7*48
    cmp          r3d, 16
    jne         .end
    FILT_HV     8*48
    FILT_HV     9*48
    FILT_HV    10*48
    FILT_HV    11*48
    FILT_HV    12*48
    FILT_HV    13*48
    FILT_HV    14*48
    FILT_HV    15*48, last
.end:
    RET

%macro HV2_LOWPASS 2
    mova          %1, [r1+%2]
    movu          m1, [r1+2+%2]
    movu          m3, [r1+10+%2]
    movu          m4, [r1+8+%2]
    movu          m2, [r1+4+%2]
    paddw         %1, m3
    movu          m3, [r1+6+%2]
    paddw         m1, m4
    psubw         %1, m1
    psraw         %1, 2
    paddw         m2, m3
    psubw         %1, m1
    paddsw        %1, m2
    psraw         %1, 2
    paddw         %1, m2
    psraw         %1, 6
%endmacro

%macro QPEL8AND16_HV2_LOWPASS_OP 1
cglobal %1_h264_qpel8_hv2_lowpass, 3,4,6 ; dst, tmp, dstStride
    mov          r3d, 8
.loop:
    HV2_LOWPASS   m0, 0
    packuswb      m0, m0
    op_%1h        m0, [r0], m3
    add           r1, 48
    add           r0, r2
    dec          r3d
    jne        .loop
    RET

cglobal %1_h264_qpel16_hv2_lowpass, 3,4,6 ; dst, tmp, dstStride
    mov          r3d, 16
.loop:
    HV2_LOWPASS   m0, 0
    HV2_LOWPASS   m5, 16
    packuswb      m0, m5
    op_%1         m0, [r0], m3
    add           r1, 48
    add           r0, r2
    dec          r3d
    jne        .loop
    RET
%endmacro

INIT_XMM sse2
QPEL8AND16_HV2_LOWPASS_OP put
QPEL8AND16_HV2_LOWPASS_OP avg

%macro QPEL8OR16_HV2_LOWPASS_OP_XMM 1
cglobal %1_h264_qpel8_hv2_lowpass, 3,4,6 ; dst, tmp, dstStride
    mov          r3d, 8
.loop:
    mova          m1, [r1+16]
    mova          m0, [r1]
    mova          m2, m1
    mova          m3, m1
    mova          m4, m1
    mova          m5, m1
    palignr       m5, m0, 10
    palignr       m4, m0, 8
    palignr       m3, m0, 6
    palignr       m2, m0, 4
    palignr       m1, m0, 2
    paddw         m0, m5
    paddw         m1, m4
    paddw         m2, m3
    psubw         m0, m1
    psraw         m0, 2
    psubw         m0, m1
    paddsw        m0, m2
    psraw         m0, 2
    paddw         m0, m2
    psraw         m0, 6
    packuswb      m0, m0
    op_%1h        m0, [r0], m5
    add           r1, 48
    add           r0, r2
    dec          r3d
    jne        .loop
    RET

cglobal %1_h264_qpel16_hv2_lowpass, 3,4,8 ; dst, tmp, dstStride
    mov          r3d, 16
.loop:
    mova          m4, [r1+32]
    mova          m5, [r1+16]
    mova          m7, [r1]
    mova          m3, m4
    mova          m2, m4
    mova          m1, m4
    mova          m0, m4
    palignr       m0, m5, 10
    palignr       m1, m5, 8
    palignr       m2, m5, 6
    palignr       m3, m5, 4
    palignr       m4, m5, 2
    paddw         m0, m5
    paddw         m1, m4
    paddw         m2, m3
    mova          m6, m5
    mova          m4, m5
    mova          m3, m5
    palignr       m4, m7, 8
    palignr       m6, m7, 2
    palignr       m3, m7, 10
    paddw         m4, m6
    mova          m6, m5
    palignr       m5, m7, 6
    palignr       m6, m7, 4
    paddw         m3, m7
    paddw         m5, m6
    psubw         m0, m1
    psubw         m3, m4
    psraw         m0, 2
    psraw         m3, 2
    psubw         m0, m1
    psubw         m3, m4
    paddsw        m0, m2
    paddsw        m3, m5
    psraw         m0, 2
    psraw         m3, 2
    paddw         m0, m2
    paddw         m3, m5
    psraw         m0, 6
    psraw         m3, 6
    packuswb      m3, m0
    op_%1         m3, [r0], m7
    add           r1, 48
    add           r0, r2
    dec          r3d
    jne        .loop
    RET
%endmacro

INIT_XMM ssse3
QPEL8OR16_HV2_LOWPASS_OP_XMM put
QPEL8OR16_HV2_LOWPASS_OP_XMM avg


%macro PIXELS4_L2_SHIFT5 1
cglobal %1_pixels4_l2_shift5,4,4 ; dst, src16, src8, dstStride
    mova          m0, [r1]
    mova          m1, [r1+24]
    psraw         m0, 5
    psraw         m1, 5
    packuswb      m0, m0
    packuswb      m1, m1
    pavgb         m0, [r2]
    pavgb         m1, [r2+4]
    op_%1h        m0, [r0], m4
    op_%1h        m1, [r0+r3], m5
    lea           r0, [r0+r3*2]
    mova          m0, [r1+48]
    mova          m1, [r1+72]
    psraw         m0, 5
    psraw         m1, 5
    packuswb      m0, m0
    packuswb      m1, m1
    pavgb         m0, [r2+2*4]
    pavgb         m1, [r2+3*4]
    op_%1h        m0, [r0], m4
    op_%1h        m1, [r0+r3], m5
    RET
%endmacro

INIT_MMX mmxext
PIXELS4_L2_SHIFT5 put
PIXELS4_L2_SHIFT5 avg

%macro PIXELS8_L2_SHIFT5 1
cglobal %1_pixels8_l2_shift5, 5, 5, 3 ; dst, src16, src8, dstStride
    mov          r4d, 8
.loop:
    movu          m0, [r1]
    movu          m1, [r1+48]
    psraw         m0, 5
    psraw         m1, 5
    packuswb      m0, m1
    pavgb         m0, [r2]
    pshufd        m1, m0, 0xee ; low half of m1 is high half of m0
    op_%1h        m0, [r0], m2
    op_%1h        m1, [r0+r3], m2
    add           r1, 48*2
    add           r2, 8*2
    lea           r0, [r0+2*r3]
    sub          r4d, 2
    jne        .loop
    RET
%endmacro

%macro PIXELS16_L2_SHIFT5 2
cglobal %1_pixels%2_l2_shift5, 5, 5, 4 ; dst, src16, src8, dstStride
    mov          r4d, %2
.loop:
    movu          m0, [r1]
    movu          m1, [r1+%2]
    movu          m2, [r1+48]
    movu          m3, [r1+48+%2]
    psraw         m0, 5
    psraw         m1, 5
    psraw         m2, 5
    psraw         m3, 5
    packuswb      m0, m1
    packuswb      m2, m3
    pavgb         m0, [r2]
    pavgb         m2, [r2+%2]
    op_%1         m0, [r0], m1
    op_%1         m2, [r0+r3], m1
    lea           r2, [r2+2*%2]
    add           r1, 48*2
    lea           r0, [r0+2*r3]
    sub          r4d, 2
    jne        .loop
    RET
%endmacro

INIT_XMM sse2
PIXELS8_L2_SHIFT5 put
PIXELS8_L2_SHIFT5 avg

PIXELS16_L2_SHIFT5 put, 16
PIXELS16_L2_SHIFT5 avg, 16

%if ARCH_X86_64
%macro QPEL16_H_LOWPASS_L2_OP 1
cglobal %1_h264_qpel16_h_lowpass_l2, 5, 6, 16 ; dst, src, src2, dstStride, src2Stride
    mov          r5d, 16
    pxor         m15, m15
    mova         m14, [pw_5]
    mova         m13, [pw_16]
.loop:
    lddqu         m1, [r1+6]
    lddqu         m7, [r1-2]
    mova          m0, m1
    punpckhbw     m1, m15
    punpcklbw     m0, m15
    punpcklbw     m7, m15
    mova          m2, m1
    mova          m6, m0
    mova          m3, m1
    mova          m8, m0
    mova          m4, m1
    mova          m9, m0
    mova         m12, m0
    mova         m11, m1
    palignr      m11, m0, 10
    palignr      m12, m7, 10
    palignr       m4, m0, 2
    palignr       m9, m7, 2
    palignr       m3, m0, 4
    palignr       m8, m7, 4
    palignr       m2, m0, 6
    palignr       m6, m7, 6
    paddw        m11, m0
    palignr       m1, m0, 8
    palignr       m0, m7, 8
    paddw         m7, m12
    paddw         m2, m3
    paddw         m6, m8
    paddw         m1, m4
    paddw         m0, m9
    psllw         m2, 2
    psllw         m6, 2
    psubw         m2, m1
    psubw         m6, m0
    paddw        m11, m13
    paddw         m7, m13
    pmullw        m2, m14
    pmullw        m6, m14
    lddqu         m3, [r2]
    paddw         m2, m11
    paddw         m6, m7
    psraw         m2, 5
    psraw         m6, 5
    packuswb      m6, m2
    pavgb         m6, m3
    op_%1         m6, [r0], m11
    add           r1, r3
    add           r0, r3
    add           r2, r4
    dec          r5d
    jg         .loop
    RET
%endmacro

INIT_XMM ssse3
QPEL16_H_LOWPASS_L2_OP put
QPEL16_H_LOWPASS_L2_OP avg

%if HAVE_AVX2_EXTERNAL

SECTION_RODATA 32
pw_5_y:  times 16 dw 5
pw_16_y: times 16 dw 16

SECTION .text

; Store/average 2 packed 16-byte rows from ymm m0 ([row0 | row1]) to [%2] and [%2+%3]
%macro STORE_2ROWS_AVX2 4 ; op, dst, stride, tmp_xmm
    vextracti128  %4, m0, 1
%ifidn %1, avg
    pavgb         xm0, [%2]
    pavgb         %4, [%2+%3]
%endif
    movu          [%2], xm0
    movu          [%2+%3], %4
%endmacro

; Compute 16 horizontal 6-tap 8-bit H.264 halfpel samples from [%1] into %2 (16 words)
%macro H16_ROW_AVX2 5 ; src_expr, dst_ym, t1, t2, t3 (m8=pw_5_y, m9=pw_16_y)
    pmovzxbw      %2, [%1-2]
    pmovzxbw      %3, [%1+3]
    paddw         %2, %3
    pmovzxbw      %3, [%1-1]
    pmovzxbw      %4, [%1+2]
    paddw         %3, %4
    pmovzxbw      %4, [%1]
    pmovzxbw      %5, [%1+1]
    paddw         %4, %5
    psllw         %4, 2
    psubw         %4, %3
    pmullw        %4, m8
    paddw         %2, m9
    paddw         %2, %4
    psraw         %2, 5
%endmacro

%macro QPEL16_H_LOWPASS_AVX2 1
cglobal %1_h264_qpel16_h_lowpass, 4,5,10 ; dst, src, dstStride, srcStride
    mov          r4d, 8
    mova          m8, [pw_5_y]
    mova          m9, [pw_16_y]
.loop:
    H16_ROW_AVX2  r1,    m0, m1, m2, m3
    H16_ROW_AVX2  r1+r3, m4, m5, m6, m7
    packuswb      m0, m0, m4
    vpermq        m0, m0, 0xD8
    STORE_2ROWS_AVX2 %1, r0, r2, xm1
    lea           r0, [r0+2*r2]
    lea           r1, [r1+2*r3]
    dec          r4d
    jg         .loop
    RET
%endmacro

%macro QPEL16_H_LOWPASS_L2_AVX2 1
cglobal %1_h264_qpel16_h_lowpass_l2, 5,6,10 ; dst, src, src2, dstStride, src2Stride
    mov          r5d, 8
    mova          m8, [pw_5_y]
    mova          m9, [pw_16_y]
.loop:
    H16_ROW_AVX2  r1,    m0, m1, m2, m3
    H16_ROW_AVX2  r1+r3, m4, m5, m6, m7
    packuswb      m0, m0, m4
    vpermq        m0, m0, 0xD8
    vextracti128 xm1, m0, 1
    pavgb        xm0, [r2]
    pavgb        xm1, [r2+r4]
%ifidn %1, avg
    pavgb        xm0, [r0]
    pavgb        xm1, [r0+r3]
%endif
    movu        [r0], xm0
    movu     [r0+r3], xm1
    lea           r0, [r0+2*r3]
    lea           r1, [r1+2*r3]
    lea           r2, [r2+2*r4]
    dec          r5d
    jg         .loop
    RET
%endmacro

%macro QPEL16_V_LOWPASS_AVX2 1
cglobal %1_h264_qpel16_v_lowpass, 4,5,11 ; dst, src, dstStride, srcStride
    sub           r1, r3
    sub           r1, r3
    mova          m8, [pw_5_y]
    mova          m9, [pw_16_y]
    pmovzxbw      m0, [r1]
    pmovzxbw      m1, [r1+r3]
    lea           r1, [r1+2*r3]
    pmovzxbw      m2, [r1]
    pmovzxbw      m3, [r1+r3]
    lea           r1, [r1+2*r3]
    pmovzxbw      m4, [r1]
    add           r1, r3
    mov          r4d, 8
.loop:
    pmovzxbw      m5, [r1]
    paddw         m6, m2, m3
    paddw         m7, m1, m4
    paddw         m0, m0, m5
    psllw         m6, 2
    psubw         m6, m7
    pmullw        m6, m8
    paddw         m0, m9
    paddw         m0, m6
    psraw         m0, 5

    pmovzxbw      m6, [r1+r3]
    paddw         m7, m3, m4
    paddw        m10, m2, m5
    paddw         m1, m1, m6
    psllw         m7, 2
    psubw         m7, m10
    pmullw        m7, m8
    paddw         m1, m9
    paddw         m1, m7
    psraw         m1, 5

    packuswb      m0, m0, m1
    vpermq        m0, m0, 0xD8
    STORE_2ROWS_AVX2 %1, r0, r2, xm7

    mova          m0, m2
    mova          m1, m3
    mova          m2, m4
    mova          m3, m5
    mova          m4, m6
    lea           r1, [r1+2*r3]
    lea           r0, [r0+2*r2]
    dec          r4d
    jg         .loop
    RET
%endmacro

%macro QPEL16_V_LOWPASS_L2_AVX2 1
cglobal %1_h264_qpel16_v_lowpass_l2, 4,5,11 ; dst, src, src2, stride
    sub           r1, r3
    sub           r1, r3
    mova          m8, [pw_5_y]
    mova          m9, [pw_16_y]
    pmovzxbw      m0, [r1]
    pmovzxbw      m1, [r1+r3]
    lea           r1, [r1+2*r3]
    pmovzxbw      m2, [r1]
    pmovzxbw      m3, [r1+r3]
    lea           r1, [r1+2*r3]
    pmovzxbw      m4, [r1]
    add           r1, r3
    mov          r4d, 8
.loop:
    pmovzxbw      m5, [r1]
    paddw         m6, m2, m3
    paddw         m7, m1, m4
    paddw         m0, m0, m5
    psllw         m6, 2
    psubw         m6, m7
    pmullw        m6, m8
    paddw         m0, m9
    paddw         m0, m6
    psraw         m0, 5

    pmovzxbw      m6, [r1+r3]
    paddw         m7, m3, m4
    paddw        m10, m2, m5
    paddw         m1, m1, m6
    psllw         m7, 2
    psubw         m7, m10
    pmullw        m7, m8
    paddw         m1, m9
    paddw         m1, m7
    psraw         m1, 5

    packuswb      m0, m0, m1
    vpermq        m0, m0, 0xD8
    vextracti128 xm7, m0, 1
    pavgb        xm0, [r2]
    pavgb        xm7, [r2+r3]
%ifidn %1, avg
    pavgb        xm0, [r0]
    pavgb        xm7, [r0+r3]
%endif
    movu        [r0], xm0
    movu     [r0+r3], xm7

    mova          m0, m2
    mova          m1, m3
    mova          m2, m4
    mova          m3, m5
    mova          m4, m6
    lea           r1, [r1+2*r3]
    lea           r2, [r2+2*r3]
    lea           r0, [r0+2*r3]
    dec          r4d
    jg         .loop
    RET
%endmacro

%macro HV2_ROW_AVX2 4 ; tmp_expr, dst_ym, t1, t2
    movu          %2, [%1]
    paddw         %2, [%1+10]
    movu          %3, [%1+2]
    paddw         %3, [%1+8]
    movu          %4, [%1+4]
    paddw         %4, [%1+6]
    psubw         %2, %3
    psraw         %2, 2
    psubw         %2, %3
    paddsw        %2, %4
    psraw         %2, 2
    paddw         %2, %4
    psraw         %2, 6
%endmacro

%macro QPEL16_HV2_LOWPASS_AVX2 1
cglobal %1_h264_qpel16_hv2_lowpass, 3,4,7 ; dst, tmp, dstStride
    mov          r3d, 8
.loop:
    HV2_ROW_AVX2  r1,    m0, m1, m2
    HV2_ROW_AVX2  r1+48, m3, m4, m5
    packuswb      m0, m0, m3
    vpermq        m0, m0, 0xD8
    STORE_2ROWS_AVX2 %1, r0, r2, xm6
    add           r1, 96
    lea           r0, [r0+2*r2]
    dec          r3d
    jg         .loop
    RET
%endmacro

%macro PIXELS16_L2_SHIFT5_AVX2 1
cglobal %1_pixels16_l2_shift5, 4,5,3 ; dst, src16, src8, dstStride
    mov          r4d, 8
.loop:
    movu          m0, [r1]
    movu          m1, [r1+48]
    psraw         m0, 5
    psraw         m1, 5
    packuswb      m0, m0, m1
    vpermq        m0, m0, 0xD8
    vextracti128 xm1, m0, 1
    pavgb        xm0, [r2]
    pavgb        xm1, [r2+16]
%ifidn %1, avg
    pavgb        xm0, [r0]
    pavgb        xm1, [r0+r3]
%endif
    movu        [r0], xm0
    movu     [r0+r3], xm1
    add           r1, 96
    add           r2, 32
    lea           r0, [r0+2*r3]
    dec          r4d
    jg         .loop
    RET
%endmacro

INIT_YMM avx2
QPEL16_H_LOWPASS_AVX2    put
QPEL16_H_LOWPASS_AVX2    avg
QPEL16_H_LOWPASS_L2_AVX2 put
QPEL16_H_LOWPASS_L2_AVX2 avg
QPEL16_V_LOWPASS_AVX2    put
QPEL16_V_LOWPASS_AVX2    avg
QPEL16_V_LOWPASS_L2_AVX2 put
QPEL16_V_LOWPASS_L2_AVX2 avg
QPEL16_HV2_LOWPASS_AVX2  put
QPEL16_HV2_LOWPASS_AVX2  avg
PIXELS16_L2_SHIFT5_AVX2  put
PIXELS16_L2_SHIFT5_AVX2  avg

; void ff_put_h264_qpel16_hv1_lowpass_avx2(int16_t *tmp, const uint8_t *src, ptrdiff_t srcStride)
; Computes 16x24 int16_t vertical intermediates (+16 rounded, stride 48 bytes/row)
; Pass 1: cols 0..15 (16 pixels in YMM); Pass 2: cols 16..23 (8 pixels in XMM)
cglobal put_h264_qpel16_hv1_lowpass, 3,6,11 ; tmp, src, srcStride
    lea           r3, [r1-2]
    sub           r3, r2
    sub           r3, r2            ; r3 = src - 2*srcStride - 2
    mov           r4, r0            ; save tmp
    mov           r1, r3            ; save base src for Pass 2
    mova          m8, [pw_5_y]
    mova          m9, [pw_16_y]

    ; Pass 1: 16 columns in YMM
    pmovzxbw      m0, [r3]
    pmovzxbw      m1, [r3+r2]
    lea           r3, [r3+2*r2]
    pmovzxbw      m2, [r3]
    pmovzxbw      m3, [r3+r2]
    lea           r3, [r3+2*r2]
    pmovzxbw      m4, [r3]
    add           r3, r2
    mov          r5d, 8
.loop_y:
    pmovzxbw      m5, [r3]
    paddw         m6, m2, m3
    paddw         m7, m1, m4
    paddw         m0, m0, m5
    psllw         m6, 2
    psubw         m6, m7
    pmullw        m6, m8
    paddw         m0, m9
    paddw         m0, m6
    movu        [r0], m0

    pmovzxbw      m6, [r3+r2]
    paddw         m7, m3, m4
    paddw        m10, m2, m5
    paddw         m1, m1, m6
    psllw         m7, 2
    psubw         m7, m10
    pmullw        m7, m8
    paddw         m1, m9
    paddw         m1, m7
    movu     [r0+48], m1

    mova          m0, m2
    mova          m1, m3
    mova          m2, m4
    mova          m3, m5
    mova          m4, m6
    lea           r3, [r3+2*r2]
    add           r0, 96
    dec          r5d
    jg       .loop_y

    ; Pass 2: columns 16..23 in XMM (exact same memory footprint as upstream 3rd pass)
    lea           r3, [r1+16]
    lea           r0, [r4+32]
    vpmovzxbw    xm0, [r3]
    vpmovzxbw    xm1, [r3+r2]
    lea           r3, [r3+2*r2]
    vpmovzxbw    xm2, [r3]
    vpmovzxbw    xm3, [r3+r2]
    lea           r3, [r3+2*r2]
    vpmovzxbw    xm4, [r3]
    add           r3, r2
    mov          r5d, 8
.loop_x:
    vpmovzxbw    xm5, [r3]
    vpaddw       xm6, xm2, xm3
    vpaddw       xm7, xm1, xm4
    vpaddw       xm0, xm0, xm5
    vpsllw       xm6, xm6, 2
    vpsubw       xm6, xm6, xm7
    vpmullw      xm6, xm6, xm8
    vpaddw       xm0, xm0, xm9
    vpaddw       xm0, xm0, xm6
    movu        [r0], xm0

    vpmovzxbw    xm6, [r3+r2]
    vpaddw       xm7, xm3, xm4
    vpaddw      xm10, xm2, xm5
    vpaddw       xm1, xm1, xm6
    vpsllw       xm7, xm7, 2
    vpsubw       xm7, xm7, xm10
    vpmullw      xm7, xm7, xm8
    vpaddw       xm1, xm1, xm9
    vpaddw       xm1, xm1, xm7
    movu     [r0+48], xm1

    vmovdqa      xm0, xm2
    vmovdqa      xm1, xm3
    vmovdqa      xm2, xm4
    vmovdqa      xm3, xm5
    vmovdqa      xm4, xm6
    lea           r3, [r3+2*r2]
    add           r0, 96
    dec          r5d
    jg       .loop_x
    RET

; Fused 8x8 vertical l2 in VEX XMM (eliminates temp[64] stack buffer & pixels8x8_l2 pass on mc01/mc03)
%macro QPEL8_V_LOWPASS_L2_AVX2 1
cglobal %1_h264_qpel8_v_lowpass_l2, 4,5,11 ; dst, src, src2, stride
    sub           r1, r3
    sub           r1, r3
    mova          m8, [pw_5_y]
    mova          m9, [pw_16_y]
    pmovzxbw      m0, [r1]
    pmovzxbw      m1, [r1+r3]
    lea           r1, [r1+2*r3]
    pmovzxbw      m2, [r1]
    pmovzxbw      m3, [r1+r3]
    lea           r1, [r1+2*r3]
    pmovzxbw      m4, [r1]
    add           r1, r3
    mov          r4d, 4
.loop:
    pmovzxbw      m5, [r1]
    paddw         m6, m2, m3
    paddw         m7, m1, m4
    paddw         m0, m0, m5
    psllw         m6, 2
    psubw         m6, m7
    pmullw        m6, m8
    paddw         m0, m9
    paddw         m0, m6
    psraw         m0, 5

    pmovzxbw      m6, [r1+r3]
    paddw         m7, m3, m4
    paddw        m10, m2, m5
    paddw         m1, m1, m6
    psllw         m7, 2
    psubw         m7, m10
    pmullw        m7, m8
    paddw         m1, m9
    paddw         m1, m7
    psraw         m1, 5

    packuswb      m0, m0, m1
    movq          m7, [r2]
    movhps        m7, [r2+r3]
    pavgb         m0, m7
%ifidn %1, avg
    movq          m7, [r0]
    movhps        m7, [r0+r3]
    pavgb         m0, m7
%endif
    movq        [r0], m0
    movhps   [r0+r3], m0

    mova          m0, m2
    mova          m1, m3
    mova          m2, m4
    mova          m3, m5
    mova          m4, m6
    lea           r1, [r1+2*r3]
    lea           r2, [r2+2*r3]
    lea           r0, [r0+2*r3]
    dec          r4d
    jg         .loop
    RET
%endmacro

INIT_XMM avx2
QPEL8_V_LOWPASS_L2_AVX2  put
QPEL8_V_LOWPASS_L2_AVX2  avg

%endif ; HAVE_AVX2_EXTERNAL
%endif
