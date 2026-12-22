
#requires -Version 5.1

<#
.SYNOPSIS
    Windows Activation Support Manager

.DESCRIPTION
    Manage legitimate Windows offline activation using
    a Microsoft-issued Confirmation ID.

.VERSION
    1.0.0
#>

Set-StrictMode -Version 2.0
$ErrorActionPreference = "Stop"

# ============================================================
# 1. APPLICATION CONFIGURATION
# ============================================================

$script:AppName    = "Windows Activation Support Manager"
$script:AppVersion = "1.0.0"

$script:RootPath = Join-Path $env:ProgramData `
    "WindowsActivationSupportManager"

$script:DataPath = Join-Path $script:RootPath "data"
$script:LogPath  = Join-Path $script:RootPath "logs"

$script:HistoryFile = Join-Path $script:DataPath "activation_history.json"
$script:LogFile     = Join-Path $script:LogPath "application.log"

$script:SlmgrPath = Join-Path $env:windir "System32\slmgr.vbs"
$script:CscriptPath = Join-Path $env:windir "System32\cscript.exe"

$script:WindowsApplicationID = "55c92734-d682-4d71-983e-d6ec3f16059f"
$script:OfficeApplicationID  = "0ff1ce15-a989-479d-af46-f275c6370663"

# ============================================================
# 2. INITIALIZATION
# ============================================================

function Initialize-Application {

    foreach ($directory in @(
        $script:RootPath,
        $script:DataPath,
        $script:LogPath
    )) {
        if (!(Test-Path $directory)) {
            New-Item -ItemType Directory -Path $directory -Force |
                Out-Null
        }
    }

    if (!(Test-Path $script:HistoryFile)) {
        "[]" | Set-Content -Path $script:HistoryFile -Encoding UTF8
    }

    Write-Log "Application initialized."
}

# ============================================================
# 3. ADMINISTRATOR CHECK
# ============================================================

function Test-Administrator {

    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()

    $principal = New-Object Security.Principal.WindowsPrincipal($identity)

    return $principal.IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator
    )
}

# ============================================================
# 4. LOGGING
# ============================================================

function Write-Log {

    param(
        [string]$Message,
        [ValidateSet("INFO", "WARNING", "ERROR")]
        [string]$Level = "INFO"
    )

    try {
        $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"

        "[$timestamp] [$Level] $Message" |
            Add-Content -Path $script:LogFile -Encoding UTF8
    }
    catch {
        Write-Warning "Unable to write application log."
    }
}

# ============================================================
# 5. JSON HISTORY
# ============================================================

function Save-History {

    param(
        [string]$CID,
        [string]$Status
    )

    try {
        $history = @()

        if (Test-Path $script:HistoryFile) {

            $raw = Get-Content $script:HistoryFile -Raw

            if (![string]::IsNullOrWhiteSpace($raw)) {
                $history = @($raw | ConvertFrom-Json)
            }
        }

        # Never store the complete Confirmation ID.
        $maskedCID = "XXXXXX-XXXXXX-XXXXXX-XXXXXX-XXXXXX-$($CID.Substring(30,6))"

        $record = [PSCustomObject]@{
            Date       = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
            CID        = $maskedCID
            Status     = $Status
            Computer   = $env:COMPUTERNAME
            Windows    = [Environment]::OSVersion.Version.ToString()
        }

        $history += $record

        $history |
            ConvertTo-Json -Depth 5 |
            Set-Content -Path $script:HistoryFile -Encoding UTF8

    }
    catch {
        Write-Log "History error: $($_.Exception.Message)" "ERROR"
    }
}

# ============================================================
# 6. CID INPUT - AUTO SUBMIT + PASTE SUPPORT
# ============================================================

function Read-CID {

    $cid = ""

    Write-Host "CID (48 digits, ESC to cancel): " -NoNewline -ForegroundColor Yellow

    while ($cid.Length -lt 48) {

        $key = [Console]::ReadKey($true)

        # Cancel
        if ($key.Key -eq [ConsoleKey]::Escape) {
            Write-Host "`nInput cancelled." -ForegroundColor Yellow
            return $null
        }

        # Backspace
        if ($key.Key -eq [ConsoleKey]::Backspace) {

            if ($cid.Length -gt 0) {

                $cid = $cid.Substring(0, $cid.Length - 1)

                [Console]::Write("`b `b")
            }

            continue
        }

        # Enter before 48 digits: reject incomplete input
        if ($key.Key -eq [ConsoleKey]::Enter) {

            if ($cid.Length -ne 48) {
                Write-Host "`nIncomplete CID. Please enter 48 digits." `
                    -ForegroundColor Red

                $cid = ""
                Write-Host "CID: " -NoNewline -ForegroundColor Yellow
            }

            continue
        }

        $character = [string]$key.KeyChar

        # Accept numeric digits
        if ($character -match '^\d$') {

            $cid += $character

            [Console]::Write($character)

            continue
        }

        # Ignore common formatting separators
        if ($character -match '^[\s-]$') {
            continue
        }
    }

    Write-Host ""
    Write-Host ""

    if ($cid -notmatch '^\d{48}$') {
        Write-Host "Invalid CID." -ForegroundColor Red
        return $null
    }

    return $cid
}

# ============================================================
# 7. CID FORMATTING
# ============================================================

function Format-CID {

    param([string]$CID)

    if ($CID -notmatch '^\d{48}$') {
        throw "Invalid CID format."
    }

    $groups = for ($i = 0; $i -lt 48; $i += 6) {
        $CID.Substring($i, 6)
    }

    return $groups -join "-"
}

function Format-IID {

    param([string]$IID)

    $clean = ($IID -replace '[\s-]', '')

    if ($clean -match '^\d{63}$') {
        $groups = for ($i = 0; $i -lt 63; $i += 7) {
            $clean.Substring($i, 7)
        }
        return $groups -join "-"
    }

    if ($clean -match '^\d{54}$') {
        $groups = for ($i = 0; $i -lt 54; $i += 6) {
            $clean.Substring($i, 6)
        }
        return $groups -join "-"
    }

    return $IID
}

# ============================================================
# 8. WINDOWS & OFFICE LICENSE INFORMATION
# ============================================================

function Get-SoftwareLicensingProducts {

    param(
        [string]$ApplicationID,
        [switch]$IncludeIID
    )

    $properties = @("Name", "Description", "PartialProductKey", "LicenseStatus", "LicenseStatusReason")
    if ($IncludeIID) {
        $properties += "OfflineInstallationId"
    }

    return @(
        Get-CimInstance -ClassName SoftwareLicensingProduct `
            -Filter "ApplicationID='$ApplicationID' AND PartialProductKey IS NOT NULL" `
            -Property $properties
    )
}

function Get-WindowsLicense {

    param([switch]$IncludeIID)

    try {
        return @(Get-SoftwareLicensingProducts -ApplicationID $script:WindowsApplicationID -IncludeIID:$IncludeIID)
    }
    catch {

        Write-Log "License query failed: $($_.Exception.Message)" "ERROR"

        return @()
    }
}

function Get-OfficeLicense {

    param([switch]$IncludeIID)

    $licenses = @()

    try {
        $licenses += @(Get-SoftwareLicensingProducts -ApplicationID $script:OfficeApplicationID -IncludeIID:$IncludeIID)
    }
    catch {
        Write-Log "Office SPP query failed: $($_.Exception.Message)" "WARNING"
    }

    if ($licenses.Count -eq 0) {
        try {
            $properties = @("Name", "Description", "PartialProductKey", "LicenseStatus", "LicenseStatusReason")
            if ($IncludeIID) {
                $properties += "OfflineInstallationId"
            }

            $osppLicenses = @(
                Get-CimInstance -ClassName OfficeSoftwareProtectionProduct `
                    -Filter "PartialProductKey IS NOT NULL" `
                    -Property $properties `
                    -ErrorAction Stop
            )
            $licenses += $osppLicenses
        }
        catch {
            Write-Log "Office OSPP query skipped or failed: $($_.Exception.Message)" "WARNING"
        }
    }

    return $licenses
}

function Get-OsppPath {

    $roots = @(
        $env:ProgramFiles,
        ${env:ProgramFiles(x86)}
    ) | Where-Object { ![string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique

    $subPaths = @(
        "Microsoft Office\Office16\ospp.vbs",
        "Microsoft Office\root\Office16\ospp.vbs",
        "Microsoft Office\Office15\ospp.vbs",
        "Microsoft Office\Office14\ospp.vbs"
    )

    foreach ($root in $roots) {
        foreach ($sub in $subPaths) {
            $candidate = Join-Path $root $sub
            if (Test-Path $candidate) {
                return $candidate
            }
        }
    }

    return $null
}

# ============================================================
# 9. ACTIVATION STATUS
# ============================================================

function Get-ActivationStatus {

    Write-Host ""
    Write-Host "[Windows License Status]" -ForegroundColor Cyan

    $licenses = @(Get-WindowsLicense)

    if ($licenses.Count -eq 0) {

        Write-Host "No installed Windows license found." `
            -ForegroundColor Yellow
    }
    else {
        foreach ($license in $licenses) {

            Write-Host ""
            Write-Host "Name: $($license.Name)"
            Write-Host "Description: $($license.Description)"
            Write-Host "Partial Key: $($license.PartialProductKey)"

            switch ([int]$license.LicenseStatus) {

                0 {
                    Write-Host "Status: Unlicensed" -ForegroundColor Red
                }

                1 {
                    Write-Host "Status: Licensed" -ForegroundColor Green
                }

                2 {
                    Write-Host "Status: OOB Grace" -ForegroundColor Yellow
                }

                3 {
                    Write-Host "Status: OOT Grace" -ForegroundColor Yellow
                }

                4 {
                    Write-Host "Status: Non-Genuine Grace" -ForegroundColor Red
                }

                5 {
                    Write-Host "Status: Notification" -ForegroundColor Yellow
                }

                6 {
                    Write-Host "Status: Extended Grace" -ForegroundColor Yellow
                }

                default {
                    Write-Host "Status: Unknown" -ForegroundColor Gray
                }
            }
        }
    }

    Write-Host ""
    Write-Host "[Office License Status]" -ForegroundColor Cyan

    $osppPath = Get-OsppPath
    if ($null -eq $osppPath) {
        Write-Host "OSPP.VBS not found." -ForegroundColor Yellow
        return
    }

    $previousEAP = $ErrorActionPreference
    try {
        $ErrorActionPreference = "Continue"
        $dstatusOutput = & $script:CscriptPath //Nologo $osppPath /dstatus 2>&1
    }
    finally {
        $ErrorActionPreference = $previousEAP
    }

    foreach ($line in $dstatusOutput) {
        Write-Host $line
    }
}

# ============================================================
# 10. INSTALLATION ID & PRODUCT KEY HELPERS
# ============================================================

function Get-LicenseErrorHex {

    param($License)

    try {
        if ($null -ne $License -and $null -ne $License.PSObject.Properties["LicenseStatusReason"]) {
            $reason = $License.LicenseStatusReason
            if ($null -ne $reason -and [int64]$reason -ne 0) {
                $unsigned = [uint32]([int64]$reason -band 0xFFFFFFFFL)
                return ("0x{0:X8}" -f $unsigned)
            }
        }
    }
    catch {
        Write-Log "Unable to parse LicenseStatusReason: $($_.Exception.Message)" "WARNING"
    }

    return $null
}

function Get-InstallationIDFromLicenses {

    param(
        [array]$Licenses,
        [string]$ProductLabel = "Windows"
    )

    foreach ($license in $Licenses) {
        $errorHex = Get-LicenseErrorHex -License $license
        if ($errorHex -eq "0xC004F211") {
            return [PSCustomObject]@{
                Success        = $false
                InstallationID = $null
                ErrorCode      = "0xC004F211"
                ErrorMessage   = "$ProductLabel reported that the hardware of your device has changed (0xC004F211)."
            }
        }
    }

    foreach ($license in $Licenses) {
        if ($null -ne $license.PSObject.Properties["OfflineInstallationId"] -and
            ![string]::IsNullOrWhiteSpace($license.OfflineInstallationId)) {
            $iid = ($license.OfflineInstallationId -replace '[\s-]', '')
            if ($iid -match '^\d+$') {
                return [PSCustomObject]@{
                    Success        = $true
                    InstallationID = $iid
                    ErrorCode      = $null
                    ErrorMessage   = $null
                }
            }
        }
    }

    return $null
}

function Get-CurrentInstallationID {

    $licenses = @(Get-WindowsLicense -IncludeIID)
    $fromLicenses = Get-InstallationIDFromLicenses -Licenses $licenses -ProductLabel "Windows"
    if ($null -ne $fromLicenses) {
        return $fromLicenses
    }

    # Fallback to slmgr.vbs /dti
    $previousEAP = $ErrorActionPreference
    try {
        $ErrorActionPreference = "Continue"
        $dtiOutput = & $script:CscriptPath //Nologo $script:SlmgrPath /dti 2>&1
        $exitCode = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $previousEAP
    }

    $outputText = ($dtiOutput | Out-String)

    if ($outputText -match '0xC004F211' -or $outputText -match 'C004F211') {
        return [PSCustomObject]@{
            Success        = $false
            InstallationID = $null
            ErrorCode      = "0xC004F211"
            ErrorMessage   = "Windows reported that the hardware of your device has changed (0xC004F211)."
        }
    }

    if ($exitCode -eq 0 -and $outputText -match '(\d{54,63})') {
        return [PSCustomObject]@{
            Success        = $true
            InstallationID = $Matches[1]
            ErrorCode      = $null
            ErrorMessage   = $null
        }
    }

    return [PSCustomObject]@{
        Success        = $false
        InstallationID = $null
        ErrorCode      = $null
        ErrorMessage   = if (![string]::IsNullOrWhiteSpace($outputText)) { $outputText.Trim() } else { "Unable to retrieve Installation ID." }
    }
}

function Get-OfficeInstallationID {

    $licenses = @(Get-OfficeLicense -IncludeIID)
    $fromLicenses = Get-InstallationIDFromLicenses -Licenses $licenses -ProductLabel "Office"
    if ($null -ne $fromLicenses) {
        return $fromLicenses
    }

    # Fallback to ospp.vbs /dinstid
    $osppPath = Get-OsppPath
    if ($null -eq $osppPath) {
        return [PSCustomObject]@{
            Success        = $false
            InstallationID = $null
            ErrorCode      = $null
            ErrorMessage   = "No Office license found and ospp.vbs was not located."
        }
    }

    $previousEAP = $ErrorActionPreference
    try {
        $ErrorActionPreference = "Continue"
        $dtiOutput = & $script:CscriptPath //Nologo $osppPath /dinstid 2>&1
        $exitCode = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $previousEAP
    }

    $outputText = ($dtiOutput | Out-String)

    if ($outputText -match '0xC004F211' -or $outputText -match 'C004F211') {
        return [PSCustomObject]@{
            Success        = $false
            InstallationID = $null
            ErrorCode      = "0xC004F211"
            ErrorMessage   = "Office reported that the hardware of your device has changed (0xC004F211)."
        }
    }

    if ($exitCode -eq 0 -and $outputText -match '(\d{54,63})') {
        return [PSCustomObject]@{
            Success        = $true
            InstallationID = $Matches[1]
            ErrorCode      = $null
            ErrorMessage   = $null
        }
    }

    return [PSCustomObject]@{
        Success        = $false
        InstallationID = $null
        ErrorCode      = $null
        ErrorMessage   = if (![string]::IsNullOrWhiteSpace($outputText)) { $outputText.Trim() } else { "Unable to retrieve Office Installation ID." }
    }
}

function Read-ProductKey {

    while ($true) {
        $rawInput = Read-Host "New Product Key (XXXXX-XXXXX-XXXXX-XXXXX-XXXXX, Enter to cancel)"

        if ([string]::IsNullOrWhiteSpace($rawInput)) {
            Write-Host "Product Key input cancelled." -ForegroundColor Yellow
            return $null
        }

        $cleanKey = ($rawInput -replace '[\s-]', '').ToUpperInvariant()

        if ($cleanKey -match '^[A-Z0-9]{25}$') {
            $groups = for ($i = 0; $i -lt 25; $i += 5) {
                $cleanKey.Substring($i, 5)
            }
            return ($groups -join "-")
        }

        Write-Host "Invalid Product Key format. Please enter 25 alphanumeric characters." -ForegroundColor Red
    }
}

function Install-ProductKey {

    param([string]$ProductKey)

    $maskedKey = "XXXXX-XXXXX-XXXXX-XXXXX-$($ProductKey.Substring($ProductKey.Length - 5, 5))"

    Write-Host ""
    Write-Host "Installing new Product Key ($maskedKey)..." -ForegroundColor Yellow

    $previousEAP = $ErrorActionPreference
    try {
        $ErrorActionPreference = "Continue"
        $ipkOutput = & $script:CscriptPath //Nologo $script:SlmgrPath /ipk $ProductKey 2>&1
        $exitCode = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $previousEAP
    }

    foreach ($line in $ipkOutput) {
        Write-Host $line
    }

    if ($exitCode -ne 0) {
        Write-Host "Failed to install Product Key (Exit code: $exitCode)." -ForegroundColor Red
        Write-Log "SLMGR /ipk failed for $maskedKey. Exit code: $exitCode" "ERROR"
        return $false
    }

    Write-Log "SLMGR /ipk completed for $maskedKey."
    return $true
}

# ============================================================
# 11. APPLY CONFIRMATION ID
# ============================================================

function Invoke-WindowsActivation {

    if (!(Test-Administrator)) {

        Write-Host "Administrator privileges required." `
            -ForegroundColor Red

        return
    }

    if (!(Test-Path $script:SlmgrPath)) {
        Write-Host "SLMGR not found." -ForegroundColor Red
        return
    }

    Write-Host ""
    Write-Host "Retrieving current Installation ID (IID)..." -ForegroundColor Yellow

    $iidResult = Get-CurrentInstallationID

    if ($iidResult.ErrorCode -eq "0xC004F211") {

        Write-Host "Error 0xC004F211: $($iidResult.ErrorMessage)" -ForegroundColor Red
        Write-Host "A new Product Key is required to retrieve a new IID." -ForegroundColor Yellow

        Write-Log "Hardware change error 0xC004F211 detected before IID retrieval." "WARNING"

        $newProductKey = Read-ProductKey
        if ($null -eq $newProductKey) {
            return
        }

        $installed = Install-ProductKey -ProductKey $newProductKey
        $newProductKey = $null

        if (-not $installed) {
            return
        }

        Write-Host ""
        Write-Host "Retrieving Installation ID (IID) for the new Product Key..." -ForegroundColor Yellow
        Start-Sleep -Seconds 1

        $iidResult = Get-CurrentInstallationID
    }

    if ($iidResult.Success -and ![string]::IsNullOrWhiteSpace($iidResult.InstallationID)) {

        Write-Host "IID: $($iidResult.InstallationID)" -ForegroundColor Cyan

        Write-Log "Installation ID retrieved successfully."
    }
    else {

        Write-Host ""
        Write-Host "Warning: $($iidResult.ErrorMessage)" -ForegroundColor Yellow
        Write-Log "IID retrieval issue: $($iidResult.ErrorMessage)" "WARNING"

        if ($iidResult.ErrorCode -eq "0xC004F211") {
            Write-Host "Error 0xC004F211 persists. Cannot proceed without a valid IID." -ForegroundColor Red
            return
        }
    }

    $cid = Read-CID

    if ($null -eq $cid) {
        return
    }

    Write-Host "Applying Confirmation ID..." -ForegroundColor Yellow

    try {

        # Microsoft SLMGR offline activation command.
        $output = & $script:CscriptPath //Nologo `
            $script:SlmgrPath /atp $cid 2>&1

        $exitCode = $LASTEXITCODE

        foreach ($line in $output) {
            Write-Host $line
        }

        if ($exitCode -ne 0) {

            Write-Host ""
            Write-Host "SLMGR returned an error." -ForegroundColor Red

            Write-Log "SLMGR /atp failed. Exit code: $exitCode" "ERROR"

            Save-History -CID $cid -Status "Failed"

            return
        }

        Write-Log "SLMGR /atp command completed."

        Write-Host ""
        Write-Host "Command completed. Checking license status..." `
            -ForegroundColor Yellow

        Start-Sleep -Milliseconds 500

        $licenses = @(Get-WindowsLicense)

        $licensed = @(
            $licenses | Where-Object {
                $_.LicenseStatus -eq 1
            }
        )

        if ($licensed.Count -gt 0) {

            Write-Host ""
            Write-Host "Windows reports Licensed." -ForegroundColor Green

            Save-History -CID $cid -Status "Licensed"

            Write-Log "Windows license status verified."
        }
        else {

            Write-Host ""
            Write-Host "CID command completed, but license status is not Licensed."
            Write-Host "Please check the activation result in Windows Settings." `
                -ForegroundColor Yellow

            Save-History -CID $cid -Status "PendingVerification"
        }

    }
    catch {

        Write-Host ""
        Write-Host "Activation error: $($_.Exception.Message)" `
            -ForegroundColor Red

        Write-Log "Activation error: $($_.Exception.Message)" "ERROR"

        Save-History -CID $cid -Status "Error"
    }
    finally {

        # Clear CID from the local variable after processing.
        $cid = $null
    }
}

# ============================================================
# 11B. OFFICE INSTALLATION ID
# ============================================================

function Install-OfficeProductKey {

    param([string]$ProductKey)

    $osppPath = Get-OsppPath
    if ($null -eq $osppPath) {
        Write-Host "ospp.vbs not found." -ForegroundColor Red
        return $false
    }

    $maskedKey = "XXXXX-XXXXX-XXXXX-XXXXX-$($ProductKey.Substring($ProductKey.Length - 5, 5))"

    Write-Host ""
    Write-Host "Installing new Office Product Key ($maskedKey)..." -ForegroundColor Yellow

    $previousEAP = $ErrorActionPreference
    try {
        $ErrorActionPreference = "Continue"
        $ipkOutput = & $script:CscriptPath //Nologo $osppPath "/inpkey:$ProductKey" 2>&1
        $exitCode = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $previousEAP
    }

    foreach ($line in $ipkOutput) {
        Write-Host $line
    }

    if ($exitCode -ne 0) {
        Write-Host "Failed to install Office Product Key (Exit code: $exitCode)." -ForegroundColor Red
        Write-Log "OSPP /inpkey failed for $maskedKey. Exit code: $exitCode" "ERROR"
        return $false
    }

    Write-Log "OSPP /inpkey completed for $maskedKey."
    return $true
}

function Invoke-OfficeIID {

    if (!(Test-Administrator)) {
        Write-Host "Administrator privileges required." -ForegroundColor Red
        return
    }

    Write-Host ""
    Write-Host "Retrieving Office Installation ID (IID)..." -ForegroundColor Yellow

    $iidResult = Get-OfficeInstallationID

    if ($iidResult.ErrorCode -eq "0xC004F211") {

        Write-Host "Error 0xC004F211: $($iidResult.ErrorMessage)" -ForegroundColor Red
        Write-Host "A new Office Product Key is required to retrieve a new IID." -ForegroundColor Yellow

        Write-Log "Office hardware change error 0xC004F211 detected." "WARNING"

        $newProductKey = Read-ProductKey
        if ($null -eq $newProductKey) {
            return
        }

        $installed = Install-OfficeProductKey -ProductKey $newProductKey
        $newProductKey = $null

        if (-not $installed) {
            return
        }

        Write-Host ""
        Write-Host "Retrieving Office Installation ID (IID) for the new Product Key..." -ForegroundColor Yellow
        Start-Sleep -Seconds 1

        $iidResult = Get-OfficeInstallationID
    }

    if ($iidResult.Success -and ![string]::IsNullOrWhiteSpace($iidResult.InstallationID)) {
        Write-Host "Office IID: $($iidResult.InstallationID)" -ForegroundColor Cyan
        Write-Log "Office Installation ID retrieved successfully."
    }
    else {
        Write-Host "Warning: $($iidResult.ErrorMessage)" -ForegroundColor Yellow
        Write-Log "Office IID retrieval issue: $($iidResult.ErrorMessage)" "WARNING"

        if ($iidResult.ErrorCode -eq "0xC004F211") {
            Write-Host "Error 0xC004F211 persists. Cannot proceed without a valid IID." -ForegroundColor Red
            return
        }
    }

    $osppPath = Get-OsppPath
    if ($null -eq $osppPath) {
        Write-Host "ospp.vbs not found." -ForegroundColor Red
        return
    }

    $cid = Read-CID
    if ($null -eq $cid) {
        return
    }

    Write-Host "Applying Office Confirmation ID..." -ForegroundColor Yellow

    $previousEAP = $ErrorActionPreference
    try {
        $ErrorActionPreference = "Continue"

        $cidOutput = & $script:CscriptPath //Nologo $osppPath "/actcid:$cid" 2>&1
        $cidExitCode = $LASTEXITCODE

        foreach ($line in $cidOutput) {
            Write-Host $line
        }

        if ($cidExitCode -ne 0) {
            Write-Host "OSPP /actcid returned an error (Exit code: $cidExitCode)." -ForegroundColor Red
            Write-Log "OSPP /actcid failed. Exit code: $cidExitCode" "ERROR"
            Save-History -CID $cid -Status "OfficeFailed"
            return
        }

        Write-Host "Activating Office..." -ForegroundColor Yellow
        $actOutput = & $script:CscriptPath //Nologo $osppPath "/act" 2>&1
        $actExitCode = $LASTEXITCODE

        foreach ($line in $actOutput) {
            Write-Host $line
        }

        Write-Log "OSPP /actcid and /act completed (Exit code: $actExitCode)."

        Write-Host "Checking Office license status..." -ForegroundColor Yellow
        Start-Sleep -Milliseconds 500

        $officeLicenses = @(Get-OfficeLicense)
        $licensed = @($officeLicenses | Where-Object { $_.LicenseStatus -eq 1 })

        if ($licensed.Count -gt 0) {
            Write-Host "Office reports Licensed." -ForegroundColor Green
            Save-History -CID $cid -Status "OfficeLicensed"
            Write-Log "Office license status verified."
        }
        else {
            Write-Host "CID command completed, but Office license status is not Licensed." -ForegroundColor Yellow
            Save-History -CID $cid -Status "OfficePendingVerification"
        }
    }
    catch {
        Write-Host "Office activation error: $($_.Exception.Message)" -ForegroundColor Red
        Write-Log "Office activation error: $($_.Exception.Message)" "ERROR"
        Save-History -CID $cid -Status "OfficeError"
    }
    finally {
        $ErrorActionPreference = $previousEAP
        $cid = $null
    }
}

function Get-InstalledOfficeKeys {

    param([string]$OsppPath)

    $items = @()
    $licenses = @(Get-OfficeLicense)

    if ($licenses.Count -gt 0) {
        $idx = 1
        foreach ($lic in $licenses) {
            if (![string]::IsNullOrWhiteSpace($lic.PartialProductKey)) {
                $items += [PSCustomObject]@{
                    Option     = $idx
                    Name       = $lic.Name
                    PartialKey = $lic.PartialProductKey.ToUpperInvariant()
                }
                $idx++
            }
        }
        return $items
    }

    if ([string]::IsNullOrWhiteSpace($OsppPath) -or !(Test-Path $OsppPath)) {
        return @()
    }

    $previousEAP = $ErrorActionPreference
    try {
        $ErrorActionPreference = "Continue"
        $dstatusOutput = & $script:CscriptPath //Nologo $OsppPath /dstatus 2>&1
    }
    finally {
        $ErrorActionPreference = $previousEAP
    }

    $currentName = "Office"
    $idx = 1
    foreach ($line in $dstatusOutput) {
        $text = [string]$line
        if ($text -match 'LICENSE NAME:\s*(.+)$') {
            $currentName = $Matches[1].Trim()
        }
        elseif ($text -match 'Last 5 characters of installed product key:\s*([A-Za-z0-9]{5})') {
            $items += [PSCustomObject]@{
                Option     = $idx
                Name       = $currentName
                PartialKey = $Matches[1].ToUpperInvariant()
            }
            $idx++
        }
    }

    return $items
}

function Remove-OfficeProductKey {

    if (!(Test-Administrator)) {
        Write-Host "Administrator privileges required." -ForegroundColor Red
        return
    }

    $osppPath = Get-OsppPath
    if ($null -eq $osppPath) {
        Write-Host "OSPP.VBS not found." -ForegroundColor Red
        return
    }

    $installedKeys = @(Get-InstalledOfficeKeys -OsppPath $osppPath)
    if ($installedKeys.Count -eq 0) {
        Write-Host "No installed Office product key found." -ForegroundColor Yellow
        return
    }

    $tableText = ($installedKeys | Format-Table -AutoSize | Out-String).TrimEnd()
    Write-Host ""
    Write-Host $tableText -ForegroundColor Cyan

    $selection = Read-Host "Which product key do you want to remove? (1-$($installedKeys.Count) or 5-char key, Enter to cancel)"
    if ([string]::IsNullOrWhiteSpace($selection)) {
        Write-Host "Cancelled." -ForegroundColor Yellow
        return
    }

    $trimmed = $selection.Trim()
    $targetItem = $null

    if ($trimmed -match '^\d+$') {
        $num = [int]$trimmed
        $targetItem = $installedKeys | Where-Object { $_.Option -eq $num } | Select-Object -First 1
    }
    else {
        $upper = $trimmed.ToUpperInvariant()
        $targetItem = $installedKeys | Where-Object { $_.PartialKey -eq $upper } | Select-Object -First 1
    }

    if ($null -eq $targetItem) {
        Write-Host "Invalid selection." -ForegroundColor Red
        return
    }

    Write-Host "Removing Office Product Key ($($targetItem.PartialKey))..." -ForegroundColor Yellow

    $previousEAP = $ErrorActionPreference
    try {
        $ErrorActionPreference = "Continue"
        $unpkeyOutput = & $script:CscriptPath //Nologo $osppPath "/unpkey:$($targetItem.PartialKey)" 2>&1
        $exitCode = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $previousEAP
    }

    foreach ($line in $unpkeyOutput) {
        Write-Host $line
    }

    if ($exitCode -ne 0) {
        Write-Host "Failed to remove Office Product Key (Exit code: $exitCode)." -ForegroundColor Red
        Write-Log "OSPP /unpkey:$($targetItem.PartialKey) failed. Exit code: $exitCode" "ERROR"
        return
    }

    Write-Host "Office Product Key ($($targetItem.PartialKey)) removed." -ForegroundColor Green
    Write-Log "OSPP /unpkey:$($targetItem.PartialKey) completed."
}

# ============================================================
# 11. ACTIVATION HISTORY
# ============================================================

function Show-History {

    try {

        $raw = Get-Content $script:HistoryFile -Raw

        if ([string]::IsNullOrWhiteSpace($raw)) {
            Write-Host "No history available."
            return
        }

        $history = @($raw | ConvertFrom-Json)

        if ($history.Count -eq 0) {
            Write-Host "No history available."
            return
        }

        $history |
            Format-Table Date, CID, Status, Computer -AutoSize

    }
    catch {

        Write-Host "Unable to read history." -ForegroundColor Red

        Write-Log "History read error: $($_.Exception.Message)" "ERROR"
    }
}

# ============================================================
# 12. SYSTEM INFORMATION
# ============================================================

function Show-SystemInformation {

    try {

        $os = Get-CimInstance Win32_OperatingSystem

        Write-Host "Computer Name : $env:COMPUTERNAME"
        Write-Host "Windows       : $($os.Caption)"
        Write-Host "Version       : $($os.Version)"
        Write-Host "Build         : $($os.BuildNumber)"
        Write-Host "Architecture  : $($os.OSArchitecture)"
        Write-Host "PowerShell    : $($PSVersionTable.PSVersion)"

        Write-Host ""
        Write-Host "Administrator : $(Test-Administrator)"

    }
    catch {

        Write-Host "Unable to retrieve system information." `
            -ForegroundColor Red
    }
}

# ============================================================
# 13. MENU
# ============================================================

function Show-Menu {

    $menuItems = @(
        [PSCustomObject]@{ Option = 1; Action = "Windows (IID & CID)" }
        [PSCustomObject]@{ Option = 2; Action = "Office (IID & CID)" }
        [PSCustomObject]@{ Option = 3; Action = "Status" }
        [PSCustomObject]@{ Option = 4; Action = "Remove Office Key" }
        [PSCustomObject]@{ Option = 5; Action = "History" }
        [PSCustomObject]@{ Option = 6; Action = "System Info" }
        [PSCustomObject]@{ Option = 7; Action = "Exit" }
    )

    $menuText = ($menuItems | Format-Table -AutoSize | Out-String).TrimEnd()
    Write-Host ""
    Write-Host $menuText -ForegroundColor Cyan
}

# ============================================================
# 14. CLEANUP TRACES
# ============================================================

function Remove-ApplicationTraces {

    try {
        $currentLocation = (Get-Location).Path
        if ($currentLocation.StartsWith($script:RootPath, [System.StringComparison]::OrdinalIgnoreCase)) {
            Set-Location -Path $env:TEMP
        }

        if (Test-Path $script:RootPath) {
            Remove-Item -Path $script:RootPath -Recurse -Force
        }

        Write-Host "Application traces removed from device." -ForegroundColor Gray
    }
    catch {
        Write-Warning "Unable to remove all application traces: $($_.Exception.Message)"
    }
}

# ============================================================
# 15. MAIN APPLICATION
# ============================================================

function Start-Application {

    Initialize-Application

    Write-Log "Application started."

    do {

        Show-Menu

        $choice = Read-Host "Select an option"

        switch ($choice) {

            "1" {
                Invoke-WindowsActivation
            }

            "2" {
                Invoke-OfficeIID
            }

            "3" {
                Get-ActivationStatus
            }

            "4" {
                Remove-OfficeProductKey
            }

            "5" {
                Show-History
            }

            "6" {
                Show-SystemInformation
            }

            "7" {
                Write-Host "Exiting..." -ForegroundColor Green
                Write-Log "Application closed."
                Remove-ApplicationTraces
            }

            default {
                Write-Host "Invalid option." -ForegroundColor Red
            }
        }

    } while ($choice -ne "7")
}

# ============================================================
# 15. APPLICATION ENTRY POINT
# ============================================================

try {

    Start-Application

}
catch {

    Write-Host ""
    Write-Host "FATAL APPLICATION ERROR" -ForegroundColor Red
    Write-Host $_.Exception.Message -ForegroundColor Red

    Write-Log "Fatal error: $($_.Exception.Message)" "ERROR"
}
