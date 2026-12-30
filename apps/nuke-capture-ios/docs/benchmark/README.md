# iOS benchmark page

One page of Apple's own iOS 27 controls, each labeled with the Nuke job it does, its rule and its SwiftUI name.
Nuke's screens are built from these. Owner, 2026-12-30: "Follow Apple. Solid rows for content; glass only on
buttons and bars."

- `benchmark-dark.jpg`, `benchmark-light.jpg`: the page on an iPad simulator, iOS 27.2.
- `BenchmarkSheet.swift`: its source, a standalone app outside the Nuke target. The button and glass rules follow
  Apple's Human Interface Guidelines; most of the others are a first draft.
- Enforced today: `scripts/guardrails/ios-native-first.py` fails on any `.glassEffect(` that does not name its
  control. The other rules on the page are not checked yet.

## Glass reference: the Siri app icon (owner, 2026-12-30: "the marble lookin refraction")

The iOS 27 Siri icon is the look glass is judged against. Apple's artwork stays out of this repo; see it on any
iOS 27 Home Screen. Its own layers, from `SiriApp.app/Assets.car` on the iOS 27.2 simulator, light version:

| Layer | Apple's name | Strength | What it does |
|---|---|---|---|
| Shadow | `light-shadow` | 0.225 | Falls below the ball, not all around |
| Body | `light-black` | 0.95 | Dark at the top, light pooled at the bottom |
| The bend | `light-wave` | 1.0, added light | One line of light, warm above and blue below; the color lives here |
| Glow | `light-caustic` | 0.1, added light | Light that went through and landed underneath |
| Rim | `light-rim` | 0.7 | A thin edge, heavier at the bottom |

The bend is painted artwork. `.glassEffect` bends what is behind it and has no setting for that line.
