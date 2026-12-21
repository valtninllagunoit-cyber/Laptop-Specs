# Controlled local automation

This interface is opt-in development tooling. Normal EXE startup offers one private plaintext staging consent dialog and starts automatic collection after Yes. Final image/native retention remains explicit. A single final review dialog now covers specification review, unresolved items, exclusions, privacy-plan approval and save authorization; saving still runs the existing validation/integrity transaction. A zero-image report requires its own explicit acknowledgement.

## Test launch

Use a fresh, short private directory, preferably outside OneDrive. A separate test instance cannot reopen an existing directory and uses its own mutex; it does not close the primary dashboard. The controller is a live process with a stable creation time.

```
LaptopSpecs.exe --test-session --authorize-private-staging --session-root <new-directory> --automation-pipe LaptopSpecsTest-<32-random-hex> --automation-token <64-random-hex> --automation-controller <controller-PID>
```

The explicit profile authorizes plaintext specifications, accepted images, native reports and local evidence inspection for that test. It does not grant retention, cloud disclosure, real report saving or Windows administrator rights. It is never inferred for normal workplace startup. Test dashboards stay at the caller's integrity level. They can coexist with an elevated real inspection, but lower-integrity workers cannot navigate higher-integrity utilities. Production startup retains its existing manual UAC boundary pending a separately validated privileged-worker broker.

The development harness `tests/Invoke-ControlledAppTest.ps1` creates random credentials, launches the real compiled dashboard, starts its real command workflow, polls it, enumerates targets/evidence, verifies committed staging, selects every target to test matching previews, exports results and gracefully closes only its own idle test window. Use `-StartInspection`; `-CaptureCategory 'Remote Management'` collects specifications then attempts only that target. The harness requires PowerShell 7; the technician runtime does not.

## Transport and authentication

No TCP listener, HTTP server, arbitrary script or command execution. The Windows named pipe uses CurrentUserOnly, a random name and 256-bit token, and verifies the exact controller PID plus creation time. Credentials are ephemeral and must not be published. Different integrity levels can be rejected by Windows. Do not relax that boundary or change UAC to make a connection work.

Each connection carries one UTF-8 JSON request preceded by a four-byte little-endian positive length. Requests are capped at 16 KiB, responses at 2 MiB, and connections at 20 seconds. Request: `{"Token":"…","Command":"status","Id":null}`. Reply: `{"Ok":true,"Result":…}` or `{"Ok":false,"Error":"…","Type":"…"}`. All view-model reads and mutations run on its owning Dispatcher. Disk verification runs in a background task.

| Command | Behavior |
|---|---|
| status | Version, inspection identity, consent, busy state, progress and selected IDs |
| targets | Stable category/device targets and matching image counts |
| evidence | Metadata/hash/provenance stages; no PNG bytes or registration text |
| preview | Opens the modeless viewer for the selected image and returns actual image-control association metadata; never changes review or retention |
| failures | Initial and retry outcomes with explicit failure reasons |
| stages | Bounded allowlisted worker-stage telemetry, including failed attempts |
| start | One authorized automatic specification/evidence run; rejects duplicates |
| collect-specifications | Specification phase only, for bounded category investigations |
| select-target | Exact known ID; matching preview only, no cross-device fallback |
| select-evidence | Exact known image ID; selects its matching target or consolidated review |
| retry-target | Known target, idle dashboard, at most five total attempts per target |
| cancel | Cancels current operation and preserves prior committed staging |
| verify-staging | Decodes PNGs, verifies hashes/lengths/manifest identity, returns issues |
| summary | Sanitized category/status/timing/count export; no registration text or device identifiers |

Approval, retention, save, discard, arbitrary import/recovery paths and shell commands are not exposed. No API command can approve sensitive information. Metadata is privately accessible under the test consent; `summary` is the allowlisted export, not an assertion of successful physical validation. Use committed manifest filenames to inspect private staged PNGs locally.

Stable WPF automation IDs include CategoryNavigation, StartInspection, RetryTarget, AssistedCapture, TargetSelector, EvidenceSelector, EnlargeEvidence, StagingConsent, CancelOperation, ReviewReportApproval, SaveReport and ExportDiagnostics. Disabled capabilities remain disabled. An unsuccessful external click is not evidence that a command reached the application: use the authenticated status/journal to establish that.

## Release gates

Do not deploy this development candidate until the privileged GPU accessibility investigation and genuine Remote Management capture pass. Keep initial failures separate from recovery. Do not claim genuine screenshots from synthetic execution-seam tests. Preserve previous deployments, Working and Logs. Windows UAC remains manual; final sensitive retention and real report save remain technician decisions.


### Review/save UI update

TargetSelector is now visible outside capture diagnostics; EvidenceSelector still lists images only for that physical target. ReviewReportApproval opens the consolidated image review. SaveReport is the manual Review contents and save control; its final scrollable confirmation begins saving only after the technician chooses Approve and save. IncludeReviewedImages is a manually confirmed selection action, not an automation API command. No privacy, selection or save command was added to the authenticated automation transport.

### Alpha 4 Quick Inspection

Normal startup opens All Images. Advanced hosts the older device selectors and manual retention controls. SaveAllImages opens a manual proposal confirmation. Confirm and Save authorizes the enumerated contents and starts verified background saving. The authenticated transport has no command for proposal changes, privacy approval or saving. Test sessions still require the explicit authenticated start command. Recovery is available from Advanced on an empty dashboard.
