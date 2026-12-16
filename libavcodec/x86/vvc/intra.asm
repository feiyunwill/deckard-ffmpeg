;******************************************************************************
;* SIMD-optimized VVC intra prediction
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

%if ARCH_X86_64
%if HAVE_AVX2_EXTERNAL

SECTION_RODATA 32

; (w - 1 - x) is a suffix of pw_desc, (x + 1) a prefix of pw_asc. The tail keeps
; the w = 4 group, which is read eight words wide, inside the table.
pw_desc: dw 63, 62, 61, 60, 59, 58, 57, 56, 55, 54, 53, 52, 51, 50, 49, 48
         dw 47, 46, 45, 44, 43, 42, 41, 40, 39, 38, 37, 36, 35, 34, 33, 32
         dw 31, 30, 29, 28, 27, 26, 25, 24, 23, 22, 21, 20, 19, 18, 17, 16
         dw 15, 14, 13, 12, 11, 10,  9,  8,  7,  6,  5,  4,  3,  2,  1,  0
         dw  0,  0,  0,  0,  0,  0,  0,  0
pw_asc:  dw  1,  2,  3,  4,  5,  6,  7,  8,  9, 10, 11, 12, 13, 14, 15, 16
         dw 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32
         dw 33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 43, 44, 45, 46, 47, 48
         dw 49, 50, 51, 52, 53, 54, 55, 56, 57, 58, 59, 60, 61, 62, 63, 64

pw_hrsw_scale: dw 16384, 8192, 4096, 2048, 1024, 512, 256, 128

cextern pw_255

SECTION .text

;-----------------------------------------------------------------------------
; void ff_vvc_pred_planar_w<w>_8_avx2(uint8_t *src, const uint8_t *top,
;                                     const uint8_t *left, int w, int h,
;                                     ptrdiff_t stride)
;-----------------------------------------------------------------------------

; src[y*stride + x] = (A << logw) + (B << logh) + w*h >> (logw + logh + 1)
;   A = (h-1-y)*top[x] + (y+1)*left[h]
;   B = (w-1-x)*left[y] + (x+1)*top[w]
;
; Factoring 2^min(logw,logh) out of the numerator and hoisting sa, sb, and the
; constant (x+1)*top[w]<<sb into the running accumulator:
;   acc(0)   = (((h-1)*top[x] + left[h]) << sa) + (((x+1)*top[w]) << sb)
;   step     = (left[h] - top[x]) << sa
;   desc     = (w - 1 - x) << sb
;   pred(y)  = pmulhrsw(acc(y) + left[y] * desc, 1 << (14 - sc))
; All intermediates fit in signed 16-bit (max sum = 510 * 64 = 32640 <= 32767),
; eliminating all 3 variable XMM shifts and the rounding add from the inner loop.

; %1 = acc(0), %2 = step<<sa, %3 = desc<<sb, %4 = first col, %5 = width,
; %6 = xm_sa, %7 = xm_sb. Clobbers m6, m7.
%macro PLANAR_INIT 7
    vpbroadcastb    m6, [topq + %5]
    pand            m6, m5                      ; top[w]
    pmullw          m6, [pw_asc + (%4) * 2]     ; (x+1)*top[w]
    psllw           m6, %7                      ; ((x+1)*top[w]) << sb

    vpbroadcastb    %1, [leftq + hq]
    pand            %1, m5                      ; left[h]
    pmovzxbw        m7, [topq + %4]             ; top[x]
    psubw           %2, %1, m7                  ; left[h] - top[x]
    psllw           %2, %6                      ; step << sa

    lea           tmpd, [hq - 1]
    movd           xm3, tmpd
    vpbroadcastw    m3, xm3
    pmullw          m7, m3                      ; (h-1)*top[x]
    paddw           %1, m7                      ; A(0)
    psllw           %1, %6                      ; A(0) << sa
    paddw           %1, m6                      ; acc(0) = (A(0)<<sa) + ((x+1)*top[w]<<sb)

    movu            %3, [pw_desc + (64 - %5 + %4) * 2]
    psllw           %3, %7                      ; (w - 1 - x) << sb
%endmacro

; 2-row unrolled group for widths <= 16 (w = 4, 8, 16), with h == 1 ISP path.
%macro PLANAR_GROUP 2 ; width, first_col
    PLANAR_INIT     m0, m1, m2, %2, %1, xm8, xm9
    lea           srcq, [baseq + %2]
    xor             yd, yd
    cmp             hd, 1
    je %%row1
%%loop:
    vpbroadcastb    m3, [leftq + yq]
    vpbroadcastb    m6, [leftq + yq + 1]
    pand            m3, m5
    pand            m6, m5
    pmullw          m7, m3, m2
    paddw           m7, m0
    paddw           m0, m1
    pmulhrsw        m7, m4
    pmullw          m6, m2
    paddw           m6, m0
    paddw           m0, m1
    pmulhrsw        m6, m4
    packuswb        m7, m6
%if %1 == 4
    movd          [srcq], xm7
    pextrd [srcq+strideq], xm7, 2
%elif %1 == 8
    movq          [srcq], xm7
    movhps [srcq+strideq], xm7
%else
    vpermq          m7, m7, q3120
    movu          [srcq], xm7
    vextracti128 [srcq+strideq], m7, 1
%endif
    lea           srcq, [srcq + strideq * 2]
    add             yd, 2
    cmp             yd, hd
    jl %%loop
    jmp %%done
%%row1:
    vpbroadcastb    m3, [leftq]
    pand            m3, m5
    pmullw          m7, m3, m2
    paddw           m7, m0
    pmulhrsw        m7, m4
    packuswb        m7, m7
%if %1 == 4
    movd          [srcq], xm7
%elif %1 == 8
    movq          [srcq], xm7
%else
    vpermq          m7, m7, q3120
    movu          [srcq], xm7
%endif
%%done:
%endmacro

; Two adjacent groups of 16 columns (32 cols/pass) for w = 32, 64.
%macro PLANAR_GROUP2 2 ; width, first_col
    PLANAR_INIT     m0,  m1,  m2,  %2,      %1, xm8, xm9
    PLANAR_INIT     m10, m11, m12, %2 + 16, %1, xm8, xm9
    lea           srcq, [baseq + %2]
    xor             yd, yd
%%loop:
    vpbroadcastb    m3, [leftq + yq]
    pand            m3, m5
    pmullw          m7, m3, m2
    pmullw          m6, m3, m12
    paddw           m7, m0
    paddw           m6, m10
    pmulhrsw        m7, m4
    pmulhrsw        m6, m4
    packuswb        m7, m6
    vpermq          m7, m7, q3120
    movu        [srcq], m7
    paddw           m0, m1
    paddw          m10, m11
    add           srcq, strideq
    inc             yd
    cmp             yd, hd
    jl %%loop
%endmacro

; %1 = width, %2 = log2(width)
%macro PRED_PLANAR 2
cglobal vvc_pred_planar_w%1_8, 6, 11, 10 + 3 * (%1 > 16), src, top, left, w, h, stride, base, y, tmp, sha, shb
    movsxdifnidn    hq, hd
    bsr           tmpd, hd                      ; logh
    mov          shad, %2
    sub          shad, tmpd                     ; logw - logh
    mov          shbd, tmpd
    sub          shbd, %2                       ; logh - logw
    xor           tmpd, tmpd
    test         shad, shad
    cmovs        shad, tmpd
    test         shbd, shbd
    cmovs        shbd, tmpd
    movd           xm8, shad
    movd           xm9, shbd
    mov           tmpd, %1
    cmp           tmpd, hd
    cmovl         tmpd, hd                      ; max(w,h) = 1 << sc
    bsr           tmpd, tmpd                    ; sc
    lea          baseq, [pw_hrsw_scale]
    vpbroadcastw    m4, [baseq + tmpq * 2]      ; 1 << (14 - sc)
    mova            m5, [pw_255]
    mov          baseq, srcq
%if %1 <= 16
    PLANAR_GROUP %1, 0
%else
%assign %%c 0
%rep %1 / 32
    PLANAR_GROUP2 %1, %%c
%assign %%c %%c + 32
%endrep
%endif
    RET
%endmacro

INIT_XMM avx2
PRED_PLANAR  4, 2
PRED_PLANAR  8, 3
INIT_YMM avx2
PRED_PLANAR 16, 4
PRED_PLANAR 32, 5
PRED_PLANAR 64, 6

%endif ; HAVE_AVX2_EXTERNAL
%endif ; ARCH_X86_64
