# Asset Sources And Licenses / 素材来源与授权

This folder is a curated, import-ready asset tree.  
这个目录只保留整理后的可导入素材，不是原始下载包堆放区。

## 1. Rules / 规则

- raw marketplace and download artifacts stay in `art_reference/free_ui_assets/`
- only curated, usage-oriented files belong under `assets/`
- every imported pack must have a source note and a license note

## 2. Folder Layout / 目录结构

- `assets/ui/court_dock.png` — original in-game resource and command symbols, authored for BallWar. No third-party inputs. Published from `art_reference/court_dock` by the project vector_ui pipeline.
- `assets/landscape/` — V14-25 Royal Court
  - `highland.png`, `sea.png`, `citadel.png` are original 2D scenery generated with OpenAI ImageGen for this game. No third-party source images or licensed packs were used.
  - Use under the applicable OpenAI output terms. The game draws ownership, damage and moving pieces at runtime.

- `assets/ui/`
  - curated UI frames, overlays, fonts, and icon sets
- `assets/sfx/`
  - reserved for explicitly licensed audio only
- `assets/background/`
  - redistribution-safe background candidates

## 3. Imported Packs / 当前已导入

### `assets/ui/kenney_scifi`

- source pack: `kenney_ui-pack-sci-fi.zip`
- source reference: `art_reference/free_ui_assets/kenney_page.html`
- original pack name: `Kenney UI Pack - Sci-Fi`
- license: `CC0`
- imported content:
  - UI bars
  - header and button shells
  - crosshair accents
  - shadow slices
  - `Kenney Future` fonts

### `assets/ui/wenrexa_scifi_minimalism_01`

- source pack: `wenrexa_ui-scifi-minimalism-01_real.zip`
- source reference: `art_reference/free_ui_assets/wenrexa_purchase.html`
- likely source page: `https://wenrexa.itch.io/ui-scifi-minimalism-01`
- license: `CC0`
- imported content:
  - panel and top-menu overlays
  - button shells
  - arrows
  - scroll and slider parts
  - decorative info blocks
  - compact icon blocks

### `assets/ui/game_icons_scifi`

- source pack: `game-icons_science-fiction_svg_white-transparent.zip`
- source reference: `art_reference/free_ui_assets/gameicons_scifi.html`
- source page: `https://game-icons.net/tags/science-fiction.html`
- license: `CC BY 3.0`
- local license copy: `assets/ui/game_icons_scifi/license.txt`

Imported icons and authors:

- `event_icons/energise.svg` - Lorc
- `event_icons/targeting.svg` - Lorc
- `event_icons/forward-field.svg` - Lorc
- `event_icons/bubble-field.svg` - Lorc
- `event_icons/radar-dish.svg` - Lorc
- `event_icons/rocket-thruster.svg` - Delapouite
- `totem_candidates/tesla-turret.svg` - Lorc
- `totem_candidates/power-generator.svg` - Delapouite
- `totem_candidates/star-gate.svg` - Delapouite
- `totem_candidates/double-ringed-orb.svg` - Lorc

Credits rule:

- keep a credits line in the shipped project if any of these icons are used
- recommended wording:
  - `Icons made by Lorc and Delapouite via Game-icons.net (CC BY 3.0)`

### `assets/background/wenrexa_scifi`

- source pack: `wenrexa_ui-scifi-minimalism-01_real.zip`
- source reference: `art_reference/free_ui_assets/wenrexa_purchase.html`
- license: `CC0`
- imported content:
  - `Background.jpg`

## 4. Not Mirrored Into `assets/` / 未直接镜像进 `assets/` 的素材

### Cat's Tooth free sci-fi backgrounds

- source pack: `cats_tooth_free-scifi-backgrounds_real.zip`
- source reference:
  - `art_reference/free_ui_assets/cats_page.html`
  - `art_reference/free_ui_assets/cats_file_api_pretty.json`
- source page: `https://cats-tooth-studio.itch.io/free-sci-fi-backgrounds`
- license note from prior audit:
  - custom free-use terms
  - no raw redistribution as-is
  - no AI training or AI-use permission

Decision:

- keep this pack in `art_reference/free_ui_assets/`
- do not mirror the raw background files into `assets/background/`
- if the project wants to ship a derived background later, re-check the specific terms first

## 5. SFX Status / 音效状态

### Current imported audio subset / 当前已导入音频子集

The project now includes a first-pass curated audio subset under `assets/sfx/`.
当前项目已经导入第一轮筛选后的音频子集，位于 `assets/sfx/`。

### Original score · Contour Lines / 等高线

The four V07-4 Ogg files in `assets/sfx/music/` are original project music under the repository license. They use synthesized oscillators, filtered noise, envelopes and generated reverb, with no third-party samples. `council.ogg` is the menu theme, `front.ogg` and `march.ogg` are synchronized 96 BPM battle stems and `coda.ogg` plays once at match end. The older Space Echo and Space Dungeon files remain unused alternatives.

### Imported sound library

Imported categories:

- `bullets/`
- `capture/`
- `ui_click/`
- `ui_hover/`
- `event_roulette/`
- `event_result/`
- `chamber/`
- `turret_destroy/`
- `timer_warning/`
- `results/`
- `music/`
- `ambient/`

Selection note:

- `assets/sfx/SFX_SELECTION_NOTES.md`

Primary source packs and licenses:

- `50 CC0 Sci-Fi SFX` - author `rubberduck` - `CC0`
- `Interface Sounds` - author `Kenney` - `CC0`
- `UI sounds` - author `HaelDB` - `CC0`
- `Interface Beeps` - `CC0`
- `10 Clicks and Switches` - author `StarNinjas` - `CC0`
- `GUI Sound Effects` - author `Lokif` - `CC0`
- `Win Jingle` - author `Fupi` - `CC0`
- `Victory Sting` - author `congusbongus` - `CC0`
- `Space Echo` - author `Centurion_of_war` - `CC0`
- `Sci-Fi Background noise` - author `Spring Spring` - `CC0`
- `Space Dungeon` - author `MintoDog` - `CC0`

Local source and license evidence:

- original archives, provenance snapshots and the few retained non-identical metadata files (verified extracted audio copies were removed in November 2026):
  - `art_reference/asset_gap_downloads/`
  - the three standalone music downloads have exact-byte copies retained under `assets/sfx/`; see [reference asset deduplication mapping](../art_reference/README.md#已去重的音乐源文件2026-11-22)
- saved source pages and license snapshots:
  - `art_reference/asset_gap_downloads/licenses/`

### Interface fonts / 界面字体

The two variable TTFs in `assets/ui/fonts/` are unmodified upstream files.
Both use the SIL Open Font License 1.1. The export presets include the two
copyright and license files alongside the imported fonts.

| Local file | Distribution and upstream filename | License | SHA-256 of TTF |
| --- | --- | --- | --- |
| Inter.ttf | [Google Fonts](https://github.com/google/fonts/tree/main/ofl/inter) · `Inter[opsz,wght].ttf` | Inter-OFL.txt | `29160a80ff49ddcab2c97711247e08b1fab27a484a329ce8b813d820dc559031` |
| NotoSansSC.ttf | [Google Fonts](https://github.com/google/fonts/tree/main/ofl/notosanssc) · `NotoSansSC[wght].ttf` | NotoSansSC-OFL.txt | `a3041811a78c361b1de50f953c805e0244951c21c5bd412f7232ef0d899af0da` |

`Body.tres` and `Strong.tres` select weights at runtime. `Headline.tres`
requests a local Chinese serif face when available. No system font file is redistributed.

## 6. Feature Mapping / 功能映射建议

- menu background
  - safe current candidate: `assets/background/wenrexa_scifi/Background.jpg`
  - restricted external candidate: Cat's Tooth pack in `art_reference/free_ui_assets/`
- button SFX
  - no approved asset imported yet
- turret animation dressing
  - no direct animation sheet imported yet
  - Kenney crosshair accents and Wenrexa overlays can serve as style references
- chamber glow framing
  - use Kenney bars/gloss slices and Wenrexa panel overlays
- faction totems
  - start from `assets/ui/game_icons_scifi/totem_candidates/`
- victory and event presentation
  - combine Wenrexa panel layers, Game-Icons, and custom tween/VFX work

## 7. Related Docs / 相关文档

- `art_reference/free_ui_assets/FREE_UI_INTEGRATION_PLAN.md`
- `docs/technical/TECHNICAL_GUIDE.md`
- `docs/design/ASSET_GAP_PLAN.md`
- `assets/sfx/SFX_SELECTION_NOTES.md`

## 8. Asset Integration Status / 素材集成状态 (v2.1.8 audit)

### Current State: complete disconnect between code and assets

All 214 source files in `assets/` are import-ready (with `.import` files) but **zero**
are referenced by any `.gd` or `.tscn` file. The game renders entirely through
procedural drawing primitives (`ColorRect`, `draw_rect`, `draw_string`) with
Godot's built-in `ThemeDB.fallback_font`.

### What's unused (exists in `assets/`, not referenced in code)

| Category | Count | License |
|---|---|---|
| Kenney Scifi UI (bars/buttons/crosshairs/shadows) | 208 PNG | CC0 |
| Wenrexa Scifi UI (buttons/arrows/panels/sliders) | 36 PNG | CC0 |
| Game event icons (bubble-field etc.) | 6 SVG | CC BY 3.0 |
| Totem candidates (totem icons) | 4 SVG | CC BY 3.0 |
| Kenney Future fonts (regular + narrow) | 2 TTF | CC0 |
| Sci-fi background | 2 JPG | CC0 |

### What's still missing or not yet integrated

| Category | Status |
|---|---|
| Audio playback wiring | Audio files now exist, but runtime playback is still not implemented |
| Button SFX integration | Files prepared, but not yet connected to menu buttons |
| Background music integration | Files prepared, but not yet connected to menu or battle state |
| Custom theme resource | No `.tres` files exist |
| Audio bus configuration | No `[audio]` section in `project.godot` |

### Recommended integration order / 推荐集成顺序

**Round 1 — immediate visual impact:**
1. Global font: replace `ThemeDB.fallback_font` with `Kenney Future.ttf`
2. Menu background: load `Background.jpg` instead of solid `ColorRect`
3. Score bar: use `kenney` bar slices (rounded corners + gloss overlay)
4. Side buttons: use `kenney` button_square_header shells

**Round 2 — audio foundation:**
5. Bullet fire SFX + cell capture SFX
6. Button hover/click feedback

**Round 3 — polish:**
7. Faction totems from `game_icons_scifi/totem_candidates/`
8. Event roulette SFX
9. Victory/defeat jingle
