/*
 * Copyright (c) 2018 Clément Bœsch <u pkh me>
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

// Telescoping integral image recurrence (exact in uint32_t mod 2^32):
//   dst[x0 + k] = R + dst_top[x0 + k] + sum_{i=0..k} (s1[x0 + i] - s2[x0 + i])^2
// where R = dst[x0 - 1] - dst_top[x0 - 1] (mod 2^32), updated per 16px chunk by
//   R_next = R + sum_{i=0..15} d[x0 + i]^2  (single 2-cycle loop-carried add!).
function ff_compute_safe_ssd_integral_image_neon, export=1
        movi            v26.4s, #0                                      // zero vector for prefix-sum shifts
        sub             x3, x3, w6, uxtw                                // s1 padding (s1_linesize - w)
        sub             x5, x5, w6, uxtw                                // s2 padding (s2_linesize - w)
        sub             x9, x0, w1, uxtw #2                             // dst_top
        sub             x1, x1, w6, uxtw                                // dst padding (dst_linesize_32 - w)
        lsl             x1, x1, #2                                      // dst padding expressed in bytes
1:      mov             w10, w6                                         // width copy for each line
        ldr             w8,  [x0, #-4]                                  // dst[-1]
        ldr             w11, [x9, #-4]                                  // dst_top[-1]
        sub             w8,  w8, w11                                    // R = dst[-1] - dst_top[-1] (mod 2^32)
        dup             v24.4s, w8                                      // running base {R, R, R, R}
2:      ldr             q0, [x2], #16                                   // s1[x + 0..15]
        ldr             q1, [x4], #16                                   // s2[x + 0..15]
        ldp             q16, q17, [x9], #32                             // dst_top[x + 0..7]
        ldp             q18, q19, [x9], #32                             // dst_top[x + 8..15]
        uabd            v0.16b, v0.16b, v1.16b                          // |s1 - s2| in [0..255]
        umull           v2.8h,  v0.8b,  v0.8b                           // d[0..7]^2  in [0..65025]
        umull2          v3.8h,  v0.16b, v0.16b                          // d[8..15]^2 in [0..65025]
        uxtl            v4.4s,  v2.4h                                   // d[0..3]^2
        uxtl2           v5.4s,  v2.8h                                   // d[4..7]^2
        uxtl            v6.4s,  v3.4h                                   // d[8..11]^2
        uxtl2           v7.4s,  v3.8h                                   // d[12..15]^2
        // 4 parallel 4-element Hillis-Steele prefix sums (step 1: +1 elem)
        ext             v20.16b, v26.16b, v4.16b, #12
        ext             v21.16b, v26.16b, v5.16b, #12
        ext             v22.16b, v26.16b, v6.16b, #12
        ext             v23.16b, v26.16b, v7.16b, #12
        add             v4.4s, v4.4s, v20.4s
        add             v5.4s, v5.4s, v21.4s
        add             v6.4s, v6.4s, v22.4s
        add             v7.4s, v7.4s, v23.4s
        // Step 2: +2 elems
        ext             v20.16b, v26.16b, v4.16b, #8
        ext             v21.16b, v26.16b, v5.16b, #8
        ext             v22.16b, v26.16b, v6.16b, #8
        ext             v23.16b, v26.16b, v7.16b, #8
        add             v4.4s, v4.4s, v20.4s                            // local prefix p0
        add             v5.4s, v5.4s, v21.4s                            // local prefix p1
        add             v6.4s, v6.4s, v22.4s                            // local prefix p2
        add             v7.4s, v7.4s, v23.4s                            // local prefix p3
        // Combine 4-lane totals off the critical path of v24
        dup             v20.4s, v4.s[3]                                 // s0
        dup             v21.4s, v5.s[3]                                 // s1
        dup             v22.4s, v6.s[3]                                 // s2
        dup             v23.4s, v7.s[3]                                 // s3
        add             v21.4s, v20.4s, v21.4s                          // s01 = s0 + s1
        add             v23.4s, v22.4s, v23.4s                          // s23 = s2 + s3
        add             v5.4s,  v5.4s,  v20.4s                          // p1 + s0
        add             v22.4s, v21.4s, v22.4s                          // s012 = s01 + s2
        add             v25.4s, v21.4s, v23.4s                          // tot = s01 + s23
        add             v6.4s,  v6.4s,  v21.4s                          // p2 + s01
        add             v7.4s,  v7.4s,  v22.4s                          // p3 + s012
        // Apply base R and dst_top; advance R by chunk total (only loop-carried dep!)
        add             v16.4s, v16.4s, v24.4s
        add             v17.4s, v17.4s, v24.4s
        add             v18.4s, v18.4s, v24.4s
        add             v19.4s, v19.4s, v24.4s
        add             v24.4s, v24.4s, v25.4s
        add             v16.4s, v16.4s, v4.4s
        add             v17.4s, v17.4s, v5.4s
        add             v18.4s, v18.4s, v6.4s
        add             v19.4s, v19.4s, v7.4s
        stp             q16, q17, [x0], #32
        stp             q18, q19, [x0], #32
        subs            w10, w10, #16                                   // width dec
        b.ne            2b                                              // loop til next line
        add             x2, x2, x3                                      // skip to next line (s1)
        add             x4, x4, x5                                      // skip to next line (s2)
        add             x0, x0, x1                                      // skip to next line (dst)
        add             x9, x9, x1                                      // skip to next line (dst_top)
        subs            w7, w7, #1                                      // height dec
        b.ne            1b
        ret
endfunc

function ff_compute_weights_line_neon, export=1
        // x0 = iia, x1 = iib, x2 = iid, x3 = iie
        // x4 = src, x5 = total_weight, x6 = sum, x7 = weight_lut
        // stack: [sp+0] = max_meaningful_diff, [sp+8] = startx, [sp+16] = endx

        ldr             w13, [sp, #0]                  // max_meaningful_diff
        ldr             w9,  [sp, #8]                   // startx
        ldr             w10, [sp, #16]                  // endx

        cmp             w9, w10
        b.ge            9f                              // if startx >= endx return

        // Offset pointers
        lsl             x11, x9, #2                     // startx * 4 (for uint32/float)
        add             x0, x0, x11                     // iia += startx
        add             x1, x1, x11                     // iib += startx
        add             x2, x2, x11                     // iid += startx
        add             x3, x3, x11                     // iie += startx
        add             x5, x5, x11                     // total_weight += startx
        add             x6, x6, x11                     // sum += startx

        // src is uint8, so offset is just startx
        add             x4, x4, x9                      // src += startx

        dup             v7.4s, w13                      // v7 = max_meaningful_diff (for vector ops)

        sub             w10, w10, w9                    // count = endx - startx

1:      // Main loop
        cmp             w10, #4
        b.lt            2f                              // Handle leftovers

        // Load integral image values
        ld1             {v0.4s}, [x0], #16              // iia
        ld1             {v1.4s}, [x1], #16              // iib
        ld1             {v2.4s}, [x2], #16              // iid
        ld1             {v3.4s}, [x3], #16              // iie

        // diff = a - b + e - d = e - d - b + a
        sub             v0.4s, v0.4s, v1.4s             // v0 = a - b
        sub             v3.4s, v3.4s, v2.4s             // v3 = e - d
        add             v3.4s, v3.4s, v0.4s             // v3 = diff (a - b + e - d)

        // min(diff, max)
        umin            v3.4s, v3.4s, v7.4s

        // Schedule independent loads early
        ld1             {v0.4s}, [x5]                   // v0 = total_weight
        ld1             {v1.s}[0], [x4], #4             // v1 = src pixels (low 4 bytes)
        ld1             {v2.4s}, [x6]                   // v2 = sum

        // Move to scalar registers to address lut
        mov             w8,  v3.s[0]
        mov             w9,  v3.s[1]
        mov             w11, v3.s[2]
        mov             w12, v3.s[3]

        // Load 4 float weights using scalar registers
        // Interleave with src conversion to hide latency
        ldr             s3, [x7, w8, uxtw #2]           // w0 -> v3.s[0] (v3 is now free)
        ldr             s4, [x7, w9, uxtw #2]           // w1 -> v4.s[0]
        ldr             s5, [x7, w11, uxtw #2]          // w2 -> v5.s[0]
        ldr             s6, [x7, w12, uxtw #2]          // w3 -> v6.s[0]

        // Convert src pixels to float (independent of weights)
        uxtl            v1.8h, v1.8b
        uxtl            v1.4s, v1.4h
        ucvtf           v1.4s, v1.4s

        // Merge weights into v3.4s
        trn1            v3.2s, v3.2s, v4.2s             // v3 = [w0, w1, ?, ?]
        trn1            v5.2s, v5.2s, v6.2s             // v5 = [w2, w3, ?, ?]
        trn1            v3.2d, v3.2d, v5.2d             // v3 = [w0, w1, w2, w3]

        // Update total_weight and sum
        fadd            v0.4s, v0.4s, v3.4s             // total_weight += weight
        fmla            v2.4s, v1.4s, v3.4s             // sum += src * weight

        // Store back
        st1             {v0.4s}, [x5], #16
        st1             {v2.4s}, [x6], #16

        sub             w10, w10, #4
        b               1b

2:      // Leftovers
        cmp             w10, #0
        b.le            9f

        // Single pixel handling
        ldr             w8,  [x0], #4                   // iia (reuse w8)
        ldr             w9,  [x1], #4                   // iib (reuse w9)
        ldr             w11, [x2], #4                   // iid (reuse w11)
        ldr             w12, [x3], #4                   // iie (reuse w12)

        sub             w12, w12, w11
        sub             w12, w12, w9
        add             w12, w12, w8

        // min (unsigned comparison) - use preloaded w13
        cmp             w12, w13
        csel            w12, w12, w13, ls               // unsigned lower or same

        // Load weight
        ldr             s0, [x7, w12, uxtw #2]

        // Load src
        ldrb            w8, [x4], #1                    // src (reuse w8)
        ucvtf           s1, w8

        // Load acc
        ldr             s2, [x5]
        ldr             s3, [x6]

        fadd            s2, s2, s0
        fmadd           s3, s1, s0, s3

        str             s2, [x5], #4
        str             s3, [x6], #4

        sub             w10, w10, #1
        b               2b

9:      ret
endfunc
