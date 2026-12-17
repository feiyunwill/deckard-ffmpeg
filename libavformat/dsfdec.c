/*
 * DSD Stream File (DSF) demuxer
 * Copyright (c) 2014 Peter Ross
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

#include "libavutil/channel_layout.h"
#include "libavutil/common.h"
#include "libavutil/intreadwrite.h"
#include "avformat.h"
#include "demux.h"
#include "internal.h"
#include "id3v2.h"

typedef struct {
    uint64_t data_end;
    uint64_t audio_size;
    uint64_t data_size;
} DSFContext;

static int dsf_probe(const AVProbeData *p)
{
    if (p->buf_size < 12 || memcmp(p->buf, "DSD ", 4) || AV_RL64(p->buf + 4) != 28)
        return 0;
    return AVPROBE_SCORE_MAX;
}

static const AVChannelLayout dsf_channel_layout[] = {
    { .order = AV_CHANNEL_ORDER_UNSPEC },
    AV_CHANNEL_LAYOUT_MONO,
    AV_CHANNEL_LAYOUT_STEREO,
    AV_CHANNEL_LAYOUT_SURROUND,
    AV_CHANNEL_LAYOUT_QUAD,
    AV_CHANNEL_LAYOUT_4POINT0,
    AV_CHANNEL_LAYOUT_5POINT0_BACK,
    AV_CHANNEL_LAYOUT_5POINT1_BACK,
};

static void read_id3(AVFormatContext *s, uint64_t id3pos)
{
    ID3v2ExtraMeta *id3v2_extra_meta;
    if (avio_seek(s->pb, id3pos, SEEK_SET) < 0)
        return;

    ff_id3v2_read(s, ID3v2_DEFAULT_MAGIC, &id3v2_extra_meta, 0);
    if (id3v2_extra_meta) {
        ff_id3v2_parse_apic(s, id3v2_extra_meta);
        ff_id3v2_parse_chapters(s, id3v2_extra_meta);
    }
    ff_id3v2_free_extra_meta(&id3v2_extra_meta);
}

static int dsf_read_header(AVFormatContext *s)
{
    DSFContext *dsf = s->priv_data;
    AVIOContext *pb = s->pb;
    AVStream *st;
    uint64_t id3pos, audio_samples, chunk_size;
    unsigned int channel_type;
    uint32_t sample_rate;
    int channels;

    avio_skip(pb, 4);
    if (avio_rl64(pb) != 28)
        return AVERROR_INVALIDDATA;

    /* create primary stream before any id3 coverart streams */
    st = avformat_new_stream(s, NULL);
    if (!st)
        return AVERROR(ENOMEM);

    avio_skip(pb, 8);
    id3pos = avio_rl64(pb);
    if (id3pos > 0 && id3pos <= INT64_MAX && (pb->seekable & AVIO_SEEKABLE_NORMAL)) {
        read_id3(s, id3pos);
        avio_seek(pb, 28, SEEK_SET);
    }

    /* fmt chunk */

    if (avio_rl32(pb) != MKTAG('f', 'm', 't', ' ') || avio_rl64(pb) != 52)
        return AVERROR_INVALIDDATA;

    if (avio_rl32(pb) != 1) {
        avpriv_request_sample(s, "unknown format version");
        return AVERROR_INVALIDDATA;
    }

    if (avio_rl32(pb)) {
        avpriv_request_sample(s, "unknown format id");
        return AVERROR_INVALIDDATA;
    }

    channel_type = avio_rl32(pb);
    if (channel_type < FF_ARRAY_ELEMS(dsf_channel_layout))
        st->codecpar->ch_layout = dsf_channel_layout[channel_type];
    if (!st->codecpar->ch_layout.nb_channels)
        avpriv_request_sample(s, "channel type %i", channel_type);

    st->codecpar->codec_type   = AVMEDIA_TYPE_AUDIO;
    channels = avio_rl32(pb);
    if (!st->codecpar->ch_layout.nb_channels) {
        st->codecpar->ch_layout.nb_channels = channels;
    } else if (channels != st->codecpar->ch_layout.nb_channels) {
        av_log(s, AV_LOG_ERROR, "Channel count mismatch\n");
        return AVERROR(EINVAL);
    }
    sample_rate = avio_rl32(pb);
    if (sample_rate < 8)
        return AVERROR_INVALIDDATA;
    st->codecpar->sample_rate  = sample_rate / 8;

    if (st->codecpar->ch_layout.nb_channels <= 0)
        return AVERROR_INVALIDDATA;

    switch(avio_rl32(pb)) {
    case 1: st->codecpar->codec_id = AV_CODEC_ID_DSD_LSBF_PLANAR; break;
    case 8: st->codecpar->codec_id = AV_CODEC_ID_DSD_MSBF_PLANAR; break;
    default:
        avpriv_request_sample(s, "unknown most significant bit");
        return AVERROR_INVALIDDATA;
    }
    st->codecpar->format = AV_SAMPLE_FMT_DSD;

    audio_samples = avio_rl64(pb) / 8;
    if (audio_samples > (uint64_t)INT64_MAX / st->codecpar->ch_layout.nb_channels)
        return AVERROR_INVALIDDATA;
    dsf->audio_size = audio_samples * st->codecpar->ch_layout.nb_channels;
    st->codecpar->block_align = avio_rl32(pb);
    if (st->codecpar->block_align > INT_MAX / st->codecpar->ch_layout.nb_channels ||
        st->codecpar->block_align <= 0) {
        avpriv_request_sample(s, "block_align invalid");
        return AVERROR_INVALIDDATA;
    }
    st->codecpar->block_align *= st->codecpar->ch_layout.nb_channels;
    st->codecpar->bit_rate = st->codecpar->ch_layout.nb_channels * 8LL * st->codecpar->sample_rate;
    avpriv_set_pts_info(st, 64, 1, st->codecpar->sample_rate);
    avio_skip(pb, 4);

    /* data chunk */

    dsf->data_end = avio_tell(pb);
    if (avio_rl32(pb) != MKTAG('d', 'a', 't', 'a'))
        return AVERROR_INVALIDDATA;
    chunk_size = avio_rl64(pb);
    if (chunk_size < 12 || chunk_size > (uint64_t)INT64_MAX - dsf->data_end)
        return AVERROR_INVALIDDATA;
    dsf->data_size = chunk_size - 12;
    dsf->data_end += chunk_size;

    if (dsf->audio_size > 0) {
        uint64_t valid_bytes = FFMIN(dsf->audio_size, dsf->data_size);
        st->duration = valid_bytes / st->codecpar->ch_layout.nb_channels;
    } else if (dsf->data_size > 0) {
        st->duration = dsf->data_size / st->codecpar->ch_layout.nb_channels;
    }

    return 0;
}

static int dsf_read_packet(AVFormatContext *s, AVPacket *pkt)
{
    FFFormatContext *const si = ffformatcontext(s);
    DSFContext *dsf = s->priv_data;
    AVIOContext *pb = s->pb;
    AVStream *st = s->streams[0];
    int64_t pos = avio_tell(pb);
    int channels = st->codecpar->ch_layout.nb_channels;
    int ret;

    if (pos < 0 || (uint64_t)pos >= dsf->data_end)
        return AVERROR_EOF;

    if (dsf->audio_size > 0 && dsf->data_size > dsf->audio_size) {
        int64_t data_pos = pos - si->data_offset;
        if (data_pos < 0 || (uint64_t)data_pos >= dsf->audio_size)
            return AVERROR_EOF;

        if ((uint64_t)data_pos + st->codecpar->block_align > dsf->audio_size) {
            int64_t packet_size = dsf->audio_size - data_pos;
            int64_t block_rem = FFMIN((int64_t)(dsf->data_end - (uint64_t)pos),
                                      (int64_t)st->codecpar->block_align);
            int64_t skip_size = block_rem - packet_size;
            uint8_t *dst;
            int ch;

            if (packet_size <= 0 || skip_size < 0)
                return AVERROR_INVALIDDATA;

            if ((ret = av_new_packet(pkt, packet_size)) < 0)
                return ret;
            dst = pkt->data;
            for (ch = 0; ch < channels; ch++) {
                ret = avio_read(pb, dst, packet_size / channels);
                if (ret < packet_size / channels)
                    return AVERROR_EOF;

                dst += ret;
                if (skip_size > 0)
                    avio_skip(pb, skip_size / channels);
            }

            pkt->pos = pos;
            pkt->stream_index = 0;
            pkt->pts = data_pos / channels;
            pkt->duration = packet_size / channels;
            return 0;
        }
    }
    ret = av_get_packet(pb, pkt, FFMIN(dsf->data_end - (uint64_t)pos, st->codecpar->block_align));
    if (ret < 0)
        return ret;

    pkt->stream_index = 0;
    pkt->pts = (pos - si->data_offset) / channels;
    pkt->duration = ret / channels;

    return 0;
}

static int dsf_read_seek(AVFormatContext *s, int stream_index,
                         int64_t timestamp, int flags)
{
    FFFormatContext *const si = ffformatcontext(s);
    DSFContext *dsf = s->priv_data;
    AVStream *st;
    int channels, block_align;
    int64_t pkt_samples, total_samples, target, block_idx, pos;
    uint64_t valid_bytes;

    if (stream_index != 0 || (flags & AVSEEK_FLAG_BYTE) ||
        !(s->pb->seekable & AVIO_SEEKABLE_NORMAL))
        return -1;

    st = s->streams[0];
    channels = st->codecpar->ch_layout.nb_channels;
    block_align = st->codecpar->block_align;
    if (channels <= 0 || block_align <= 0)
        return -1;

    pkt_samples = block_align / channels;
    if (pkt_samples <= 0)
        return -1;

    valid_bytes = (dsf->audio_size > 0 && dsf->audio_size < dsf->data_size)
                  ? dsf->audio_size : dsf->data_size;
    total_samples = valid_bytes / channels;
    target = av_clip64(timestamp, 0, total_samples);

    if (target >= total_samples) {
        pos = (int64_t)dsf->data_end;
        if (avio_seek(s->pb, pos, SEEK_SET) < 0)
            return -1;
        avpriv_update_cur_dts(s, st, total_samples);
        return 0;
    }

    block_idx = target / pkt_samples;
    pos = si->data_offset + block_idx * (int64_t)block_align;
    if ((uint64_t)pos > dsf->data_end)
        pos = (int64_t)dsf->data_end;

    if (avio_seek(s->pb, pos, SEEK_SET) < 0)
        return -1;

    avpriv_update_cur_dts(s, st, (pos - si->data_offset) / channels);
    return 0;
}

const FFInputFormat ff_dsf_demuxer = {
    .p.name         = "dsf",
    .p.long_name    = NULL_IF_CONFIG_SMALL("DSD Stream File (DSF)"),
    .p.flags        = AVFMT_NO_BYTE_SEEK,
    .priv_data_size = sizeof(DSFContext),
    .read_probe     = dsf_probe,
    .read_header    = dsf_read_header,
    .read_packet    = dsf_read_packet,
    .read_seek      = dsf_read_seek,
};
