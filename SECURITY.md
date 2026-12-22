# Security

## Reporting a problem

Please report security problems privately: on GitHub, open the repository's **Security** tab and
choose **Report a vulnerability**. Do not open a public issue for them. You get an answer within a
week; fixes go into the next release and the changelog.

Useful to include: the CartForge version, macOS version, what an attacker needs (a file the user
opens, a device on the same network, a changed download) and what they can achieve.

## Scope

In scope: the app and the `injector` command-line tool, the files they read (ROMs, patches, donor
CIAs, banners, saves), what they write to the Mac and the SD card, the file server used for FBI
installs, and the release workflow.

Out of scope: the 3DS homebrew the app works with (FBI, ftpd, nds-bootstrap, Checkpoint,
GodMode9), and the fact that ftpd and FBI's remote install have no authentication; report those to
their own projects.

## What the app does to stay safe

See [docs/ARCHITECTURE.md → Trust boundaries](docs/ARCHITECTURE.md#trust-boundaries).
