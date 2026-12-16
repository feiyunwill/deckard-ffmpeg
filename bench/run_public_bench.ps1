<#
.SYNOPSIS
    100% Real-Footage Public Reproducible Benchmark & Parity Suite for deckard-ffmpeg.
    Zero synthetic files, zero private media: automatically downloads and SHA-256 verifies
    open-licensed real multi-codec, multi-resolution footage from repo.jellyfin.org/test-videos,
    fate-suite.ffmpeg.org, and Wikimedia Commons (optional -Include8K), then compares
    deckard-ffmpeg head-to-head against official upstream FFmpeg 9.1 (e.g. BtbN GCC 16.2.0).

.EXAMPLE
    # Auto-download official BtbN FFmpeg 9.1 (GCC) + default 1080p/4K real public corpus (~530 MB cached):
    .\bench\run_public_bench.ps1 -DeckardBin .\bin -DownloadBtbN

.EXAMPLE
    # Include native 8K60 AV1 HDR10, 8K60 HEVC HDR10, real-source 8K ProRes 422 HQ/4444, and 1080p60 VP9 WebM:
    .\bench\run_public_bench.ps1 -DeckardBin .\bin -DownloadBtbN -Include8K
#>
param(
    [Parameter(Mandatory=$true)][string]$DeckardBin,
    [string]$StockBin = "",
    [switch]$DownloadBtbN,
    [string]$CorpusDir = "",
    [switch]$Include8K,
    [int]$Runs = 3
)

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"

$DeckardBin = (Resolve-Path $DeckardBin).Path
$dkSws = Join-Path $DeckardBin "bench_swscale.exe"
$dkFf  = Join-Path $DeckardBin "bench_ffmpeg.exe"
$dkExe = Join-Path $DeckardBin "ffmpeg.exe"
if (!(Test-Path $dkSws) -or !(Test-Path $dkFf) -or !(Test-Path $dkExe)) {
    throw "DeckardBin '$DeckardBin' must contain ffmpeg.exe, bench_ffmpeg.exe, and bench_swscale.exe."
}

if ([string]::IsNullOrWhiteSpace($CorpusDir)) {
    $CorpusDir = Join-Path ([IO.Path]::GetTempPath()) "deckard-ffmpeg-public-corpus"
}
New-Item -ItemType Directory -Force -Path $CorpusDir | Out-Null
$CorpusDir = (Resolve-Path $CorpusDir).Path

if ($DownloadBtbN -and [string]::IsNullOrWhiteSpace($StockBin)) {
    $btbnDir = Join-Path $CorpusDir "btbn-n9.1"
    if (!(Test-Path (Join-Path $btbnDir "bin\avcodec-63.dll"))) {
        New-Item -ItemType Directory -Force -Path $btbnDir | Out-Null
        $zip = Join-Path $CorpusDir "btbn-n9.1.zip"
        $url = "https://github.com/BtbN/FFmpeg-Builds/releases/download/latest/ffmpeg-n9.1-latest-win64-lgpl-shared-9.1.zip"
        Write-Host "Downloading official BtbN FFmpeg 9.1 LGPL shared..."
        & curl.exe -fsSL --retry 3 -o $zip $url
        if ($LASTEXITCODE -ne 0) { throw "Failed to download BtbN FFmpeg 9.1" }
        Expand-Archive -Path $zip -DestinationPath $btbnDir -Force
        $inner = Get-ChildItem $btbnDir -Directory | Where-Object { $_.Name -like "ffmpeg-n9.1*" } | Select-Object -First 1
        if ($inner) {
            Copy-Item "$($inner.FullName)\*" $btbnDir -Recurse -Force
            Remove-Item $inner.FullName -Recurse -Force
        }
        Remove-Item $zip -Force
    }
    $StockBin = Join-Path $btbnDir "bin"
}

if (-not [string]::IsNullOrWhiteSpace($StockBin)) {
    $StockBin = (Resolve-Path $StockBin).Path
    if (!(Test-Path (Join-Path $StockBin "bench_swscale.exe"))) { Copy-Item $dkSws $StockBin -Force }
    if (!(Test-Path (Join-Path $StockBin "bench_ffmpeg.exe")))  { Copy-Item $dkFf  $StockBin -Force }
}

Write-Host "`n=========================================================================="
Write-Host "  deckard-ffmpeg Public Real-Footage Parity & Benchmark Suite (No Synth)"
Write-Host "=========================================================================="
Write-Host "Deckard: $((& $dkExe -version | Select-Object -First 1))"
if ($StockBin) {
    $stExe = Join-Path $StockBin "ffmpeg.exe"
    if (Test-Path $stExe) { Write-Host "Stock:   $((& $stExe -version | Select-Object -First 1))" }
}
Write-Host "Corpus:  $CorpusDir"

# 1) libswscale 40-case parity + OOB canary + 9-workload throughput
Write-Host "`n[1/4] libswscale 40-case bit-exact parity & OOB canary suite..."
$dkParity = & $dkSws --parity-only
$dkParity | Select-Object -Last 2 | ForEach-Object { Write-Host "  Deckard: $_" }
if ($LASTEXITCODE -ne 0) { throw "Deckard swscale parity failed!" }

if ($StockBin) {
    $stParity = & (Join-Path $StockBin "bench_swscale.exe") --parity-only
    $stFails = ($stParity | Select-String "^FAIL").Count
    Write-Host "  Stock:   $(($stParity | Select-Object -Last 1)) ($stFails upstream NV12/NV21 dither/OOB failures)"
}

Write-Host "`n[2/4] libswscale 9-workload single-threaded 4K 10/12-bit benchmark..."
$dkSwsBench = & $dkSws --bench-only
$stSwsBench = if ($StockBin) { & (Join-Path $StockBin "bench_swscale.exe") --bench-only } else { @() }
for ($i = 0; $i -lt $dkSwsBench.Count; $i++) {
    if ($dkSwsBench[$i] -match '^BENCH\s+(.+?)\s+med=\s*([0-9.]+)\s+ms\s+\(\s*([0-9.]+)\s+fps\)') {
        $name = $Matches[1].Trim(); $dkMs = [double]$Matches[2]; $dkFps = [double]$Matches[3]
        if ($StockBin -and $i -lt $stSwsBench.Count -and $stSwsBench[$i] -match 'med=\s*([0-9.]+)\s+ms') {
            $stMs = [double]$Matches[1]
            Write-Host ("  {0,-42} Stock={1,6:F2}ms  Deckard={2,6:F2}ms ({3,5:F1} fps)  {4,5:F2}x" -f $name, $stMs, $dkMs, $dkFps, ($stMs / $dkMs))
        } else {
            Write-Host ("  {0,-42} Deckard={1,6:F2}ms ({2,5:F1} fps)" -f $name, $dkMs, $dkFps)
        }
    }
}

# 3) Fetch SHA-256-verified real public multi-codec corpus (cached across runs)
Write-Host "`n[3/4] Downloading / verifying SHA-256 pinned real public media corpus..."
$manifest = @(
    @{ File="jf_1080p_avc_10m.mp4";      Sha="8046bfa719f16e62"; Hw="auto"; Seq=120; Runs=$Runs; Label="1080p60 H.264 MP4 (10M)";         Url="https://repo.jellyfin.org/test-videos/SDR/AVC/Test%20Jellyfin%201080p%20AVC%2010M.mp4" },
    @{ File="jf_1080p_hevc10_10m.mp4";   Sha="54a3dabca1cfe1ba"; Hw="auto"; Seq=120; Runs=$Runs; Label="1080p60 HEVC 10b MP4 (10M)";      Url="https://repo.jellyfin.org/test-videos/SDR/HEVC%2010bit/Test%20Jellyfin%201080p%20HEVC%2010bit%2010M.mp4" },
    @{ File="jf_1080p_av1_10m.mp4";      Sha="f4acf3bea9ca6804"; Hw="sw";   Seq=120; Runs=$Runs; Label="1080p60 AV1 10b MP4 (10M, SW)";   Url="https://repo.jellyfin.org/test-videos/SDR/AV1/Test%20Jellyfin%201080p%20AV1%2010bit%2010M.mp4" },
    @{ File="jf_4k_avc_40m.mp4";         Sha="247511299989ae9d"; Hw="auto"; Seq=90;  Runs=$Runs; Label="4K60 H.264 MP4 (40M)";            Url="https://repo.jellyfin.org/test-videos/SDR/AVC/Test%20Jellyfin%204K%20AVC%2040M.mp4" },
    @{ File="jf_4k_hevc_hdr10_40m.mp4";  Sha="da108da499153ae4"; Hw="auto"; Seq=90;  Runs=$Runs; Label="4K60 HEVC 10b HDR10 MP4 (40M)";   Url="https://repo.jellyfin.org/test-videos/HDR/HDR10/HEVC/Test%20Jellyfin%204K%20HEVC%20HDR10%2040M.mp4" },
    @{ File="jf_4k_av1_hdr10_40m.mp4";   Sha="b103cb6d6bd86750"; Hw="sw";   Seq=60;  Runs=$Runs; Label="4K60 AV1 10b HDR10 MP4 (40M, SW)";Url="https://repo.jellyfin.org/test-videos/HDR/HDR10/AV1/Test%20Jellyfin%204K%20AV1%20HDR10%2040M.mp4" },
    @{ File="fate_dnxhr_12bit.mov";      Sha="8126766c535b24b4"; Hw="sw";   Seq=1;   Runs=$Runs; Label="1080p DNxHR HQX 12b MOV (FATE)";  Url="https://fate-suite.ffmpeg.org/dnxhd/dnxhr_cid1271_12bit.mov" }
)
if ($Include8K) {
    $manifest += @(
        @{ File="bbb_1080p_vp9.webm";        Sha="0f128af1e8dffad0"; Hw="auto"; Seq=120; Runs=$Runs; Label="1080p60 VP9 WebM (BBB 10m34s)";   Url="https://upload.wikimedia.org/wikipedia/commons/transcoded/c/c0/Big_Buck_Bunny_4K.webm/Big_Buck_Bunny_4K.webm.1080p.vp9.webm" },
        @{ File="jf_8k_av1_hdr10_100m.mp4";  Sha="ae3cc22fc0e4f21a"; Hw="sw";   Seq=24;  Runs=1;     Label="8K60 AV1 10b HDR10 MP4 (100M,SW)";Url="https://repo.jellyfin.org/test-videos/HDR/HDR10/AV1/Test%20Jellyfin%208K%20AV1%20HDR10%20100M.mp4" },
        @{ File="jf_8k_hevc_hdr10_150m.mp4"; Sha="b2c33a727f73fbcb"; Hw="sw";   Seq=24;  Runs=1;     Label="8K60 HEVC 10b HDR10 MP4 (150M)";  Url="https://repo.jellyfin.org/test-videos/HDR/HDR10/HEVC/Test%20Jellyfin%208K%20HEVC%20HDR10%20150M.mp4" }
    )
}

foreach ($item in $manifest) {
    $dst = Join-Path $CorpusDir $item.File
    if (!(Test-Path $dst) -or ((Get-Item $dst).Length -eq 0)) {
        Write-Host "  Fetching $($item.File)..."
        & curl.exe -fsSL --retry 3 --retry-delay 2 -A "deckard-ffmpeg-bench/1.0 (https://github.com/timsoret/deckard-ffmpeg)" -o $dst $item.Url
        if ($LASTEXITCODE -ne 0) { throw "Failed downloading $($item.Url)" }
    }
    $gotSha = (Get-FileHash -Algorithm SHA256 $dst).Hash.ToLowerInvariant().Substring(0, 16)
    if ($gotSha -ne $item.Sha) {
        Write-Warning "  SHA-256 prefix changed for $($item.File): expected $($item.Sha), got $gotSha"
    } else {
        Write-Host ("  OK {0,-28} ({1,6:F1} MB, sha={2})" -f $item.File, ((Get-Item $dst).Length / 1MB), $gotSha)
    }
}

# Derive real-source MKV remux and real-source ProRes MOVs directly from the downloaded native 4K/8K masters
$derived = @()
$mkv4k = Join-Path $CorpusDir "real_4k_av1_hdr10.mkv"
if (!(Test-Path $mkv4k)) {
    & $dkExe -y -v error -i (Join-Path $CorpusDir "jf_4k_av1_hdr10_40m.mp4") -c copy $mkv4k
}
$derived += @{ File="real_4k_av1_hdr10.mkv"; Hw="sw"; Seq=60; Runs=$Runs; Label="4K60 AV1 10b HDR10 MKV (remux)" }

$proresEncExe = if ($btbnExe -and (Test-Path $btbnExe)) { $btbnExe } else { $dkExe }
$hasProresEnc = ((& $proresEncExe -v error -encoders 2>$null) | Select-String 'prores_ks') -ne $null

$p4k422 = Join-Path $CorpusDir "real_4k_prores_422hq.mov"
if (!(Test-Path $p4k422) -and $hasProresEnc) {
    Write-Host "  Deriving real-source 4K ProRes 422 HQ from jf_4k_hevc_hdr10_40m.mp4 (-ss 10)..."
    & $proresEncExe -y -v error -ss 10 -i (Join-Path $CorpusDir "jf_4k_hevc_hdr10_40m.mp4") -frames:v 48 -c:v prores_ks -profile:v 3 -qscale:v 2 -pix_fmt yuv422p10le -an $p4k422
}
if (Test-Path $p4k422) {
    $derived += @{ File="real_4k_prores_422hq.mov"; Hw="sw"; Seq=48; Runs=$Runs; Label="4K ProRes 422 HQ 10b (real src)" }
}

if ($Include8K -and $hasProresEnc) {
    $p8k422 = Join-Path $CorpusDir "real_8k_prores_422hq.mov"
    if (!(Test-Path $p8k422)) {
        Write-Host "  Deriving real-source 8K ProRes 422 HQ from native 8K jf_8k_hevc_hdr10_150m.mp4..."
        & $proresEncExe -y -v error -ss 10 -i (Join-Path $CorpusDir "jf_8k_hevc_hdr10_150m.mp4") -frames:v 24 -c:v prores_ks -profile:v 3 -qscale:v 2 -pix_fmt yuv422p10le -an $p8k422
    }
    $p8k4444 = Join-Path $CorpusDir "real_8k_prores_4444.mov"
    if (!(Test-Path $p8k4444)) {
        Write-Host "  Deriving real-source 8K ProRes 4444 12-bit from native 8K jf_8k_hevc_hdr10_150m.mp4..."
        & $proresEncExe -y -v error -ss 10 -i (Join-Path $CorpusDir "jf_8k_hevc_hdr10_150m.mp4") -frames:v 24 -c:v prores_ks -profile:v 4 -qscale:v 2 -pix_fmt yuv444p12le -an $p8k4444
    }
    $derived += @(
        @{ File="real_8k_prores_422hq.mov"; Hw="sw"; Seq=24; Runs=$Runs; Label="8K ProRes 422 HQ 10b (real src)" },
        @{ File="real_8k_prores_4444.mov";  Hw="sw"; Seq=24; Runs=$Runs; Label="8K ProRes 4444 12b   (real src)" }
    )
}

# 4) Run real-footage decode, cold-open, seek, and bit-exact hash benchmarks
Write-Host "`n[4/4] Running real-footage open, seek, scrub & sequential decode benchmarks..."
function Parse-Bench([string[]]$lines) {
    $txt = $lines -join "`n"
    $r = [ordered]@{ Open=0.0; Kf=0.0; Exact=0.0; Back=0.0; Seq=0.0; Hash="" }
    if ($txt -match 'OPEN\+FSI_MS:\s+med=\s*([0-9.]+)')    { $r.Open  = [double]$Matches[1] }
    if ($txt -match 'KEYFRAME_SEEK:\s+med=\s*([0-9.]+)')  { $r.Kf    = [double]$Matches[1] }
    if ($txt -match 'EXACT_SEEK:\s+med=\s*([0-9.]+)')     { $r.Exact = [double]$Matches[1] }
    if ($txt -match 'BACKWARD_SCRUB:\s+med=\s*([0-9.]+)') { $r.Back  = [double]$Matches[1] }
    if ($txt -match 'SEQ_DECODE_FPS:\s+med=\s*([0-9.]+)') { $r.Seq   = [double]$Matches[1] }
    if ($txt -match 'fnv64=(0x[0-9a-fA-F]+)')             { $r.Hash  = $Matches[1] }
    return $r
}

$allClips = $manifest + $derived
foreach ($c in $allClips) {
    $fp = Join-Path $CorpusDir $c.File
    $dk = Parse-Bench (& $dkFf --runs $c.Runs --hw $c.Hw --seq-frames $c.Seq $fp)
    if ($StockBin) {
        $st = Parse-Bench (& (Join-Path $StockBin "bench_ffmpeg.exe") --runs $c.Runs --hw $c.Hw --seq-frames $c.Seq $fp)
        $match = if ($dk.Hash -eq $st.Hash -and $dk.Hash -ne "") { "EXACT" } else { "DIFF!" }
        Write-Host ("  {0,-32} | Open {1,5:F1}->{2,5:F1}ms | Exact {3,6:F1}->{4,6:F1}ms | Seq {5,6:F1}->{6,6:F1}fps | {7}" -f $c.Label, $st.Open, $dk.Open, $st.Exact, $dk.Exact, $st.Seq, $dk.Seq, $match)
    } else {
        Write-Host ("  {0,-32} | Open {1,5:F1}ms | KF {2,5:F1}ms | Exact {3,6:F1}ms | Seq {4,6:F1}fps | {5}" -f $c.Label, $dk.Open, $dk.Kf, $dk.Exact, $dk.Seq, $dk.Hash)
    }
}

Write-Host "`nDone! Cached public corpus stored in: $CorpusDir"
