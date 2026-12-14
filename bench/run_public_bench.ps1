<#
.SYNOPSIS
    Self-contained 60-second public benchmark & parity verifier for deckard-ffmpeg.
    Requires ZERO private media files: runs the 40-case libswscale parity/canary
    suite + 9 4K 10/12-bit scaling benchmarks, and synthesizes deterministic 4K & 8K
    ProRes 422 HQ / 4444 MOV test clips to compare deckard-ffmpeg head-to-head
    against official upstream FFmpeg 9.1 (e.g. BtbN win64-lgpl-shared).

.EXAMPLE
    # Compare a Deckard release folder against an official FFmpeg 9.1 bin folder:
    .\bench\run_public_bench.ps1 -DeckardBin .\bin -StockBin C:\ffmpeg-n9.1\bin

.EXAMPLE
    # Auto-download official BtbN FFmpeg 9.1 (GCC) and run a full head-to-head comparison:
    .\bench\run_public_bench.ps1 -DeckardBin .\bin -DownloadBtbN
#>
param(
    [Parameter(Mandatory=$true)][string]$DeckardBin,
    [string]$StockBin = "",
    [switch]$DownloadBtbN,
    [string]$WorkDir = "",
    [int]$Runs = 5,
    [int]$SeqFrames = 60,
    [switch]$SkipProRes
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

if ([string]::IsNullOrWhiteSpace($WorkDir)) {
    $WorkDir = Join-Path ([IO.Path]::GetTempPath()) "deckard-ffmpeg-public-bench"
}
New-Item -ItemType Directory -Force -Path $WorkDir | Out-Null

if ($DownloadBtbN -and [string]::IsNullOrWhiteSpace($StockBin)) {
    $btbnDir = Join-Path $WorkDir "btbn-n9.1"
    if (!(Test-Path (Join-Path $btbnDir "bin\avcodec-63.dll"))) {
        New-Item -ItemType Directory -Force -Path $btbnDir | Out-Null
        $zip = Join-Path $WorkDir "btbn-n9.1.zip"
        $url = "https://github.com/BtbN/FFmpeg-Builds/releases/download/latest/ffmpeg-n9.1-latest-win64-lgpl-shared-9.1.zip"
        Write-Host "Downloading official BtbN FFmpeg 9.1 LGPL shared..."
        Invoke-WebRequest -Uri $url -OutFile $zip -UseBasicParsing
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
    # Same FFmpeg 9.1 shared ABI: copy benchmark runners alongside stock DLLs if not already present
    if (!(Test-Path (Join-Path $StockBin "bench_swscale.exe"))) { Copy-Item $dkSws $StockBin -Force }
    if (!(Test-Path (Join-Path $StockBin "bench_ffmpeg.exe")))  { Copy-Item $dkFf  $StockBin -Force }
}

Write-Host "`n======================================================================"
Write-Host "  deckard-ffmpeg Public Reproducible Parity & Benchmark Suite"
Write-Host "======================================================================"
Write-Host "Deckard: $((& $dkExe -version | Select-Object -First 1))"
if ($StockBin) {
    $stExe = Join-Path $StockBin "ffmpeg.exe"
    if (Test-Path $stExe) { Write-Host "Stock:   $((& $stExe -version | Select-Object -First 1))" }
}

# 1) libswscale 40-case parity + canary overrun check
Write-Host "`n[1/3] libswscale 40-case bit-exact parity & OOB canary suite..."
$dkParity = & $dkSws --parity-only
$dkParity | Select-Object -Last 3 | ForEach-Object { Write-Host "  Deckard: $_" }
if ($LASTEXITCODE -ne 0) { throw "Deckard swscale parity failed!" }

if ($StockBin) {
    $stParity = & (Join-Path $StockBin "bench_swscale.exe") --parity-only
    $stFails = ($stParity | Select-String "^FAIL").Count
    Write-Host "  Stock:   $(($stParity | Select-Object -Last 1)) ($stFails upstream NV12/NV21 dither/OOB failures)"
}

# 2) libswscale 9-workload 4K 10/12-bit throughput benchmark
Write-Host "`n[2/3] libswscale 9-workload single-threaded 4K 10/12-bit benchmark..."
$dkSwsBench = & $dkSws --bench-only
$stSwsBench = if ($StockBin) { & (Join-Path $StockBin "bench_swscale.exe") --bench-only } else { @() }

for ($i = 0; $i -lt $dkSwsBench.Count; $i++) {
    if ($dkSwsBench[$i] -match '^BENCH\s+(.+?)\s+med=\s*([0-9.]+)\s+ms\s+\(\s*([0-9.]+)\s+fps\)') {
        $name = $Matches[1].Trim(); $dkMs = [double]$Matches[2]; $dkFps = [double]$Matches[3]
        if ($StockBin -and $i -lt $stSwsBench.Count -and $stSwsBench[$i] -match 'med=\s*([0-9.]+)\s+ms') {
            $stMs = [double]$Matches[1]
            $spd = $stMs / $dkMs
            Write-Host ("  {0,-42} Stock={1,6:F2}ms  Deckard={2,6:F2}ms ({3,5:F1} fps)  {4,5:F2}x" -f $name, $stMs, $dkMs, $dkFps, $spd)
        } else {
            Write-Host ("  {0,-42} Deckard={1,6:F2}ms ({2,5:F1} fps)" -f $name, $dkMs, $dkFps)
        }
    }
}

# 3) Synthetic deterministic 4K & 8K ProRes 422 HQ / 4444 MOV benchmark (zero private files)
if (-not $SkipProRes) {
    Write-Host "`n[3/3] Generating deterministic synthetic 4K/8K ProRes MOV test clips..."
    $rawPath = Join-Path $WorkDir "synth_frame_1080p_v2.raw"
    # Deterministic cinema-like gradient + texture pattern (realistic ProRes entropy & fast encode)
    $w = 1920; $h = 1080; $yBytes = $w * $h; $uvBytes = ($w / 2) * ($h / 2)
    if (!(Test-Path $rawPath)) {
        $buf = New-Object byte[] ($yBytes + 2 * $uvBytes)
        $row = New-Object byte[] $w
        for ($x = 0; $x -lt $w; $x++) {
            $grain = (($x * 73) -band 15) - 7
            $row[$x] = [byte](100 + (($x -shr 4) -band 63) + $grain)
        }
        for ($y = 0; $y -lt $h; $y++) {
            $shift = ($y * 13) % 64
            [Buffer]::BlockCopy($row, $shift, $buf, $y * $w, $w - $shift)
            if ($shift -gt 0) { [Buffer]::BlockCopy($row, 0, $buf, $y * $w + ($w - $shift), $shift) }
        }
        $uRow = New-Object byte[] ($w / 2)
        $vRow = New-Object byte[] ($w / 2)
        for ($x = 0; $x -lt ($w / 2); $x++) {
            $uRow[$x] = [byte](96 + (($x -shr 3) -band 63))
            $vRow[$x] = [byte](160 - (($x -shr 3) -band 63))
        }
        for ($y = 0; $y -lt ($h / 2); $y++) {
            [Buffer]::BlockCopy($uRow, 0, $buf, $yBytes + $y * ($w / 2), $w / 2)
            [Buffer]::BlockCopy($vRow, 0, $buf, $yBytes + $uvBytes + $y * ($w / 2), $w / 2)
        }
        [IO.File]::WriteAllBytes($rawPath, $buf)
    }

    $clips = @(
        @{ name="4K ProRes 422 HQ (3840x2160)";  file=(Join-Path $WorkDir "synth_4k_422hq_v2.mov");  vf="scale=3840:2160:flags=bilinear"; pix="yuv422p10le"; prof="3"; frames=24 },
        @{ name="8K ProRes 422 HQ (7680x4320)";  file=(Join-Path $WorkDir "synth_8k_422hq_v2.mov");  vf="scale=7680:4320:flags=bilinear"; pix="yuv422p10le"; prof="3"; frames=16 },
        @{ name="8K ProRes 4444   (7680x4320)";  file=(Join-Path $WorkDir "synth_8k_4444_v2.mov");   vf="scale=7680:4320:flags=bilinear"; pix="yuv444p10le"; prof="4"; frames=16 }
    )

    foreach ($c in $clips) {
        if (!(Test-Path $c.file)) {
            Write-Host "  Encoding $($c.name)..."
            & $dkExe -y -v error -f rawvideo -pix_fmt yuv420p -s 1920x1080 -r 24 -stream_loop ($c.frames - 1) -i $rawPath `
                -vf $c.vf -c:v prores_ks -profile:v $c.prof -qscale:v 9 -pix_fmt $c.pix -frames:v $c.frames $c.file
            if ($LASTEXITCODE -ne 0) { throw "Failed to generate $($c.file)" }
        }
    }

    Write-Host "`nRunning interleaved ProRes seek & sequential decode benchmark..."
    function Parse-Metric([string[]]$lines, [string]$pattern) {
        $m = [regex]::Match(($lines -join "`n"), $pattern)
        if ($m.Success) { return $m.Groups[1].Value }
        return ""
    }
    foreach ($c in $clips) {
        $dkOut = & $dkFf --runs $Runs --seq-frames $SeqFrames --hash-frames 12 $c.file
        $dkSeq  = [double](Parse-Metric $dkOut "SEQ_DECODE_FPS:\s+med=\s*([0-9.]+)")
        $dkEx   = [double](Parse-Metric $dkOut "EXACT_SEEK:\s+med=\s*([0-9.]+)")
        $dkHash = Parse-Metric $dkOut "BITEXACT_HASH:\s+(\S+)"

        if ($StockBin) {
            $stOut  = & (Join-Path $StockBin "bench_ffmpeg.exe") --runs $Runs --seq-frames $SeqFrames --hash-frames 12 $c.file
            $stSeq  = [double](Parse-Metric $stOut "SEQ_DECODE_FPS:\s+med=\s*([0-9.]+)")
            $stEx   = [double](Parse-Metric $stOut "EXACT_SEEK:\s+med=\s*([0-9.]+)")
            $stHash = Parse-Metric $stOut "BITEXACT_HASH:\s+(\S+)"
            $hMatch = if ($dkHash -eq $stHash -and $dkHash -ne "") { "BIT-EXACT" } else { "HASH-DIFF!" }
            $seqPct = (($dkSeq - $stSeq) / [Math]::Max(0.01, $stSeq)) * 100.0
            Write-Host ("  {0,-30} SEQ: {1,6:F1} -> {2,6:F1} fps ({3,6:+0.0;-0.0;0.0}%) | EXACT: {4,5:F2} -> {5,5:F2} ms | {6}" -f $c.name, $stSeq, $dkSeq, $seqPct, $stEx, $dkEx, $hMatch)
        } else {
            Write-Host ("  {0,-30} SEQ: {1,6:F1} fps | EXACT: {2,5:F2} ms | HASH: {3}" -f $c.name, $dkSeq, $dkEx, $dkHash)
        }
    }
}
Write-Host "`nDone! Temporary clips stored in: $WorkDir"
