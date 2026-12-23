# `@a2ui/solid`

SolidJS v2.0+ renderer for [A2UI v1.0](https://a2ui.org/) declarative agent-to-UI surfaces.

Supports:
- **A2UI v1.0 message processor** (`createSurface`, `updateComponents`, `updateDataModel`, `deleteSurface`) with RFC-6901 JSON Pointer bindings (`{ "path": "/..." }`).
- **Basic Catalog v1** (`https://a2ui.org/specification/v1_0/catalogs/basic/catalog.json`): all 18 components (`Text`, `Image`, `Icon`, `Video`, `AudioPlayer`, `Row`, `Column`, `List`, `Card`, `Tabs`, `Modal`, `Divider`, `Button`, `TextField`, `CheckBox`, `ChoicePicker`, `Slider`, `DateTimeInput`).
- **Agent Changelog Catalog v1** (`https://devcentr.org/a2ui/catalogs/agent-changelog/v1/catalog.json`): `MetricCard`, `ActivityBarChart`, `SparklineChart`, `BreakdownChart`, `TimelineEntry`, `DiffStat`, `CommitPill`, `TopicBreadcrumb`, `HierarchyTree`, `BadgeStrip`, `CodeBlock`, `StatusBanner`.
- **VegaChart v1** declarative SVG chart fallback.
- Pure semantic CSS variable styling (`--surface-0..3`, `--border-subtle`, `--text-primary`, `--text-muted`, `--primary`, `--status-*`) compatible with `@devcentr/theme-engine`.
