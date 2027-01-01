# Native first — iOS design stays current with iOS

**Status:** proposal (draft). Rules change; nothing in the running app is edited here.
**Applies to:** `apps/nuke-capture-ios` (the typography and logo reference for Nuke).
**Does not apply to:** hand-rolled visual identity on the web (`nuke_frontend` already has its own eslint ratchet).
**Date of audit:** 2026-11-30, commit `b2056247` (`origin/main`).

The goal Skylar named: the app should update as fast as iOS updates, and feel like a native app. The way to get that is not a bigger custom design library. It is to **use what Apple ships**, so a new SDK restyles the app for free, and to **ban the patterns that freeze last year's look**.

---

## Why updates lag

The SDK is already current. The look is not.

| Layer | What exists today | Gap |
|---|---|---|
| Deployment / CI | `project.yml` targets **iOS 26.0** (`deploymentTarget` at lines 20–21 and 38). `.github/workflows/ios-build.yml` and `ios-testflight.yml` run on `macos-26` and select `xcode-version: latest-stable`. Xcode Cloud uses `ci_scripts/ci_post_clone.sh` + `ci_pre_xcodebuild.sh`. | Target and toolchain will pick up new SDKs. Custom chrome will not. |
| Design docs | Rich, mostly **web-era**, and in conflict with each other (see inventory below). | No iOS-native rule set, no per-release adoption checklist, no watch routine. |
| Tokens | `DesignSystem.swift` defines `NukeSpace`, `NukeRadius`, a few `Font.nuke*` styles, and the heat ramp. **Zero colorsets** in `Sources/Assets.xcassets` (icon + make wordmarks only), despite `docs/design/NUKE_DESIGN_CODEX.md` saying iOS would mirror the 12-token canon there. | Callers ignore even this small kit: 93 literal `cornerRadius:` numbers in 39 files. |
| Enforcement | Web has `scripts/guardrails/design-violations.mjs` + eslint, ratcheted in `scripts/ci/verify.sh`. | **No SwiftLint job, no iOS visual grep, no ratchet** — the Codex line "violations are build failures" has never been true for the phone. |
| System APIs | `MainTabView` already uses a real `TabView` (good). | Official Liquid Glass APIs appear in **one file**: `MarketTreemapView.swift` (`.glassEffect`, `GlassEffectContainer`, `.buttonStyle(.glass)`). Everyone else uses `.ultraThinMaterial` capsules, custom `ButtonStyle`s, and drop shadows. `#available` is effectively unused (one leftover `iOS 16.0` check in `LedgerMap.swift:2963`) because the deployment target is already 26. `@ScaledMetric` / `dynamicTypeSize`: **zero**. |

So the lag is not "we haven't upgraded." It is "we reimplemented buttons, blurs, cards, and type, so iOS 26 Liquid Glass has nothing to attach to."

Apple says the same thing in [Adopting Liquid Glass](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass): if the app uses standard SwiftUI / UIKit components, it picks up the new look on the latest SDK **without reinventing the app**. Custom backgrounds on bars and controls overlay or fight the system material. Remove them.

---

## Inventory (what the repo already has)

### Design docs and rules

- `docs/DESIGN_BIBLE.md` — marked **SUPERSEDED**. Philosophical "three laws." Visual identity is web typography (Arial / Courier New, 8–14px). Not an iOS contract.
- `docs/library/technical/design-book/` — named as the canonical implementation reference. Tokens, components, violations. Written for the **web** and enforced only there.
- `docs/design/NUKE_DESIGN_CODEX.md` — the closest thing to a binding visual constitution. Useful iOS bits: never embed Arial/Courier; use SF Pro / SF Mono; Dynamic Type; **"System chrome stays stock"**; don't reimplement permission alerts or the share sheet. Conflicting iOS bits: "zero radius, zero shadows, zero gradients on every Nuke-drawn surface," 11/13/15pt fixed sizes, "no skeletons." Those square-and-fixed-pt rules fight Liquid Glass (rounded, floating, adaptive) and Dynamic Type, and they are already ignored by `DesignSystem.swift`.
- `docs/design/HARD_RULES.md`, `docs/design/CONSTRAINTS.md` — data integrity, local-first, no fabricated values. Not visual.
- `AGENTS.md` / `CLAUDE.md` (`CLAUDE.md` is just `@AGENTS.md`) — data-machine-first design. No typography, glass, or HIG section. `apps/nuke-capture-ios/CLAUDE.md` is gitignored (`HARD_RULES.md` explains why this file exists).
- `.claude/rules/frontend.md` — web only; notes an "iOS-influenced" direction for the site.
- Persistent / living design-rules Pages used in chat are **not in this repo**, so they do not reach a cold checkout or CI.
- Lint: `nuke_frontend/eslint-plugin-design-system.js` + `scripts/guardrails/design-violations.mjs`. **iOS had none** until the sibling files in this proposal.

### Theme / token files

- `apps/nuke-capture-ios/Sources/NukeCapture/DesignSystem.swift` (512 lines) — spacing 4/8/12/16/24/32, radii 10/16/22, `minTap` 44, rounded SF styles, custom `NukePrimaryButtonStyle` / `NukeSecondaryButtonStyle` / `NukeQuietButtonStyle`, shimmer skeletons, `nukeSurface`, heat-ramp hex (`DesignSystem.swift:32–48`).
- `UnitTests/DesignSystemTests.swift` — tests display helpers, not visual tokens.
- No `*.colorset` assets. Heat colors are also hardcoded in `BarcodeTimeline.swift` (`init(hex:)` at line 24; uses at 379–395) and `BuildBarcode.swift:76–80`.

### Custom components that reimplement system ones

- Custom button styles: `DesignSystem.swift:269`, `:283`, `:299`; `ExplorePriceButtonStyle` in `ExploreFeed.swift:791`. These are solid fills / capsules, not `.buttonStyle(.glass)` / `.glassProminent`.
- `NukeShimmer` + skeleton family in `DesignSystem.swift` (Codex forbids skeletons; the kit ships them).
- Card / overlay chrome: `ExplorePagerCard.swift` uses `.ultraThinMaterial` in a `Capsule` (`:300`) and a drop shadow (`:244`) — a custom glass imitation. (`MarketTreemapView.swift` is the only caller of the real APIs.)
- Materials used as a stand-in for glass: 14 uses of `.ultraThinMaterial` / `.thinMaterial` / `.regularMaterial` across 10 files (Explore, Library, Jobs, Market map, Vehicle detail, DesignSystem pills). One hand-rolled `.blur(radius:)` in `LibraryView.swift:595`.
- Tab bar: **not** hand-rolled. `MainTabView.swift:50` is a system `TabView`. There is no `UITabBarAppearance` and no `tabBarMinimizeBehavior` / scroll-edge configuration yet.
- Sheets are mostly system (`.sheet`, `presentationDetents` — 29 uses in 19 files). A few screens hide the nav bar (`VehicleDetailView`, `WorkDaySignView`).

### Deployment target, SDK, `#available`

- Deployment target: **iOS 26.0** (`apps/nuke-capture-ios/project.yml:20–21, :38, :153, :185, :208`).
- CI Xcode: `latest-stable` on `macos-26` (`.github/workflows/ios-build.yml:8, :32, :42–45`). Same in `ios-testflight.yml`. Comments state the iOS 26 SDK (Liquid Glass) requires Xcode 26.
- `#available`: **1** occurrence, `LedgerMap.swift:2963` (`iOS 16.0`). `@available`: none. We are not gating glass; we are simply not calling it.

---

## Drift from native (counts, Sources only, 245 Swift files)

Measured 2026-11-30 on `origin/main`. The lint baseline in `scripts/ci/ios-native-first-baseline.json` is this snapshot for the six banned patterns.

### Top 5 offenders

1. **Fixed font sizes — 62** uses of `.system(size:)` in **24** files. Worst: `MarketTreemapView.swift` (10), `LedgerMap.swift` (10), `ShareCard.swift` (6). Examples: `SignInView.swift:43` (`.font(.system(size: 40, weight: .heavy))`), `VehicleDetailView.swift:3585` (size 9, below Apple's legibility floor). `@ScaledMetric` / `dynamicTypeSize`: **0**. Dynamic Type is in the Codex and is not used.
2. **Hardcoded colors — 74** `Color.black` / `.white` / `.gray` / etc. in **31** files, plus **13** `Color(hex:)` / `init(hex:)` (lint) and **16** `Color(red:)` / `(white:)` / `(hue:)` literals. Worst: `LedgerMap.swift`, `Welcome/WelcomeView.swift`, `AnalyzedPhotosView.swift`. No semantic palette in xcassets. Some hex is honest heat-ramp data (allowed with a `// native-first-allow` comment); most is decoration.
3. **Literal corner radii — 93** `cornerRadius: <number>` in **39** files, bypassing `NukeRadius`. Worst: `LedgerMap.swift` (15), `Jobs/JobLiveView.swift` (8), `VehicleDetailView.swift` (7).
4. **Pre-glass materials instead of Liquid Glass — 14** system-material fills in **10** files versus **3** official glass calls, all in `MarketTreemapView.swift:444, :451, :809`. Explore cards, job chrome, library, and market map still fake glass with `.ultraThinMaterial` and shadows.
5. **Custom chrome that freezes the look — 4** custom `ButtonStyle` structs, **6** `.shadow(` (`DesignSystem.swift:441`, `ExplorePagerCard.swift:244`, `GarageActivityViews.swift:130`, `SessionConfirmView.swift:229`, `ActorProfile.swift:331`, `PostJobView.swift:158`), **20** `LinearGradient` / `RadialGradient` / `AngularGradient` in 13 files, **1** `.blur(radius:)` (`LibraryView.swift:595`).

### Screens that are most custom

Market treemap and ledger map, Welcome / sign-in, Vehicle detail + gallery, Explore pager card + price button, Share card, and `DesignSystem.swift` itself (the kit that should have been the smallest exception is a source of custom buttons, shimmer, and shadows).

`MainTabView`'s tab bar is the exception that proves the rule: it is a system `TabView`, so it will take Liquid Glass and (once we opt in) tab-bar minimize behavior from the SDK.

---

## The target look

Not a custom recreation of glass. **Native system controls, rendered in Liquid Glass.**

Skylar's reference cues (thick refractive glass, light catching the edges, color from behind bending through the control, pill-shaped buttons, one floating glass piece over a dark or photo background, native glass **sliders**, **toggles**, a **capsule toolbar**, and a **round glass button**) and the walkthrough at [Apple’s Liquid Glass — HUDS+GUIS](https://www.hudsandguis.com/home/2025/apple-liquid-glass) are the visual target. If a slider, toggle, toolbar, or button does not look like those system controls, we reimplemented it and should delete the reimplementation.

---

## Rules (native by default)

1. **System components and semantic styles come first.** `Button`, `Toggle`, `Slider`, `Picker`, `TabView`, `NavigationStack`, `.sheet`, `ProgressView`, and system text styles (`.headline`, `.body`, `.caption`, …). Semantic colors (`Color.primary`, `Color.accentColor`, `Color(.label)`, `Color(.systemBackground)`, …). Build with the current SDK and let the system restyle them.
2. **Allowed exceptions are small.** Brand **logo / wordmark** (already in `Assets.xcassets`), and **typography role mapping** from the Codex (SF Pro for human text, SF Mono / `monospacedDigit()` for numbers) expressed as Dynamic Type styles — not raw point sizes. Earned **data color** (the heat ramp) is data, not brand, and must be centralized (`HeatRamp`) rather than pasted as hex. No other custom palette, shadow, blur, or control.
3. **Liquid Glass is for the control / navigation layer that floats over content, never for the content itself, and never stacked on other glass.** That is Apple's rule in *Meet Liquid Glass* (WWDC25, session 219). On a vehicle card, the photo is content; the price button, the true end time, and the source mark may be glass controls above it. The card surface is not a sheet of custom glass. Owner, 2026-12-30: "Follow Apple. Solid rows for content; glass only on buttons and bars." Content uses `nukeSurface` (a solid card) or `nukePlate` (the standard material, over a photo or chart). The lint counts every `.glassEffect(` that does not name its control with `// glass-control: what it is`, and the floor is 0. Two places are artwork and say so with `// native-first-allow:`: a glass card's plates (`Sources/NukeCapture/GlassCard`, owner, 2026-12-31: "Start Liquid Glass") and the set emblem in the card previews (`CardEmblem.swift`). The orb (`Sources/NukeCapture/Marble`) is a control, and its keys are its own: owner, 2027-01-01, "its the orb that has the keyboard in it not that its a button that triggers the keyboard". Apple's keyboard is one key away, and is what VoiceOver gets.
4. **Prefer official glass APIs** when a system control is not enough: [`.glassEffect(_:in:)`](https://developer.apple.com/documentation/swiftui/view/glasseffect(_:in:)), [`GlassEffectContainer`](https://developer.apple.com/documentation/swiftui/glasseffectcontainer), `.buttonStyle(.glass)` / `.glassProminent`, `.interactive()`, official tinting — not a solid fill, not `.ultraThinMaterial` plus `.shadow()`. Adjacent glass controls share one `GlassEffectContainer` so they morph as a single plane.
5. **Regular vs Clear, never mixed.** Regular is the default. Clear only when all three are true: the control sits on media-rich content; a dimming layer will not wreck that content; labels above it are bold and bright. (*Meet Liquid Glass*, 10:31–18:53.)
6. **Tint sparingly, and use the system's glass tint**, not an opaque fill. Tint only the primary action. Don't tint every chip. (*Meet Liquid Glass*; [Adopting Liquid Glass](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass).)
7. **Accessibility is free only if we use the system material.** Reduce Transparency, Increase Contrast, and Reduce Motion adapt automatically for standard components and official `.glassEffect`. Custom blurs and solid capsules do not.
8. **Banned in new code** (ratcheted by `scripts/guardrails/ios-native-first.py`, optional SwiftLint twin in `apps/nuke-capture-ios/.swiftlint.yml`): `Color(hex:)`, `Color(red:)` / `(white:)` / `(hue:)`, `Font.system(size:)`, `.shadow(`, `.blur(radius:)` / `UIVisualEffectView`, hand-rolled tab bars (`UITabBarAppearance`, a custom `*TabBar` struct). Exempt a line only with `// native-first-allow: reason`.
9. **Codex "zero radius / square Nuke surfaces" does not apply to system chrome or to glass controls.** Apple draws Apple. The visible seam the Codex wanted is preserved by *not* restyling system bars, sheets, and controls. Square-ink identity stays in the logo and in data typography, not in a fake iOS-18 card.
10. **No new custom design tokens** without replacing a system one that does not exist. If Apple adds it in the next SDK, we delete our token.

---

## Source of the glass rules: *Meet Liquid Glass*

- **Title:** [WWDC25: Meet Liquid Glass](https://www.youtube.com/watch?v=IrGYUq1mklk) (Apple Developer). Official session page: [Meet Liquid Glass — WWDC25](https://developer.apple.com/videos/play/wwdc2025/219/).
- **Transcript source:** the official English session text on Apple's developer page (retrieved 2026-11-30). YouTube also publishes an official English caption track; the timedtext endpoint returned an empty body from this environment, so the Apple page is the source of record. Related API session: [Build a SwiftUI app with the new design](https://developer.apple.com/videos/play/wwdc2025/323/).
- Speakers (as introduced in the session): Chan, Shubham, and Bruno of Apple's Human Interface design team.

Concrete rules taken from that session, with chapter times:

- **1:29 Dynamics.** Glass is a digital meta-material that *lenses* (bends and concentrates light), not a blur overlay. Controls are rounded, floating, and sized for a finger. They materialize by modulating lensing, not by fading. They flex on touch. As the app changes state, controls on one floating plane morph into each other (this is what `GlassEffectContainer` is for in SwiftUI).
- **6:00 Adaptivity.** Layers continuously adapt to whatever is behind them (tint, shadow, even light/dark on small elements). Scroll Edge Effects dissolve content under the glass so the control stays legible above moving media. Larger glass looks thicker. Use the system material so this comes for free.
- **10:31 Principles.** Reserve Liquid Glass for the **navigation / control layer**. Do not put it in the content layer. Do not put glass on glass. Two variants, never mixed: **Regular** (adaptive, default) and **Clear** (permanently transparent; needs a dimming layer). Clear only over media-rich content, when dimming is acceptable, and when the labels are bold and bright. Small elements (nav bars, tab bars, glyphs) flip light/dark; large elements (menus, sidebars) do not. Official tinting generates a range of tones from the content underneath — a solid fill stays opaque and "breaks the visual character of Liquid Glass." Don't tint everything; put color in the content (the photo) instead. Reduce Transparency, Increase Contrast, and Reduce Motion are automatic when the system material is used.
- **18:53 Next steps.** This is a platform language. Apps that fight it will look dated the moment the next iOS ships.

API map (from Apple's "Adopting Liquid Glass" and the June 2025 [SwiftUI updates](https://developer.apple.com/documentation/Updates/SwiftUI), which the session points at):

| Job | Use this, not a custom view |
|---|---|
| A button on glass | `.buttonStyle(.glass)` or `.glassProminent` |
| A custom control that must be glass | `.glassEffect(.regular, in: .capsule)` (or `.clear` only if the three tests pass), `.interactive()` if it is tappable |
| Several glass controls that should morph as one | `GlassEffectContainer` + `glassEffectID` |
| Tab bar / toolbar / nav bar | System `TabView` / toolbar APIs; opt into minimize / morphing when the SDK offers it; strip custom backgrounds |
| Scroll under glass | `scrollEdgeEffectStyle` |
| Slider, toggle, segmented control | The system controls — they already become Liquid Glass on interaction |

HIG: [Human Interface Guidelines](https://developer.apple.com/design/human-interface-guidelines), [Materials](https://developer.apple.com/design/human-interface-guidelines/materials).

---

## Per-release adoption checklist

Run this when a new iOS / Xcode **beta or GM** drops (WWDC, the first public beta, and GM at minimum). The iOS build already tracks `latest-stable` Xcode; this checklist is the design half of that upgrade.

1. Read the release's [SwiftUI updates](https://developer.apple.com/documentation/Updates/SwiftUI) and the iOS/iPadOS release notes. List every new system component, style, or material (glass, tab-bar minimize, toolbar morphing, scroll-edge, button styles, slider/toggle changes, typography).
2. Install that Xcode, build Nuke, run on a simulator of the new iOS. Screenshot Library, Garage, Explore (vehicle card), Profile, and Work, in light and dark, and with Reduce Transparency / Increase Contrast / Reduce Motion on.
3. For each system surface (tab bar, sheets, toolbars, toggles, sliders, segmented controls, progress, alerts, share sheet): is it still the system component? If a custom background or `UITabBarAppearance` appeared, delete it.
4. For each custom control in those screenshots that now has an official equivalent, file a burn-down (replace, then lower the lint baseline). Priority: Explore card overlays, DesignSystem button styles, material capsules, remaining `.shadow` / `.blur`, fixed font sizes.
5. Adopt new glass / toolbar APIs that apply, including (as of iOS 26): `.glassEffect`, `GlassEffectContainer`, `.buttonStyle(.glass)`, tab-bar minimize, toolbar morphing, `scrollEdgeEffectStyle`. Do not gate them on `#available` unless the deployment target is still behind the API (today it is not — we ship on iOS 26).
6. Confirm Dynamic Type on the five screens (the largest content-size category still layouts). Any new `Font.system(size:)` is a lint failure.
7. Ship the burn-down as its own PR, separate from feature work. Do not invent a parallel card or tab bar "for the new OS."

---

## Weekly / beta-cycle watch routine

A free, read-only check. No paid compute. It opens a checklist, not a merge.

**Sources**

- Apple Developer YouTube RSS: `https://www.youtube.com/feeds/videos.xml?channel_id=UCwrVwiJllwhJUKXKmjLcckQ` (channel [@AppleDeveloper](https://www.youtube.com/@AppleDeveloper), id `UCwrVwiJllwhJUKXKmjLcckQ`).
- [Apple Developer News RSS](https://developer.apple.com/news/rss/news.rss).
- [Apple platform releases RSS](https://developer.apple.com/news/releases/rss/releases.rss) (Xcode / iOS betas and GMs).
- Manual: [SwiftUI updates](https://developer.apple.com/documentation/Updates/SwiftUI) and the [HIG](https://developer.apple.com/design/human-interface-guidelines) (no public RSS; glance at the What's New / updates page).

**What it checks**

`scripts/guardrails/ios-design-watch.py` pulls those feeds, keeps items from the last 10 days whose titles match Liquid Glass, SwiftUI, HIG, iOS SDK / Xcode, tab bar, toolbar, Dynamic Type, materials, or accessibility, and prints a markdown checklist.

**What it outputs**

A dated checklist: each hit is an unchecked item with the link and the questions "do we already use the system API? is glass still only on the control layer? do Dynamic Type, semantic color, and accessibility still come for free?" Plus a standing section: screenshot the five screens on latest-stable Xcode, compare system chrome to the HIG, run `ios-native-first.py`, and fill the per-release checklist if a beta or GM shipped.

Run it weekly, and again whenever a releases-RSS item names a new iOS or Xcode. It does not file issues or spend money. Paste the checklist into the iOS design docket and work the items.

---

## Enforcement added in this proposal

- `scripts/guardrails/ios-native-first.py` — ratchet against `scripts/ci/ios-native-first-baseline.json`. A PR may lower a count, never raise it. Line escape: `// native-first-allow: reason`.
- Hooked into `scripts/ci/verify.sh` (same warn/enforce ratchet as the web design-system rules).
- `apps/nuke-capture-ios/.swiftlint.yml` — the same rules for local SwiftLint; not required in CI (SwiftLint is not in the Xcode Cloud image today).
- `scripts/guardrails/ios-design-watch.py` — the watch routine above.

A dedicated Ubuntu workflow (no Xcode) can be added later as `.github/workflows/ios-native-first.yml` so iOS-path PRs run the ratchet without the full Mac build. Copy:

```yaml
name: iOS native-first lint
on:
  pull_request:
    paths:
      - apps/nuke-capture-ios/**
      - scripts/guardrails/ios-native-first.py
      - scripts/ci/ios-native-first-baseline.json
      - docs/design/NATIVE_FIRST.md
      - .github/workflows/ios-native-first.yml
  push:
    branches: [main]
    paths:
      - apps/nuke-capture-ios/**
      - scripts/guardrails/ios-native-first.py
      - scripts/ci/ios-native-first-baseline.json
permissions:
  contents: read
jobs:
  lint:
    runs-on: ubuntu-latest
    timeout-minutes: 5
    steps:
      - uses: actions/checkout@v4
      - name: Ratchet iOS native-first patterns
        run: python3 scripts/guardrails/ios-native-first.py
```

Existing violations are the floor, not a merge blocker. Burn them down as screens are touched, starting with Explore card controls (a separate executor already has that work; this PR does not touch those files).

---

## What this PR does not do

- No Liquid Glass card implementation, and no edits to `ExplorePagerCard.swift` / Explore overlay files another executor is changing.
- No database work, no token or color-asset migration, no deployment-target change (already 26.0).
- No attempt to force the web's zero-radius canon onto iOS system chrome.
