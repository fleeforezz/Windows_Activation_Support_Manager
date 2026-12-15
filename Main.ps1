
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
# 10. APPLY CONFIRMATION ID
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
# 14. MAIN APPLICATION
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
