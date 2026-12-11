#!/bin/sh
# Build the diagnostic and FOCAL ROMs with NASM, build the C# emulator,
# and run the acceptance tests.
set -e
cd "$(dirname "$0")"

# Framework-dependent apphosts need DOTNET_ROOT when dotnet lives in a
# non-standard prefix (a nix store path, ~/workspace/tools, ...).
# Nix's SDK keeps the runtime under share/dotnet, a plain install in
# the prefix root — try both.
if [ -z "$DOTNET_ROOT" ] && command -v dotnet >/dev/null 2>&1; then
    _dotnet_bin_dir="$(dirname "$(readlink -f "$(command -v dotnet)")")"
    for _candidate in "$_dotnet_bin_dir" "$_dotnet_bin_dir/.." "$_dotnet_bin_dir/../share/dotnet"; do
        if [ -d "$_candidate/host" ]; then
            DOTNET_ROOT="$_candidate"
            export DOTNET_ROOT
            break
        fi
    done
    unset _dotnet_bin_dir _candidate
fi

make -C rom diag.rom tape-diag.rom focal.rom
dotnet build Ruddy/Ruddy.csproj -c Release -o build/
dotnet build Ruddy.SelfTest/Ruddy.SelfTest.csproj -c Release -o build/
./build/Ruddy.SelfTest rom/diag.rom rom/focal.rom rom/tape-diag.rom
echo
echo "Built: build/ruddy, rom/diag.rom, rom/tape-diag.rom, rom/focal.rom"
echo "Run:   ./build/ruddy --rom rom/focal.rom --tapes ./tapes"
