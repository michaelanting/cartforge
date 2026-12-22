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

## Update signing key

CartForge updates itself with Sparkle. Every update archive and `appcast.xml` is signed with an
Ed25519 key; installed copies check it against `SUPublicEDKey` in their Info.plist (the value of
`RELEASE_PUBLIC_KEY` in `scripts/bundle-app.sh`) and refuse anything else.

- The private key is the secret `SPARKLE_ED_PRIVATE_KEY` of the GitHub environment `release`,
  which only `v*` tags may use and which needs the owner's approval for every run. Only the
  `sign-update` job of `release.yml` sees it; that job runs no repository code and cannot write
  to the repository. The owner keeps a copy in a password manager and offline.
- The key cannot be replaced while the app is ad-hoc signed: Sparkle only allows a new key when
  the app is also signed with an Apple Developer ID.
- If the key leaks, installed copies keep trusting it and nothing in the app can revoke it. Delete
  the secret at once, make a new key, and publish a release with the new public key. Users must
  install that release by hand from the GitHub release page; say so on the release page and in
  the README, and warn them not to trust update offers that are not on that page.
- If the key is lost: existing copies can no longer update themselves. Make a new key and ask
  users to install the next release by hand.

## What the app does to stay safe

See [docs/ARCHITECTURE.md → Trust boundaries](docs/ARCHITECTURE.md#trust-boundaries).
