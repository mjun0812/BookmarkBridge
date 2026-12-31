# Design Guide

[日本語](design_ja.md)

The BookmarkBridge macOS app UI follows a hybrid of **Linear's dense, quiet visual precision** and **Apple Human Interface Guidelines (macOS)**. The design system lives in `macos/App/DesignSystem.swift` so all pages and sheets share the same tokens and UI components.

## Core Principles

- **Quiet surface hierarchy**: Establish depth through subtle luminance steps between canvas, sidebar, and cards plus 1pt hairline borders instead of heavy drop shadows.
- **Separated material layers**: Leave translucent materials to native macOS sidebars and toolbars, while keeping content-layer cards flat (never stack glass on glass).
- **Hierarchy via weight and contrast, not oversized headings**: Keep section headers restrained (`12pt Semibold` in `.secondary`) so counts, statuses, and actions stand out.
- **Single-column list rhythm**: Present conflicts, synced folders, exclusion rules, history entries, and Chrome profiles with the same scannable row structure.
- **Strict action hierarchy**: Limit each screen to one Primary action and separate row-level Secondary actions from low-emphasis Ghost navigation controls.
- **No self-evident notices**: Omit disclaimers and redundant helper copy that repeat what the heading or UI already makes obvious; show copy only for non-obvious state or hidden interactions.
- Omit trailing ellipses from menu items, button labels, and progress messages.

## Design Tokens

| Category | Token | Value / Rule | Usage |
| --- | --- | --- | --- |
| Spacing | `DS.Space` | `4 / 8 / 12 / 16 / 24 pt` | 4–8pt within related groups, 20–24pt between sections |
| Corner Radius | `DS.Radius` | Control `6 pt` / Card `8 pt` / Pill `999 pt` | Crisp, tool-like geometry |
| Hairline Borders | `DS.Palette.border` / `divider` | `primary` at `8%` / `7%` opacity (1pt) | Subtle structural separation |
| Card Surface | `SurfaceCard` | Dark: `white 4%` / Light: `controlBackgroundColor` | Flat elevated cards without drop shadows |
| Row Hover | `DS.Palette.rowHover` | `primary` at `3.5%` opacity | Subtle interactive feedback |
| Tabular Numerals | `.monospacedDigit()` | Required on all counts, timestamps, and progress | Prevents jitter and keeps columns aligned |

## Shared UI Components

- **`SurfaceCard`**: Replaces default `GroupBox` with a flat `8pt`-rounded card and a `1pt` hairline border.
- **`SectionHeader`**: Combines a quiet `12pt Semibold .secondary` title with an optional trailing action slot (`Resolve All`, `Show Scope`, etc.).
- **`InteractiveRow`**: Standard single-line list row with `9pt` vertical / `12pt` horizontal padding, subtle hover state, and `HairlineDivider` separators.
- **`StatusDot` / `CountPill` / `StatusBadge`**: 8pt semantic status dots, tabular-numeral count capsules, and status badges.
- **Button Hierarchy (`LinearButtonStyle`)**:
  - `linearPrimary`: System accent fill for the primary action
  - `linearSecondary`: Subtle surface fill with `1pt` hairline border for row actions (`Resolve`, `Details`)
  - `linearGhost`: Transparent idle state with `.secondary` label, tinted on hover for auxiliary links (`Sync Again`)
  - `linearDestructive`: Restrained red action for deletion and cancellation

## Semantic Colors

| Color | Meaning | Primary Usage |
| --- | --- | --- |
| Green (`.green`) | Healthy, synced, added | Fresh reads, synced status, added badges |
| Orange (`.orange`) | Needs attention, title conflict | Attention icons, unmatched counts and warning borders, title conflict dots |
| Red (`.red`) | Deletion, failure | Deletion badges, deletion conflict dots, errors |
| Blue (`.blue`) | Updated, URL conflict, primary | Updated badges, URL conflict dots, primary actions |
| Purple (`.purple`) | Moved | Moved badges, destination conflict dots |
| Teal (`.teal`) | Reordered | Reordered badges, order conflict dots |

## References

- [Linear UI Redesign](https://linear.app/now/how-we-redesigned-the-linear-ui)
- [Linear Method](https://linear.app/method)
- [Apple Human Interface Guidelines — Designing for macOS](https://developer.apple.com/design/human-interface-guidelines/designing-for-macos)
