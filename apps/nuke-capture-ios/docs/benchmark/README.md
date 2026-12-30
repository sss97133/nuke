# iOS benchmark page

One page of Apple's own iOS 27 controls, each labeled with the Nuke job it does, its rule and its SwiftUI name.
Nuke's screens are built from these. Owner, 2026-12-30: "Follow Apple. Solid rows for content; glass only on
buttons and bars."

- `benchmark-dark.jpg`, `benchmark-light.jpg`: the page on an iPad simulator, iOS 27.2.
- `BenchmarkSheet.swift`: its source, a standalone app outside the Nuke target. The button and glass rules follow
  Apple's Human Interface Guidelines; most of the others are a first draft.
- Enforced today: `scripts/guardrails/ios-native-first.py` fails on any `.glassEffect(` that does not name its
  control. The other rules on the page are not checked yet.
