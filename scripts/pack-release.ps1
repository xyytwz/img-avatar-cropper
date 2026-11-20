# img-avatar-cropper marketplace packaging (marketplace ID adaptation)
# Marketplace plugin ID is locked to image-cropper-cch. Package layout follows
# uni_modules convention: component dir = component file = id.
# Local source (img-cropper naming) stays untouched; conversion happens only
# in the unpackage\pack-stage staging area.
# Output: release/img-avatar-cropper-v<version>.zip (plugin, zip root = package.json + components/)
#         release/img-avatar-cropper-demo-v<version>.zip (demo project, market naming)
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File scripts\pack-release.ps1
# NOTE: keep this file ASCII-only (Windows PowerShell 5.1 parses BOM-less UTF-8 as ANSI).
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$id = 'image-cropper-cch'
$release = Join-Path $root 'release'
$stage = Join-Path $root 'unpackage\pack-stage'

# version is read from the plugin package.json (single source of truth)
$pkgRaw = [System.IO.File]::ReadAllText((Join-Path $root 'img-cropper\package.json'))
$ver = [regex]::Match($pkgRaw, '"version":\s*"([^"]+)"').Groups[1].Value
if (-not $ver) { throw 'version not found in img-cropper/package.json' }
Write-Output ('packaging version ' + $ver)

New-Item -ItemType Directory -Force -Path $release | Out-Null
if (Test-Path $stage) {
    # remove junctions first (PS 5.1 Remove-Item -Recurse would follow them)
    Get-ChildItem $stage -Recurse -Force -Directory | Where-Object { $_.LinkType } | ForEach-Object { [System.IO.Directory]::Delete($_.FullName) }
    try {
        Remove-Item $stage -Recurse -Force -ErrorAction Stop
    } catch {
        # stale dir locked by another process cwd: fall back to a fresh staging dir
        $stage = Join-Path $root ('unpackage\pack-stage-' + (Get-Date -Format 'yyyyMMddHHmmss'))
        Write-Output ('staging locked, using ' + $stage)
    }
}

function Replace-FileText($path, $pairs) {
    $t = [System.IO.File]::ReadAllText($path)
    foreach ($k in $pairs.Keys) { $t = $t.Replace($k, $pairs[$k]) }
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($path, $t, $utf8NoBom)
}

# zip with FORWARD-SLASH entry names (PS 5.1 Compress-Archive writes backslashes,
# which Linux-side marketplace validators do not recognize as directories)
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
function New-ZipFromDir($srcDir, $zipPath) {
    if (Test-Path $zipPath) { Remove-Item $zipPath -Force }
    $fs = [System.IO.File]::Open($zipPath, [System.IO.FileMode]::Create)
    $zip = New-Object System.IO.Compression.ZipArchive($fs, [System.IO.Compression.ZipArchiveMode]::Create)
    $base = (Resolve-Path $srcDir).Path.TrimEnd('\')
    Get-ChildItem $srcDir -Recurse -File | ForEach-Object {
        $rel = $_.FullName.Substring($base.Length + 1).Replace('\', '/')
        [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $_.FullName, $rel, [System.IO.Compression.CompressionLevel]::Optimal) | Out-Null
    }
    $zip.Dispose(); $fs.Dispose()
}

# -- 1. plugin staging: img-cropper publish dir -> image-cropper-cch --
$pdir = Join-Path $stage "plugin\$id"
Copy-Item (Join-Path $root 'img-cropper') $pdir -Recurse
Rename-Item (Join-Path $pdir 'components\img-cropper') $id
Rename-Item (Join-Path $pdir "components\$id\img-cropper.vue") "$id.vue"
Replace-FileText (Join-Path $pdir 'package.json') @{
    '"name": "avatar-cropper"' = ('"name": "' + $id + '"')
    '"id": "img-avatar-cropper"' = ('"id": "' + $id + '"')
    '"main": "components/img-cropper/img-cropper.vue"' = ('"main": "components/' + $id + '/' + $id + '.vue"')
}
Replace-FileText (Join-Path $pdir 'pages\demo\demo.vue') @{
    '<img-cropper' = ('<' + $id); '</img-cropper>' = ('</' + $id + '>')
}
Replace-FileText (Join-Path $pdir 'readme.md') @{ 'img-cropper' = $id }
$pluginZip = Join-Path $release ('img-avatar-cropper-v' + $ver + '.zip')
# marketplace web upload requires plugin CONTENTS at zip root (no wrapper folder)
New-ZipFromDir $pdir $pluginZip
Write-Output ('PLUGIN ZIP: ' + $pluginZip)

# -- 2. demo staging: exclude build/deps/IDE cache/publish source; rename uni_modules --
$ddir = Join-Path $stage 'demo'
robocopy $root $ddir /E /XD node_modules unpackage .qoder dist release .git .hbuilderx scripts (Join-Path $root 'img-cropper') /XF package-lock.json /NFL /NDL /NJH /NJS | Out-Null
# safety: drop any local build output / deps junction inside staging before zipping
foreach ($junk in @('dist', 'node_modules', 'unpackage')) {
    $jp = Join-Path $ddir $junk
    if (Test-Path $jp) {
        $item = Get-Item $jp -Force
        if ($item.LinkType) { [System.IO.Directory]::Delete($jp) } else { Remove-Item $jp -Recurse -Force }
    }
}
Rename-Item (Join-Path $ddir 'uni_modules\img-cropper') $id
Rename-Item (Join-Path $ddir "uni_modules\$id\components\img-cropper") $id
Rename-Item (Join-Path $ddir "uni_modules\$id\components\$id\img-cropper.vue") "$id.vue"
Replace-FileText (Join-Path $ddir 'pages\index\index.vue') @{
    '<img-cropper' = ('<' + $id); '</img-cropper>' = ('</' + $id + '>')
}
$demoZip = Join-Path $release ('img-avatar-cropper-demo-v' + $ver + '.zip')
New-ZipFromDir $ddir $demoZip
Write-Output ('DEMO ZIP: ' + $demoZip)

# -- 3. entry list + content verification --
function Read-ZipEntry($zipPath, $entryName) {
    $z = [System.IO.Compression.ZipFile]::OpenRead($zipPath)
    $e = $z.Entries | Where-Object { $_.FullName -eq $entryName }
    if (-not $e) { $z.Dispose(); return $null }
    $r = New-Object System.IO.StreamReader($e.Open()); $c = $r.ReadToEnd(); $r.Close(); $z.Dispose()
    return $c
}
foreach ($z in @($pluginZip, $demoZip)) {
    $zip = [System.IO.Compression.ZipFile]::OpenRead($z)
    Write-Output ('== ' + (Split-Path $z -Leaf) + ' (' + [Math]::Round((Get-Item $z).Length/1KB,1) + ' KB, ' + $zip.Entries.Count + ' entries)')
    $zip.Entries | ForEach-Object { $_.FullName } | Sort-Object | ForEach-Object { Write-Output ('   ' + $_) }
    $zip.Dispose()
}
$ppkg = Read-ZipEntry $pluginZip 'package.json'
$pvue = Read-ZipEntry $pluginZip ('components/' + $id + '/' + $id + '.vue')
$pdemo = Read-ZipEntry $pluginZip 'pages/demo/demo.vue'
$pmd = Read-ZipEntry $pluginZip 'readme.md'
$dvue = Read-ZipEntry $demoZip ('uni_modules/' + $id + '/components/' + $id + '/' + $id + '.vue')
$dpage = Read-ZipEntry $demoZip 'pages/index/index.vue'
$idOk = $ppkg.Contains('"id": "' + $id + '"')
$mainOk = $ppkg.Contains('components/' + $id + '/' + $id + '.vue')
$fixOk = $pvue.Contains('normalizeLargeImage')
$isoOk = $pvue.Contains('#ifdef APP-PLUS')
$tagOk = $pdemo.Contains('<' + $id)
$mdOk = $pmd.Contains($id) -and (-not $pmd.Contains('img-cropper'))
Write-Output ('plugin: idOk=' + $idOk + ' mainOk=' + $mainOk + ' fixOk=' + $fixOk + ' isoOk=' + $isoOk + ' demoTagOk=' + $tagOk + ' readmeConverted=' + $mdOk)
$dFixOk = $dvue.Contains('normalizeLargeImage')
$dIsoOk = $dvue.Contains('#ifdef APP-PLUS')
$dTagOk = $dpage.Contains('<' + $id)
$dNoOld = -not $dpage.Contains('<img-cropper')
Write-Output ('demo: fixOk=' + $dFixOk + ' isoOk=' + $dIsoOk + ' pageTagOk=' + $dTagOk + ' noOldTag=' + $dNoOld)
if (-not ($idOk -and $mainOk -and $fixOk -and $isoOk -and $tagOk -and $mdOk -and $dFixOk -and $dIsoOk -and $dTagOk -and $dNoOld)) {
    throw 'package verification FAILED'
}
Write-Output 'ALL CHECKS PASSED'