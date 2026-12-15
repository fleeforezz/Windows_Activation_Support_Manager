
# ============================================================
# Windows Activation Support Manager
# Bootstrap Installer v1.1.0
# ============================================================

$ErrorActionPreference = "Stop"

$GitHubOwner = "fleeforezz"
$Repository  = "Windows_Activation_Support_Manager"
$Branch      = "main"

$BaseUrl = "https://raw.githubusercontent.com/$GitHubOwner/$Repository/$Branch"

$InstallPath = Join-Path $env:ProgramData "WindowsActivationSupportManager"
$MainScript = Join-Path $InstallPath "Main.ps1"

try {
    Clear-Host

    Write-Host "============================================" -ForegroundColor Cyan
    Write-Host " WINDOWS ACTIVATION SUPPORT MANAGER" -ForegroundColor Cyan
    Write-Host " BOOTSTRAP v1.1.0" -ForegroundColor Gray
    Write-Host "============================================" -ForegroundColor Cyan

    # Administrator check
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)

    if (!$principal.IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator
    )) {
        throw "Please run PowerShell as Administrator."
    }

    # TLS
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

    # Create installation directory
    New-Item -ItemType Directory -Path $InstallPath -Force |
        Out-Null

    # Download Main.ps1
    Write-Host "`n[1/3] Downloading Main.ps1..." -ForegroundColor Yellow

    $DownloadUrl = "$BaseUrl/Main.ps1"

    Invoke-WebRequest `
        -Uri $DownloadUrl `
        -OutFile "$MainScript.tmp" `
        -UseBasicParsing

    # Validate download
    if (!(Test-Path "$MainScript.tmp")) {
        throw "Download failed."
    }

    $file = Get-Item "$MainScript.tmp"

    if ($file.Length -eq 0) {
        Remove-Item "$MainScript.tmp" -Force
        throw "Main.ps1 is empty. Please check GitHub repository."
    }

    # Replace old version only after successful download
    Move-Item "$MainScript.tmp" $MainScript -Force

    Write-Host "[2/3] Download completed." -ForegroundColor Green

    # Execute
    Write-Host "[3/3] Starting application..." -ForegroundColor Yellow

    $scriptContent = Get-Content -Path $MainScript -Raw -Encoding UTF8
    Invoke-Expression $scriptContent

}
catch {
    Write-Host "`n============================================" -ForegroundColor Red
    Write-Host " APPLICATION ERROR" -ForegroundColor Red
    Write-Host "============================================" -ForegroundColor Red

    Write-Host $_.Exception.Message -ForegroundColor Red

    exit 1
}
