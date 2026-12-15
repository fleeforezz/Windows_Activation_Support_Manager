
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

    Write-Host ""
    Write-Host "CONFIRMATION ID INPUT" -ForegroundColor Cyan
    Write-Host "--------------------------------------------"
    Write-Host "Enter or paste your 48-digit Confirmation ID."
    Write-Host "Hyphens and spaces are accepted."
    Write-Host "Auto-submit after 48 digits."
    Write-Host "Press ESC to cancel."
    Write-Host ""

    $cid = ""

    Write-Host "CID: " -NoNewline -ForegroundColor Yellow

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

    Write-Host "CID received successfully!" -ForegroundColor Green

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

# function Copy-ToClipboard {

#     param([string]$Text)

#     try {
#         if (Get-Command Set-Clipboard -ErrorAction SilentlyContinue) {
#             Set-Clipboard -Value $Text
#             return $true
#         }

#         $clipPath = Join-Path $env:windir "System32\clip.exe"
#         if (Test-Path $clipPath) {
#             $Text | & $clipPath
#             return $true
#         }
#     }
#     catch {
#         Write-Log "Clipboard copy failed: $($_.Exception.Message)" "WARNING"
#     }

#     return $false
# }

# ============================================================
# 8. WINDOWS LICENSE INFORMATION
# ============================================================

function Get-WindowsLicense {

    try {

        $licenses = @(
            Get-CimInstance -ClassName SoftwareLicensingProduct |
                Where-Object {
                    $_.ApplicationID -eq $script:WindowsApplicationID -and
                    $_.PartialProductKey
                }
        )

        return $licenses
    }
    catch {

        Write-Log "License query failed: $($_.Exception.Message)" "ERROR"

        return @()
    }
}

# ============================================================
# 9. ACTIVATION STATUS
# ============================================================

function Get-ActivationStatus {

    Clear-Host

    Write-Host "WINDOWS ACTIVATION STATUS" -ForegroundColor Cyan
    Write-Host "============================================"

    $licenses = @(Get-WindowsLicense)

    if ($licenses.Count -eq 0) {

        Write-Host "No installed Windows license found." `
            -ForegroundColor Yellow

        return
    }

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

    Write-Host ""
    Write-Host "============================================"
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

function Get-CurrentInstallationID {

    $licenses = @(Get-WindowsLicense)

    foreach ($license in $licenses) {
        $errorHex = Get-LicenseErrorHex -License $license
        if ($errorHex -eq "0xC004F211") {
            return [PSCustomObject]@{
                Success        = $false
                InstallationID = $null
                ErrorCode      = "0xC004F211"
                ErrorMessage   = "Windows reported that the hardware of your device has changed (0xC004F211)."
            }
        }
    }

    foreach ($license in $licenses) {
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

function Read-ProductKey {

    Write-Host ""
    Write-Host "NEW PRODUCT KEY INPUT" -ForegroundColor Cyan
    Write-Host "--------------------------------------------"
    Write-Host "Enter your 25-character Windows Product Key"
    Write-Host "(e.g. XXXXX-XXXXX-XXXXX-XXXXX-XXXXX)."
    Write-Host "Leave empty and press Enter to cancel."
    Write-Host ""

    while ($true) {
        $rawInput = Read-Host "Product Key"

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

    Clear-Host

    Write-Host "WINDOWS OFFLINE ACTIVATION" -ForegroundColor Cyan
    Write-Host "============================================"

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

        Write-Host ""
        Write-Host "ERROR 0xC004F211 DETECTED" -ForegroundColor Red
        Write-Host $iidResult.ErrorMessage -ForegroundColor Yellow
        Write-Host "Please enter a new Product Key to generate a new Installation ID." -ForegroundColor Yellow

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
        Start-Sleep -Seconds 2

        $iidResult = Get-CurrentInstallationID
    }

    if ($iidResult.Success -and ![string]::IsNullOrWhiteSpace($iidResult.InstallationID)) {

        $formattedIID = Format-IID -IID $iidResult.InstallationID

        Write-Host ""
        Write-Host "Current Installation ID (IID):" -ForegroundColor Green
        Write-Host "  Raw     : $($iidResult.InstallationID)" -ForegroundColor Cyan
        if ($formattedIID -ne $iidResult.InstallationID) {
            Write-Host "  Grouped : $formattedIID" -ForegroundColor Cyan
        }

        # if (Copy-ToClipboard -Text $iidResult.InstallationID) {
        #     Write-Host "  (IID copied to clipboard automatically)" -ForegroundColor Green
        # }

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

    $formattedCID = Format-CID $cid

    Write-Host ""
    Write-Host "Confirmation ID: $formattedCID" -ForegroundColor Cyan

    Write-Host ""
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

        Start-Sleep -Seconds 3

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
# 11. ACTIVATION HISTORY
# ============================================================

function Show-History {

    Clear-Host

    Write-Host "ACTIVATION HISTORY" -ForegroundColor Cyan
    Write-Host "============================================"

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

    Clear-Host

    Write-Host "SYSTEM INFORMATION" -ForegroundColor Cyan
    Write-Host "============================================"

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

    Clear-Host

    Write-Host ""
    Write-Host "============================================" -ForegroundColor Cyan
    Write-Host "   WINDOWS ACTIVATION SUPPORT MANAGER" -ForegroundColor Cyan
    Write-Host "============================================" -ForegroundColor Cyan

    Write-Host " Version : $script:AppVersion"
    Write-Host " Computer: $env:COMPUTERNAME"

    if (Test-Administrator) {
        Write-Host " Privilege: Administrator" -ForegroundColor Green
    }
    else {
        Write-Host " Privilege: Standard User" -ForegroundColor Yellow
    }

    Write-Host "--------------------------------------------"

    Write-Host "[1] Apply Confirmation ID"
    Write-Host "[2] Check Activation Status"
    Write-Host "[3] View Activation History"
    Write-Host "[4] System Information"
    Write-Host "[5] Exit"

    Write-Host "============================================"
    Write-Host ""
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
                Read-Host "`nPress Enter to continue" | Out-Null
            }

            "2" {
                Get-ActivationStatus
                Read-Host "`nPress Enter to continue" | Out-Null
            }

            "3" {
                Show-History
                Read-Host "`nPress Enter to continue" | Out-Null
            }

            "4" {
                Show-SystemInformation
                Read-Host "`nPress Enter to continue" | Out-Null
            }

            "5" {
                Write-Host ""
                Write-Host "Thank you for using $script:AppName." `
                    -ForegroundColor Green

                Write-Log "Application closed."
                Remove-ApplicationTraces
            }

            default {
                Write-Host "Invalid option. Try again." `
                    -ForegroundColor Red

                Start-Sleep -Seconds 1
            }
        }

    } while ($choice -ne "5")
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
