<#
  pull_images.ps1 - pull the 15 images listed in images.csv and check them.

  Run it from PowerShell, inside this folder:

      powershell -ExecutionPolicy Bypass -File .\pull_images.ps1

  What it does:
    1. checks that Docker Desktop is running in Linux-containers mode
    2. pulls every image in images.csv for linux/amd64
    3. for images that have an expected digest in images.csv, checks that the
       registry still serves exactly that image (MATCH / MISMATCH)
    4. saves pulled_digests.csv (what was pulled, with digests) and prints a summary

  Pull only some images (ids from the first column of images.csv):

      powershell -ExecutionPolicy Bypass -File .\pull_images.ps1 -Only redis-8.8.0,nginx-1.31.10
#>
param([string]$Only = '')

$ErrorActionPreference = 'Continue'
$csvPath = Join-Path $PSScriptRoot 'images.csv'
$outPath = Join-Path $PSScriptRoot 'pulled_digests.csv'

# ---- 1. Docker available and in Linux-containers mode? --------------------
if (-not (Get-Command docker -ErrorAction SilentlyContinue)) {
    Write-Host 'ERROR: the "docker" command was not found. Install Docker Desktop first.' -ForegroundColor Red
    exit 1
}
$osType = docker info --format '{{.OSType}}' 2>$null
if ($LASTEXITCODE -ne 0 -or -not $osType) {
    Write-Host 'ERROR: Docker is not running. Start Docker Desktop, wait until it says "Engine running", then run this again.' -ForegroundColor Red
    exit 1
}
if ("$osType".Trim() -ne 'linux') {
    Write-Host 'ERROR: Docker is in Windows-containers mode. Right-click the Docker tray icon, choose "Switch to Linux containers", then run this again.' -ForegroundColor Red
    exit 1
}

# ---- 2. Which images? ------------------------------------------------------
$images = @(Import-Csv $csvPath)
$ids = @()
if ($Only) {
    $ids = @($Only -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    $unknown = @($ids | Where-Object { ($images.id) -notcontains $_ })
    if ($unknown.Count -gt 0) {
        Write-Host ("ERROR: unknown id(s): {0}. Use ids from the first column of images.csv." -f ($unknown -join ', ')) -ForegroundColor Red
        exit 1
    }
    $images = @($images | Where-Object { $ids -contains $_.id })
}
Write-Host ("Pulling {0} image(s) for linux/amd64. The first run downloads several GB, so this can take a while." -f $images.Count) -ForegroundColor Green

# ---- 3. Pull and check each image -------------------------------------------
$results = @()
$i = 0
foreach ($img in $images) {
    $i++
    Write-Host ''
    Write-Host ("[{0}/{1}] {2}" -f $i, $images.Count, $img.image) -ForegroundColor Cyan

    docker pull --platform linux/amd64 $img.image
    $pulled = ($LASTEXITCODE -eq 0)

    # digest of the image as stored locally (multi-arch index digest)
    $repoDigest = ''
    if ($pulled) {
        $rd = docker image inspect $img.image --format '{{index .RepoDigests 0}}' 2>$null
        if ($LASTEXITCODE -eq 0 -and $rd) { $repoDigest = "$rd".Trim() }
    }

    # linux/amd64 manifest digest currently served by the registry for this tag
    $amd64 = ''
    if ($pulled) {
        $raw = docker buildx imagetools inspect --raw $img.image 2>$null
        if ($LASTEXITCODE -eq 0 -and $raw) {
            try {
                $doc = ($raw -join "`n") | ConvertFrom-Json
                if ($doc.manifests) {
                    $m = $doc.manifests | Where-Object { $_.platform -and $_.platform.os -eq 'linux' -and $_.platform.architecture -eq 'amd64' } | Select-Object -First 1
                    if ($m) { $amd64 = $m.digest }
                }
            } catch { }
        }
    }

    $expected = "$($img.hub_amd64_digest)".Trim()
    if (-not $pulled)            { $check = 'NOT PULLED' }
    elseif (-not $expected)      { $check = 'no expected digest' }
    elseif (-not $amd64)         { $check = 'could not check' }
    elseif ($amd64 -eq $expected){ $check = 'MATCH' }
    else                         { $check = 'MISMATCH' }

    $results += [pscustomobject]@{
        id                    = $img.id
        image                 = $img.image
        pulled                = $(if ($pulled) { 'yes' } else { 'no' })
        digest_check          = $check
        amd64_digest          = $amd64
        expected_amd64_digest = $expected
        repo_digest           = $repoDigest
        pulled_at             = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
    }
}

# ---- 4. Save and summarise --------------------------------------------------
$all = $results
if ($Only -and (Test-Path $outPath)) {
    # keep earlier rows for images that were not pulled this time
    $old = @(Import-Csv $outPath | Where-Object { $ids -notcontains $_.id })
    $all = @($old) + @($results)
}
$all | Export-Csv $outPath -NoTypeInformation -Encoding UTF8

Write-Host ''
Write-Host '================ Summary ================' -ForegroundColor Green
$results | Format-Table id, pulled, digest_check -AutoSize | Out-String | Write-Host
$failed   = @($results | Where-Object { $_.pulled -ne 'yes' })
$mismatch = @($results | Where-Object { $_.digest_check -eq 'MISMATCH' })
Write-Host ("Pulled: {0} of {1}.   Digest MISMATCH: {2}.   Details saved to pulled_digests.csv" -f ($results.Count - $failed.Count), $results.Count, $mismatch.Count)
if ($failed.Count -gt 0) {
    Write-Host ("Not pulled: {0}. See the error above each one, fix it (see README, Troubleshooting) and re-run with -Only {1}" -f (($failed.id) -join ', '), (($failed.id) -join ',')) -ForegroundColor Yellow
}
if ($mismatch.Count -gt 0) {
    Write-Host 'A MISMATCH means the registry now serves a different build of that tag than the one listed in images.csv. Note it in the report.' -ForegroundColor Yellow
}
if ($failed.Count -gt 0) { exit 1 } else { exit 0 }
