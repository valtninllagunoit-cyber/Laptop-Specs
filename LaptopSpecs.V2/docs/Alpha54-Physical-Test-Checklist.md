# Alpha 5.4 · Physical inspection checklist

Run `START Laptop Specs 5.4.exe` from the inspection USB drive. Keep the previous known-good version beside it as a fallback.

Never activate Windows, enter a key, or change licensing, display or security settings for a test.

## Comparison run (priority): the same HP 15 notebook as the 5.3 run

Use a USB 3 (blue or SS-marked) port if the laptop has one, and note which port you used.

Use a stopwatch or phone timer, and write down each time:
1. Double-click START → status window appears. 5.3 on a USB 2.0 drive: 23.2 s.
2. Status window → UAC prompt. 5.3: 8.1 s.
3. UAC approved → dashboard visible. 5.3: about 81 s (process start 17.5 s, package verification 36.0 s, window 27.7 s).
4. Yes (automatic inspection) → specifications appear. 5.3: 98 s.
5. Specifications → last screenshot. 5.3: 194 s.
6. SAVE ALL IMAGES → confirmation. 5.3: 3.8 s.

Check each screenshot:
- **System Information:** the Value column shows full values (OS name, model, BIOS), not single letters.
- **Windows Version:** ends above "This product is licensed ...". No owner name or e-mail.
- **Storage:** a Task Manager Disk 0 (HDD) image, and an "Internal drive | … SATA HDD 750.2 GB" line in Copy Specs for AI. If Storage is still missing, press **Retry Missing** once and note the result.
- **Memory:** the line reads "800 MHz (as reported by Windows)", matching Task Manager.
- **Battery:** the image shows Installed batteries. The summary carries the gauge note when full charge equals design.
- **CPU:** record whether Task Manager opened compact. The private trace now records the steps.
- **Display:** the Monitor tab alternative is expected again (Generic PnP Monitor, 60 Hertz).
- **Activation:** the Settings page, "digital license".

Then press **SAVE ALL IMAGES** and confirm.

## Other machines

- **Windows 11 laptop with vendor graphics:** primary GPU and Display images.
- **Activated or not-activated coverage:** as in the 5.3 checklist, section D.

## Bring back

Bring back the drive, unchanged. The audit reads:
- `LAPTOP REPORTS`
- `DIAGNOSTICS\<inspection id>`
- `DIAGNOSTICS\Alpha-5.4`

In the timeline, look for:
- the "Task Manager navigation:" stages;
- valueColumnWidth (only present when System Information was retried);
- the Storage `MsftPhysicalDisks` and `MsftPartitions` provider states.

Do not claim the 45–60 s automatic inspection target until a physical run shows it.
