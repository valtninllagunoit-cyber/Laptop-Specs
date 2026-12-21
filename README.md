# Laptop Specs — Portable Windows Hardware Inspection and Evidence Collection

A portable Windows application that inventories a computer's hardware, captures genuine screenshots of the Windows utilities that prove it, and produces structured, integrity-checked inspection reports. It runs from a USB drive. Nothing is installed on the computer being inspected.

**Status: Alpha 5.4 (`2.0.0-alpha.5.4-quick`), a development release.** This is not production software. Automated regression tests pass, and earlier alphas have been run on physical Windows 10 machines. The Alpha 5.4 changes are verified by automated tests only, and no physical inspection has been run on 5.4 yet. No executable is published; build from source. See [Known limitations](#12-known-limitations).

## 1. Project overview

Laptop Specs follows one fixed workflow: **Launch → Automatic collection → Review screenshots → Save All Images → Confirm.** A technician launches it from a USB drive and approves UAC. The application then collects specifications, opens the relevant Windows utilities and verifies each captured window before keeping it. It saves a report folder of screenshots plus HTML, JSON and plain-text summaries. Technical tools stay in an Advanced area, so the main screen remains screenshot-first.

It is a C# / .NET 10 WPF application that orchestrates isolated Windows PowerShell workers. It is a portfolio project in software engineering and IT automation, and it is used in practice for inspecting laptops, desktops and mini PCs before refurbishment or resale.

## 2. Problem being solved

Listing a used or recycled computer accurately takes a series of manual steps:

- opening System Information, Task Manager, Settings, `winver`, the battery report and other utilities one by one;
- taking screenshots and transcribing specifications;
- working out which values can be trusted.

This is slow, inconsistent between technicians, and error-prone on machines with generic drivers, missing batteries or partially failing hardware.

Laptop Specs automates that sequence while keeping the evidence genuine:

- **Real windows only.** Screenshots come from the real Windows utilities. They are never redrawn or synthesized.
- **Honest outcomes.** When a capture cannot be verified, the application says so ("Requires Verification", "Capture Failed", "Unavailable") instead of guessing.
- **No inflated claims.** It never claims that hardware works just because Windows detects it.

## 3. Features

- **Portable deployment.**
  - Runs from a USB drive as a self-contained .NET application; no installation or runtime is needed on the inspected computer.
  - The drive is identified by its volume GUID, not by drive letter.
  - Reports are written to the drive the application was launched from.
- **Automatic hardware inventory.**
  - System model, CPU, memory (capacity, type, slots, speed as Windows reports it), storage (drive type, bus, capacity, internal or external), graphics (dedicated and shared memory, generic-driver detection), displays, and battery (design and full-charge capacity; cycle count only when Windows reports one).
- **Genuine Windows screenshots:**
  - System Information;
  - Task Manager CPU, Memory, Disk and GPU pages;
  - Settings → Advanced display;
  - the native battery report;
  - `winver`;
  - Settings → Activation;
  - `dsregcmd /status` for Remote Management.
- **Capability-aware alternative evidence.**
  - When a primary capture is not possible, a clearly labeled alternative is used, for example the display adapter's Monitor tab, or the read-only `slmgr /xpr` licensing dialog.
  - Alternatives are counted separately and never reported as primary evidence.
  - A capability the computer genuinely lacks (for example, no battery) is "Not Applicable", not a failure.
- **Windows Activation Status.**
  - Licensing state, channel and license type are reported separately.
  - **Embedded OEM product key presence** is reported as Detected or Not detected. The key itself is never read into reports or shown.
  - Licensing is never changed: no activation, key entry or `slmgr` changing commands.
- **Remote management inspection.** Captures `dsregcmd /status` pages and summarizes Entra ID, domain and MDM state. Account and tenant identifiers are excluded from shareable output.
- **Reports.**
  - An HTML inspection report, a JSON data file, and a plain-text "AI-Summary" designed for pasting into a listing assistant.
  - Per-image descriptions and limitations.
- **SHA-256 integrity.**
  - Every package file is verified against a manifest on every launch.
  - Saved reports are verified after writing.
  - Saving is transactional: files are staged, then committed.
- **Diagnostics and performance instrumentation.**
  - A private timeline of every stage, a startup timeline, a performance summary, and sanitized shareable diagnostics.
- **Automated regression testing.** C#, PowerShell bridge and Pester suites run on both Windows PowerShell 5.1 and PowerShell 7.

## 4. Application architecture

```mermaid
flowchart LR
  L[USB launcher<br/>volume pin + UAC] --> V[Package verification<br/>SHA-256 manifest]
  V --> UI[WPF dashboard<br/>InspectionViewModel]
  UI --> Q[QuickInspection<br/>orchestration]
  Q --> C[Collector runner]
  C --> W1[Isolated PowerShell 5.1<br/>collector workers]
  Q --> E[Evidence runner]
  E --> W2[Isolated capture workers<br/>UI Automation + window identity]
  W2 --> U[Windows utilities<br/>msinfo32, Task Manager, Settings, winver, ...]
  Q --> R[Report writer<br/>HTML / JSON / AI-Summary]
  R --> S[Transactional save<br/>+ SHA-256 verification]
  Q -.-> D[Diagnostic timeline<br/>and performance journal]
```

- **Presentation:** WPF (`LaptopSpecs.App`). All blocking work runs off the dispatcher.
- **Core:** `LaptopSpecs.Core`: collectors, evidence identity, inspection models, reporting, diagnostics and integrity.
- **Workers:** each collector or capture target runs in its own Windows PowerShell 5.1 process, with bounded timeouts, an isolated working directory and no .NET runtime assemblies on its load path. A timed-out collector is retried once, and partial results are kept.

Details: [docs/public/ARCHITECTURE.md](docs/public/ARCHITECTURE.md).

## 5. Technology stack

| Area | Technology |
|---|---|
| Application | C#, .NET 10 (`net10.0-windows`), WPF, self-contained win-x64 publish |
| Hardware discovery | Windows PowerShell 5.1 (CIM/WMI, Storage module, `powercfg`), PowerShell 7 compatible |
| Screen automation | Windows UI Automation, Win32 window identity and capture |
| Testing | xUnit, PowerShell bridge suites, Pester 6 |
| Packaging | PowerShell 7 build and packaging scripts; .NET Framework USB launcher |

## 6. Inspection workflow

1. **Launch** `START Laptop Specs <version>.exe` from the USB drive.
   - The launcher pins the drive's volume identity and requests elevation.
   - The application verifies every package file before its window opens.
2. **Automatic collection** starts after one consent prompt.
   - Specifications are collected in parallel, isolated workers.
   - Screenshots are then captured target by target, with ownership, page and device checks.
3. **Review screenshots.** Each target shows Captured, Alternative Evidence, Unavailable, Not Applicable, Capture Failed or Requires Verification. **Retry Missing** re-attempts only missing targets.
4. **Save All Images** writes the report folder transactionally to the launch drive and verifies it.
5. **Confirm.** The technician confirms the result. Nothing is approved automatically.

## 7. Building from source

Requirements:
- Windows 10 or 11 x64.
- .NET SDK 10.0.404 (pinned in `LaptopSpecs.V2/global.json`).
- Windows PowerShell 5.1.
- PowerShell 7, for the packaging scripts.

```powershell
cd LaptopSpecs.V2
dotnet restore src/LaptopSpecs.App/LaptopSpecs.App.csproj -r win-x64 --locked-mode
dotnet restore tests/LaptopSpecs.UnitTests/LaptopSpecs.UnitTests.csproj --no-dependencies --locked-mode
dotnet build src/LaptopSpecs.App/LaptopSpecs.App.csproj -c Release --no-restore
```

The lock files pin every NuGet dependency, and `NuGet.Config` uses nuget.org only. A self-contained portable package is produced with `LaptopSpecs.V2/Build-Release.ps1` and `LaptopSpecs.V2/tools/Package-Portable.ps1`. See [docs/public/DEVELOPMENT.md](docs/public/DEVELOPMENT.md).

## 8. Running automated tests

```powershell
cd LaptopSpecs.V2
dotnet test tests/LaptopSpecs.UnitTests/LaptopSpecs.UnitTests.csproj -c Release --no-restore
cd ..
powershell -NoProfile -ExecutionPolicy Bypass -File LaptopSpecs.V2/tests/Invoke-BridgeSuites.ps1 -ResultDirectory TestResults/ps51
pwsh -NoProfile -File LaptopSpecs.V2/tests/Invoke-BridgeSuites.ps1 -ResultDirectory TestResults/ps7
```

Results for this source on the development computer, from a clean checkout:

| Suite | Result |
|---|---|
| .NET (xUnit) | **383 / 383 passed** |
| PowerShell bridge suites, Windows PowerShell 5.1 | **398 checks in 16 suites passed** |
| PowerShell bridge suites, PowerShell 7 | **398 checks in 16 suites passed** |
| Pester, each host | **28 / 28 passed** |

All tests use synthetic fixtures. They exercise collectors, evidence rules, privacy filtering, reporting and recovery. They do not certify genuine screenshots on physical hardware. One timing-sensitive .NET test (`QuickInspectionTests.AuthorizedStartRunsOnceContinuesAfterFailureAndRetriesOnlyMissing`) has failed once under heavy machine load and passed on rerun.

## 9. Portable deployment

The packaging step produces a folder `Laptop Specs Alpha <version> - <revision>` and a `START Laptop Specs <version>.exe` launcher for the drive root.

- **Versioned folders.** Each version goes into its own folder, and older versions stay beside it as fallbacks.
- **Verified copies.** Deployment copies with create-only writes and the launcher last, then reads back every byte and runs a verification-only startup.
- **Integrity on every launch.** The application verifies every package file against its SHA-256 manifest before opening and refuses to run from a modified package. Verification results are never cached between launches.
- **No public executable yet.** Use a package built from source.

## 10. Performance engineering

Every launch and inspection records a stage-by-stage timeline, which has driven a series of measured changes:

- **Startup.**
  - A lightweight native status window appears immediately.
  - The package is verified once, by the elevated process, before the dashboard is built.
  - WPF is not loaded until verification passes.
  - The WinForms dependency (23 MB) was removed.
- **Collection.**
  - Collectors run in parallel isolated workers.
  - Timed-out collectors are retried once, keeping any partial result.
  - The next capture worker starts while the current capture finishes.
- **USB writes.**
  - Diagnostic timeline writes are coalesced off the critical path.
  - Early discovery writes wait briefly for collector start-up instead of competing with it.

**USB drive comparison (December 2026).** Physical runs showed that a slow USB 2.0 flash drive dominated startup and write-heavy stages. The same benchmark was then run on the development computer against the original USB 2.0 drive and a USB 3.0 replacement (Kingston DataTraveler 3.0, negotiated at SuperSpeed). Each figure is the median of three runs:

| Measurement | USB 2.0 drive | USB 3.0 drive |
|---|---|---|
| Small-file writes (300 × 16 KiB, write-through) | ≈5 files/s | ≈32 files/s |
| Large-file write (64 MiB, write-through) | 4.9 MB/s | 11.5 MB/s |
| Full package read with Windows cache bypassed (296 files, 139 MB) | 13.8 s | 7.1–7.9 s |
| 100 flushed diagnostic-log writes | 3.4 s | 1.4 s |

**These gains come from the hardware, not the code.** Running the identical application build on both drives isolated the drive's effect. The newer application build read at the same speed as the old one on the new drive, as expected. They are synthetic measurements on one development computer. They do not mean a full inspection becomes faster by the same proportion. Inspection time also depends on the inspected computer's own CPU and disk, and a physical run from the new drive has not yet been measured. While searching for a replacement, a different USB 3.0 drive disconnected under sustained writes; it was rejected because a disconnect during saving would lose a report.

## 11. Privacy and security

- **Product keys.** Only OEM product key *presence* is stored. Keys, account names, tenant and device registration IDs are excluded from shareable output.
- **Registration data in screenshots.** The `winver` capture omits the registered owner and organization block.
- **Private data stays on the drive.** Working data, logs and original reports are private to the inspection drive. Shareable diagnostics are sanitized.
- **No weakened security.**
  - UAC is never bypassed.
  - Windows Defender, security settings and licensing are never modified.
  - Nothing is installed on the inspected computer.
  - No telemetry.
- **Owned windows only.** Only windows the application has proven it opened are closed.
- **Integrity.** Package and report integrity are verified with SHA-256.
- **Public repository.** This repository contains no real inspection reports, screenshots, serial numbers or device identifiers. Test fixtures are synthetic or sanitized.

See [docs/public/EVIDENCE-PRIVACY.md](docs/public/EVIDENCE-PRIVACY.md) and [SECURITY.md](SECURITY.md).

## 12. Known limitations

- **Not physically proven.** The Alpha 5.4 changes have been verified by automated tests only. Earlier alphas have physical runs on Windows 10 (an Intel NUC mini PC and an HP notebook) and on a Dell laptop. Windows 11 testing has been done on the development computer.
- **Advanced Display on Windows 10.** Capture fails on every Windows 10 machine tested so far. The Monitor-tab alternative is used instead.
- **Task Manager on Windows 10.** Recovery when Task Manager starts in compact view is implemented but not yet physically proven.
- **Slow host computers.** On a heavily loaded hard-disk computer, startup and discovery are slow: about 112 s from launch to dashboard and about 330 s of automatic collection on one Windows 10 notebook, measured on Alpha 5.3.
- **Battery reporting.** Health is a capacity ratio from the battery gauge, not a runtime test. Some gauges do not measure wear; the report says so.
- **Limited hardware coverage.** Not validated across multi-GPU, multi-display, high-DPI or all OEM configurations. Compatibility is not universal.
- **No published binaries.** Packages built from source are for testing.

See [docs/public/KNOWN-ISSUES.md](docs/public/KNOWN-ISSUES.md).

## 13. Development roadmap

1. Physical validation of Alpha 5.4 from a USB 3.0 drive, on the same Windows 10 notebook as the last run.
2. Faster first-wave discovery on slow, disk-bound hosts, guided by the new timeline data.
3. Windows 10 Advanced Display capture, and proof of Task Manager compact-view recovery.
4. Windows 11 physical validation with vendor graphics drivers; a broader hardware and DPI matrix.
5. Reproducible, correctly licensed binary releases.

See [ROADMAP.md](ROADMAP.md) and [CHANGELOG.md](CHANGELOG.md).

## 14. License

Original project code is licensed under the [MIT License](LICENSE), copyright 2026 Alex Valentin Llaguno. Third-party components retain their own licenses and notices; see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). This project is not affiliated with or endorsed by Microsoft, Kingston, HP, Dell or Intel.

Contributions: see [CONTRIBUTING.md](CONTRIBUTING.md) and [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md). The legacy v1.6.4 PowerShell engine remains in `Portable/LAPTOP SPEC` for compatibility tests.
