# Known issues and validation limits

Alpha 5.4 status. Physical results come from a small number of real inspections. Everything else comes from automated tests on synthetic fixtures.

## Physical validation

- **No physical inspection on 5.4 yet.** Its changes (System Information column check, `winver` owner-block omission, Storage retry preference and CIM fallbacks, memory and battery wording) are covered by automated tests only.
- **Physical coverage so far:**
  - Windows 10 on an Intel NUC mini PC and on an HP notebook with a hard disk;
  - a Dell laptop on an earlier alpha;
  - development testing on Windows 11.
- **Not covered:** multi-GPU, multi-display, high-DPI and many OEM configurations have not been validated. Compatibility is not universal.

## Screenshot capture

- **Advanced Display on Windows 10:** capture has failed on every Windows 10 machine tested, because Settings never exposes a verifiable page. The display adapter's Monitor tab is captured as labeled alternative evidence.
- **Task Manager compact view on Windows 10:** the one-time relaunch recovery is implemented but not yet observed on hardware. On one slow notebook, CPU page navigation took 33 s; 5.4 adds step timing to diagnose it.
- **Activation:** the Settings window sometimes never opens on Windows 10. The read-only `slmgr /xpr` dialog is used as the alternative.
- **Open Task Manager:** a Task Manager window the user already has open, minimized, can make Task Manager targets fail during development testing.

## Performance

- **Slow, disk-bound hosts are slow.** One Windows 10 notebook, with its hard disk at 100% active time and running from a USB 2.0 drive, measured:
  - about 112 s from launch to dashboard, with package verification about 36 s;
  - about 98 s of discovery;
  - about 330 s of automatic collection.

  A USB 3.0 drive is faster in synthetic benchmarks. Its effect on a full physical inspection has not been measured yet.
- **First-wave discovery:** collectors can time out (40–46 s) on saturated hosts before their retry succeeds.

## Reporting

- **Battery health** is a capacity ratio from the battery gauge, not a runtime test. Some gauges never measure wear, and the report adds a caveat when full charge is at or above design. A cycle count is shown only when Windows reports one.
- **Memory speed** is shown as Windows reports it (MHz); it is not converted.
- **Detection is not function:** a component Windows detects is not proven to work.

## Tests and tooling

- **Flaky test:** `QuickInspectionTests.AuthorizedStartRunsOnceContinuesAfterFailureAndRetriesOnlyMissing` is timing-sensitive and has failed once under heavy machine load.
- **Encoding:** `AI-Summary.txt` is UTF-8 without a byte-order mark. Windows PowerShell 5.1 `Get-Content` shows some separators incorrectly; Notepad does not.
- **No public binaries:** packages built from source contain local build paths and are for testing only.

`UNKNOWN` and `REQUIRES VERIFICATION` are deliberate, truthful outcomes. A missing screenshot is not proof of a hardware fault.
