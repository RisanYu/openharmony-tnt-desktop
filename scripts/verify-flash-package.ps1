param(
  [Parameter(Mandatory = $true)]
  [string]$PackagePath
)

$ErrorActionPreference = 'Stop'
$PackagePath = (Resolve-Path -LiteralPath $PackagePath).Path
$manifest = Join-Path $PackagePath 'SHA256SUMS'
if (-not (Test-Path -LiteralPath $manifest -PathType Leaf)) {
  throw "SHA256SUMS not found: $manifest"
}

$verified = 0
foreach ($line in Get-Content -LiteralPath $manifest) {
  if ([string]::IsNullOrWhiteSpace($line)) {
    continue
  }
  if ($line -notmatch '^([0-9a-fA-F]{64})\s+\*?(.+)$') {
    throw "Invalid SHA256SUMS line: $line"
  }
  $expected = $Matches[1].ToLowerInvariant()
  $relative = $Matches[2] -replace '^[\\/]+', ''
  $path = Join-Path $PackagePath $relative
  if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
    throw "Missing package file: $relative"
  }
  $actual = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()
  if ($actual -ne $expected) {
    throw "SHA256 mismatch: $relative"
  }
  Write-Host "OK $relative"
  $verified++
}

$firmware = Join-Path $PackagePath 'update.img'
if (Test-Path -LiteralPath $firmware -PathType Leaf) {
  $stream = [System.IO.File]::OpenRead($firmware)
  try {
    $magic = New-Object byte[] 4
    $read = $stream.Read($magic, 0, $magic.Length)
    if ($read -ne 4 -or [System.Text.Encoding]::ASCII.GetString($magic) -ne 'RKFW') {
      throw 'update.img does not have the Rockchip RKFW firmware header'
    }
  } finally {
    $stream.Dispose()
  }
  Write-Host 'OK update.img RKFW header'
}

if ($verified -eq 0) {
  throw 'SHA256SUMS contains no files'
}
Write-Host "VERIFIED $verified files"
