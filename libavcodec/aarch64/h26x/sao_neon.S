/* -*-arm64-*-
 * vim: syntax=arm64asm
 *
 * AArch64 NEON optimised SAO functions for h26x decoding
 *
 * Copyright (c) 2022 J. Dekker <jdek@itanimul.li>
 *
 * This file is part of FFmpeg.
 *
 * FFmpeg is free software; you can redistribute it and/or
 * modify it under the terms of the GNU Lesser General Public
 * License as published by the Free Software Foundation; either
 * version 2.1 of the License, or (at your option) any later version.
 *
 * FFmpeg is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
 * Lesser General Public License for more details.
 *
 * You should have received a copy of the GNU Lesser General Public
 * License along with FFmpeg; if not, write to the Free Software
 * Foundation, Inc., 51 Franklin Street, Fifth Floor, Boston, MA 02110-1301 USA
 */

#include "libavutil/aarch64/asm.S"

#define HEVC_MAX_PB_SIZE 64
#define VVC_MAX_PB_SIZE 128
#define AV_INPUT_BUFFER_PADDING_SIZE 64
#define HEVC_SAO_STRIDE (2 * HEVC_MAX_PB_SIZE + AV_INPUT_BUFFER_PADDING_SIZE)
#define VVC_SAO_STRIDE (2 * VVC_MAX_PB_SIZE + AV_INPUT_BUFFER_PADDING_SIZE)

// Build zero-stack 1-register positive/negative uint8 offset tables for band filter.
// Input:  x4 = int16_t *sao_offset_val (uses [1..4]), w5 = sao_left_class
// Output: v0.16b = [pos1,pos2,pos3,pos4, 0..0], v1.16b = [neg1,neg2,neg3,neg4, 0..0],
//         v2.16b = dup(sao_left_class << 3)
.macro sao_band_init_8
        ldr             d4, [x4, #2]                // sao_offset_val[1..4], upper 64b zeroed
        lsl             w5, w5, #3                  // left_class << 3
        sqxtun          v0.8b, v4.8h                // pos = clamp(off, 0, 255), bytes 4..15 = 0
        sqneg           v5.8h, v4.8h                // -off (saturating)
        dup             v2.16b, w5
        sqxtun          v1.8b, v5.8h                // neg = clamp(-off, 0, 255), bytes 4..15 = 0
.endm

// void sao_band_filter(uint8_t *_dst, uint8_t *_src,
//                      ptrdiff_t stride_dst, ptrdiff_t stride_src,
//                      int16_t *sao_offset_val, int sao_left_class,
//                      int width, int height)
function ff_h26x_sao_band_filter_8x8_8_neon, export=1
        sao_band_init_8
        subs            w7, w7, #2
        b.lt            2f
        add             x9,  x1, x3
        add             x11, x0, x2
        lsl             x10, x3, #1
        lsl             x12, x2, #1
1:
        ldr             d3, [x1]
        ldr             d4, [x9]
        add             x1, x1, x10
        add             x9, x9, x10
        zip1            v16.2d, v3.2d, v4.2d
        subs            w7, w7, #2
        sub             v5.16b, v16.16b, v2.16b
        ushr            v5.16b, v5.16b, #3
        tbl             v6.16b, {v0.16b}, v5.16b
        tbl             v7.16b, {v1.16b}, v5.16b
        uqadd           v16.16b, v16.16b, v6.16b
        uqsub           v16.16b, v16.16b, v7.16b
        ext             v4.16b, v16.16b, v16.16b, #8
        str             d16, [x0]
        str             d4,  [x11]
        add             x0,  x0,  x12
        add             x11, x11, x12
        b.ge            1b
2:
        adds            w7, w7, #2
        cbz             w7, 3f
        ldr             d3, [x1]
        sub             v5.8b, v3.8b, v2.8b
        ushr            v5.8b, v5.8b, #3
        tbl             v6.8b, {v0.16b}, v5.8b
        tbl             v7.8b, {v1.16b}, v5.8b
        uqadd           v3.8b, v3.8b, v6.8b
        uqsub           v3.8b, v3.8b, v7.8b
        str             d3, [x0]
3:
        ret
endfunc

function ff_h26x_sao_band_filter_16x16_8_neon, export=1
        sao_band_init_8
        add             w6, w6, #15
        bic             w6, w6, #15
        sub             x2, x2, x6
        sub             x3, x3, x6
1:
        mov             w8, w6
        cmp             w8, #32
        b.lt            3f
2:
        ldp             q3, q4, [x1], #32
        subs            w8, w8, #32
        sub             v5.16b,  v3.16b, v2.16b
        sub             v16.16b, v4.16b, v2.16b
        ushr            v5.16b,  v5.16b, #3
        ushr            v16.16b, v16.16b, #3
        tbl             v6.16b,  {v0.16b}, v5.16b
        tbl             v7.16b,  {v1.16b}, v5.16b
        tbl             v17.16b, {v0.16b}, v16.16b
        tbl             v18.16b, {v1.16b}, v16.16b
        uqadd           v3.16b,  v3.16b, v6.16b
        uqadd           v4.16b,  v4.16b, v17.16b
        uqsub           v3.16b,  v3.16b, v7.16b
        uqsub           v4.16b,  v4.16b, v18.16b
        stp             q3, q4, [x0], #32
        cmp             w8, #32
        b.ge            2b
3:
        cbz             w8, 4f
        ldr             q3, [x1], #16
        sub             v5.16b, v3.16b, v2.16b
        ushr            v5.16b, v5.16b, #3
        tbl             v6.16b, {v0.16b}, v5.16b
        tbl             v7.16b, {v1.16b}, v5.16b
        uqadd           v3.16b, v3.16b, v6.16b
        uqsub           v3.16b, v3.16b, v7.16b
        str             q3, [x0], #16
4:
        subs            w7, w7, #1
        add             x0, x0, x2                  // dst += stride_dst - width
        add             x1, x1, x3                  // src += stride_src - width
        b.ne            1b
        ret
endfunc

.Lhevc_sao_edge_pos_8:
.word 1 // horizontal
.word HEVC_SAO_STRIDE // vertical
.word HEVC_SAO_STRIDE + 1 // 135 degree
.word HEVC_SAO_STRIDE - 1 // 45 degree

.Lhevc_sao_edge_pos_16bit:
.word 2 // horizontal
.word HEVC_SAO_STRIDE // vertical
.word HEVC_SAO_STRIDE + 2 // 135 degree
.word HEVC_SAO_STRIDE - 2 // 45 degree

.Lvvc_sao_edge_pos:
.word 1 // horizontal
.word VVC_SAO_STRIDE // vertical
.word VVC_SAO_STRIDE + 1 // 135 degree
.word VVC_SAO_STRIDE - 1 // 45 degree

.Lvvc_sao_edge_pos_16bit:
.word 2 // horizontal
.word VVC_SAO_STRIDE // vertical
.word VVC_SAO_STRIDE + 2 // 135 degree
.word VVC_SAO_STRIDE - 2 // 45 degree

// Build 1-register positive/negative uint8 offset tables ordered by edge_idx = {1,2,0,3,4}.
// Input:  x3 = int16_t *sao_offset_val (5 elements = 10 bytes, zero overread)
// Output: v0.16b = pos[1,2,0,3,4, 0..], v1.16b = neg[1,2,0,3,4, 0..], v2.16b = dup(2)
.macro sao_edge_init_8
        ldr             d3, [x3]                    // off[0..3]
        ldrh            w8, [x3, #8]                // off[4]
        ins             v3.h[4], w8
        mov             x8, #0x0201
        movk            x8, #0x0300, lsl #16
        movk            x8, #0xff04, lsl #32
        movk            x8, #0xffff, lsl #48        // perm [1,2,0,3,4,255,255,255]
        sqxtun          v4.8b, v3.8h                // pos[0..4]
        sqneg           v5.8h, v3.8h
        fmov            d6, x8
        sqxtun          v5.8b, v5.8h                // neg[0..4]
        movi            v2.16b, #2
        tbl             v0.8b, {v4.16b}, v6.8b      // v0 = [pos1,pos2,pos0,pos3,pos4, 0..0]
        tbl             v1.8b, {v5.16b}, v6.8b      // v1 = [neg1,neg2,neg0,neg3,neg4, 0..0]
.endm

// Apply pure 8-bit SAO edge offset using v0 (pos), v1 (neg), v2 (dup 2).
// Input: \cur = pixels, \idx = diff (-2..+2). Clobbers \idx, \t0, \t1. Writes result to \cur.
.macro sao_edge_apply_8 cur, idx, t0, t1
        add             \idx\().16b, \idx\().16b, v2.16b
        tbl             \t0\().16b,  {v0.16b}, \idx\().16b
        tbl             \t1\().16b,  {v1.16b}, \idx\().16b
        uqadd           \cur\().16b, \cur\().16b, \t0\().16b
        uqsub           \cur\().16b, \cur\().16b, \t1\().16b
.endm

function ff_vvc_sao_edge_filter_16x16_8_neon, export=1
        adr             x7, .Lvvc_sao_edge_pos
        mov             x15, #VVC_SAO_STRIDE
        b               .Lh26x_sao_edge_16x16_8
endfunc

// ff_hevc_sao_edge_filter_16x16_8_neon(char *dst, char *src, ptrdiff stride_dst,
//                                      int16 *sao_offset_val, int eo, int width, int height)
function ff_hevc_sao_edge_filter_16x16_8_neon, export=1
        adr             x7, .Lhevc_sao_edge_pos_8
        mov             x15, #HEVC_SAO_STRIDE
.Lh26x_sao_edge_16x16_8:
        sao_edge_init_8
        add             w5, w5, #15
        bic             w5, w5, #15
        cbz             w4, .Leo0_16x16_8
        cmp             w4, #1
        b.eq            .Leo1_16x16_8

        // EO == 2 (135 deg) or EO == 3 (45 deg): pure 8-bit zero-widening, 2x width unrolled
        ldr             w4, [x7, w4, uxtw #2]
        sub             x15, x15, x5                // stride_src - width
        sub             x16, x2,  x5                // stride_dst - width
        mov             x11, x1
1:
        mov             x14, x5
        sub             x12, x11, x4
        add             x13, x11, x4
        cmp             x14, #32
        b.lt            3f
2:
        ldp             q3,  q6,  [x11], #32
        ldp             q4,  q7,  [x12], #32
        ldp             q5,  q22, [x13], #32
        subs            x14, x14, #32
        cmhi            v16.16b, v4.16b,  v3.16b
        cmhi            v17.16b, v3.16b,  v4.16b
        cmhi            v18.16b, v5.16b,  v3.16b
        cmhi            v19.16b, v3.16b,  v5.16b
        cmhi            v23.16b, v7.16b,  v6.16b
        cmhi            v24.16b, v6.16b,  v7.16b
        cmhi            v25.16b, v22.16b, v6.16b
        cmhi            v26.16b, v6.16b,  v22.16b
        add             v16.16b, v16.16b, v18.16b
        add             v17.16b, v17.16b, v19.16b
        add             v23.16b, v23.16b, v25.16b
        add             v24.16b, v24.16b, v26.16b
        sub             v20.16b, v16.16b, v17.16b
        sub             v21.16b, v23.16b, v24.16b
        sao_edge_apply_8 v3, v20, v16, v17
        sao_edge_apply_8 v6, v21, v18, v19
        stp             q3, q6, [x0], #32
        cmp             x14, #32
        b.ge            2b
3:
        cbz             x14, 4f
        ldr             q3, [x11], #16
        ldr             q4, [x12], #16
        ldr             q5, [x13], #16
        cmhi            v16.16b, v4.16b, v3.16b
        cmhi            v17.16b, v3.16b, v4.16b
        cmhi            v18.16b, v5.16b, v3.16b
        cmhi            v19.16b, v3.16b, v5.16b
        add             v16.16b, v16.16b, v18.16b
        add             v17.16b, v17.16b, v19.16b
        sub             v20.16b, v16.16b, v17.16b
        sao_edge_apply_8 v3, v20, v16, v17
        str             q3, [x0], #16
4:
        subs            w6, w6, #1
        add             x11, x11, x15
        add             x0,  x0,  x16
        b.ne            1b
        ret

        // EO == 0 (horizontal, pos = 1): 1 load + antisymmetric CMP reuse per 16px
.Leo0_16x16_8:
        sub             x15, x15, x5                // stride_src - width
        sub             x16, x2,  x5                // stride_dst - width
        mov             x11, x1
1:
        mov             x14, x5
        ldrb            w8,  [x11, #-1]             // p[-1]
        ldr             q3,  [x11], #16             // cur = p[0..15]
        umov            w9,  v3.b[0]                // p[0]
        cmp             w8,  w9
        cset            w10, hi
        cset            w12, lo
        sub             w10, w10, w12               // CMP(p[-1], p[0])
        ins             v18.b[15], w10              // c_prev[15]
        subs            x14, x14, #16
        b.eq            3f
2:
        ldr             q4,  [x11], #16             // next = p[16..31]
        ext             v5.16b, v3.16b, v4.16b, #1  // right = p[1..16]
        cmhi            v16.16b, v5.16b, v3.16b     // right > cur
        cmhi            v17.16b, v3.16b, v5.16b     // cur > right
        sub             v19.16b, v16.16b, v17.16b   // c_right = CMP(cur, right)
        ext             v20.16b, v18.16b, v19.16b, #15 // CMP(left, cur) = -CMP(cur, left)
        mov             v18.16b, v19.16b            // c_prev = c_right
        sub             v20.16b, v19.16b, v20.16b   // diff = c_right - c_left
        sao_edge_apply_8 v3, v20, v16, v17
        str             q3, [x0], #16
        mov             v3.16b, v4.16b              // cur = next
        subs            x14, x14, #16
        b.ne            2b
3:
        // Last 16px chunk of row: read single border byte p[width] (zero overread)
        ldrb            w8,  [x11]
        ins             v4.b[0], w8
        ext             v5.16b, v3.16b, v4.16b, #1
        cmhi            v16.16b, v5.16b, v3.16b
        cmhi            v17.16b, v3.16b, v5.16b
        sub             v19.16b, v16.16b, v17.16b
        ext             v20.16b, v18.16b, v19.16b, #15
        sub             v20.16b, v19.16b, v20.16b
        sao_edge_apply_8 v3, v20, v16, v17
        str             q3, [x0], #16
        subs            w6, w6, #1
        add             x11, x11, x15
        add             x0,  x0,  x16
        b.ne            1b
        ret

        // EO == 1 (vertical, pos = stride_src): column-strip 1-load + antisymmetric CMP reuse
.Leo1_16x16_8:
        // Outer loop over 16px columns (x5 = width, x15 = stride_src, x2 = stride_dst, w6 = height)
1:
        mov             w14, w6                     // row counter
        sub             x12, x1, x15                // &src[-stride]
        mov             x11, x1                     // &src[0]
        mov             x13, x0                     // &dst[0]
        ldr             q4,  [x12]                  // row -1
        ld1             {v3.16b}, [x11], x15        // row 0 (cur); x11 -> row 1
        cmhi            v16.16b, v3.16b, v4.16b     // cur > prev
        cmhi            v17.16b, v4.16b, v3.16b     // prev > cur
        sub             v18.16b, v16.16b, v17.16b   // c_prev = CMP(prev, cur)
        cmp             w14, #2
        b.lt            3f
2:
        ld1             {v4.16b}, [x11], x15        // row y+1 (next0)
        ld1             {v5.16b}, [x11], x15        // row y+2 (next1)
        subs            w14, w14, #2
        cmhi            v16.16b, v4.16b, v3.16b
        cmhi            v17.16b, v3.16b, v4.16b
        sub             v19.16b, v16.16b, v17.16b   // c0 = CMP(cur, next0)
        cmhi            v21.16b, v5.16b, v4.16b
        cmhi            v22.16b, v4.16b, v5.16b
        sub             v23.16b, v21.16b, v22.16b   // c1 = CMP(next0, next1)
        sub             v20.16b, v19.16b, v18.16b   // diff0 = c0 - c_prev
        sub             v24.16b, v23.16b, v19.16b   // diff1 = c1 - c0
        mov             v18.16b, v23.16b            // c_prev = c1
        sao_edge_apply_8 v3, v20, v16, v17
        sao_edge_apply_8 v4, v24, v21, v22
        st1             {v3.16b}, [x13], x2
        st1             {v4.16b}, [x13], x2
        mov             v3.16b, v5.16b              // cur = next1
        cmp             w14, #2
        b.ge            2b
3:
        cbz             w14, 4f
        ldr             q4,  [x11]
        cmhi            v16.16b, v4.16b, v3.16b
        cmhi            v17.16b, v3.16b, v4.16b
        sub             v19.16b, v16.16b, v17.16b
        sub             v20.16b, v19.16b, v18.16b
        sao_edge_apply_8 v3, v20, v16, v17
        str             q3, [x13]
4:
        add             x1, x1, #16
        add             x0, x0, #16
        subs            w5, w5, #16
        b.ne            1b
        ret
endfunc

/* Permutes the low byte of sao_offset_val into the byte table v28 by
 * edge_idx = { 1, 2, 0, 3, 4 }.
 * v29: bias 2 (16 bytes)
 * v30: 0 for clip lower bound
 * v31: clip higher bound, not set by this macro
 */
.macro  sao_edge_offsets_init
        ldr             d6, [x3]
        ldrh            w11, [x3, #8]
        ins             v6.h[4], w11
        mov             x11, #0x0402
        movi            v29.16b, #2
        movk            x11, #0x0600, lsl #16
        movi            v30.8h, #0
        movk            x11, #0x0008, lsl #32      // 0x0000000806000402
        fmov            d7, x11
        tbl             v28.8b, {v6.16b}, v7.8b
.endm

/* Filters one 8-pixel 16-bit chunk: v0 = cur, v1 = a, v2 = b */
.macro  sao_edge_filter8
        cmhi            v16.8h, v1.8h, v0.8h
        cmhi            v17.8h, v0.8h, v1.8h
        cmhi            v18.8h, v2.8h, v0.8h
        cmhi            v19.8h, v0.8h, v2.8h
        add             v20.8h, v16.8h, v18.8h
        add             v21.8h, v17.8h, v19.8h
        sub             v20.8h, v20.8h, v21.8h      // CMP(cur, a) + CMP(cur, b)
        xtn             v20.8b, v20.8h
        add             v20.8b, v20.8b, v29.8b      // offset table index
        tbl             v16.8b, {v28.16b}, v20.8b
        saddw           v0.8h, v0.8h, v16.8b
        smax            v0.8h, v0.8h, v30.8h
        smin            v0.8h, v0.8h, v31.8h
.endm

/* Filters two 8-pixel (16 pixels total) 16-bit chunks in parallel using 16B tbl!
 * v0,v3 = cur0,cur1; v1,v4 = a0,a1; v2,v5 = b0,b1. Outputs in v0,v3. */
.macro  sao_edge_filter16
        cmhi            v16.8h, v1.8h, v0.8h
        cmhi            v17.8h, v0.8h, v1.8h
        cmhi            v18.8h, v2.8h, v0.8h
        cmhi            v19.8h, v0.8h, v2.8h
        cmhi            v22.8h, v4.8h, v3.8h
        cmhi            v23.8h, v3.8h, v4.8h
        cmhi            v24.8h, v5.8h, v3.8h
        cmhi            v25.8h, v3.8h, v5.8h
        add             v16.8h, v16.8h, v18.8h
        add             v17.8h, v17.8h, v19.8h
        add             v22.8h, v22.8h, v24.8h
        add             v23.8h, v23.8h, v25.8h
        sub             v20.8h, v16.8h, v17.8h
        sub             v21.8h, v22.8h, v23.8h
        xtn             v20.8b,  v20.8h
        xtn2            v20.16b, v21.8h
        add             v20.16b, v20.16b, v29.16b
        tbl             v16.16b, {v28.16b}, v20.16b
        saddw           v0.8h, v0.8h, v16.8b
        saddw2          v3.8h, v3.8h, v16.16b
        smax            v0.8h, v0.8h, v30.8h
        smax            v3.8h, v3.8h, v30.8h
        smin            v0.8h, v0.8h, v31.8h
        smin            v3.8h, v3.8h, v31.8h
.endm

// ff_vvc_sao_edge_filter_16x16_12_neon(char *dst, char *src, ptrdiff stride_dst,
//                                      int16 *sao_offset_val, int eo, int width, int height)
function ff_vvc_sao_edge_filter_16x16_12_neon, export=1
        mvni            v31.8h, #0xf0, lsl #8       // 4095
        b               .Lvvc_sao_edge_16x16_16bit
endfunc

// ff_vvc_sao_edge_filter_16x16_10_neon(char *dst, char *src, ptrdiff stride_dst,
//                                      int16 *sao_offset_val, int eo, int width, int height)
function ff_vvc_sao_edge_filter_16x16_10_neon, export=1
        mvni            v31.8h, #0xfc, lsl #8       // 1023
.Lvvc_sao_edge_16x16_16bit:
        adr             x7, .Lvvc_sao_edge_pos_16bit
        mov             x15, #VVC_SAO_STRIDE
        b               .Lh26x_sao_edge_16x16_16bit
endfunc

// ff_hevc_sao_edge_filter_16x16_12_neon(char *dst, char *src, ptrdiff stride_dst,
//                                       int16 *sao_offset_val, int eo, int width, int height)
function ff_hevc_sao_edge_filter_16x16_12_neon, export=1
        mvni            v31.8h, #0xf0, lsl #8       // 4095
        b               .Lhevc_sao_edge_16bit
endfunc

// ff_hevc_sao_edge_filter_16x16_10_neon(char *dst, char *src, ptrdiff stride_dst,
//                                       int16 *sao_offset_val, int eo, int width, int height)
function ff_hevc_sao_edge_filter_16x16_10_neon, export=1
        mvni            v31.8h, #0xfc, lsl #8       // 1023
.Lhevc_sao_edge_16bit:
        adr             x7, .Lhevc_sao_edge_pos_16bit
        mov             x15, #HEVC_SAO_STRIDE
.Lh26x_sao_edge_16x16_16bit:
        add             w5, w5, #7
        bic             w5, w5, #7
        sao_edge_offsets_init
        lsl             w5, w5, #1                  // width in bytes, multiple of 16
        cmp             w4, #1
        b.eq            .Leo1_16x16_16bit

        ldr             w4, [x7, w4, uxtw #2]       // a/b offsets in bytes
        sub             x15, x15, x5                // src step to the next line
        sub             x16, x2, x5                 // dst step to the next line
1:
        mov             x14, x5                     // remaining bytes on row
        sub             x12, x1, x4
        add             x13, x1, x4
        cmp             x14, #32
        b.lt            3f
2:
        ldp             q0, q3, [x1],  #32
        ldp             q1, q4, [x12], #32
        ldp             q2, q5, [x13], #32
        subs            x14, x14, #32
        sao_edge_filter16
        stp             q0, q3, [x0], #32
        cmp             x14, #32
        b.ge            2b
3:
        cbz             x14, 4f
        ldr             q0, [x1],  #16
        ldr             q1, [x12], #16
        ldr             q2, [x13], #16
        sao_edge_filter8
        str             q0, [x0], #16
4:
        subs            w6, w6, #1
        add             x1, x1, x15
        add             x0, x0, x16
        b.ne            1b
        ret

        // EO == 1 (vertical, 10/12-bit): 16px-wide column strips, 1 load + antisymmetric CMP reuse
.Leo1_16x16_16bit:
        cmp             w5, #32
        b.lt            .Leo1_16x16_16bit_tail8
1:
        mov             w14, w6                     // rows
        sub             x12, x1, x15
        mov             x11, x1
        mov             x13, x0
        ldp             q1, q4, [x12]               // row -1 (16 px)
        ldp             q0, q3, [x11]               // row 0  (16 px)
        add             x11, x11, x15
        cmhi            v16.8h, v0.8h, v1.8h
        cmhi            v17.8h, v1.8h, v0.8h
        cmhi            v22.8h, v3.8h, v4.8h
        cmhi            v23.8h, v4.8h, v3.8h
        sub             v18.8h, v16.8h, v17.8h      // c_prev0 = CMP(prev0, cur0)
        sub             v24.8h, v22.8h, v23.8h      // c_prev1 = CMP(prev1, cur1)
2:
        ldp             q2, q5, [x11]               // row y+1 (next 16 px)
        add             x11, x11, x15
        subs            w14, w14, #1
        cmhi            v16.8h, v2.8h, v0.8h
        cmhi            v17.8h, v0.8h, v2.8h
        cmhi            v22.8h, v5.8h, v3.8h
        cmhi            v23.8h, v3.8h, v5.8h
        sub             v19.8h, v16.8h, v17.8h      // c_next0
        sub             v25.8h, v22.8h, v23.8h      // c_next1
        sub             v20.8h, v19.8h, v18.8h      // diff0 = c_next0 - c_prev0
        sub             v21.8h, v25.8h, v24.8h      // diff1 = c_next1 - c_prev1
        mov             v18.16b, v19.16b
        mov             v24.16b, v25.16b
        xtn             v20.8b,  v20.8h
        xtn2            v20.16b, v21.8h
        add             v20.16b, v20.16b, v29.16b
        tbl             v16.16b, {v28.16b}, v20.16b
        saddw           v0.8h, v0.8h, v16.8b
        saddw2          v3.8h, v3.8h, v16.16b
        smax            v0.8h, v0.8h, v30.8h
        smax            v3.8h, v3.8h, v30.8h
        smin            v0.8h, v0.8h, v31.8h
        smin            v3.8h, v3.8h, v31.8h
        stp             q0, q3, [x13]
        add             x13, x13, x2
        mov             v0.16b, v2.16b
        mov             v3.16b, v5.16b
        b.ne            2b
        add             x1, x1, #32
        add             x0, x0, #32
        subs            w5, w5, #32
        cmp             w5, #32
        b.ge            1b
.Leo1_16x16_16bit_tail8:
        cbz             w5, 4f
        mov             w14, w6
        sub             x12, x1, x15
        mov             x11, x1
        mov             x13, x0
        ldr             q1, [x12]
        ld1             {v0.8h}, [x11], x15
        cmhi            v16.8h, v0.8h, v1.8h
        cmhi            v17.8h, v1.8h, v0.8h
        sub             v18.8h, v16.8h, v17.8h
3:
        ld1             {v2.8h}, [x11], x15
        subs            w14, w14, #1
        cmhi            v16.8h, v2.8h, v0.8h
        cmhi            v17.8h, v0.8h, v2.8h
        sub             v19.8h, v16.8h, v17.8h
        sub             v20.8h, v19.8h, v18.8h
        mov             v18.16b, v19.16b
        xtn             v20.8b, v20.8h
        add             v20.8b, v20.8b, v29.8b
        tbl             v16.8b, {v28.16b}, v20.8b
        saddw           v0.8h, v0.8h, v16.8b
        smax            v0.8h, v0.8h, v30.8h
        smin            v0.8h, v0.8h, v31.8h
        st1             {v0.8h}, [x13], x2
        mov             v0.16b, v2.16b
        b.ne            3b
4:
        ret
endfunc

function ff_vvc_sao_edge_filter_8x8_8_neon, export=1
        adr             x7, .Lvvc_sao_edge_pos
        mov             x15, #VVC_SAO_STRIDE
        b               0f
endfunc

// ff_hevc_sao_edge_filter_8x8_8_neon(char *dst, char *src, ptrdiff stride_dst,
//                                    int16 *sao_offset_val, int eo, int width, int height)
function ff_hevc_sao_edge_filter_8x8_8_neon, export=1
        adr             x7, .Lhevc_sao_edge_pos_8
        mov             x15, #HEVC_SAO_STRIDE
0:
        ldr             w4, [x7, w4, uxtw #2]
        sao_edge_init_8
        mov             x8,  x1
        sub             x9,  x1, x4
        add             x10, x1, x4
        subs            w6, w6, #2
        b.lt            2f
        add             x11, x8,  x15
        add             x12, x9,  x15
        add             x13, x10, x15
        add             x16, x0,  x2
        lsl             x14, x15, #1
        lsl             x17, x2,  #1
1:
        ldr             d3,  [x8]
        ldr             d6,  [x11]
        ldr             d4,  [x9]
        ldr             d7,  [x12]
        ldr             d5,  [x10]
        ldr             d21, [x13]
        add             x8,  x8,  x14
        add             x11, x11, x14
        add             x9,  x9,  x14
        add             x12, x12, x14
        add             x10, x10, x14
        add             x13, x13, x14
        zip1            v3.2d, v3.2d, v6.2d
        zip1            v4.2d, v4.2d, v7.2d
        zip1            v5.2d, v5.2d, v21.2d
        subs            w6, w6, #2
        cmhi            v16.16b, v4.16b, v3.16b
        cmhi            v17.16b, v3.16b, v4.16b
        cmhi            v18.16b, v5.16b, v3.16b
        cmhi            v19.16b, v3.16b, v5.16b
        add             v16.16b, v16.16b, v18.16b
        add             v17.16b, v17.16b, v19.16b
        sub             v20.16b, v16.16b, v17.16b
        sao_edge_apply_8 v3, v20, v16, v17
        ext             v6.16b, v3.16b, v3.16b, #8
        str             d3, [x0]
        str             d6, [x16]
        add             x0,  x0,  x17
        add             x16, x16, x17
        b.ge            1b
2:
        adds            w6, w6, #2
        cbz             w6, 3f
        ldr             d3, [x8]
        ldr             d4, [x9]
        ldr             d5, [x10]
        cmhi            v16.8b, v4.8b, v3.8b
        cmhi            v17.8b, v3.8b, v4.8b
        cmhi            v18.8b, v5.8b, v3.8b
        cmhi            v19.8b, v3.8b, v5.8b
        add             v16.8b, v16.8b, v18.8b
        add             v17.8b, v17.8b, v19.8b
        sub             v20.8b, v16.8b, v17.8b
        add             v20.8b, v20.8b, v2.8b
        tbl             v16.8b, {v0.16b}, v20.8b
        tbl             v17.8b, {v1.16b}, v20.8b
        uqadd           v3.8b,  v3.8b, v16.8b
        uqsub           v3.8b,  v3.8b, v17.8b
        str             d3, [x0]
3:
        ret
endfunc

// ff_vvc_sao_edge_filter_8x8_12_neon(char *dst, char *src, ptrdiff stride_dst,
//                                    int16 *sao_offset_val, int eo, int width, int height)
function ff_vvc_sao_edge_filter_8x8_12_neon, export=1
        mvni            v31.8h, #0xf0, lsl #8       // 4095
        b               .Lvvc_sao_edge_8x8_16bit
endfunc

// ff_vvc_sao_edge_filter_8x8_10_neon(char *dst, char *src, ptrdiff stride_dst,
//                                    int16 *sao_offset_val, int eo, int width, int height)
function ff_vvc_sao_edge_filter_8x8_10_neon, export=1
        mvni            v31.8h, #0xfc, lsl #8       // 1023
.Lvvc_sao_edge_8x8_16bit:
        adr             x7, .Lvvc_sao_edge_pos_16bit
        mov             x15, #VVC_SAO_STRIDE
        b               .Lh26x_sao_edge_8x8_16bit
endfunc

// ff_hevc_sao_edge_filter_8x8_12_neon(char *dst, char *src, ptrdiff stride_dst,
//                                     int16 *sao_offset_val, int eo, int width, int height)
function ff_hevc_sao_edge_filter_8x8_12_neon, export=1
        mvni            v31.8h, #0xf0, lsl #8     // 4095
        b               .Lhevc_sao_edge_8x8_16bit
endfunc

// ff_hevc_sao_edge_filter_8x8_10_neon(char *dst, char *src, ptrdiff stride_dst,
//                                     int16 *sao_offset_val, int eo, int width, int height)
function ff_hevc_sao_edge_filter_8x8_10_neon, export=1
        mvni            v31.8h, #0xfc, lsl #8     // 1023
.Lhevc_sao_edge_8x8_16bit:
        adr             x7, .Lhevc_sao_edge_pos_16bit
        mov             x15, #HEVC_SAO_STRIDE
.Lh26x_sao_edge_8x8_16bit:
        ldr             w4, [x7, w4, uxtw #2]      // a/b offsets in bytes
        sao_edge_offsets_init
        sub             x9,  x1, x4                // a neighbours
        add             x10, x1, x4                // b neighbours
        cmp             w6, #2
        b.lt            2f
1:
        ld1             {v0.8h}, [x1],  x15
        ld1             {v1.8h}, [x9],  x15
        ld1             {v2.8h}, [x10], x15
        ld1             {v3.8h}, [x1],  x15
        ld1             {v4.8h}, [x9],  x15
        ld1             {v5.8h}, [x10], x15
        subs            w6, w6, #2
        sao_edge_filter16
        st1             {v0.8h}, [x0], x2
        st1             {v3.8h}, [x0], x2
        cmp             w6, #2
        b.ge            1b
2:
        cbz             w6, 3f
        ld1             {v0.8h}, [x1]
        ld1             {v1.8h}, [x9]
        ld1             {v2.8h}, [x10]
        sao_edge_filter8
        st1             {v0.8h}, [x0]
3:
        ret
endfunc
