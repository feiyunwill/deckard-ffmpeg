/*
 * Copyright (c) 2024 Zhao Zhili <quinkblack@foxmail.com>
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

.macro alf_luma_filter_pixel index, pix_size, addr1, addr2, offset1, offset2
    .if \pix_size == 1
        ldur            d3, [\addr1, #\offset1]
        ldur            d4, [\addr2, #\offset2]
        uxtl            v6.8h, v3.8b
        uxtl            v7.8h, v4.8b
    .else
        ldur            q6, [\addr1, #(2*\offset1)]
        ldur            q7, [\addr2, #(2*\offset2)]
    .endif
    .if \index < 8
        dup             v17.4h, v0.h[\index]        // clip_L
        dup             v26.4h, v22.h[\index]       // clip_R
    .else
        dup             v17.4h, v0.h[\index - 8]
        dup             v26.4h, v22.h[\index - 8]
    .endif
        ins             v17.d[1], v26.d[0]
        neg             v18.8h, v17.8h              // -clip

        sub             v6.8h, v6.8h, v5.8h
        sub             v7.8h, v7.8h, v5.8h
        smin            v6.8h, v6.8h, v17.8h
        smin            v7.8h, v7.8h, v17.8h
        smax            v6.8h, v6.8h, v18.8h
        smax            v7.8h, v7.8h, v18.8h
        add             v6.8h, v6.8h, v7.8h
    .if \index < 8
        smlal           v20.4s, v6.4h, v1.h[\index]
        smlal2          v21.4s, v6.8h, v2.h[\index]
    .else
        smlal           v20.4s, v6.4h, v1.h[\index - 8]
        smlal2          v21.4s, v6.8h, v2.h[\index - 8]
    .endif
.endm

/* x0: dst
 * x1: pp
 * x2: filter
 * x3: clip
 * w4: is_near_vb
 * w5: pix_max
 */
.macro alf_filter_luma_kernel, pix_size
        dst             .req x0
        pp              .req x1
        filter          .req x2
        clip            .req x3
        is_near_vb      .req w4
        pix_max         .req w5
    .if \pix_size > 1
        dup             v25.8h, pix_max             // pix_max
    .endif
        ldr             q0, [clip]                  // clip_L[0..7]
        ldr             q1, [filter]                // filter_L[0..7]
        ldur            q22, [clip, #24]            // clip_R[0..7]
        ldur            q2, [filter, #24]           // filter_R[0..7]

        ldr             x5, [pp]                    // x5: p0
        ldr             x6, [pp, #(5*8)]            // x6: p5
        ldr             x7, [pp, #(6*8)]            // x7: p6

    .if \pix_size == 1
        ldr             d3, [x5]                    // curr
    .else
        ldr             q5, [x5]                    // curr
    .endif
        movi            v20.4s, #64
        cbz             is_near_vb, 1f
        movi            v20.4s, #2, lsl #8          // 512
1:
    .if \pix_size == 1
        uxtl            v5.8h, v3.8b
    .endif
        mov             v21.16b, v20.16b
        ldr             x8, [pp, #(3*8)]            // p3
        ldr             x9, [pp, #(4*8)]            // p4
        alf_luma_filter_pixel 0, \pix_size, x6, x7, 0, 0

        ldr             x6, [pp, #(1*8)]            // p1
        ldr             x7, [pp, #(2*8)]            // p2
        alf_luma_filter_pixel 1, \pix_size, x8, x9, 1, -1
        alf_luma_filter_pixel 2, \pix_size, x8, x9, 0, 0
        alf_luma_filter_pixel 3, \pix_size, x8, x9, -1, 1

        alf_luma_filter_pixel 4, \pix_size, x6, x7, 2, -2
        alf_luma_filter_pixel 5, \pix_size, x6, x7, 1, -1
        alf_luma_filter_pixel 6, \pix_size, x6, x7, 0, 0
        alf_luma_filter_pixel 7, \pix_size, x6, x7, -1, 1

        ldr             d0, [clip, #16]             // clip_L[8..11]
        ldr             d1, [filter, #16]           // filter_L[8..11]
        ldr             d22, [clip, #40]            // clip_R[8..11]
        ldr             d2, [filter, #40]           // filter_R[8..11]

        alf_luma_filter_pixel 8, \pix_size, x6, x7, -2, 2
        alf_luma_filter_pixel 9, \pix_size, x5, x5, 3, -3
        alf_luma_filter_pixel 10, \pix_size, x5, x5, 2, -2
        alf_luma_filter_pixel 11, \pix_size, x5, x5, 1, -1

        cbz             is_near_vb, 2f
        sshr            v20.4s, v20.4s, #10
        sshr            v21.4s, v21.4s, #10
        b               3f
2:
        sshr            v20.4s, v20.4s, #7
        sshr            v21.4s, v21.4s, #7
3:
        uxtl            v22.4s, v5.4h
        uxtl2           v23.4s, v5.8h
        add             v20.4s, v20.4s, v22.4s
        add             v21.4s, v21.4s, v23.4s
        sqxtun          v20.4h, v20.4s
        sqxtun2         v20.8h, v21.4s
    .if \pix_size == 1
        sqxtun          v20.8b, v20.8h
        str             d20, [dst]
    .else
        umin            v20.8h, v20.8h, v25.8h
        str             q20, [dst]
    .endif
        ret

        .unreq          dst
        .unreq          pp
        .unreq          filter
        .unreq          clip
        .unreq          is_near_vb
        .unreq          pix_max
.endm

// Single row update inside 4-row concurrent 8x4 luma block filter
.macro luma4_row_tap pix_size, fL, fR, idx, curr, slo, shi, pa, pb, off1, off2, ta, tb
    .if \pix_size == 1
        ldur            d\ta, [\pa, #\off1]
        ldur            d\tb, [\pb, #\off2]
        uxtl            v\ta\().8h, v\ta\().8b
        uxtl            v\tb\().8h, v\tb\().8b
    .else
        ldur            q\ta, [\pa, #(2*\off1)]
        ldur            q\tb, [\pb, #(2*\off2)]
    .endif
        sub             v\ta\().8h, v\ta\().8h, v\curr\().8h
        sub             v\tb\().8h, v\tb\().8h, v\curr\().8h
        smin            v\ta\().8h, v\ta\().8h, v6.8h
        smin            v\tb\().8h, v\tb\().8h, v6.8h
        smax            v\ta\().8h, v\ta\().8h, v7.8h
        smax            v\tb\().8h, v\tb\().8h, v7.8h
        add             v\ta\().8h, v\ta\().8h, v\tb\().8h
        smlal           v\slo\().4s, v\ta\().4h, \fL\().h[\idx]
        smlal2          v\shi\().4s, v\ta\().8h, \fR\().h[\idx]
.endm

// All 4 rows of an 8x4 block for one ALF tap: builds clip/-clip ONCE, indexed filter smlal/smlal2
.macro luma4_tap pix_size, fL, fR, idx, r0a, r0b, r1a, r1b, r2a, r2b, r3a, r3b, off1, off2
        dup             v6.4h, v4.h[\idx]
        dup             v7.4h, v5.h[\idx]
        ins             v6.d[1], v7.d[0]            // [clip_L[idx] x4, clip_R[idx] x4]
        neg             v7.8h, v6.8h                // [-clip_L[idx] x4, -clip_R[idx] x4]
        luma4_row_tap   \pix_size, \fL, \fR, \idx, 16, 20, 21, \r0a, \r0b, \off1, \off2, 28, 29
        luma4_row_tap   \pix_size, \fL, \fR, \idx, 17, 22, 23, \r1a, \r1b, \off1, \off2, 30, 31
        luma4_row_tap   \pix_size, \fL, \fR, \idx, 18, 24, 25, \r2a, \r2b, \off1, \off2, 28, 29
        luma4_row_tap   \pix_size, \fL, \fR, \idx, 19, 26, 27, \r3a, \r3b, \off1, \off2, 30, 31
.endm

/* void ff_vvc_alf_filter_luma_far_band_{8,10,12}_neon(
 *     uint8_t *dst, ptrdiff_t dst_stride, const uint8_t *src, ptrdiff_t src_stride,
 *     int width, const int16_t *filter, const int16_t *clip)
 * Zero callee-saved registers, zero stack frame!
 */
.macro alf_filter_luma_far_band bit_depth, pix_size
        // x7..x9 = r[-3..-1], x2 = r[0], x10..x15 = r[1..6]
        sub             x9,  x2,  x3
        sub             x8,  x9,  x3
        sub             x7,  x8,  x3
        add             x10, x2,  x3
        add             x11, x10, x3
        add             x12, x11, x3
        add             x13, x12, x3
        add             x14, x13, x3
        add             x15, x14, x3
1:
        ldr             q0,  [x5]                   // filter_L[0..7]
        ldr             d2,  [x5, #16]              // filter_L[8..11]
        ldur            q1,  [x5, #24]              // filter_R[0..7]
        ldr             d3,  [x5, #40]              // filter_R[8..11]
        add             x5,  x5,  #48
        ldr             q4,  [x6]                   // clip_L[0..7]
        ldur            q5,  [x6, #24]              // clip_R[0..7]

    .if \pix_size == 1
        ldr             d28, [x2]
        ldr             d29, [x10]
        ldr             d30, [x11]
        ldr             d31, [x12]
        uxtl            v16.8h, v28.8b              // curr0
        uxtl            v17.8h, v29.8b              // curr1
        uxtl            v18.8h, v30.8b              // curr2
        uxtl            v19.8h, v31.8b              // curr3
    .else
        ldr             q16, [x2]                   // curr0
        ldr             q17, [x10]                  // curr1
        ldr             q18, [x11]                  // curr2
        ldr             q19, [x12]                  // curr3
    .endif

        movi            v20.4s, #64
        movi            v21.4s, #64
        movi            v22.4s, #64
        movi            v23.4s, #64
        movi            v24.4s, #64
        movi            v25.4s, #64
        movi            v26.4s, #64
        movi            v27.4s, #64

        // Tap 0: (p5, 0), (p6, 0) -> (r[i+3], r[i-3])
        luma4_tap \pix_size, v0, v1, 0, x12, x7,  x13, x8,  x14, x9,  x15, x2,   0,  0
        // Taps 1..3: (p3, +1/0/-1), (p4, -1/0/+1) -> (r[i+2], r[i-2])
        luma4_tap \pix_size, v0, v1, 1, x11, x8,  x12, x9,  x13, x2,  x14, x10,  1, -1
        luma4_tap \pix_size, v0, v1, 2, x11, x8,  x12, x9,  x13, x2,  x14, x10,  0,  0
        luma4_tap \pix_size, v0, v1, 3, x11, x8,  x12, x9,  x13, x2,  x14, x10, -1,  1
        // Taps 4..7: (p1, +2/+1/0/-1), (p2, -2/-1/0/+1) -> (r[i+1], r[i-1])
        luma4_tap \pix_size, v0, v1, 4, x10, x9,  x11, x2,  x12, x10, x13, x11,  2, -2
        luma4_tap \pix_size, v0, v1, 5, x10, x9,  x11, x2,  x12, x10, x13, x11,  1, -1
        luma4_tap \pix_size, v0, v1, 6, x10, x9,  x11, x2,  x12, x10, x13, x11,  0,  0
        luma4_tap \pix_size, v0, v1, 7, x10, x9,  x11, x2,  x12, x10, x13, x11, -1,  1

        ldr             d4,  [x6, #16]              // clip_L[8..11]
        ldr             d5,  [x6, #40]              // clip_R[8..11]
        add             x6,  x6,  #48

        // Tap 8: (p1, -2), (p2, +2)
        luma4_tap \pix_size, v2, v3, 0, x10, x9,  x11, x2,  x12, x10, x13, x11, -2,  2
        // Taps 9..11: (p0, +3/+2/+1), (p0, -3/-2/-1)
        luma4_tap \pix_size, v2, v3, 1, x2,  x2,  x10, x10, x11, x11, x12, x12,  3, -3
        luma4_tap \pix_size, v2, v3, 2, x2,  x2,  x10, x10, x11, x11, x12, x12,  2, -2
        luma4_tap \pix_size, v2, v3, 3, x2,  x2,  x10, x10, x11, x11, x12, x12,  1, -1

        // Finish all 4 rows in parallel
        sshr            v20.4s, v20.4s, #7
        sshr            v21.4s, v21.4s, #7
        sshr            v22.4s, v22.4s, #7
        sshr            v23.4s, v23.4s, #7
        sshr            v24.4s, v24.4s, #7
        sshr            v25.4s, v25.4s, #7
        sshr            v26.4s, v26.4s, #7
        sshr            v27.4s, v27.4s, #7

        uxtl            v0.4s,  v16.4h
        uxtl2           v1.4s,  v16.8h
        uxtl            v2.4s,  v17.4h
        uxtl2           v3.4s,  v17.8h
        uxtl            v4.4s,  v18.4h
        uxtl2           v5.4s,  v18.8h
        uxtl            v6.4s,  v19.4h
        uxtl2           v7.4s,  v19.8h

        add             v20.4s, v20.4s, v0.4s
        add             v21.4s, v21.4s, v1.4s
        add             v22.4s, v22.4s, v2.4s
        add             v23.4s, v23.4s, v3.4s
        add             v24.4s, v24.4s, v4.4s
        add             v25.4s, v25.4s, v5.4s
        add             v26.4s, v26.4s, v6.4s
        add             v27.4s, v27.4s, v7.4s

        sqxtun          v20.4h, v20.4s
        sqxtun2         v20.8h, v21.4s
        sqxtun          v22.4h, v22.4s
        sqxtun2         v22.8h, v23.4s
        sqxtun          v24.4h, v24.4s
        sqxtun2         v24.8h, v25.4s
        sqxtun          v26.4h, v26.4s
        sqxtun2         v26.8h, v27.4s

        add             x16, x0,  x1
        add             x17, x16, x1
    .if \pix_size == 1
        sqxtun          v20.8b, v20.8h
        sqxtun          v22.8b, v22.8h
        sqxtun          v24.8b, v24.8h
        sqxtun          v26.8b, v26.8h
        str             d20, [x0]
        str             d22, [x16]
        str             d24, [x17]
        add             x17, x17, x1
        str             d26, [x17]
    .else
        .if \bit_depth == 10
        mvni            v28.8h, #0xfc, lsl #8       // 1023
        .else
        mvni            v28.8h, #0xf0, lsl #8       // 4095
        .endif
        umin            v20.8h, v20.8h, v28.8h
        umin            v22.8h, v22.8h, v28.8h
        umin            v24.8h, v24.8h, v28.8h
        umin            v26.8h, v26.8h, v28.8h
        str             q20, [x0]
        str             q22, [x16]
        str             q24, [x17]
        add             x17, x17, x1
        str             q26, [x17]
    .endif

        add             x0,  x0,  #(8*\pix_size)
        add             x2,  x2,  #(8*\pix_size)
        add             x7,  x7,  #(8*\pix_size)
        add             x8,  x8,  #(8*\pix_size)
        add             x9,  x9,  #(8*\pix_size)
        add             x10, x10, #(8*\pix_size)
        add             x11, x11, #(8*\pix_size)
        add             x12, x12, #(8*\pix_size)
        add             x13, x13, #(8*\pix_size)
        add             x14, x14, #(8*\pix_size)
        add             x15, x15, #(8*\pix_size)
        subs            w4,  w4,  #8
        b.gt            1b
        ret
.endm

// Full-block VVC ALF Chroma helpers: filter[0..5] in v0.8h, clip[0..5] in v16..v21, -clip in v22..v27
.macro alf_chroma_tap16_8 k, clip_v, nclip_v, pa, pb, off1, off2
        ldur            q28, [\pa, #\off1]
        ldur            q29, [\pb, #\off2]
        uxtl            v4.8h, v28.8b
        uxtl2           v5.8h, v28.16b
        uxtl            v6.8h, v29.8b
        uxtl2           v7.8h, v29.16b
        sub             v4.8h, v4.8h, v8.8h
        sub             v6.8h, v6.8h, v8.8h
        sub             v5.8h, v5.8h, v9.8h
        sub             v7.8h, v7.8h, v9.8h
        smin            v4.8h, v4.8h, \clip_v\().8h
        smin            v6.8h, v6.8h, \clip_v\().8h
        smin            v5.8h, v5.8h, \clip_v\().8h
        smin            v7.8h, v7.8h, \clip_v\().8h
        smax            v4.8h, v4.8h, \nclip_v\().8h
        smax            v6.8h, v6.8h, \nclip_v\().8h
        smax            v5.8h, v5.8h, \nclip_v\().8h
        smax            v7.8h, v7.8h, \nclip_v\().8h
        add             v4.8h, v4.8h, v6.8h
        add             v5.8h, v5.8h, v7.8h
        smlal           v10.4s, v4.4h, v0.h[\k]
        smlal2          v11.4s, v4.8h, v0.h[\k]
        smlal           v12.4s, v5.4h, v0.h[\k]
        smlal2          v13.4s, v5.8h, v0.h[\k]
.endm

.macro alf_chroma_tap8_8 k, clip_v, nclip_v, pa, pb, off1, off2
        ldur            d28, [\pa, #\off1]
        ldur            d29, [\pb, #\off2]
        uxtl            v4.8h, v28.8b
        uxtl            v6.8h, v29.8b
        sub             v4.8h, v4.8h, v8.8h
        sub             v6.8h, v6.8h, v8.8h
        smin            v4.8h, v4.8h, \clip_v\().8h
        smin            v6.8h, v6.8h, \clip_v\().8h
        smax            v4.8h, v4.8h, \nclip_v\().8h
        smax            v6.8h, v6.8h, \nclip_v\().8h
        add             v4.8h, v4.8h, v6.8h
        smlal           v10.4s, v4.4h, v0.h[\k]
        smlal2          v11.4s, v4.8h, v0.h[\k]
.endm

.macro alf_chroma_tap4_8 k, clip_v, nclip_v, pa, pb, off1, off2
        ldur            s28, [\pa, #\off1]
        ldur            s29, [\pb, #\off2]
        uxtl            v4.8h, v28.8b
        uxtl            v6.8h, v29.8b
        sub             v4.4h, v4.4h, v8.4h
        sub             v6.4h, v6.4h, v8.4h
        smin            v4.4h, v4.4h, \clip_v\().4h
        smin            v6.4h, v6.4h, \clip_v\().4h
        smax            v4.4h, v4.4h, \nclip_v\().4h
        smax            v6.4h, v6.4h, \nclip_v\().4h
        add             v4.4h, v4.4h, v6.4h
        smlal           v10.4s, v4.4h, v0.h[\k]
.endm

.macro alf_chroma_row_8 shift
        mov             x15, x0
        mov             w16, w8
        cmp             w16, #16
        b.lt            5f
4:
        ldr             q28, [x10]
    .if \shift == 7
        movi            v10.4s, #64
        movi            v11.4s, #64
        movi            v12.4s, #64
        movi            v13.4s, #64
    .else
        movi            v10.4s, #2, lsl #8
        movi            v11.4s, #2, lsl #8
        movi            v12.4s, #2, lsl #8
        movi            v13.4s, #2, lsl #8
    .endif
        uxtl            v8.8h,  v28.8b
        uxtl2           v9.8h,  v28.16b
        alf_chroma_tap16_8 0, v16, v22, x13, x14,  0,  0
        alf_chroma_tap16_8 1, v17, v23, x11, x12,  1, -1
        alf_chroma_tap16_8 2, v18, v24, x11, x12,  0,  0
        alf_chroma_tap16_8 3, v19, v25, x11, x12, -1,  1
        alf_chroma_tap16_8 4, v20, v26, x10, x10,  2, -2
        alf_chroma_tap16_8 5, v21, v27, x10, x10,  1, -1
        sshr            v10.4s, v10.4s, #\shift
        sshr            v11.4s, v11.4s, #\shift
        sshr            v12.4s, v12.4s, #\shift
        sshr            v13.4s, v13.4s, #\shift
        uxtl            v4.4s,  v8.4h
        uxtl2           v5.4s,  v8.8h
        uxtl            v6.4s,  v9.4h
        uxtl2           v7.4s,  v9.8h
        add             v10.4s, v10.4s, v4.4s
        add             v11.4s, v11.4s, v5.4s
        add             v12.4s, v12.4s, v6.4s
        add             v13.4s, v13.4s, v7.4s
        sqxtun          v10.4h, v10.4s
        sqxtun2         v10.8h, v11.4s
        sqxtun          v12.4h, v12.4s
        sqxtun2         v12.8h, v13.4s
        sqxtun          v10.8b, v10.8h
        sqxtun2         v10.16b, v12.8h
        str             q10, [x15], #16
        add             x10, x10, #16
        add             x11, x11, #16
        add             x12, x12, #16
        add             x13, x13, #16
        add             x14, x14, #16
        subs            w16, w16, #16
        cmp             w16, #16
        b.ge            4b
5:
        cmp             w16, #8
        b.lt            6f
        ldr             d28, [x10]
    .if \shift == 7
        movi            v10.4s, #64
        movi            v11.4s, #64
    .else
        movi            v10.4s, #2, lsl #8
        movi            v11.4s, #2, lsl #8
    .endif
        uxtl            v8.8h, v28.8b
        alf_chroma_tap8_8 0, v16, v22, x13, x14,  0,  0
        alf_chroma_tap8_8 1, v17, v23, x11, x12,  1, -1
        alf_chroma_tap8_8 2, v18, v24, x11, x12,  0,  0
        alf_chroma_tap8_8 3, v19, v25, x11, x12, -1,  1
        alf_chroma_tap8_8 4, v20, v26, x10, x10,  2, -2
        alf_chroma_tap8_8 5, v21, v27, x10, x10,  1, -1
        sshr            v10.4s, v10.4s, #\shift
        sshr            v11.4s, v11.4s, #\shift
        uxtl            v4.4s,  v8.4h
        uxtl2           v5.4s,  v8.8h
        add             v10.4s, v10.4s, v4.4s
        add             v11.4s, v11.4s, v5.4s
        sqxtun          v10.4h, v10.4s
        sqxtun2         v10.8h, v11.4s
        sqxtun          v10.8b, v10.8h
        str             d10, [x15], #8
        add             x10, x10, #8
        add             x11, x11, #8
        add             x12, x12, #8
        add             x13, x13, #8
        add             x14, x14, #8
        sub             w16, w16, #8
6:
        cbz             w16, 7f
        ldr             s28, [x10]
    .if \shift == 7
        movi            v10.4s, #64
    .else
        movi            v10.4s, #2, lsl #8
    .endif
        uxtl            v8.8h, v28.8b
        alf_chroma_tap4_8 0, v16, v22, x13, x14,  0,  0
        alf_chroma_tap4_8 1, v17, v23, x11, x12,  1, -1
        alf_chroma_tap4_8 2, v18, v24, x11, x12,  0,  0
        alf_chroma_tap4_8 3, v19, v25, x11, x12, -1,  1
        alf_chroma_tap4_8 4, v20, v26, x10, x10,  2, -2
        alf_chroma_tap4_8 5, v21, v27, x10, x10,  1, -1
        sshr            v10.4s, v10.4s, #\shift
        uxtl            v4.4s,  v8.4h
        add             v10.4s, v10.4s, v4.4s
        sqxtun          v10.4h, v10.4s
        sqxtun          v10.8b, v10.8h
        str             s10, [x15], #4
7:
.endm

.macro alf_chroma_tap8_16 k, clip_v, nclip_v, pa, pb, off1, off2
        ldur            q4, [\pa, #(2*\off1)]
        ldur            q5, [\pb, #(2*\off2)]
        sub             v4.8h, v4.8h, v1.8h
        sub             v5.8h, v5.8h, v1.8h
        smin            v4.8h, v4.8h, \clip_v\().8h
        smin            v5.8h, v5.8h, \clip_v\().8h
        smax            v4.8h, v4.8h, \nclip_v\().8h
        smax            v5.8h, v5.8h, \nclip_v\().8h
        add             v4.8h, v4.8h, v5.8h
        smlal           v2.4s, v4.4h, v0.h[\k]
        smlal2          v3.4s, v4.8h, v0.h[\k]
.endm

.macro alf_chroma_tap4_16 k, clip_v, nclip_v, pa, pb, off1, off2
        ldur            d4, [\pa, #(2*\off1)]
        ldur            d5, [\pb, #(2*\off2)]
        sub             v4.4h, v4.4h, v1.4h
        sub             v5.4h, v5.4h, v1.4h
        smin            v4.4h, v4.4h, \clip_v\().4h
        smin            v5.4h, v5.4h, \clip_v\().4h
        smax            v4.4h, v4.4h, \nclip_v\().4h
        smax            v5.4h, v5.4h, \nclip_v\().4h
        add             v4.4h, v4.4h, v5.4h
        smlal           v2.4s, v4.4h, v0.h[\k]
.endm

.macro alf_chroma_row_16 shift
        mov             x15, x0
        mov             w16, w8
        cmp             w16, #8
        b.lt            5f
4:
        ldr             q1, [x10]
    .if \shift == 7
        movi            v2.4s, #64
        movi            v3.4s, #64
    .else
        movi            v2.4s, #2, lsl #8
        movi            v3.4s, #2, lsl #8
    .endif
        alf_chroma_tap8_16 0, v16, v22, x13, x14,  0,  0
        alf_chroma_tap8_16 1, v17, v23, x11, x12,  1, -1
        alf_chroma_tap8_16 2, v18, v24, x11, x12,  0,  0
        alf_chroma_tap8_16 3, v19, v25, x11, x12, -1,  1
        alf_chroma_tap8_16 4, v20, v26, x10, x10,  2, -2
        alf_chroma_tap8_16 5, v21, v27, x10, x10,  1, -1
        sshr            v2.4s, v2.4s, #\shift
        sshr            v3.4s, v3.4s, #\shift
        uxtl            v4.4s, v1.4h
        uxtl2           v5.4s, v1.8h
        add             v2.4s, v2.4s, v4.4s
        add             v3.4s, v3.4s, v5.4s
        sqxtun          v2.4h, v2.4s
        sqxtun2         v2.8h, v3.4s
        umin            v2.8h, v2.8h, v28.8h
        str             q2, [x15], #16
        add             x10, x10, #16
        add             x11, x11, #16
        add             x12, x12, #16
        add             x13, x13, #16
        add             x14, x14, #16
        subs            w16, w16, #8
        cmp             w16, #8
        b.ge            4b
5:
        cbz             w16, 6f
        ldr             d1, [x10]
    .if \shift == 7
        movi            v2.4s, #64
    .else
        movi            v2.4s, #2, lsl #8
    .endif
        alf_chroma_tap4_16 0, v16, v22, x13, x14,  0,  0
        alf_chroma_tap4_16 1, v17, v23, x11, x12,  1, -1
        alf_chroma_tap4_16 2, v18, v24, x11, x12,  0,  0
        alf_chroma_tap4_16 3, v19, v25, x11, x12, -1,  1
        alf_chroma_tap4_16 4, v20, v26, x10, x10,  2, -2
        alf_chroma_tap4_16 5, v21, v27, x10, x10,  1, -1
        sshr            v2.4s, v2.4s, #\shift
        uxtl            v4.4s, v1.4h
        add             v2.4s, v2.4s, v4.4s
        sqxtun          v2.4h, v2.4s
        umin            v2.4h, v2.4h, v28.4h
        str             d2, [x15], #8
6:
.endm

/* void ff_vvc_alf_filter_chroma_{8,10,12}_neon(
 *     uint8_t *dst, ptrdiff_t dst_stride, const uint8_t *src, ptrdiff_t src_stride,
 *     uint64_t dims, const int16_t *filter, const int16_t *clip, int vb_pos)
 */
.macro alf_filter_chroma_full pix_size
    .if \pix_size == 1
        stp             d8,  d9,  [sp, #-48]!
        stp             d10, d11, [sp, #16]
        stp             d12, d13, [sp, #32]
    .endif
        mov             w8,  w4                     // width
        lsr             x9,  x4,  #32               // height
        ldr             q0,  [x5]                   // filter[0..5]
        ldr             q1,  [x6]                   // clip[0..5]
        neg             v2.8h, v1.8h                // -clip[0..5]
        dup             v16.8h, v1.h[0]
        dup             v17.8h, v1.h[1]
        dup             v18.8h, v1.h[2]
        dup             v19.8h, v1.h[3]
        dup             v20.8h, v1.h[4]
        dup             v21.8h, v1.h[5]
        dup             v22.8h, v2.h[0]
        dup             v23.8h, v2.h[1]
        dup             v24.8h, v2.h[2]
        dup             v25.8h, v2.h[3]
        dup             v26.8h, v2.h[4]
        dup             v27.8h, v2.h[5]
        mov             w17, #0                     // y = 0
1:
        mov             x10, x2                     // p0
        add             x11, x10, x3                // p1 = p0 + src_stride
        sub             x12, x10, x3                // p2 = p0 - src_stride
        add             x13, x11, x3                // p3 = p1 + src_stride
        sub             x14, x12, x3                // p4 = p2 - src_stride
        sub             w15, w17, w7                // dy = y - vb_pos
        add             w16, w15, #2
        cmp             w16, #3
        b.hi            2f                          // far row (dy < -2 || dy > 1)
        add             w16, w15, #1
        cmp             w16, #1
        b.ls            8f                          // near_vb row (dy == -1 || dy == 0)
        // Outer vb boundary (dy == -2 || dy == 1): p3 = p1, p4 = p2, shift = 7
        mov             x13, x11
        mov             x14, x12
2:
    .if \pix_size == 1
        alf_chroma_row_8 7
    .else
        alf_chroma_row_16 7
    .endif
        b               3f
8:
        // Inner vb boundary (dy == -1 || dy == 0): p1 = p2 = p3 = p4 = p0, shift = 10
        mov             x11, x10
        mov             x12, x10
        mov             x13, x10
        mov             x14, x10
    .if \pix_size == 1
        alf_chroma_row_8 10
    .else
        alf_chroma_row_16 10
    .endif
3:
        add             x0,  x0,  x1                // dst += dst_stride
        add             x2,  x2,  x3                // src += src_stride
        add             w17, w17, #1
        cmp             w17, w9
        b.lt            1b
    .if \pix_size == 1
        ldp             d12, d13, [sp, #32]
        ldp             d10, d11, [sp, #16]
        ldp             d8,  d9,  [sp], #48
    .endif
        ret
.endm

function ff_alf_filter_luma_kernel_8_neon, export=1
        alf_filter_luma_kernel 1
endfunc

function ff_alf_filter_luma_kernel_12_neon, export=1
        mov             w5, #4095
        b               1f
endfunc

function ff_alf_filter_luma_kernel_10_neon, export=1
        mov             w5, #1023
1:
        alf_filter_luma_kernel 2
endfunc

function ff_vvc_alf_filter_luma_far_band_8_neon, export=1
        alf_filter_luma_far_band 8, 1
endfunc

function ff_vvc_alf_filter_luma_far_band_10_neon, export=1
        alf_filter_luma_far_band 10, 2
endfunc

function ff_vvc_alf_filter_luma_far_band_12_neon, export=1
        alf_filter_luma_far_band 12, 2
endfunc

function ff_vvc_alf_filter_chroma_8_neon, export=1
        alf_filter_chroma_full 1
endfunc

function ff_vvc_alf_filter_chroma_12_neon, export=1
        mvni            v28.8h, #0xf0, lsl #8       // 4095
        b               1f
endfunc

function ff_vvc_alf_filter_chroma_10_neon, export=1
        mvni            v28.8h, #0xfc, lsl #8       // 1023
1:
        alf_filter_chroma_full 2
endfunc

#define ALF_BLOCK_SIZE          4
#define ALF_GRADIENT_STEP       2
#define ALF_GRADIENT_BORDER     2
#define ALF_NUM_DIR             4
#define ALF_GRAD_BORDER_X2      (ALF_GRADIENT_BORDER * 2)
#define ALF_STRIDE_MUL          (ALF_GRADIENT_BORDER + 1)
#define ALF_GRAD_X_VSTEP        (ALF_GRADIENT_STEP * 8)
#define ALF_GSTRIDE_MUL         (ALF_NUM_DIR / ALF_GRADIENT_STEP)

// Shift right: equal to division by 2 (see ALF_GRADIENT_STEP)
#define ALF_GSTRIDE_XG_BYTES    (2 * ALF_NUM_DIR / ALF_GRADIENT_STEP)

#define ALF_GSTRIDE_SUB_BYTES   (2 * ((ALF_BLOCK_SIZE + ALF_GRADIENT_BORDER * 2) / ALF_GRADIENT_STEP) * ALF_NUM_DIR)

#define ALF_CLASS_INC           (ALF_GRADIENT_BORDER / ALF_GRADIENT_STEP)
#define ALF_CLASS_END           ((ALF_BLOCK_SIZE + ALF_GRADIENT_BORDER * 2) / ALF_GRADIENT_STEP)

.macro ff_alf_classify_grad pix_size
        // class_idx     .req x0
        // transpose_idx .req x1
        // _src          .req x2
        // _src_stride   .req x3
        // width         .req w4
        // height        .req w5
        // vb_pos        .req w6
        // gradient_tmp  .req x7

        mov             w16, #ALF_STRIDE_MUL
        add             w5, w5, #ALF_GRAD_BORDER_X2 // h = height + ALF_GRAD_BORDER_X2
        mul             x16, x3, x16                // ALF_STRIDE_MUL * stride
        add             w4, w4, #ALF_GRAD_BORDER_X2 // w = width + ALF_GRAD_BORDER_X2
        sub             x15, x2, x16                // src -= (ALF_STRIDE_MUL * stride)
        mov             x17, x7
    .if \pix_size == 1
        sub             x15, x15, #ALF_GRADIENT_BORDER
    .else
        sub             x15, x15, #ALF_GRAD_BORDER_X2
    .endif
        mov             w8, #0                      // y loop: y = 0
1:
        add             x16, x8, #1
        mul             x16, x16, x3
        madd            x10, x8, x3, x15            // s0 = src + y * stride
        add             x14, x16, x3
        add             x11, x15, x16               // s1
        add             x16, x14, x3
        add             x12, x15, x14               // s2
        add             x13, x15, x16               // s3

        // if (y == vb_pos): s3 = s2
        cmp             w8, w6
        add             w16, w6, #ALF_GRADIENT_BORDER
        csel            x13, x12, x13, eq
        // if (y == vb_pos + 2): s0 = s1
        cmp             w8, w16
        csel            x10, x11, x10, eq

    .if \pix_size == 1
        sub             x10, x10, #1                // s0-1
        sub             x11, x11, #2
        sub             x12, x12, #2
    .else
        sub             x10, x10, #2                // s0-1
        sub             x11, x11, #4
        sub             x12, x12, #4
    .endif

        // x loop
        mov             w9, #0
        b               11f
2:
        // Store operation starts from the second cycle
        st2             {v4.8h, v5.8h}, [x17], #32
11:
    .if \pix_size == 1
        // Load 8 pixels: s0 & s1+2
        mov             x16, #1
        mov             x14, #7
        ld1             {v0.8b}, [x10], x16         // s0-1
        ld1             {v2.8b}, [x13], x16         // s3
        ld1             {v1.8b}, [x10], x14         // s0
        ld1             {v3.8b}, [x13], x14         // s3+1
        uxtl            v16.8h, v0.8b
        uxtl            v20.8h, v1.8b
        uxtl            v28.8h, v2.8b
        uxtl            v19.8h, v3.8b

        mov             x16, #2
        mov             x14, #4
        ld1             {v0.8b}, [x11], x16         // s1-2
        ld1             {v3.8b}, [x12], x16         // s2-2
        ld1             {v1.8b}, [x11], x16         // s1
        ld1             {v4.8b}, [x12], x16         // s2
        ld1             {v2.8b}, [x11], x14         // s1+2
        ld1             {v5.8b}, [x12], x14         // s2+2
        uxtl            v17.8h, v0.8b
        uxtl            v22.8h, v1.8b
        uxtl            v26.8h, v2.8b
        uxtl            v18.8h, v3.8b
        uxtl            v24.8h, v4.8b
        uxtl            v27.8h, v5.8b
    .else
        mov             x16, #2
        mov             x14, #14
        ld1             {v16.8h}, [x10], x16        // s0-1
        ld1             {v28.8h}, [x13], x16        // s3
        ld1             {v20.8h}, [x10], x14        // s0
        ld1             {v19.8h}, [x13], x14        // s3+1

        mov             x16, #4
        mov             x14, #8
        ld1             {v17.8h}, [x11], x16        // s1-2
        ld1             {v18.8h}, [x12], x16        // s2-2
        ld1             {v22.8h}, [x11], x16        // s1
        ld1             {v24.8h}, [x12], x16        // s2
        ld1             {v26.8h}, [x11], x14        // s1+2
        ld1             {v27.8h}, [x12], x14        // s2+2
    .endif

        // Grad: Vertical & D0 (interleaved)
        trn1            v21.8h, v20.8h, v16.8h      // first abs: operand 1
        rev32           v23.8h, v22.8h              // second abs: operand 1
        trn2            v29.8h, v28.8h, v19.8h      // second abs: operand 2
        trn1            v30.8h, v22.8h, v22.8h
        trn2            v31.8h, v24.8h, v24.8h
        add             v30.8h, v30.8h, v30.8h
        add             v31.8h, v31.8h, v31.8h
        sub             v0.8h, v30.8h, v21.8h
        sub             v1.8h, v31.8h, v23.8h
        sabd            v4.8h, v0.8h, v24.8h

        // Grad: Horizontal & D1 (interleaved)
        trn2            v21.8h, v17.8h, v20.8h      // first abs: operand 1
        saba            v4.8h, v1.8h, v29.8h
        trn2            v23.8h, v22.8h, v18.8h      // first abs: operand 2
        trn1            v25.8h, v24.8h, v26.8h      // second abs: operand 1
        trn1            v29.8h, v27.8h, v28.8h      // second abs: operand 2
        sub             v0.8h, v30.8h, v21.8h
        sub             v1.8h, v31.8h, v25.8h
        add             w9, w9, #8                  // x += 8
        sabd            v5.8h, v0.8h, v23.8h
        cmp             w9, w4
        saba            v5.8h, v1.8h, v29.8h
        b.lt            2b

        add             w8, w8, #ALF_GRADIENT_STEP  // y += ALF_GRADIENT_STEP
        // 8 pixels -> 4 cycles of generic
        // 4 pixels -> paddings => half needs to be saved
        st2             {v4.4h, v5.4h}, [x17], #16
        cmp             w8, w5
        b.lt            1b
        ret
.endm

.macro ff_alf_classify_sum
        ld1             {v0.8h, v1.8h, v2.8h}, [x2], x3
        uaddw           v16.4s, v16.4s, v0.4h
        uaddw           v17.4s, v17.4s, v1.4h
        uaddw           v18.4s, v18.4s, v2.4h
        uaddw2          v16.4s, v16.4s, v0.8h
        uaddw2          v17.4s, v17.4s, v1.8h
        uaddw2          v18.4s, v18.4s, v2.8h
.endm

function ff_alf_classify_sum_neon, export=1
        // sum0          .req x0
        // sum1          .req x1
        // grad          .req x2
        // gshift        .req w3
        // steps         .req w4
        lsl             w3, w3, #1
        cmp             w4, #4
        add             w3, w3, #32

        ld1             {v0.8h, v1.8h, v2.8h}, [x2], x3
        uxtl            v16.4s, v0.4h
        uxtl            v17.4s, v1.4h
        uxtl            v18.4s, v2.4h
        uaddw2          v16.4s, v16.4s, v0.8h
        uaddw2          v17.4s, v17.4s, v1.8h
        uaddw2          v18.4s, v18.4s, v2.8h
        ff_alf_classify_sum
        ff_alf_classify_sum

        blt             60f
        ff_alf_classify_sum
60:
        add             v16.4s, v16.4s, v17.4s
        add             v18.4s, v18.4s, v17.4s
        st1             {v16.4s}, [x0]
        st1             {v18.4s}, [x1]
        ret
endfunc

function ff_alf_classify_grad_8_neon, export=1
        ff_alf_classify_grad 1
endfunc

function ff_alf_classify_grad_10_neon, export=1
endfunc

function ff_alf_classify_grad_12_neon, export=1
        ff_alf_classify_grad 2
endfunc
