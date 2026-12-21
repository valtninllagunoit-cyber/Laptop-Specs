# Alpha 5.4 · Laptop Evidence Accuracy Edition

Built from the audit of an Alpha 5.3 field inspection of an HP 15 notebook (AMD A8-6410, 8 GB DDR3, 750 GB SATA HDD, Windows 10 Home 22H2). The hard disk was at 100% active time throughout. The original report stays private.

Every change below fixes something that run showed. The changes are tested with synthetic fixtures and source contracts only; none of them has run on a physical machine yet.

## Fixes

| # | Problem in the 5.3 run | Change |
|---|---|---|
| 1 | The System Information image was accepted with the Value column one letter wide ("M", "1..", "H."). | The value column is fitted again after System Summary has loaded, and its width is read back (`LVM_GETCOLUMNWIDTH`). The capture waits, within the same bounded readiness time, until the column is at least 100 px wide. |
| 2 | The Windows Version (winver) image showed "This product is licensed ... to:" followed by the registered owner and organization (personal registration data). | The rows from the license sentence down are omitted. The block is located by UI Automation bounds of the license sentence, or of the exact registry `RegisteredOwner`/`RegisteredOrganization` values. The capture fails closed if that block cannot be separated from the build line. The kept rows are the genuine winver pixels, and the record states the omission. |
| 3 | Storage: the technician's Retry Storage identified the hard disk as Internal, but the earlier Partial result was kept. Nothing was planned, and the summary said "Internal storage discovery incomplete". | A Storage retry with the same status replaces earlier observations when it resolves strictly more disks and loses none. Other collectors are unchanged. |
| 4 | Storage: `Get-Disk`, `Get-PhysicalDisk` and `Get-Partition` timed out at 15–16 s in two attempts, while direct CIM queries finished in 2–5 s. | Read-only CIM queries of `MSFT_PhysicalDisk` and `MSFT_Partition` (7 s bound) supply drive type (HDD/SSD) and the Windows partition when the cmdlets return nothing. |
| 5 | The memory line said "8 GB DDR3 800 MT/s", but Task Manager shows "Speed: 800 MHz". | Speed is reported as Windows reports it: "800 MHz (as reported by Windows)". It is never relabeled as MT/s, because older firmware reports the clock rate. |
| 6 | Battery: a pack dated 2015 reported full charge equal to design (22,755 mWh), shown as "100%". Its own history had full charge at or above a design value that itself drifted. | When full charge is at or above design, the summary and report add: "this battery gauge may not measure wear. Verify runtime before advertising battery health." |
| 7 | CPU navigation took 33 s, with no record of the steps (W1 remained unprovable). | The private capture trace records the page proof, Performance tab (with compact Expand/Relaunch steps) and item selection times. |

## Unchanged

- Full SHA-256 package verification on every launch.
- UAC.
- Window ownership and page identity checks.
- Evidence states.
- Retry Missing, SAVE ALL IMAGES, Copy Specs for AI.
- The save transaction.

No new settings or technician steps.
