[CmdletBinding()]
param(
    [string]$Image = (Join-Path $PSScriptRoot '..\dist\x86_64\revolution-iii-x86_64.img'),
    [string]$StateDir = (Join-Path $PSScriptRoot '..\.work\qemu-x86-runtime'),
    [string]$QemuRoot = (Join-Path $PSScriptRoot '..\.work\qemu-win'),
    [string]$OvMF = (Join-Path $PSScriptRoot '..\dist\ovmf\OVMF_CODE.fd'),
    [int]$Memory = 4096,
    [int]$Cpus = 4,
    [string]$Accel = 'whpx',
    [string]$QmpPort = '4444',
    [switch]$Snapshot,
    [switch]$Headless
)

$ErrorActionPreference = 'Stop'
$Image = [IO.Path]::GetFullPath($Image)
$StateDir = [IO.Path]::GetFullPath($StateDir)
$QemuRoot = [IO.Path]::GetFullPath($QemuRoot)
$OvMF = [IO.Path]::GetFullPath($OvMF)
$Qemu = Join-Path $QemuRoot 'qemu-system-x86_64.exe'
$QemuImg = Join-Path $QemuRoot 'qemu-img.exe'
$ChecksumFile = Join-Path (Split-Path -Parent $Image) 'SHA256SUMS'

foreach ($path in @($Image, $ChecksumFile, $Qemu, $QemuImg, $OvMF)) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        throw "Required file not found: $path"
    }
}

$imageName = Split-Path -Leaf $Image
$expected = @()
foreach ($line in Get-Content -LiteralPath $ChecksumFile) {
    $parts = $line.Trim() -split '\s+', 2
    if ($parts.Count -eq 2 -and $parts[1] -eq $imageName) {
        $expected += $parts[0]
    }
}
if ($expected.Count -ne 1 -or $expected[0] -notmatch '^[0-9a-fA-F]{64}$') {
    throw "Expected exactly one valid checksum entry for $imageName"
}
$actual = (Get-FileHash -LiteralPath $Image -Algorithm SHA256).Hash.ToLowerInvariant()
if ($actual -ne $expected[0].ToLowerInvariant()) {
    throw "Image checksum mismatch: $imageName"
}

New-Item -ItemType Directory -Force -Path $StateDir | Out-Null
$lockPath = Join-Path $StateDir 'run.lock'
$lock = [IO.File]::Open($lockPath, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
try {
    if ($Snapshot) {
        $driveFile = $Image
        $driveFormat = 'raw'
        $driveOptions = 'snapshot=on'
    }
    else {
        $driveFile = Join-Path $StateDir 'revolution-iii-overlay.qcow2'
        $driveFormat = 'qcow2'
        $driveOptions = ''
        $hashPath = Join-Path $StateDir 'backing-image.sha256'
        if (Test-Path -LiteralPath $driveFile) {
            $savedHash = if (Test-Path -LiteralPath $hashPath) { (Get-Content -LiteralPath $hashPath -Raw).Trim() } else { '' }
            if ($savedHash -ne $actual) {
                throw "The base image changed. Use a new StateDir for this runtime overlay: $StateDir"
            }
        }
        else {
            & $QemuImg create -f qcow2 -F raw -b $Image $driveFile
            if ($LASTEXITCODE -ne 0) {
                throw "qemu-img failed to create the runtime overlay"
            }
            Set-Content -LiteralPath $hashPath -Value $actual -Encoding ascii
        }
    }

    $serialLog = Join-Path $StateDir 'serial.log'
    $driveArgument = "file=$driveFile,format=$driveFormat,if=virtio"
    if ($driveOptions) {
        $driveArgument += ",$driveOptions"
    }
    $arguments = @(
        '-machine', "q35,accel=$Accel",
        '-cpu', 'max',
        '-m', "$Memory",
        '-smp', "$Cpus",
        '-rtc', 'base=localtime',
        '-bios', $OvMF,
        '-drive', $driveArgument,
        '-device', 'virtio-vga',
        '-netdev', 'user,id=net0',
        '-device', 'virtio-net-pci,netdev=net0',
        '-device', 'qemu-xhci',
        '-device', 'usb-kbd',
        '-device', 'usb-tablet',
        '-qmp', "tcp:127.0.0.1:$QmpPort,server=on,wait=off",
        '-serial', "file:$serialLog",
        '-monitor', 'none',
        '-no-reboot'
    )
    if ($Headless) {
        $arguments += @('-display', 'none')
    }
    else {
        $arguments += @('-display', 'gtk,gl=off')
    }

    Write-Host "Booting $Image"
    Write-Host "Serial log: $serialLog"
    Write-Host "QMP endpoint: tcp://127.0.0.1:$QmpPort"
    & $Qemu @arguments
    if ($LASTEXITCODE -ne 0) {
        throw "QEMU exited with code $LASTEXITCODE"
    }
}
finally {
    $lock.Dispose()
}
