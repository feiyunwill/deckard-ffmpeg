; /*
; * Provide AVX2 luma dmvr functions for VVC decoding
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

SECTION_RODATA 32

shift_12    times 2 dw 1 << (15 - (12 - 10))
shift3_8    times 2 dw 1 << (15 - (8 - 6))      ; 8192: pmulhrsw(x, 8192) = (x + 2) >> 2
shift3_12x2 times 2 dw 1 << (15 - (12 - 6) + 1) ; 1024: pmulhrsw(x >> 1, 1024) = ((x >> 1) + 16) >> 5
pw_16       times 2 dw 16

%if ARCH_X86_64

%if HAVE_AVX2_EXTERNAL

SECTION .text

%define pstride (bd / 10 + 1)

; LOAD(dst, src)
%macro LOAD_W16 2
%if bd == 8
    pmovzxbw               %1, %2
%else
    movu                   %1, %2
%endif
%endmacro

%macro SHIFT_W16 2
%if bd == 8
    psllw                  %1, (10 - bd)
%elif bd == 10
    ; nothing
%else
    pmulhrsw               %1, %2
%endif
%endmacro

%macro SAVE_W16 2
    movu                   %1, %2
%endmacro

; Pack 4 rows x 4 pixels (16 pixels total) into 1 YMM: [row0 | row1 || row2 | row3] (10/12-bit)
%macro LOAD_4xW4_16 5 ; dst_num, tmp_xmm, base, s, s3
    movq                xm%1, [%3]
    movhps              xm%1, [%3 + %4]
    movq                 %2, [%3 + 2 * %4]
    movhps               %2, [%3 + %5]
    vinserti128          m%1, m%1, %2, 1
%endmacro

; Pack 4 rows x 4 bytes (16 bytes total) into 1 XMM: [row0 | row1 | row2 | row3] (8-bit)
%macro LOAD_4xW4_8 4 ; dst_xmm, base, s, s3
    movd                  %1, [%2]
    pinsrd                %1, [%2 + %3], 1
    pinsrd                %1, [%2 + 2 * %3], 2
    pinsrd                %1, [%2 + %4], 3
%endmacro

; Store 4 rows x 4 pixels (int16) from 1 YMM ([row0 | row1 || row2 | row3])
%macro SAVE_4xW4 5 ; dst, ds, ds3, src_num, tmp_xmm
    vextracti128         %5, m%4, 1
    movq         [%1],       xm%4
    movhps       [%1 + %2],  xm%4
    movq         [%1 + 2*%2], %5
    movhps       [%1 + %3],   %5
%endmacro

; NEXT_4_LINES(is_h)
%macro NEXT_4_LINES 1
    lea                 dstq, [dstq + dsq*4]
    lea                 srcq, [srcq + ssq*4]
%if %1
    lea                src1q, [srcq + pstride]
%endif
%endmacro

; LOAD_STRIDES
%macro LOAD_STRIDES 0
    mov                  dsq, MAX_PB_SIZE * 2
    lea                 ss3q, [ssq*3]
    lea                 ds3q, [dsq*3]
%endmacro

; DMVR_4xW16(dst, dst_stride, dst_stride3, src, src_stride, src_stride3)
%macro DMVR_4xW16 6
    LOAD_W16               m0, [%4]
    LOAD_W16               m1, [%4 + %5]
    LOAD_W16               m2, [%4 + 2 * %5]
    LOAD_W16               m3, [%4 + %6]

    SHIFT_W16              m0, m4
    SHIFT_W16              m1, m4
    SHIFT_W16              m2, m4
    SHIFT_W16              m3, m4

    SAVE_W16    [%1]         , m0
    SAVE_W16    [%1 + %2]    , m1
    SAVE_W16    [%1 + 2 * %2], m2
    SAVE_W16    [%1 + %3]    , m3
%endmacro

; buf += -stride * h + off
; OFFSET_TO_W4(buf, stride, off)
%macro OFFSET_TO_W4 3
    mov                    id, hd
    imul                   iq, %2
    sub                    %1, iq
    lea                    %1, [%1 + %3]
%endmacro

%macro OFFSET_TO_W4 0
    OFFSET_TO_W4         srcq, ssq, 16 * (bd / 10 + 1)
    OFFSET_TO_W4         dstq, dsq, 16 * 2
%endmacro

; void ff_vvc_dmvr_%1_avx2(int16_t *dst, const uint8_t *src, ptrdiff_t src_stride,
;     int height, intptr_t mx, intptr_t my, int width);
%macro DMVR_AVX2 1
cglobal vvc_dmvr_%1, 4, 9, 5, dst, src, ss, h, ds, ds3, w, ss3, i
%define bd %1

    LOAD_STRIDES

%if %1 > 10
    vpbroadcastd          m4, [shift_%1]
%endif

    mov                   wd, wm
    mov                   id, hd
.w16:
    sub                   id, 4
    jl              .w16_end
    DMVR_4xW16          dstq, dsq, ds3q, srcq, ssq, ss3q
    NEXT_4_LINES           0
    jmp                 .w16
.w16_end:

    sub                   wd, 16
    jl               .w4_end

    OFFSET_TO_W4
.w4:
    sub                   hd, 4
    jl               .w4_end
    DMVR_4xW16          dstq, dsq, ds3q, srcq, ssq, ss3q
    NEXT_4_LINES           0
    jmp                 .w4
.w4_end:

    RET
%endmacro

; Load bilinear weight coefficients:
;   - bd == 8:  m<r1> = packed int8 pairs [16 - w, w] for pmaddubsw, m<r2> = 8192 for pmulhrsw
;   - bd == 10: m<r1> = w << 11 for algebraic single-mul: a + pmulhrsw(b - a, w << 11)
;   - bd == 12: m<r1> = w, m<r2> = 16 - w, m<r3> = 1024 for 5-op parallel pmullw + pmulhrsw
%macro LOAD_W_COEFF 5 ; r1, r2, r3, src_mem, bit_depth
    movd                xm%1, %4
%if %5 == 8
    vpbroadcastw         m%1, xm%1
    vpbroadcastd         m%2, [pw_16]
    psubw                m%2, m%1                ; 16 - w (low byte)
    psllw                m%1, 8                  ; w << 8 (high byte)
    por                  m%1, m%2                ; bytes [16 - w, w]
    vpbroadcastd         m%2, [shift3_8]         ; 8192
%elif %5 == 10
    psllw               xm%1, 11
    vpbroadcastw         m%1, xm%1
%else ; bd == 12
    vpbroadcastw         m%1, xm%1               ; w
    vpbroadcastd         m%2, [pw_16]
    psubw                m%2, m%1                ; 16 - w
    vpbroadcastd         m%3, [shift3_12x2]      ; 1024
%endif
%endmacro

; 10-bit algebraic single-mul bilinear (3 uops, 1 mul vs upstream's 4 uops, 3 muls)
; 12-bit parallel 5-op bilinear (optimal 12c latency & 5 uops on Skylake/Granite Rapids/Zen 5)
%macro BILINEAR_16 6 ; dst/a, b, w_reg, c0_reg, shift_reg, tmp
%if bd == 10
    psubw                  %6, %2, %1
    pmulhrsw               %6, %3
    paddw                  %1, %6
%else ; bd == 12
    pmullw                 %1, %4
    pmullw                 %6, %2, %3
    paddw                  %1, %6
    psrlw                  %1, 1
    pmulhrsw               %1, %5
%endif
%endmacro

%macro BILINEAR_10 4 ; dst/a, b, w11_reg, tmp
    psubw                  %4, %2, %1
    pmulhrsw               %4, %3
    paddw                  %1, %4
%endmacro

; 8-bit 2-row pmaddubsw + pmulhrsw horizontal bilinear (2 muls/row, zero pmovzxbw!)
%macro DMVR_H8_2xW16 9 ; dst, doff0, doff1, src0, src1, soff0, soff1, w_reg, shift_reg
    movu                 xm0, [%4 + %6]
    vinserti128           m0, [%4 + %7], 1       ; [row0_a | row1_a]
    movu                 xm1, [%5 + %6]
    vinserti128           m1, [%5 + %7], 1       ; [row0_b | row1_b]
    punpcklbw             m2, m0, m1             ; [r0[0..7] pairs | r1[0..7] pairs]
    punpckhbw             m0, m0, m1             ; [r0[8..15] pairs | r1[8..15] pairs]
    pmaddubsw             m2, %8
    pmaddubsw             m0, %8
    pmulhrsw              m2, %9
    pmulhrsw              m0, %9
    movu       [%1 + %2],      xm2
    movu       [%1 + %2 + 16], xm0
    vextracti128 [%1 + %3],      m2, 1
    vextracti128 [%1 + %3 + 16], m0, 1
%endmacro

; DMVR_H_1xW16(dst, src0, src1, offset, tmp) (10/12-bit)
%macro DMVR_H_1xW16 5
    movu                   %1, [%2 + %4]
    movu                   %5, [%3 + %4]
    BILINEAR_16            %1, %5, m8, m9, m10, %5
%endmacro

; DMVR_H_4xW16(dst, dst_stride, dst_stride3, src, src_stride, src_stride3, src1)
%macro DMVR_H_4xW16 7
%if bd == 8
    DMVR_H8_2xW16         %1, 0, %2, %4, %7, 0, %5, m8, m9
    DMVR_H8_2xW16         %1, 2 * %2, %3, %4, %7, 2 * %5, %6, m8, m9
%else
    DMVR_H_1xW16           m0, %4, %7,      0, m4
    DMVR_H_1xW16           m1, %4, %7,     %5, m5
    DMVR_H_1xW16           m2, %4, %7, 2 * %5, m6
    DMVR_H_1xW16           m3, %4, %7,     %6, m7

    SAVE_W16    [%1]         , m0
    SAVE_W16    [%1 + %2]    , m1
    SAVE_W16    [%1 + 2 * %2], m2
    SAVE_W16    [%1 + %3]    , m3
%endif
%endmacro

; void ff_vvc_dmvr_h_%1_avx2(int16_t *dst, const uint8_t *src, ptrdiff_t src_stride,
;     int height, intptr_t mx, intptr_t my, int width);
%macro DMVR_H_AVX2 1
cglobal vvc_dmvr_h_%1, 4, 10, 9 + (%1 == 8) + 2*(%1 == 12), dst, src, ss, h, ds, ds3, w, ss3, src1, i
%define bd %1

    LOAD_W_COEFF           8, 9, 10, dsm, %1

    LOAD_STRIDES
    lea                src1q, [srcq + pstride]

    mov                   wd, wm
    mov                   id, hd
.w16:
    sub                   id, 4
    jl              .w16_end
    DMVR_H_4xW16        dstq, dsq, ds3q, srcq, ssq, ss3q, src1q
    NEXT_4_LINES           1
    jmp                 .w16
.w16_end:

    sub                   wd, 16
    jl               .w4_end

    OFFSET_TO_W4
    lea                src1q, [srcq + pstride]
.w4:
    sub                   hd, 4
    jl               .w4_end
%if bd == 8
    LOAD_4xW4_8          xm0, srcq,  ssq, ss3q
    LOAD_4xW4_8          xm1, src1q, ssq, ss3q
    punpcklbw            xm2, xm0, xm1
    punpckhbw            xm0, xm0, xm1
    vinserti128           m2, m2, xm0, 1
    pmaddubsw             m2, m8
    pmulhrsw              m2, m9
    SAVE_4xW4           dstq, dsq, ds3q, 2, xm0
%elif bd == 10
    LOAD_4xW4_16           0, xm1, srcq,  ssq, ss3q
    LOAD_4xW4_16           2, xm3, src1q, ssq, ss3q
    BILINEAR_16           m0, m2, m8, m9, m10, m2
    SAVE_4xW4           dstq, dsq, ds3q, 0, xm1
%else
    DMVR_H_4xW16        dstq, dsq, ds3q, srcq, ssq, ss3q, src1q
%endif
    NEXT_4_LINES           1
    jmp                 .w4
.w4_end:

    RET
%endmacro

; 8-bit 1-row V bilinear into 1 YMM + single 32-byte store (2 muls, 1 store, zero pmovzxbw!)
%macro DMVR_V8_1xW16 4 ; dst_mem, r_top_xmm, r_bot_xmm, tmp_num
    punpcklbw            xm5, %2, %3
    punpckhbw           xm%4, %2, %3
    vinserti128           m5, m5, xm%4, 1
    pmaddubsw             m5, m9
    pmulhrsw              m5, m10
    movu                  %1, m5
%endmacro

; DMVR_V_4xW16(dst, dst_stride, dst_stride3, src, src_stride, src_stride3)
%macro DMVR_V_4xW16 6
%if bd == 8
    movu                 xm1, [%4 + %5]
    movu                 xm2, [%4 + 2 * %5]
    movu                 xm3, [%4 + %6]
    movu                 xm4, [%4 + 4 * %5]

    DMVR_V8_1xW16 [%1],           xm0, xm1, 6
    DMVR_V8_1xW16 [%1 + %2],      xm1, xm2, 7
    DMVR_V8_1xW16 [%1 + 2 * %2],  xm2, xm3, 6
    DMVR_V8_1xW16 [%1 + %3],      xm3, xm4, 7

    movaps               xm0, xm4
%else
    movu                  m1, [%4 + %5]
    movu                  m2, [%4 + 2 * %5]
    movu                  m3, [%4 + %6]
    movu                  m4, [%4 + 4 * %5]

    BILINEAR_16           m0, m1, m9, m10, m11, m5
    BILINEAR_16           m1, m2, m9, m10, m11, m6
    BILINEAR_16           m2, m3, m9, m10, m11, m7
    BILINEAR_16           m3, m4, m9, m10, m11, m8

    SAVE_W16    [%1]         , m0
    SAVE_W16    [%1 + %2]    , m1
    SAVE_W16    [%1 + 2 * %2], m2
    SAVE_W16    [%1 + %3]    , m3

    movaps                 m0, m4
%endif
%endmacro

; void ff_vvc_dmvr_v_%1_avx2(int16_t *dst, const uint8_t *src, ptrdiff_t src_stride,
;     int height, intptr_t mx, intptr_t my, int width);
%macro DMVR_V_AVX2 1
cglobal vvc_dmvr_v_%1, 4, 9, 10 + (%1 == 8) + 2*(%1 == 12), dst, src, ss, h, ds, ds3, w, ss3, i
%define bd %1

    LOAD_W_COEFF           9, 10, 11, ds3m, %1

    LOAD_STRIDES

    mov                   wd, wm
    mov                   id, hd
%if bd == 8
    movu                 xm0, [srcq]
%else
    movu                  m0, [srcq]
%endif
.w16:
    sub                   id, 4
    jl              .w16_end
    DMVR_V_4xW16        dstq, dsq, ds3q, srcq, ssq, ss3q
    NEXT_4_LINES           0
    jmp                 .w16
.w16_end:

    sub                   wd, 16
    jl               .w4_end

    OFFSET_TO_W4
%if bd == 8
    pinsrd               xm0, [srcq], 3          ; xm0[12..15] = r0
.w4:
    sub                   hd, 4
    jl               .w4_end
    movd                 xm1, [srcq + ssq]
    pinsrd               xm1, [srcq + 2*ssq], 1
    pinsrd               xm1, [srcq + ss3q],  2
    pinsrd               xm1, [srcq + 4*ssq], 3  ; xm1 = [r1, r2, r3, r4]
    vpalignr             xm2, xm1, xm0, 12       ; xm2 = [r0, r1, r2, r3]
    punpcklbw            xm3, xm2, xm1
    punpckhbw            xm4, xm2, xm1
    vinserti128           m3, m3, xm4, 1
    pmaddubsw             m3, m9
    pmulhrsw              m3, m10
    SAVE_4xW4           dstq, dsq, ds3q, 3, xm4
    movaps               xm0, xm1                ; xm0[12..15] = r4 for next iter
    NEXT_4_LINES           0
    jmp                 .w4
%else
    movq                 xm0, [srcq]
.w4:
    sub                   hd, 4
    jl               .w4_end
    movq                 xm1, [srcq + ssq]
    movhps               xm1, [srcq + 2*ssq]     ; [r1, r2]
    movq                 xm2, [srcq + ss3q]
    movhps               xm2, [srcq + 4*ssq]     ; [r3, r4]
    vinserti128           m3, m1, xm2, 1         ; [r1, r2 | r3, r4]
    punpcklqdq           xm0, xm0, xm1           ; [r0, r1]
    vpalignr             xm4, xm2, xm1, 8        ; [r2, r3]
    vinserti128           m0, m0, xm4, 1         ; [r0, r1 | r2, r3]
    BILINEAR_16           m0, m3, m9, m10, m11, m5
    SAVE_4xW4           dstq, dsq, ds3q, 0, xm5
    psrldq               xm0, xm2, 8             ; next xm0 = [r4, 0]
    NEXT_4_LINES           0
    jmp                 .w4
%endif
.w4_end:

    RET
%endmacro

; 1-row H bilinear into m<dst_num> (16 pixels): uses m10 (wx), m11 (8192 or c0), m12 (1024 if 12b)
%macro DMVR_HV_H_1xW16 5 ; dst_num, src0, src1, offset, tmp_num
%if bd == 8
    movu                xm%1, [%2 + %4]
    movu                xm%5, [%3 + %4]
    punpckhbw           xm%5, xm%1, xm%5         ; pixels 8..15 pairs
    punpcklbw           xm%1, xm%1, [%3 + %4]    ; pixels 0..7 pairs
    vinserti128          m%1, m%1, xm%5, 1
    pmaddubsw            m%1, m10
    pmulhrsw             m%1, m11
%else
    movu                 m%1, [%2 + %4]
    movu                 m%5, [%3 + %4]
    BILINEAR_16          m%1, m%5, m10, m11, m12, m%5
%endif
%endmacro

; DMVR_HV_4xW16(dst, dst_stride, dst_stride3, src, src_stride, src_stride3, src1)
%macro DMVR_HV_4xW16 7
    DMVR_HV_H_1xW16        1, %4, %7,     %5, 5
    DMVR_HV_H_1xW16        2, %4, %7, 2 * %5, 6
    DMVR_HV_H_1xW16        3, %4, %7,     %6, 7
    DMVR_HV_H_1xW16        4, %4, %7, 4 * %5, 8

    BILINEAR_10            m0, m1, m9, m5
    BILINEAR_10            m1, m2, m9, m6
    BILINEAR_10            m2, m3, m9, m7
    BILINEAR_10            m3, m4, m9, m8

    SAVE_W16    [%1]         , m0
    SAVE_W16    [%1 + %2]    , m1
    SAVE_W16    [%1 + 2 * %2], m2
    SAVE_W16    [%1 + %3]    , m3

    movaps                 m0, m4
%endmacro

; void ff_vvc_dmvr_hv_%1_avx2(int16_t *dst, const uint8_t *src, ptrdiff_t src_stride,
;     int height, intptr_t mx, intptr_t my, int width);
%macro DMVR_HV_AVX2 1
cglobal vvc_dmvr_hv_%1, 7, 10, 11 + (%1 == 8) + 2*(%1 == 12), dst, src, ss, h, ds, ds3, w, ss3, src1, i
%define bd %1

    LOAD_W_COEFF          10, 11, 12, dsm, %1
    LOAD_W_COEFF           9,  9,  9, ds3m, 10

    LOAD_STRIDES
    lea                src1q, [srcq + pstride]

    mov                   id, hd
    DMVR_HV_H_1xW16        0, srcq, src1q, 0, 5
.w16:
    sub                   id, 4
    jl              .w16_end
    DMVR_HV_4xW16       dstq, dsq, ds3q, srcq, ssq, ss3q, src1q
    NEXT_4_LINES           1
    jmp                 .w16
.w16_end:

    sub                   wd, 16
    jl               .w4_end

    OFFSET_TO_W4
    lea                src1q, [srcq + pstride]

%if bd == 8
    movd                 xm0, [srcq]
    movd                 xm5, [src1q]
    punpcklbw            xm0, xm5
    pmaddubsw            xm0, xm10
    pmulhrsw             xm0, xm11
    add                 srcq, ssq
    lea                src1q, [srcq + pstride]
.w4:
    sub                   hd, 4
    jl               .w4_end
    LOAD_4xW4_8          xm1, srcq,  ssq, ss3q
    LOAD_4xW4_8          xm3, src1q, ssq, ss3q
    punpcklbw            xm2, xm1, xm3
    punpckhbw            xm1, xm1, xm3
    vinserti128           m1, m2, xm1, 1
    pmaddubsw             m1, m10
    pmulhrsw              m1, m11                ; m1 = [h1, h2 | h3, h4]
    vextracti128         xm4, m1, 1              ; [h3, h4]
    punpcklqdq           xm2, xm0, xm1           ; [h0, h1]
    vpalignr             xm3, xm4, xm1, 8        ; [h2, h3]
    vinserti128           m2, m2, xm3, 1         ; [h0, h1 | h2, h3]
    BILINEAR_10           m2, m1, m9, m5
    SAVE_4xW4           dstq, dsq, ds3q, 2, xm5
    psrldq               xm0, xm4, 8             ; next xm0 = [h4, 0]
    NEXT_4_LINES           1
    jmp                 .w4
%else
    movq                 xm0, [srcq]
    movq                 xm5, [src1q]
    BILINEAR_16          xm0, xm5, xm10, xm11, xm12, xm5
    add                 srcq, ssq
    lea                src1q, [srcq + pstride]
.w4:
    sub                   hd, 4
    jl               .w4_end
    LOAD_4xW4_16           1, xm2, srcq,  ssq, ss3q
    LOAD_4xW4_16           3, xm4, src1q, ssq, ss3q
    BILINEAR_16           m1, m3, m10, m11, m12, m3 ; m1 = [h1, h2 | h3, h4]
    vextracti128         xm4, m1, 1              ; [h3, h4]
    punpcklqdq           xm2, xm0, xm1           ; [h0, h1]
    vpalignr             xm3, xm4, xm1, 8        ; [h2, h3]
    vinserti128           m2, m2, xm3, 1         ; [h0, h1 | h2, h3]
    BILINEAR_10           m2, m1, m9, m5
    SAVE_4xW4           dstq, dsq, ds3q, 2, xm5
    psrldq               xm0, xm4, 8             ; next xm0 = [h4, 0]
    NEXT_4_LINES           1
    jmp                 .w4
%endif
.w4_end:

    RET
%endmacro

%macro VVC_DMVR_AVX2 1
    DMVR_AVX2    %1
    DMVR_H_AVX2  %1
    DMVR_V_AVX2  %1
    DMVR_HV_AVX2 %1
%endmacro

INIT_YMM avx2

VVC_DMVR_AVX2 8
VVC_DMVR_AVX2 10
VVC_DMVR_AVX2 12

%endif ; HAVE_AVX2_EXTERNAL

%endif ; ARCH_X86_64
