# Publishing checklist (owner)

1. In Xcode → Organizer, select the notarized 0.32.1 (89) archive, click **Export Notarized App**
   and save it to `build/export/`. Check that the archive was built from the commit you are tagging.
2. Package it and check the signature:

   ```sh
   spctl -a -vv build/export/AshTerm.app   # expect: Notarized Developer ID
   ditto -c -k --keepParent build/export/AshTerm.app build/ashTerm-0.32.1-macOS.zip
   ```

3. Push `master`.
4. In `CHANGELOG.md`, rename `[Unreleased]` to `[0.32.1]` with the date, if this is the version you publish.
5. GitHub → Releases → Draft a new release: tag `v0.32.1`, body from `RELEASE_NOTES.md`,
   attach the zip and drag in the images from `social/`.
6. Download the zip from the published release and open the app once.
7. Post the texts from `SOCIAL.md`.

Before posting elsewhere, update the older drafts in `docs/distribution/`: they still say there is no release.
