param(
    [Parameter(Mandatory=$false)]
    [ValidateSet("user", "project")]
    [string]$Scope = "user",

    [Parameter(Mandatory=$false)]
    [string]$ProjectDir = "."
)

Write-Host "=== Figma Local File Analyzer Skill Installer ===" -ForegroundColor Cyan

# 1. Install prerequisites (Node.js & jq)
Write-Host "Checking Node.js..." -ForegroundColor Gray
if (-not (Get-Command node -ErrorAction SilentlyContinue)) {
    Write-Host "Node.js not found. Installing via winget..." -ForegroundColor Yellow
    winget install OpenJS.NodeJS.LTS --accept-source-agreements --accept-package-agreements
    if ($LASTEXITCODE -ne 0) {
        Write-Error "Failed to install Node.js. Please install it manually."
        exit 1
    }
} else {
    Write-Host "Node.js is already installed: $(node --version)" -ForegroundColor Green
}

Write-Host "Checking jq..." -ForegroundColor Gray
if (-not (Get-Command jq -ErrorAction SilentlyContinue)) {
    Write-Host "jq not found. Installing via winget..." -ForegroundColor Yellow
    winget install jqlang.jq --accept-source-agreements --accept-package-agreements
    if ($LASTEXITCODE -ne 0) {
        Write-Error "Failed to install jq. Please install it manually."
        exit 1
    }
} else {
    Write-Host "jq is already installed: $(jq --version)" -ForegroundColor Green
}

# 2. Install fig2json globally
Write-Host "Installing fig2json globally via npm..." -ForegroundColor Gray
npm install -g fig2json
if ($LASTEXITCODE -ne 0) {
    Write-Warning "npm global install failed. We will fallback to using 'npx fig2json' dynamically."
} else {
    Write-Host "fig2json installed successfully!" -ForegroundColor Green
}

# 3. Determine destination directory
$destDir = ""
if ($Scope -eq "user") {
    $destDir = "$HOME\.agents\skills\figma-local-analyzer"
} else {
    $destDir = "$ProjectDir\.agents\skills\figma-local-analyzer"
}

# Ensure destination parent directory exists
$parentDir = [System.IO.Path]::GetDirectoryName($destDir)
if (-not (Test-Path $parentDir)) {
    New-Item -ItemType Directory -Force -Path $parentDir | Out-Null
}

# Copy skill files from the current folder (if running locally) or clone if running standalone
if (Test-Path "$PSScriptRoot\figma-local-analyzer") {
    Write-Host "Copying skill to destination: $destDir" -ForegroundColor Gray
    Copy-Item -Path "$PSScriptRoot\figma-local-analyzer" -Destination $destDir -Recurse -Force
} else {
    # Standalone running: Clone the repository first
    Write-Host "Cloning figma-local-analyzer repository..." -ForegroundColor Gray
    $tempDir = Join-Path $env:TEMP ([System.IO.Path]::GetRandomFileName())
    New-Item -ItemType Directory -Force -Path $tempDir | Out-Null
    git clone https://github.com/whiterabb17/figma-local-analyzer.git $tempDir
    if ($LASTEXITCODE -ne 0) {
        Write-Error "Failed to clone repository."
        exit 1
    }
    Write-Host "Copying skill to destination: $destDir" -ForegroundColor Gray
    Copy-Item -Path "$tempDir\figma-local-analyzer" -Destination $destDir -Recurse -Force
    Remove-Item $tempDir -Recurse -Force
}

Write-Host "Successfully installed figma-local-analyzer skill to $destDir!" -ForegroundColor Green
