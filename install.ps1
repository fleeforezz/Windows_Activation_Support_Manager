
# ============================================================
# Windows Activation Support Manager
# Bootstrap Installer
# ============================================================

$ErrorActionPreference = "Stop"

$GitHubOwner = "fleeforezz"
$Repository = "WindowsActivationSupportManager"
$Branch = "main"

$BaseUrl = "https://raw.githubusercontent.com/$GitHubOwner/$Repository/$Branch"

$InstallPath = Join-Path $env:ProgramData "WindowsActivationSupportManager"
$MainScript = Join-Path $InstallPath "Main.ps1"

try {
    Write-Host ""
    Write-Host "Windows Activation Support Manager" -ForegroundColor Cyan
    Write-Host "====================================" -ForegroundColor Cyan

    # Check administrator
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)

    if (!$principal.IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator
    )) {
        throw "Please run PowerShell as Administrator."
    }

    # Create installation directory
    if (!(Test-Path $InstallPath)) {
        New-Item -ItemType Directory -Path $InstallPath -Force |
            Out-Null
    }

    # Download Main.ps1
    Write-Host "[1/2] Downloading application..." -ForegroundColor Yellow

    $DownloadUrl = "$BaseUrl/Main.ps1"

    Invoke-WebRequest `
        -Uri $DownloadUrl `
        -OutFile $MainScript `
        -UseBasicParsing

    if (!(Test-Path $MainScript)) {
        throw "Main.ps1 download failed."
    }

    # Execute application
    Write-Host "[2/2] Starting application..." -ForegroundColor Yellow

    & $MainScript

}
catch {
    Write-Host ""
    Write-Host "Installation failed!" -ForegroundColor Red
    Write-Host $_.Exception.Message -ForegroundColor Red
    exit 1
}
