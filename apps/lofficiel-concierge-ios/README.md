# L'Officiel St Barth (iOS)

The guest's app for the island: what is open, what is free, where it is, and one way to ask the house. It reads Nuke's
database with the public key. It writes only a guest's own request and messages. No account, no staff screens, no packages.

- What every screen is and why: `docs/APP_MAP.md`. What the owner has rejected: `docs/CRITIQUE_LEDGER.md`.
- Build: `xcodegen generate`, scheme `LOfficiel-iOS`, iOS 26, iPhone only.
- Tests: `UITests`, on live public data. Both halves run on every pull request (`.github/workflows/ios-build-stbarth.yml`).
  Only `IslandProofTests/test06_RequestLadder` can send a request, and only with `PROOF_REQUEST=1`.
- Ship: `scripts/push_testflight.sh`.
- It lived on the branch `fable5/lofficiel-concierge`, which shares no history with `main`, until 2026-12-30. Earlier
  history, audits and screenshots stay there. Change the app here only.
