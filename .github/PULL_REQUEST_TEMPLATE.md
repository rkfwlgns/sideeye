## What does this change? 👀

<!-- The attack it catches, the false alarm it fixes, or the bug it squashes. -->

## Checklist

- [ ] `swift test` passes (in `Packages/SideEyeCore`)
- [ ] New detection rules have tests, including at least one legitimate email that must **not** trigger them
- [ ] Finding titles and details are written for non-technical people
- [ ] Sample emails are sanitized (no real names, addresses, or tracking IDs; no live malware)
- [ ] No telemetry, nothing secret outside the Keychain, and the AI still can't lower a verdict
