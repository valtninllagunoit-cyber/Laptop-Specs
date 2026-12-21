# Developer setup and validation

## Requirements

- **Windows 10 or 11 x64** with an interactive desktop. WPF fixture tests need one.
- **.NET SDK 10.0.404**, as pinned by `LaptopSpecs.V2/global.json`. NuGet restore needs network access the first time.
- **Windows PowerShell 5.1** (built in) and **PowerShell 7**. The bridge suites run on both, and the packaging scripts need PowerShell 7.
- **Pester 6.2.0**, for the legacy Pester suite only. It is a development dependency: restore it from a trusted source into `Tests/Dependencies/Pester-6.2.0/module` and do not commit it.

## Build

```powershell
Push-Location LaptopSpecs.V2
dotnet restore src/LaptopSpecs.App/LaptopSpecs.App.csproj -r win-x64 --locked-mode
dotnet restore tests/LaptopSpecs.UnitTests/LaptopSpecs.UnitTests.csproj --no-dependencies --locked-mode
dotnet build src/LaptopSpecs.App/LaptopSpecs.App.csproj -c Release --no-restore
Pop-Location
```

- **Lock files:** the app and core lock files include win-x64 runtime targets, so restoring them without `-r win-x64` fails with NU1004. Restore the test project without recursing into those locks, as shown.
- **Package source:** `NuGet.Config` uses nuget.org only, with no credentials, and keeps packages in an ignored `.nuget/packages` folder.

## Automated tests

```powershell
Push-Location LaptopSpecs.V2
dotnet test tests/LaptopSpecs.UnitTests/LaptopSpecs.UnitTests.csproj -c Release --no-restore
Pop-Location

powershell.exe -NoProfile -ExecutionPolicy Bypass -File LaptopSpecs.V2/tests/Invoke-BridgeSuites.ps1 -ResultDirectory TestResults/ps51
pwsh -NoProfile -File LaptopSpecs.V2/tests/Invoke-BridgeSuites.ps1 -ResultDirectory TestResults/ps7

powershell.exe -NoProfile -File Tests/Invoke-ReleaseValidation.ps1 -PesterManifest Tests/Dependencies/Pester-6.2.0/module/Pester.psd1 -ResultDirectory TestResults/Pester-51
pwsh -NoProfile -File Tests/Invoke-ReleaseValidation.ps1 -PesterManifest Tests/Dependencies/Pester-6.2.0/module/Pester.psd1 -ResultDirectory TestResults/Pester-7
```

- **`Invoke-BridgeSuites.ps1`** runs every `LaptopSpecs.V2/tests/Test-*.ps1` suite on the current host and exits non-zero if any fails. The `Test-Workplace4x/5x` suites replay sanitized fixtures from real inspections, so field defects stay fixed.
- **Fixtures only.** No suite starts an inspection, opens a live utility or writes outside its result directory. Never run live probes as part of source validation.
- **`Test-MediaGuard.ps1`** needs a built runtime. Run it separately with `-RuntimeDirectory <published app folder> -ResultPath <json>`.
- **Output:** keep test output in ignored folders such as `TestResults/`.

## Packaging (local testing only)

```powershell
pwsh -File LaptopSpecs.V2/Build-Release.ps1 -DotNet <path to dotnet.exe>
pwsh -File LaptopSpecs.V2/tools/Package-Portable.ps1 -Revision <revision printed by Build-Release>
```

- `Build-Release.ps1` publishes a self-contained win-x64 build into `Build/`. It verifies the bootstrap assembly order and a ZIP round trip, and derives the revision from a source fingerprint.
- `Package-Portable.ps1` builds the USB launcher, writes the package manifest and produces the portable ZIP with its SHA-256.

Locally built packages contain local build paths and are not approved for public distribution; see [RELEASE-POLICY.md](RELEASE-POLICY.md).

## Rules for contributions

- Keep blocking work off the WPF dispatcher.
- Bound every wait and preserve partial results.
- Never weaken window-identity, privacy, integrity or volume-identity checks to make a test pass.
- Never commit `.tools`, caches, build output, `TestResults` or any real inspection data.

See [THIRD_PARTY_NOTICES.md](../../THIRD_PARTY_NOTICES.md) for dependency licensing.
