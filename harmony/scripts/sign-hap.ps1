# 构建 + 签名 HAP（一条命令出包）
#
# 用法（在 melune-harmony 目录下）：
#   .\scripts\sign-hap.ps1              # 用已有的 unsigned hap 签名
#   .\scripts\sign-hap.ps1 -Build       # 先编译再签名
#
# 产物：
#   out\melune-<version>-signed.hap     已签名，可直接 hdc install
#   out\melune-<version>-unsigned.hap   未签名原始包
#
# 签名材料来自 SDK 自带的 OpenHarmony 测试证书链：
#   <DevEco>\sdk\default\openharmony\toolchains\lib\OpenHarmony.p12       （密码 123456）
#   <DevEco>\sdk\default\openharmony\toolchains\lib\OpenHarmonyProfileRelease.pem
#   <DevEco>\sdk\default\openharmony\toolchains\lib\UnsgnedReleasedProfileTemplate.json
#
# 注意：这是 OpenHarmony 测试签名，能被 OpenHarmony 设备/模拟器信任；
#      装到华为商用鸿蒙手机需要 AGC 签发的调试证书（见 README 第 5 节）。

param(
    [string]$DevEco = 'D:\Program Files\Huawei\DevEco Studio',
    [string]$Project = (Split-Path -Parent $PSScriptRoot),
    [switch]$Build
)

$ErrorActionPreference = 'Continue'

$java    = Join-Path $DevEco 'jbr\bin\java.exe'
$keytool = Join-Path $DevEco 'jbr\bin\keytool.exe'
$lib     = Join-Path $DevEco 'sdk\default\openharmony\toolchains\lib'
$tool    = Join-Path $lib 'hap-sign-tool.jar'
$ohP12   = Join-Path $lib 'OpenHarmony.p12'
$ohPwd   = '123456'
$template = Join-Path $lib 'UnsgnedReleasedProfileTemplate.json'
$profPem  = Join-Path $lib 'OpenHarmonyProfileRelease.pem'

foreach ($p in @($java, $tool, $ohP12, $template, $profPem)) {
    if (-not (Test-Path -LiteralPath $p)) { throw "缺少文件: $p" }
}

$sigDir = Join-Path $Project 'signature'
$outDir = Join-Path $Project 'out'
New-Item -ItemType Directory -Path $sigDir -Force | Out-Null
New-Item -ItemType Directory -Path $outDir -Force | Out-Null

# ---------- 0. 可选：先编译 ----------
if ($Build) {
    Write-Host '[0/5] 编译 HAP' -ForegroundColor Cyan
    $env:DEVECO_SDK_HOME = Join-Path $DevEco 'sdk'
    $env:PATH = "$(Join-Path $DevEco 'tools\node');$(Join-Path $DevEco 'tools\ohpm\bin');$env:PATH"
    Push-Location $Project
    try {
        & (Join-Path $DevEco 'tools\node\node.exe') (Join-Path $DevEco 'tools\hvigor\bin\hvigorw.js') `
            assembleHap --mode module -p product=default -p module=entry@default --no-daemon
        if ($LASTEXITCODE -ne 0) { throw 'hvigor 编译失败' }
    } finally { Pop-Location }
}

$unsigned = Join-Path $Project 'entry\build\default\outputs\default\entry-default-unsigned.hap'
if (-not (Test-Path -LiteralPath $unsigned)) { throw "找不到待签名包: $unsigned（先加 -Build 或手动构建）" }

# ---------- 1. 读取包信息 ----------
$appJson = Get-Content (Join-Path $Project 'AppScope\app.json5') -Raw
$bundleName  = ([regex]::Match($appJson, '"bundleName"\s*:\s*"([^"]+)"')).Groups[1].Value
$versionName = ([regex]::Match($appJson, '"versionName"\s*:\s*"([^"]+)"')).Groups[1].Value
$versionCode = [int]([regex]::Match($appJson, '"versionCode"\s*:\s*(\d+)')).Groups[1].Value
if (-not $bundleName) { throw '无法解析 bundleName' }
Write-Host "bundleName=$bundleName  version=$versionName($versionCode)" -ForegroundColor DarkGray

# ---------- 2. 生成 profile ----------
Write-Host '[1/5] 生成 Provision Profile' -ForegroundColor Cyan
$tpl = Get-Content $template -Raw | ConvertFrom-Json
$leafPem = $tpl.'bundle-info'.'distribution-certificate'
Set-Content -LiteralPath (Join-Path $sigDir 'app-release.cer') -Value $leafPem -NoNewline -Encoding ascii

$now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
$tpl.'bundle-info'.'bundle-name' = $bundleName
$tpl.'validity'.'not-before' = $now - 86400
$tpl.'validity'.'not-after'  = $now + 315360000
$tpl.'version-name' = $versionName
$tpl.'version-code' = $versionCode
$tpl.'uuid' = [guid]::NewGuid().ToString()

$profileJson = Join-Path $sigDir 'melune-profile.json'
[System.IO.File]::WriteAllText($profileJson, ($tpl | ConvertTo-Json -Depth 8), (New-Object System.Text.UTF8Encoding($false)))

# ---------- 3. 拼证书链并签 profile ----------
Write-Host '[2/5] 签 profile' -ForegroundColor Cyan
$rootPem = Join-Path $sigDir 'root-ca.cer'
$subPem  = Join-Path $sigDir 'sub-ca.cer'
& $keytool -exportcert -rfc -alias 'openharmony application root ca' -keystore $ohP12 -storetype PKCS12 -storepass $ohPwd -file $rootPem 2>&1 | Out-Null
& $keytool -exportcert -rfc -alias 'openharmony application ca' -keystore $ohP12 -storetype PKCS12 -storepass $ohPwd -file $subPem 2>&1 | Out-Null

$chainFile = Join-Path $sigDir 'app-release-chain.cer'
$chainText = "$($leafPem.Trim())`n$((Get-Content $subPem -Raw).Trim())`n$((Get-Content $rootPem -Raw).Trim())`n"
[System.IO.File]::WriteAllText($chainFile, $chainText, (New-Object System.Text.UTF8Encoding($false)))

$p7b = Join-Path $sigDir 'melune.p7b'
if (Test-Path -LiteralPath $p7b) { Remove-Item -LiteralPath $p7b -Force }
& $java -jar $tool sign-profile -mode localSign `
    -keyAlias 'openharmony application profile release' -keyPwd $ohPwd `
    -profileCertFile $profPem -inFile $profileJson -signAlg SHA256withECDSA `
    -keystoreFile $ohP12 -keystorePwd $ohPwd -outFile $p7b 2>&1 | Select-Object -Last 1
if (-not (Test-Path -LiteralPath $p7b)) { throw '签 profile 失败' }

# ---------- 4. 签 HAP ----------
Write-Host '[3/5] 签 HAP' -ForegroundColor Cyan
$signed = Join-Path $outDir "melune-$versionName-signed.hap"
if (Test-Path -LiteralPath $signed) { Remove-Item -LiteralPath $signed -Force }
& $java -jar $tool sign-app -mode localSign `
    -keyAlias 'openharmony application release' -keyPwd $ohPwd `
    -appCertFile $chainFile -profileFile $p7b -inFile $unsigned -signAlg SHA256withECDSA `
    -keystoreFile $ohP12 -keystorePwd $ohPwd -outFile $signed 2>&1 | Select-Object -Last 1
if (-not (Test-Path -LiteralPath $signed)) { throw '签 HAP 失败' }

Copy-Item -LiteralPath $unsigned -Destination (Join-Path $outDir "melune-$versionName-unsigned.hap") -Force

# ---------- 5. 校验 ----------
Write-Host '[4/5] 校验签名' -ForegroundColor Cyan
$verifyLog = & $java -jar $tool verify-app -inFile $signed `
    -outCertChain (Join-Path $sigDir 'verify-chain.cer') `
    -outProfile (Join-Path $sigDir 'verify-profile.p7b') 2>&1
if ($verifyLog -match 'Verify success') {
    Write-Host '[5/5] 校验通过 ✓' -ForegroundColor Green
} else {
    $verifyLog | Select-Object -Last 6
    throw '签名校验未通过'
}

Write-Host ""
Write-Host ("{0,-34} {1,7} KB" -f (Split-Path -Leaf $signed), [math]::Round((Get-Item $signed).Length / 1KB)) -ForegroundColor Green
Write-Host "安装：hdc install `"$signed`"" -ForegroundColor Green
