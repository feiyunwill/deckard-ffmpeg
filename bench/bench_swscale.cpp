#define __STDC_CONSTANT_MACROS
#include <windows.h>
extern "C" {
#include <libavutil/cpu.h>
#include <libavutil/imgutils.h>
#include <libavutil/mem.h>
#include <libavutil/pixdesc.h>
#include <libswscale/swscale.h>
}
#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

static double QpcFreq() {
    LARGE_INTEGER f;
    QueryPerformanceFrequency(&f);
    return static_cast<double>(f.QuadPart);
}
static int64_t QpcNow() {
    LARGE_INTEGER c;
    QueryPerformanceCounter(&c);
    return c.QuadPart;
}

struct Img {
    AVPixelFormat fmt = AV_PIX_FMT_NONE;
    int w = 0, h = 0;
    uint8_t* data[4] = {};
    int linesize[4] = {};
    int rowBytes[4] = {};
    int planeH[4] = {};
    int nPlanes = 0;
    std::vector<uint8_t> raw[4];

    void Alloc(AVPixelFormat f, int width, int height, int padRight = 64) {
        fmt = f; w = width; h = height;
        const AVPixFmtDescriptor* desc = av_pix_fmt_desc_get(f);
        nPlanes = av_pix_fmt_count_planes(f);
        for (int p = 0; p < 4; ++p) { data[p] = nullptr; linesize[p] = 0; rowBytes[p] = 0; planeH[p] = 0; raw[p].clear(); }
        for (int p = 0; p < nPlanes; ++p) {
            rowBytes[p] = av_image_get_linesize(f, w, p);
            planeH[p] = (p == 1 || p == 2) ? AV_CEIL_RSHIFT(h, desc->log2_chroma_h) : h;
            linesize[p] = ((rowBytes[p] + padRight + 63) & ~63);
            raw[p].assign(static_cast<size_t>(linesize[p]) * planeH[p] + 64, 0xA5);
            uintptr_t base = reinterpret_cast<uintptr_t>(raw[p].data());
            uintptr_t aligned = (base + 31) & ~uintptr_t(31);
            data[p] = reinterpret_cast<uint8_t*>(aligned);
        }
    }

    void FillDeterministic(bool constant514 = false) {
        const AVPixFmtDescriptor* desc = av_pix_fmt_desc_get(fmt);
        int bits = desc->comp[0].depth;
        int maxv = (1 << bits) - 1;
        bool is16 = (bits > 8);
        for (int p = 0; p < nPlanes; ++p) {
            for (int y = 0; y < planeH[p]; ++y) {
                uint8_t* row = data[p] + static_cast<size_t>(y) * linesize[p];
                if (is16) {
                    int cnt = rowBytes[p] / 2;
                    uint16_t* r16 = reinterpret_cast<uint16_t*>(row);
                    for (int x = 0; x < cnt; ++x) {
                        uint16_t v;
                        if (constant514) {
                            v = 514;
                        } else {
                            // Mix extreme values (0, max, edges, ramps) to stress clamping & negative lobes
                            uint32_t hval = static_cast<uint32_t>(x * 2654435761u ^ y * 2246822519u ^ (p + 1) * 3266489917u);
                            if ((x & 15) == 0 && (y & 7) == 0) v = 0;
                            else if ((x & 15) == 1 && (y & 7) == 0) v = static_cast<uint16_t>(maxv);
                            else v = static_cast<uint16_t>((hval >> 16) % (maxv + 1));
                        }
                        r16[x] = v;
                    }
                } else {
                    for (int x = 0; x < rowBytes[p]; ++x) {
                        uint32_t hval = static_cast<uint32_t>(x * 2654435761u ^ y * 2246822519u ^ (p + 1) * 3266489917u);
                        row[x] = static_cast<uint8_t>(hval >> 24);
                    }
                }
            }
        }
    }

    void FillCanary(uint8_t c = 0xA5) {
        for (int p = 0; p < nPlanes; ++p) {
            std::memset(data[p], c, static_cast<size_t>(linesize[p]) * planeH[p]);
        }
    }
};

struct ParityCase {
    const char* name;
    AVPixelFormat srcFmt;
    int sw, sh;
    AVPixelFormat dstFmt;
    int dw, dh;
    int flags;
    int colorspace;
    int srcRange;
    bool const514;
};

static bool RunParityCase(const ParityCase& tc) {
    Img src, dstRef, dstNoAvx2, dstAvx;
    src.Alloc(tc.srcFmt, tc.sw, tc.sh, 64);
    src.FillDeterministic(tc.const514);
    dstRef.Alloc(tc.dstFmt, tc.dw, tc.dh, 64);
    dstNoAvx2.Alloc(tc.dstFmt, tc.dw, tc.dh, 64);
    dstAvx.Alloc(tc.dstFmt, tc.dw, tc.dh, 64);
    dstRef.FillCanary(0xA5);
    dstNoAvx2.FillCanary(0xA5);
    dstAvx.FillCanary(0xA5);

    auto runWithFlags = [&](int cpuFlags, Img& dst) -> bool {
        av_force_cpu_flags(cpuFlags);
        SwsContext* sws = sws_getContext(tc.sw, tc.sh, tc.srcFmt, tc.dw, tc.dh, tc.dstFmt,
                                         tc.flags, nullptr, nullptr, nullptr);
        if (!sws) return false;
        const int* coeffs = sws_getCoefficients(tc.colorspace);
        sws_setColorspaceDetails(sws, coeffs, tc.srcRange, coeffs, 1, 0, 1 << 16, 1 << 16);
        sws_scale(sws, src.data, src.linesize, 0, tc.sh, dst.data, dst.linesize);
        sws_freeContext(sws);
        return true;
    };

    if (!runWithFlags(0, dstRef)) {
        printf("FAIL [init ref] %s\n", tc.name);
        return false;
    }
    const int noAvx2Flags = AV_CPU_FLAG_MMX | AV_CPU_FLAG_MMXEXT | AV_CPU_FLAG_SSE |
                            AV_CPU_FLAG_SSE2 | AV_CPU_FLAG_SSE3 | AV_CPU_FLAG_SSSE3 |
                            AV_CPU_FLAG_SSE4 | AV_CPU_FLAG_SSE42 | AV_CPU_FLAG_AVX;
    if (!runWithFlags(noAvx2Flags, dstNoAvx2)) {
        printf("FAIL [init noavx2] %s\n", tc.name);
        return false;
    }
    if (!runWithFlags(-1, dstAvx)) {
        printf("FAIL [init avx] %s\n", tc.name);
        return false;
    }

    int pxDiffNoAvx2 = 0, pxDiffC = 0;
    int oobPlane[4] = {0, 0, 0, 0};
    for (int p = 0; p < dstRef.nPlanes; ++p) {
        for (int y = 0; y < dstRef.planeH[p]; ++y) {
            const uint8_t* rc = dstRef.data[p] + static_cast<size_t>(y) * dstRef.linesize[p];
            const uint8_t* rn = dstNoAvx2.data[p] + static_cast<size_t>(y) * dstNoAvx2.linesize[p];
            const uint8_t* a  = dstAvx.data[p] + static_cast<size_t>(y) * dstAvx.linesize[p];
            for (int x = 0; x < dstRef.rowBytes[p]; ++x) {
                if (rn[x] != a[x]) ++pxDiffNoAvx2;
                if (rc[x] != a[x]) ++pxDiffC;
            }
            for (int x = dstRef.rowBytes[p]; x < dstRef.linesize[p]; ++x) {
                if (a[x] != 0xA5 && rn[x] == 0xA5) ++oobPlane[p];
            }
        }
    }

    int newOob = oobPlane[0] + oobPlane[1] + oobPlane[2] + oobPlane[3];
    const bool strictC = (tc.dstFmt == AV_PIX_FMT_NV12 || tc.dstFmt == AV_PIX_FMT_NV21 ||
                          tc.dstFmt == AV_PIX_FMT_YUV420P || tc.dstFmt == AV_PIX_FMT_GRAY8 ||
                          (tc.flags & SWS_BITEXACT) != 0);
    bool ok = (pxDiffNoAvx2 == 0 && (!strictC || pxDiffC == 0) && newOob == 0);
    printf("%s %-42s vsNoAvx2=%-4d vsC=%-4d newOOB=%d(p0=%d,p1=%d)\n",
           ok ? "PASS" : "FAIL", tc.name, pxDiffNoAvx2, pxDiffC, newOob, oobPlane[0], oobPlane[1]);
    fflush(stdout);
    return ok;
}

struct BenchCase {
    const char* name;
    AVPixelFormat srcFmt;
    int sw, sh;
    AVPixelFormat dstFmt;
    int dw, dh;
    int flags;
    int iters;
};

static void RunBenchCase(const BenchCase& bc) {
    av_force_cpu_flags(-1);
    Img src, dst;
    src.Alloc(bc.srcFmt, bc.sw, bc.sh, 64);
    src.FillDeterministic(false);
    dst.Alloc(bc.dstFmt, bc.dw, bc.dh, 64);
    SwsContext* sws = sws_getContext(bc.sw, bc.sh, bc.srcFmt, bc.dw, bc.dh, bc.dstFmt,
                                     bc.flags, nullptr, nullptr, nullptr);
    if (!sws) { printf("BENCH_ERR %s\n", bc.name); return; }
    const int* coeffs = sws_getCoefficients(SWS_CS_ITU709);
    sws_setColorspaceDetails(sws, coeffs, 0, coeffs, 1, 0, 1 << 16, 1 << 16);

    // Warmup
    for (int i = 0; i < 3; ++i)
        sws_scale(sws, src.data, src.linesize, 0, bc.sh, dst.data, dst.linesize);

    double freq = QpcFreq();
    std::vector<double> times;
    for (int r = 0; r < 5; ++r) {
        int64_t t0 = QpcNow();
        for (int i = 0; i < bc.iters; ++i)
            sws_scale(sws, src.data, src.linesize, 0, bc.sh, dst.data, dst.linesize);
        double ms = (static_cast<double>(QpcNow() - t0) * 1000.0 / freq) / bc.iters;
        times.push_back(ms);
    }
    std::sort(times.begin(), times.end());
    double med = times[times.size() / 2];
    double fps = 1000.0 / med;
    printf("BENCH %-46s med=%7.3f ms (%7.1f fps)\n", bc.name, med, fps);
    fflush(stdout);
    sws_freeContext(sws);
}

int main(int argc, char** argv) {
    bool doParity = true, doBench = true;
    for (int i = 1; i < argc; ++i) {
        if (std::strcmp(argv[i], "--parity-only") == 0) doBench = false;
        if (std::strcmp(argv[i], "--bench-only") == 0) doParity = false;
    }

    if (doParity) {
        std::vector<ParityCase> cases = {
            // 1. Upstream NV12/NV21 dither + overrun reproducer
            {"nv12_const514_64x32->32x16_bilin",    AV_PIX_FMT_YUV420P10LE, 64, 32, AV_PIX_FMT_NV12, 32, 16, SWS_BILINEAR, SWS_CS_ITU709, 0, true},
            {"nv12_const514_64x32->32x16_bitexact", AV_PIX_FMT_YUV420P10LE, 64, 32, AV_PIX_FMT_NV12, 32, 16, SWS_BILINEAR|SWS_BITEXACT, SWS_CS_ITU709, 0, true},
            {"nv12_const514_68x32->34x16_oob",      AV_PIX_FMT_YUV420P10LE, 68, 32, AV_PIX_FMT_NV12, 34, 16, SWS_BILINEAR, SWS_CS_ITU709, 0, true},
            {"nv21_68x32->34x16_oob",               AV_PIX_FMT_YUV420P10LE, 68, 32, AV_PIX_FMT_NV21, 34, 16, SWS_BICUBIC,  SWS_CS_ITU709, 0, false},
            {"nv12_94x48->46x24_lanczos",           AV_PIX_FMT_YUV420P10LE, 94, 48, AV_PIX_FMT_NV12, 46, 24, SWS_LANCZOS,  SWS_CS_ITU709, 0, false},
            {"nv12_128x64->50x22_bilin",            AV_PIX_FMT_YUV420P10LE,128, 64, AV_PIX_FMT_NV12, 50, 22, SWS_BILINEAR, SWS_CS_ITU709, 0, false},
            {"nv12_2to1_10bit_76x40->38x20_half",   AV_PIX_FMT_YUV420P10LE, 76, 40, AV_PIX_FMT_NV12, 38, 20, SWS_BILINEAR, SWS_CS_ITU709, 0, false},
            {"nv12_2to1_10bit_76x40->38x20_fullr",  AV_PIX_FMT_YUV420P10LE, 76, 40, AV_PIX_FMT_NV12, 38, 20, SWS_BILINEAR, SWS_CS_ITU709, 1, false},
            {"nv12_2to1_10bit_100x48->50x24_bitex", AV_PIX_FMT_YUV420P10LE,100, 48, AV_PIX_FMT_NV12, 50, 24, SWS_BILINEAR|SWS_BITEXACT, SWS_CS_ITU709, 0, false},
            {"nv12_4k_to_1080p_full_parity",        AV_PIX_FMT_YUV420P10LE,3840,2160,AV_PIX_FMT_NV12,1920,1080,SWS_BILINEAR, SWS_CS_ITU709, 0, false},
            {"yuv420p_10bit_76x40->38x20_bitex",    AV_PIX_FMT_YUV420P10LE, 76, 40, AV_PIX_FMT_YUV420P,38,20,SWS_BILINEAR|SWS_BITEXACT, SWS_CS_ITU709, 0, false},
            {"yuv420p_12bit_128x64->64x32_bicub",   AV_PIX_FMT_YUV420P12LE,128, 64, AV_PIX_FMT_NV12, 64, 32, SWS_BICUBIC,  SWS_CS_BT2020, 0, false},
            {"gray8_10bit_74x36->37x18_odd_dstw",   AV_PIX_FMT_YUV420P10LE, 74, 36, AV_PIX_FMT_GRAY8,37, 18, SWS_BILINEAR|SWS_BITEXACT, SWS_CS_ITU709, 0, false},

            // 2. Full-chroma packed 32-bit RGB: _full_1 (same height), _full_2 (upscale), _full_X (downscale/bicubic/lanczos)
            {"full1_420p10_bgra_67x32",             AV_PIX_FMT_YUV420P10LE, 68, 32, AV_PIX_FMT_BGRA, 67, 32, SWS_BILINEAR|SWS_FULL_CHR_H_INT, SWS_CS_ITU709, 0, false},
            {"full1_420p10_rgba_67x32",             AV_PIX_FMT_YUV420P10LE, 68, 32, AV_PIX_FMT_RGBA, 67, 32, SWS_BILINEAR|SWS_FULL_CHR_H_INT, SWS_CS_ITU709, 0, false},
            {"full1_420p10_abgr_67x32",             AV_PIX_FMT_YUV420P10LE, 68, 32, AV_PIX_FMT_ABGR, 67, 32, SWS_BILINEAR|SWS_FULL_CHR_H_INT, SWS_CS_ITU709, 0, false},
            {"full1_420p10_argb_67x32",             AV_PIX_FMT_YUV420P10LE, 68, 32, AV_PIX_FMT_ARGB, 67, 32, SWS_BILINEAR|SWS_FULL_CHR_H_INT, SWS_CS_ITU709, 0, false},
            {"full1_422p10_bgra_67x32_uval0",       AV_PIX_FMT_YUV422P10LE, 68, 32, AV_PIX_FMT_BGRA, 67, 32, SWS_BILINEAR|SWS_FULL_CHR_H_INT, SWS_CS_ITU709, 0, false},
            {"full1_444p12_rgba_67x32_bt2020",      AV_PIX_FMT_YUV444P12LE, 67, 32, AV_PIX_FMT_RGBA, 67, 32, SWS_BILINEAR|SWS_FULL_CHR_H_INT, SWS_CS_BT2020, 1, false},

            {"full2_420p10_bgra_64x32->97x53",      AV_PIX_FMT_YUV420P10LE, 64, 32, AV_PIX_FMT_BGRA, 97, 53, SWS_BILINEAR|SWS_FULL_CHR_H_INT, SWS_CS_ITU709, 0, false},
            {"full2_420p10_rgba_64x32->97x53",      AV_PIX_FMT_YUV420P10LE, 64, 32, AV_PIX_FMT_RGBA, 97, 53, SWS_BILINEAR|SWS_FULL_CHR_H_INT, SWS_CS_ITU709, 0, false},
            {"full2_422p10_abgr_64x32->97x53",      AV_PIX_FMT_YUV422P10LE, 64, 32, AV_PIX_FMT_ABGR, 97, 53, SWS_BILINEAR|SWS_FULL_CHR_H_INT, SWS_CS_BT2020, 1, false},
            {"full2_444p12_argb_64x32->97x53",      AV_PIX_FMT_YUV444P12LE, 64, 32, AV_PIX_FMT_ARGB, 97, 53, SWS_BILINEAR|SWS_FULL_CHR_H_INT, SWS_CS_ITU709, 0, false},

            {"fullX_420p10_bgra_128x64->67x33_bi",  AV_PIX_FMT_YUV420P10LE,128, 64, AV_PIX_FMT_BGRA, 67, 33, SWS_BILINEAR|SWS_FULL_CHR_H_INT, SWS_CS_ITU709, 0, false},
            {"fullX_420p10_rgba_128x64->67x33_bc",  AV_PIX_FMT_YUV420P10LE,128, 64, AV_PIX_FMT_RGBA, 67, 33, SWS_BICUBIC |SWS_FULL_CHR_H_INT, SWS_CS_ITU709, 0, false},
            {"fullX_420p10_abgr_128x64->67x33_la",  AV_PIX_FMT_YUV420P10LE,128, 64, AV_PIX_FMT_ABGR, 67, 33, SWS_LANCZOS |SWS_FULL_CHR_H_INT, SWS_CS_BT2020, 1, false},
            {"fullX_422p10_argb_128x64->67x33_la",  AV_PIX_FMT_YUV422P10LE,128, 64, AV_PIX_FMT_ARGB, 67, 33, SWS_LANCZOS |SWS_FULL_CHR_H_INT, SWS_CS_ITU709, 0, false},
            {"fullX_444p12_bgra_128x64->67x33_la",  AV_PIX_FMT_YUV444P12LE,128, 64, AV_PIX_FMT_BGRA, 67, 33, SWS_LANCZOS |SWS_FULL_CHR_H_INT, SWS_CS_BT2020, 0, false},
            {"fullX_420p10_bgra_64x32->5x17_tiny",  AV_PIX_FMT_YUV420P10LE, 64, 32, AV_PIX_FMT_BGRA,  5, 17, SWS_LANCZOS |SWS_FULL_CHR_H_INT, SWS_CS_ITU709, 0, false},

            // 3. Half-chroma packed 32-bit RGB (default without SWS_FULL_CHR_H_INT)
            {"halfX_420p10_bgra_128x64->67x33_bi",  AV_PIX_FMT_YUV420P10LE,128, 64, AV_PIX_FMT_BGRA, 67, 33, SWS_BILINEAR, SWS_CS_ITU709, 0, false},
            {"halfX_420p10_rgba_128x64->66x33_bc",  AV_PIX_FMT_YUV420P10LE,128, 64, AV_PIX_FMT_RGBA, 66, 33, SWS_BICUBIC,  SWS_CS_ITU709, 0, false},
            {"halfX_422p10_abgr_128x64->68x33_la",  AV_PIX_FMT_YUV422P10LE,128, 64, AV_PIX_FMT_ABGR, 68, 33, SWS_LANCZOS,  SWS_CS_BT2020, 1, false},
            {"halfX_444p12_argb_128x64->64x32_la",  AV_PIX_FMT_YUV444P12LE,128, 64, AV_PIX_FMT_ARGB, 64, 32, SWS_LANCZOS,  SWS_CS_ITU709, 0, false},

            // 4. P010LE: unscaled + l1 + lX + cX
            {"p010_unscaled_66x32",                 AV_PIX_FMT_YUV420P10LE, 66, 32, AV_PIX_FMT_P010LE, 66, 32, SWS_BILINEAR, SWS_CS_ITU709, 0, false},
            {"p010_unscaled_34x16",                 AV_PIX_FMT_YUV420P10LE, 34, 16, AV_PIX_FMT_P010LE, 34, 16, SWS_BILINEAR, SWS_CS_ITU709, 0, false},
            {"p010_l1_422p10_128x64->98x64",        AV_PIX_FMT_YUV422P10LE,128, 64, AV_PIX_FMT_P010LE, 98, 64, SWS_BILINEAR, SWS_CS_ITU709, 0, false},
            {"p010_lX_420p10_128x64->66x34_bi",     AV_PIX_FMT_YUV420P10LE,128, 64, AV_PIX_FMT_P010LE, 66, 34, SWS_BILINEAR, SWS_CS_ITU709, 0, false},
            {"p010_lX_422p10_128x64->66x34_bc",     AV_PIX_FMT_YUV422P10LE,128, 64, AV_PIX_FMT_P010LE, 66, 34, SWS_BICUBIC,  SWS_CS_ITU709, 0, false},
            {"p010_lX_444p12_128x64->66x34_la",     AV_PIX_FMT_YUV444P12LE,128, 64, AV_PIX_FMT_P010LE, 66, 34, SWS_LANCZOS,  SWS_CS_BT2020, 0, false},
            {"p010_lX_420p10_64x32->6x18_tiny",     AV_PIX_FMT_YUV420P10LE, 64, 32, AV_PIX_FMT_P010LE,  6, 18, SWS_LANCZOS,  SWS_CS_ITU709, 0, false},
        };

        int passed = 0;
        for (const auto& tc : cases) {
            if (RunParityCase(tc)) ++passed;
        }
        printf("PARITY_SUMMARY: %d / %zu passed\n", passed, cases.size());
        if (passed != static_cast<int>(cases.size())) return 1;
    }

    if (doBench) {
        std::vector<BenchCase> bcases = {
            {"4K_420p10 -> 4K_BGRA   (full_1 bilin)",  AV_PIX_FMT_YUV420P10LE, 3840, 2160, AV_PIX_FMT_BGRA,   3840, 2160, SWS_BILINEAR|SWS_FULL_CHR_H_INT, 8},
            {"4K_420p10 -> 1080p_BGRA(full_X bicub)",  AV_PIX_FMT_YUV420P10LE, 3840, 2160, AV_PIX_FMT_BGRA,   1920, 1080, SWS_BICUBIC |SWS_FULL_CHR_H_INT, 10},
            {"4K_420p10 -> 1080p_BGRA(full_X lancz)",  AV_PIX_FMT_YUV420P10LE, 3840, 2160, AV_PIX_FMT_BGRA,   1920, 1080, SWS_LANCZOS |SWS_FULL_CHR_H_INT, 10},
            {"1080_420p10->4K_BGRA   (full_2 bilin)",  AV_PIX_FMT_YUV420P10LE, 1920, 1080, AV_PIX_FMT_BGRA,   3840, 2160, SWS_BILINEAR|SWS_FULL_CHR_H_INT, 8},
            {"4K_420p10 -> 1080p_BGRA(half_X bicub)",  AV_PIX_FMT_YUV420P10LE, 3840, 2160, AV_PIX_FMT_BGRA,   1920, 1080, SWS_BICUBIC,                     10},
            {"4K_444p12 -> 1080p_BGRA(full_X bicub)",  AV_PIX_FMT_YUV444P12LE, 3840, 2160, AV_PIX_FMT_BGRA,   1920, 1080, SWS_BICUBIC |SWS_FULL_CHR_H_INT, 10},
            {"4K_420p10 -> 4K_P010LE (unscaled)",      AV_PIX_FMT_YUV420P10LE, 3840, 2160, AV_PIX_FMT_P010LE, 3840, 2160, SWS_BILINEAR,                    20},
            {"4K_422p10 -> 1080p_P010(bicubic)",       AV_PIX_FMT_YUV422P10LE, 3840, 2160, AV_PIX_FMT_P010LE, 1920, 1080, SWS_BICUBIC,                     10},
            {"4K_420p10 -> 1080p_NV12(fixed bilin)",   AV_PIX_FMT_YUV420P10LE, 3840, 2160, AV_PIX_FMT_NV12,   1920, 1080, SWS_BILINEAR,                    10},
        };
        for (const auto& bc : bcases) RunBenchCase(bc);
    }

    return 0;
}
