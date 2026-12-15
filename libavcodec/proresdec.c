/*
 * Copyright (c) 2010-2011 Maxim Poliakovski
 * Copyright (c) 2010-2011 Elvis Presley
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

/**
 * @file
 * Known FOURCCs: 'apch' (HQ), 'apcn' (SD), 'apcs' (LT), 'apco' (Proxy), 'ap4h' (4444), 'ap4x' (4444 XQ)
 */

//#define DEBUG

#include "config_components.h"

#include "libavutil/cpu.h"
#include "libavutil/internal.h"
#include "libavutil/mem.h"
#include "libavutil/mem_internal.h"
#include "libavutil/thread.h"

#include "avcodec.h"
#include "codec_internal.h"
#include "decode.h"
#define CACHED_BITSTREAM_READER 1
#include "get_bits.h"
#include "hwaccel_internal.h"
#include "hwconfig.h"
#include "idctdsp.h"
#include "profiles.h"
#include "proresdec.h"
#include "proresdata.h"
#include "thread.h"

#define ALPHA_SHIFT_16_TO_10(alpha_val) (alpha_val >> 6)
#define ALPHA_SHIFT_8_TO_10(alpha_val)  ((alpha_val << 2) | (alpha_val >> 6))
#define ALPHA_SHIFT_16_TO_12(alpha_val) (alpha_val >> 4)
#define ALPHA_SHIFT_8_TO_12(alpha_val)  ((alpha_val << 4) | (alpha_val >> 4))

static void inline unpack_alpha(GetBitContext *gb, uint16_t *dst, int num_coeffs,
                                const int num_bits, const int decode_precision) {
    const int mask = (1 << num_bits) - 1;
    int i, idx, val, alpha_val;

    idx       = 0;
    alpha_val = mask;
    do {
        do {
            if (get_bits1(gb)) {
                val = get_bits(gb, num_bits);
            } else {
                int sign;
                val  = get_bits(gb, num_bits == 16 ? 7 : 4);
                sign = val & 1;
                val  = (val + 2) >> 1;
                if (sign)
                    val = -val;
            }
            alpha_val = (alpha_val + val) & mask;
            if (num_bits == 16) {
                if (decode_precision == 10) {
                    dst[idx++] = ALPHA_SHIFT_16_TO_10(alpha_val);
                } else { /* 12b */
                    dst[idx++] = ALPHA_SHIFT_16_TO_12(alpha_val);
                }
            } else {
                if (decode_precision == 10) {
                    dst[idx++] = ALPHA_SHIFT_8_TO_10(alpha_val);
                } else { /* 12b */
                    dst[idx++] = ALPHA_SHIFT_8_TO_12(alpha_val);
                }
            }
            if (idx >= num_coeffs)
                break;
        } while (get_bits_left(gb)>0 && get_bits1(gb));
        val = get_bits(gb, 4);
        if (!val)
            val = get_bits(gb, 11);
        if (idx + val > num_coeffs)
            val = num_coeffs - idx;
        if (num_bits == 16) {
            for (i = 0; i < val; i++) {
                if (decode_precision == 10) {
                    dst[idx++] = ALPHA_SHIFT_16_TO_10(alpha_val);
                } else { /* 12b */
                    dst[idx++] = ALPHA_SHIFT_16_TO_12(alpha_val);
                }
            }
        } else {
            for (i = 0; i < val; i++) {
                if (decode_precision == 10) {
                    dst[idx++] = ALPHA_SHIFT_8_TO_10(alpha_val);
                } else { /* 12b */
                    dst[idx++] = ALPHA_SHIFT_8_TO_12(alpha_val);
                }
            }
        }
    } while (idx < num_coeffs);
}

static void unpack_alpha_10(GetBitContext *gb, uint16_t *dst, int num_coeffs,
                            const int num_bits)
{
    if (num_bits == 16) {
        unpack_alpha(gb, dst, num_coeffs, 16, 10);
    } else { /* 8 bits alpha */
        unpack_alpha(gb, dst, num_coeffs, 8, 10);
    }
}

static void unpack_alpha_12(GetBitContext *gb, uint16_t *dst, int num_coeffs,
                            const int num_bits)
{
    if (num_bits == 16) {
        unpack_alpha(gb, dst, num_coeffs, 16, 12);
    } else { /* 8 bits alpha */
        unpack_alpha(gb, dst, num_coeffs, 8, 12);
    }
}

static AVOnce prores_lut_once = AV_ONCE_INIT;
static av_cold void prores_init_luts(void);

static av_cold int decode_init(AVCodecContext *avctx)
{
    ProresContext *ctx = avctx->priv_data;

    avctx->bits_per_raw_sample = 10;

    switch (avctx->codec_tag) {
    case MKTAG('a','p','c','o'):
        avctx->profile = AV_PROFILE_PRORES_PROXY;
        break;
    case MKTAG('a','p','c','s'):
        avctx->profile = AV_PROFILE_PRORES_LT;
        break;
    case MKTAG('a','p','c','n'):
        avctx->profile = AV_PROFILE_PRORES_STANDARD;
        break;
    case MKTAG('a','p','c','h'):
        avctx->profile = AV_PROFILE_PRORES_HQ;
        break;
    case MKTAG('a','p','4','h'):
        avctx->profile = AV_PROFILE_PRORES_4444;
        avctx->bits_per_raw_sample = 12;
        break;
    case MKTAG('a','p','4','x'):
        avctx->profile = AV_PROFILE_PRORES_XQ;
        avctx->bits_per_raw_sample = 12;
        break;
    default:
        avctx->profile = AV_PROFILE_UNKNOWN;
        av_log(avctx, AV_LOG_WARNING, "Unknown prores profile %d\n", avctx->codec_tag);
    }

    ctx->unpack_alpha = avctx->bits_per_raw_sample == 10 ?
                            unpack_alpha_10 : unpack_alpha_12;

    av_log(avctx, AV_LOG_DEBUG,
           "Auto bitdepth precision. Use %db decoding based on codec tag.\n",
           avctx->bits_per_raw_sample);

    ff_blockdsp_init(&ctx->bdsp);
    ff_proresdsp_init(&ctx->prodsp, avctx->bits_per_raw_sample);
    ff_thread_once(&prores_lut_once, prores_init_luts);

    ff_permute_scantable(ctx->progressive_scan, ff_prores_progressive_scan,
                         ctx->prodsp.idct_permutation);
    ff_permute_scantable(ctx->interlaced_scan,  ff_prores_interlaced_scan,
                         ctx->prodsp.idct_permutation);

    ctx->pix_fmt = AV_PIX_FMT_NONE;

    return 0;
}

static int decode_frame_header(ProresContext *ctx, const uint8_t *buf,
                               const int data_size, AVCodecContext *avctx)
{
    int hdr_size, width, height, flags, dimensions_changed = 0;
    int version;
    const uint8_t *ptr;
    enum AVPixelFormat pix_fmt;
    int old_frame_type = ctx->frame_type;

    hdr_size = AV_RB16(buf);
    ff_dlog(avctx, "header size %d\n", hdr_size);
    if (hdr_size > data_size) {
        av_log(avctx, AV_LOG_ERROR, "error, wrong header size\n");
        return AVERROR_INVALIDDATA;
    }

    version = AV_RB16(buf + 2);
    ff_dlog(avctx, "%.4s version %d\n", buf+4, version);
    if (version > 1) {
        av_log(avctx, AV_LOG_ERROR, "unsupported version: %d\n", version);
        return AVERROR_PATCHWELCOME;
    }

    width  = AV_RB16(buf + 8);
    height = AV_RB16(buf + 10);

    if (width != avctx->width || height != avctx->height) {
        int ret;

        av_log(avctx, AV_LOG_WARNING, "picture resolution change: %dx%d -> %dx%d\n",
               avctx->width, avctx->height, width, height);
        if ((ret = ff_set_dimensions(avctx, width, height)) < 0)
            return ret;
        dimensions_changed = 1;
    }

    ctx->frame_type = (buf[12] >> 2) & 3;
    ctx->alpha_info = buf[17] & 0xf;

    if (ctx->alpha_info > 2) {
        av_log(avctx, AV_LOG_ERROR, "Invalid alpha mode %d\n", ctx->alpha_info);
        return AVERROR_INVALIDDATA;
    }
    if (avctx->skip_alpha) ctx->alpha_info = 0;

    ff_dlog(avctx, "frame type %d\n", ctx->frame_type);

    if (ctx->frame_type == 0) {
        ctx->scan = ctx->progressive_scan; // permuted
    } else {
        ctx->scan = ctx->interlaced_scan; // permuted
        ctx->frame->flags |= AV_FRAME_FLAG_INTERLACED;
        if (ctx->frame_type == 1)
            ctx->frame->flags |= AV_FRAME_FLAG_TOP_FIELD_FIRST;
    }

    if (ctx->alpha_info) {
        if (avctx->bits_per_raw_sample == 10) {
            pix_fmt = (buf[12] & 0xC0) == 0xC0 ? AV_PIX_FMT_YUVA444P10 : AV_PIX_FMT_YUVA422P10;
        } else { /* 12b */
            pix_fmt = (buf[12] & 0xC0) == 0xC0 ? AV_PIX_FMT_YUVA444P12 : AV_PIX_FMT_YUVA422P12;
        }
    } else {
        if (avctx->bits_per_raw_sample == 10) {
            pix_fmt = (buf[12] & 0xC0) == 0xC0 ? AV_PIX_FMT_YUV444P10 : AV_PIX_FMT_YUV422P10;
        } else { /* 12b */
            pix_fmt = (buf[12] & 0xC0) == 0xC0 ? AV_PIX_FMT_YUV444P12 : AV_PIX_FMT_YUV422P12;
        }
    }

    if (pix_fmt != ctx->pix_fmt || dimensions_changed ||
        ctx->frame_type != old_frame_type) {
#define HWACCEL_MAX (CONFIG_PRORES_VIDEOTOOLBOX_HWACCEL + CONFIG_PRORES_VULKAN_HWACCEL)
#if HWACCEL_MAX
        enum AVPixelFormat pix_fmts[HWACCEL_MAX + 2], *fmtp = pix_fmts;
        int ret;

        ctx->pix_fmt = pix_fmt;

#if CONFIG_PRORES_VIDEOTOOLBOX_HWACCEL
        *fmtp++ = AV_PIX_FMT_VIDEOTOOLBOX;
#endif
#if CONFIG_PRORES_VULKAN_HWACCEL
        *fmtp++ = AV_PIX_FMT_VULKAN;
#endif
        *fmtp++ = ctx->pix_fmt;
        *fmtp = AV_PIX_FMT_NONE;

        if ((ret = ff_get_format(avctx, pix_fmts)) < 0)
            return ret;

        avctx->pix_fmt = ret;
#else
        avctx->pix_fmt = ctx->pix_fmt = pix_fmt;
#endif
    }

    avctx->color_primaries = buf[14];
    avctx->color_trc       = buf[15];
    avctx->colorspace      = buf[16];
    avctx->color_range     = AVCOL_RANGE_MPEG;

    ptr   = buf + 20;
    flags = buf[19];
    ff_dlog(avctx, "flags %x\n", flags);

    if (flags & 2) {
        if(buf + data_size - ptr < 64) {
            av_log(avctx, AV_LOG_ERROR, "Header truncated\n");
            return AVERROR_INVALIDDATA;
        }
        ff_permute_scantable(ctx->qmat_luma, ctx->prodsp.idct_permutation, ptr);
        ptr += 64;
    } else {
        memset(ctx->qmat_luma, 4, 64);
    }

    if (flags & 1) {
        if(buf + data_size - ptr < 64) {
            av_log(avctx, AV_LOG_ERROR, "Header truncated\n");
            return AVERROR_INVALIDDATA;
        }
        ff_permute_scantable(ctx->qmat_chroma, ctx->prodsp.idct_permutation, ptr);
    } else {
        memcpy(ctx->qmat_chroma, ctx->qmat_luma, 64);
    }

    return hdr_size;
}

static int decode_picture_header(AVCodecContext *avctx, const uint8_t *buf, const int buf_size)
{
    ProresContext *ctx = avctx->priv_data;
    int i, hdr_size, slice_count;
    unsigned pic_data_size;
    int log2_slice_mb_width, log2_slice_mb_height;
    int slice_mb_count, mb_x, mb_y;
    const uint8_t *data_ptr, *index_ptr;

    hdr_size = buf[0] >> 3;
    if (hdr_size < 8 || hdr_size > buf_size) {
        av_log(avctx, AV_LOG_ERROR, "error, wrong picture header size\n");
        return AVERROR_INVALIDDATA;
    }

    pic_data_size = AV_RB32(buf + 1);
    if (pic_data_size > buf_size) {
        av_log(avctx, AV_LOG_ERROR, "error, wrong picture data size\n");
        return AVERROR_INVALIDDATA;
    }

    log2_slice_mb_width  = buf[7] >> 4;
    log2_slice_mb_height = buf[7] & 0xF;
    if (log2_slice_mb_width > 3 || log2_slice_mb_height) {
        av_log(avctx, AV_LOG_ERROR, "unsupported slice resolution: %dx%d\n",
               1 << log2_slice_mb_width, 1 << log2_slice_mb_height);
        return AVERROR_INVALIDDATA;
    }

    ctx->slice_mb_width  = 1 << log2_slice_mb_width;
    ctx->slice_mb_height = 1 << log2_slice_mb_height;

    ctx->mb_width  = (avctx->width  + 15) >> 4;
    if (ctx->frame_type)
        ctx->mb_height = (avctx->height + 31) >> 5;
    else
        ctx->mb_height = (avctx->height + 15) >> 4;

    // QT ignores the written value
    // slice_count = AV_RB16(buf + 5);
    slice_count = ctx->mb_height * ((ctx->mb_width >> log2_slice_mb_width) +
                                    av_popcount(ctx->mb_width & ctx->slice_mb_width - 1));

    if (ctx->slice_count != slice_count || !ctx->slices) {
        av_freep(&ctx->slices);
        ctx->slice_count = 0;
        ctx->slices = av_calloc(slice_count, sizeof(*ctx->slices));
        if (!ctx->slices)
            return AVERROR(ENOMEM);
        ctx->slice_count = slice_count;
    }

    if (!slice_count)
        return AVERROR(EINVAL);

    if (hdr_size + slice_count*2 > buf_size) {
        av_log(avctx, AV_LOG_ERROR, "error, wrong slice count\n");
        return AVERROR_INVALIDDATA;
    }

    // parse slice information
    index_ptr = buf + hdr_size;
    data_ptr  = index_ptr + slice_count*2;

    slice_mb_count = ctx->slice_mb_width;
    mb_x = 0;
    mb_y = 0;

    for (i = 0; i < slice_count; i++) {
        SliceContext *slice = &ctx->slices[i];

        slice->data = data_ptr;
        data_ptr += AV_RB16(index_ptr + i*2);

        while (ctx->mb_width - mb_x < slice_mb_count)
            slice_mb_count >>= 1;

        slice->mb_x = mb_x;
        slice->mb_y = mb_y;
        slice->mb_count = slice_mb_count;
        slice->data_size = data_ptr - slice->data;

        if (slice->data_size < 6) {
            av_log(avctx, AV_LOG_ERROR, "error, wrong slice data size\n");
            return AVERROR_INVALIDDATA;
        }

        mb_x += slice_mb_count;
        if (mb_x == ctx->mb_width) {
            slice_mb_count = ctx->slice_mb_width;
            mb_x = 0;
            mb_y++;
        }
        if (data_ptr > buf + buf_size) {
            av_log(avctx, AV_LOG_ERROR, "error, slice out of bounds\n");
            return AVERROR_INVALIDDATA;
        }
    }

    if (mb_x || mb_y != ctx->mb_height) {
        av_log(avctx, AV_LOG_ERROR, "error wrong mb count y %d h %d\n",
               mb_y, ctx->mb_height);
        return AVERROR_INVALIDDATA;
    }

    return pic_data_size;
}

#define TOSIGNED(x) (((x) >> 1) ^ (-((x) & 1)))

#define FIRST_DC_CB 0xB8

/* Unique DC codebooks: dc_codebook[7] = { 0x04, 0x28, 0x28, 0x4D, 0x4D, 0x70, 0x70 } */
static const uint8_t dc_cb_code[4]   = { 0x04, 0x28, 0x4D, 0x70 };
static const uint8_t dc_to_cb_idx[7] = { 0, 1, 1, 2, 2, 3, 3 };

/* Unique AC codebooks for adaptive run/level switching:
 * run_to_cb[16] = { 0x06, 0x06, 0x05, 0x05, 0x04, 0x29, 0x29, 0x29, 0x29, 0x28, 0x28, 0x28, 0x28, 0x28, 0x28, 0x4C }
 * lev_to_cb[10] = { 0x04, 0x0A, 0x05, 0x06, 0x04, 0x28, 0x28, 0x28, 0x28, 0x4C }
 */
static const uint8_t ac_cb_code[7]    = { 0x04, 0x05, 0x06, 0x0A, 0x28, 0x29, 0x4C };
static const uint8_t run_to_cb_idx[16] = { 2, 2, 1, 1, 0, 5, 5, 5, 5, 4, 4, 4, 4, 4, 4, 6 };
static const uint8_t lev_to_cb_idx[10] = { 0, 3, 1, 2, 0, 4, 4, 4, 4, 6 };

/* L1-resident lookup tables (~18 KB active working set):
 * - prores_ac_run_lut[cb][byte]:  bits[3:0] | next_cb[7:4] | (run + 1)[15:8] (0 -> q-lut)
 * - prores_ac_lev_lut[cb][10bit]: (bits+1)[3:0] | next_cb[7:4] | (int8_t)signed_level[15:8] (0 -> q-lut)
 * - prores_dc_lut[cb][byte]:      bits[3:0] | next_cb[7:4] | code[15:8]      (0 -> slow)
 * - prores_run_q_lut[cb][idx]:    bits[7:0] | (int8_t)bias[15:8], indexed by av_log2(hi32)
 * - prores_lev_q_lut[cb][idx]:    bits[7:0] | (int8_t)(bias+1)[15:8], indexed by av_log2(hi32)
 */
static uint16_t prores_ac_run_lut[7][256];
static uint16_t prores_ac_lev_lut[7][1024];
static uint16_t prores_dc_lut[4][256];
static uint16_t prores_run_q_lut[7][32];
static uint16_t prores_lev_q_lut[7][32];
static uint16_t prores_scatter5[2][2][2048];
static uint16_t prores_scatter4[2][2][1024];

static av_always_inline int prores_decode_cw_slow(uint32_t buf, unsigned int codebook,
                                                  unsigned int *val_out, unsigned int *bits_out)
{
    unsigned int switch_bits =  codebook & 3;
    unsigned int rice_order  =  codebook >> 5;
    unsigned int exp_order   = (codebook >> 2) & 7;
    unsigned int q           = 31 - av_log2(buf);
    unsigned int bits, val;

    if (q > switch_bits) {
        bits = exp_order - switch_bits + (q << 1);
        if (bits > 31)
            return AVERROR_INVALIDDATA;
        val = (buf >> (32 - bits)) - (1U << exp_order) +
              ((switch_bits + 1) << rice_order);
    } else if (rice_order) {
        bits = q + 1 + rice_order;
        val = (q << rice_order) +
              ((buf >> (32 - bits)) & ((1U << rice_order) - 1));
    } else {
        bits = q + 1;
        val  = q;
    }

    *val_out  = val;
    *bits_out = bits;
    return 0;
}

static av_cold void prores_init_luts(void)
{
    unsigned c, b, idx;

    for (c = 0; c < 7; c++) {
        unsigned cb          = ac_cb_code[c];
        unsigned switch_bits = cb & 3;
        unsigned rice_order  = cb >> 5;
        unsigned exp_order   = (cb >> 2) & 7;

        for (b = 0; b < 256; b++) {
            unsigned val, bits;
            prores_ac_run_lut[c][b] = 0;
            if (!b)
                continue;
            if (prores_decode_cw_slow((uint32_t)b << 24, cb, &val, &bits) < 0)
                continue;
            if (bits <= 8) {
                unsigned next_run_cb = run_to_cb_idx[FFMIN(val, 15U)];
                prores_ac_run_lut[c][b] =
                    (uint16_t)(bits | (next_run_cb << 4) | ((val + 1) << 8));
            }
        }

        for (b = 0; b < 1024; b++) {
            unsigned val, bits;
            prores_ac_lev_lut[c][b] = 0;
            if (!b)
                continue;
            if (prores_decode_cw_slow((uint32_t)b << 22, cb, &val, &bits) < 0)
                continue;
            if (bits <= 9) {
                unsigned lev = val + 1;
                int sign_bit = (b >> (9 - bits)) & 1;
                int8_t slev  = (int8_t)(sign_bit ? -(int)lev : (int)lev);
                unsigned next_lev_cb = lev_to_cb_idx[FFMIN(lev, 9U)];
                prores_ac_lev_lut[c][b] =
                    (uint16_t)((bits + 1) | (next_lev_cb << 4) | ((uint16_t)(uint8_t)slev << 8));
            }
        }

        for (idx = 0; idx < 32; idx++) {
            unsigned q = 31 - idx;
            unsigned bits;
            int bias;

            if (q > switch_bits) {
                bits = exp_order - switch_bits + (q << 1);
                bias = (int)((switch_bits + 1) << rice_order) - (int)(1U << exp_order);
            } else {
                bits = q + 1 + rice_order;
                bias = ((int)q - 1) << rice_order;
            }
            if (bits > 31) {
                prores_run_q_lut[c][idx] = 0;
                prores_lev_q_lut[c][idx] = 0;
            } else {
                prores_run_q_lut[c][idx] =
                    (uint16_t)(bits | ((uint16_t)(uint8_t)(int8_t)bias << 8));
                prores_lev_q_lut[c][idx] =
                    (uint16_t)(bits | ((uint16_t)(uint8_t)(int8_t)(bias + 1) << 8));
            }
        }
    }

    for (c = 0; c < 4; c++) {
        unsigned cb = dc_cb_code[c];
        for (b = 0; b < 256; b++) {
            unsigned val, bits;
            prores_dc_lut[c][b] = 0;
            if (!b)
                continue;
            if (prores_decode_cw_slow((uint32_t)b << 24, cb, &val, &bits) < 0)
                continue;
            if (bits <= 8) {
                unsigned next_dc_cb = dc_to_cb_idx[FFMIN(val, 6U)];
                prores_dc_lut[c][b] =
                    (uint16_t)(bits | (next_dc_cb << 4) | (val << 8));
            }
        }
    }

    {
        static const enum idct_permutation_type perm_types[2] = {
            FF_IDCT_PERM_NONE, FF_IDCT_PERM_TRANSPOSE
        };
        for (unsigned pt = 0; pt < 2; pt++) {
            uint8_t perm[64], scan_p[64], scan_i[64];
            ff_init_scantable_permutation(perm, perm_types[pt]);
            ff_permute_scantable(scan_p, ff_prores_progressive_scan, perm);
            ff_permute_scantable(scan_i, ff_prores_interlaced_scan,  perm);
            for (unsigned pos = 0; pos < 2048; pos++) {
                prores_scatter5[pt][0][pos] = (uint16_t)(((pos & 31U) << 6) + scan_p[pos >> 5]);
                prores_scatter5[pt][1][pos] = (uint16_t)(((pos & 31U) << 6) + scan_i[pos >> 5]);
            }
            for (unsigned pos = 0; pos < 1024; pos++) {
                prores_scatter4[pt][0][pos] = (uint16_t)(((pos & 15U) << 6) + scan_p[pos >> 4]);
                prores_scatter4[pt][1][pos] = (uint16_t)(((pos & 15U) << 6) + scan_i[pos >> 4]);
            }
        }
    }
}

static av_always_inline uint32_t prores_peek32_safe(const uint8_t *buf, unsigned buf_size,
                                                    unsigned bit_idx)
{
    unsigned byte_idx = bit_idx >> 3;
    unsigned bit_off  = bit_idx & 7;
    uint64_t tmp = 0;
    unsigned rem;

    if (byte_idx + 8 <= buf_size)
        return (uint32_t)((AV_RB64(buf + byte_idx) << bit_off) >> 32);

    if (byte_idx >= buf_size)
        return 0;

    rem = buf_size - byte_idx;
    for (unsigned k = 0; k < rem; k++)
        tmp |= (uint64_t)buf[byte_idx + k] << (56 - (k << 3));
    return (uint32_t)((tmp << bit_off) >> 32);
}

static av_always_inline int decode_dc_coeffs(const uint8_t *buf, unsigned buf_size,
                                             int16_t *out, int blocks_per_slice,
                                             unsigned *pbit_idx, uint64_t *pbitbuf,
                                             unsigned *pbits_valid)
{
    const unsigned total_bits = buf_size << 3;
    const unsigned safe_limit = total_bits > 64 ? total_bits - 64 : 0;
    unsigned bit_idx = 0, bits_valid = 0, bits, code, dc_cb;
    uint64_t bitbuf = 0;
    int16_t prev_dc;
    int i, sign;

    if (safe_limit) {
        bitbuf     = AV_RB64(buf);
        bits_valid = 64;
        if (prores_decode_cw_slow((uint32_t)(bitbuf >> 32), FIRST_DC_CB, &code, &bits) < 0)
            return AVERROR_INVALIDDATA;
        bitbuf    <<= bits;
        bits_valid -= bits;
        bit_idx     = bits;
    } else {
        if (prores_decode_cw_slow(prores_peek32_safe(buf, buf_size, 0), FIRST_DC_CB, &code, &bits) < 0)
            return AVERROR_INVALIDDATA;
        bit_idx = bits;
    }

    prev_dc = TOSIGNED(code);
    out[0]  = prev_dc;
    out    += 64;

    dc_cb = 3; /* dc_to_cb_idx[5] -> 0x70 */
    sign  = 0;
    for (i = 1; i < blocks_per_slice; i++, out += 64) {
        if (bit_idx < safe_limit) {
            uint16_t e;
            if (bits_valid < 8) {
                bitbuf     = AV_RB64(buf + (bit_idx >> 3)) << (bit_idx & 7);
                bits_valid = 64 - (bit_idx & 7);
            }
            e = prores_dc_lut[dc_cb][bitbuf >> 56];
            if (e) {
                bits        = e & 0xF;
                dc_cb       = (e >> 4) & 0xF;
                code        = e >> 8;
                bitbuf    <<= bits;
                bits_valid -= bits;
                bit_idx    += bits;
            } else {
                bitbuf     = AV_RB64(buf + (bit_idx >> 3)) << (bit_idx & 7);
                bits_valid = 64 - (bit_idx & 7);
                if (prores_decode_cw_slow((uint32_t)(bitbuf >> 32), dc_cb_code[dc_cb], &code, &bits) < 0)
                    return AVERROR_INVALIDDATA;
                dc_cb       = dc_to_cb_idx[FFMIN(code, 6U)];
                bitbuf    <<= bits;
                bits_valid -= bits;
                bit_idx    += bits;
            }
        } else {
            if (prores_decode_cw_slow(prores_peek32_safe(buf, buf_size, bit_idx),
                                      dc_cb_code[dc_cb], &code, &bits) < 0)
                return AVERROR_INVALIDDATA;
            dc_cb      = dc_to_cb_idx[FFMIN(code, 6U)];
            bit_idx   += bits;
            bits_valid = 0;
        }

        if (code) sign ^= -(int)(code & 1);
        else      sign  = 0;
        prev_dc += (int16_t)((((int)(code + 1) >> 1) ^ sign) - sign);
        out[0]   = prev_dc;
    }

    *pbit_idx    = bit_idx;
    *pbitbuf     = bitbuf;
    *pbits_valid = bits_valid;
    return 0;
}

static av_always_inline int decode_ac_coeffs_resume(AVCodecContext *avctx,
                                                    const uint8_t *buf, unsigned buf_size,
                                                    unsigned bit_idx, uint64_t bitbuf,
                                                    unsigned bits_valid,
                                                    unsigned pos, unsigned run_cb, unsigned lev_cb,
                                                    int16_t *out, int log2_block_count)
{
    const ProresContext *ctx = avctx->priv_data;
    const uint8_t *const scan = ctx->scan;
    const unsigned blocks_per_slice = 1U << log2_block_count;
    const unsigned block_mask       = blocks_per_slice - 1;
    const unsigned max_coeffs       = 64U << log2_block_count;
    const unsigned total_bits       = buf_size << 3;
    const uint8_t *const safe_ptr   = buf_size > 14 ? buf + buf_size - 14 : buf;
    const uint8_t *ptr;
    int sign;

    if ((bit_idx >> 3) + 14 < buf_size) {
        ptr        = buf + (bit_idx >> 3);
        bitbuf     = AV_RB64(ptr) << (bit_idx & 7);
        ptr       += 8;
        bits_valid = 64 - (bit_idx & 7);

        while (ptr < safe_ptr) {
            uint16_t re, le;
            unsigned bits_r, bits_l;

            if (bits_valid < 18) {
                bitbuf     |= (AV_RB64(ptr) >> 24) << (24 - bits_valid);
                ptr        += 5;
                bits_valid += 40;
            }

            re = prores_ac_run_lut[run_cb][bitbuf >> 56];
            if (re) {
                bits_r      = re & 0xF;
                run_cb      = (re >> 4) & 0xF;
                pos        += re >> 8;
                bitbuf    <<= bits_r;
                bits_valid -= bits_r;
            } else {
                uint16_t qe;
                unsigned run_val;
                if (bits_valid < 32) {
                    bitbuf     |= (uint64_t)AV_RB32(ptr) << (32 - bits_valid);
                    ptr        += 4;
                    bits_valid += 32;
                }
                qe     = prores_run_q_lut[run_cb][av_log2((uint32_t)(bitbuf >> 32))];
                bits_r = qe & 0xFF;
                if (!bits_r)
                    return AVERROR_INVALIDDATA;
                run_val     = (unsigned)(bitbuf >> (64 - bits_r)) + (int8_t)(qe >> 8);
                run_cb      = run_to_cb_idx[FFMIN(run_val, 15U)];
                pos        += run_val + 1;
                bitbuf    <<= bits_r;
                bits_valid -= bits_r;
                if (bits_valid < 10) {
                    bitbuf     |= (uint64_t)AV_RB32(ptr) << (32 - bits_valid);
                    ptr        += 4;
                    bits_valid += 32;
                }
            }

            if (pos >= max_coeffs) {
                av_log(avctx, AV_LOG_ERROR, "ac tex damaged %d, %d\n", pos, max_coeffs);
                return AVERROR_INVALIDDATA;
            }

            le = prores_ac_lev_lut[lev_cb][bitbuf >> 54];
            if (le) {
                bits_l      = le & 0xF;
                lev_cb      = (le >> 4) & 0xF;
                bitbuf    <<= bits_l;
                bits_valid -= bits_l;
                out[((pos & block_mask) << 6) + scan[pos >> log2_block_count]] = (int8_t)(le >> 8);
            } else {
                uint16_t qe;
                uint32_t raw;
                unsigned lev_val;
                if (bits_valid < 32) {
                    bitbuf     |= (uint64_t)AV_RB32(ptr) << (32 - bits_valid);
                    ptr        += 4;
                    bits_valid += 32;
                }
                qe     = prores_lev_q_lut[lev_cb][av_log2((uint32_t)(bitbuf >> 32))];
                bits_l = qe & 0xFF;
                if (!bits_l)
                    return AVERROR_INVALIDDATA;
                raw         = (uint32_t)(bitbuf >> (63 - bits_l));
                lev_val     = (raw >> 1) + (int8_t)(qe >> 8);
                sign        = -(int)(raw & 1);
                bitbuf    <<= bits_l + 1;
                bits_valid -= bits_l + 1;
                lev_cb      = lev_to_cb_idx[FFMIN(lev_val, 9U)];
                out[((pos & block_mask) << 6) + scan[pos >> log2_block_count]] =
                    (int16_t)((lev_val ^ sign) - sign);
            }
        }

        bit_idx = (unsigned)((ptr - buf) << 3) - bits_valid;
    }

    for (;;) {
        int left_bits = (int)total_bits - (int)bit_idx;
        uint32_t peek;
        unsigned val, bits;

        if (left_bits <= 0)
            break;
        peek = prores_peek32_safe(buf, buf_size, bit_idx);
        if (left_bits < 32 && !(peek >> (32 - left_bits)))
            break;

        if (prores_decode_cw_slow(peek, ac_cb_code[run_cb], &val, &bits) < 0)
            return AVERROR_INVALIDDATA;
        bit_idx += bits;
        run_cb   = run_to_cb_idx[FFMIN(val, 15U)];

        pos += val + 1;
        if (pos >= max_coeffs) {
            av_log(avctx, AV_LOG_ERROR, "ac tex damaged %d, %d\n", pos, max_coeffs);
            return AVERROR_INVALIDDATA;
        }

        peek = prores_peek32_safe(buf, buf_size, bit_idx);
        if (prores_decode_cw_slow(peek, ac_cb_code[lev_cb], &val, &bits) < 0)
            return AVERROR_INVALIDDATA;
        bit_idx += bits;
        val     += 1;
        lev_cb   = lev_to_cb_idx[FFMIN(val, 9U)];

        if (bit_idx < total_bits)
            sign = -((buf[bit_idx >> 3] >> (7 - (bit_idx & 7))) & 1);
        else
            sign = 0;
        bit_idx += 1;

        out[((pos & block_mask) << 6) + scan[pos >> log2_block_count]] =
            (int16_t)((val ^ sign) - sign);
    }

    return 0;
}

static int decode_ac_coeffs(AVCodecContext *avctx, const uint8_t *buf, unsigned buf_size,
                            unsigned bit_idx, uint64_t bitbuf, unsigned bits_valid,
                            int16_t *out, int blocks_per_slice)
{
    int log2_block_count = av_log2(blocks_per_slice);
    unsigned pos = (unsigned)blocks_per_slice - 1;
    if (log2_block_count == 5)
        return decode_ac_coeffs_resume(avctx, buf, buf_size, bit_idx, bitbuf, bits_valid, pos, 0, 1, out, 5);
    if (log2_block_count == 4)
        return decode_ac_coeffs_resume(avctx, buf, buf_size, bit_idx, bitbuf, bits_valid, pos, 0, 1, out, 4);
    return decode_ac_coeffs_resume(avctx, buf, buf_size, bit_idx, bitbuf, bits_valid, pos, 0, 1, out, log2_block_count);
}

/* Interleaved dual-stream AC decoder: dispatches zero-spill BMI2 NASM kernel
 * when available (overlapping two independent streams to hide LUT-load latency),
 * falling back cleanly to single-stream C on pre-BMI2 CPUs. */
static int decode_ac_coeffs_dual(AVCodecContext *avctx,
                                 const uint8_t *buf_a, unsigned buf_size_a,
                                 unsigned bit_idx_a, int16_t *out_a,
                                 const uint8_t *buf_b, unsigned buf_size_b,
                                 unsigned bit_idx_b, int16_t *out_b,
                                 int blocks_per_slice)
{
    const ProresContext *ctx = avctx->priv_data;
    int log2_block_count = av_log2(blocks_per_slice);
    int (*dual_fn)(ProresAcDualState *st) = NULL;
    const uint16_t *scatter = NULL;
    int perm_idx = ctx->prodsp.idct_permutation_type == FF_IDCT_PERM_TRANSPOSE ? 1 :
                   ctx->prodsp.idct_permutation_type == FF_IDCT_PERM_NONE      ? 0 : -1;
    int inter = ctx->frame_type != 0;
    int ret;

    if (perm_idx >= 0) {
        if (log2_block_count == 5) {
            dual_fn = ctx->prodsp.decode_ac_dual5;
            scatter = prores_scatter5[perm_idx][inter];
        } else if (log2_block_count == 4) {
            dual_fn = ctx->prodsp.decode_ac_dual4;
            scatter = prores_scatter4[perm_idx][inter];
        }
    }

    if (dual_fn && (bit_idx_a >> 3) + 14 < buf_size_a && (bit_idx_b >> 3) + 14 < buf_size_b) {
        ProresAcDualState st;
        const uint8_t *pa = buf_a + (bit_idx_a >> 3);
        const uint8_t *pb = buf_b + (bit_idx_b >> 3);
        st.ptr_a     = pa + 8;
        st.safe_a    = buf_a + buf_size_a - 14;
        st.ptr_b     = pb + 8;
        st.safe_b    = buf_b + buf_size_b - 14;
        st.bb_a      = AV_RB64(pa) << (bit_idx_a & 7);
        st.bb_b      = AV_RB64(pb) << (bit_idx_b & 7);
        st.out_a     = out_a;
        st.out_b     = out_b;
        st.scatter   = scatter;
        st.run_lut   = &prores_ac_run_lut[0][0];
        st.lev_lut   = &prores_ac_lev_lut[0][0];
        st.run_q_lut = &prores_run_q_lut[0][0];
        st.lev_q_lut = &prores_lev_q_lut[0][0];
        st.va        = 64 - (bit_idx_a & 7);
        st.vb        = 64 - (bit_idx_b & 7);
        st.pos_a     = (unsigned)blocks_per_slice - 1;
        st.pos_b     = (unsigned)blocks_per_slice - 1;
        st.run_cb_a  = 0;
        st.lev_cb_a  = 1;
        st.run_cb_b  = 0;
        st.lev_cb_b  = 1;

        if (dual_fn(&st) < 0)
            return AVERROR_INVALIDDATA;

        bit_idx_a = (unsigned)((st.ptr_a - buf_a) << 3) - st.va;
        bit_idx_b = (unsigned)((st.ptr_b - buf_b) << 3) - st.vb;

        if (log2_block_count == 5) {
            if ((ret = decode_ac_coeffs_resume(avctx, buf_a, buf_size_a, bit_idx_a, 0, 0,
                                               st.pos_a, st.run_cb_a, st.lev_cb_a, out_a, 5)) < 0)
                return ret;
            return decode_ac_coeffs_resume(avctx, buf_b, buf_size_b, bit_idx_b, 0, 0,
                                           st.pos_b, st.run_cb_b, st.lev_cb_b, out_b, 5);
        }
        if ((ret = decode_ac_coeffs_resume(avctx, buf_a, buf_size_a, bit_idx_a, 0, 0,
                                           st.pos_a, st.run_cb_a, st.lev_cb_a, out_a, 4)) < 0)
            return ret;
        return decode_ac_coeffs_resume(avctx, buf_b, buf_size_b, bit_idx_b, 0, 0,
                                       st.pos_b, st.run_cb_b, st.lev_cb_b, out_b, 4);
    }

    if ((ret = decode_ac_coeffs(avctx, buf_a, buf_size_a, bit_idx_a, 0, 0, out_a, blocks_per_slice)) < 0)
        return ret;
    return decode_ac_coeffs(avctx, buf_b, buf_size_b, bit_idx_b, 0, 0, out_b, blocks_per_slice);
}

static void put_luma_blocks(const ProresContext *ctx, int mb_count,
                            uint16_t *dst, int dst_stride,
                            int16_t *block, const int16_t *qmat)
{
    int i;
    if (ctx->prodsp.idct_put2h) {
        /* 2 contiguous 8-row strips + in-place consume-and-zero of block[] */
        uint16_t *dst_bot = dst + 4 * dst_stride;
        for (i = 0; i < mb_count; i++)
            ctx->prodsp.idct_put2h(dst + (i << 4), dst_stride,
                                   block + (i << 8), block + (i << 8) + 64, qmat);
        for (i = 0; i < mb_count; i++)
            ctx->prodsp.idct_put2h(dst_bot + (i << 4), dst_stride,
                                   block + (i << 8) + 128, block + (i << 8) + 192, qmat);
    } else if (ctx->prodsp.idct_put2) {
        for (i = 0; i < mb_count; i++) {
            ctx->prodsp.idct_put2(dst,                dst + 8,                dst_stride, block + (0 << 6), qmat);
            ctx->prodsp.idct_put2(dst + 4*dst_stride, dst + 4*dst_stride + 8, dst_stride, block + (2 << 6), qmat);
            block += 4 * 64;
            dst += 16;
        }
    } else {
        for (i = 0; i < mb_count; i++) {
            ctx->prodsp.idct_put(dst,              dst_stride, block+(0<<6), qmat);
            ctx->prodsp.idct_put(dst             +8, dst_stride, block+(1<<6), qmat);
            ctx->prodsp.idct_put(dst+4*dst_stride  , dst_stride, block+(2<<6), qmat);
            ctx->prodsp.idct_put(dst+4*dst_stride+8, dst_stride, block+(3<<6), qmat);
            block += 4*64;
            dst += 16;
        }
    }
}

static void put_chroma_blocks(const ProresContext *ctx, int mb_count,
                              uint16_t *dst, int dst_stride,
                              int16_t *block, const int16_t *qmat,
                              int log2_blocks_per_mb)
{
    int i, j;
    if (ctx->prodsp.idct_put2h) {
        uint16_t *dst_bot = dst + 4 * dst_stride;
        if (log2_blocks_per_mb == 2) {
            for (i = 0; i < mb_count; i++)
                ctx->prodsp.idct_put2h(dst + (i << 4), dst_stride,
                                       block + (i << 8), block + (i << 8) + 128, qmat);
            for (i = 0; i < mb_count; i++)
                ctx->prodsp.idct_put2h(dst_bot + (i << 4), dst_stride,
                                       block + (i << 8) + 64, block + (i << 8) + 192, qmat);
        } else {
            for (i = 0; i + 1 < mb_count; i += 2)
                ctx->prodsp.idct_put2h(dst + (i << 3), dst_stride,
                                       block + (i << 7), block + ((i + 1) << 7), qmat);
            for (i = 0; i + 1 < mb_count; i += 2)
                ctx->prodsp.idct_put2h(dst_bot + (i << 3), dst_stride,
                                       block + (i << 7) + 64, block + ((i + 1) << 7) + 64, qmat);
            if (mb_count & 1) {
                i = mb_count - 1;
                ctx->prodsp.idct_put2(dst + (i << 3), dst_bot + (i << 3),
                                      dst_stride, block + (i << 7), qmat);
                memset(block + (i << 7), 0, 128 * sizeof(int16_t));
            }
        }
    } else if (ctx->prodsp.idct_put2) {
        for (i = 0; i < mb_count; i++) {
            for (j = 0; j < log2_blocks_per_mb; j++) {
                ctx->prodsp.idct_put2(dst, dst + 4 * dst_stride, dst_stride, block, qmat);
                block += 2 * 64;
                dst += 8;
            }
        }
    } else {
        for (i = 0; i < mb_count; i++) {
            for (j = 0; j < log2_blocks_per_mb; j++) {
                ctx->prodsp.idct_put(dst,              dst_stride, block+(0<<6), qmat);
                ctx->prodsp.idct_put(dst+4*dst_stride, dst_stride, block+(1<<6), qmat);
                block += 2*64;
                dst += 8;
            }
        }
    }
}

static int decode_slice_luma(AVCodecContext *avctx, SliceContext *slice,
                             uint16_t *dst, int dst_stride,
                             const uint8_t *buf, unsigned buf_size,
                             const int16_t *qmat)
{
    const ProresContext *ctx = avctx->priv_data;
    LOCAL_ALIGNED_32(int16_t, blocks, [8*4*64]);
    int blocks_per_slice = slice->mb_count<<2;
    unsigned bit_idx, bits_valid;
    uint64_t bitbuf;
    int ret;

    memset(blocks, 0, (size_t)blocks_per_slice * 64 * sizeof(int16_t));

    if ((ret = decode_dc_coeffs(buf, buf_size, blocks, blocks_per_slice,
                                &bit_idx, &bitbuf, &bits_valid)) < 0)
        return ret;
    if ((ret = decode_ac_coeffs(avctx, buf, buf_size, bit_idx, bitbuf, bits_valid,
                                blocks, blocks_per_slice)) < 0)
        return ret;

    put_luma_blocks(ctx, slice->mb_count, dst, dst_stride, blocks, qmat);
    return 0;
}

static int decode_slice_chroma(AVCodecContext *avctx, SliceContext *slice,
                               uint16_t *dst, int dst_stride,
                               const uint8_t *buf, unsigned buf_size,
                               const int16_t *qmat, int log2_blocks_per_mb)
{
    const ProresContext *ctx = avctx->priv_data;
    LOCAL_ALIGNED_32(int16_t, blocks, [8*4*64]);
    int blocks_per_slice = slice->mb_count << log2_blocks_per_mb;
    int ret;

    memset(blocks, 0, (size_t)blocks_per_slice * 64 * sizeof(int16_t));

    /* Some encodes have empty chroma scans to simulate grayscale */
    if (buf_size) {
        unsigned bit_idx, bits_valid;
        uint64_t bitbuf;

        if ((ret = decode_dc_coeffs(buf, buf_size, blocks, blocks_per_slice,
                                    &bit_idx, &bitbuf, &bits_valid)) < 0)
            return ret;
        if ((ret = decode_ac_coeffs(avctx, buf, buf_size, bit_idx, bitbuf, bits_valid,
                                    blocks, blocks_per_slice)) < 0)
            return ret;
    }

    put_chroma_blocks(ctx, slice->mb_count, dst, dst_stride, blocks, qmat, log2_blocks_per_mb);
    return 0;
}

static int decode_slice_chroma_dual_buf(AVCodecContext *avctx, SliceContext *slice,
                                        uint16_t *dst_u, uint16_t *dst_v, int dst_stride,
                                        const uint8_t *buf_u, unsigned u_size,
                                        const uint8_t *buf_v, unsigned v_size,
                                        const int16_t *qmat, int log2_blocks_per_mb,
                                        int16_t *blocks_u, int16_t *blocks_v)
{
    const ProresContext *ctx = avctx->priv_data;
    int blocks_per_slice = slice->mb_count << log2_blocks_per_mb;
    unsigned bit_idx_u, bit_idx_v, valid_u, valid_v;
    uint64_t bb_u, bb_v;
    int ret;

    if (!u_size || !v_size) {
        if ((ret = decode_slice_chroma(avctx, slice, dst_u, dst_stride, buf_u, u_size, qmat, log2_blocks_per_mb)) < 0)
            return ret;
        return decode_slice_chroma(avctx, slice, dst_v, dst_stride, buf_v, v_size, qmat, log2_blocks_per_mb);
    }

    if (!ctx->prodsp.idct_put2h) {
        memset(blocks_u, 0, (size_t)blocks_per_slice * 64 * sizeof(int16_t));
        memset(blocks_v, 0, (size_t)blocks_per_slice * 64 * sizeof(int16_t));
    }

    if (decode_dc_coeffs(buf_u, u_size, blocks_u, blocks_per_slice, &bit_idx_u, &bb_u, &valid_u) < 0 ||
        decode_dc_coeffs(buf_v, v_size, blocks_v, blocks_per_slice, &bit_idx_v, &bb_v, &valid_v) < 0 ||
        decode_ac_coeffs_dual(avctx, buf_u, u_size, bit_idx_u, blocks_u,
                              buf_v, v_size, bit_idx_v, blocks_v, blocks_per_slice) < 0) {
        if (ctx->prodsp.idct_put2h) {
            memset(blocks_u, 0, (size_t)blocks_per_slice * 64 * sizeof(int16_t));
            memset(blocks_v, 0, (size_t)blocks_per_slice * 64 * sizeof(int16_t));
        }
        /* Preserve exact single-plane error isolation & logging on damaged slices */
        if ((ret = decode_slice_chroma(avctx, slice, dst_u, dst_stride, buf_u, u_size, qmat, log2_blocks_per_mb)) < 0)
            return ret;
        return decode_slice_chroma(avctx, slice, dst_v, dst_stride, buf_v, v_size, qmat, log2_blocks_per_mb);
    }

    put_chroma_blocks(ctx, slice->mb_count, dst_u, dst_stride, blocks_u, qmat, log2_blocks_per_mb);
    put_chroma_blocks(ctx, slice->mb_count, dst_v, dst_stride, blocks_v, qmat, log2_blocks_per_mb);
    return 0;
}

static int decode_slice_chroma_dual(AVCodecContext *avctx, SliceContext *slice,
                                    uint16_t *dst_u, uint16_t *dst_v, int dst_stride,
                                    const uint8_t *buf_u, unsigned u_size,
                                    const uint8_t *buf_v, unsigned v_size,
                                    const int16_t *qmat, int log2_blocks_per_mb)
{
    LOCAL_ALIGNED_32(int16_t, blocks_u, [8*4*64]);
    LOCAL_ALIGNED_32(int16_t, blocks_v, [8*4*64]);
    if (avctx->priv_data && ((const ProresContext *)avctx->priv_data)->prodsp.idct_put2h) {
        int blocks_per_slice = slice->mb_count << log2_blocks_per_mb;
        memset(blocks_u, 0, (size_t)blocks_per_slice * 64 * sizeof(int16_t));
        memset(blocks_v, 0, (size_t)blocks_per_slice * 64 * sizeof(int16_t));
    }
    return decode_slice_chroma_dual_buf(avctx, slice, dst_u, dst_v, dst_stride,
                                        buf_u, u_size, buf_v, v_size,
                                        qmat, log2_blocks_per_mb, blocks_u, blocks_v);
}

/**
 * Decode alpha slice plane.
 */
static void decode_slice_alpha(const ProresContext *ctx,
                               uint16_t *dst, int dst_stride,
                               const uint8_t *buf, int buf_size,
                               int blocks_per_slice)
{
    GetBitContext gb;
    int i;
    LOCAL_ALIGNED_32(int16_t, blocks, [8*4*64]);
    int16_t *block;

    memset(blocks, 0, (size_t)blocks_per_slice * 4 * 64 * sizeof(int16_t));

    init_get_bits(&gb, buf, buf_size << 3);

    if (ctx->alpha_info == 2) {
        ctx->unpack_alpha(&gb, blocks, blocks_per_slice * 4 * 64, 16);
    } else {
        ctx->unpack_alpha(&gb, blocks, blocks_per_slice * 4 * 64, 8);
    }

    block = blocks;

    for (i = 0; i < 16; i++) {
        memcpy(dst, block, 16 * blocks_per_slice * sizeof(*dst));
        dst   += dst_stride >> 1;
        block += 16 * blocks_per_slice;
    }
}

static int decode_slice_thread(AVCodecContext *avctx, void *arg, int jobnr, int threadnr)
{
    const ProresContext *ctx = avctx->priv_data;
    SliceContext *slice = &ctx->slices[jobnr];
    const uint8_t *buf = slice->data;
    AVFrame *pic = ctx->frame;
    int i, hdr_size, qscale, log2_chroma_blocks_per_mb;
    int luma_stride, chroma_stride;
    int y_data_size, u_data_size, v_data_size, a_data_size, offset;
    uint8_t *dest_y, *dest_u, *dest_v;
    LOCAL_ALIGNED_32(int16_t, qmat_luma_scaled,  [64]);
    LOCAL_ALIGNED_32(int16_t, qmat_chroma_scaled,[64]);
    int mb_x_shift;
    int ret;

    slice->ret = -1;
    //av_log(avctx, AV_LOG_INFO, "slice %d mb width %d mb x %d y %d\n",
    //       jobnr, slice->mb_count, slice->mb_x, slice->mb_y);

    // slice header
    hdr_size = buf[0] >> 3;
    qscale = av_clip(buf[1], 1, 224);
    qscale = qscale > 128 ? qscale - 96 << 2: qscale;
    y_data_size = AV_RB16(buf + 2);
    u_data_size = AV_RB16(buf + 4);
    v_data_size = slice->data_size - y_data_size - u_data_size - hdr_size;
    if (hdr_size > 7) v_data_size = AV_RB16(buf + 6);
    a_data_size = slice->data_size - y_data_size - u_data_size -
                  v_data_size - hdr_size;

    if (y_data_size < 0 || u_data_size < 0 || v_data_size < 0
        || hdr_size+y_data_size+u_data_size+v_data_size > slice->data_size){
        av_log(avctx, AV_LOG_ERROR, "invalid plane data size\n");
        return AVERROR_INVALIDDATA;
    }

    buf += hdr_size;

    {
        const uint8_t *restrict ql = ctx->qmat_luma;
        const uint8_t *restrict qc = ctx->qmat_chroma;
        for (i = 0; i < 64; i++) {
            qmat_luma_scaled  [i] = (int16_t)(ql[i] * qscale);
            qmat_chroma_scaled[i] = (int16_t)(qc[i] * qscale);
        }
    }

    if (ctx->frame_type == 0) {
        luma_stride   = pic->linesize[0];
        chroma_stride = pic->linesize[1];
    } else {
        luma_stride   = pic->linesize[0] << 1;
        chroma_stride = pic->linesize[1] << 1;
    }

    if (avctx->pix_fmt == AV_PIX_FMT_YUV444P10 || avctx->pix_fmt == AV_PIX_FMT_YUVA444P10 ||
        avctx->pix_fmt == AV_PIX_FMT_YUV444P12 || avctx->pix_fmt == AV_PIX_FMT_YUVA444P12) {
        mb_x_shift = 5;
        log2_chroma_blocks_per_mb = 2;
    } else {
        mb_x_shift = 4;
        log2_chroma_blocks_per_mb = 1;
    }

    offset = (slice->mb_y << 4) * luma_stride + (slice->mb_x << 5);
    dest_y = pic->data[0] + offset;
    dest_u = pic->data[1] + (slice->mb_y << 4) * chroma_stride + (slice->mb_x << mb_x_shift);
    dest_v = pic->data[2] + (slice->mb_y << 4) * chroma_stride + (slice->mb_x << mb_x_shift);

    if (ctx->frame_type && ctx->first_field ^ !!(ctx->frame->flags & AV_FRAME_FLAG_TOP_FIELD_FIRST)) {
        dest_y += pic->linesize[0];
        dest_u += pic->linesize[1];
        dest_v += pic->linesize[2];
        offset += pic->linesize[3];
    }

    ret = decode_slice_luma(avctx, slice, (uint16_t*)dest_y, luma_stride,
                            buf, y_data_size, qmat_luma_scaled);
    if (ret < 0)
        return ret;

    if (!(avctx->flags & AV_CODEC_FLAG_GRAY)) {
        ret = decode_slice_chroma_dual(avctx, slice, (uint16_t*)dest_u, (uint16_t*)dest_v,
                                       chroma_stride,
                                       buf + y_data_size, u_data_size,
                                       buf + y_data_size + u_data_size, v_data_size,
                                       qmat_chroma_scaled, log2_chroma_blocks_per_mb);
        if (ret < 0)
            return ret;
    }

    /* decode alpha plane if available */
    if (ctx->alpha_info && pic->data[3] && a_data_size) {
        uint8_t *dest_a = pic->data[3] + offset;
        decode_slice_alpha(ctx, (uint16_t*)dest_a, luma_stride,
                           buf + y_data_size + u_data_size + v_data_size,
                           a_data_size, slice->mb_count);
    }

    slice->ret = 0;
    return 0;
}

static int decode_slice_pair_thread(AVCodecContext *avctx, void *arg, int jobnr, int threadnr)
{
    const ProresContext *ctx = avctx->priv_data;
    int idx0 = jobnr << 1;
    int idx1 = idx0 + 1;
    SliceContext *s0, *s1;
    const uint8_t *b0, *b1;
    int h0, h1, q0, q1, y0, u0, v0, a0, y1, u1, v1, a1;
    int luma_stride, chroma_stride, mb_x_shift, log2_chroma_blocks_per_mb;
    int off0, off1, blocks_per_slice;
    uint8_t *dy0, *du0, *dv0, *dy1, *du1, *dv1;
    AVFrame *pic = ctx->frame;
    LOCAL_ALIGNED_32(int16_t, qm_l0, [64]);
    LOCAL_ALIGNED_32(int16_t, qm_c0, [64]);
    LOCAL_ALIGNED_32(int16_t, qm_l1, [64]);
    LOCAL_ALIGNED_32(int16_t, qm_c1, [64]);
    const int16_t *p_qm_l1, *p_qm_c1;
    unsigned bit_idx0, bit_idx1, valid0, valid1;
    uint64_t bb0, bb1;

    if (idx1 >= ctx->slice_count)
        return decode_slice_thread(avctx, arg, idx0, threadnr);

    s0 = &ctx->slices[idx0];
    s1 = &ctx->slices[idx1];
    if (s0->mb_count != s1->mb_count) {
        decode_slice_thread(avctx, arg, idx0, threadnr);
        return decode_slice_thread(avctx, arg, idx1, threadnr);
    }

    b0 = s0->data;
    b1 = s1->data;
    h0 = b0[0] >> 3;
    h1 = b1[0] >> 3;
    y0 = AV_RB16(b0 + 2);
    u0 = AV_RB16(b0 + 4);
    v0 = (h0 > 7) ? AV_RB16(b0 + 6) : (s0->data_size - y0 - u0 - h0);
    a0 = s0->data_size - y0 - u0 - v0 - h0;
    y1 = AV_RB16(b1 + 2);
    u1 = AV_RB16(b1 + 4);
    v1 = (h1 > 7) ? AV_RB16(b1 + 6) : (s1->data_size - y1 - u1 - h1);
    a1 = s1->data_size - y1 - u1 - v1 - h1;

    if (y0 < 0 || u0 < 0 || v0 < 0 || h0 + y0 + u0 + v0 > s0->data_size ||
        y1 < 0 || u1 < 0 || v1 < 0 || h1 + y1 + u1 + v1 > s1->data_size) {
        decode_slice_thread(avctx, arg, idx0, threadnr);
        return decode_slice_thread(avctx, arg, idx1, threadnr);
    }

    s0->ret = -1;
    s1->ret = -1;

    q0 = av_clip(b0[1], 1, 224);
    q0 = q0 > 128 ? (q0 - 96) << 2 : q0;
    q1 = av_clip(b1[1], 1, 224);
    q1 = q1 > 128 ? (q1 - 96) << 2 : q1;

    {
        const uint8_t *restrict ql = ctx->qmat_luma;
        const uint8_t *restrict qc = ctx->qmat_chroma;
        for (int i = 0; i < 64; i++) {
            qm_l0[i] = (int16_t)(ql[i] * q0);
            qm_c0[i] = (int16_t)(qc[i] * q0);
        }
        if (q1 == q0) {
            p_qm_l1 = qm_l0;
            p_qm_c1 = qm_c0;
        } else {
            for (int i = 0; i < 64; i++) {
                qm_l1[i] = (int16_t)(ql[i] * q1);
                qm_c1[i] = (int16_t)(qc[i] * q1);
            }
            p_qm_l1 = qm_l1;
            p_qm_c1 = qm_c1;
        }
    }

    b0 += h0;
    b1 += h1;

    if (ctx->frame_type == 0) {
        luma_stride   = pic->linesize[0];
        chroma_stride = pic->linesize[1];
    } else {
        luma_stride   = pic->linesize[0] << 1;
        chroma_stride = pic->linesize[1] << 1;
    }

    if (avctx->pix_fmt == AV_PIX_FMT_YUV444P10 || avctx->pix_fmt == AV_PIX_FMT_YUVA444P10 ||
        avctx->pix_fmt == AV_PIX_FMT_YUV444P12 || avctx->pix_fmt == AV_PIX_FMT_YUVA444P12) {
        mb_x_shift = 5;
        log2_chroma_blocks_per_mb = 2;
    } else {
        mb_x_shift = 4;
        log2_chroma_blocks_per_mb = 1;
    }

    off0 = (s0->mb_y << 4) * luma_stride + (s0->mb_x << 5);
    dy0  = pic->data[0] + off0;
    du0  = pic->data[1] + (s0->mb_y << 4) * chroma_stride + (s0->mb_x << mb_x_shift);
    dv0  = pic->data[2] + (s0->mb_y << 4) * chroma_stride + (s0->mb_x << mb_x_shift);

    off1 = (s1->mb_y << 4) * luma_stride + (s1->mb_x << 5);
    dy1  = pic->data[0] + off1;
    du1  = pic->data[1] + (s1->mb_y << 4) * chroma_stride + (s1->mb_x << mb_x_shift);
    dv1  = pic->data[2] + (s1->mb_y << 4) * chroma_stride + (s1->mb_x << mb_x_shift);

    if (ctx->frame_type && ctx->first_field ^ !!(ctx->frame->flags & AV_FRAME_FLAG_TOP_FIELD_FIRST)) {
        dy0  += pic->linesize[0]; du0 += pic->linesize[1]; dv0 += pic->linesize[2]; off0 += pic->linesize[3];
        dy1  += pic->linesize[0]; du1 += pic->linesize[1]; dv1 += pic->linesize[2]; off1 += pic->linesize[3];
    }

    /* 1. Interleaved dual-slice Luma decode using persistent 8 KB/thread L1D-hot zeroed scratch.
     *    put_luma_blocks() consumes and re-zeroes by0/by1 in-place, so chroma immediately reuses
     *    the exact same 8 KB L1D-hot buffers (keeping 2 SMT threads within 16 KB of L1D). */
    blocks_per_slice = s0->mb_count << 2;
    if (ctx->prodsp.idct_put2h && ctx->thread_blocks &&
        (unsigned)threadnr < (unsigned)ctx->thread_blocks_cap) {
        int16_t *by0 = ctx->thread_blocks + (size_t)threadnr * 2 * 2048;
        int16_t *by1 = by0 + 2048;

        if (decode_dc_coeffs(b0, y0, by0, blocks_per_slice, &bit_idx0, &bb0, &valid0) < 0 ||
            decode_dc_coeffs(b1, y1, by1, blocks_per_slice, &bit_idx1, &bb1, &valid1) < 0 ||
            decode_ac_coeffs_dual(avctx, b0, y0, bit_idx0, by0,
                                  b1, y1, bit_idx1, by1, blocks_per_slice) < 0) {
            memset(by0, 0, (size_t)blocks_per_slice * 64 * sizeof(int16_t));
            memset(by1, 0, (size_t)blocks_per_slice * 64 * sizeof(int16_t));
            decode_slice_thread(avctx, arg, idx0, threadnr);
            return decode_slice_thread(avctx, arg, idx1, threadnr);
        }

        put_luma_blocks(ctx, s0->mb_count, (uint16_t*)dy0, luma_stride, by0, qm_l0);
        put_luma_blocks(ctx, s1->mb_count, (uint16_t*)dy1, luma_stride, by1, p_qm_l1);

        /* 2. Interleaved U+V chroma decode reusing now-zeroed L1D-hot by0/by1 */
        if (!(avctx->flags & AV_CODEC_FLAG_GRAY)) {
            if (decode_slice_chroma_dual_buf(avctx, s0, (uint16_t*)du0, (uint16_t*)dv0, chroma_stride,
                                             b0 + y0, u0, b0 + y0 + u0, v0, qm_c0,
                                             log2_chroma_blocks_per_mb, by0, by1) >= 0) {
                if (ctx->alpha_info && pic->data[3] && a0)
                    decode_slice_alpha(ctx, (uint16_t*)(pic->data[3] + off0), luma_stride,
                                       b0 + y0 + u0 + v0, a0, s0->mb_count);
                s0->ret = 0;
            }
            if (decode_slice_chroma_dual_buf(avctx, s1, (uint16_t*)du1, (uint16_t*)dv1, chroma_stride,
                                             b1 + y1, u1, b1 + y1 + u1, v1, p_qm_c1,
                                             log2_chroma_blocks_per_mb, by0, by1) >= 0) {
                if (ctx->alpha_info && pic->data[3] && a1)
                    decode_slice_alpha(ctx, (uint16_t*)(pic->data[3] + off1), luma_stride,
                                       b1 + y1 + u1 + v1, a1, s1->mb_count);
                s1->ret = 0;
            }
        } else {
            if (ctx->alpha_info && pic->data[3] && a0)
                decode_slice_alpha(ctx, (uint16_t*)(pic->data[3] + off0), luma_stride,
                                   b0 + y0 + u0 + v0, a0, s0->mb_count);
            if (ctx->alpha_info && pic->data[3] && a1)
                decode_slice_alpha(ctx, (uint16_t*)(pic->data[3] + off1), luma_stride,
                                   b1 + y1 + u1 + v1, a1, s1->mb_count);
            s0->ret = 0;
            s1->ret = 0;
        }
    } else {
        /* Non-AVX2 / fallback path without in-place consume-and-zero */
        decode_slice_thread(avctx, arg, idx0, threadnr);
        return decode_slice_thread(avctx, arg, idx1, threadnr);
    }

    return 0;
}

static int decode_picture(AVCodecContext *avctx)
{
    ProresContext *ctx = avctx->priv_data;
    int i;
    int error = 0;

    if (ctx->prodsp.idct_put2h && !ctx->thread_blocks) {
        int cap = FFMAX(avctx->thread_count, FFMAX(av_cpu_count(), 16));
        ctx->thread_blocks = av_calloc((size_t)cap * 2 * 2048, sizeof(int16_t));
        if (ctx->thread_blocks)
            ctx->thread_blocks_cap = cap;
    }

    avctx->execute2(avctx, decode_slice_pair_thread, NULL, NULL, (ctx->slice_count + 1) >> 1);

    for (i = 0; i < ctx->slice_count; i++)
        error += ctx->slices[i].ret < 0;

    if (error)
        ctx->frame->decode_error_flags = FF_DECODE_ERROR_INVALID_BITSTREAM;
    if (error < ctx->slice_count)
        return 0;

    return ctx->slices[0].ret;
}

static int decode_frame(AVCodecContext *avctx, AVFrame *frame,
                        int *got_frame, AVPacket *avpkt)
{
    ProresContext *ctx = avctx->priv_data;
    const uint8_t *buf = avpkt->data;
    int buf_size = avpkt->size;
    int frame_hdr_size, pic_size, ret;
    int i;

    if (buf_size < 28 || AV_RL32(buf + 4) != AV_RL32("icpf")) {
        av_log(avctx, AV_LOG_ERROR, "invalid frame header\n");
        return AVERROR_INVALIDDATA;
    }

    ctx->frame = frame;
    ctx->first_field = 1;

    buf += 8;
    buf_size -= 8;

    frame_hdr_size = decode_frame_header(ctx, buf, buf_size, avctx);
    if (frame_hdr_size < 0)
        return frame_hdr_size;

    if (avctx->skip_frame == AVDISCARD_ALL)
        return 0;

    buf += frame_hdr_size;
    buf_size -= frame_hdr_size;

    if ((ret = ff_thread_get_buffer(avctx, frame, 0)) < 0)
        return ret;

    av_refstruct_unref(&ctx->hwaccel_picture_private);

    if ((ret = ff_hwaccel_frame_priv_alloc(avctx, &ctx->hwaccel_picture_private)) < 0)
        return ret;

    ff_thread_finish_setup(avctx);

 decode_picture:
    pic_size = decode_picture_header(avctx, buf, buf_size);
    if (pic_size < 0) {
        av_log(avctx, AV_LOG_ERROR, "error decoding picture header\n");
        return pic_size;
    }

    if (HWACCEL_MAX && avctx->hwaccel) {
        const FFHWAccel *hwaccel = ffhwaccel(avctx->hwaccel);

        ret = hwaccel->start_frame(avctx, avpkt->buf, avpkt->data, avpkt->size);
        if (ret < 0)
            return ret;

        for (i = 0; i < ctx->slice_count; ++i) {
            ret = hwaccel->decode_slice(avctx, ctx->slices[i].data, ctx->slices[i].data_size);
            if (ret < 0)
                return ret;
        }

        ret = hwaccel->end_frame(avctx);
        if (ret < 0)
            return ret;
    } else if ((ret = decode_picture(avctx)) < 0) {
        av_log(avctx, AV_LOG_ERROR, "error decoding picture\n");
        return ret;
    }

    buf += pic_size;
    buf_size -= pic_size;

    if (ctx->frame_type && buf_size > 0 && ctx->first_field) {
        ctx->first_field = 0;
        goto decode_picture;
    }

    av_refstruct_unref(&ctx->hwaccel_picture_private);

    *got_frame      = 1;

    return avpkt->size;
}

static av_cold int decode_close(AVCodecContext *avctx)
{
    ProresContext *ctx = avctx->priv_data;

    av_freep(&ctx->slices);
    av_freep(&ctx->thread_blocks);
    av_refstruct_unref(&ctx->hwaccel_picture_private);

    return 0;
}

#if HAVE_THREADS
static int update_thread_context(AVCodecContext *dst, const AVCodecContext *src)
{
    ProresContext *csrc = src->priv_data;
    ProresContext *cdst = dst->priv_data;

    cdst->pix_fmt = csrc->pix_fmt;
    cdst->frame_type = csrc->frame_type;

    return 0;
}
#endif

const FFCodec ff_prores_decoder = {
    .p.name         = "prores",
    CODEC_LONG_NAME("Apple ProRes (iCodec Pro)"),
    .p.type         = AVMEDIA_TYPE_VIDEO,
    .p.id           = AV_CODEC_ID_PRORES,
    .priv_data_size = sizeof(ProresContext),
    .init           = decode_init,
    .close          = decode_close,
    FF_CODEC_DECODE_CB(decode_frame),
    UPDATE_THREAD_CONTEXT(update_thread_context),
    .p.capabilities = AV_CODEC_CAP_DR1 | AV_CODEC_CAP_SLICE_THREADS | AV_CODEC_CAP_FRAME_THREADS,
    .caps_internal  = FF_CODEC_CAP_SKIP_FRAME_FILL_PARAM,
    .p.profiles     = NULL_IF_CONFIG_SMALL(ff_prores_profiles),
#if HWACCEL_MAX
    .hw_configs     = (const AVCodecHWConfigInternal *const []) {
#if CONFIG_PRORES_VIDEOTOOLBOX_HWACCEL
        HWACCEL_VIDEOTOOLBOX(prores),
#endif
#if CONFIG_PRORES_VULKAN_HWACCEL
        HWACCEL_VULKAN(prores),
#endif
        NULL
    },
#endif
};
