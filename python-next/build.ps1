#!/usr/bin/env pwsh
#
# build.ps1
#
# Builds the python-next container image using Podman.
# Equivalent to 'make' / 'make build' on systems without make.
#
# USAGE:
#
#   PS> .\build.ps1
#   PS> .\build.ps1 -Tag dev

param(
    [string]$Image = 'python-next',
    [string]$Tag   = 'latest'
)

$ErrorActionPreference = 'Stop'

$ref = "${Image}:${Tag}"
Write-Host "Building $ref ..."

& podman build -t $ref .

if ($LASTEXITCODE -ne 0) {
    Write-Host "error: build failed - check output above." -ForegroundColor Red
    exit 1
}

Write-Host "[ok] Built $ref"
