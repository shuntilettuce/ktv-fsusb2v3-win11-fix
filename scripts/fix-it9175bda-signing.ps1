<#
.SYNOPSIS
  Fixes "Code 52" (driver signature invalid / 0xC0000428 STATUS_INVALID_IMAGE_HASH)
  for the IT9175BDA driver (KEIAN KTV-FSUSB2/V3 and other DigiBest/ITE IT9175 tuners)
  on modern Windows 11 builds.

.DESCRIPTION
  The official IT9175BDA.sys driver (from Keian's "digibest_2j10" package) was last
  signed in 2015. Its catalog signature is no longer considered valid by current
  Windows builds, so the device shows ConfigManagerErrorCode 52 even after the
  driver is installed and Test Signing Mode is enabled.

  This script re-signs IT9175BDA.sys with a local self-signed certificate (trusted
  only on this machine), republishes the driver package properly via pnputil
  (NOT by editing the protected DriverStore copy directly), and forces Windows to
  re-process the device's BDA filter interface registration.

.PREREQUISITES
  1. Install the official IT9175BDA driver first (Driver\setup.exe from Keian's
     digibest_2j10.zip, or your tuner's equivalent IT9175 driver package).
  2. Enable Test Signing Mode and disable Secure Boot (both required for Windows
     to accept a locally self-signed driver):
       - In an elevated Command Prompt / PowerShell:  bcdedit /set testsigning on
       - In BIOS/UEFI: disable Secure Boot
       - Reboot
  3. Run THIS script in an elevated (Administrator) PowerShell window.

.NOTES
  Background story / full writeup: see README.md in this repo.
#>

$ErrorActionPreference = "Stop"

function Write-Step($msg) { Write-Output "`n=== $msg ===" }

# --- 0. Sanity checks -------------------------------------------------------
Write-Step "Checking Test Signing Mode"
$bcdInfo = bcdedit /enum "{current}" 2>$null
if ($bcdInfo -notmatch "testsigning\s+Yes") {
    Write-Warning "Test Signing Mode does not appear to be enabled. Run 'bcdedit /set testsigning on', disable Secure Boot in BIOS, and reboot before continuing."
}

$device = Get-PnpDevice | Where-Object { $_.InstanceId -match "VID_0511&PID_0046" -and $_.FriendlyName -match "IT9175" } | Select-Object -First 1
if (-not $device) {
    throw "No IT9175BDA device found (VID_0511&PID_0046). Install the official driver first and make sure the tuner is plugged in."
}
$instanceId = $device.InstanceId
Write-Output "Found device: $($device.FriendlyName)  [$instanceId]"

# --- 1. Create / reuse a local code-signing certificate ---------------------
Write-Step "Preparing local code-signing certificate"
$certSubject = "CN=Local IT9175BDA Driver Signing"
$cert = Get-ChildItem Cert:\LocalMachine\My | Where-Object { $_.Subject -eq $certSubject } | Select-Object -First 1
if (-not $cert) {
    $cert = New-SelfSignedCertificate -Type CodeSigningCert -Subject $certSubject `
        -CertStoreLocation Cert:\LocalMachine\My -KeyUsage DigitalSignature `
        -KeyExportPolicy Exportable -NotAfter (Get-Date).AddYears(10)

    $rootStore = New-Object System.Security.Cryptography.X509Certificates.X509Store("Root", "LocalMachine")
    $rootStore.Open("ReadWrite"); $rootStore.Add($cert); $rootStore.Close()
    $pubStore = New-Object System.Security.Cryptography.X509Certificates.X509Store("TrustedPublisher", "LocalMachine")
    $pubStore.Open("ReadWrite"); $pubStore.Add($cert); $pubStore.Close()
    Write-Output "Created and trusted new certificate: $($cert.Thumbprint)"
} else {
    Write-Output "Reusing existing certificate: $($cert.Thumbprint)"
}

# --- 2. Locate the currently-published IT9175BDA driver package -------------
Write-Step "Locating published driver package"
$pub = (pnputil /enum-drivers) -join "`n" -split "(?=Published Name)" |
    Where-Object { $_ -match "(?i)it9175bda\.inf" } | Select-Object -First 1
if (-not $pub) { throw "Could not find a published it9175bda.inf driver package. Install the official driver first." }
if ($pub -notmatch "Published Name:\s*(oem\d+\.inf)") { throw "Could not parse published driver name." }
$publishedName = $Matches[1]
Write-Output "Published as: $publishedName"

$repoFolder = Get-ChildItem "$env:WINDIR\System32\DriverStore\FileRepository" -Directory |
    Where-Object { $_.Name -match "^it9175bda\.inf_" } | Select-Object -First 1
if (-not $repoFolder) { throw "Could not find it9175bda.inf_* folder in DriverStore." }
Write-Output "DriverStore folder: $($repoFolder.FullName)"

# --- 3. Sign the live .sys, then republish the whole package ----------------
Write-Step "Signing the live driver binary"
$liveSys = "$env:WINDIR\System32\Drivers\IT9175BDA.sys"
Set-AuthenticodeSignature -FilePath $liveSys -Certificate $cert -HashAlgorithm SHA256 | Out-Null
$sig = Get-AuthenticodeSignature $liveSys
Write-Output "Live .sys signature status: $($sig.Status)"
if ($sig.Status -ne "Valid") { throw "Signing failed." }

Write-Step "Republishing the driver package via pnputil"
$work = "$env:TEMP\IT9175BDA_pkg"
Remove-Item $work -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Path $work | Out-Null
Copy-Item (Join-Path $repoFolder.FullName "it9175bda.inf") (Join-Path $work "it9175bda.inf")
Copy-Item (Join-Path $repoFolder.FullName "IT9175BDA.cat") (Join-Path $work "IT9175BDA.cat") -ErrorAction SilentlyContinue
Copy-Item $liveSys (Join-Path $work "IT9175BDA.sys")

pnputil /delete-driver $publishedName /uninstall /force 2>&1 | Write-Output
pnputil /add-driver (Join-Path $work "it9175bda.inf") /install 2>&1 | Write-Output

# --- 4. Force Windows to re-detect the device and re-register its BDA interfaces
Write-Step "Forcing device re-detection"
pnputil /remove-device $instanceId 2>&1 | Out-Null
Start-Sleep -Seconds 2
pnputil /scan-devices 2>&1 | Out-Null
Start-Sleep -Seconds 3

# --- 5. Verify -----------------------------------------------------------
Write-Step "Final status"
Get-PnpDevice | Where-Object { $_.InstanceId -match "VID_0511&PID_0046" } | Select-Object FriendlyName, Status | Format-Table -AutoSize

$tunerGuid = "{71985f48-1ca1-11d3-9cc8-00c04f7971e0}"
$deviceClassKey = "HKLM:\SYSTEM\CurrentControlSet\Control\DeviceClasses\$tunerGuid"
$registered = Get-ChildItem $deviceClassKey -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -match "VID_0511" }
if ($registered) {
    Write-Output "OK: BDA Network Tuner interface is registered for this device."
} else {
    Write-Warning "BDA Network Tuner interface is still NOT registered. Try replugging the USB tuner, or re-run this script after a reboot."
}
