# Laptop Specs

Portable Windows laptop inspection with a C# / WPF dashboard and PowerShell collectors. Designed for technicians who need hardware specifications, genuine Windows utility evidence, and reviewed reports with SHA-256 integrity checks.

**Status: v2.0 Alpha 3, under development.** This is not production-ready software. Automated regressions do not establish physical hardware compatibility. Genuine multi-GPU validation, Advanced Display capture, and complete retained-evidence acceptance remain open. No executable is approved for public download yet.

## Features and inspection workflow

1. Authorize private staging and start one automatic inspection.
2. Collect system, CPU, memory, storage, graphics, display, battery and Windows information through the PowerShell bridge.
3. Attempt genuine msinfo32, Task Manager, Advanced Display, battery report, winver, Activation and dsregcmd evidence; failures remain visible per target.
4. Review specifications and missing evidence; retry supported targets or use supported technician-assisted capture.
5. Review private content, select retention, approve the privacy plan and explicitly authorize saving.
6. Generate reports in the background and independently verify integrity before reporting success.

Window ownership, device association and PNG decoding help reject invalid evidence. A hash establishes byte integrity, not hardware condition or authenticity by itself. UNKNOWN and REQUIRES VERIFICATION remain truthful outcomes.

## Validation status

Automated C# regressions, Windows PowerShell 5.1/PowerShell 7 bridge checks and Pester suites have been run. GPU navigation repair has passed automated tests; genuine repeated Intel and NVIDIA capture validation remains pending.

Genuine Remote Management screenshot capture has been demonstrated in an isolated development test: actual dsregcmd output was captured as eight distinct console pages under a standard-user token. This is not full inspection acceptance, validation for every terminal/elevation context, or proof of cloud Autopilot registration or MDM enrollment. Actual registration evidence remains private and is not included here.

Executable downloads are not yet available. Developers can build from source using the documented SDK and dependencies. Community bug reports and recommendations are welcome; use sanitized reproductions.

## Requirements and portable usage

Windows 10/11 x64 and an interactive desktop are the target environments; the full compatibility matrix is not validated. Windows PowerShell 5.1 is required for the legacy bridge; PowerShell 7 is also tested in development. Some operations require administrator elevation. Intended self-contained packages bundle .NET. Source development requires the SDK pinned in `LaptopSpecs.V2/global.json`.

Use only a future approved package: verify its published hash and manifest, extract into a new writable folder, then launch `LaptopSpecs.exe`. Keep the original media connected and preserve previous reports. See [installation](docs/public/INSTALLATION.md) and [release policy](docs/public/RELEASE-POLICY.md). Older local candidates do not contain every current source change.

## Source organization and architecture

| Location | Purpose |
| --- | --- |
| `LaptopSpecs.V2/src/LaptopSpecs.App` | Current WPF dashboard and orchestration |
| `LaptopSpecs.V2/src/LaptopSpecs.Core` | Workers, evidence identity, privacy state and reports |
| `LaptopSpecs.V2/scripts` | PowerShell collectors and retained legacy bridge |
| `LaptopSpecs.V2/tests` | C# and hybrid regression tests |
| `Portable/LAPTOP SPEC` | v1.6.4 compatibility baseline |
| `Tests` | PowerShell/Pester tests and separately authorized live probes |
| `docs/public` | Sanitized public documentation |

The hybrid application is the development focus. Legacy PowerShell remains for bridge compatibility and regression testing. See [architecture](docs/public/ARCHITECTURE.md).

## Development, privacy and limitations

See [developer setup](docs/public/DEVELOPMENT.md) for building and testing. Automated fixtures exercise hardware independence, evidence rejection, privacy and save recovery. They do not certify genuine screenshots on physical laptops. Pester and profiling tools remain development-only.

Working data, screenshots and native reports can identify people or devices. Staging is private plaintext, not encryption. Never upload actual inspection artifacts to issues. See [privacy](docs/public/EVIDENCE-PRIVACY.md), [known issues](docs/public/KNOWN-ISSUES.md) and [troubleshooting](docs/public/TROUBLESHOOTING.md).

## Community and licensing

Forks and pull requests are welcome after publication; only the owner controls official merges and releases. See [contributing](CONTRIBUTING.md), [security](SECURITY.md), [conduct](CODE_OF_CONDUCT.md), [roadmap](ROADMAP.md) and [changelog](CHANGELOG.md).

Original project code is licensed under the [MIT License](LICENSE), copyright 2026 Alex Valentin Llaguno. Third-party components retain their own licenses and required notices; see [third-party notices](THIRD_PARTY_NOTICES.md). This project is not affiliated with or endorsed by Microsoft.
