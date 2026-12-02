# Contributing to SideEye

Thanks for helping SideEye give scams the side-eye. 👀

## Getting set up

1. Install Xcode 26 and XcodeGen (`brew install xcodegen`).
2. `xcodegen generate && open SideEye.xcodeproj`
3. Run the engine tests: `cd Packages/SideEyeCore && swift test`

`SideEye.xcodeproj` is generated. Edit `project.yml`, not the project file.

## Where things go

- **Detection logic** goes in `Packages/SideEyeCore` with tests. It has no UI and no app dependencies.
- **UI and platform code** (Keychain, WebKit, settings) goes in `App/`.

## Adding a detection rule

1. Add a type conforming to `DetectionRule` in `Sources/SideEyeCore/Detection/`.
2. Give each finding a stable `id` (e.g. `link.ip_address`), a severity, and a title and detail written for non-technical people.
3. Use `isHardHit: true` only for evidence that's nearly never legitimate.
4. Add it to `DefaultRules.all`.
5. Add tests, including at least one legitimate email that must **not** trigger it.

## Test samples

Put sample emails in `Tests/SideEyeCoreTests/Fixtures/` as `.eml`. Remove real names, addresses, and tracking IDs first. Never commit live malware; defang URLs if needed and replace attachments with harmless bytes.

## Pull requests

- Keep PRs focused, and explain the attack or false positive they address.
- `swift test` must pass.
- Security-sensitive changes (parser, HTML viewer, prompt builder, Keychain) get an extra review.

## Ground rules

- No telemetry, analytics, or remote logging.
- Nothing secret outside the Keychain.
- The AI never gets tools and never lowers a rule-based verdict.
