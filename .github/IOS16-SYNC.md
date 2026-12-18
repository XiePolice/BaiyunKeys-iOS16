# iOS 16 upstream automation V1.0

## Baseline and scope

Verified shared ancestor: `977b5559a3292b741046cec6f9505687ad5e9de8` (2026-09-24).
At configuration time main was `4b8e694bc01e00ff97f83dde6a7a26b519b6edac`; official stable v2.0.2 was `6cc9c68a95ab8610ec3b359ac96a5d6088e687ea`. The official branch has 17 commits after the shared baseline, the compatibility branch 53. Their changed paths overlap. This PR only changes CI configuration and documentation; no app, authentication, access-control, release or signing logic is modified.

## Activation after review

1. Review and merge the configuration PR manually. Scheduled workflows only run from the default branch. They run at minute 17 every six hours UTC (02:17, 08:17, 14:17, 20:17 China time), subject to GitHub delays.
2. Settings > Actions > General > Workflow permissions: allow Actions to create and approve pull requests (the workflow only creates PRs and never approves them). If unavailable, manually create a PR for the candidate branch.
3. Protect main from force pushes/deletion; require PR and successful compatibility checks as appropriate. Use **Create a merge commit**, not squash or rebase, for upstream PRs so the upstream ancestry is recorded and subsequent runs skip already integrated commits.
4. Settings > Environments > create `ios16-release`; restrict deployments to main and configure a required reviewer if available. A sole maintainer should not enable prevention of self-review unless another reviewer is available. The workflow's typed true/false assertion is always required; environment protection is not automatically configured by YAML.
5. Run Sync official release manually on main once. No personal access token is needed. GitHub checks only the latest stable release tag, and it does not overwrite existing candidate branches. No force pushes or automatic merges.

## Candidate review

The workflow fetches the official tag and merges it with the current main into an isolated `sync/upstream-vX.Y.Z` branch. It never executes source code in its write-enabled job. If a Git conflict occurs or upstream changes .github, it creates the branch at the unchanged main commit, fails safely, and uploads upstream-sync-report (including conflict paths). No IPA will be generated from a failed merge. Inspect that report and resolve the merge manually on that branch; the next scheduled run will not overwrite it. The source is not partially committed. If PR creation fails, open one manually from the candidate branch. The separate read-only reusable workflows compile only clean candidates. Direct manual Build iOS 16 test IPA on a manually repaired branch reruns compatibility and build.

Review all incoming changes (particularly authentication/authorization, permissions, application lifecycle and access-control behavior); preserve existing security requirements. Check the actual 16.0 deployment target and static API warnings; compile simulator and device targets with Xcode 16.4. No target override is used to conceal incompatible project settings. The resulting unsigned IPA is not proof of runtime compatibility; test on a genuinely authorized iOS 16 device. No signing credentials are needed by CI.

## Release after approval

The current local app and latest release are 2.1.0 / v2.1.0-ios16, while upstream is v2.0.2. Do not downgrade local version numbers, overwrite existing releases or change the in-app update checker. Choose a new monotonically increasing local marketing version, e.g. 2.1.1 if appropriate, then commit/review it before release testing. The release tag must equal v<app-version>-ios16.

1. Review candidate source and CI; install and test candidate IPA. Manually merge to main using a merge commit when ready.
2. On main, manually run Build iOS 16 test IPA. Download the artifact. Sign/install and test **that exact unsigned IPA** (the main commit may differ from candidate); verify startup, previous settings, login/authorization, authorized functionality, UI, lifecycle and regressions. No user data or secrets belong in logs.
3. Only after successful real-device tests, run Publish tested iOS 16 IPA **on main**, enter the exact tested main SHA, successful manual build run ID, matching new release tag and check the confirmation box. Approve the environment if configured.
4. The release job checks workflow path, event, successful status, main SHA, version, artifact manifest and digest. It refuses an existing or non-increasing tag, and publishes the exact previously tested bytes (renamed BaiyunKeys.ipa) rather than rebuilding. Artifacts expire after 30 days; if expired, rebuild and test again.

No release happens from push, schedule, PR or the sync workflow. A maintainer must actually perform the physical-device test; CI cannot independently verify it. GitHub may skip scheduled runs on inactive repositories and runner image changes can require updating the Xcode path. If the Xcode version is unavailable, CI fails rather than silently changing compilers.
