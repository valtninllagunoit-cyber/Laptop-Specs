# Developer setup and validation

Use Windows with an interactive desktop for WPF fixture tests. Install .NET SDK 10.0.404 as pinned by `LaptopSpecs.V2/global.json`; NuGet restores require network access initially. Windows PowerShell 5.1 and PowerShell 7 are exercised independently. Pester 6.2.0 is a pinned development dependency, not a runtime requirement. Restore it from a trusted source into `Tests/Dependencies/Pester-6.2.0/module`; do not commit its binaries or caches. An offline run requires pre-restored SDK targeting/runtime packs, locked NuGet packages and that Pester module.

From the repository root, use an actual SDK executable on PATH:

```powershell
Push-Location LaptopSpecs.V2
try {
    dotnet restore src/LaptopSpecs.App/LaptopSpecs.App.csproj -r win-x64 --locked-mode
    dotnet restore tests/LaptopSpecs.UnitTests/LaptopSpecs.UnitTests.csproj --no-dependencies --locked-mode
    dotnet build src/LaptopSpecs.App/LaptopSpecs.App.csproj -c Release --no-restore
    dotnet test tests/LaptopSpecs.UnitTests/LaptopSpecs.UnitTests.csproj -c Release --no-restore
} finally { Pop-Location }

New-Item -ItemType Directory -Force TestResults | Out-Null
powershell.exe -NoProfile -File LaptopSpecs.V2/tests/Test-HybridAdapter.ps1 -ResultPath TestResults/bridge-51.json
powershell.exe -NoProfile -File LaptopSpecs.V2/tests/Test-Alpha3.ps1 -ResultPath TestResults/alpha3-51.json
powershell.exe -NoProfile -File LaptopSpecs.V2/tests/Test-Autonomy.ps1 -ResultPath TestResults/autonomy-51.json
pwsh -NoProfile -File LaptopSpecs.V2/tests/Test-HybridAdapter.ps1 -ResultPath TestResults/bridge-7.json
pwsh -NoProfile -File LaptopSpecs.V2/tests/Test-Alpha3.ps1 -ResultPath TestResults/alpha3-7.json
pwsh -NoProfile -File LaptopSpecs.V2/tests/Test-Autonomy.ps1 -ResultPath TestResults/autonomy-7.json
powershell.exe -NoProfile -File Tests/Invoke-ReleaseValidation.ps1 -PesterManifest Tests/Dependencies/Pester-6.2.0/module/Pester.psd1 -ResultDirectory TestResults/Pester-51
pwsh -NoProfile -File Tests/Invoke-ReleaseValidation.ps1 -PesterManifest Tests/Dependencies/Pester-6.2.0/module/Pester.psd1 -ResultDirectory TestResults/Pester-7
```

The app/core lockfiles include win-x64 runtime targets; restoring them without the RID fails with NU1004. Restore the test root without recursively changing those project locks, as shown above. Check the runner's parameters before use; test output paths must be private/ignored. NuGet.Config uses nuget.org without credentials. Preserve `packages.lock.json`; review any intentional dependency update. Restore Windows x64 runtime packs before release publishing. Tests include synthetic UI fixtures; they are not permission to start privileged physical probes.

The existing `LaptopSpecs.V2/Build-Release.ps1 -DotNet <sdk-executable>` is a local engineering packager. It is not approved for public executable releases: runtime notices and personal build paths/symbols require a release-policy review first. Never run live probes or deploy scripts as part of generic source validation.

See THIRD_PARTY_NOTICES.md for dependency licensing. Do not commit .tools, caches, build output, TestResults or private diagnostic data.

Synthetic recovery tests place their disposable reports in a unique temporary directory so checkout depth does not trigger the unchanged production report-path limit. Other fixture outputs may use ignored Samples directories. Preserve the production path/containment checks; never weaken them to make a fixture pass. Live probes and package-only MediaGuard checks are separate from these source regressions.
