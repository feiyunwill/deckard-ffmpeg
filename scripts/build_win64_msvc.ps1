param(
    [switch]$Clean,
    [switch]$CleanFfmpeg,
    [string]$BuildRoot = "C:\b\ff",
    [int]$Jobs = 6,
    [ValidateSet("Release", "PgoGen", "PgoUse")][string]$PgoMode = "Release",
    [switch]$NoPgoAggressive,
    [string]$PgoDir = "",
    [string]$OutDir = "",
    [string]$WorkDir = "",
    [switch]$EnableNvidiaCuda
)

$ErrorActionPreference = "Stop"

# Self-contained LGPL-2.1+ Windows x64 MSVC build script for deckard-ffmpeg
# Pinned third-party dependencies:
#   - dav1d            commit 12da134  (BSD-2-Clause) https://code.videolan.org/videolan/dav1d.git
#   - zlib-ng          tag    2.3.3    (zlib License) https://github.com/zlib-ng/zlib-ng.git
#   - nv-codec-headers tag    n12.2.72.0 (MIT License, opt-in via -EnableNvidiaCuda) https://github.com/FFmpeg/nv-codec-headers.git

$ffSrc = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
if (-not $WorkDir) { $WorkDir = Join-Path $ffSrc "build-win64" }
if (-not $OutDir)  { $OutDir  = Join-Path $WorkDir "out" }
$depsDir = Join-Path $WorkDir "deps"

if ($Clean -and (Test-Path $WorkDir)) {
    Remove-Item -LiteralPath $WorkDir -Recurse -Force
}
if ($CleanFfmpeg) {
    $objFf = Join-Path $WorkDir "obj-ffmpeg"
    if (Test-Path $objFf) { Remove-Item -LiteralPath $objFf -Recurse -Force }
}
New-Item -ItemType Directory -Force -Path $WorkDir, $depsDir, $OutDir, $BuildRoot | Out-Null

# Locate MSVC x64 toolchain
$vswhere = Join-Path ${env:ProgramFiles(x86)} "Microsoft Visual Studio\Installer\vswhere.exe"
if (-not (Test-Path $vswhere)) { throw "Visual Studio Installer (vswhere.exe) not found." }
$vsInstall = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
$vcvars = Join-Path $vsInstall "VC\Auxiliary\Build\vcvars64.bat"
if (-not (Test-Path $vcvars)) { throw "vcvars64.bat not found under $vsInstall" }

$vsCmake = Join-Path $vsInstall "Common7\IDE\CommonExtensions\Microsoft\CMake\CMake\bin\cmake.exe"
$vsNinja = Join-Path $vsInstall "Common7\IDE\CommonExtensions\Microsoft\CMake\Ninja\ninja.exe"
if (-not (Test-Path $vsCmake)) { $vsCmake = (Get-Command cmake -ErrorAction Stop).Source }
if (-not (Test-Path $vsNinja)) { $vsNinja = (Get-Command ninja -ErrorAction Stop).Source }

$msvcBin = Get-ChildItem (Join-Path $vsInstall "VC\Tools\MSVC") -Directory | Sort-Object Name -Descending | Select-Object -First 1 -ExpandProperty FullName
$msvcHostBin = Join-Path $msvcBin "bin\Hostx64\x64"
$dumpbin = Join-Path $msvcHostBin "dumpbin.exe"
$libTool = Join-Path $msvcHostBin "lib.exe"

$gitBash = "C:\Program Files\Git\bin\bash.exe"
if (-not (Test-Path $gitBash)) { $gitBash = (Get-Command bash.exe -ErrorAction Stop).Source }

foreach ($tool in @("git", "nasm", "make", "meson", "python")) {
    if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) {
        throw "Required build tool '$tool' not found on PATH."
    }
}
if ($EnableNvidiaCuda) {
    $clangCandidates = @()
    $pathClang = Get-Command clang -ErrorAction SilentlyContinue
    if ($pathClang) { $clangCandidates += $pathClang.Source }
    foreach ($p in @("C:\msys64\ucrt64\bin\clang.exe", "C:\msys64\mingw64\bin\clang.exe", "C:\Program Files\LLVM\bin\clang.exe")) {
        if ((Test-Path $p) -and ($clangCandidates -notcontains $p)) { $clangCandidates += $p }
    }
    $nvptxClang = $null
    foreach ($cand in $clangCandidates) {
        $candDir = Split-Path -Parent $cand
        $oldP = $env:PATH
        $env:PATH = "$candDir;$oldP"
        try {
            $tgts = (& $cand -print-targets 2>&1) -join "`n"
            if ($tgts -match '\bnvptx64\b') {
                $nvptxClang = $cand
                break
            }
        } finally {
            $env:PATH = $oldP
        }
    }
    if (-not $nvptxClang) {
        throw "No Clang with NVPTX (nvptx64) backend found for --enable-cuda-llvm. Install MSYS2 mingw-w64-ucrt-x86_64-clang (official LLVM win64 installer omits NVPTX)."
    }
    Write-Host "Using NVPTX-capable Clang: $nvptxClang"
}

# Fetch pinned LGPL-compatible static dependencies if missing
$zlibSrc = Join-Path $depsDir "zlib-ng"
if (-not (Test-Path (Join-Path $zlibSrc "CMakeLists.txt"))) {
    & git clone --depth 1 --branch 2.3.3 https://github.com/zlib-ng/zlib-ng.git $zlibSrc
    if ($LASTEXITCODE -ne 0) { throw "Failed to clone zlib-ng 2.3.3" }
}
$dav1dSrc = Join-Path $depsDir "dav1d"
if (-not (Test-Path (Join-Path $dav1dSrc "meson.build"))) {
    & git clone https://code.videolan.org/videolan/dav1d.git $dav1dSrc
    if ($LASTEXITCODE -ne 0) {
        if (Test-Path $dav1dSrc) { Remove-Item -LiteralPath $dav1dSrc -Recurse -Force }
        Write-Host "code.videolan.org unavailable; falling back to official GitHub mirror..."
        & git clone https://github.com/videolan/dav1d.git $dav1dSrc
        if ($LASTEXITCODE -ne 0) { throw "Failed to clone dav1d" }
    }
    & git -C $dav1dSrc checkout 12da134
    if ($LASTEXITCODE -ne 0) { throw "Failed to checkout pinned dav1d 12da134" }
}
if ($EnableNvidiaCuda) {
    $nvHdrSrc = Join-Path $depsDir "nv-codec-headers"
    if (-not (Test-Path (Join-Path $nvHdrSrc "include\ffnvcodec\nvEncodeAPI.h"))) {
        & git clone --depth 1 --branch n12.2.72.0 https://github.com/FFmpeg/nv-codec-headers.git $nvHdrSrc
        if ($LASTEXITCODE -ne 0) { throw "Failed to clone nv-codec-headers n12.2.72.0" }
    }
}

function To-Unix([string]$p) {
    $p = $p -replace '\\', '/'
    if ($p -match '^([A-Za-z]):/(.*)$') { return "/$($matches[1].ToLower())/$($matches[2])" }
    return $p
}

$jSrc = Join-Path $BuildRoot "s"
$jBld = Join-Path $BuildRoot "b"
$jOut = Join-Path $BuildRoot "o"

try {
    foreach ($pair in @(@($jSrc, $ffSrc), @($jBld, $WorkDir), @($jOut, $OutDir))) {
        if (Test-Path -LiteralPath $pair[0]) { cmd /c rmdir "`"$($pair[0])`"" | Out-Null }
        cmd /c mklink /J "`"$($pair[0])`"" "`"$($pair[1])`"" | Out-Null
    }

    $clPathMap = "/experimental:deterministic /pathmap:`"$($env:USERPROFILE)=$BuildRoot\u`" /pathmap:`"$ffSrc=$BuildRoot\w`""

    # 1. Static zlib-ng 2.3.3 (compat mode + runtime CPU detection, NO global /arch:AVX2)
    $zlibPrefix = Join-Path $jBld "prefix-zlib"
    $zlibLib    = Join-Path $zlibPrefix "lib\zlib.lib"
    if (-not (Test-Path $zlibLib)) {
        $zlibObj = Join-Path $jBld "obj-zlib"
        New-Item -ItemType Directory -Force -Path $zlibObj, $zlibPrefix | Out-Null
        $zlibBat = Join-Path $jBld "build_zlib.cmd"
        Set-Content -LiteralPath $zlibBat -Encoding ASCII -Value @"
@echo off
call "$vcvars" >nul
if errorlevel 1 exit /b 1
set "CL=$clPathMap"
"$vsCmake" -S "$jBld\deps\zlib-ng" -B "$zlibObj" -G Ninja -DCMAKE_MAKE_PROGRAM="$vsNinja" -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$zlibPrefix" -DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreadedDLL -DCMAKE_C_FLAGS_RELEASE="/MD /O1 /GL /Gy /Gw /Oi /DNDEBUG" -DCMAKE_STATIC_LINKER_FLAGS="/Brepro" -DBUILD_SHARED_LIBS=OFF -DBUILD_TESTING=OFF -DZLIB_COMPAT=ON -DWITH_RUNTIME_CPU_DETECTION=ON -DWITH_GZFILEOP=OFF -DWITH_CRC32_CHORBA=OFF -DWITH_AVX512=OFF -DWITH_AVX512VNNI=OFF -DWITH_VPCLMULQDQ=OFF -DINSTALL_UTILS=OFF
if errorlevel 1 exit /b 1
"$vsCmake" --build "$zlibObj" -j $Jobs
if errorlevel 1 exit /b 1
"$vsCmake" --install "$zlibObj"
if errorlevel 1 exit /b 1
"@
        cmd /c "`"$zlibBat`""
        if ($LASTEXITCODE -ne 0) { throw "zlib-ng build failed" }
        $zlibStatic = Join-Path $zlibPrefix "lib\zlibstatic.lib"
        if (Test-Path $zlibStatic) { Copy-Item -LiteralPath $zlibStatic -Destination $zlibLib -Force }
        $zconf = Join-Path $zlibPrefix "include\zconf.h"
        if (Test-Path $zconf) {
            $zc = Get-Content -LiteralPath $zconf -Raw
            if ($zc -match '#if 1\s*/\* HAVE_UNISTD_H') {
                $zc = $zc -replace '#if 1\s*/\* HAVE_UNISTD_H', '#if 0 /* HAVE_UNISTD_H'
                Set-Content -LiteralPath $zconf -Value $zc -Encoding ASCII
            } elseif ($zc -match '#ifdef HAVE_UNISTD_H') {
                $zc = $zc -replace '#ifdef HAVE_UNISTD_H', '#if defined(HAVE_UNISTD_H) && HAVE_UNISTD_H && !defined(_MSC_VER)'
                Set-Content -LiteralPath $zconf -Value $zc -Encoding ASCII
            }
        }
    }

    # 2. Static dav1d (commit 12da134 + deckard patches, LTO + runtime CPUID SIMD, NO global /arch:AVX2)
    $dav1dPatchDir = Join-Path $jSrc "patches\dav1d"
    if (Test-Path $dav1dPatchDir) {
        $dav1dSrcTree = Join-Path $jBld "deps\dav1d"
        foreach ($pf in (Get-ChildItem -LiteralPath $dav1dPatchDir -Filter "*.patch" | Sort-Object Name)) {
            cmd /c "git -C `"$dav1dSrcTree`" apply --reverse --check `"$($pf.FullName)`" >nul 2>nul"
            if ($LASTEXITCODE -ne 0) {
                Write-Host "Applying dav1d patch $($pf.Name)..."
                cmd /c "git -C `"$dav1dSrcTree`" apply `"$($pf.FullName)`""
                if ($LASTEXITCODE -ne 0) { throw "Failed to apply dav1d patch $($pf.Name)" }
            }
        }
    }
    $dav1dPrefix = Join-Path $jBld "prefix-dav1d"
    $dav1dLib    = Join-Path $dav1dPrefix "lib\dav1d.lib"
    $dav1dPc     = Join-Path $dav1dPrefix "lib\pkgconfig\dav1d.pc"
    if (-not (Test-Path $dav1dLib) -or -not (Test-Path $dav1dPc)) {
        $dav1dObj = Join-Path $jBld "obj-dav1d"
        if (Test-Path $dav1dObj) { Remove-Item -LiteralPath $dav1dObj -Recurse -Force }
        $dav1dPrefixW = $dav1dPrefix -replace '\\', '/'
        $dav1dBat = Join-Path $jBld "build_dav1d.cmd"
        $ninjaDir = Split-Path -Parent $vsNinja
        Set-Content -LiteralPath $dav1dBat -Encoding ASCII -Value @"
@echo off
call "$vcvars" >nul
if errorlevel 1 exit /b 1
set "PATH=$ninjaDir;%PATH%"
set "CL=$clPathMap"
meson setup "$dav1dObj" "$jBld\deps\dav1d" --prefix="$dav1dPrefixW" --buildtype=release -Ddefault_library=static -Db_vscrt=md -Db_lto=true -Dc_args="-Ob2 -Gy -Gw -Oi" -Dlogging=false -Denable_tools=false -Denable_tests=false -Denable_examples=false -Denable_docs=false
if errorlevel 1 exit /b 1
meson compile -C "$dav1dObj" -j $Jobs
if errorlevel 1 exit /b 1
meson install -C "$dav1dObj"
if errorlevel 1 exit /b 1
"@
        cmd /c "`"$dav1dBat`""
        if ($LASTEXITCODE -ne 0) { throw "dav1d build failed" }
        $dav1dA = Join-Path $dav1dPrefix "lib\libdav1d.a"
        if ((Test-Path $dav1dA) -and -not (Test-Path $dav1dLib)) {
            Copy-Item -LiteralPath $dav1dA -Destination $dav1dLib -Force
        }
    }

    # 2b. Combined neutral-path pkgconfig dir (+ MIT nv-codec-headers when -EnableNvidiaCuda)
    $pcDir = Join-Path $jBld "pkgconfig"
    New-Item -ItemType Directory -Force -Path $pcDir | Out-Null
    Copy-Item -LiteralPath $dav1dPc -Destination (Join-Path $pcDir "dav1d.pc") -Force
    if ($EnableNvidiaCuda) {
        $nvPrefix  = Join-Path $jBld "prefix-ffnvcodec"
        $nvIncDst  = Join-Path $nvPrefix "include\ffnvcodec"
        New-Item -ItemType Directory -Force -Path $nvIncDst | Out-Null
        Copy-Item -Path (Join-Path $jBld "deps\nv-codec-headers\include\ffnvcodec\*.h") -Destination $nvIncDst -Force
        $nvPrefixW = $nvPrefix -replace '\\', '/'
        $nvPcText  = @"
prefix=$nvPrefixW
includedir=`${prefix}/include

Name: ffnvcodec
Description: FFmpeg version of Nvidia Codec SDK headers (MIT runtime dynamic loader)
Version: 12.2.72.0
Cflags: -I`${includedir}
"@
        [IO.File]::WriteAllText((Join-Path $pcDir "ffnvcodec.pc"), ($nvPcText -replace "`r`n", "`n"), (New-Object System.Text.UTF8Encoding($false)))
    }

    # 3. Configure & build deckard-ffmpeg (strictly LGPL-2.1+, --disable-gpl)
    $ffObj    = Join-Path $jBld "obj-ffmpeg"
    $uObj     = To-Unix $ffObj
    $uSrc     = To-Unix $jSrc
    $wSrc     = $jSrc -replace '\\', '/'
    $cfgSrc   = if ($EnableNvidiaCuda) { $wSrc } else { $uSrc }
    $wOut     = $jOut -replace '\\', '/'
    $wZlibInc = (Join-Path $zlibPrefix "include") -replace '\\', '/'
    $wZlibLib = (Join-Path $zlibPrefix "lib") -replace '\\', '/'
    $wPcDir   = $pcDir -replace '\\', '/'

    $extraCFlags   = "-I$wZlibInc -MD -O2 -Ob2 -Gy -Gw -Oi"
    $extraCxxFlags = "-I$wZlibInc -MD -O2 -Ob2 -Gy -Gw -Oi"
    $extraLdFlags  = "-LIBPATH:$wZlibLib -OPT:REF -OPT:ICF -Brepro -PDBALTPATH:none"
    $makeLdsoArg   = ""

    if ($PgoMode -ne "Release") {
        if (-not $PgoDir) { $PgoDir = Join-Path $BuildRoot "pgd" }
        New-Item -ItemType Directory -Force -Path $PgoDir | Out-Null
        $wPgoDir = ($PgoDir -replace '\\', '/').TrimEnd('/')
        if ($PgoMode -eq "PgoGen") {
            foreach ($f in [IO.Directory]::GetFiles($PgoDir)) {
                if ($f -match '\.(pgd|pgc)$') { [IO.File]::Delete($f) }
            }
            $makeLdsoArg = "'LDSOFLAGS=-GENPROFILE:PGD=$wPgoDir/" + '$$(@F:.dll=.pgd)' + "'"
        } else {
            $pgds = @(Get-ChildItem -LiteralPath $PgoDir -Filter "*.pgd" -ErrorAction SilentlyContinue)
            if ($pgds.Count -eq 0) { throw "PgoUse requires existing .pgd files in $PgoDir" }
            if ($NoPgoAggressive) {
                $makeLdsoArg = "'LDSOFLAGS=-USEPROFILE:PGD=$wPgoDir/" + '$$(@F:.dll=.pgd)' + "'"
            } else {
                # Selective per-DLL PGO (#848): ,AGGRESSIVE on avcodec & swscale (hot decode/scale engines);
                # size-biased /USEPROFILE on avformat, avutil, avfilter, swresample.
                $makeLdsoArg = "'COMMA=,' 'LDSOFLAGS=-USEPROFILE:PGD=$wPgoDir/" + '$$(@F:.dll=.pgd)$$(if $$(or $$(findstring avcodec,$$(@F)),$$(findstring swscale,$$(@F))),$$(COMMA)AGGRESSIVE,)' + "'"
            }
        }
    }

    $decoders = "h264,hevc,vp8,vp9,av1,libdav1d,prores,dnxhd,mjpeg,mpeg4,mpeg2video,vc1,wmv3,flv,vp6,vp6f,vp6a,flashsv,flashsv2,gif,apng,png,exr,dpx,tiff,targa,webp,bmp,ppm,rawvideo,v210,ffv1,cfhd,utvideo,jpeg2000,aac,aac_latm,mp3,mp2,opus,vorbis,flac,alac,ac3,eac3,dca,truehd,mlp,nellymoser,adpcm_swf,pcm_s16le,pcm_s16be,pcm_s24le,pcm_s24be,pcm_s32le,pcm_s32be,pcm_f32le,pcm_f32be,pcm_f64le,pcm_u8,subrip,srt,ass,ssa,webvtt,movtext,dvdsub,pgssub,text"
    $hwaccels = "h264_d3d11va,h264_d3d11va2,h264_d3d12va,h264_dxva2,hevc_d3d11va,hevc_d3d11va2,hevc_d3d12va,hevc_dxva2,vp9_d3d11va,vp9_d3d11va2,vp9_d3d12va,vp9_dxva2,av1_d3d11va,av1_d3d11va2,av1_d3d12va,av1_dxva2,mpeg2_d3d11va,mpeg2_d3d11va2,mpeg2_d3d12va,mpeg2_dxva2,vc1_d3d11va,vc1_d3d11va2,vc1_d3d12va,vc1_dxva2,wmv3_d3d11va,wmv3_d3d11va2,wmv3_d3d12va,wmv3_dxva2"
    $encoders = "h264_mf,hevc_mf,aac_mf,gif,rawvideo,pcm_s16le,movtext"
    $demuxers = "mov,matroska,avi,flv,mpegts,mpegps,mxf,ogg,wav,flac,mp3,aac,aiff,gif,image2,image2pipe,rawvideo,srt,ass,webvtt,apng,webp,png_pipe,exr_pipe,dpx_pipe,tiff_pipe,jpeg_pipe,bmp_pipe,ppm_pipe,image_j2k_pipe,concat"
    $muxers   = "mp4,mov,matroska,webm,gif,rawvideo,wav,null"
    $filters  = "scale,fps,trim,setpts,split,palettegen,paletteuse,format,aformat,anull,null,buffer,buffersink,abuffer,abuffersink,crop,aresample"

    $nvCfgArgs = @()
    $nvPathPrefix = ""
    $nvccVerify = ""
    if ($EnableNvidiaCuda) {
        $wNvptxClang = $nvptxClang -replace '\\', '/'
        $uNvptxDir   = To-Unix (Split-Path -Parent $nvptxClang)
        if (($wNvptxClang -notmatch '(?i)users') -and ($wNvptxClang -notmatch '\s')) {
            $nvccBin = $wNvptxClang
        } else {
            $nvccBin = "clang"
            $nvPathPrefix = "${uNvptxDir}:"
        }
        $nvccVerify = $nvccBin
        $decoders += ",h264_cuvid,hevc_cuvid,av1_cuvid,vp9_cuvid,mpeg2_cuvid,vc1_cuvid,wmv1,wmv2,wmav1,wmav2,wmapro,dsd_lsbf,dsd_msbf,dsd_lsbf_planar,dsd_msbf_planar"
        $hwaccels += ",h264_nvdec,hevc_nvdec,av1_nvdec,vp9_nvdec,mpeg2_nvdec,vc1_nvdec"
        $encoders += ",h264_nvenc,hevc_nvenc,av1_nvenc,aac,prores_ks,pcm_s24le,pcm_f32le"
        $demuxers += ",asf,dsf,iff"
        $muxers   += ",mpegts,image2,md5,framemd5"
        $filters  += ",scale_cuda,transpose_cuda,hwupload_cuda,hwdownload,hwupload,hwmap,colorspace_cuda,yadif_cuda,bwdif_cuda,overlay_cuda,pad_cuda,bilateral_cuda,chromakey_cuda,thumbnail_cuda,transpose,hflip,vflip,pad,setsar,setdar,gblur,blend"
        $nvCfgArgs = @(
            "--enable-ffnvcodec",
            "--enable-cuda-llvm",
            "--enable-nvenc",
            "--enable-nvdec",
            "--enable-cuvid",
            "--nvcc=$nvccBin",
            "--nvccflags=`"--cuda-gpu-arch=sm_52 -O2`""
        )
    }

    $cfgArgs = @(
        "--toolchain=msvc",
        "--arch=x86_64",
        "--target-os=win64",
        "--prefix=$wOut",
        "--extra-version=deckard",
        "--enable-shared",
        "--disable-static",
        "--disable-debug",
        "--disable-doc",
        "--disable-avdevice",
        "--disable-network",
        "--disable-unstable",
        "--disable-faan",
        "--disable-pixelutils",
        "--disable-resource-compression",
        "--disable-everything",
        "--enable-ffmpeg",
        "--enable-ffprobe",
        "--enable-avcodec",
        "--enable-avformat",
        "--enable-avutil",
        "--enable-swscale",
        "--enable-swresample",
        "--enable-avfilter",
        "--enable-zlib",
        "--enable-libdav1d",
        "--enable-d3d11va",
        "--enable-d3d12va",
        "--enable-dxva2",
        "--enable-mediafoundation",
        "--enable-lto",
        "--enable-protocol=file,pipe",
        "--enable-decoder=$decoders",
        "--enable-hwaccel=$hwaccels",
        "--enable-encoder=$encoders",
        "--enable-demuxer=$demuxers",
        "--enable-muxer=$muxers",
        "--enable-parser=h264,hevc,vp8,vp9,av1,mpeg4video,mpegvideo,vc1,aac,aac_latm,mpegaudio,opus,vorbis,flac,ac3,dca,mjpeg,png,webp,bmp,gif,jpeg2000",
        "--enable-bsf=h264_mp4toannexb,hevc_mp4toannexb,aac_adtstoasc,av1_frame_split,av1_frame_merge,extract_extradata",
        "--enable-filter=$filters"
    ) + $nvCfgArgs + @(
        "--extra-cflags=`"$extraCFlags`"",
        "--extra-cxxflags=`"$extraCxxFlags`"",
        "--extra-ldflags=`"$extraLdFlags`""
    )
    $cfgJoin = $cfgArgs -join " \`n    "
    $cfgHash = [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($cfgJoin))).Replace("-", "")
    $stampPath = Join-Path $ffObj ".configure.sha256"
    $prevStamp = if (Test-Path $stampPath) { (Get-Content -LiteralPath $stampPath -Raw).Trim() } else { "" }
    if ((Test-Path $ffObj) -and ($prevStamp -ne $cfgHash)) { Remove-Item -LiteralPath $ffObj -Recurse -Force }

    $pgdSig = ""
    if ($PgoMode -eq "PgoUse" -and (Test-Path $PgoDir)) {
        $pgdSig = (Get-ChildItem -LiteralPath $PgoDir -Filter "*.pgd" -ErrorAction SilentlyContinue | Sort-Object Name | ForEach-Object {
            "$($_.Name):$([BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([IO.File]::ReadAllBytes($_.FullName))).Replace('-',''))"
        }) -join ";"
    }
    $pgoKey = "$PgoMode|agg=$(-not $NoPgoAggressive)|ld=$extraLdFlags|pgd=$pgdSig"
    $pgoKeyHash = [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($pgoKey))).Replace("-", "")
    $pgoModePath = Join-Path $ffObj ".pgo_mode"
    $prevPgoMode = if (Test-Path $pgoModePath) { (Get-Content -LiteralPath $pgoModePath -Raw).Trim() } else { "" }
    $relinkSh = if ((Test-Path $ffObj) -and ($prevPgoMode -ne $pgoKeyHash)) {
        "rm -f lib*/*.dll lib*/*.lib lib*/*.def lib*/*.exp ffmpeg*.exe ffprobe*.exe"
    } else { ":" }

    $uMsvcHost = To-Unix $msvcHostBin
    $nvVerifySh = if ($nvccVerify) {
        "echo `"NVCC=$($nvccVerify)`"; `"$nvccVerify`" -print-targets 2>&1 | grep -qw nvptx64 || { echo `"ERROR: $nvccVerify lacks nvptx64`"; exit 1; }"
    } else { ":" }
    $shPath = Join-Path $jBld "run_build.sh"
    $shText = @"
#!/usr/bin/env bash
set -euo pipefail
export PATH="${uMsvcHost}:${nvPathPrefix}`$PATH"
export PKG_CONFIG_PATH="$wPcDir"
$nvVerifySh
mkdir -p "$uObj"
cd "$uObj"

if [ ! -f config.h ]; then
  "$cfgSrc/configure" \
    $cfgJoin || { tail -n 60 ffbuild/config.log 2>/dev/null || true; exit 1; }
  printf '%s\n' "$cfgHash" > .configure.sha256
fi

sed -i 's|/c/|C:/|g' Makefile ffbuild/config.mak
$relinkSh
make -j$Jobs CCDEP= CXXDEP= ASDEP= HOSTCCDEP= 'CFLAGS-ffmpeg=-O1 -Ob1' 'CFLAGS-ffprobe=-O1 -Ob1' $makeLdsoArg
make -j$Jobs install-libs install-progs CCDEP= CXXDEP= ASDEP= HOSTCCDEP= 'CFLAGS-ffmpeg=-O1 -Ob1' 'CFLAGS-ffprobe=-O1 -Ob1' $makeLdsoArg
make -j$Jobs install-headers V=1 CCDEP= CXXDEP= ASDEP= HOSTCCDEP=
"@
    [IO.File]::WriteAllText($shPath, ($shText -replace "`r`n", "`n"), (New-Object System.Text.UTF8Encoding($false)))
    $uSh = To-Unix $shPath

    cmd /c "`"$vcvars`" >nul && set `"CL=$clPathMap`" && `"$gitBash`" -lc `"$uSh`""
    if ($LASTEXITCODE -ne 0) { throw "deckard-ffmpeg build failed" }
    Set-Content -LiteralPath $pgoModePath -Encoding ASCII -Value $pgoKeyHash -NoNewline

    Copy-Item (Join-Path $ffSrc "COPYING.LGPLv2.1") -Destination (Join-Path $OutDir "COPYING.LGPLv2.1") -Force
    Copy-Item (Join-Path $ffSrc "COPYING.LGPLv2.1") -Destination (Join-Path $OutDir "LICENSE.txt") -Force

    # Generate MSVC import libs cleanly into out/imports
    $binDir = Join-Path $OutDir "bin"
    $impDir = Join-Path $OutDir "imports"
    New-Item -ItemType Directory -Force -Path $impDir | Out-Null
    Get-ChildItem $binDir -Include "*.pdb","*.lib","*.exp" -ErrorAction SilentlyContinue | Remove-Item -Force
    foreach ($dll in (Get-ChildItem $binDir -Filter "*.dll")) {
        $stem = $dll.BaseName -replace '-\d+$', ''
        $exports = @(& $dumpbin /nologo /exports $dll.FullName | ForEach-Object {
            if ($_ -match '^\s+\d+\s+[0-9A-F]+\s+[0-9A-F]+\s+(\w+)\s*$') { $matches[1] }
        })
        $def = Join-Path $impDir "$stem.def"
        $lib = Join-Path $impDir "$stem.lib"
        Set-Content -LiteralPath $def -Encoding ASCII -Value (@("LIBRARY $($dll.Name)", "EXPORTS") + $exports)
        & $libTool /nologo /machine:x64 "/def:$def" "/out:$lib" | Out-Null
    }

    # Verify PE hardening, /Brepro, zero local path/PDB leaks, no global /arch:AVX2, and LGPL cleanliness
    $bins = @(Get-ChildItem $binDir -File | Where-Object { $_.Extension -in ".dll", ".exe" })
    $errors = New-Object System.Collections.Generic.List[string]
    foreach ($bin in $bins) {
        $raw = [IO.File]::ReadAllBytes($bin.FullName)
        $ascii = [Text.Encoding]::ASCII.GetString($raw)
        $utf16 = [Text.Encoding]::Unicode.GetString($raw)
        $usersHits = ([regex]::Matches($ascii, '(?i)(?:[A-Za-z]:)?[\\/]+Users[\\/]+')).Count +
                     ([regex]::Matches($utf16, '(?i)(?:[A-Za-z]:)?[\\/]+Users[\\/]+')).Count
        $pdbHits   = ([regex]::Matches($ascii, '(?i)\.pdb')).Count
        $hdr = (& $dumpbin /nologo /headers $bin.FullName) -join "`n"
        $deps = (& $dumpbin /nologo /dependents $bin.FullName) -join "`n"
        $ok = ($usersHits -eq 0) -and ($pdbHits -eq 0) -and ($hdr -match 'Dynamic base') -and
              ($hdr -match 'High Entropy Virtual Addresses') -and ($hdr -match 'NX compatible') -and
              ($hdr -match '\brepro\b') -and ($PgoMode -eq "PgoGen" -or $deps -notmatch '(?i)pgort') -and
              ($deps -notmatch '(?i)(nvcuda|nvEncodeAPI|nvcuvid|cudart)')
        if (-not $ok) {
            [void]$errors.Add("$($bin.Name)(users=$usersHits,pdb=$pdbHits,dyn=$($hdr -match 'Dynamic base'),repro=$($hdr -match '\brepro\b'))")
        }
    }
    if ($errors.Count -gt 0) { throw ("PE verification failed for: " + ($errors -join ", ")) }

    $configMak = Get-Content -LiteralPath (Join-Path $ffObj "ffbuild\config.mak") -Raw
    if ($configMak -match '(?i)(^|\s)[-/]arch:AVX2') { throw "Forbidden global /arch:AVX2 detected." }

    $prevPath = $env:PATH
    $prevEap = $ErrorActionPreference
    if ($PgoMode -eq "PgoGen") { $env:PATH = "$msvcHostBin;$prevPath" }
    try {
        $ErrorActionPreference = "Continue"
        $verOut = & (Join-Path $binDir "ffprobe.exe") -version 2>&1 | Out-String
        if ($LASTEXITCODE -ne 0 -or $verOut -match '--enable-gpl|--enable-nonfree') { throw "LGPL/nonfree verification failed." }
        if ($EnableNvidiaCuda) {
            $encOut = & (Join-Path $binDir "ffmpeg.exe") -v error -encoders 2>&1 | Out-String
            $fltOut = & (Join-Path $binDir "ffmpeg.exe") -v error -filters 2>&1 | Out-String
            foreach ($req in @("h264_nvenc", "hevc_nvenc", "av1_nvenc")) {
                if ($encOut -notmatch $req) { throw "Missing expected NVENC encoder: $req" }
            }
            foreach ($req in @("scale_cuda", "transpose_cuda", "hwupload_cuda")) {
                if ($fltOut -notmatch $req) { throw "Missing expected CUDA-LLVM filter: $req" }
            }
        }
    } finally {
        $ErrorActionPreference = $prevEap
        $env:PATH = $prevPath
    }
    Write-Host "Build & verification passed (LGPL-2.1+, /Brepro, zero path leaks) at $binDir"
} finally {
    foreach ($j in @($jSrc, $jBld, $jOut)) {
        if (Test-Path -LiteralPath $j) { cmd /c rmdir "`"$j`"" | Out-Null }
    }
}
