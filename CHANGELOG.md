# Changelog

Dates are 2026. "Physically confirmed" means verified on a real inspection run; everything else is verified by automated tests. Inspection reports and engineering records stay private.

## Alpha 5.4 — December 21 (`2.0.0-alpha.5.4-quick`)

From an Alpha 5.3 field inspection of a Windows 10 HP notebook with a fully loaded hard disk. All changes are covered by automated tests and have not yet run on a physical machine.

- **System Information:** the value column is re-fitted after the page loads and must be readable before capture. Previously an image could show one letter per value.
- **Windows Version privacy:** the `winver` image now omits the "licensed to" block containing the registered owner and organization. The capture fails closed if that block cannot be separated.
- **Storage reliability:**
  - A retry that identifies more disks replaces an earlier partial result.
  - Read-only CIM `MSFT_PhysicalDisk` and `MSFT_Partition` queries supply drive type and the Windows partition when the Storage cmdlets time out.
- **Report accuracy:**
  - Memory speed is reported as Windows reports it (MHz).
  - Battery health at or above 100% carries a note that the gauge may not measure wear.
- **Diagnostics:** Task Manager navigation steps are timed in the private trace.

## Alpha 5.3 — December 20

- **Discovery:** the first diagnostic writes on slow USB media wait, at most 5 s, for collector start-up.
- **Workspace timing:** workspace creation and timeline writes record per-step timing.
- **Report wording:**
  - The licensing-dialog explanation is no longer clipped by the report privacy filter.
  - Long explanations end at a sentence boundary.
- **Display alternative:** now includes the refresh rate shown on the Monitor tab.

## Alpha 5.2 — December 18

- **Task Manager recovery (Windows 10):** if Task Manager expands from compact view but never exposes its tabs, the instance the inspection opened is closed and relaunched once. The System Information processor row is a labeled CPU-identity alternative.
- **Windows Activation Status:**
  - Renamed on every surface.
  - The licensing result is shown even when the screenshot fails.
  - The read-only `slmgr /xpr` dialog is an alternative. Licensing-changing commands are never used.
- **GPU and Display wording:** shared and dedicated memory are separated, and a generic monitor name is not called a model.

## Alpha 5.1 — December 18

- **Evidence states:** six states (Captured, Alternative Evidence, Unavailable, Not Applicable, Capture Failed, Requires Verification) are used everywhere. Primary and alternative coverage are counted separately, and Retry Missing skips unavailable targets.
- **GPU and Display alternatives:** adapter-properties alternatives for generic drivers and single displays. *Physically confirmed on Windows 10.*
- **Activation images** must show painted status rows, or no image is kept.
- **Licensing facts:** reported separately, including the firmware OEM key query result. A failed query is never reported as "no key".

## Alpha 5.0 — December 18

- **Diagnostic reliability:** a timeline race that dropped events is fixed. Failed writes are retained and retried, and failures are logged privately. *Physically confirmed.*
- **Windows 10 compatibility:**
  - Task Manager compact view is expanded automatically.
  - Remote Management no longer uses a Windows 11-only console switch. *Physically confirmed.*
  - The Activation page heading is verified. *Physically confirmed.*
- **Generic adapters:** reported with PCI IDs and "model not verified". External monitors on desktops are no longer called built-in panels.

## Alpha 4.7 – 4.9 — December 17–18

- **Startup optimization:**
  - A native status window appears at once.
  - The package is verified once, by the elevated process; previously it was hashed twice.
  - `Main` no longer loads WPF before verification.
  - WinForms (23 MB) was removed.
  - The next capture worker starts during the current capture.
- **Diagnostic writes:** moved off the critical path, and volume checks moved off the dashboard thread. *Collection-start stall physically confirmed fixed in 4.8.*
- **Collector retry:** timed-out collectors are retried once automatically. *Physically confirmed in 4.9.*
- **Battery screenshot:** no longer has a blank band or a duplicate image.

## Alpha 4.4 – 4.6 — December 16–17

- **Worker isolation:** capture helpers are hash-pinned inside isolated workers, and hardware collection uses at most three parallel hosts. Each readiness check re-reads accessibility properties.
- **Windows activation:** the Activation Settings image is compared with the Windows licensing product for the installed edition. Reports distinguish permanent, expiring, grace, notification, unlicensed, inconclusive and conflicting results.
- **Display identity:** GDI display numbers (for example `\\.\DISPLAY9`) are mapped to the Settings display labels instead of being assumed equal.

## Alpha 4.0 – 4.3 — December 15–16

- **Quick Inspection:** one consent, then automatic collection and screenshot capture, with a review of all images.
- **Portable launcher:** a drive-root launcher with versioned application folders. Earlier deployments and reports stay in place.
- **Battery discovery:** additional ACPI sources are checked. A laptop with an empty battery query still gets a native battery report attempt, while confirmed batteryless desktops skip it.
## Alpha 3 — December 14

The first public source release. It added C# / WPF orchestration with PowerShell collection, per-target evidence, recoverable staging, background report saving and integrity verification.

## Historical baseline

The v1.6.4 PowerShell engine remains in `Portable/LAPTOP SPEC` for compatibility tests.
