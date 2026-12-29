# 一键重建 Web 产物并同步进 HAP 工程
#
# 用法（在 melune-harmony 目录下）：
#   .\scripts\build-web.ps1 -Repo "C:\path\to\puretone-2.8.7-beta.8"
#   .\scripts\build-web.ps1 -Repo "..." -SkipInstall     # 依赖已装好时跳过 npm install
#
# 做的事：
#   1. 把 harmony-web\capacitor-core-shim.ts 拷进仓库 src\harmony\
#   2. 把 harmony-web\vite.config.harmony.ts 拷到仓库根
#   3. （可选）npm install
#   4. vite build --config vite.config.harmony.ts
#   5. 清空并重灌 entry\src\main\resources\rawfile\web

param(
    [Parameter(Mandatory = $true)][string]$Repo,
    [switch]$SkipInstall
)

$ErrorActionPreference = 'Stop'

$Here = Split-Path -Parent $PSScriptRoot
$RawTarget = Join-Path $Here 'entry\src\main\resources\rawfile\web'

if (-not (Test-Path -LiteralPath $Repo)) { throw "仓库路径不存在: $Repo" }
if (-not (Test-Path -LiteralPath (Join-Path $Repo 'package.json'))) { throw "该目录不像 puretone 仓库（缺 package.json）: $Repo" }

Write-Host "[1/5] 拷贝 Bridge shim" -ForegroundColor Cyan
$harmonySrc = Join-Path $Repo 'src\harmony'
New-Item -ItemType Directory -Path $harmonySrc -Force | Out-Null
Copy-Item -LiteralPath (Join-Path $Here 'harmony-web\capacitor-core-shim.ts') -Destination $harmonySrc -Force

Write-Host "[2/5] 拷贝 vite 配置" -ForegroundColor Cyan
Copy-Item -LiteralPath (Join-Path $Here 'harmony-web\vite.config.harmony.ts') -Destination $Repo -Force

if (-not $SkipInstall) {
    $nodeModules = Join-Path $Repo 'node_modules'
    if (-not (Test-Path -LiteralPath $nodeModules)) {
        Write-Host "[3/5] npm install（首次会跑一会儿）" -ForegroundColor Cyan
        Push-Location $Repo
        try { npm install --no-audit --no-fund } finally { Pop-Location }
    } else {
        Write-Host "[3/5] node_modules 已存在，跳过安装" -ForegroundColor DarkGray
    }
} else {
    Write-Host "[3/5] 按参数跳过安装" -ForegroundColor DarkGray
}

Write-Host "[4/5] vite build" -ForegroundColor Cyan
Push-Location $Repo
try {
    & npx --no-install vite build --config vite.config.harmony.ts
    if ($LASTEXITCODE -ne 0) { throw "vite build 失败，退出码 $LASTEXITCODE" }
} finally {
    Pop-Location
}

$dist = Join-Path $Repo 'dist-harmony'
if (-not (Test-Path -LiteralPath (Join-Path $dist 'index.html'))) { throw "构建产物缺少 index.html: $dist" }

Write-Host "[5/5] 同步到 rawfile\web" -ForegroundColor Cyan
if (Test-Path -LiteralPath $RawTarget) { Remove-Item -LiteralPath $RawTarget -Recurse -Force }
New-Item -ItemType Directory -Path $RawTarget -Force | Out-Null
Copy-Item -Path (Join-Path $dist '*') -Destination $RawTarget -Recurse -Force

$files = Get-ChildItem -LiteralPath $RawTarget -Recurse -File
$mb = [math]::Round((($files | Measure-Object -Property Length -Sum).Sum / 1MB), 2)
Write-Host ""
Write-Host "完成：$($files.Count) 个文件，共 $mb MB" -ForegroundColor Green
Write-Host "下一步：DevEco Studio 打开工程 → Build > Build Hap(s)/APP(s) > Build Hap(s)" -ForegroundColor Green
