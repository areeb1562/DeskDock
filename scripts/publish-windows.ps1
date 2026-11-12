param(
    [string]$OutputDir = "$PSScriptRoot\..\publish\agent"
)

$ErrorActionPreference = "Stop"

$resolvedOutputDir = [System.IO.Path]::GetFullPath($OutputDir)
$targetExe = Join-Path $resolvedOutputDir "DeskDock.Agent.exe"

# Stop only the copy executing from the publish folder so single-file overwrite succeeds cleanly.
$runningTargets = Get-Process -Name "DeskDock.Agent" -ErrorAction SilentlyContinue | Where-Object {
    try {
        $_.Path -and ([System.IO.Path]::GetFullPath($_.Path) -ieq $targetExe)
    } catch {
        $false
    }
}
if ($runningTargets) {
    Write-Host "Stopping running DeskDock.Agent instance so $targetExe can be updated..."
    $runningTargets | Stop-Process -Force
    $runningTargets | Wait-Process -Timeout 10 -ErrorAction SilentlyContinue
}

Write-Host "Publishing standalone single-file DeskDock.Agent to $OutputDir..."
if (Test-Path $OutputDir) {
    Remove-Item "$OutputDir\*" -Recurse -Force -ErrorAction SilentlyContinue
}
dotnet publish "$PSScriptRoot\..\agent\src\DeskDock.Agent\DeskDock.Agent.csproj" `
    -c Release `
    -r win-x64 `
    --self-contained true `
    -p:PublishSingleFile=true `
    -p:IncludeNativeLibrariesForSelfExtract=true `
    -p:EnableCompressionInSingleFile=true `
    -p:DebugType=none `
    -o $OutputDir
if ($LASTEXITCODE -ne 0) {
    exit $LASTEXITCODE
}

Write-Host ""
Write-Host "Published standalone single-file executable! Run: $OutputDir\DeskDock.Agent.exe"
