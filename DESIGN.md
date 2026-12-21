# Tasker Design System — Warm Graphite

> Living design reference for Tasker (`lib/ui/theme/app_theme.dart`).

## Aesthetic & Mode
- **Surface Mode**: `Operate` (daily ADHD task, calendar, and inbox execution).
- **World**: Warm Graphite — calm charcoal surfaces, warm ivory ink, mineral teal selection accent, and tabular monospace metadata (`IBM Plex Sans` + `IBM Plex Mono`).

## Color Tokens (`AppColors`)

| Role | Token | Hex | Contrast on `#1D1D1B` |
|---|---|---|---|
| Sidebar | `sidebar` | `#111110` | — |
| Background | `background` | `#161614` | — |
| Surface | `surface` | `#1D1D1B` | — |
| Elevated Surface | `surfaceLight` | `#272724` | — |
| Hairline Border | `border` | `rgba(239,236,230,0.09)` | — |
| Strong Border | `borderStrong` | `rgba(239,236,230,0.16)` | — |
| Primary Ink | `textPrimary` | `#EFECE6` | ~14.6:1 (AAA) |
| Secondary Ink | `textSecondary` | `#B5B0A8` | ~8.1:1 (AAA) |
| Muted Metadata Ink | `textMuted` | `#9B968E` | ~5.8:1 (AA) |
| Brand Accent | `primary` | `#3CA89C` | ~6.1:1 (AA) |
| Active / Done | `inProgress` | `#3EB489` | ~7.0:1 (AA) |
| Overdue / Danger | `overdue` | `#E5484D` | ~4.6:1 (AA) |

## Priority Scale (`AppColors.forPriorityLevel`)
- **3-level config**: L1 Slate Cobalt (`#5E94D4`) → L2 Warm Amber (`#E09F3E`) → L3 Crimson (`#E5484D`).
- **4-level config**: L1 Slate Cobalt (`#5E94D4`) → L2 Warm Amber (`#E09F3E`) → L3 Burnt Coral (`#F07148`) → L4 Crimson (`#E5484D`).
- **5-level config**: L1 Slate Cobalt (`#5E94D4`) → L2 Mineral Teal (`#3CA89C`) → L3 Warm Amber (`#E09F3E`) → L4 Burnt Coral (`#F07148`) → L5 Crimson (`#E5484D`).

## Responsive Density & Accessibility
- **Mobile (`< 600px`)**: `44–48px` minimum touch targets on task actions, category pills, and header icon buttons; compact icon-only secondary header actions to prevent overflow.
- **Desktop (`>= 840px`)**: `240px` left sidebar, compact `32–36px` controls, Week-default Calendar view.
- **Motion**: `160ms` `Curves.easeOutCubic` micro-transitions; confetti skips particles when `MediaQuery.disableAnimations` is active.
- **No redundant account chrome**: OAuth connection management lives in Settings; Calendar shows the grid directly and Ideas keeps a 1-line status strip.
