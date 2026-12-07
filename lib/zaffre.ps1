# Copyright © 2026 Stony Grey LLC.
# SPDX-License-Identifier: MIT
# Builds and runs zaffre, the command-line form of the Zaffre app (tools/Zaffre.Cli),
# on Windows. lib/zaffre does the same on a Mac.
#
# The tool keeps its own keys and registrations in
# %APPDATA%\zaffre-cli\store.json. That file is a credential.
#
# Usage: lib\zaffre.ps1 <command> [options]
#   lib\zaffre.ps1 --help                 lists the commands
#   lib\zaffre.ps1 scan
#   lib\zaffre.ps1 register --device "Verdigris 2365"
#   lib\zaffre.ps1 get-temperature
#   lib\zaffre.ps1 run script.js
#
# The exit code is the tool's, or 1 when the build fails.
$project = Join-Path (Split-Path -Parent $PSScriptRoot) 'tools/Zaffre.Cli/Zaffre.Cli.csproj'

$output = dotnet build $project --nologo -v quiet 2>&1
if ($LASTEXITCODE -ne 0) {
    $output | ForEach-Object { [Console]::Error.WriteLine($_) }
    exit 1
}

dotnet run --project $project --no-build -- @args
exit $LASTEXITCODE
