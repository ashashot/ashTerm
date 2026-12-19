# Publishing checklist (owner)

1. The archive to attach is `build/ashTerm-0.32.1-macOS.zip`. It is **not notarized**, and the texts say so.
2. To ship a notarized build instead: Xcode → Organizer → **Export Notarized App**, zip it with
   `ditto -c -k --keepParent <AshTerm.app> build/ashTerm-0.32.1-macOS.zip`, and change the install
   step in `RELEASE_NOTES.md` and the three mentions in `SOCIAL.md`.
3. Push `master`.
4. In `CHANGELOG.md`, rename `[Unreleased]` to `[0.32.1]` with the date, if this is the version you publish.
5. GitHub → Releases → Draft a new release: tag `v0.32.1`, body from `RELEASE_NOTES.md`,
   attach the zip and drag in the images from `social/`.
6. Download the zip from the published release and open the app once.
7. Post the texts from `SOCIAL.md`.

Before posting elsewhere, update the older drafts in `docs/distribution/`: they still say there is no release.
