# Architecture

Laptop Specs is a portable C# / .NET 10 WPF application. It orchestrates isolated Windows PowerShell workers for hardware discovery and genuine screenshot capture. This document describes the current Alpha 5.4 source in `LaptopSpecs.V2`.

```mermaid
flowchart TB
  subgraph USB[Inspection USB drive]
    L[START launcher<br/>tools/QuickUsbLauncher.cs]
    P[Versioned package folder<br/>Package Manifest.json]
    R[(Report folders)]
  end
  L -->|pins volume GUID, requests UAC| M[Program.Main<br/>WPF-free bootstrap]
  M -->|SHA-256 of every file| PV[PackageVerifier]
  PV --> D[WPF dashboard<br/>MainWindow / QuickView]
  D --> VM[InspectionViewModel]
  VM --> QI[QuickInspection]
  QI --> CR[CollectorRunner]
  CR --> CW[PowerShell 5.1 collector workers<br/>scripts/Collectors]
  QI --> HE[HybridEvidenceRunner / CaptureBroker]
  HE --> EW[PowerShell capture workers<br/>Invoke-EvidenceWorker.ps1]
  EW --> UT[Windows utilities]
  EW --> ID{Window ownership,<br/>page and device identity}
  ID -->|verified| EV[EvidenceRecord<br/>EvidenceWorkspace]
  ID -->|not verified| AL[Alternative evidence<br/>or explicit failure state]
  VM --> RW[ReportWriter]
  RW --> TS[Transactional save<br/>stage → commit → verify]
  TS --> R
  QI -.-> J[CaptureJournal / PerformanceJournal<br/>StartupTimeline]
```

## Presentation layer (WPF)

- **Code:** `src/LaptopSpecs.App` holds the dashboard (`MainWindow`, `QuickView`), the evidence preview and `InspectionViewModel`.
- **Dispatcher rule:** view-model state changes only on the WPF dispatcher. Collectors, captures, volume checks and saves run on background tasks and post results back as snapshots.
- **Screenshot-first:** the main screen shows the evidence cards and one primary action at a time. Technical tools live in an Advanced area.
- **Startup:** `Program.Main` deliberately does not load WPF. Package verification completes before any UI assembly is loaded, and a test checks the bootstrap assembly list.

## Hardware discovery layer

- **Collectors:** `scripts/Collectors`, including `Invoke-Collector.ps1`, `Providers41.ps1` and `Licensing45.ps1`. They query CIM/WMI, the Storage module, `powercfg` and native display APIs.
- **Read-only:** they never change system settings.
- **Merging:** each collector returns structured observations. The C# core merges them into typed models: computer profile, storage classification and graphics identity.
- **Fallbacks:** when a primary provider times out, read-only fallbacks fill the gaps, for example CIM `MSFT_PhysicalDisk` and `MSFT_Partition` when the Storage cmdlets stall.
- **Failure states:** an unavailable or failed query is reported as such, never as a negative result. "Query failed" is never shown as "Not detected".

## PowerShell worker isolation

- **Runner:** `CollectorRunner` starts every collector and capture target in its own Windows PowerShell 5.1 process.
- **Isolation:** each worker runs from a private working directory, so Windows PowerShell 5.1 (a .NET Framework host) never resolves the application's .NET 10 assemblies.
- **Timeouts:** waits are bounded. A collector that times out is retried once, and partial results are always kept.
- **Retry preference** (`CollectorPreference`) decides when a retry replaces an earlier result: a complete or higher-ranked result wins. For Storage, a retry that resolves more disks without losing any also wins.
- **Standby worker:** while one capture runs, the next capture worker can be prepared, so its start-up time overlaps.

## Windows UI Automation and screenshot identity

Capture scripts in `scripts/Legacy/Scripts` (`ScreenshotCapture.ps1`, `ScreenshotNative.cs`, `TaskManagerNavigation164.ps1` and others) open the genuine Windows utility. Before keeping a screenshot, they navigate with UI Automation and prove:

1. **Ownership.** The window belongs to a process this inspection started, or one it can prove it owns.
2. **Page identity.** The requested page is shown, for example the Task Manager *Memory* page or the Settings *Activation* heading.
3. **Device identity.** When several devices exist, the page refers to the intended device (GPU, disk or display).
4. **Content readiness.** The window has finished painting.
   - System Information's value column must be readable.
   - Activation status rows must contain ink.
   - Console pages must be complete.

**Privacy crops** remove only regions that contain private data. The `winver` registered-owner block, product-key controls and registration identifiers are removed. The kept pixels are never altered. Only windows the inspection proved it opened are closed afterwards.

## Primary and alternative evidence

- **Plans:** `InspectionEvidencePlan` and `EvidenceCoverage` give each target a primary capture and, where Windows offers one, an alternative.
- **Alternative examples:**
  - Display → the adapter's Monitor tab.
  - GPU on a generic display driver → adapter properties.
  - Activation → the read-only `slmgr /xpr` dialog.
  - CPU identity → the System Information processor row.
- **Six evidence states:** Captured, Alternative Evidence, Unavailable, Not Applicable, Capture Failed and Requires Verification. Every surface uses these.
- **Counting:** alternatives are counted separately from primary captures.
- **Expected absence:** a capability the computer lacks, such as a battery, is not an automation failure.

## Structured inspection models

- **Models:** `ComputerProfile`, `InspectionSummary`, `GraphicsIdentity`, `ActivationReview` and `RegistrationSummary` turn raw observations into report lines. Each line has a stated confidence and its limitations.
- **Wording rules:**
  - Memory speed is shown as Windows reports it.
  - Battery health is a capacity ratio, with a caveat when the gauge reads at or above design.
  - A generic monitor name is not presented as a model.
  - Activation and embedded OEM key *presence* are separate facts.

## Report generation

- **Writer:** `ReportWriter` produces the HTML inspection report, the JSON data and `AI-Summary.txt` (a plain-text summary for listing assistants), plus each retained screenshot with its description.
- **Sanitizer:** report text passes through a strict sanitizer that removes key-like and account-like content before anything shareable is written.

## Diagnostic logging

- **Journals:** `CaptureJournal` keeps a private, ordered timeline of every stage, provider, attempt and failure. `PerformanceJournal` and `StartupTimeline` record stage durations from launcher start to save.
- **Off the critical path:** timeline writes are coalesced on a background queue, so a slow USB drive does not stall collection. Failed writes are retained and retried, never silently dropped.
- **Coordination:** `MediaWriteGate` holds early discovery writes back briefly, so they do not compete with collector start-up.
- **Shareable output:** a sanitized diagnostics file can be shared. Raw logs stay private on the inspection drive.

## Transactional saving

- **Stage, then commit:** the report folder is written to a staging directory with write-through. It is moved into place only when complete, then re-read and verified against SHA-256 hashes.
- **On failure:** recoverable evidence and a recovery manifest are kept, and success is never reported.
- **Destination:** reports are written only to the drive the application was launched from.

## Package and report integrity

- **Manifest:** `PackageVerifier` hashes every file in the package against `Package Manifest.json` on every launch, before the dashboard is built.
- **No caching:** results are never cached between launches.
- **Identity:** the launcher and the application identify the inspection drive by volume GUID (`InspectionVolumeIdentity`), not by drive letter.
- **Media checks:** if the volume changes during an inspection, writing stops.

## Portable USB deployment

`Build-Release.ps1` publishes a self-contained win-x64 build. `tools/Package-Portable.ps1` then:
- builds the .NET Framework launcher from `tools/QuickUsbLauncher.cs`;
- writes the package manifest;
- produces a portable ZIP with its SHA-256.

Deployment rules:
- Each version goes into its own folder, and older versions are kept as fallbacks.
- Files are copied with create-only writes, the launcher last, then read back and verified with a verification-only startup (`--verify-package`).

## Legacy engine

The v1.6.4 PowerShell application remains in `Portable/LAPTOP SPEC` for provenance and compatibility tests. Its capture scripts were carried into `LaptopSpecs.V2/scripts/Legacy` and extended. No private inspection artifacts are needed to build or test the source.
