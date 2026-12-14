#define NOMINMAX
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <d3d11.h>
#include <d3d11_4.h>
#include <wrl/client.h>

extern "C" {
#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include <libavformat/avio.h>
#include <libavutil/dict.h>
#include <libavutil/error.h>
#include <libavutil/hwcontext.h>
#include <libavutil/hwcontext_d3d11va.h>
#include <libavutil/imgutils.h>
#include <libavutil/mem.h>
#include <libavutil/pixdesc.h>
#include <libswscale/swscale.h>
}

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <numeric>
#include <string>
#include <thread>
#include <vector>

#pragma comment(lib, "d3d11.lib")
#pragma comment(lib, "ole32.lib")

using Microsoft::WRL::ComPtr;

static double QpcFreqMs() {
    static double invFreqMs = []() {
        LARGE_INTEGER f{};
        QueryPerformanceFrequency(&f);
        return 1000.0 / static_cast<double>(f.QuadPart);
    }();
    return invFreqMs;
}

static inline int64_t QpcNow() {
    LARGE_INTEGER t{};
    QueryPerformanceCounter(&t);
    return t.QuadPart;
}

static inline double ElapsedMs(int64_t t0, int64_t t1) {
    return static_cast<double>(t1 - t0) * QpcFreqMs();
}

static std::string WideToUtf8(const std::wstring& w) {
    if (w.empty()) return {};
    int n = WideCharToMultiByte(CP_UTF8, 0, w.c_str(), static_cast<int>(w.size()), nullptr, 0, nullptr, nullptr);
    if (n <= 0) return {};
    std::string s(static_cast<size_t>(n), '\0');
    WideCharToMultiByte(CP_UTF8, 0, w.c_str(), static_cast<int>(w.size()), s.data(), n, nullptr, nullptr);
    return s;
}

static std::wstring Utf8ToWide(const std::string& s) {
    if (s.empty()) return {};
    int n = MultiByteToWideChar(CP_UTF8, 0, s.c_str(), static_cast<int>(s.size()), nullptr, 0);
    if (n <= 0) return {};
    std::wstring w(static_cast<size_t>(n), L'\0');
    MultiByteToWideChar(CP_UTF8, 0, s.c_str(), static_cast<int>(s.size()), w.data(), n);
    return w;
}

struct Stats {
    double min = 0.0;
    double median = 0.0;
    double p95 = 0.0;
    double max = 0.0;
    double mean = 0.0;
};

static Stats ComputeStats(std::vector<double> vals) {
    Stats st{};
    if (vals.empty()) return st;
    std::sort(vals.begin(), vals.end());
    st.min = vals.front();
    st.max = vals.back();
    const size_t n = vals.size();
    st.median = (n & 1u) ? vals[n / 2] : 0.5 * (vals[n / 2 - 1] + vals[n / 2]);
    const double idx95 = 0.95 * static_cast<double>(n - 1);
    const size_t lo = static_cast<size_t>(std::floor(idx95));
    const size_t hi = std::min(n - 1, lo + 1);
    const double frac = idx95 - static_cast<double>(lo);
    st.p95 = vals[lo] * (1.0 - frac) + vals[hi] * frac;
    st.mean = std::accumulate(vals.begin(), vals.end(), 0.0) / static_cast<double>(n);
    return st;
}

static uint64_t HashFramePlanes(const AVFrame* f, uint64_t seed) {
    if (!f || f->width <= 0 || f->height <= 0) return seed;
    const AVPixFmtDescriptor* desc = av_pix_fmt_desc_get(static_cast<AVPixelFormat>(f->format));
    if (!desc) return seed;
    uint64_t h = seed;
    auto fnvMix = [&](const uint8_t* ptr, size_t len) {
        for (size_t i = 0; i < len; ++i) {
            h ^= ptr[i];
            h *= 1099511628211ull;
        }
    };
    const int nbPlanes = av_pix_fmt_count_planes(static_cast<AVPixelFormat>(f->format));
    for (int p = 0; p < nbPlanes; ++p) {
        if (!f->data[p]) continue;
        int ph = (p == 1 || p == 2) ? AV_CEIL_RSHIFT(f->height, desc->log2_chroma_h) : f->height;
        int pw = (p == 1 || p == 2) ? AV_CEIL_RSHIFT(f->width, desc->log2_chroma_w) : f->width;
        int compIdx = (p == 0) ? 0 : p;
        int depth = (compIdx < desc->nb_components) ? desc->comp[compIdx].depth : 8;
        int step = (depth > 8) ? 2 : 1;
        size_t rowBytes = static_cast<size_t>(pw) * static_cast<size_t>(step);
        for (int y = 0; y < ph; ++y) {
            fnvMix(f->data[p] + static_cast<ptrdiff_t>(y) * f->linesize[p], rowBytes);
        }
    }
    return h;
}

// Optional traced AVIO wrapper to count exact I/O read/seek calls and bytes.
struct TracedFileIo {
    HANDLE hFile = INVALID_HANDLE_VALUE;
    int64_t fileSize = 0;
    int64_t pos = 0;
    uint64_t readCalls = 0;
    uint64_t seekCalls = 0;
    uint64_t bytesRead = 0;

    static int Read(void* opaque, uint8_t* buf, int bufSize) {
        auto* io = static_cast<TracedFileIo*>(opaque);
        if (!io || io->hFile == INVALID_HANDLE_VALUE || bufSize <= 0) return AVERROR(EINVAL);
        DWORD got = 0;
        if (!ReadFile(io->hFile, buf, static_cast<DWORD>(bufSize), &got, nullptr)) {
            return AVERROR(EIO);
        }
        ++io->readCalls;
        io->bytesRead += got;
        io->pos += got;
        return got == 0 ? AVERROR_EOF : static_cast<int>(got);
    }

    static int64_t Seek(void* opaque, int64_t offset, int whence) {
        auto* io = static_cast<TracedFileIo*>(opaque);
        if (!io || io->hFile == INVALID_HANDLE_VALUE) return AVERROR(EINVAL);
        if ((whence & AVSEEK_SIZE) != 0) {
            ++io->seekCalls;
            return io->fileSize;
        }
        DWORD moveMethod = FILE_BEGIN;
        const int origin = whence & ~AVSEEK_FORCE;
        if (origin == SEEK_SET) moveMethod = FILE_BEGIN;
        else if (origin == SEEK_CUR) moveMethod = FILE_CURRENT;
        else if (origin == SEEK_END) moveMethod = FILE_END;
        else return AVERROR(EINVAL);

        LARGE_INTEGER dist{}, newPos{};
        dist.QuadPart = offset;
        if (!SetFilePointerEx(io->hFile, dist, &newPos, moveMethod)) {
            return AVERROR(EINVAL);
        }
        ++io->seekCalls;
        io->pos = newPos.QuadPart;
        return newPos.QuadPart;
    }
};

struct OpenResult {
    AVFormatContext* fmt = nullptr;
    AVIOContext* customPb = nullptr;
    TracedFileIo* tracedIo = nullptr;
    int videoIdx = -1;
    double openMs = 0.0;
    double findStreamInfoMs = 0.0;
    double durationSec = 0.0;
    double fps = 24.0;
    int width = 0;
    int height = 0;
    int indexEntries = 0;
    int keyframeEntries = 0;
    double avgGopSec = 0.0;
    bool hasHeaderDims = false;
    uint64_t ioReadCalls = 0;
    uint64_t ioSeekCalls = 0;
    uint64_t ioBytesRead = 0;
    std::string codecName;
    std::string pixFmt;
};

static bool FormatHeaderHasVideoDims(const AVFormatContext* fmt) {
    if (!fmt) return false;
    for (unsigned int i = 0; i < fmt->nb_streams; ++i) {
        const AVCodecParameters* p = fmt->streams[i] ? fmt->streams[i]->codecpar : nullptr;
        if (p && p->codec_type == AVMEDIA_TYPE_VIDEO && p->width > 0 && p->height > 0) {
            return true;
        }
    }
    return false;
}

static void CloseOpenResult(OpenResult& r) {
    if (r.fmt) {
        if (r.customPb) r.fmt->pb = nullptr;
        avformat_close_input(&r.fmt);
    }
    if (r.customPb) {
        av_freep(&r.customPb->buffer);
        avio_context_free(&r.customPb);
    }
    if (r.tracedIo) {
        if (r.tracedIo->hFile != INVALID_HANDLE_VALUE) CloseHandle(r.tracedIo->hFile);
        delete r.tracedIo;
        r.tracedIo = nullptr;
    }
}

static bool OpenMedia(const std::string& pathUtf8, bool callFindStreamInfo, bool traceIo, OpenResult& out) {
    out = {};
    AVFormatContext* fmt = avformat_alloc_context();
    if (!fmt) return false;
    fmt->probesize = 1048576;
    fmt->max_analyze_duration = 1000000;

    AVDictionary* opts = nullptr;
    av_dict_set(&opts, "enable_drefs", "0", 0);
    av_dict_set(&opts, "protocol_whitelist", traceIo ? "none" : "file", 0);

    const int64_t t0 = QpcNow();
    if (traceIo) {
        auto* tio = new TracedFileIo();
        std::wstring wpath = Utf8ToWide(pathUtf8);
        tio->hFile = CreateFileW(wpath.c_str(), GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                                 nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
        if (tio->hFile == INVALID_HANDLE_VALUE) {
            delete tio;
            av_dict_free(&opts);
            avformat_free_context(fmt);
            return false;
        }
        LARGE_INTEGER sz{};
        GetFileSizeEx(tio->hFile, &sz);
        tio->fileSize = sz.QuadPart;
        constexpr int kBufSize = 32768;
        uint8_t* buf = static_cast<uint8_t*>(av_malloc(kBufSize));
        AVIOContext* pb = avio_alloc_context(buf, kBufSize, 0, tio, &TracedFileIo::Read, nullptr, &TracedFileIo::Seek);
        pb->seekable = AVIO_SEEKABLE_NORMAL;
        fmt->pb = pb;
        fmt->flags |= AVFMT_FLAG_CUSTOM_IO;
        out.customPb = pb;
        out.tracedIo = tio;
    }

    const int openRc = avformat_open_input(&fmt, pathUtf8.c_str(), nullptr, &opts);
    av_dict_free(&opts);
    const int64_t t1 = QpcNow();
    if (openRc < 0 || !fmt) {
        out.fmt = fmt;
        CloseOpenResult(out);
        return false;
    }
    out.openMs = ElapsedMs(t0, t1);
    out.hasHeaderDims = FormatHeaderHasVideoDims(fmt);

    if (callFindStreamInfo || !out.hasHeaderDims) {
        const int64_t f0 = QpcNow();
        if (avformat_find_stream_info(fmt, nullptr) < 0) {
            out.fmt = fmt;
            CloseOpenResult(out);
            return false;
        }
        out.findStreamInfoMs = ElapsedMs(f0, QpcNow());
    }

    out.fmt = fmt;
    out.videoIdx = av_find_best_stream(fmt, AVMEDIA_TYPE_VIDEO, -1, -1, nullptr, 0);
    if (out.videoIdx < 0) {
        CloseOpenResult(out);
        return false;
    }
    for (unsigned int i = 0; i < fmt->nb_streams; ++i) {
        if (static_cast<int>(i) != out.videoIdx && fmt->streams[i]) {
            fmt->streams[i]->discard = AVDISCARD_ALL;
        }
    }

    AVStream* st = fmt->streams[out.videoIdx];
    out.width = st->codecpar->width;
    out.height = st->codecpar->height;
    const char* cname = avcodec_get_name(st->codecpar->codec_id);
    out.codecName = cname ? cname : "unknown";
    if (st->codecpar->format >= 0) {
        const char* pfn = av_get_pix_fmt_name(static_cast<AVPixelFormat>(st->codecpar->format));
        out.pixFmt = pfn ? pfn : "unknown";
    } else {
        out.pixFmt = "none";
    }
    AVRational fr = av_guess_frame_rate(fmt, st, nullptr);
    if (fr.num > 0 && fr.den > 0) out.fps = av_q2d(fr);
    if (fmt->duration != AV_NOPTS_VALUE && fmt->duration > 0) {
        out.durationSec = static_cast<double>(fmt->duration) / static_cast<double>(AV_TIME_BASE);
    } else if (st->duration != AV_NOPTS_VALUE && st->duration > 0 && st->time_base.den > 0) {
        out.durationSec = static_cast<double>(st->duration) * av_q2d(st->time_base);
    }

    out.indexEntries = avformat_index_get_entries_count(st);
    double firstKf = -1.0, lastKf = -1.0;
    const double tb = av_q2d(st->time_base);
    const int64_t kfOrigin = (st->start_time != AV_NOPTS_VALUE) ? st->start_time : 0;
    for (int i = 0; i < out.indexEntries; ++i) {
        const AVIndexEntry* e = avformat_index_get_entry(st, i);
        if (e && (e->flags & AVINDEX_KEYFRAME) != 0) {
            double t = static_cast<double>(e->timestamp - kfOrigin) * tb;
            if (out.keyframeEntries == 0) firstKf = t;
            lastKf = t;
            ++out.keyframeEntries;
        }
    }
    if (out.keyframeEntries >= 2 && lastKf > firstKf) {
        out.avgGopSec = (lastKf - firstKf) / static_cast<double>(out.keyframeEntries - 1);
    }

    if (out.tracedIo) {
        out.ioReadCalls = out.tracedIo->readCalls;
        out.ioSeekCalls = out.tracedIo->seekCalls;
        out.ioBytesRead = out.tracedIo->bytesRead;
    }
    return true;
}

struct D3D11Holder {
    ComPtr<ID3D11Device> device;
    ComPtr<ID3D11DeviceContext> ctx;
    ComPtr<ID3D11Texture2D> stagingTex;
    DXGI_FORMAT stagingFmt = DXGI_FORMAT_UNKNOWN;
    AVBufferRef* hwDevRef = nullptr;

    bool Init() {
        UINT flags = D3D11_CREATE_DEVICE_VIDEO_SUPPORT;
        D3D_FEATURE_LEVEL fl = D3D_FEATURE_LEVEL_11_1;
        HRESULT hr = D3D11CreateDevice(nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr, flags,
                                       &fl, 1, D3D11_SDK_VERSION, &device, nullptr, &ctx);
        if (FAILED(hr)) {
            hr = D3D11CreateDevice(nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr, 0,
                                   nullptr, 0, D3D11_SDK_VERSION, &device, nullptr, &ctx);
            if (FAILED(hr) || !device) return false;
        }
        ComPtr<ID3D11Multithread> mt;
        if (SUCCEEDED(device.As(&mt)) && mt) {
            mt->SetMultithreadProtected(TRUE);
        }
        hwDevRef = av_hwdevice_ctx_alloc(AV_HWDEVICE_TYPE_D3D11VA);
        if (!hwDevRef) return false;
        auto* hwCtx = reinterpret_cast<AVHWDeviceContext*>(hwDevRef->data);
        auto* d3dCtx = static_cast<AVD3D11VADeviceContext*>(hwCtx->hwctx);
        d3dCtx->device = device.Get();
        d3dCtx->device->AddRef();
        d3dCtx->device_context = ctx.Get();
        d3dCtx->device_context->AddRef();
        if (av_hwdevice_ctx_init(hwDevRef) < 0) {
            av_buffer_unref(&hwDevRef);
            return false;
        }
        return true;
    }

    // Synchronize the D3D11 video decode engine until the target frame's pixels are
    // ready for presentation (16x16 staging readback), preventing async GPU queue
    // aliasing and cross-section backlog bleed in D3D11VA benchmarks.
    void SyncFrame(const AVFrame* fr) {
        if (!fr || fr->format != AV_PIX_FMT_D3D11 || !fr->data[0] || !device || !ctx) return;
        auto* tex = reinterpret_cast<ID3D11Texture2D*>(fr->data[0]);
        const UINT sub = static_cast<UINT>(reinterpret_cast<intptr_t>(fr->data[1]));
        D3D11_TEXTURE2D_DESC td{};
        tex->GetDesc(&td);
        if (!stagingTex || stagingFmt != td.Format) {
            stagingTex.Reset();
            D3D11_TEXTURE2D_DESC sd{};
            sd.Width = 16;
            sd.Height = 16;
            sd.MipLevels = 1;
            sd.ArraySize = 1;
            sd.Format = td.Format;
            sd.SampleDesc.Count = 1;
            sd.Usage = D3D11_USAGE_STAGING;
            sd.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
            if (SUCCEEDED(device->CreateTexture2D(&sd, nullptr, &stagingTex))) {
                stagingFmt = td.Format;
            }
        }
        if (stagingTex) {
            const D3D11_BOX box = {0, 0, 0, 16, 16, 1};
            ctx->CopySubresourceRegion(stagingTex.Get(), 0, 0, 0, 0, tex, sub, &box);
            D3D11_MAPPED_SUBRESOURCE mapped{};
            if (SUCCEEDED(ctx->Map(stagingTex.Get(), 0, D3D11_MAP_READ, 0, &mapped))) {
                ctx->Unmap(stagingTex.Get(), 0);
            }
        }
    }

    ~D3D11Holder() {
        stagingTex.Reset();
        av_buffer_unref(&hwDevRef);
    }
};

static AVPixelFormat SelectD3D11Format(AVCodecContext* avctx, const AVPixelFormat* formats) {
    for (const AVPixelFormat* p = formats; p && *p != AV_PIX_FMT_NONE; ++p) {
        if (*p != AV_PIX_FMT_D3D11) continue;
        if (avctx && avctx->hw_device_ctx) {
            av_buffer_unref(&avctx->hw_frames_ctx);
            AVBufferRef* framesRef = nullptr;
            if (avcodec_get_hw_frames_parameters(avctx, avctx->hw_device_ctx, AV_PIX_FMT_D3D11, &framesRef) >= 0 && framesRef) {
                auto* fc = reinterpret_cast<AVHWFramesContext*>(framesRef->data);
                if (fc->initial_pool_size > 0) fc->initial_pool_size += 3;
                auto* d3dFc = static_cast<AVD3D11VAFramesContext*>(fc->hwctx);
                if (d3dFc) d3dFc->BindFlags |= D3D11_BIND_DECODER | D3D11_BIND_SHADER_RESOURCE;
                if (av_hwframe_ctx_init(framesRef) >= 0) {
                    avctx->hw_frames_ctx = framesRef;
                    return *p;
                }
                av_buffer_unref(&framesRef);
            }
        }
    }
    return AV_PIX_FMT_NONE;
}

static bool CodecSupportsD3D11(const AVCodec* codec) {
    if (!codec) return false;
    for (int i = 0;; ++i) {
        const AVCodecHWConfig* cfg = avcodec_get_hw_config(codec, i);
        if (!cfg) return false;
        if (cfg->device_type == AV_HWDEVICE_TYPE_D3D11VA && cfg->pix_fmt == AV_PIX_FMT_D3D11) return true;
    }
}

static bool DeviceSupportsAv1Profile0(ID3D11Device* dev, const AVCodecParameters* par) {
    if (!dev || !par) return false;
    ComPtr<ID3D11VideoDevice> vdev;
    if (FAILED(dev->QueryInterface(IID_PPV_ARGS(&vdev))) || !vdev) return false;
    static constexpr GUID kAv1Profile0 = {0xb8be4ccb, 0xcf53, 0x46ba, {0x8d, 0x59, 0xd6, 0xb8, 0xa6, 0xda, 0x5d, 0x2a}};
    const UINT n = vdev->GetVideoDecoderProfileCount();
    for (UINT i = 0; i < n; ++i) {
        GUID g{};
        if (SUCCEEDED(vdev->GetVideoDecoderProfile(i, &g)) && IsEqualGUID(g, kAv1Profile0)) {
            return true;
        }
    }
    return false;
}

enum class HwMode { Auto, D3D11VA, Software };

struct DecoderSession {
    AVCodecContext* ctx = nullptr;
    bool usingHw = false;
    std::string activeDecoder;
    double codecOpenMs = 0.0;

    bool Open(const OpenResult& mr, HwMode mode, D3D11Holder* d3d, int reqThreads, int dav1dDelay) {
        AVStream* st = mr.fmt->streams[mr.videoIdx];
        const AVCodec* codec = avcodec_find_decoder(st->codecpar->codec_id);
        if (!codec) return false;

        bool tryHw = (mode != HwMode::Software) && d3d && d3d->hwDevRef && CodecSupportsD3D11(codec);
        if (tryHw && codec->id == AV_CODEC_ID_AV1 && !DeviceSupportsAv1Profile0(d3d->device.Get(), st->codecpar)) {
            tryHw = false;
        }
        if (!tryHw && codec->id == AV_CODEC_ID_AV1) {
            if (const AVCodec* d = avcodec_find_decoder_by_name("libdav1d")) codec = d;
        }

        const int64_t t0 = QpcNow();
        ctx = avcodec_alloc_context3(codec);
        if (!ctx || avcodec_parameters_to_context(ctx, st->codecpar) < 0) {
            avcodec_free_context(&ctx);
            return false;
        }
        ctx->pkt_timebase = st->time_base;

        AVDictionary* opts = nullptr;
        if (tryHw) {
            ctx->get_format = &SelectD3D11Format;
            ctx->hw_device_ctx = av_buffer_ref(d3d->hwDevRef);
            ctx->extra_hw_frames = 7;
            usingHw = true;
        } else {
            usingHw = false;
            const unsigned hwConc = std::max(2u, std::thread::hardware_concurrency());
            const bool isIntraSlice =
                codec->id == AV_CODEC_ID_PRORES || codec->id == AV_CODEC_ID_DNXHD ||
                codec->id == AV_CODEC_ID_CFHD || codec->id == AV_CODEC_ID_EXR ||
                codec->id == AV_CODEC_ID_MJPEG;
            const bool isDav1d = (codec->name && std::strcmp(codec->name, "libdav1d") == 0);
            if (isIntraSlice && (codec->capabilities & AV_CODEC_CAP_SLICE_THREADS)) {
                ctx->thread_type = FF_THREAD_SLICE;
                ctx->thread_count = reqThreads > 0 ? reqThreads : static_cast<int>(std::clamp(hwConc, 2u, 32u));
            } else if (isDav1d) {
                int th = reqThreads > 0 ? reqThreads : static_cast<int>(std::clamp(hwConc, 2u, 16u));
                ctx->thread_count = th;
                int fd = dav1dDelay > 0 ? dav1dDelay : std::clamp(th / 2, 2, 6);
                av_dict_set_int(&opts, "max_frame_delay", fd, 0);
            } else {
                ctx->thread_type = FF_THREAD_FRAME | FF_THREAD_SLICE;
                ctx->thread_count = reqThreads > 0 ? reqThreads : static_cast<int>(std::clamp(hwConc, 2u, 16u));
            }
        }

        int rc = avcodec_open2(ctx, codec, &opts);
        av_dict_free(&opts);
        if (rc < 0 && tryHw && mode == HwMode::Auto) {
            avcodec_free_context(&ctx);
            return Open(mr, HwMode::Software, d3d, reqThreads, dav1dDelay);
        }
        if (rc < 0) {
            avcodec_free_context(&ctx);
            return false;
        }
        codecOpenMs = ElapsedMs(t0, QpcNow());
        activeDecoder = codec->name ? codec->name : "unknown";
        if (usingHw) activeDecoder += "+d3d11va";
        return true;
    }

    ~DecoderSession() {
        avcodec_free_context(&ctx);
    }
};

static int64_t StreamOrigin(const AVFormatContext* fmt, const AVStream* st) {
    if (fmt && fmt->start_time != AV_NOPTS_VALUE) {
        return av_rescale_q(fmt->start_time, AVRational{1, AV_TIME_BASE}, st->time_base);
    }
    return (st->start_time == AV_NOPTS_VALUE) ? 0 : st->start_time;
}

struct SeekSample {
    double seekMs = 0.0;
    double flushMs = 0.0;
    double demuxMs = 0.0;
    double decodeMs = 0.0;
    double totalMs = 0.0;
    int pktsRead = 0;
    int pktsSent = 0;
    int pktsSkipped = 0;
    int framesOut = 0;
    int staleDropped = 0;
    double firstPtsLeadSec = 0.0;
    bool ok = false;
};

static SeekSample RunSingleSeek(const OpenResult& mr,
                                DecoderSession& dec,
                                double targetSec,
                                bool keyframeOnly,
                                bool useRefineDiscard,
                                D3D11Holder* gpuSync,
                                AVPacket* pkt,
                                AVFrame* frame) {
    SeekSample res{};
    AVStream* st = mr.fmt->streams[mr.videoIdx];
    const int64_t origin = StreamOrigin(mr.fmt, st);
    const double tb = av_q2d(st->time_base);
    const double tol = std::max(0.001, 0.5 / std::max(1.0, mr.fps));
    const int64_t targetTs = origin + av_rescale_q(static_cast<int64_t>(targetSec * AV_TIME_BASE + 0.5),
                                                   AVRational{1, AV_TIME_BASE}, st->time_base);

    const int64_t tStart = QpcNow();
    if (av_seek_frame(mr.fmt, mr.videoIdx, targetTs, AVSEEK_FLAG_BACKWARD) < 0) {
        return res;
    }
    const int64_t tAfterSeek = QpcNow();
    res.seekMs = ElapsedMs(tStart, tAfterSeek);

    avcodec_flush_buffers(dec.ctx);
    dec.ctx->skip_frame = keyframeOnly ? AVDISCARD_NONKEY : AVDISCARD_DEFAULT;
    const int64_t tAfterFlush = QpcNow();
    res.flushMs = ElapsedMs(tAfterSeek, tAfterFlush);

    const double refineSkipMargin = std::max(0.15, 4.0 / std::max(1.0, mr.fps));
    const double staleGuardMargin = std::max(0.25, 6.0 / std::max(1.0, mr.fps));
    bool gotFirstPts = false;
    bool sawPreTargetPkt = false;
    bool reached = false;
    bool eofReached = false;
    int keyPktsSent = 0;

    while (!reached) {
        int rrc = 0;
        if (!eofReached) {
            const int64_t r0 = QpcNow();
            rrc = av_read_frame(mr.fmt, pkt);
            res.demuxMs += ElapsedMs(r0, QpcNow());
            if (rrc >= 0) ++res.pktsRead;
        }
        if (rrc < 0 || eofReached) {
            eofReached = true;
            const int64_t d0 = QpcNow();
            avcodec_send_packet(dec.ctx, nullptr);
            for (;;) {
                int grc = avcodec_receive_frame(dec.ctx, frame);
                if (grc < 0) break;
                ++res.framesOut;
                double pts = (frame->best_effort_timestamp != AV_NOPTS_VALUE)
                                 ? static_cast<double>(frame->best_effort_timestamp - origin) * tb
                                 : targetSec;
                if (!keyframeOnly && sawPreTargetPkt && !gotFirstPts && pts > targetSec + staleGuardMargin) {
                    ++res.staleDropped;
                    av_frame_unref(frame);
                    continue;
                }
                if (!gotFirstPts) {
                    gotFirstPts = true;
                    res.firstPtsLeadSec = targetSec - pts;
                }
                if (keyframeOnly || pts + tol >= targetSec) {
                    if (gpuSync) gpuSync->SyncFrame(frame);
                    av_frame_unref(frame);
                    reached = true;
                    break;
                }
                av_frame_unref(frame);
            }
            res.decodeMs += ElapsedMs(d0, QpcNow());
            break;
        }

        if (pkt->stream_index != mr.videoIdx) {
            av_packet_unref(pkt);
            continue;
        }

        bool refineDiscard = false;
        if (pkt->pts != AV_NOPTS_VALUE) {
            const double pktPts = static_cast<double>(pkt->pts - origin) * tb;
            if (pktPts + tol < targetSec) {
                sawPreTargetPkt = true;
            }
            if (useRefineDiscard && !keyframeOnly && (pkt->flags & AV_PKT_FLAG_KEY) == 0 &&
                pktPts >= 0.0 && pktPts + refineSkipMargin < targetSec) {
                refineDiscard = true;
            }
        }
        if (refineDiscard && (pkt->flags & AV_PKT_FLAG_DISPOSABLE) != 0) {
            ++res.pktsSkipped;
            av_packet_unref(pkt);
            continue;
        }
        if (!keyframeOnly) {
            dec.ctx->skip_frame = refineDiscard ? AVDISCARD_NONREF : AVDISCARD_DEFAULT;
        }

        const int64_t d0 = QpcNow();
        int src = avcodec_send_packet(dec.ctx, pkt);
        if (src == AVERROR(EAGAIN)) {
            while (avcodec_receive_frame(dec.ctx, frame) >= 0) {
                ++res.framesOut;
                double pts = (frame->best_effort_timestamp != AV_NOPTS_VALUE)
                                 ? static_cast<double>(frame->best_effort_timestamp - origin) * tb
                                 : targetSec;
                if (!keyframeOnly && sawPreTargetPkt && !gotFirstPts && pts > targetSec + staleGuardMargin) {
                    ++res.staleDropped;
                    av_frame_unref(frame);
                    continue;
                }
                if (!gotFirstPts) {
                    gotFirstPts = true;
                    res.firstPtsLeadSec = targetSec - pts;
                }
                if (keyframeOnly || pts + tol >= targetSec) {
                    if (gpuSync) gpuSync->SyncFrame(frame);
                    av_frame_unref(frame);
                    reached = true;
                    break;
                }
                av_frame_unref(frame);
            }
            src = avcodec_send_packet(dec.ctx, pkt);
        }
        ++res.pktsSent;
        while (!reached) {
            int grc = avcodec_receive_frame(dec.ctx, frame);
            if (grc == AVERROR(EAGAIN) || grc == AVERROR_EOF) break;
            if (grc < 0) break;
            ++res.framesOut;
            double pts = (frame->best_effort_timestamp != AV_NOPTS_VALUE)
                             ? static_cast<double>(frame->best_effort_timestamp - origin) * tb
                             : targetSec;
            if (!keyframeOnly && sawPreTargetPkt && !gotFirstPts && pts > targetSec + staleGuardMargin) {
                ++res.staleDropped;
                av_frame_unref(frame);
                continue;
            }
            if (!gotFirstPts) {
                gotFirstPts = true;
                res.firstPtsLeadSec = targetSec - pts;
            }
            if (keyframeOnly || pts + tol >= targetSec) {
                if (gpuSync) gpuSync->SyncFrame(frame);
                av_frame_unref(frame);
                reached = true;
                break;
            }
            av_frame_unref(frame);
        }
        if (keyframeOnly && !reached) {
            ++keyPktsSent;
            if (((pkt->flags & AV_PKT_FLAG_KEY) != 0 && pkt->size > 256) || keyPktsSent >= 6) {
                avcodec_send_packet(dec.ctx, nullptr);
                while (avcodec_receive_frame(dec.ctx, frame) >= 0) {
                    ++res.framesOut;
                    if (gpuSync) gpuSync->SyncFrame(frame);
                    av_frame_unref(frame);
                    reached = true;
                    break;
                }
            }
        }
        res.decodeMs += ElapsedMs(d0, QpcNow());
        av_packet_unref(pkt);
    }

    res.totalMs = ElapsedMs(tStart, QpcNow());
    res.ok = reached;
    dec.ctx->skip_frame = AVDISCARD_DEFAULT;
    return res;
}

static void PrintUsage() {
    std::printf("Usage: bench_ffmpeg [options] <media_file> ...\n"
                "  --runs <N>         Iterations for open/seek benchmarks (default: 5)\n"
                "  --seq-frames <N>   Sequential frames to decode (default: 150)\n"
                "  --hw <auto|d3d11va|sw>  Decode acceleration (default: auto)\n"
                "  --threads <N>      Override decoder threads (0 = Deckard auto)\n"
                "  --dav1d-delay <N>  Override libdav1d max_frame_delay (0 = Deckard auto)\n"
                "  --trace-io         Count exact I/O read/seek calls during open\n"
                "  --hash-frames <N>  Hash N decoded SW frames for bit-exact check (default: 24)\n"
                "  --no-refine-skip   Disable Deckard AVDISCARD_NONREF/DISPOSABLE skip\n"
                "  --no-gpu-sync      Skip D3D11VA target-frame GPU completion sync (raw async submit)\n");
}

int wmain(int argc, wchar_t** argv) {
    setvbuf(stdout, nullptr, _IONBF, 0);
    av_log_set_level(AV_LOG_ERROR);
    int runs = 5;
    int seqFrames = 150;
    int reqThreads = 0;
    int dav1dDelay = 0;
    int hashFrames = 24;
    bool traceIo = false;
    bool useRefineSkip = true;
    bool useGpuSync = true;
    HwMode hwMode = HwMode::Auto;
    std::vector<std::wstring> files;

    for (int i = 1; i < argc; ++i) {
        std::wstring a = argv[i];
        if (a == L"--runs" && i + 1 < argc) runs = std::max(1, _wtoi(argv[++i]));
        else if (a == L"--seq-frames" && i + 1 < argc) seqFrames = std::max(10, _wtoi(argv[++i]));
        else if (a == L"--threads" && i + 1 < argc) reqThreads = _wtoi(argv[++i]);
        else if (a == L"--dav1d-delay" && i + 1 < argc) dav1dDelay = _wtoi(argv[++i]);
        else if (a == L"--hash-frames" && i + 1 < argc) hashFrames = std::max(0, _wtoi(argv[++i]));
        else if (a == L"--trace-io") traceIo = true;
        else if (a == L"--no-refine-skip") useRefineSkip = false;
        else if (a == L"--no-gpu-sync") useGpuSync = false;
        else if (a == L"--hw" && i + 1 < argc) {
            std::wstring m = argv[++i];
            if (m == L"d3d11va") hwMode = HwMode::D3D11VA;
            else if (m == L"sw") hwMode = HwMode::Software;
            else hwMode = HwMode::Auto;
        } else if (a == L"--help" || a == L"-h") {
            PrintUsage();
            return 0;
        } else {
            files.push_back(a);
        }
    }
    if (files.empty()) {
        PrintUsage();
        return 1;
    }

    D3D11Holder d3d;
    d3d.Init();

    std::printf("FFmpeg: avutil=%u.%u.%u avcodec=%u.%u.%u avformat=%u.%u.%u hw_concurrency=%u\n",
                avutil_version() >> 16, (avutil_version() >> 8) & 0xff, avutil_version() & 0xff,
                avcodec_version() >> 16, (avcodec_version() >> 8) & 0xff, avcodec_version() & 0xff,
                avformat_version() >> 16, (avformat_version() >> 8) & 0xff, avformat_version() & 0xff,
                std::thread::hardware_concurrency());

    for (const auto& wfile : files) {
        std::string path = WideToUtf8(wfile);
        WIN32_FILE_ATTRIBUTE_DATA attr{};
        uint64_t fileBytes = 0;
        if (GetFileAttributesExW(wfile.c_str(), GetFileExInfoStandard, &attr)) {
            fileBytes = (static_cast<uint64_t>(attr.nFileSizeHigh) << 32) | attr.nFileSizeLow;
        }

        std::printf("\n====================================================================\n");
        std::printf("FILE: %s (%.2f MB)\n", path.c_str(), static_cast<double>(fileBytes) / (1024.0 * 1024.0));

        // 1) Open & Probe benchmarks (header-only vs find_stream_info vs codec_open)
        std::vector<double> openHdrTimes, openFindTimes, fsiOnlyTimes, codecOpenTimes;
        OpenResult meta{};
        for (int r = 0; r < runs; ++r) {
            OpenResult cur{};
            if (!OpenMedia(path, false, false, cur)) {
                std::printf("ERROR: failed to open %s\n", path.c_str());
                break;
            }
            openHdrTimes.push_back(cur.openMs);
            if (r == 0) meta = cur; // keep metadata copy before closing
            {
                DecoderSession tmpDec;
                if (tmpDec.Open(cur, hwMode, &d3d, reqThreads, dav1dDelay)) {
                    codecOpenTimes.push_back(tmpDec.codecOpenMs);
                }
            }
            CloseOpenResult(cur);

            OpenResult cur2{};
            if (OpenMedia(path, true, false, cur2)) {
                openFindTimes.push_back(cur2.openMs + cur2.findStreamInfoMs);
                fsiOnlyTimes.push_back(cur2.findStreamInfoMs);
                CloseOpenResult(cur2);
            }
        }
        if (openHdrTimes.empty()) continue;

        uint64_t traceReads = 0, traceSeeks = 0, traceBytes = 0;
        if (traceIo) {
            OpenResult tr{};
            if (OpenMedia(path, false, true, tr)) {
                traceReads = tr.ioReadCalls;
                traceSeeks = tr.ioSeekCalls;
                traceBytes = tr.ioBytesRead;
                CloseOpenResult(tr);
            }
        }

        OpenResult sessOpen{};
        if (!OpenMedia(path, false, false, sessOpen)) continue;
        DecoderSession dec;
        if (!dec.Open(sessOpen, hwMode, &d3d, reqThreads, dav1dDelay)) {
            std::printf("ERROR: failed to open decoder\n");
            CloseOpenResult(sessOpen);
            continue;
        }

        std::printf("INFO: %dx%d @ %.3f fps | dur=%.2fs | codec=%s | active_dec=%s | idx=%d (kf=%d, avgGOP=%.2fs)\n",
                    sessOpen.width, sessOpen.height, sessOpen.fps, sessOpen.durationSec,
                    sessOpen.codecName.c_str(), dec.activeDecoder.c_str(),
                    sessOpen.indexEntries, sessOpen.keyframeEntries, sessOpen.avgGopSec);

        Stats sOpenHdr = ComputeStats(openHdrTimes);
        Stats sOpenFsi = ComputeStats(openFindTimes);
        Stats sFsiOnly = ComputeStats(fsiOnlyTimes);
        Stats sCodecOpen = ComputeStats(codecOpenTimes);
        std::printf("OPEN_HDR_MS:     med=%7.2f  p95=%7.2f  min=%7.2f  max=%7.2f  codec_open(med=%.2f p95=%.2f)\n",
                    sOpenHdr.median, sOpenHdr.p95, sOpenHdr.min, sOpenHdr.max,
                    sCodecOpen.median, sCodecOpen.p95);
        std::printf("OPEN+FSI_MS:     med=%7.2f  p95=%7.2f  (fsi_only med=%.2f)\n",
                    sOpenFsi.median, sOpenFsi.p95, sFsiOnly.median);
        if (traceIo) {
            std::printf("OPEN_IO_TRACE:   reads=%llu  seeks=%llu  bytes_read=%.2f MB\n",
                        static_cast<unsigned long long>(traceReads),
                        static_cast<unsigned long long>(traceSeeks),
                        static_cast<double>(traceBytes) / (1024.0 * 1024.0));
        }

        AVPacket* pkt = av_packet_alloc();
        AVFrame* frame = av_frame_alloc();

        D3D11Holder* gpuSync = useGpuSync ? &d3d : nullptr;

        // 2) Keyframe Seek across 10 positions x runs
        const double kfFracs[] = {0.11, 0.73, 0.37, 0.91, 0.04, 0.55, 0.22, 0.84, 0.16, 0.63};
        std::vector<double> kfTotals, kfSeeks, kfFlushes, kfDecs;
        for (int r = 0; r < runs; ++r) {
            for (double f : kfFracs) {
                double t = std::max(0.0, (sessOpen.durationSec - 1.0) * f);
                SeekSample s = RunSingleSeek(sessOpen, dec, t, true, useRefineSkip, gpuSync, pkt, frame);
                if (s.ok) {
                    kfTotals.push_back(s.totalMs);
                    kfSeeks.push_back(s.seekMs);
                    kfFlushes.push_back(s.flushMs);
                    kfDecs.push_back(s.decodeMs);
                }
            }
        }
        Stats sKf = ComputeStats(kfTotals);
        Stats sKfSeek = ComputeStats(kfSeeks);
        Stats sKfFlush = ComputeStats(kfFlushes);
        Stats sKfDec = ComputeStats(kfDecs);
        std::printf("KEYFRAME_SEEK:   med=%7.2f  p95=%7.2f  min=%7.2f  max=%7.2f  (seek=%.2f flush=%.2f dec=%.2f) [n=%zu]\n",
                    sKf.median, sKf.p95, sKf.min, sKf.max,
                    sKfSeek.median, sKfFlush.median, sKfDec.median, kfTotals.size());

        // 3) Exact Long-GOP Seek (same 5 positions as gpt-6.3 probe: 11%, 73%, 37%, 91%, 4%)
        const double exFracs[] = {0.11, 0.73, 0.37, 0.91, 0.04};
        std::vector<double> exTotals, exSeeks, exFlushes, exDemux, exDecs, exLeads;
        std::vector<double> exFrames;
        for (int r = 0; r < runs; ++r) {
            for (double f : exFracs) {
                double t = std::max(0.0, (sessOpen.durationSec - 1.0) * f);
                SeekSample s = RunSingleSeek(sessOpen, dec, t, false, useRefineSkip, gpuSync, pkt, frame);
                if (s.ok) {
                    exTotals.push_back(s.totalMs);
                    exSeeks.push_back(s.seekMs);
                    exFlushes.push_back(s.flushMs);
                    exDemux.push_back(s.demuxMs);
                    exDecs.push_back(s.decodeMs);
                    exLeads.push_back(s.firstPtsLeadSec);
                    exFrames.push_back(static_cast<double>(s.framesOut));
                }
            }
        }
        Stats sEx = ComputeStats(exTotals);
        Stats sExSeek = ComputeStats(exSeeks);
        Stats sExFlush = ComputeStats(exFlushes);
        Stats sExDemux = ComputeStats(exDemux);
        Stats sExDec = ComputeStats(exDecs);
        Stats sExLead = ComputeStats(exLeads);
        Stats sExFrm = ComputeStats(exFrames);
        std::printf("EXACT_SEEK:      med=%7.2f  p95=%7.2f  min=%7.2f  max=%7.2f  (seek=%.2f flush=%.2f demux=%.2f dec=%.2f | frames=%.0f lead=%.2fs) [n=%zu]\n",
                    sEx.median, sEx.p95, sEx.min, sEx.max,
                    sExSeek.median, sExFlush.median, sExDemux.median, sExDec.median,
                    sExFrm.median, sExLead.median, exTotals.size());

        // 4) Backward Scrub Burst (rapid backward steps + reversals around 50% of film)
        std::vector<double> bwTotals, bwSeeks, bwDecs;
        int bwStaleDropped = 0;
        double baseT = std::max(2.0, sessOpen.durationSec * 0.50);
        const double bwOffsets[] = {0.0, -0.4, -0.9, -1.6, -2.5, -2.1, -3.4, -4.8, -4.3, -6.0, -7.8, -7.2, -9.1, -11.0, -12.5};
        for (int r = 0; r < std::min(runs, 3); ++r) {
            for (double off : bwOffsets) {
                double t = std::clamp(baseT + off, 0.0, std::max(0.0, sessOpen.durationSec - 0.5));
                SeekSample s = RunSingleSeek(sessOpen, dec, t, false, useRefineSkip, gpuSync, pkt, frame);
                bwStaleDropped += s.staleDropped;
                if (s.ok) {
                    bwTotals.push_back(s.totalMs);
                    bwSeeks.push_back(s.seekMs);
                    bwDecs.push_back(s.decodeMs);
                }
            }
        }
        Stats sBw = ComputeStats(bwTotals);
        if (bwStaleDropped > 0) {
            std::printf("BACKWARD_SCRUB:  med=%7.2f  p95=%7.2f  min=%7.2f  max=%7.2f  (seek=%.2f dec=%.2f stale_dropped=%d) [n=%zu]\n",
                        sBw.median, sBw.p95, sBw.min, sBw.max,
                        ComputeStats(bwSeeks).median, ComputeStats(bwDecs).median, bwStaleDropped, bwTotals.size());
        } else {
            std::printf("BACKWARD_SCRUB:  med=%7.2f  p95=%7.2f  min=%7.2f  max=%7.2f  (seek=%.2f dec=%.2f) [n=%zu]\n",
                        sBw.median, sBw.p95, sBw.min, sBw.max,
                        ComputeStats(bwSeeks).median, ComputeStats(bwDecs).median, bwTotals.size());
        }

        // 5) Sequential Decode FPS (start at 10% into file)
        std::vector<double> seqFpsList, seqDemuxList, seqDecList;
        for (int r = 0; r < std::min(runs, 3); ++r) {
            double startT = std::max(0.0, sessOpen.durationSec * 0.10);
            AVStream* st = sessOpen.fmt->streams[sessOpen.videoIdx];
            int64_t ts = StreamOrigin(sessOpen.fmt, st) +
                         av_rescale_q(static_cast<int64_t>(startT * AV_TIME_BASE), AVRational{1, AV_TIME_BASE}, st->time_base);
            av_seek_frame(sessOpen.fmt, sessOpen.videoIdx, ts, AVSEEK_FLAG_BACKWARD);
            avcodec_flush_buffers(dec.ctx);
            dec.ctx->skip_frame = AVDISCARD_DEFAULT;

            int decodedCount = 0;
            double dmMs = 0.0, dcMs = 0.0;
            const int64_t s0 = QpcNow();
            bool eof = false;
            while (decodedCount < seqFrames) {
                int rrc = 0;
                if (!eof) {
                    const int64_t d0 = QpcNow();
                    rrc = av_read_frame(sessOpen.fmt, pkt);
                    dmMs += ElapsedMs(d0, QpcNow());
                }
                if (rrc < 0 || eof) {
                    eof = true;
                    const int64_t c0 = QpcNow();
                    avcodec_send_packet(dec.ctx, nullptr);
                    while (decodedCount < seqFrames && avcodec_receive_frame(dec.ctx, frame) >= 0) {
                        ++decodedCount;
                        if (gpuSync && decodedCount == seqFrames) gpuSync->SyncFrame(frame);
                        av_frame_unref(frame);
                    }
                    dcMs += ElapsedMs(c0, QpcNow());
                    break;
                }
                if (pkt->stream_index != sessOpen.videoIdx) {
                    av_packet_unref(pkt);
                    continue;
                }
                const int64_t c0 = QpcNow();
                int src = avcodec_send_packet(dec.ctx, pkt);
                if (src == AVERROR(EAGAIN)) {
                    while (decodedCount < seqFrames && avcodec_receive_frame(dec.ctx, frame) >= 0) {
                        ++decodedCount;
                        if (gpuSync && decodedCount == seqFrames) gpuSync->SyncFrame(frame);
                        av_frame_unref(frame);
                    }
                    avcodec_send_packet(dec.ctx, pkt);
                }
                while (decodedCount < seqFrames && avcodec_receive_frame(dec.ctx, frame) >= 0) {
                    ++decodedCount;
                    if (gpuSync && decodedCount == seqFrames) gpuSync->SyncFrame(frame);
                    av_frame_unref(frame);
                }
                dcMs += ElapsedMs(c0, QpcNow());
                av_packet_unref(pkt);
            }
            const double wallMs = ElapsedMs(s0, QpcNow());
            if (decodedCount > 0 && wallMs > 0.0) {
                seqFpsList.push_back(static_cast<double>(decodedCount) * 1000.0 / wallMs);
                seqDemuxList.push_back(dmMs);
                seqDecList.push_back(dcMs);
            }
        }
        Stats sSeq = ComputeStats(seqFpsList);
        std::printf("SEQ_DECODE_FPS:  med=%7.2f fps  min=%7.2f  max=%7.2f  (frames=%d, demux=%.1fms dec=%.1fms)\n",
                    sSeq.median, sSeq.min, sSeq.max, seqFrames,
                    ComputeStats(seqDemuxList).median, ComputeStats(seqDecList).median);

        // 6) Bit-exact decoded frame hash (from t=0, first hashFrames frames)
        if (hashFrames > 0) {
            AVStream* st = sessOpen.fmt->streams[sessOpen.videoIdx];
            av_seek_frame(sessOpen.fmt, sessOpen.videoIdx, StreamOrigin(sessOpen.fmt, st), AVSEEK_FLAG_BACKWARD);
            avcodec_flush_buffers(dec.ctx);
            uint64_t hash = 14695981039346656037ull;
            int hashed = 0;
            bool eof = false;
            AVFrame* swFrame = av_frame_alloc();
            while (hashed < hashFrames) {
                int rrc = eof ? AVERROR_EOF : av_read_frame(sessOpen.fmt, pkt);
                if (rrc < 0) {
                    eof = true;
                    avcodec_send_packet(dec.ctx, nullptr);
                    while (hashed < hashFrames && avcodec_receive_frame(dec.ctx, frame) >= 0) {
                        if (frame->format == AV_PIX_FMT_D3D11) {
                            if (av_hwframe_transfer_data(swFrame, frame, 0) >= 0) {
                                hash = HashFramePlanes(swFrame, hash);
                                av_frame_unref(swFrame);
                            }
                        } else {
                            hash = HashFramePlanes(frame, hash);
                        }
                        ++hashed;
                        av_frame_unref(frame);
                    }
                    break;
                }
                if (pkt->stream_index != sessOpen.videoIdx) {
                    av_packet_unref(pkt);
                    continue;
                }
                if (avcodec_send_packet(dec.ctx, pkt) == AVERROR(EAGAIN)) {
                    while (hashed < hashFrames && avcodec_receive_frame(dec.ctx, frame) >= 0) {
                        if (frame->format == AV_PIX_FMT_D3D11) {
                            if (av_hwframe_transfer_data(swFrame, frame, 0) >= 0) {
                                hash = HashFramePlanes(swFrame, hash);
                                av_frame_unref(swFrame);
                            }
                        } else {
                            hash = HashFramePlanes(frame, hash);
                        }
                        ++hashed;
                        av_frame_unref(frame);
                    }
                    avcodec_send_packet(dec.ctx, pkt);
                }
                while (hashed < hashFrames && avcodec_receive_frame(dec.ctx, frame) >= 0) {
                    if (frame->format == AV_PIX_FMT_D3D11) {
                        if (av_hwframe_transfer_data(swFrame, frame, 0) >= 0) {
                            hash = HashFramePlanes(swFrame, hash);
                            av_frame_unref(swFrame);
                        }
                    } else {
                        hash = HashFramePlanes(frame, hash);
                    }
                    ++hashed;
                    av_frame_unref(frame);
                }
                av_packet_unref(pkt);
            }
            av_frame_free(&swFrame);
            std::printf("BITEXACT_HASH:   frames=%d  fnv64=0x%016llx\n",
                        hashed, static_cast<unsigned long long>(hash));
        }

        av_packet_free(&pkt);
        av_frame_free(&frame);
        CloseOpenResult(sessOpen);
    }
    return 0;
}
