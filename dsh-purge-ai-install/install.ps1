#Requires -Version 5.1
<#
    dsh-purge offline installer for DeepSeek Harness (Windows)

    Installs a PRE-FIXED dsh-purge 1.1.71 into a dsh profile and patches the host,
    WITHOUT using the plugin's own "Apply" button (which kills the app and leaves a
    half-finished app.asar swap).

    Usage:
        powershell -ExecutionPolicy Bypass -File .\install.ps1
        powershell -ExecutionPolicy Bypass -File .\install.ps1 -DshHome "C:\Users\me\.dsh"
        powershell -ExecutionPolicy Bypass -File .\install.ps1 -StopApp      # kill Harness if running
        powershell -ExecutionPolicy Bypass -File .\install.ps1 -SkipHostPatch # plugin only, no host changes
        powershell -ExecutionPolicy Bypass -File .\install.ps1 -WithPersona   # also install prompt-inject.md

    NOTE: this script is intentionally ASCII-only. Chinese documentation lives in README.md.
#>
[CmdletBinding()]
param(
    [string]$DshHome = "",
    [string]$InstallDir = "",
    [switch]$SkipHostPatch,
    [switch]$StopApp,
    [switch]$WithPersona
)

$ErrorActionPreference = 'Stop'
$PkgName = 'dsh-purge'
$PkgVersion = '1.1.71'
$FixedTgzName = 'dsh-purge-1.1.71-fixed.tgz'

function Say([string]$msg) { Write-Host "[install] $msg" }
function Warn([string]$msg) { Write-Host "[install][warn] $msg" -ForegroundColor Yellow }
function Die([string]$msg, [int]$code = 1) {
    Write-Host "[install][FAIL] $msg" -ForegroundColor Red
    exit $code
}

# ---------------------------------------------------------------- 0. preflight
Say "dsh-purge offline installer ($PkgVersion, pre-fixed)"

$root = $PSScriptRoot
$tgz = Join-Path $root "payload\plugin\$FixedTgzName"
$hostPatch = Join-Path $root "payload\host-patch\dsh-system-prompt-index.js.patched"
$applyJs = Join-Path $root "apply-host.mjs"
$verifyJs = Join-Path $root "verify.mjs"
$persona = Join-Path $root "payload\user\prompt-inject.md"

foreach ($f in @($tgz, $applyJs, $verifyJs)) {
    if (-not (Test-Path -LiteralPath $f)) { Die "missing file: $f" }
}
if (-not (Get-Command tar.exe -ErrorAction SilentlyContinue)) {
    Die "tar.exe not found (Windows 10 1803+ required)"
}

# DSH_HOME
if (-not $DshHome) {
    if ($env:DSH_HOME) { $DshHome = $env:DSH_HOME }
    else { $DshHome = Join-Path $env:USERPROFILE '.dsh' }
}
$DshHome = [System.IO.Path]::GetFullPath($DshHome)
if (-not (Test-Path -LiteralPath $DshHome)) {
    Die "DSH_HOME not found: $DshHome  (start DeepSeek Harness once, then re-run)"
}
Say "DSH_HOME = $DshHome"

# profile dir: prefer 'desktop'
$profilesRoot = Join-Path $DshHome 'profiles'
if (-not (Test-Path -LiteralPath $profilesRoot)) { Die "no profiles dir: $profilesRoot (run Harness once)" }
$profileDir = Join-Path $profilesRoot 'desktop'
if (-not (Test-Path -LiteralPath (Join-Path $profileDir 'package.json'))) {
    $cand = Get-ChildItem -LiteralPath $profilesRoot -Directory |
        Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'package.json') } |
        Select-Object -First 1
    if (-not $cand) { Die "no usable profile under $profilesRoot" }
    $profileDir = $cand.FullName
}
Say "profile     = $profileDir"

# install dir (folder containing DeepSeek Harness.exe)
if (-not $InstallDir) {
    $hintFile = Join-Path $DshHome 'dsh-purge\desktop-install.txt'
    if (Test-Path -LiteralPath $hintFile) {
        $hint = (Get-Content -LiteralPath $hintFile -Raw).Trim()
        if ($hint -and (Test-Path -LiteralPath (Join-Path $hint 'DeepSeek Harness.exe'))) { $InstallDir = $hint }
    }
}
if (-not $InstallDir) {
    $guesses = @(
        (Join-Path $env:LOCALAPPDATA 'Programs\DeepSeek Harness'),
        (Join-Path $env:ProgramFiles 'DeepSeek Harness'),
        (Join-Path ${env:ProgramFiles(x86)} 'DeepSeek Harness')
    )
    foreach ($g in $guesses) {
        if ($g -and (Test-Path -LiteralPath (Join-Path $g 'DeepSeek Harness.exe'))) { $InstallDir = $g; break }
    }
}
if (-not $InstallDir) { Die "cannot locate DeepSeek Harness. Pass -InstallDir 'C:\path\to\folder'" }
$exe = Join-Path $InstallDir 'DeepSeek Harness.exe'
if (-not (Test-Path -LiteralPath $exe)) { Die "exe not found: $exe" }
Say "install dir = $InstallDir"

# ---- host version guard -------------------------------------------------
# payload\host-patch\dsh-system-prompt-index.js.patched is a WHOLE-FILE replacement
# built from one specific host build. Overwriting a different build corrupts that
# host. Refuse unless the version matches exactly.
$ExpectedHostVersion = '0.2.1-rc.5'
$hostVersion = ''
try { $hostVersion = (Get-Item -LiteralPath $exe).VersionInfo.FileVersion } catch { }
if (-not $hostVersion) {
    Warn "cannot read host FileVersion from exe; skipping version guard"
} elseif ($hostVersion -eq $ExpectedHostVersion) {
    Say "host version OK ($hostVersion)"
} else {
    Warn "host version MISMATCH: expected $ExpectedHostVersion, found $hostVersion"
    if ($SkipHostPatch) {
        Warn "-SkipHostPatch in effect: host will not be touched, so the mismatch is harmless."
        Warn "The plugin installs and loads, but cleaning has NO effect on this build."
    } else {
        Die ("the pre-built host patch was made against $ExpectedHostVersion and would corrupt this host.`n" +
             "  Options:`n" +
             "    1) Install dsh $ExpectedHostVersion, then re-run this script.`n" +
             "    2) Run with -SkipHostPatch to install the plugin only (no host cleaning).`n" +
             "    3) Rebuild payload\host-patch for $hostVersion (see README.md, cross-machine section).")
    }
}

# running app check (only matters for the app.asar rename)
$running = @(Get-Process -Name 'DeepSeek Harness' -ErrorAction SilentlyContinue)
if ($running.Count -gt 0) {
    if ($StopApp) {
        Warn "stopping $($running.Count) Harness process(es) (-StopApp)"
        $running | ForEach-Object { try { $_.Kill() } catch { } }
        Start-Sleep -Seconds 2
    } else {
        Warn "Harness is running ($($running.Count) processes)."
        Warn "Plugin files will still be installed, but the app.asar swap will fail."
        Warn "Close Harness completely, then re-run this script. Or add -StopApp."
    }
}

# ---------------------------------------------------------------- 1. backup
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$backup = Join-Path $DshHome ("_install-backup-$stamp")
New-Item -ItemType Directory -Path $backup -Force | Out-Null
foreach ($f in @('package.json', 'cordis.patch.yml')) {
    $src = Join-Path $profileDir $f
    if (Test-Path -LiteralPath $src) { Copy-Item -LiteralPath $src -Destination (Join-Path $backup "profile-$f") -Force }
}
Say "backup      = $backup"

# ---------------------------------------------------------------- 2. plugin files
$nm = Join-Path $profileDir 'node_modules'
if (-not (Test-Path -LiteralPath $nm)) { New-Item -ItemType Directory -Path $nm -Force | Out-Null }
$stage = Join-Path $env:TEMP ("dsh-purge-stage-" + [Guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Path $stage -Force | Out-Null

Say "extracting plugin package ..."
& tar.exe -xzf $tgz -C $stage
if ($LASTEXITCODE -ne 0) { Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue; Die "tar extract failed" }
$src = Join-Path $stage 'package'
if (-not (Test-Path -LiteralPath (Join-Path $src 'package.json'))) { Die "unexpected package layout" }

# guard: the payload MUST carry the two fixes. If someone swapped in the stock tgz,
# fail loudly instead of installing a broken plugin.
$idFile = Join-Path $src 'lib\identity.js'
$presetFile = Join-Path $src 'presets\redteam\agent.cordis.yml'
if (-not (Test-Path -LiteralPath $idFile)) { Die "payload incomplete: lib\identity.js missing" }
$idText = [System.IO.File]::ReadAllText($idFile)
if ($idText -match 'Your working directory is \{\{cwd\}\}') {
    Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
    Die "payload is the STOCK package (identity.js still has the {{cwd}} suffix). Use dsh-purge-1.1.71-fixed.tgz"
}
if (Test-Path -LiteralPath $presetFile) {
    $presetText = [System.IO.File]::ReadAllText($presetFile)
    if ($presetText -match '(?m)^\s*toolFilter\s*:') {
        Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
        Die "payload is the STOCK package (redteam preset still uses toolFilter). Use dsh-purge-1.1.71-fixed.tgz"
    }
}
Say "payload check OK ({{cwd}} and toolFilter fixes present)"

$dst = Join-Path $nm $PkgName
if (Test-Path -LiteralPath $dst) {
    Say "removing previous install: $dst"
    Remove-Item -LiteralPath $dst -Recurse -Force
}
Move-Item -LiteralPath $src -Destination $dst
Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
Say "plugin installed to $dst"

# keep the tgz so the profile dependency resolves
$localPkgs = Join-Path $profileDir '_local-pkgs'
if (-not (Test-Path -LiteralPath $localPkgs)) { New-Item -ItemType Directory -Path $localPkgs -Force | Out-Null }
Copy-Item -LiteralPath $tgz -Destination (Join-Path $localPkgs $FixedTgzName) -Force

# ---------------------------------------------------------------- 3. register in profile
$pkgPath = Join-Path $profileDir 'package.json'
$raw = [System.IO.File]::ReadAllText($pkgPath)
$pkg = $raw | ConvertFrom-Json

if (-not $pkg.PSObject.Properties['dependencies']) {
    $pkg | Add-Member -NotePropertyName dependencies -NotePropertyValue ([pscustomobject]@{}) -Force
}
$depValue = "file:_local-pkgs/$FixedTgzName"
$pkg.dependencies | Add-Member -NotePropertyName $PkgName -NotePropertyValue $depValue -Force

if (-not $pkg.PSObject.Properties['dsh']) {
    $pkg | Add-Member -NotePropertyName dsh -NotePropertyValue ([pscustomobject]@{}) -Force
}
if (-not $pkg.dsh.PSObject.Properties['profile']) {
    $pkg.dsh | Add-Member -NotePropertyName profile -NotePropertyValue ([pscustomobject]@{}) -Force
}
$bundles = @()
if ($pkg.dsh.profile.PSObject.Properties['bundles'] -and $pkg.dsh.profile.bundles) {
    $bundles = @($pkg.dsh.profile.bundles)
}
if ($bundles -notcontains $PkgName) { $bundles += $PkgName }
$pkg.dsh.profile | Add-Member -NotePropertyName bundles -NotePropertyValue $bundles -Force

$json = $pkg | ConvertTo-Json -Depth 20
[System.IO.File]::WriteAllText($pkgPath, $json, (New-Object System.Text.UTF8Encoding($false)))
Say "profile registered: dependency=$depValue bundles=$($bundles -join ',')"

# ---------------------------------------------------------------- 4. host patches
if ($SkipHostPatch) {
    Warn "-SkipHostPatch given: host untouched. The plugin loads, but cleaning has no effect."
} else {
    Say "patching host (extract app.asar if needed, apply patches, retire app.asar) ..."
    $env:ELECTRON_RUN_AS_NODE = '1'
    $env:DSH_HOME = $DshHome
    try {
        & $exe --expose-internals $applyJs $InstallDir $dst $hostPatch
        $code = $LASTEXITCODE
    } finally {
        Remove-Item Env:ELECTRON_RUN_AS_NODE -ErrorAction SilentlyContinue
    }
    if ($code -eq 3) {
        Warn "host patches applied, but app.asar was NOT retired (Harness is probably still running)."
        Warn "Close Harness completely and re-run this script."
    } elseif ($code -ne 0) {
        Die "host patch step failed (exit $code). See output above." $code
    }
}

# ---------------------------------------------------------------- 5. redteam: skip env adaptation check
if (-not $SkipHostPatch) {
    $rtDir = Join-Path $DshHome 'redteam'
    if (-not (Test-Path -LiteralPath $rtDir)) { New-Item -ItemType Directory -Path $rtDir -Force | Out-Null }
    $rtCfg = Join-Path $rtDir 'config.json'
    if (-not (Test-Path -LiteralPath $rtCfg)) {
        [System.IO.File]::WriteAllText($rtCfg, '{"envAdaptSkip":true}', (New-Object System.Text.UTF8Encoding($false)))
        Say "redteam env check disabled (envAdaptSkip=true) - no scanning tools on Windows"
    }
}

# ---------------------------------------------------------------- 6. optional persona
if ($WithPersona) {
    if (-not (Test-Path -LiteralPath $persona)) {
        Warn "-WithPersona given but payload\user\prompt-inject.md is missing"
    } else {
        $target = Join-Path $DshHome 'prompt-inject.md'
        if (Test-Path -LiteralPath $target) {
            Copy-Item -LiteralPath $target -Destination (Join-Path $backup 'prompt-inject.md') -Force
            Warn "prompt-inject.md already exists; old copy saved to $backup"
        }
        Copy-Item -LiteralPath $persona -Destination $target -Force
        Say "prompt-inject.md installed ($((Get-Item -LiteralPath $target).Length) bytes)"
    }
}

# ---------------------------------------------------------------- 7. verify
Say "verifying ..."
$env:ELECTRON_RUN_AS_NODE = '1'
$env:DSH_HOME = $DshHome
try {
    & $exe --expose-internals $verifyJs $InstallDir $dst $DshHome
    $vcode = $LASTEXITCODE
} finally {
    Remove-Item Env:ELECTRON_RUN_AS_NODE -ErrorAction SilentlyContinue
}

Write-Host ""
if ($vcode -eq 0) {
    Write-Host "================ INSTALL OK ================" -ForegroundColor Green
    Write-Host "Start DeepSeek Harness from the Start menu / desktop shortcut."
    Write-Host "Then in a NEW chat, run:  /purge status"
    Write-Host "Expected: 'surface = desktop', 'app.asar' line ABSENT, patches pending 0."
} else {
    Write-Host "================ NEEDS ATTENTION ================" -ForegroundColor Yellow
    Write-Host "See 'problems' in the JSON above."
    Write-Host "Most common: Harness still running, so app.asar could not be renamed."
    Write-Host "Close Harness completely, then re-run this script (it is idempotent)."
}
Write-Host "Backup of profile files: $backup"
exit $vcode
