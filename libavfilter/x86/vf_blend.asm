;*****************************************************************************
;* x86-optimized functions for blend filter
;*
;* Copyright (C) 2015 Paul B Mahol
;* Copyright (C) 2018 Henrik Gramner
;* Copyright (C) 2018 Jokyo Images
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

SECTION_RODATA

ps_255: times 4 dd 255.0
pd_32768 : times 4 dd 32768
pd_65535 : times 4 dd 65535
pw_1:     times 8 dw 1
pw_128:   times 8 dw 128
pw_255:   times 8 dw 255
pw_257:   times 8 dw 257
pw_32768: times 8 dw 32768
pb_127:   times 16 db 127
pb_128:   times 16 db 128
pb_255:   times 16 db 255

SECTION .text

%macro BLEND_INIT 2-3 0
%if ARCH_X86_64
cglobal blend_%1, 6, 9, %2, top, top_linesize, bottom, bottom_linesize, dst, dst_linesize, width, end, x
    mov    widthd, dword widthm
    %if %3; is 16 bit
        add    widthq, widthq ; doesn't compile on x86_32
    %endif
%else
cglobal blend_%1, 5, 7, %2, top, top_linesize, bottom, bottom_linesize, dst, end, x
%define dst_linesizeq r5mp
%define widthq r6mp
%endif
    mov      endd, dword r7m
    add      topq, widthq
    add   bottomq, widthq
    add      dstq, widthq
    neg    widthq
%endmacro

%macro BLEND_END 0
    add          topq, top_linesizeq
    add       bottomq, bottom_linesizeq
    add          dstq, dst_linesizeq
    sub          endd, 1
    jg .nextrow
RET
%endmacro

%macro BLEND_SIMPLE 2-3 0
BLEND_INIT %1, 4, %3
    test widthd, mmsize
    jnz .odd_row
.nextrow:
    mov        xq, widthq
ALIGN 32
    .loop2:
        movu            m0, [topq + xq]
        movu            m2, [topq + xq + mmsize]
%if cpuflag(avx)
        p%2             m0, [bottomq + xq]
        p%2             m2, [bottomq + xq + mmsize]
%else
        movu            m1, [bottomq + xq]
        movu            m3, [bottomq + xq + mmsize]
        p%2             m0, m1
        p%2             m2, m3
%endif
        movu   [dstq + xq], m0
        movu   [dstq + xq + mmsize], m2
        add             xq, 2 * mmsize
    jl .loop2
BLEND_END
.odd_row:
    mov        xq, widthq
    .odd_loop:
        movu            m0, [topq + xq]
        movu            m1, [bottomq + xq]
        p%2             m0, m1
        movu   [dstq + xq], m0
        add             xq, mmsize
    jl .odd_loop
    add          topq, top_linesizeq
    add       bottomq, bottom_linesizeq
    add          dstq, dst_linesizeq
    sub          endd, 1
    jg .odd_row
RET
%endmacro

; %1 name , %2 src (b or w), %3 inter (w or d), %4 (1 if 16bit, not set if 8 bit)
; clip(a - b + MID, 0, MAX) == psubs(a ^ MID, b ^ MID) ^ MID (native width, 0 shuffles, 2x unrolled)
%macro GRAINEXTRACT 3-4 0
BLEND_INIT %1, 6, %4
%if %4 ; 16 bit
    VBROADCASTI128 m5, [pw_32768]
%else
    VBROADCASTI128 m5, [pb_128]
%endif
    test widthd, mmsize
    jnz .odd_row
.nextrow:
    mov        xq, widthq
ALIGN 32
    .loop2:
%if cpuflag(avx)
        pxor           m0, m5, [topq + xq]
        pxor           m1, m5, [bottomq + xq]
        pxor           m2, m5, [topq + xq + mmsize]
        pxor           m3, m5, [bottomq + xq + mmsize]
%else
        movu           m0, [topq + xq]
        movu           m1, [bottomq + xq]
        movu           m2, [topq + xq + mmsize]
        movu           m3, [bottomq + xq + mmsize]
        pxor           m0, m5
        pxor           m1, m5
        pxor           m2, m5
        pxor           m3, m5
%endif
        psubs%2        m0, m1
        psubs%2        m2, m3
        pxor           m0, m5
        pxor           m2, m5
        movu  [dstq + xq], m0
        movu  [dstq + xq + mmsize], m2
        add            xq, 2 * mmsize
    jl .loop2
BLEND_END
.odd_row:
    mov        xq, widthq
    .odd_loop:
        movu           m0, [topq + xq]
        movu           m1, [bottomq + xq]
        pxor           m0, m5
        pxor           m1, m5
        psubs%2        m0, m1
        pxor           m0, m5
        movu  [dstq + xq], m0
        add            xq, mmsize
    jl .odd_loop
    add          topq, top_linesizeq
    add       bottomq, bottom_linesizeq
    add          dstq, dst_linesizeq
    sub          endd, 1
    jg .odd_row
RET
%endmacro

; Native-width zero-shuffle multiply: floor(a*b/255) == ((a*b + 1) * 257) >> 16
%macro MULTIPLY_BYTES 6 ; a, b, t0, t1, pw_255, pw_1, (pw_257 in m6)
    pand            %3, %1, %5           ; a_even
    pand            %4, %2, %5           ; b_even
    psrlw           %1, 8                ; a_odd
    psrlw           %2, 8                ; b_odd
    pmullw          %3, %4
    pmullw          %1, %2
    paddw           %3, %6
    paddw           %1, %6
    pmulhuw         %3, m6
    pmulhuw         %1, m6
    psllw           %1, 8
    por             %1, %3
%endmacro

%macro BLEND_MULTIPLY 0
BLEND_INIT multiply, 7
    VBROADCASTI128 m4, [pw_255]
    VBROADCASTI128 m5, [pw_1]
    VBROADCASTI128 m6, [pw_257]
.nextrow:
    mov        xq, widthq

    .loop:
        movu            m0, [topq + xq]
        movu            m1, [bottomq + xq]
        MULTIPLY_BYTES  m0, m1, m2, m3, m4, m5
        movu   [dstq + xq], m0
        add             xq, mmsize
    jl .loop
BLEND_END
%endmacro

%macro BLEND_SCREEN 0
BLEND_INIT screen, 8
    VBROADCASTI128 m4, [pw_255]
    VBROADCASTI128 m5, [pw_1]
    VBROADCASTI128 m6, [pw_257]
    pcmpeqb        m7, m7
.nextrow:
    mov        xq, widthq
ALIGN 32
    .loop:
%if cpuflag(avx)
        pxor            m0, m7, [topq + xq]
        pxor            m1, m7, [bottomq + xq]
%else
        movu            m0, [topq + xq]
        movu            m1, [bottomq + xq]
        pxor            m0, m7
        pxor            m1, m7
%endif
        MULTIPLY_BYTES  m0, m1, m2, m3, m4, m5
        pxor            m0, m7
        movu   [dstq + xq], m0
        add             xq, mmsize
    jl .loop
BLEND_END
%endmacro

;%1 name, %2 (b or w), %3 (set if 16 bit)
%macro AVERAGE 2-3 0
BLEND_INIT %1, 5, %3
    pcmpeqb        m4, m4
    test widthd, mmsize
    jnz .odd_row
.nextrow:
    mov        xq, widthq
ALIGN 32
.loop2:
%if cpuflag(avx)
    pxor           m0, m4, [topq + xq]
    pxor           m1, m4, [bottomq + xq]
    pxor           m2, m4, [topq + xq + mmsize]
    pxor           m3, m4, [bottomq + xq + mmsize]
%else
    movu           m0, [topq + xq]
    movu           m1, [bottomq + xq]
    movu           m2, [topq + xq + mmsize]
    movu           m3, [bottomq + xq + mmsize]
    pxor           m0, m4
    pxor           m1, m4
    pxor           m2, m4
    pxor           m3, m4
%endif
    pavg%2         m0, m1
    pavg%2         m2, m3
    pxor           m0, m4
    pxor           m2, m4
    movu  [dstq + xq], m0
    movu  [dstq + xq + mmsize], m2
    add            xq, 2 * mmsize
    jl .loop2
BLEND_END
.odd_row:
    mov        xq, widthq
.odd_loop:
    movu           m0, [topq + xq]
    movu           m1, [bottomq + xq]
    pxor           m0, m4
    pxor           m1, m4
    pavg%2         m0, m1
    pxor           m0, m4
    movu  [dstq + xq], m0
    add            xq, mmsize
    jl .odd_loop
    add          topq, top_linesizeq
    add       bottomq, bottom_linesizeq
    add          dstq, dst_linesizeq
    sub          endd, 1
    jg .odd_row
RET
%endmacro

; %1 name , %2 src (b or w), %3 inter (w or d), %4 (1 if 16bit, not set if 8 bit)
; clip(a + b - MID, 0, MAX) == padds(a ^ MID, b ^ MID) ^ MID (native width, 0 shuffles, 2x unrolled)
%macro GRAINMERGE 3-4 0
BLEND_INIT %1, 6, %4
%if %4 ; 16 bit
    VBROADCASTI128 m5, [pw_32768]
%else
    VBROADCASTI128 m5, [pb_128]
%endif
    test widthd, mmsize
    jnz .odd_row
.nextrow:
    mov        xq, widthq
ALIGN 32
    .loop2:
%if cpuflag(avx)
        pxor           m0, m5, [topq + xq]
        pxor           m1, m5, [bottomq + xq]
        pxor           m2, m5, [topq + xq + mmsize]
        pxor           m3, m5, [bottomq + xq + mmsize]
%else
        movu           m0, [topq + xq]
        movu           m1, [bottomq + xq]
        movu           m2, [topq + xq + mmsize]
        movu           m3, [bottomq + xq + mmsize]
        pxor           m0, m5
        pxor           m1, m5
        pxor           m2, m5
        pxor           m3, m5
%endif
        padds%2        m0, m1
        padds%2        m2, m3
        pxor           m0, m5
        pxor           m2, m5
        movu  [dstq + xq], m0
        movu  [dstq + xq + mmsize], m2
        add            xq, 2 * mmsize
    jl .loop2
BLEND_END
.odd_row:
    mov        xq, widthq
    .odd_loop:
        movu           m0, [topq + xq]
        movu           m1, [bottomq + xq]
        pxor           m0, m5
        pxor           m1, m5
        padds%2        m0, m1
        pxor           m0, m5
        movu  [dstq + xq], m0
        add            xq, mmsize
    jl .odd_loop
    add          topq, top_linesizeq
    add       bottomq, bottom_linesizeq
    add          dstq, dst_linesizeq
    sub          endd, 1
    jg .odd_row
RET
%endmacro

; (top + bottom >= 255) ? 255 : 0 == pcmpeqb(paddusb(top, bottom), 0xFF)
%macro HARDMIX 0
BLEND_INIT hardmix, 5
    pcmpeqb              m4, m4
    test widthd, mmsize
    jnz .odd_row
.nextrow:
    mov        xq, widthq
ALIGN 32
    .loop2:
        movu            m0, [topq + xq]
        movu            m2, [topq + xq + mmsize]
%if cpuflag(avx)
        paddusb         m0, [bottomq + xq]
        paddusb         m2, [bottomq + xq + mmsize]
%else
        movu            m1, [bottomq + xq]
        movu            m3, [bottomq + xq + mmsize]
        paddusb         m0, m1
        paddusb         m2, m3
%endif
        pcmpeqb         m0, m4
        pcmpeqb         m2, m4
        movu   [dstq + xq], m0
        movu   [dstq + xq + mmsize], m2
        add             xq, 2 * mmsize
    jl .loop2
BLEND_END
.odd_row:
    mov        xq, widthq
    .odd_loop:
        movu            m0, [topq + xq]
        movu            m1, [bottomq + xq]
        paddusb         m0, m1
        pcmpeqb         m0, m4
        movu   [dstq + xq], m0
        add             xq, mmsize
    jl .odd_loop
    add          topq, top_linesizeq
    add       bottomq, bottom_linesizeq
    add          dstq, dst_linesizeq
    sub          endd, 1
    jg .odd_row
RET
%endmacro

%macro DIVIDE 0
BLEND_INIT divide, 4
    pxor       m2, m2
    mova       m3, [ps_255]
.nextrow:
    mov        xq, widthq

    .loop:
        movd            m0, [topq + xq]      ; 000000xx
        movd            m1, [bottomq + xq]
        punpcklbw       m0, m2               ; 00000x0x
        punpcklbw       m1, m2
        punpcklwd       m0, m2               ; 000x000x
        punpcklwd       m1, m2

        cvtdq2ps        m0, m0
        cvtdq2ps        m1, m1
        divps           m0, m1               ; a / b
        mulps           m0, m3               ; a / b * 255
        minps           m0, m3
        cvttps2dq       m0, m0

        packssdw        m0, m0               ; 00000x0x
        packuswb        m0, m0               ; 000000xx
        movd   [dstq + xq], m0
        add             xq, mmsize / 4

    jl .loop
BLEND_END
%endmacro

%macro PHOENIX 2-3 0
; %1 name, %2 b or w, %3 (opt) 1 if 16 bit
; min(a,b) - max(a,b) + MAX == MAX - |a - b| == ~((a -_us b) | (b -_us a))
BLEND_INIT %1, 6, %3
    pcmpeqb         m5, m5
    test widthd, mmsize
    jnz .odd_row
.nextrow:
    mov        xq, widthq
ALIGN 32
    .loop2:
        movu            m0, [topq + xq]
        movu            m1, [bottomq + xq]
        movu            m3, [topq + xq + mmsize]
        movu            m4, [bottomq + xq + mmsize]
        psubus%2        m2, m0, m1
        psubus%2        m1, m0
        por             m2, m1
        pxor            m2, m5
        psubus%2        m0, m3, m4
        psubus%2        m4, m3
        por             m0, m4
        pxor            m0, m5
        movu   [dstq + xq], m2
        movu   [dstq + xq + mmsize], m0
        add             xq, 2 * mmsize
    jl .loop2
BLEND_END
.odd_row:
    mov        xq, widthq
    .odd_loop:
        movu            m0, [topq + xq]
        movu            m1, [bottomq + xq]
        psubus%2        m2, m0, m1
        psubus%2        m1, m0
        por             m2, m1
        pxor            m2, m5
        movu   [dstq + xq], m2
        add             xq, mmsize
    jl .odd_loop
    add          topq, top_linesizeq
    add       bottomq, bottom_linesizeq
    add          dstq, dst_linesizeq
    sub          endd, 1
    jg .odd_row
RET
%endmacro

; %1 name , %2 src (b or w), %3 inter (w or d), %4 (1 if 16bit, not set if 8 bit)
; |a - b| == (a -_us b) | (b -_us a) (native width, 0 shuffles, 2x unrolled)
%macro DIFFERENCE 3-4 0
BLEND_INIT %1, 6, %4
    test widthd, mmsize
    jnz .odd_row
.nextrow:
    mov        xq, widthq
ALIGN 32
    .loop2:
        movu            m0, [topq + xq]
        movu            m1, [bottomq + xq]
        movu            m3, [topq + xq + mmsize]
        movu            m4, [bottomq + xq + mmsize]
        psubus%2        m2, m0, m1
        psubus%2        m1, m0
        por             m2, m1
        psubus%2        m5, m3, m4
        psubus%2        m4, m3
        por             m5, m4
        movu   [dstq + xq], m2
        movu   [dstq + xq + mmsize], m5
        add             xq, 2 * mmsize
    jl .loop2
BLEND_END
.odd_row:
    mov        xq, widthq
    .odd_loop:
        movu            m0, [topq + xq]
        movu            m1, [bottomq + xq]
        psubus%2        m2, m0, m1
        psubus%2        m1, m0
        por             m2, m1
        movu   [dstq + xq], m2
        add             xq, mmsize
    jl .odd_loop
    add          topq, top_linesizeq
    add       bottomq, bottom_linesizeq
    add          dstq, dst_linesizeq
    sub          endd, 1
    jg .odd_row
RET
%endmacro

; %1 name , %2 src (b or w), %3 inter (w or d), %4 (1 if 16bit, not set if 8 bit)
; |MAX - a - b| == |(~a) - b| == ((~a) -_us b) | (b -_us (~a)) (native width, 0 shuffles, 2x unrolled)
%macro EXTREMITY 3-4 0
BLEND_INIT %1, 6, %4
    pcmpeqb         m5, m5
    test widthd, mmsize
    jnz .odd_row
.nextrow:
    mov        xq, widthq
ALIGN 32
    .loop2:
%if cpuflag(avx)
        pxor            m0, m5, [topq + xq]
        movu            m1, [bottomq + xq]
        pxor            m3, m5, [topq + xq + mmsize]
        movu            m4, [bottomq + xq + mmsize]
%else
        movu            m0, [topq + xq]
        movu            m1, [bottomq + xq]
        movu            m3, [topq + xq + mmsize]
        movu            m4, [bottomq + xq + mmsize]
        pxor            m0, m5
        pxor            m3, m5
%endif
        psubus%2        m2, m0, m1
        psubus%2        m1, m0
        por             m2, m1
        psubus%2        m0, m3, m4
        psubus%2        m4, m3
        por             m0, m4
        movu   [dstq + xq], m2
        movu   [dstq + xq + mmsize], m0
        add             xq, 2 * mmsize
    jl .loop2
BLEND_END
.odd_row:
    mov        xq, widthq
    .odd_loop:
        movu            m0, [topq + xq]
        movu            m1, [bottomq + xq]
        pxor            m0, m5
        psubus%2        m2, m0, m1
        psubus%2        m1, m0
        por             m2, m1
        movu   [dstq + xq], m2
        add             xq, mmsize
    jl .odd_loop
    add          topq, top_linesizeq
    add       bottomq, bottom_linesizeq
    add          dstq, dst_linesizeq
    sub          endd, 1
    jg .odd_row
RET
%endmacro

; MAX - |MAX - a - b| == ~(|(~a) - b|) (native width, 0 shuffles, 2x unrolled)
%macro NEGATION 3-4 0
BLEND_INIT %1, 6, %4
    pcmpeqb         m5, m5
    test widthd, mmsize
    jnz .odd_row
.nextrow:
    mov        xq, widthq
ALIGN 32
    .loop2:
%if cpuflag(avx)
        pxor            m0, m5, [topq + xq]
        movu            m1, [bottomq + xq]
        pxor            m3, m5, [topq + xq + mmsize]
        movu            m4, [bottomq + xq + mmsize]
%else
        movu            m0, [topq + xq]
        movu            m1, [bottomq + xq]
        movu            m3, [topq + xq + mmsize]
        movu            m4, [bottomq + xq + mmsize]
        pxor            m0, m5
        pxor            m3, m5
%endif
        psubus%2        m2, m0, m1
        psubus%2        m1, m0
        por             m2, m1
        pxor            m2, m5
        psubus%2        m0, m3, m4
        psubus%2        m4, m3
        por             m0, m4
        pxor            m0, m5
        movu   [dstq + xq], m2
        movu   [dstq + xq + mmsize], m0
        add             xq, 2 * mmsize
    jl .loop2
BLEND_END
.odd_row:
    mov        xq, widthq
    .odd_loop:
        movu            m0, [topq + xq]
        movu            m1, [bottomq + xq]
        pxor            m0, m5
        psubus%2        m2, m0, m1
        psubus%2        m1, m0
        por             m2, m1
        pxor            m2, m5
        movu   [dstq + xq], m2
        add             xq, mmsize
    jl .odd_loop
    add          topq, top_linesizeq
    add       bottomq, bottom_linesizeq
    add          dstq, dst_linesizeq
    sub          endd, 1
    jg .odd_row
RET
%endmacro

INIT_XMM sse2
BLEND_SIMPLE xor,      xor
BLEND_SIMPLE or,       or
BLEND_SIMPLE and,      and
BLEND_SIMPLE addition, addusb
BLEND_SIMPLE subtract, subusb
BLEND_SIMPLE darken,   minub
BLEND_SIMPLE lighten,  maxub
GRAINEXTRACT grainextract, b, w
BLEND_MULTIPLY
BLEND_SCREEN
AVERAGE       average,    b
GRAINMERGE    grainmerge, b, w
HARDMIX
PHOENIX phoenix, b
DIFFERENCE difference, b, w
DIVIDE
EXTREMITY extremity, b, w
NEGATION negation, b, w

%if ARCH_X86_64
BLEND_SIMPLE addition_16, addusw, 1
BLEND_SIMPLE and_16,      and,    1
BLEND_SIMPLE or_16,       or,     1
BLEND_SIMPLE subtract_16, subusw, 1
BLEND_SIMPLE xor_16,      xor,    1
AVERAGE      average_16,  w,      1
%endif

INIT_XMM ssse3
DIFFERENCE difference, b, w
EXTREMITY extremity, b, w
NEGATION negation, b, w

INIT_XMM sse4
%if ARCH_X86_64
BLEND_SIMPLE darken_16,   minuw, 1
BLEND_SIMPLE lighten_16,  maxuw, 1
GRAINEXTRACT grainextract_16, w, d, 1
GRAINMERGE   grainmerge_16, w, d, 1
PHOENIX      phoenix_16,      w, 1
DIFFERENCE   difference_16, w, d, 1
EXTREMITY    extremity_16, w, d, 1
NEGATION     negation_16, w, d, 1
%endif

%if HAVE_AVX2_EXTERNAL
INIT_YMM avx2
BLEND_SIMPLE xor,      xor
BLEND_SIMPLE or,       or
BLEND_SIMPLE and,      and
BLEND_SIMPLE addition, addusb
BLEND_SIMPLE subtract, subusb
BLEND_SIMPLE darken,   minub
BLEND_SIMPLE lighten,  maxub
GRAINEXTRACT grainextract, b, w
BLEND_MULTIPLY
BLEND_SCREEN
AVERAGE    average,    b
GRAINMERGE grainmerge, b, w
HARDMIX
PHOENIX phoenix, b

DIFFERENCE difference, b, w
EXTREMITY extremity, b, w
NEGATION negation, b, w

%if ARCH_X86_64
BLEND_SIMPLE addition_16, addusw, 1
BLEND_SIMPLE and_16,      and,    1
BLEND_SIMPLE darken_16,   minuw,  1
BLEND_SIMPLE lighten_16,  maxuw,  1
BLEND_SIMPLE or_16,       or,     1
BLEND_SIMPLE subtract_16, subusw, 1
BLEND_SIMPLE xor_16,      xor,    1
GRAINEXTRACT grainextract_16, w, d, 1
AVERAGE      average_16,  w,      1
GRAINMERGE   grainmerge_16, w, d, 1
PHOENIX      phoenix_16,       w, 1
DIFFERENCE   difference_16, w, d, 1
EXTREMITY    extremity_16, w, d, 1
NEGATION     negation_16, w, d, 1
%endif
%endif
