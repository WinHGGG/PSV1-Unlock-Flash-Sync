[CmdletBinding()]
param([switch]$Test)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$project = Join-Path $PSScriptRoot 'V1BootDisk.csproj'
& dotnet build $project --nologo -c Release
if ($LASTEXITCODE -ne 0) { throw "Application build failed ($LASTEXITCODE)" }
if ($Test) {
    & dotnet build (Join-Path $PSScriptRoot 'tests\Offline.csproj') --nologo -c Release
    if ($LASTEXITCODE -ne 0) { throw "Test build failed ($LASTEXITCODE)" }
    & (Join-Path $PSScriptRoot 'tests\bin\Release\net48\Offline.exe')
    if ($LASTEXITCODE -ne 0) { throw "Offline checks failed ($LASTEXITCODE)" }
}
Get-FileHash -LiteralPath (Join-Path $PSScriptRoot 'bin\Release\net48\V1BootDisk.exe') -Algorithm SHA256 | Format-List
