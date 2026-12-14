#!/usr/bin/env bash
# Self-contained 60-second Linux/macOS reproducible benchmark & parity verifier for deckard-ffmpeg.
# Zero private media files required: runs upstream checkasm --bench + synthesizes deterministic
# 4K/8K ProRes MOV clips & 4K 10-bit swscale pipelines against your system ffmpeg (if installed).
set -euo pipefail

DECKARD_BUILD="${1:-./build}"
STOCK_FFMPEG="${2:-$(command -v ffmpeg || true)}"
WORKDIR="${TMPDIR:-/tmp}/deckard-ffmpeg-public-bench"
mkdir -p "$WORKDIR"

DK_FF="$DECKARD_BUILD/ffmpeg"
DK_CHK="$DECKARD_BUILD/tests/checkasm/checkasm"
export LD_LIBRARY_PATH="$DECKARD_BUILD/libavcodec:$DECKARD_BUILD/libavformat:$DECKARD_BUILD/libavutil:$DECKARD_BUILD/libswscale:$DECKARD_BUILD/libswresample:$DECKARD_BUILD/libavfilter:${LD_LIBRARY_PATH:-}"
export DYLD_LIBRARY_PATH="$DECKARD_BUILD/libavcodec:$DECKARD_BUILD/libavformat:$DECKARD_BUILD/libavutil:$DECKARD_BUILD/libswscale:$DECKARD_BUILD/libswresample:$DECKARD_BUILD/libavfilter:${DYLD_LIBRARY_PATH:-}"

if [ ! -x "$DK_FF" ]; then
  echo "Usage: $0 <deckard_build_dir> [stock_ffmpeg_bin]"
  exit 1
fi

echo "======================================================================"
echo "  deckard-ffmpeg Public Reproducible Parity & Benchmark Suite (POSIX)"
echo "======================================================================"
echo "Deckard: $("$DK_FF" -version | head -n 1)"
if [ -n "$STOCK_FFMPEG" ] && [ -x "$STOCK_FFMPEG" ]; then
  echo "Stock:   $("$STOCK_FFMPEG" -version | head -n 1)"
fi

if [ -x "$DK_CHK" ]; then
  echo ""
  echo "[1/3] Upstream FFmpeg checkasm (sw_scale + proresdsp cycle benchmarks)..."
  "$DK_CHK" --test=sw_scale --bench --function="yuv2nv12cX_4_512*"
  "$DK_CHK" --test=sw_scale --bench --function="yuv2yuvX_8_4_0_512*"
  "$DK_CHK" --test=proresdsp --bench
fi

echo ""
echo "[2/3] Generating deterministic synthetic 4K 10-bit raw + 8K ProRes 4444 MOV..."
RAW4K="$WORKDIR/synth_4k_420p10.raw"
MOV8K="$WORKDIR/synth_8k_4444.mov"
python3 - "$RAW4K" <<'PY'
import os, sys
out = sys.argv[1]
if os.path.exists(out):
    sys.exit(0)
w, h = 3840, 2160
row_y = bytes(((128 + ((x >> 3) & 255) + ((x * 73) & 31)) & 1023).to_bytes(2, "little")[b] for x in range(w) for b in (0, 1))
row_uv = bytes(((512 + ((x >> 2) & 127)) & 1023).to_bytes(2, "little")[b] for x in range(w // 2) for b in (0, 1))
with open(out, "wb") as f:
    for y in range(h):
        f.write(row_y)
    for y in range(h // 2):
        f.write(row_uv)
    for y in range(h // 2):
        f.write(row_uv)
PY

if [ ! -f "$MOV8K" ]; then
  "$DK_FF" -y -v error -f rawvideo -pix_fmt yuv420p10le -s 3840x2160 -r 24 -stream_loop 15 -i "$RAW4K" \
    -vf scale=7680:4320:flags=bilinear -c:v prores_ks -profile:v 4 -qscale:v 9 -pix_fmt yuv444p10le -frames:v 16 "$MOV8K"
fi

echo ""
echo "[3/3] End-to-end 4K 10-bit swscale & 8K ProRes 4444 timing..."
bench_cmd() {
  local label="$1"; shift
  python3 - "$label" "$@" <<'PY'
import subprocess, sys, time
label = sys.argv[1]
cmd = sys.argv[2:]
t0 = time.perf_counter()
subprocess.run(cmd, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
dt = (time.perf_counter() - t0) * 1000.0
print(f"  {label:<44} {dt:7.1f} ms")
PY
}

bench_cmd "Deckard 4K10->1080p NV12 (20 frames)" "$DK_FF" -v error -stream_loop 19 -f rawvideo -pix_fmt yuv420p10le -s 3840x2160 -i "$RAW4K" -vf scale=1920:1080:flags=bilinear -pix_fmt nv12 -f null -
if [ -n "$STOCK_FFMPEG" ] && [ -x "$STOCK_FFMPEG" ]; then
  bench_cmd "Stock   4K10->1080p NV12 (20 frames)" "$STOCK_FFMPEG" -v error -stream_loop 19 -f rawvideo -pix_fmt yuv420p10le -s 3840x2160 -i "$RAW4K" -vf scale=1920:1080:flags=bilinear -pix_fmt nv12 -f null -
fi

bench_cmd "Deckard 4K10->1080p BGRA full (20 frames)" "$DK_FF" -v error -stream_loop 19 -f rawvideo -pix_fmt yuv420p10le -s 3840x2160 -i "$RAW4K" -vf scale=1920:1080:flags=bicubic+full_chroma_int -pix_fmt bgra -f null -
if [ -n "$STOCK_FFMPEG" ] && [ -x "$STOCK_FFMPEG" ]; then
  bench_cmd "Stock   4K10->1080p BGRA full (20 frames)" "$STOCK_FFMPEG" -v error -stream_loop 19 -f rawvideo -pix_fmt yuv420p10le -s 3840x2160 -i "$RAW4K" -vf scale=1920:1080:flags=bicubic+full_chroma_int -pix_fmt bgra -f null -
fi

bench_cmd "Deckard 4K10->1080p BGRA half (20 frames)" "$DK_FF" -v error -stream_loop 19 -f rawvideo -pix_fmt yuv420p10le -s 3840x2160 -i "$RAW4K" -vf scale=1920:1080:flags=bicubic -pix_fmt bgra -f null -
if [ -n "$STOCK_FFMPEG" ] && [ -x "$STOCK_FFMPEG" ]; then
  bench_cmd "Stock   4K10->1080p BGRA half (20 frames)" "$STOCK_FFMPEG" -v error -stream_loop 19 -f rawvideo -pix_fmt yuv420p10le -s 3840x2160 -i "$RAW4K" -vf scale=1920:1080:flags=bicubic -pix_fmt bgra -f null -
fi

bench_cmd "Deckard 8K ProRes 4444 decode (16 frames)" "$DK_FF" -v error -i "$MOV8K" -f null -
if [ -n "$STOCK_FFMPEG" ] && [ -x "$STOCK_FFMPEG" ]; then
  bench_cmd "Stock   8K ProRes 4444 decode (16 frames)" "$STOCK_FFMPEG" -v error -i "$MOV8K" -f null -
fi
echo "Done! Temporary clips stored in: $WORKDIR"
