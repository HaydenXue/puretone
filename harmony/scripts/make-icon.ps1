# MELUNE 应用图标生成：分层图标（前景透明 / 背景满版不透明，1024x1024）
# 规范依据：图标资源必须分层、1024*1024、正方形、PNG、背景不允许含透明像素、不自带圆角。
param(
  [string]$Foreground = "$env:TEMP\hos-icon\fg2.png",
  [string]$Root = 'C:\Users\nx572\Doubao\chats\2026-12-25\new-chat-1\melune-harmony'
)

Add-Type -AssemblyName System.Drawing
$ErrorActionPreference = 'Stop'

function New-Background([int]$size) {
  $bmp = New-Object System.Drawing.Bitmap($size, $size, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  $g.SmoothingMode = 'AntiAlias'
  $g.InterpolationMode = 'HighQualityBicubic'
  $rect = New-Object System.Drawing.Rectangle(0, 0, $size, $size)

  # 底色：深靛蓝到紫罗兰的对角渐变
  $base = New-Object System.Drawing.Drawing2D.LinearGradientBrush(
    $rect,
    [System.Drawing.Color]::FromArgb(255, 16, 22, 62),
    [System.Drawing.Color]::FromArgb(255, 44, 31, 102),
    55.0)
  $g.FillRectangle($base, $rect)
  $base.Dispose()

  # 主光晕：中心偏上的冷白蓝径向光
  $cx = $size * 0.50; $cy = $size * 0.44; $cr = $size * 0.54
  $path = New-Object System.Drawing.Drawing2D.GraphicsPath
  $path.AddEllipse($cx - $cr, $cy - $cr, $cr * 2, $cr * 2)
  $pbr = New-Object System.Drawing.Drawing2D.PathGradientBrush($path)
  $pbr.CenterPoint = New-Object System.Drawing.PointF($cx, $cy)
  $pbr.CenterColor = [System.Drawing.Color]::FromArgb(210, 196, 210, 255)
  $pbr.SurroundColors = @([System.Drawing.Color]::FromArgb(0, 196, 210, 255))
  $g.FillPath($pbr, $path)
  $pbr.Dispose(); $path.Dispose()

  # 副光晕：右下青绿反光，制造材质折光
  $cx2 = $size * 0.84; $cy2 = $size * 0.88; $cr2 = $size * 0.34
  $path2 = New-Object System.Drawing.Drawing2D.GraphicsPath
  $path2.AddEllipse($cx2 - $cr2, $cy2 - $cr2, $cr2 * 2, $cr2 * 2)
  $pbr2 = New-Object System.Drawing.Drawing2D.PathGradientBrush($path2)
  $pbr2.CenterPoint = New-Object System.Drawing.PointF($cx2, $cy2)
  $pbr2.CenterColor = [System.Drawing.Color]::FromArgb(70, 92, 222, 206)
  $pbr2.SurroundColors = @([System.Drawing.Color]::FromArgb(0, 92, 222, 206))
  $g.FillPath($pbr2, $path2)
  $pbr2.Dispose(); $path2.Dispose()

  # 左侧深色压角，避免整体发灰
  $cx3 = $size * 0.06; $cy3 = $size * 0.96; $cr3 = $size * 0.55
  $path3 = New-Object System.Drawing.Drawing2D.GraphicsPath
  $path3.AddEllipse($cx3 - $cr3, $cy3 - $cr3, $cr3 * 2, $cr3 * 2)
  $pbr3 = New-Object System.Drawing.Drawing2D.PathGradientBrush($path3)
  $pbr3.CenterPoint = New-Object System.Drawing.PointF($cx3, $cy3)
  $pbr3.CenterColor = [System.Drawing.Color]::FromArgb(120, 8, 10, 30)
  $pbr3.SurroundColors = @([System.Drawing.Color]::FromArgb(0, 8, 10, 30))
  $g.FillPath($pbr3, $path3)
  $pbr3.Dispose(); $path3.Dispose()

  $g.Dispose()
  return $bmp
}

function Get-OpaqueBounds([System.Drawing.Bitmap]$bmp, [int]$threshold) {
  $minX = $bmp.Width; $minY = $bmp.Height; $maxX = -1; $maxY = -1
  for ($y = 0; $y -lt $bmp.Height; $y += 2) {
    for ($x = 0; $x -lt $bmp.Width; $x += 2) {
      if ($bmp.GetPixel($x, $y).A -gt $threshold) {
        if ($x -lt $minX) { $minX = $x }
        if ($y -lt $minY) { $minY = $y }
        if ($x -gt $maxX) { $maxX = $x }
        if ($y -gt $maxY) { $maxY = $y }
      }
    }
  }
  return New-Object System.Drawing.Rectangle($minX, $minY, ($maxX - $minX + 1), ($maxY - $minY + 1))
}

function New-Foreground([int]$size, [double]$ratio) {
  $src = [System.Drawing.Bitmap]::FromFile($Foreground)
  $bounds = Get-OpaqueBounds $src 12
  $bmp = New-Object System.Drawing.Bitmap($size, $size, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  $g.SmoothingMode = 'AntiAlias'
  $g.InterpolationMode = 'HighQualityBicubic'
  $g.PixelOffsetMode = 'HighQuality'
  $g.Clear([System.Drawing.Color]::Transparent)

  $target = $size * $ratio
  $scale = [Math]::Min($target / $bounds.Width, $target / $bounds.Height)
  $w = [int]($bounds.Width * $scale); $h = [int]($bounds.Height * $scale)
  $dst = New-Object System.Drawing.Rectangle([int](($size - $w) / 2), [int](($size - $h) / 2), $w, $h)
  $g.DrawImage($src, $dst, $bounds, [System.Drawing.GraphicsUnit]::Pixel)
  $g.Dispose(); $src.Dispose()
  return $bmp
}

function Save-Composite([System.Drawing.Bitmap]$bg, [System.Drawing.Bitmap]$fg, [string]$path, [int]$size) {
  $bmp = New-Object System.Drawing.Bitmap($size, $size, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  $g.SmoothingMode = 'AntiAlias'
  $g.InterpolationMode = 'HighQualityBicubic'
  $g.PixelOffsetMode = 'HighQuality'
  $g.DrawImage($bg, (New-Object System.Drawing.Rectangle(0, 0, $size, $size)))
  $g.DrawImage($fg, (New-Object System.Drawing.Rectangle(0, 0, $size, $size)))
  $g.Dispose()
  $dir = Split-Path $path -Parent
  if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
  $bmp.Save($path, [System.Drawing.Imaging.ImageFormat]::Png)
  $bmp.Dispose()
}

$bg1024 = New-Background 1024
$fg1024 = New-Foreground 1024 0.66
$bg216 = New-Background 216
$fg216 = New-Foreground 216 0.66

$targets = @(
  @{ dir = "$Root\AppScope\resources\base\media"; layered = $true },
  @{ dir = "$Root\entry\src\main\resources\base\media"; layered = $true }
)

foreach ($t in $targets) {
  $dir = $t.dir
  New-Item -ItemType Directory -Force -Path $dir | Out-Null
  $bg1024.Save("$dir\background.png", [System.Drawing.Imaging.ImageFormat]::Png)
  $fg1024.Save("$dir\foreground.png", [System.Drawing.Imaging.ImageFormat]::Png)
  Save-Composite $bg216 $fg216 "$dir\app_icon.png" 216
  Save-Composite $bg216 $fg216 "$dir\startIcon.png" 216
  $json = @'
{
  "layered-image": {
    "background": "$media:background",
    "foreground": "$media:foreground"
  }
}
'@
  Set-Content -LiteralPath "$dir\layered_image.json" -Value $json -Encoding utf8NoBOM
}

# 预览图（方便直接看出图标在桌面上的观感）
Save-Composite $bg216 $fg216 "$Root\docs\图标预览-216.png" 216
Save-Composite $bg1024 $fg1024 "$Root\docs\图标预览-1024.png" 1024

$bg1024.Dispose(); $fg1024.Dispose(); $bg216.Dispose(); $fg216.Dispose()

Get-ChildItem "$Root\AppScope\resources\base\media", "$Root\entry\src\main\resources\base\media" -File |
  Select-Object FullName, Length | Format-Table -AutoSize | Out-String -Width 140