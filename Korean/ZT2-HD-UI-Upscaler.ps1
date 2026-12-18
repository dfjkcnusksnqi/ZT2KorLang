<#
.SYNOPSIS
    주타이쿤 2(Zoo Tycoon 2) 로컬 2D UI 텍스처를 4배 AI 업스케일해 ZZZZZZZZ_LocalHD_UI.z2f를 생성합니다.

.DESCRIPTION
    사용자의 PC에 이미 설치된 원본 .z2f 파일에서 주메뉴·로고·공용·HUD 2D UI 텍스처(.dds)를 읽어
    로컬 GPU(Real-ESRGAN ncnn Vulkan)로 4배 업스케일하고, 매칭되는 모든 UI XML의 <BFRect> 픽셀
    좌표도 4배로 자동 동기화해 게임 폴더에 ZZZZZZZZ_LocalHD_UI.z2f로 패키징합니다.
    - 원본 저작권 파일은 외부로 전송하거나 저장소에 포함하지 않고 로컬 PC 안에서만 처리합니다.
    - 입력 .dds의 SHA256 기준으로 결과를 캐시해 재실행 시 수 초 만에 완료됩니다.
    - -Clean 스위치로 ZZZZZZZZ_LocalHD_UI.z2f를 즉시 제거할 수 있습니다.

.EXAMPLE
    .\ZT2-HD-UI-Upscaler.ps1

.EXAMPLE
    .\ZT2-HD-UI-Upscaler.ps1 -GameDir "C:\Program Files (x86)\Microsoft Games\Zoo Tycoon 2"

.EXAMPLE
    .\ZT2-HD-UI-Upscaler.ps1 -Clean
#>

[CmdletBinding()]
param(
    [string]$GameDir = "",
    [ValidateSet("realesrgan-x4plus-anime", "realesrgan-x4plus")]
    [string]$Model = "realesrgan-x4plus-anime",
    [switch]$ForceRebuild,
    [switch]$Clean
)

$ErrorActionPreference = "Stop"

function Enable-Tls12 {
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    }
    catch {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    }
}

function Clear-ReadOnlyAttribute {
    param([string]$FilePath)
    if (Test-Path -LiteralPath $FilePath -PathType Leaf) {
        $item = Get-Item -LiteralPath $FilePath -ErrorAction SilentlyContinue
        if ($null -ne $item -and $item.IsReadOnly) {
            $item.IsReadOnly = $false
        }
    }
}

function Resolve-Zt2GameDir {
    param([string]$ExplicitDir)

    if (-not [string]::IsNullOrWhiteSpace($ExplicitDir)) {
        $cleaned = $ExplicitDir.Trim().Trim('"')
        $full = [System.IO.Path]::GetFullPath($cleaned)
        if (Test-Path -LiteralPath (Join-Path $full "zt.exe") -PathType Leaf) {
            return $full
        }
        throw "지정한 경로에서 zt.exe를 찾지 못했습니다: $full"
    }

    $candidates = New-Object System.Collections.Generic.List[string]
    if (-not [string]::IsNullOrWhiteSpace($PSScriptRoot)) {
        $candidates.Add($PSScriptRoot)
    }
    $candidates.Add((Get-Location).Path)

    $regPaths = @(
        "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Microsoft Games\Zoo Tycoon 2\1.0",
        "HKLM:\SOFTWARE\Microsoft\Microsoft Games\Zoo Tycoon 2\1.0",
        "HKCU:\SOFTWARE\Microsoft\Microsoft Games\Zoo Tycoon 2\1.0"
    )
    foreach ($rp in $regPaths) {
        if (Test-Path -LiteralPath $rp) {
            $props = Get-ItemProperty -LiteralPath $rp -ErrorAction SilentlyContinue
            foreach ($propName in @("EXE Path", "InstallPath", "Path")) {
                if ($null -ne $props -and $props.PSObject.Properties.Name -contains $propName) {
                    $val = [string]$props.$propName
                    if (-not [string]::IsNullOrWhiteSpace($val)) {
                        $candidates.Add($val)
                    }
                }
            }
        }
    }

    foreach ($root in @(${env:ProgramFiles(x86)}, $env:ProgramFiles, "C:\Games", "D:\Games", "D:\Zoo Tycoon 2")) {
        if (-not [string]::IsNullOrWhiteSpace($root)) {
            $candidates.Add((Join-Path $root "Microsoft Games\Zoo Tycoon 2"))
            $candidates.Add((Join-Path $root "Zoo Tycoon 2"))
        }
    }

    foreach ($cand in $candidates) {
        if ([string]::IsNullOrWhiteSpace($cand)) { continue }
        try {
            $full = [System.IO.Path]::GetFullPath($cand.Trim().Trim('"'))
            if (Test-Path -LiteralPath (Join-Path $full "zt.exe") -PathType Leaf) {
                return $full
            }
        }
        catch {
            continue
        }
    }

    throw "주타이쿤 2 설치 폴더(zt.exe)를 자동으로 찾지 못했습니다. -GameDir 옵션을 지정해 주세요."
}

function Initialize-ImageHelperType {
    if ("ZT2HdUiImageHelper" -as [type]) {
        return
    }

    Add-Type -AssemblyName System.Drawing
    $code = @'
using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.IO;
using System.Runtime.InteropServices;

public static class ZT2HdUiImageHelper
{
    public static int[] GetPngDimensions(string path)
    {
        using (var img = Image.FromFile(path))
        {
            return new int[] { img.Width, img.Height };
        }
    }

    private static Bitmap LoadArgbBitmapRaw(string path)
    {
        byte[] raw = File.ReadAllBytes(path);
        using (var ms = new MemoryStream(raw))
        using (var loaded = new Bitmap(ms, false))
        {
            int w = loaded.Width;
            int h = loaded.Height;
            Rectangle rect = new Rectangle(0, 0, w, h);
            var dst = new Bitmap(w, h, PixelFormat.Format32bppArgb);
            BitmapData sbd = loaded.LockBits(rect, ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
            BitmapData dbd = dst.LockBits(rect, ImageLockMode.WriteOnly, PixelFormat.Format32bppArgb);
            try
            {
                if (sbd.Stride == dbd.Stride && sbd.Stride > 0)
                {
                    int bytes = sbd.Stride * h;
                    byte[] buf = new byte[bytes];
                    Marshal.Copy(sbd.Scan0, buf, 0, bytes);
                    Marshal.Copy(buf, 0, dbd.Scan0, bytes);
                }
                else
                {
                    int rowBytes = w * 4;
                    byte[] rowBuf = new byte[rowBytes];
                    for (int y = 0; y < h; y++)
                    {
                        Marshal.Copy(IntPtr.Add(sbd.Scan0, y * sbd.Stride), rowBuf, 0, rowBytes);
                        Marshal.Copy(rowBuf, 0, IntPtr.Add(dbd.Scan0, y * dbd.Stride), rowBytes);
                    }
                }
            }
            finally
            {
                loaded.UnlockBits(sbd);
                dst.UnlockBits(dbd);
            }
            return dst;
        }
    }

    // 완전 투명(alpha == 0) 픽셀에 인접 불투명 색상을 번지게 해 AI 업스케일 시 검은 테두리 번짐(halo)을 막고,
    // 투명/불투명이 섞인 텍스처는 알파 마스크도 별도 회색조 PNG로 추출해 AI 4배 업스케일 대상으로 넘김
    public static bool BleedTransparentRgb(string pngPath, int passes, string alphaMaskOutPath)
    {
        Bitmap src = LoadArgbBitmapRaw(pngPath);

        try
        {
            int w = src.Width;
            int h = src.Height;
            Rectangle rect = new Rectangle(0, 0, w, h);
            BitmapData bd = src.LockBits(rect, ImageLockMode.ReadWrite, PixelFormat.Format32bppArgb);
            int stride = bd.Stride;
            int totalBytes = stride * h;
            byte[] buf = new byte[totalBytes];
            Marshal.Copy(bd.Scan0, buf, 0, totalBytes);

            bool[] hasColor = new bool[w * h];
            bool anyTransparent = false;
            bool anyOpaque = false;
            for (int y = 0; y < h; y++)
            {
                int row = y * stride;
                for (int x = 0; x < w; x++)
                {
                    byte a = buf[row + x * 4 + 3];
                    if (a > 8)
                    {
                        hasColor[y * w + x] = true;
                        anyOpaque = true;
                    }
                    else
                    {
                        anyTransparent = true;
                    }
                }
            }

            bool wroteAlphaMask = false;
            if (anyTransparent && anyOpaque)
            {
                if (!string.IsNullOrEmpty(alphaMaskOutPath))
                {
                    using (var alphaBmp = new Bitmap(w, h, PixelFormat.Format32bppArgb))
                    {
                        BitmapData abd = alphaBmp.LockBits(rect, ImageLockMode.WriteOnly, PixelFormat.Format32bppArgb);
                        try
                        {
                            byte[] abuf = new byte[abd.Stride * h];
                            for (int y = 0; y < h; y++)
                            {
                                int sRow = y * stride;
                                int dRow = y * abd.Stride;
                                for (int x = 0; x < w; x++)
                                {
                                    byte a = buf[sRow + x * 4 + 3];
                                    int dOff = dRow + x * 4;
                                    abuf[dOff] = a;
                                    abuf[dOff + 1] = a;
                                    abuf[dOff + 2] = a;
                                    abuf[dOff + 3] = 255;
                                }
                            }
                            Marshal.Copy(abuf, 0, abd.Scan0, abuf.Length);
                        }
                        finally
                        {
                            alphaBmp.UnlockBits(abd);
                        }
                        alphaBmp.Save(alphaMaskOutPath, ImageFormat.Png);
                        wroteAlphaMask = true;
                    }
                }

                byte[] nextBuf = new byte[totalBytes];
                bool[] nextHas = new bool[w * h];
                for (int p = 0; p < passes; p++)
                {
                    Buffer.BlockCopy(buf, 0, nextBuf, 0, totalBytes);
                    Array.Copy(hasColor, nextHas, hasColor.Length);
                    bool changed = false;

                    for (int y = 0; y < h; y++)
                    {
                        for (int x = 0; x < w; x++)
                        {
                            int idx = y * w + x;
                            if (hasColor[idx]) continue;

                            int sumB = 0, sumG = 0, sumR = 0, cnt = 0;
                            for (int dy = -1; dy <= 1; dy++)
                            {
                                int ny = y + dy;
                                if (ny < 0 || ny >= h) continue;
                                int nRow = ny * stride;
                                for (int dx = -1; dx <= 1; dx++)
                                {
                                    if (dx == 0 && dy == 0) continue;
                                    int nx = x + dx;
                                    if (nx < 0 || nx >= w) continue;
                                    if (hasColor[ny * w + nx])
                                    {
                                        int nOff = nRow + nx * 4;
                                        sumB += buf[nOff];
                                        sumG += buf[nOff + 1];
                                        sumR += buf[nOff + 2];
                                        cnt++;
                                    }
                                }
                            }
                            if (cnt > 0)
                            {
                                int off = y * stride + x * 4;
                                nextBuf[off] = (byte)(sumB / cnt);
                                nextBuf[off + 1] = (byte)(sumG / cnt);
                                nextBuf[off + 2] = (byte)(sumR / cnt);
                                // 원본 알파(0)는 그대로 유지
                                nextHas[idx] = true;
                                changed = true;
                            }
                        }
                    }

                    Buffer.BlockCopy(nextBuf, 0, buf, 0, totalBytes);
                    Array.Copy(nextHas, hasColor, hasColor.Length);
                    if (!changed) break;
                }
                Marshal.Copy(buf, 0, bd.Scan0, totalBytes);
            }

            src.UnlockBits(bd);
            src.Save(pngPath, ImageFormat.Png);
            return wroteAlphaMask;
        }
        finally
        {
            src.Dispose();
        }
    }

    // AI 업스케일된 알파 마스크를 최종 4배 RGB PNG의 알파 채널로 병합해 외곽 실루엣 계단현상 제거
    public static bool MergeUpscaledAlpha(string rgbOutPngPath, string alphaOutPngPath)
    {
        Bitmap rgbBmp = LoadArgbBitmapRaw(rgbOutPngPath);
        Bitmap alphaBmp = LoadArgbBitmapRaw(alphaOutPngPath);

        try
        {
            if (rgbBmp.Width != alphaBmp.Width || rgbBmp.Height != alphaBmp.Height)
            {
                return false;
            }
            int w = rgbBmp.Width;
            int h = rgbBmp.Height;
            Rectangle rect = new Rectangle(0, 0, w, h);
            BitmapData rbd = rgbBmp.LockBits(rect, ImageLockMode.ReadWrite, PixelFormat.Format32bppArgb);
            BitmapData abd = alphaBmp.LockBits(rect, ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
            try
            {
                byte[] rbuf = new byte[rbd.Stride * h];
                byte[] abuf = new byte[abd.Stride * h];
                Marshal.Copy(rbd.Scan0, rbuf, 0, rbuf.Length);
                Marshal.Copy(abd.Scan0, abuf, 0, abuf.Length);

                for (int y = 0; y < h; y++)
                {
                    int rRow = y * rbd.Stride;
                    int aRow = y * abd.Stride;
                    for (int x = 0; x < w; x++)
                    {
                        int rOff = rRow + x * 4;
                        int aOff = aRow + x * 4;
                        int aiA = (abuf[aOff] + abuf[aOff + 1] + abuf[aOff + 2] + 1) / 3;
                        byte bicA = rbuf[rOff + 3];
                        if (bicA == 0 && aiA <= 8)
                        {
                            aiA = 0;
                        }
                        else if (bicA >= 248 && aiA >= 248)
                        {
                            aiA = 255;
                        }
                        rbuf[rOff + 3] = (byte)aiA;
                    }
                }
                Marshal.Copy(rbuf, 0, rbd.Scan0, rbuf.Length);
            }
            finally
            {
                rgbBmp.UnlockBits(rbd);
                alphaBmp.UnlockBits(abd);
            }
            rgbBmp.Save(rgbOutPngPath, ImageFormat.Png);
            return true;
        }
        finally
        {
            rgbBmp.Dispose();
            alphaBmp.Dispose();
        }
    }

    // 불투명 영역 평균 밝기를 계산해 Real-ESRGAN 검은 화면 출력 버그 감지
    public static double MeasureVisibleLuminance(string pngPath)
    {
        using (var bmp = LoadArgbBitmapRaw(pngPath))
        {
            Rectangle rect = new Rectangle(0, 0, bmp.Width, bmp.Height);
            BitmapData bd = bmp.LockBits(rect, ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
            try
            {
                int stride = bd.Stride;
                int totalBytes = stride * bmp.Height;
                byte[] buf = new byte[totalBytes];
                Marshal.Copy(bd.Scan0, buf, 0, totalBytes);
                double sum = 0;
                long count = 0;
                int stepY = Math.Max(1, bmp.Height / 128);
                int stepX = Math.Max(1, bmp.Width / 128);
                for (int y = 0; y < bmp.Height; y += stepY)
                {
                    int row = y * stride;
                    for (int x = 0; x < bmp.Width; x += stepX)
                    {
                        int off = row + x * 4;
                        if (buf[off + 3] > 16)
                        {
                            sum += 0.114 * buf[off] + 0.587 * buf[off + 1] + 0.299 * buf[off + 2];
                            count++;
                        }
                    }
                }
                return count > 0 ? (sum / count) : 0.0;
            }
            finally
            {
                bmp.UnlockBits(bd);
            }
        }
    }

    private static byte ClampToByte(double v)
    {
        int iv = (int)Math.Round(v);
        if (iv < 0) return 0;
        if (iv > 255) return 255;
        return (byte)iv;
    }

    private static byte[] BlurBgraRgb(byte[] src, int w, int h, int stride, int passes)
    {
        byte[] cur = new byte[src.Length];
        byte[] tmp = new byte[src.Length];
        Buffer.BlockCopy(src, 0, cur, 0, src.Length);

        for (int p = 0; p < passes; p++)
        {
            // Horizontal [1, 4, 6, 4, 1] / 16
            for (int y = 0; y < h; y++)
            {
                int row = y * stride;
                for (int x = 0; x < w; x++)
                {
                    int x0 = Math.Max(0, x - 2) * 4 + row;
                    int x1 = Math.Max(0, x - 1) * 4 + row;
                    int x2 = x * 4 + row;
                    int x3 = Math.Min(w - 1, x + 1) * 4 + row;
                    int x4 = Math.Min(w - 1, x + 2) * 4 + row;
                    for (int c = 0; c < 3; c++)
                    {
                        int s = cur[x0 + c] + 4 * cur[x1 + c] + 6 * cur[x2 + c] + 4 * cur[x3 + c] + cur[x4 + c];
                        tmp[x2 + c] = (byte)((s + 8) >> 4);
                    }
                    tmp[x2 + 3] = cur[x2 + 3];
                }
            }
            // Vertical [1, 4, 6, 4, 1] / 16
            for (int y = 0; y < h; y++)
            {
                int r0 = Math.Max(0, y - 2) * stride;
                int r1 = Math.Max(0, y - 1) * stride;
                int r2 = y * stride;
                int r3 = Math.Min(h - 1, y + 1) * stride;
                int r4 = Math.Min(h - 1, y + 2) * stride;
                for (int x = 0; x < w; x++)
                {
                    int xo = x * 4;
                    for (int c = 0; c < 3; c++)
                    {
                        int s = tmp[r0 + xo + c] + 4 * tmp[r1 + xo + c] + 6 * tmp[r2 + xo + c] + 4 * tmp[r3 + xo + c] + tmp[r4 + xo + c];
                        cur[r2 + xo + c] = (byte)((s + 8) >> 4);
                    }
                    cur[r2 + xo + 3] = tmp[r2 + xo + 3];
                }
            }
        }
        return cur;
    }

    // 본편 무압축 32비트 원본(UI.Z2F)의 손실 없는 윤곽·8비트 알파와 확장팩(X210 등) 재색칠 색상을 결합해 DXT3 4x4 블록 계단현상 복원
    public static bool RestoreLosslessStructure(string activePngPath, string losslessBasePngPath)
    {
        Bitmap actBmp = LoadArgbBitmapRaw(activePngPath);
        Bitmap baseBmp = LoadArgbBitmapRaw(losslessBasePngPath);

        try
        {
            if (actBmp.Width != baseBmp.Width || actBmp.Height != baseBmp.Height)
            {
                return false;
            }
            int w = actBmp.Width;
            int h = actBmp.Height;
            Rectangle rect = new Rectangle(0, 0, w, h);
            BitmapData abd = actBmp.LockBits(rect, ImageLockMode.ReadWrite, PixelFormat.Format32bppArgb);
            BitmapData bbd = baseBmp.LockBits(rect, ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
            try
            {
                int stride = abd.Stride;
                if (bbd.Stride != stride)
                {
                    return false;
                }
                int total = stride * h;
                byte[] eBuf = new byte[total];
                byte[] vBuf = new byte[total];
                Marshal.Copy(abd.Scan0, eBuf, 0, total);
                Marshal.Copy(bbd.Scan0, vBuf, 0, total);

                // 알파 채널이 DXT3 양자화 오차(<=17) 범위 내에서 99% 이상 일치할 때만 동일 형상 재색칠로 판정
                int mismatch = 0;
                int maxMismatch = (w * h) / 100;
                for (int y = 0; y < h; y++)
                {
                    int row = y * stride;
                    for (int x = 0; x < w; x++)
                    {
                        int diffA = Math.Abs((int)vBuf[row + x * 4 + 3] - (int)eBuf[row + x * 4 + 3]);
                        if (diffA > 17)
                        {
                            mismatch++;
                            if (mismatch > maxMismatch)
                            {
                                return false;
                            }
                        }
                    }
                }

                // 투명 영역의 배경색(예: DXT3 청회색 더미 배경)이 저주파 색차 블러에 섞이지 않도록 8회 색상 확장
                byte[] ebBuf = new byte[total];
                Buffer.BlockCopy(eBuf, 0, ebBuf, 0, total);
                bool[] hasCol = new bool[w * h];
                bool anyTrans = false, anyOpq = false;
                for (int y = 0; y < h; y++)
                {
                    int row = y * stride;
                    for (int x = 0; x < w; x++)
                    {
                        if (ebBuf[row + x * 4 + 3] > 20) { hasCol[y * w + x] = true; anyOpq = true; }
                        else { anyTrans = true; }
                    }
                }
                if (anyTrans && anyOpq)
                {
                    byte[] nBuf = new byte[total];
                    bool[] nHas = new bool[w * h];
                    for (int p = 0; p < 8; p++)
                    {
                        Buffer.BlockCopy(ebBuf, 0, nBuf, 0, total);
                        Array.Copy(hasCol, nHas, hasCol.Length);
                        bool chg = false;
                        for (int y = 0; y < h; y++)
                        {
                            for (int x = 0; x < w; x++)
                            {
                                int idx = y * w + x;
                                if (hasCol[idx]) continue;
                                int sb = 0, sg = 0, sr = 0, cnt = 0;
                                for (int dy = -1; dy <= 1; dy++)
                                {
                                    int ny = y + dy;
                                    if (ny < 0 || ny >= h) continue;
                                    int nRow = ny * stride;
                                    for (int dx = -1; dx <= 1; dx++)
                                    {
                                        if (dx == 0 && dy == 0) continue;
                                        int nx = x + dx;
                                        if (nx < 0 || nx >= w) continue;
                                        if (hasCol[ny * w + nx])
                                        {
                                            int no = nRow + nx * 4;
                                            sb += ebBuf[no]; sg += ebBuf[no + 1]; sr += ebBuf[no + 2]; cnt++;
                                        }
                                    }
                                }
                                if (cnt > 0)
                                {
                                    int o = y * stride + x * 4;
                                    nBuf[o] = (byte)(sb / cnt); nBuf[o + 1] = (byte)(sg / cnt); nBuf[o + 2] = (byte)(sr / cnt);
                                    nHas[idx] = true; chg = true;
                                }
                            }
                        }
                        Buffer.BlockCopy(nBuf, 0, ebBuf, 0, total);
                        Array.Copy(nHas, hasCol, hasCol.Length);
                        if (!chg) break;
                    }
                }

                byte[] vLow = BlurBgraRgb(vBuf, w, h, stride, 3);
                byte[] eLow = BlurBgraRgb(ebBuf, w, h, stride, 3);

                double[] hfVArr = new double[w * h];
                for (int y = 0; y < h; y++)
                {
                    int row = y * stride;
                    for (int x = 0; x < w; x++)
                    {
                        int o = row + x * 4;
                        double yv = 0.114 * vBuf[o] + 0.587 * vBuf[o + 1] + 0.299 * vBuf[o + 2];
                        double yvl = 0.114 * vLow[o] + 0.587 * vLow[o + 1] + 0.299 * vLow[o + 2];
                        hfVArr[y * w + x] = yv - yvl;
                    }
                }

                for (int y = 0; y < h; y++)
                {
                    int row = y * stride;
                    for (int x = 0; x < w; x++)
                    {
                        int o = row + x * 4;
                        byte va = vBuf[o + 3];

                        double bv = vBuf[o], gv = vBuf[o + 1], rv = vBuf[o + 2];
                        double cbv = -0.168736 * rv - 0.331264 * gv + 0.5 * bv + 128.0;
                        double crv = 0.5 * rv - 0.418688 * gv - 0.081312 * bv + 128.0;

                        double be = ebBuf[o], ge = ebBuf[o + 1], re = ebBuf[o + 2];
                        double ye = 0.299 * re + 0.587 * ge + 0.114 * be;

                        double bel = eLow[o], gel = eLow[o + 1], rel = eLow[o + 2];
                        double yel = 0.299 * rel + 0.587 * gel + 0.114 * bel;
                        double cbel = -0.168736 * rel - 0.331264 * gel + 0.5 * bel + 128.0;
                        double crel = 0.5 * rel - 0.418688 * gel - 0.081312 * bel + 128.0;

                        double hfV = hfVArr[y * w + x];
                        double hfE = ye - yel;

                        double vGrad = Math.Abs(hfV);
                        for (int dy = -1; dy <= 1; dy++)
                        {
                            int ny = Math.Min(h - 1, Math.Max(0, y + dy));
                            for (int dx = -1; dx <= 1; dx++)
                            {
                                int nx = Math.Min(w - 1, Math.Max(0, x + dx));
                                double gVal = Math.Abs(hfVArr[ny * w + nx]);
                                if (gVal > vGrad) vGrad = gVal;
                            }
                        }

                        if (vGrad < 3.0 && Math.Abs(hfE) > 5.0)
                        {
                            // 확장팩에서 새로 추가된 구조물(예: 프로필 슬롯 박스)은 확장팩 픽셀 유지 + 8비트 알파 적용
                            eBuf[o] = ebBuf[o];
                            eBuf[o + 1] = ebBuf[o + 1];
                            eBuf[o + 2] = ebBuf[o + 2];
                            eBuf[o + 3] = va;
                        }
                        else
                        {
                            double yf = yel + hfV;
                            double useCb = cbel;
                            double useCr = crel;
                            if (Math.Abs(cbv - cbel) + Math.Abs(crv - crel) < 16.0)
                            {
                                useCb = cbv;
                                useCr = crv;
                            }
                            double cbShift = useCb - 128.0;
                            double crShift = useCr - 128.0;
                            eBuf[o + 2] = ClampToByte(yf + 1.402 * crShift);
                            eBuf[o + 1] = ClampToByte(yf - 0.344136 * cbShift - 0.714136 * crShift);
                            eBuf[o] = ClampToByte(yf + 1.772 * cbShift);
                            eBuf[o + 3] = va;
                        }
                    }
                }

                Marshal.Copy(eBuf, 0, abd.Scan0, total);
            }
            finally
            {
                actBmp.UnlockBits(abd);
                baseBmp.UnlockBits(bbd);
            }

            actBmp.Save(activePngPath, ImageFormat.Png);
            return true;
        }
        finally
        {
            actBmp.Dispose();
            baseBmp.Dispose();
        }
    }

    private static byte[] BilateralLowpassBgra(byte[] target, byte[] guide, int w, int h, int stride)
    {
        int[] kw = new int[] { 1, 4, 6, 4, 1 };
        byte[] dst = new byte[target.Length];
        Buffer.BlockCopy(target, 0, dst, 0, target.Length);

        for (int y = 0; y < h; y++)
        {
            int row = y * stride;
            for (int x = 0; x < w; x++)
            {
                int go = row + x * 4;
                int gb = guide[go];
                int gg = guide[go + 1];
                int gr = guide[go + 2];
                double sb = 0.0, sg = 0.0, sr = 0.0, sw = 0.0;

                for (int dy = -2; dy <= 2; dy++)
                {
                    int ny = y + dy;
                    if (ny < 0) ny = 0;
                    else if (ny >= h) ny = h - 1;
                    int nRow = ny * stride;
                    int wy = kw[dy + 2];

                    for (int dx = -2; dx <= 2; dx++)
                    {
                        int nx = x + dx;
                        if (nx < 0) nx = 0;
                        else if (nx >= w) nx = w - 1;
                        int wsp = wy * kw[dx + 2];
                        int no = nRow + nx * 4;

                        int db = guide[no] - gb;
                        int dg = guide[no + 1] - gg;
                        int dr = guide[no + 2] - gr;
                        int dist2 = db * db + dg * dg + dr * dr;
                        double wt = wsp / (1.0 + dist2 / 3072.0);

                        sb += target[no] * wt;
                        sg += target[no + 1] * wt;
                        sr += target[no + 2] * wt;
                        sw += wt;
                    }
                }

                dst[go] = ClampToByte(sb / sw);
                dst[go + 1] = ClampToByte(sg / sw);
                dst[go + 2] = ClampToByte(sr / sw);
            }
        }
        return dst;
    }

    // Real-ESRGAN GAN 특유의 색조·채도·명암 왜곡을 경계 보존(Joint Bilateral) 방식으로 제거:
    // 어두운 외곽선과 밝은 금색 본체 경계에서도 후광(halo) 없이 원본 색감 100%와 4배 윤곽 선명도를 동시에 유지
    public static bool PreserveOriginalColorTone(string orig1xPngPath, string ai4xPngPath)
    {
        Bitmap origBmp = LoadArgbBitmapRaw(orig1xPngPath);
        Bitmap aiBmp = LoadArgbBitmapRaw(ai4xPngPath);

        try
        {
            int w1 = origBmp.Width;
            int h1 = origBmp.Height;
            int w4 = aiBmp.Width;
            int h4 = aiBmp.Height;
            if (w1 < 2 || h1 < 2 || w4 != w1 * 4 || h4 != h1 * 4)
            {
                return false;
            }

            Rectangle rect1 = new Rectangle(0, 0, w1, h1);
            Rectangle rect4 = new Rectangle(0, 0, w4, h4);
            BitmapData obd = origBmp.LockBits(rect1, ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
            BitmapData abd = aiBmp.LockBits(rect4, ImageLockMode.ReadWrite, PixelFormat.Format32bppArgb);
            try
            {
                int stride1 = obd.Stride;
                int stride4 = abd.Stride;
                byte[] oBuf = new byte[stride1 * h1];
                byte[] aBuf = new byte[stride4 * h4];
                Marshal.Copy(obd.Scan0, oBuf, 0, oBuf.Length);
                Marshal.Copy(abd.Scan0, aBuf, 0, aBuf.Length);

                // AI 4배 출력을 4x4 박스 평균으로 1배 해상도에 매핑
                byte[] ai1x = new byte[stride1 * h1];
                for (int y1 = 0; y1 < h1; y1++)
                {
                    int dstRow = y1 * stride1;
                    int y4Base = y1 * 4;
                    for (int x1 = 0; x1 < w1; x1++)
                    {
                        int x4Base = x1 * 4;
                        int sb = 0, sg = 0, sr = 0;
                        for (int dy = 0; dy < 4; dy++)
                        {
                            int r4 = (y4Base + dy) * stride4;
                            for (int dx = 0; dx < 4; dx++)
                            {
                                int o4 = r4 + (x4Base + dx) * 4;
                                sb += aBuf[o4];
                                sg += aBuf[o4 + 1];
                                sr += aBuf[o4 + 2];
                            }
                        }
                        int dOff = dstRow + x1 * 4;
                        ai1x[dOff] = (byte)((sb + 8) >> 4);
                        ai1x[dOff + 1] = (byte)((sg + 8) >> 4);
                        ai1x[dOff + 2] = (byte)((sr + 8) >> 4);
                        ai1x[dOff + 3] = 255;
                    }
                }

                // 1배 공간에서 경계 보존(Joint Bilateral) 저주파 색감 비교
                byte[] guide1x = BilateralLowpassBgra(ai1x, ai1x, w1, h1, stride1);
                byte[] oLow = BilateralLowpassBgra(oBuf, guide1x, w1, h1, stride1);
                byte[] aLow = BilateralLowpassBgra(ai1x, guide1x, w1, h1, stride1);

                int[] delta = new int[w1 * h1 * 3];
                for (int y1 = 0; y1 < h1; y1++)
                {
                    int row1 = y1 * stride1;
                    for (int x1 = 0; x1 < w1; x1++)
                    {
                        int sOff = row1 + x1 * 4;
                        int dIdx = (y1 * w1 + x1) * 3;
                        delta[dIdx] = (int)oLow[sOff] - (int)aLow[sOff];
                        delta[dIdx + 1] = (int)oLow[sOff + 1] - (int)aLow[sOff + 1];
                        delta[dIdx + 2] = (int)oLow[sOff + 2] - (int)aLow[sOff + 2];
                    }
                }

                int[] x0Arr = new int[w4];
                int[] x1Arr = new int[w4];
                double[] txArr = new double[w4];
                for (int x4 = 0; x4 < w4; x4++)
                {
                    double u = (x4 + 0.5) * 0.25 - 0.5;
                    int x0 = u <= 0.0 ? 0 : (int)u;
                    if (x0 >= w1) x0 = w1 - 1;
                    int x1 = (x0 + 1 < w1) ? (x0 + 1) : (w1 - 1);
                    double tx = u <= 0.0 ? 0.0 : (u - x0);
                    if (tx > 1.0) tx = 1.0;
                    x0Arr[x4] = x0;
                    x1Arr[x4] = x1;
                    txArr[x4] = tx;
                }

                for (int y4 = 0; y4 < h4; y4++)
                {
                    double v = (y4 + 0.5) * 0.25 - 0.5;
                    int y0 = v <= 0.0 ? 0 : (int)v;
                    if (y0 >= h1) y0 = h1 - 1;
                    int y1 = (y0 + 1 < h1) ? (y0 + 1) : (h1 - 1);
                    double ty = v <= 0.0 ? 0.0 : (v - y0);
                    if (ty > 1.0) ty = 1.0;
                    double ity = 1.0 - ty;

                    int r0Base = y0 * w1;
                    int r1Base = y1 * w1;
                    int gRow0 = y0 * stride1;
                    int gRow1 = y1 * stride1;
                    int row4 = y4 * stride4;

                    for (int x4 = 0; x4 < w4; x4++)
                    {
                        int x0 = x0Arr[x4];
                        int x1 = x1Arr[x4];
                        double tx = txArr[x4];
                        double itx = 1.0 - tx;

                        int o4 = row4 + x4 * 4;
                        int pb = aBuf[o4];
                        int pg = aBuf[o4 + 1];
                        int pr = aBuf[o4 + 2];

                        int idx00 = r0Base + x0;
                        int idx10 = r0Base + x1;
                        int idx01 = r1Base + x0;
                        int idx11 = r1Base + x1;

                        int g00 = gRow0 + x0 * 4;
                        int g10 = gRow0 + x1 * 4;
                        int g01 = gRow1 + x0 * 4;
                        int g11 = gRow1 + x1 * 4;

                        double db00 = pb - aLow[g00], dg00 = pg - aLow[g00 + 1], dr00 = pr - aLow[g00 + 2];
                        double db10 = pb - aLow[g10], dg10 = pg - aLow[g10 + 1], dr10 = pr - aLow[g10 + 2];
                        double db01 = pb - aLow[g01], dg01 = pg - aLow[g01 + 1], dr01 = pr - aLow[g01 + 2];
                        double db11 = pb - aLow[g11], dg11 = pg - aLow[g11 + 1], dr11 = pr - aLow[g11 + 2];

                        double w00 = (itx * ity) / (1.0 + (db00 * db00 + dg00 * dg00 + dr00 * dr00) / 3072.0);
                        double w10 = (tx * ity) / (1.0 + (db10 * db10 + dg10 * dg10 + dr10 * dr10) / 3072.0);
                        double w01 = (itx * ty) / (1.0 + (db01 * db01 + dg01 * dg01 + dr01 * dr01) / 3072.0);
                        double w11 = (tx * ty) / (1.0 + (db11 * db11 + dg11 * dg11 + dr11 * dr11) / 3072.0);
                        double wSum = w00 + w10 + w01 + w11;

                        int d00 = idx00 * 3;
                        int d10 = idx10 * 3;
                        int d01 = idx01 * 3;
                        int d11 = idx11 * 3;

                        if (wSum > 0.0)
                        {
                            double invW = 1.0 / wSum;
                            aBuf[o4] = ClampToByte(pb + (delta[d00] * w00 + delta[d10] * w10 + delta[d01] * w01 + delta[d11] * w11) * invW);
                            aBuf[o4 + 1] = ClampToByte(pg + (delta[d00 + 1] * w00 + delta[d10 + 1] * w10 + delta[d01 + 1] * w01 + delta[d11 + 1] * w11) * invW);
                            aBuf[o4 + 2] = ClampToByte(pr + (delta[d00 + 2] * w00 + delta[d10 + 2] * w10 + delta[d01 + 2] * w01 + delta[d11 + 2] * w11) * invW);
                        }
                    }
                }

                Marshal.Copy(aBuf, 0, abd.Scan0, aBuf.Length);
            }
            finally
            {
                origBmp.UnlockBits(obd);
                aiBmp.UnlockBits(abd);
            }

            aiBmp.Save(ai4xPngPath, ImageFormat.Png);
            return true;
        }
        finally
        {
            origBmp.Dispose();
            aiBmp.Dispose();
        }
    }

    // Real-ESRGAN 실패 시 안전한 고품질 Bicubic 4배 폴백
    public static void UpscaleBicubicFallback(string inputPng, string outputPng, int scale)
    {
        using (var src = LoadArgbBitmapRaw(inputPng))
        {
            int nw = src.Width * scale;
            int nh = src.Height * scale;
            using (var dst = new Bitmap(nw, nh, PixelFormat.Format32bppArgb))
            {
                using (var g = Graphics.FromImage(dst))
                {
                    g.CompositingMode = CompositingMode.SourceCopy;
                    g.CompositingQuality = CompositingQuality.HighQuality;
                    g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                    g.SmoothingMode = SmoothingMode.HighQuality;
                    g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                    using (var ia = new ImageAttributes())
                    {
                        ia.SetWrapMode(WrapMode.TileFlipXY);
                        g.DrawImage(src, new Rectangle(0, 0, nw, nh), 0, 0, src.Width, src.Height, GraphicsUnit.Pixel, ia);
                    }
                }
                dst.Save(outputPng, ImageFormat.Png);
            }
        }
    }
}
'@
    Add-Type -TypeDefinition $code -ReferencedAssemblies System.Drawing
}

function Get-DdsHeaderDimensions {
    param([byte[]]$Bytes)
    if ($null -eq $Bytes -or $Bytes.Length -lt 128) {
        return $null
    }
    # Magic "DDS " (0x44 0x44 0x53 0x20)
    if ($Bytes[0] -ne 0x44 -or $Bytes[1] -ne 0x44 -or $Bytes[2] -ne 0x53 -or $Bytes[3] -ne 0x20) {
        return $null
    }
    $height = [BitConverter]::ToInt32($Bytes, 12)
    $width = [BitConverter]::ToInt32($Bytes, 16)
    if ($width -le 0 -or $height -le 0) {
        return $null
    }
    $pfFlags = [BitConverter]::ToUInt32($Bytes, 80)
    $rgbBitCount = [BitConverter]::ToInt32($Bytes, 88)
    return @{
        Width = $width
        Height = $height
        IsUncompressed32 = ((($pfFlags -band 0x40) -ne 0) -and ($rgbBitCount -eq 32))
        IsFourCcCompressed = (($pfFlags -band 0x04) -ne 0)
    }
}

function Get-Sha256Hex {
    param([byte[]]$Bytes)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $hash = $sha.ComputeHash($Bytes)
        return ([BitConverter]::ToString($hash)).Replace("-", "").ToLowerInvariant()
    }
    finally {
        $sha.Dispose()
    }
}

function Normalize-UiPath {
    param([string]$RawPath)
    if ([string]::IsNullOrWhiteSpace($RawPath)) {
        return ""
    }
    return $RawPath.Trim().Replace("\", "/").TrimStart("/").ToLowerInvariant()
}

function Ensure-TexConvTool {
    param([string]$ToolsRoot)

    $texconvPath = Join-Path $ToolsRoot "texconv.exe"
    if (Test-Path -LiteralPath $texconvPath -PathType Leaf) {
        $fi = Get-Item -LiteralPath $texconvPath
        if ($fi.Length -gt 200000) {
            return $texconvPath
        }
    }

    New-Item -ItemType Directory -Path $ToolsRoot -Force | Out-Null
    $headers = @{
        "User-Agent" = "ZT2-HD-UI-Upscaler"
        "Accept" = "application/vnd.github+json"
    }

    $downloadUrl = "https://github.com/microsoft/DirectXTex/releases/download/may2026/texconv.exe"
    try {
        $rel = Invoke-RestMethod -Uri "https://api.github.com/repos/microsoft/DirectXTex/releases/latest" -Headers $headers -TimeoutSec 20 -ErrorAction Stop
        $asset = $rel.assets | Where-Object { $_.name -eq "texconv.exe" } | Select-Object -First 1
        if ($null -ne $asset -and -not [string]::IsNullOrWhiteSpace($asset.browser_download_url)) {
            $downloadUrl = $asset.browser_download_url
        }
    }
    catch {
        Write-Host "[참고] DirectXTex 최신 태그 조회에 실패해 검증된 texconv.exe 경로를 사용합니다." -ForegroundColor Gray
    }

    $tmpPath = $texconvPath + ".tmp"
    Write-Host "[진행] Microsoft DirectXTex texconv.exe 다운로드 중..." -ForegroundColor Cyan
    Invoke-WebRequest -Uri $downloadUrl -OutFile $tmpPath -Headers @{ "User-Agent" = "ZT2-HD-UI-Upscaler" } -TimeoutSec 120 -UseBasicParsing -ErrorAction Stop
    $hdr = [System.IO.File]::ReadAllBytes($tmpPath)
    if ($hdr.Length -lt 200000 -or $hdr[0] -ne 0x4D -or $hdr[1] -ne 0x5A) {
        Remove-Item -LiteralPath $tmpPath -Force -ErrorAction SilentlyContinue
        throw "다운로드한 texconv.exe가 유효한 실행 파일이 아닙니다."
    }
    Move-Item -LiteralPath $tmpPath -Destination $texconvPath -Force
    return $texconvPath
}

function Ensure-RealEsrganTool {
    param([string]$ToolsRoot)

    $rsDir = Join-Path $ToolsRoot "realesrgan"
    if (Test-Path -LiteralPath $rsDir -PathType Container) {
        $existingExe = Get-ChildItem -LiteralPath $rsDir -Recurse -Filter "realesrgan-ncnn-vulkan.exe" -File -ErrorAction SilentlyContinue | Select-Object -First 1
        $existingModel = Get-ChildItem -LiteralPath $rsDir -Recurse -Filter "realesrgan-x4plus-anime.bin" -File -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($null -ne $existingExe -and $null -ne $existingModel) {
            return @{
                ExePath = $existingExe.FullName
                ModelsDir = $existingModel.Directory.FullName
            }
        }
    }

    New-Item -ItemType Directory -Path $rsDir -Force | Out-Null
    $zipUrl = "https://github.com/xinntao/Real-ESRGAN/releases/download/v0.2.5.0/realesrgan-ncnn-vulkan-20220424-windows.zip"
    $zipPath = Join-Path $ToolsRoot "realesrgan-ncnn-vulkan.zip"

    Write-Host "[진행] Real-ESRGAN ncnn Vulkan (GPU 4배 AI 업스케일러, 약 45MB) 다운로드 중..." -ForegroundColor Cyan
    Invoke-WebRequest -Uri $zipUrl -OutFile $zipPath -Headers @{ "User-Agent" = "ZT2-HD-UI-Upscaler" } -TimeoutSec 240 -UseBasicParsing -ErrorAction Stop

    try {
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $extractTmp = Join-Path $ToolsRoot "realesrgan_tmp"
        if (Test-Path -LiteralPath $extractTmp -PathType Container) {
            Remove-Item -LiteralPath $extractTmp -Recurse -Force -ErrorAction SilentlyContinue
        }
        [System.IO.Compression.ZipFile]::ExtractToDirectory($zipPath, $extractTmp)
        if (Test-Path -LiteralPath $rsDir -PathType Container) {
            Remove-Item -LiteralPath $rsDir -Recurse -Force -ErrorAction SilentlyContinue
        }
        Move-Item -LiteralPath $extractTmp -Destination $rsDir -Force
    }
    finally {
        if (Test-Path -LiteralPath $zipPath -PathType Leaf) {
            Remove-Item -LiteralPath $zipPath -Force -ErrorAction SilentlyContinue
        }
    }

    $exe = Get-ChildItem -LiteralPath $rsDir -Recurse -Filter "realesrgan-ncnn-vulkan.exe" -File -ErrorAction SilentlyContinue | Select-Object -First 1
    $modelFile = Get-ChildItem -LiteralPath $rsDir -Recurse -Filter "realesrgan-x4plus-anime.bin" -File -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($null -eq $exe -or $null -eq $modelFile) {
        throw "Real-ESRGAN 압축 해제 결과에서 실행 파일 또는 모델 파일을 찾지 못했습니다."
    }

    return @{
        ExePath = $exe.FullName
        ModelsDir = $modelFile.Directory.FullName
    }
}

function Invoke-NativeTool {
    param(
        [string]$FilePath,
        [string[]]$Arguments,
        [string]$WorkingDirectory = ""
    )

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $FilePath
    if (-not [string]::IsNullOrWhiteSpace($WorkingDirectory)) {
        $psi.WorkingDirectory = $WorkingDirectory
    }
    $escaped = foreach ($arg in $Arguments) {
        if ($arg -match '[\s"]') {
            '"' + ($arg -replace '"', '\"') + '"'
        }
        else {
            $arg
        }
    }
    $psi.Arguments = ($escaped -join " ")
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true

    $proc = New-Object System.Diagnostics.Process
    $proc.StartInfo = $psi
    $proc.Start() | Out-Null
    $stdoutTask = $proc.StandardOutput.ReadToEndAsync()
    $stderrTask = $proc.StandardError.ReadToEndAsync()
    $proc.WaitForExit()

    return @{
        ExitCode = $proc.ExitCode
        StdOut = $stdoutTask.Result
        StdErr = $stderrTask.Result
    }
}

function Select-WorkingRealEsrganGpu {
    param(
        [string]$ExePath,
        [string]$ModelsDir,
        [string]$ModelName,
        [string]$WorkRoot,
        [string]$ProbeInPng,
        [string]$ProbeOutDir
    )

    $origDims = [ZT2HdUiImageHelper]::GetPngDimensions($ProbeInPng)
    $origLum = [ZT2HdUiImageHelper]::MeasureVisibleLuminance($ProbeInPng)
    $probeInRel = "in_png\" + [System.IO.Path]::GetFileName($ProbeInPng)

    # 먼저 -g auto로 Vulkan GPU 목록을 stderr에서 파악해 NVIDIA/RTX/외장 GPU를 최우선으로 정렬
    $probeCandidates = New-Object System.Collections.Generic.List[string]
    $probeFileAutoRel = "probe\probe_auto.png"
    $probeFileAuto = Join-Path $ProbeOutDir "probe_auto.png"
    $resAuto = Invoke-NativeTool -FilePath $ExePath -WorkingDirectory $WorkRoot -Arguments @(
        "-i", $probeInRel, "-o", $probeFileAutoRel,
        "-m", $ModelsDir, "-n", $ModelName, "-s", "4", "-f", "png", "-v"
    )

    $combinedLog = ($resAuto.StdOut + "`n" + $resAuto.StdErr)
    $discreteIds = New-Object System.Collections.Generic.List[string]
    $otherIds = New-Object System.Collections.Generic.List[string]
    foreach ($line in ($combinedLog -split "`r?`n")) {
        if ($line -match '^\[(\d+)\s+([^\]]+)\]') {
            $gid = $Matches[1]
            $gname = $Matches[2]
            if ($gname -match '(?i)NVIDIA|RTX|GTX|Radeon RX') {
                if (-not $discreteIds.Contains($gid)) { $discreteIds.Add($gid) }
            }
            else {
                if (-not $otherIds.Contains($gid)) { $otherIds.Add($gid) }
            }
        }
    }

    # auto 결과가 이미 정상(4배 크기 + 검은 화면 아님)인지 먼저 점검
    $autoValid = $false
    if ($resAuto.ExitCode -eq 0 -and (Test-Path -LiteralPath $probeFileAuto -PathType Leaf)) {
        try {
            $outDims = [ZT2HdUiImageHelper]::GetPngDimensions($probeFileAuto)
            $outLum = [ZT2HdUiImageHelper]::MeasureVisibleLuminance($probeFileAuto)
            if ($outDims[0] -eq ($origDims[0] * 4) -and $outDims[1] -eq ($origDims[1] * 4)) {
                if ($origLum -lt 10.0 -or $outLum -ge 1.5) {
                    $autoValid = $true
                }
            }
        }
        catch {
            $autoValid = $false
        }
    }

    if ($discreteIds.Count -gt 0) {
        foreach ($id in $discreteIds) { $probeCandidates.Add($id) }
    }
    foreach ($id in @("0", "1")) {
        if (-not $probeCandidates.Contains($id)) { $probeCandidates.Add($id) }
    }
    foreach ($id in $otherIds) {
        if (-not $probeCandidates.Contains($id)) { $probeCandidates.Add($id) }
    }

    # 외장 GPU가 감지되었으면 명시적으로 그 GPU를 먼저 검증
    foreach ($gid in $probeCandidates) {
        $probeFileRel = "probe\probe_g" + $gid + ".png"
        $probeFile = Join-Path $ProbeOutDir ("probe_g" + $gid + ".png")
        $res = Invoke-NativeTool -FilePath $ExePath -WorkingDirectory $WorkRoot -Arguments @(
            "-i", $probeInRel, "-o", $probeFileRel,
            "-m", $ModelsDir, "-n", $ModelName, "-s", "4", "-f", "png", "-g", $gid
        )
        if ($res.ExitCode -eq 0 -and (Test-Path -LiteralPath $probeFile -PathType Leaf)) {
            try {
                $outDims = [ZT2HdUiImageHelper]::GetPngDimensions($probeFile)
                $outLum = [ZT2HdUiImageHelper]::MeasureVisibleLuminance($probeFile)
                if ($outDims[0] -eq ($origDims[0] * 4) -and $outDims[1] -eq ($origDims[1] * 4)) {
                    if ($origLum -lt 10.0 -or $outLum -ge 1.5) {
                        Write-Host "[확인] Real-ESRGAN Vulkan GPU 장치 선택 완료 (-g $gid)" -ForegroundColor Green
                        return $gid
                    }
                }
            }
            catch {
                continue
            }
        }
    }

    if ($autoValid) {
        Write-Host "[확인] Real-ESRGAN Vulkan 기본 GPU 장치(-g auto)로 진행합니다." -ForegroundColor Green
        return "auto"
    }

    return $null
}

function Scale-BFRectNode {
    param(
        [System.Xml.XmlElement]$RectNode,
        [int]$Scale
    )
    $changed = $false
    foreach ($attrName in @("x", "y", "w", "h")) {
        if ($RectNode.HasAttribute($attrName)) {
            $rawVal = $RectNode.GetAttribute($attrName)
            $parsed = 0
            if ([int]::TryParse($rawVal, [ref]$parsed)) {
                if ($parsed -gt 0) {
                    $RectNode.SetAttribute($attrName, [string]($parsed * $Scale))
                    $changed = $true
                }
            }
        }
    }
    return $changed
}

function Update-UiXmlBFRects {
    param(
        [byte[]]$XmlBytes,
        [hashtable]$ScaleMap
    )

    $xmlDoc = New-Object System.Xml.XmlDocument
    $xmlDoc.PreserveWhitespace = $true
    $ms = New-Object System.IO.MemoryStream(, $XmlBytes)
    try {
        $xmlDoc.Load($ms)
    }
    finally {
        $ms.Dispose()
    }

    $anyChanged = $false

    # 1. <UIAspect> 내부 <default> 및 <standard>/<alternate> 상태별 <BFRect> 스케일
    $aspects = $xmlDoc.SelectNodes("//UIAspect")
    foreach ($aspect in $aspects) {
        $defaultNode = $aspect.SelectSingleNode("default")
        $defaultImg = ""
        if ($null -ne $defaultNode -and $defaultNode.HasAttribute("image")) {
            $defaultImg = Normalize-UiPath $defaultNode.GetAttribute("image")
        }

        if (-not [string]::IsNullOrEmpty($defaultImg) -and $ScaleMap.ContainsKey($defaultImg)) {
            $scale = [int]$ScaleMap[$defaultImg]
            foreach ($rect in $defaultNode.SelectNodes("BFRect")) {
                if (Scale-BFRectNode -RectNode $rect -Scale $scale) {
                    $anyChanged = $true
                }
            }
        }

        foreach ($groupName in @("standard", "alternate")) {
            $groupNode = $aspect.SelectSingleNode($groupName)
            if ($null -eq $groupNode) { continue }
            foreach ($stateNode in $groupNode.ChildNodes) {
                if ($stateNode.NodeType -ne [System.Xml.XmlNodeType]::Element) { continue }
                $stateImg = $defaultImg
                if ($stateNode.HasAttribute("image") -and -not [string]::IsNullOrWhiteSpace($stateNode.GetAttribute("image"))) {
                    $stateImg = Normalize-UiPath $stateNode.GetAttribute("image")
                }
                if (-not [string]::IsNullOrEmpty($stateImg) -and $ScaleMap.ContainsKey($stateImg)) {
                    $scale = [int]$ScaleMap[$stateImg]
                    foreach ($rect in $stateNode.SelectNodes("BFRect")) {
                        if (Scale-BFRectNode -RectNode $rect -Scale $scale) {
                            $anyChanged = $true
                        }
                    }
                }
            }
        }
    }

    # 2. <images>/<image image="..."> 및 <images>/<entry image="..."> 내부 <BFRect> 스케일
    $imgEntries = $xmlDoc.SelectNodes("//images/*[@image]")
    foreach ($entryNode in $imgEntries) {
        $entryImg = Normalize-UiPath $entryNode.GetAttribute("image")
        if (-not [string]::IsNullOrEmpty($entryImg) -and $ScaleMap.ContainsKey($entryImg)) {
            $scale = [int]$ScaleMap[$entryImg]
            foreach ($rect in $entryNode.SelectNodes("BFRect")) {
                if (Scale-BFRectNode -RectNode $rect -Scale $scale) {
                    $anyChanged = $true
                }
            }
        }
    }

    if (-not $anyChanged) {
        return $null
    }

    $outMs = New-Object System.IO.MemoryStream
    try {
        $settings = New-Object System.Xml.XmlWriterSettings
        $settings.Encoding = New-Object System.Text.UTF8Encoding($false)
        $hasDecl = ($null -ne $xmlDoc.FirstChild -and $xmlDoc.FirstChild.NodeType -eq [System.Xml.XmlNodeType]::XmlDeclaration)
        $settings.OmitXmlDeclaration = (-not $hasDecl)
        $writer = [System.Xml.XmlWriter]::Create($outMs, $settings)
        try {
            $xmlDoc.Save($writer)
        }
        finally {
            $writer.Dispose()
        }
        return $outMs.ToArray()
    }
    finally {
        $outMs.Dispose()
    }
}

# === 메인 실행 흐름 ===
Write-Host "=====================================================" -ForegroundColor Cyan
Write-Host "  주타이쿤 2 로컬 4배 HD UI 텍스처 업스케일러" -ForegroundColor Cyan
Write-Host "=====================================================" -ForegroundColor Cyan

Enable-Tls12
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

$resolvedGameDir = Resolve-Zt2GameDir -ExplicitDir $GameDir
$outputZ2fName = "ZZZZZZZZ_LocalHD_UI.z2f"
$outputZ2fPath = Join-Path $resolvedGameDir $outputZ2fName
Write-Host "[확인] 게임 폴더: $resolvedGameDir" -ForegroundColor White

$runningGame = Get-Process -Name "zt" -ErrorAction SilentlyContinue
if ($null -ne $runningGame) {
    Write-Host "[오류] 주타이쿤 2(zt.exe)가 실행 중입니다. 게임을 종료한 뒤 다시 실행해 주세요." -ForegroundColor Red
    exit 1
}

# 게임 폴더 쓰기 권한 사전 확인 (다운로드/업스케일 후 권한 실패 방지)
$writeProbe = Join-Path $resolvedGameDir (".zt2_hdui_write_test_" + [Guid]::NewGuid().ToString("N") + ".tmp")
try {
    [System.IO.File]::WriteAllText($writeProbe, "ok")
    Remove-Item -LiteralPath $writeProbe -Force -ErrorAction SilentlyContinue
}
catch {
    Write-Host "[오류] 게임 폴더에 쓰기 권한이 없습니다: $resolvedGameDir" -ForegroundColor Red
    Write-Host "       관리자 권한 PowerShell에서 실행하거나 ZT2-ModernPC-Optimizer.ps1 -UpscaleUi 를 사용해 주세요." -ForegroundColor Yellow
    exit 1
}

if ($Clean.IsPresent) {
    if (Test-Path -LiteralPath $outputZ2fPath -PathType Leaf) {
        Clear-ReadOnlyAttribute -FilePath $outputZ2fPath
        Remove-Item -LiteralPath $outputZ2fPath -Force
        Write-Host "[완료] $outputZ2fName 을 제거했습니다." -ForegroundColor Green
    }
    else {
        Write-Host "[안내] 제거할 $outputZ2fName 파일이 없습니다." -ForegroundColor Yellow
    }
    exit 0
}

Initialize-ImageHelperType

# 1. 게임 폴더 내 모든 .z2f를 ZT2 알파벳 로드 순서대로 스캔 (기존 ZZZZZZZZ_LocalHD_UI.z2f 제외)
$z2fFiles = @(Get-ChildItem -LiteralPath $resolvedGameDir -Filter "*.z2f" -File -ErrorAction Stop |
    Where-Object { $_.Name -ine $outputZ2fName } |
    Sort-Object { $_.Name.ToLowerInvariant() })

if ($z2fFiles.Count -eq 0) {
    throw "게임 폴더에서 .z2f 파일을 찾지 못했습니다: $resolvedGameDir"
}

Write-Host "[진행] 설치된 .z2f 아카이브 $($z2fFiles.Count)개에서 활성 UI 리소스를 스캔하는 중..." -ForegroundColor Cyan
$activeUiXmls = @{}
$activeUiDds = @{}
$uiDdsHistory = @{}

foreach ($z2f in $z2fFiles) {
    try {
        $zip = [System.IO.Compression.ZipFile]::OpenRead($z2f.FullName)
        try {
            foreach ($entry in $zip.Entries) {
                if ([string]::IsNullOrEmpty($entry.Name)) { continue }
                $norm = Normalize-UiPath $entry.FullName
                if (-not $norm.StartsWith("ui/")) { continue }
                if ($norm.EndsWith(".xml")) {
                    $activeUiXmls[$norm] = @{
                        ZipPath = $z2f.FullName
                        EntryName = $entry.FullName
                        RelPath = $entry.FullName.Replace("\", "/")
                    }
                }
                elseif ($norm.EndsWith(".dds")) {
                    $ddsInfo = @{
                        ZipPath = $z2f.FullName
                        EntryName = $entry.FullName
                        RelPath = $entry.FullName.Replace("\", "/")
                    }
                    $activeUiDds[$norm] = $ddsInfo
                    if (-not $uiDdsHistory.ContainsKey($norm)) {
                        $uiDdsHistory[$norm] = New-Object System.Collections.Generic.List[object]
                    }
                    $uiDdsHistory[$norm].Add($ddsInfo)
                }
            }
        }
        finally {
            $zip.Dispose()
        }
    }
    catch {
        Write-Host "[참고] $($z2f.Name) 열기 건너뜀: $($_.Exception.Message)" -ForegroundColor Gray
    }
}

Write-Host "[확인] 활성 UI XML $($activeUiXmls.Count)개, UI DDS $($activeUiDds.Count)개 발견" -ForegroundColor White

# 2. 활성 UI XML 바이트 메모리 로드 + 핵심 레이아웃에서 참조되는 추가 DDS 수집 + 템플릿/스킨 안전 검사
$xmlBytesCache = @{}
$coreReferencedDds = New-Object 'System.Collections.Generic.HashSet[string]'
$dangerousTemplates = New-Object 'System.Collections.Generic.HashSet[string]'
$templateDefaultImages = @{}
$templateUnsafeDds = New-Object 'System.Collections.Generic.HashSet[string]'
$skinFilePrefixes = New-Object 'System.Collections.Generic.HashSet[string]'
$skinSubdirPrefixes = New-Object 'System.Collections.Generic.HashSet[string]'

$coreLayoutPatterns = @(
    "ui/layout/mainmenu",
    "ui/layout/shell.xml",
    "ui/layout/ingameoptions.xml",
    "ui/layout/options.xml",
    "ui/layout/confirm.xml",
    "ui/layout/load.xml",
    "ui/layout/save.xml",
    "ui/layout/zoopedia.xml",
    "ui/layout/mapselect.xml",
    "ui/layout/freeformselection.xml"
)

# ZIP 파일별 그룹화로 I/O 최소화
$xmlsByZip = @{}
foreach ($kv in $activeUiXmls.GetEnumerator()) {
    $zp = $kv.Value.ZipPath
    if (-not $xmlsByZip.ContainsKey($zp)) {
        $xmlsByZip[$zp] = New-Object System.Collections.Generic.List[object]
    }
    $xmlsByZip[$zp].Add(@{ Norm = $kv.Key; Info = $kv.Value })
}

foreach ($zipEntryGroup in $xmlsByZip.GetEnumerator()) {
    $zip = [System.IO.Compression.ZipFile]::OpenRead($zipEntryGroup.Key)
    try {
        foreach ($item in $zipEntryGroup.Value) {
            $ent = $zip.GetEntry($item.Info.EntryName)
            if ($null -eq $ent) { continue }
            $ms = New-Object System.IO.MemoryStream
            $s = $ent.Open()
            try {
                $s.CopyTo($ms)
                $xmlBytesCache[$item.Norm] = $ms.ToArray()
            }
            finally {
                $s.Dispose()
                $ms.Dispose()
            }
        }
    }
    finally {
        $zip.Dispose()
    }
}

# 2-a. ui/template/*.xml 중 image 없이 양수 BFRect를 정의하거나 기본 image를 상속시키는 템플릿 파악
foreach ($norm in $xmlBytesCache.Keys) {
    if (-not $norm.StartsWith("ui/template/")) { continue }
    try {
        $doc = New-Object System.Xml.XmlDocument
        $ms = New-Object System.IO.MemoryStream(, $xmlBytesCache[$norm])
        try { $doc.Load($ms) } finally { $ms.Dispose() }

        $tmplNames = New-Object System.Collections.Generic.List[string]
        $fileStem = [System.IO.Path]::GetFileNameWithoutExtension($norm).ToLowerInvariant()
        $tmplNames.Add($fileStem)
        if ($null -ne $doc.DocumentElement -and $doc.DocumentElement.HasAttribute("templateName")) {
            $attrTmpl = $doc.DocumentElement.GetAttribute("templateName").Trim().ToLowerInvariant()
            if (-not [string]::IsNullOrEmpty($attrTmpl) -and -not $tmplNames.Contains($attrTmpl)) {
                $tmplNames.Add($attrTmpl)
            }
        }

        if ($null -ne $doc.DocumentElement) {
            $rootDef = $doc.DocumentElement.SelectSingleNode("UIAspect/default[@image]")
            if ($null -ne $rootDef) {
                $rootImg = Normalize-UiPath $rootDef.GetAttribute("image")
                if (-not [string]::IsNullOrEmpty($rootImg)) {
                    foreach ($tn in $tmplNames) {
                        $templateDefaultImages[$tn] = $rootImg
                    }
                }
            }
        }

        foreach ($asp in $doc.SelectNodes("//UIAspect")) {
            $hasImg = $false
            foreach ($n in $asp.SelectNodes(".//*[@image]")) {
                if (-not [string]::IsNullOrWhiteSpace($n.GetAttribute("image"))) { $hasImg = $true; break }
            }
            if (-not $hasImg) {
                foreach ($br in $asp.SelectNodes(".//BFRect")) {
                    $w = 0
                    if ($br.HasAttribute("w") -and [int]::TryParse($br.GetAttribute("w"), [ref]$w) -and $w -gt 0) {
                        foreach ($tn in $tmplNames) {
                            $dangerousTemplates.Add($tn) | Out-Null
                        }
                        break
                    }
                }
            }
        }
    }
    catch {
        continue
    }
}

# 2-b. 모든 활성 UI XML에서 템플릿/동적 스킨 충돌 여부 및 핵심 레이아웃 참조 DDS 수집
foreach ($norm in $xmlBytesCache.Keys) {
    $isCoreLayout = $false
    foreach ($pat in $coreLayoutPatterns) {
        if ($norm.StartsWith($pat)) { $isCoreLayout = $true; break }
    }
    try {
        $doc = New-Object System.Xml.XmlDocument
        $ms = New-Object System.IO.MemoryStream(, $xmlBytesCache[$norm])
        try { $doc.Load($ms) } finally { $ms.Dispose() }

        # 동적 <skin dir="..."> 치환: replaceType="directory"(예: ui/mainmenu/)는 하위 테마 폴더만 제외해
        # 최상위 ui/mainmenu/back_pan.dds·paw_a_buttons.dds 등이 누락되지 않도록 분리 처리
        foreach ($skinNode in $doc.SelectNodes("//skin[@dir]")) {
            $skinDir = Normalize-UiPath $skinNode.GetAttribute("dir")
            if (-not [string]::IsNullOrEmpty($skinDir)) {
                if (-not $skinDir.EndsWith("/")) { $skinDir = $skinDir + "/" }
                $repType = ""
                if ($skinNode.HasAttribute("replaceType")) {
                    $repType = $skinNode.GetAttribute("replaceType").Trim().ToLowerInvariant()
                }
                if ($repType -eq "directory") {
                    $skinSubdirPrefixes.Add($skinDir) | Out-Null
                }
                else {
                    $skinFilePrefixes.Add($skinDir) | Out-Null
                }
            }
        }

        if ($isCoreLayout) {
            foreach ($n in $doc.SelectNodes("//*[@image]")) {
                if ($n.LocalName -ieq "replace") { continue }
                $img = Normalize-UiPath $n.GetAttribute("image")
                if ($img.StartsWith("ui/") -and $img.EndsWith(".dds")) {
                    $coreReferencedDds.Add($img) | Out-Null
                }
            }
        }

        if ($dangerousTemplates.Count -gt 0 -or $templateDefaultImages.Count -gt 0) {
            foreach ($wNode in $doc.SelectNodes("//*[@template]")) {
                $tName = $wNode.GetAttribute("template").Trim().ToLowerInvariant()
                $asp = $wNode.SelectSingleNode("UIAspect")
                if ($null -eq $asp) { continue }

                $hasOwnPositiveRect = $false
                foreach ($br in $asp.SelectNodes(".//BFRect")) {
                    $w = 0
                    if ($br.HasAttribute("w") -and [int]::TryParse($br.GetAttribute("w"), [ref]$w) -and $w -gt 0) {
                        $hasOwnPositiveRect = $true; break
                    }
                }

                # 방향 A: 템플릿에 BFRect만 있고 위젯이 image만 지정한 경우
                if ($dangerousTemplates.Contains($tName) -and -not $hasOwnPositiveRect) {
                    foreach ($imgNode in $asp.SelectNodes(".//*[@image]")) {
                        $img = Normalize-UiPath $imgNode.GetAttribute("image")
                        if (-not [string]::IsNullOrEmpty($img)) {
                            $templateUnsafeDds.Add($img) | Out-Null
                        }
                    }
                }

                # 방향 B: 템플릿이 image를 정의하고 위젯이 image 속성 자체 없이 양수 BFRect만 재정의한 경우
                if ($templateDefaultImages.ContainsKey($tName) -and $hasOwnPositiveRect) {
                    $defNode = $asp.SelectSingleNode("default")
                    if ($null -ne $defNode -and -not $defNode.HasAttribute("image")) {
                        $templateUnsafeDds.Add($templateDefaultImages[$tName]) | Out-Null
                    }
                }
            }
        }
    }
    catch {
        continue
    }
}

# 3. 업스케일 대상 DDS 필터링 (주메뉴/로고/공용/HUD + 핵심 레이아웃 참조, 16px~1024px, 비유틸리티)
$targetDdsList = New-Object System.Collections.Generic.List[object]
$ddsByZip = @{}
foreach ($kv in $activeUiDds.GetEnumerator()) {
    $norm = $kv.Key
    $inTargetFolder = (
        $norm.StartsWith("ui/mainmenu/") -or
        $norm.StartsWith("ui/shared/") -or
        $norm.StartsWith("ui/maingame/") -or
        $norm.StartsWith("ui/splash/") -or
        $coreReferencedDds.Contains($norm)
    )
    if (-not $inTargetFolder) { continue }
    if ($norm.StartsWith("ui/font/") -or $norm.StartsWith("ui/cursor") -or $norm.StartsWith("ui/fx/") -or $norm.StartsWith("ui/globe/")) { continue }
    if ($norm -match '/remade/' -or $norm -match 'white1x1\.dds$' -or $norm -match '/back_[a-f]_(256|512)\.dds$') { continue }
    if ($templateUnsafeDds.Contains($norm)) { continue }

    $inSkinDir = $false
    foreach ($sp in $skinFilePrefixes) {
        if ($norm.StartsWith($sp)) { $inSkinDir = $true; break }
    }
    if (-not $inSkinDir) {
        foreach ($sp in $skinSubdirPrefixes) {
            if ($norm.StartsWith($sp) -and $norm.Substring($sp.Length).Contains("/")) {
                $inSkinDir = $true
                break
            }
        }
    }
    if ($inSkinDir) { continue }

    $zp = $kv.Value.ZipPath
    if (-not $ddsByZip.ContainsKey($zp)) {
        $ddsByZip[$zp] = New-Object System.Collections.Generic.List[object]
    }
    $ddsByZip[$zp].Add(@{ Norm = $norm; Info = $kv.Value })
}

$losslessCandidateCount = 0
$openBaseZips = @{}
try {
    foreach ($zipEntryGroup in $ddsByZip.GetEnumerator()) {
        $zip = [System.IO.Compression.ZipFile]::OpenRead($zipEntryGroup.Key)
        try {
            foreach ($item in $zipEntryGroup.Value) {
                $ent = $zip.GetEntry($item.Info.EntryName)
                if ($null -eq $ent) { continue }
                $ms = New-Object System.IO.MemoryStream
                $s = $ent.Open()
                try {
                    $s.CopyTo($ms)
                    $rawBytes = $ms.ToArray()
                }
                finally {
                    $s.Dispose()
                    $ms.Dispose()
                }
                $dims = Get-DdsHeaderDimensions -Bytes $rawBytes
                if ($null -eq $dims) { continue }
                if ($dims.Width -lt 16 -or $dims.Height -lt 16) { continue }
                if ($dims.Width -gt 1024 -or $dims.Height -gt 1024) { continue }

                # 확장팩에서 DXT 압축으로 재색칠하며 계단현상이 생긴 텍스처(예: back_pan.dds)는 본편 무압축 32비트 원본을 함께 참조
                $losslessBaseBytes = $null
                if ($dims.IsFourCcCompressed -and $uiDdsHistory.ContainsKey($item.Norm)) {
                    $histList = $uiDdsHistory[$item.Norm]
                    if ($histList.Count -gt 1) {
                        for ($hi = $histList.Count - 2; $hi -ge 0; $hi--) {
                            $prevInfo = $histList[$hi]
                            try {
                                if (-not $openBaseZips.ContainsKey($prevInfo.ZipPath)) {
                                    $openBaseZips[$prevInfo.ZipPath] = [System.IO.Compression.ZipFile]::OpenRead($prevInfo.ZipPath)
                                }
                                $bZip = $openBaseZips[$prevInfo.ZipPath]
                                $bEnt = $bZip.GetEntry($prevInfo.EntryName)
                                if ($null -eq $bEnt) { continue }
                                $bMs = New-Object System.IO.MemoryStream
                                $bStream = $bEnt.Open()
                                try {
                                    $bStream.CopyTo($bMs)
                                    $candBytes = $bMs.ToArray()
                                }
                                finally {
                                    $bStream.Dispose()
                                    $bMs.Dispose()
                                }
                                $bDims = Get-DdsHeaderDimensions -Bytes $candBytes
                                if ($null -ne $bDims -and $bDims.IsUncompressed32 -and $bDims.Width -eq $dims.Width -and $bDims.Height -eq $dims.Height) {
                                    $losslessBaseBytes = $candBytes
                                    $losslessCandidateCount++
                                    break
                                }
                            }
                            catch {
                                continue
                            }
                        }
                    }
                }

                $cacheKey = Get-Sha256Hex -Bytes $rawBytes
                if ($null -ne $losslessBaseBytes) {
                    $cacheKey = $cacheKey + "_lossless_" + (Get-Sha256Hex -Bytes $losslessBaseBytes).Substring(0, 16)
                }

                $targetDdsList.Add(@{
                    Norm = $item.Norm
                    RelPath = $item.Info.RelPath
                    Bytes = $rawBytes
                    LosslessBaseBytes = $losslessBaseBytes
                    Width = $dims.Width
                    Height = $dims.Height
                    Sha256 = $cacheKey
                })
            }
        }
        finally {
            $zip.Dispose()
        }
    }
}
finally {
    foreach ($bz in $openBaseZips.Values) {
        try { $bz.Dispose() } catch { }
    }
}

if ($targetDdsList.Count -eq 0) {
    Write-Host "[경고] 업스케일 대상 UI 텍스처를 찾지 못했습니다." -ForegroundColor Yellow
    exit 0
}

Write-Host "[확인] 4배 업스케일 대상 UI 텍스처: $($targetDdsList.Count)개 (무압축 32비트 원본 윤곽 복원 후보: ${losslessCandidateCount}개, 템플릿 보호 제외: $($templateUnsafeDds.Count)개)" -ForegroundColor White

# 4. 로컬 캐시 점검 (%LOCALAPPDATA%\ZT2-ModernPC-Optimizer\hd_ui_cache_v2)
$appCacheRoot = Join-Path ([Environment]::GetFolderPath("LocalApplicationData")) "ZT2-ModernPC-Optimizer"
$toolsRoot = Join-Path $appCacheRoot "tools"
$ddsCacheDir = Join-Path $appCacheRoot ("hd_ui_cache_v2_" + $Model)
New-Item -ItemType Directory -Path $ddsCacheDir -Force | Out-Null

# 구버전(v1: 감마/색감 보정 전) 캐시 폴더가 남아 있으면 자동 정리
foreach ($oldCacheDir in @(Get-ChildItem -LiteralPath $appCacheRoot -Filter "hd_ui_cache_v1_*" -Directory -ErrorAction SilentlyContinue)) {
    Remove-Item -LiteralPath $oldCacheDir.FullName -Recurse -Force -ErrorAction SilentlyContinue
}

$uncachedItems = New-Object System.Collections.Generic.List[object]
$finalDdsMap = @{}
$scaleMap = @{}

foreach ($item in $targetDdsList) {
    $cacheFile = Join-Path $ddsCacheDir ($item.Sha256 + "_x4_dxt5.dds")
    if ((-not $ForceRebuild.IsPresent) -and (Test-Path -LiteralPath $cacheFile -PathType Leaf)) {
        $cachedBytes = [System.IO.File]::ReadAllBytes($cacheFile)
        $cDims = Get-DdsHeaderDimensions -Bytes $cachedBytes
        if ($null -ne $cDims -and $cDims.Width -eq ($item.Width * 4) -and $cDims.Height -eq ($item.Height * 4)) {
            $finalDdsMap[$item.Norm] = @{ RelPath = $item.RelPath; Bytes = $cachedBytes }
            $scaleMap[$item.Norm] = 4
            continue
        }
    }
    $uncachedItems.Add($item)
}

Write-Host "[캐시] 재사용: $($finalDdsMap.Count)개 / 신규 4배 업스케일 필요: $($uncachedItems.Count)개" -ForegroundColor Cyan

# 5. 미캐시 텍스처 업스케일 파이프라인: DDS -> PNG(1:1 sRGB) -> 무압축 윤곽 복원 + Alpha Bleed -> Real-ESRGAN -> 알파 병합 + 원본 색감 고정 -> DXT5(--ignore-srgb)
if ($uncachedItems.Count -gt 0) {
    $prevProgress = $ProgressPreference
    $workRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("zt2_hdui_" + [Guid]::NewGuid().ToString("N"))

    try {
        $ProgressPreference = "SilentlyContinue"
        $texconvExe = Ensure-TexConvTool -ToolsRoot $toolsRoot
        $realesrgan = $null
        try {
            $realesrgan = Ensure-RealEsrganTool -ToolsRoot $toolsRoot
        }
        catch {
            Write-Host "[경고] Real-ESRGAN 다운로드에 실패해 내장 고품질 Bicubic 4배 보간으로 대체합니다: $($_.Exception.Message)" -ForegroundColor Yellow
        }

        $workInDds = Join-Path $workRoot "in_dds"
        $workInPng = Join-Path $workRoot "in_png"
        $workOutPng = Join-Path $workRoot "out_png"
        $workOutDds = Join-Path $workRoot "out_dds"
        $workProbe = Join-Path $workRoot "probe"
        foreach ($d in @($workInDds, $workInPng, $workOutPng, $workOutDds, $workProbe)) {
            New-Item -ItemType Directory -Path $d -Force | Out-Null
        }

        $idMap = @{}
        $idx = 0
        foreach ($item in $uncachedItems) {
            $idx++
            $id = ("t{0:D4}" -f $idx)
            $inDdsFile = Join-Path $workInDds ($id + ".dds")
            [System.IO.File]::WriteAllBytes($inDdsFile, $item.Bytes)
            if ($null -ne $item.LosslessBaseBytes) {
                $baseDdsFile = Join-Path $workInDds ($id + "_base.dds")
                [System.IO.File]::WriteAllBytes($baseDdsFile, $item.LosslessBaseBytes)
            }
            $idMap[$id] = $item
        }

        Write-Host "[진행] 1/4 원본 DDS -> 32비트 sRGB PNG(1:1 무변환) 디코딩 중 ($($uncachedItems.Count)개)..." -ForegroundColor Cyan
        $decRes = Invoke-NativeTool -FilePath $texconvExe -WorkingDirectory $workInDds -Arguments @(
            "-ft", "png", "-f", "R8G8B8A8_UNORM_SRGB", "-srgbi", "-l", "-y", "-nologo",
            "-o", "..\in_png", "*.dds"
        )

        $decodedPngs = @{}
        foreach ($pngFile in @(Get-ChildItem -LiteralPath $workInPng -Filter "*.png" -File -ErrorAction SilentlyContinue)) {
            $stem = [System.IO.Path]::GetFileNameWithoutExtension($pngFile.Name).ToLowerInvariant()
            if ($idMap.ContainsKey($stem)) {
                $decodedPngs[$stem] = $pngFile.FullName
            }
        }

        if ($decodedPngs.Count -eq 0) {
            throw "texconv.exe PNG 디코딩 결과가 비어 있습니다(종료 코드: $($decRes.ExitCode)): $($decRes.StdErr)"
        }

        Write-Host "[진행] 2/4 무압축 32비트 윤곽 복원·투명 경계 보정(16px Alpha Bleed) 및 AI 알파 마스크 분리 중..." -ForegroundColor Cyan
        $origLumMap = @{}
        $alphaMaskIds = New-Object 'System.Collections.Generic.HashSet[string]'
        $restoredLosslessCount = 0
        $probePngPath = $null
        foreach ($kv in $decodedPngs.GetEnumerator()) {
            try {
                $basePngPath = Join-Path $workInPng ($kv.Key + "_base.png")
                if (Test-Path -LiteralPath $basePngPath -PathType Leaf) {
                    try {
                        if ([ZT2HdUiImageHelper]::RestoreLosslessStructure($kv.Value, $basePngPath)) {
                            $restoredLosslessCount++
                        }
                    }
                    finally {
                        Remove-Item -LiteralPath $basePngPath -Force -ErrorAction SilentlyContinue
                    }
                }

                $alphaMaskPath = Join-Path $workInPng ($kv.Key + "__alpha.png")
                $wroteAlpha = [ZT2HdUiImageHelper]::BleedTransparentRgb($kv.Value, 16, $alphaMaskPath)
                if ($wroteAlpha) {
                    $alphaMaskIds.Add($kv.Key) | Out-Null
                }
                $lum = [ZT2HdUiImageHelper]::MeasureVisibleLuminance($kv.Value)
                $origLumMap[$kv.Key] = $lum
                if ($null -eq $probePngPath -and $lum -gt 20.0) {
                    $itemMeta = $idMap[$kv.Key]
                    if ($null -ne $itemMeta -and $itemMeta.Width -le 256 -and $itemMeta.Height -le 256) {
                        $probePngPath = $kv.Value
                    }
                }
            }
            catch {
                Write-Host "[참고] $($kv.Key) 전처리 건너뜀: $($_.Exception.Message)" -ForegroundColor Gray
            }
        }
        foreach ($leftoverBase in @(Get-ChildItem -LiteralPath $workInPng -Filter "*_base.png" -File -ErrorAction SilentlyContinue)) {
            Remove-Item -LiteralPath $leftoverBase.FullName -Force -ErrorAction SilentlyContinue
        }
        if ($restoredLosslessCount -gt 0) {
            Write-Host "[확인] 본편 무압축 32비트 윤곽·8비트 알파 복원 적용(DXT3 계단현상 제거): ${restoredLosslessCount}개" -ForegroundColor Green
        }
        if ($null -eq $probePngPath) {
            $probePngPath = ($decodedPngs.Values | Select-Object -First 1)
        }

        Write-Host "[진행] 3/4 4배 AI 업스케일 실행 중 (모델: $Model, RGB $($decodedPngs.Count)개 + 알파 마스크 $($alphaMaskIds.Count)개)..." -ForegroundColor Cyan
        $gpuUsed = $null
        if ($null -ne $realesrgan -and -not [string]::IsNullOrEmpty($probePngPath)) {
            $gpuUsed = Select-WorkingRealEsrganGpu `
                -ExePath $realesrgan.ExePath `
                -ModelsDir $realesrgan.ModelsDir `
                -ModelName $Model `
                -WorkRoot $workRoot `
                -ProbeInPng $probePngPath `
                -ProbeOutDir $workProbe

            if ($null -ne $gpuUsed) {
                $rsArgs = @(
                    "-i", "in_png", "-o", "out_png",
                    "-m", $realesrgan.ModelsDir, "-n", $Model,
                    "-s", "4", "-f", "png", "-j", "1:2:2"
                )
                if ($gpuUsed -ne "auto") {
                    $rsArgs += @("-g", $gpuUsed)
                }
                $rsRes = Invoke-NativeTool -FilePath $realesrgan.ExePath -WorkingDirectory $workRoot -Arguments $rsArgs
                if ($rsRes.ExitCode -ne 0) {
                    Write-Host "[참고] Real-ESRGAN 배치 종료 코드 $($rsRes.ExitCode) - 누락/오류 항목은 폴백으로 보완합니다." -ForegroundColor Yellow
                }
            }
            else {
                Write-Host "[경고] 사용 가능한 Vulkan GPU 검증에 실패해 고품질 Bicubic 4배 보간으로 진행합니다." -ForegroundColor Yellow
            }
        }

        # 출력 PNG 전수 검증 (정확히 4배 크기 + 검은 화면 가드 + AI 알파 병합 + 원본 색감 100% 복원) 및 실패 건 폴백 처리
        $validOutPngCount = 0
        $aiSuccessCount = 0
        $aiAlphaMergedCount = 0
        $colorLockedCount = 0
        $fallbackCount = 0

        foreach ($kv in $decodedPngs.GetEnumerator()) {
            $id = $kv.Key
            $inPng = $kv.Value
            $item = $idMap[$id]
            if ($null -eq $item) { continue }

            $outPng = Join-Path $workOutPng ($id + ".png")
            $outAlphaPng = Join-Path $workOutPng ($id + "__alpha.png")
            $isOk = $false
            $aiUsed = $false

            if (Test-Path -LiteralPath $outPng -PathType Leaf) {
                try {
                    $dims = [ZT2HdUiImageHelper]::GetPngDimensions($outPng)
                    $outLum = [ZT2HdUiImageHelper]::MeasureVisibleLuminance($outPng)
                    $origLum = if ($origLumMap.ContainsKey($id)) { [double]$origLumMap[$id] } else { 0.0 }
                    if ($dims[0] -eq ($item.Width * 4) -and $dims[1] -eq ($item.Height * 4)) {
                        if ($origLum -lt 10.0 -or $outLum -ge 1.5) {
                            $isOk = $true
                            $aiUsed = $true
                            $aiSuccessCount++
                        }
                    }
                }
                catch {
                    $isOk = $false
                }
            }

            if ($aiUsed -and $alphaMaskIds.Contains($id) -and (Test-Path -LiteralPath $outAlphaPng -PathType Leaf)) {
                try {
                    $aDims = [ZT2HdUiImageHelper]::GetPngDimensions($outAlphaPng)
                    $aLum = [ZT2HdUiImageHelper]::MeasureVisibleLuminance($outAlphaPng)
                    if ($aDims[0] -eq ($item.Width * 4) -and $aDims[1] -eq ($item.Height * 4) -and $aLum -ge 1.0) {
                        if ([ZT2HdUiImageHelper]::MergeUpscaledAlpha($outPng, $outAlphaPng)) {
                            $aiAlphaMergedCount++
                        }
                    }
                }
                catch {
                    # 알파 병합 실패 시 Real-ESRGAN 기본 Bicubic 알파를 그대로 유지
                }
            }

            if ($aiUsed) {
                try {
                    if ([ZT2HdUiImageHelper]::PreserveOriginalColorTone($inPng, $outPng)) {
                        $colorLockedCount++
                    }
                }
                catch {
                    # 색감 보정 실패 시에도 업스케일 결과 자체는 유지
                }
            }

            if (Test-Path -LiteralPath $outAlphaPng -PathType Leaf) {
                Remove-Item -LiteralPath $outAlphaPng -Force -ErrorAction SilentlyContinue
            }

            if (-not $isOk) {
                try {
                    [ZT2HdUiImageHelper]::UpscaleBicubicFallback($inPng, $outPng, 4)
                    $fallbackCount++
                    $isOk = $true
                }
                catch {
                    $isOk = $false
                    if (Test-Path -LiteralPath $outPng -PathType Leaf) {
                        Remove-Item -LiteralPath $outPng -Force -ErrorAction SilentlyContinue
                    }
                }
            }

            if ($isOk) {
                $validOutPngCount++
            }
        }

        # 잔여 알파 마스크 임시 파일 정리 (texconv *.png 대상에서 확실히 제외)
        foreach ($extraAlpha in @(Get-ChildItem -LiteralPath $workOutPng -Filter "*__alpha.png" -File -ErrorAction SilentlyContinue)) {
            Remove-Item -LiteralPath $extraAlpha.FullName -Force -ErrorAction SilentlyContinue
        }

        Write-Host "[확인] 업스케일 완료 (Real-ESRGAN AI: $aiSuccessCount개, 원본 색감 고정: $colorLockedCount개, AI 알파 실루엣: $aiAlphaMergedCount개, Bicubic 폴백: $fallbackCount개)" -ForegroundColor Green

        if ($validOutPngCount -gt 0) {
            Write-Host "[진행] 4/4 레거시 DX9 DXT5 DDS(감마 무변환 --ignore-srgb, 밉맵 포함) 인코딩 중 ($validOutPngCount개)..." -ForegroundColor Cyan
            $encRes = Invoke-NativeTool -FilePath $texconvExe -WorkingDirectory $workOutPng -Arguments @(
                "-ft", "dds", "-dx9", "-f", "DXT5", "--ignore-srgb", "-m", "0", "-sepalpha", "-l", "-y", "-nologo",
                "-o", "..\out_dds", "*.png"
            )

            foreach ($ddsFile in @(Get-ChildItem -LiteralPath $workOutDds -Filter "*.dds" -File -ErrorAction SilentlyContinue)) {
                $stem = [System.IO.Path]::GetFileNameWithoutExtension($ddsFile.Name).ToLowerInvariant()
                if (-not $idMap.ContainsKey($stem)) { continue }
                $item = $idMap[$stem]
                $outBytes = [System.IO.File]::ReadAllBytes($ddsFile.FullName)
                $oDims = Get-DdsHeaderDimensions -Bytes $outBytes
                if ($null -ne $oDims -and $oDims.Width -eq ($item.Width * 4) -and $oDims.Height -eq ($item.Height * 4)) {
                    $cacheDest = Join-Path $ddsCacheDir ($item.Sha256 + "_x4_dxt5.dds")
                    [System.IO.File]::WriteAllBytes($cacheDest, $outBytes)
                    $finalDdsMap[$item.Norm] = @{ RelPath = $item.RelPath; Bytes = $outBytes }
                    $scaleMap[$item.Norm] = 4
                }
            }
        }
    }
    finally {
        $ProgressPreference = $prevProgress
        if (Test-Path -LiteralPath $workRoot -PathType Container) {
            Remove-Item -LiteralPath $workRoot -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

if ($finalDdsMap.Count -eq 0) {
    throw "최종 생성된 HD UI DDS 텍스처가 없습니다."
}

# 6. 매칭되는 모든 활성 UI XML의 <BFRect> 좌표를 4배로 자동 동기화
Write-Host "[진행] 활성 UI XML의 <BFRect> 픽셀 좌표를 4배로 동기화하는 중..." -ForegroundColor Cyan
$updatedXmlMap = @{}
foreach ($kv in $xmlBytesCache.GetEnumerator()) {
    try {
        $scaledXml = Update-UiXmlBFRects -XmlBytes $kv.Value -ScaleMap $scaleMap
        if ($null -ne $scaledXml) {
            $updatedXmlMap[$kv.Key] = @{
                RelPath = $activeUiXmls[$kv.Key].RelPath
                Bytes = $scaledXml
            }
        }
    }
    catch {
        Write-Host "[참고] $($kv.Key) BFRect 파싱 건너뜀: $($_.Exception.Message)" -ForegroundColor Gray
    }
}

Write-Host "[확인] <BFRect> 자동 보정된 UI XML: $($updatedXmlMap.Count)개" -ForegroundColor White

# 7. ZZZZZZZZ_LocalHD_UI.z2f 원자적 생성
$tmpZ2fPath = $outputZ2fPath + ".tmp"
if (Test-Path -LiteralPath $tmpZ2fPath -PathType Leaf) {
    Remove-Item -LiteralPath $tmpZ2fPath -Force -ErrorAction SilentlyContinue
}

try {
    $outStream = [System.IO.File]::Open($tmpZ2fPath, [System.IO.FileMode]::Create)
    try {
        $outZip = New-Object System.IO.Compression.ZipArchive($outStream, [System.IO.Compression.ZipArchiveMode]::Create, $false)
        try {
            foreach ($key in ($finalDdsMap.Keys | Sort-Object)) {
                $entryInfo = $finalDdsMap[$key]
                $zipEntry = $outZip.CreateEntry($entryInfo.RelPath, [System.IO.Compression.CompressionLevel]::Fastest)
                $es = $zipEntry.Open()
                try {
                    $es.Write($entryInfo.Bytes, 0, $entryInfo.Bytes.Length)
                }
                finally {
                    $es.Dispose()
                }
            }
            foreach ($key in ($updatedXmlMap.Keys | Sort-Object)) {
                $entryInfo = $updatedXmlMap[$key]
                $zipEntry = $outZip.CreateEntry($entryInfo.RelPath, [System.IO.Compression.CompressionLevel]::Optimal)
                $es = $zipEntry.Open()
                try {
                    $es.Write($entryInfo.Bytes, 0, $entryInfo.Bytes.Length)
                }
                finally {
                    $es.Dispose()
                }
            }
        }
        finally {
            $outZip.Dispose()
        }
    }
    finally {
        $outStream.Dispose()
    }

    Clear-ReadOnlyAttribute -FilePath $outputZ2fPath
    Move-Item -LiteralPath $tmpZ2fPath -Destination $outputZ2fPath -Force
    $finalSizeMb = [math]::Round((Get-Item -LiteralPath $outputZ2fPath).Length / 1MB, 1)
    Write-Host "[완료] $outputZ2fName 생성 완료 (HD DDS $($finalDdsMap.Count)개 + 보정 XML $($updatedXmlMap.Count)개, ${finalSizeMb} MB)" -ForegroundColor Green
    Write-Host "       원상 복구가 필요하면 -Clean 또는 ZT2-ModernPC-Optimizer.ps1 -Restore 를 실행하세요." -ForegroundColor Gray
}
finally {
    if (Test-Path -LiteralPath $tmpZ2fPath -PathType Leaf) {
        Remove-Item -LiteralPath $tmpZ2fPath -Force -ErrorAction SilentlyContinue
    }
}
exit 0
