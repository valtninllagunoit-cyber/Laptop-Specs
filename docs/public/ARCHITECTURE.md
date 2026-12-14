# Architecture

The current `LaptopSpecs.V2` application uses C# / WPF for dashboard state, asynchronous orchestration, approval state, evidence review and report control. Core services run collectors and capture workers outside the UI thread. WPF control updates must return to the Dispatcher; workers receive data snapshots, not live controls.

PowerShell bridge scripts retain tested collection and native-window functionality from the v1.6.4 baseline. Workers use isolated directories to keep application assemblies out of Windows PowerShell 5.1 assembly resolution. Native utilities supply actual screenshots; synthetic unit-test images never become genuine hardware evidence.

Evidence is associated with inspection, category and device target. Failed retries preserve successful captures. Private Working data supports recovery; recovered images require review again. Reports use stable approved data, copied retained files and SHA-256 verification. Save failure must preserve recoverable evidence and never report success for incomplete/corrupted output.

The legacy tree remains at `Portable/LAPTOP SPEC`, including its separate WinForms workflow. It is retained for provenance and compatibility tests, not the current user interface. `docs-Legacy-Provenance.json` records bridge file provenance. No private inspection artifacts are needed to build source.
