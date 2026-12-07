# Contributing

Veldmuis is currently a solo-maintainer project. Contributions and issue reports
are welcome, but the project uses GitHub issues and pull requests primarily as
an audit trail.

## Voice And Tone

The project has its own voice, shaped around the African veld at sunset: warm,
plain, and unhurried — never corporate, never promotional. Write documentation
as if you are showing someone around at golden hour: explain what the project
does, what it does not do, and keep the technical parts precise. Do not add
filler, slogans, or maintainer personality to project docs; the voice belongs to
Veldmuis, not to any one person.

## Before Opening An Issue

Read:

- [Support](SUPPORT.md)
- [Troubleshooting](docs/troubleshooting.md)
- [Security Policy](SECURITY.md)
- [NVIDIA 580xx Support](docs/nvidia.md), if graphics are involved

Use the closest issue template and include enough evidence for the maintainer
to reproduce or classify the problem.

## Issue Quality Bar

Good issues include:

- A clear problem statement.
- Veldmuis release tag or ISO name.
- Whether this is a live ISO, fresh install, or installed system.
- Hardware or VM details.
- Installer selections, especially graphics and extras.
- Exact commands and output.
- Logs or screenshots when relevant.
- Expected behavior and actual behavior.

Do not include private keys, account tokens, secrets, private service URLs, or
other sensitive data.

## Suggested Triage Fields

When turning an issue into actionable work, add or record:

- Impact: blocker, high, medium, or low.
- Area: docs, release, installer, packages, graphics, boot, security, or
  infrastructure.
- Scope: the files or behavior expected to change.
- Acceptance criteria: how the issue will be considered complete.
- Verification: commands, manual checks, or release checks that prove the fix.

## Package Name Compatibility

The installer configuration is baked into each released image, but the package
names in it resolve against the live repositories when someone installs. The
policy follows Arch's rolling model: the **current** image is expected to
install, older images are expected to be replaced by rebuilding.

Rules:

- Every package name the installer can ask for must be built by this
  repository, or exist in the Arch repositories.
- The most recent release tag must keep resolving. Do not remove a name it
  references by accident.
- A deliberate removal is recorded in
  `development/installer-package-retirements.txt`. The current image then loses
  that row - rebuild the image instead of keeping the name alive.
- Rebuild the image after changing the installer configuration. The change has
  no effect on images that are already published.
- Keep the Calamares login shell at `/bin/bash`, `/bin/sh` or `/usr/bin/bash`.
  A shell from a package that can be dropped leaves the new user unable to log
  in.

`development/check-installer-packages.sh` enforces this. Pull requests run it
against the package manifest and the Arch mirrors; the package refresh runs it
against the staged repository databases and refuses to publish when the current
image would stop working. Older images that no longer resolve are reported on
every run instead of being treated as a failure.

## Pull Requests

Do not open a pull request unless there is a concrete change ready to review.

Normal development happens on a short-lived branch. Direct changes to `main`
are reserved for exceptional recovery work. Use a neutral branch name such as:

```text
feature/installer-downloads
fix/installer-bootstrap
chore/repository-checks
```

Open a pull request into `main` and wait for the required repository checks to
pass before merging. While the project has one maintainer, the branch rule does
not require an independent approval: a pull request author cannot approve their
own pull request, and requiring another approval would prevent normal solo
maintenance. The maintainer should still review the Files Changed view,
resolve any review conversations, and make the explicit merge decision.

Pull-request checks must not receive release signing keys or publication
credentials. Workflows that use the protected `release` environment run only
from `main`. A manually dispatched workflow may technically target another
branch, but release-environment policy and workflow-level checks must prevent a
non-main ref from receiving production secrets.

Merging to `main` can trigger the scheduled package refresh, which rebuilds,
signs, and publishes Veldmuis packages. Treat a merge as a publication decision,
not only a code-review decision.

Pull requests should:

- Keep branch names, titles, descriptions, commit messages, and generated docs
  focused on the technical change.
- Describe the technical change.
- Include verification steps.
- Avoid unrelated refactors.
- Avoid changing release, publish, or protected settings unless that is the
  explicit purpose of the work.

The maintainer is the only merge authority.
