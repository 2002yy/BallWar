# Testing / 测试

Role: test matrix and run guidance / 测试矩阵与运行建议

Windows 包的[看图试玩](../tools/playtest/README.md)记录玩家预期、实际操作和结算。[试玩问题跟踪](ADJACENT_FINDINGS.md)区分已复现问题和待核实观察。

## Correctness Baseline / 正确性基线

The [Godot Headless Tests workflow](../.github/workflows/test.yml) is authoritative. At main@61b80a5 it lists 15 correctness runners (Godot 4.7.1); this table describes that snapshot, not a fixed release requirement.

| Runner | Category |
|---|---|
| `LayoutSanityTestRunner.gd` | Layout boundary |
| `SmokeTestRunner.gd` | Smoke / fast regression |
| `SaveFlowControllerTestRunner.gd` | Save/load orchestration |
| `IntegrationTestRunner.gd` | Cross-system correctness |
| `StartMenuSceneTestRunner.gd` | Scene wiring |
| `GameStateCoordinatorTestRunner.gd` | Gameplay state flow |
| `GameHUDSceneTestRunner.gd` | Scene wiring |
| `EventRouletteSceneTestRunner.gd` | Scene wiring |
| `RestorePlanTestRunner.gd` | Restore planning |
| `SettingsPanelSceneTestRunner.gd` | Scene wiring |
| `SettingsAndResultTestRunner.gd` | Persisted HUD preferences and result flow |
| `EndToEndContinueMainTestRunner.gd` | Full Main save/continue flow |
| `MatchRandomTestRunner.gd` | Match random streams |
| `BoardCoordinatesTestRunner.gd` | Display/simulation coordinate isolation |
| `AudioIsolationTestRunner.gd` | Audio isolation |

DEV-SPEED controls and battle-tools tests require their separate isolated profile; see [DEV_SPEED.md](technical/DEV_SPEED.md).

The older **1083 expected checks** count belongs to the historical 10-runner
snapshot. Current CI requires each runner to exit successfully with no
`SCRIPT ERROR`, `ERROR:` or `FAIL` in its output; counts may evolve.

## Categories / 测试分类

### Scene Wiring Tests / 场景接线测试

Verify `.tscn` scenes load, node paths stay stable, setup code does not break layout.

Files: `StartMenuSceneTestRunner`, `GameHUDSceneTestRunner`, `EventRouletteSceneTestRunner`, `SettingsPanelSceneTestRunner`

These scenes, together with `PreviewScene.tscn`, are mandatory packaged
resources. Scene tests verify the shipped implementation rather than retired
code-generated fallback interfaces.

Run after: editing `.tscn`, changing scene scripts, changing node paths.

### Coordinator & Restore Helper Tests / 协调器与恢复辅助测试

Verify extracted helper logic without full runtime boot.

Files: `GameStateCoordinatorTestRunner`, `SaveFlowControllerTestRunner`, `RestorePlanTestRunner`

Run after: splitting `Main.gd`, changing save/load orchestration, changing restore boundaries.

### Smoke Test / 冒烟测试

Fast regression guard. Confirms major systems work at high level.

Files: `SmokeTestRunner`

Run after: almost any medium-sized gameplay or system change.

### Integration Test / 集成测试

Medium-weight cross-system correctness. Save/load, battlefield rules, win conditions.

Files: `IntegrationTestRunner`

Run after: touching save/load, battlefield rules, win-condition logic.

### Layout Boundary Test / 布局边界测试

Verify layout profiles, catch overflow and placement regressions.

Files: `LayoutSanityTestRunner`

Run after: changing layout profiles, HUD/chamber/map placement.

## Performance Probes / 性能探针

Not correctness tests. Measure performance and pressure behavior.

- `PerfBurstBenchmark.gd` — full suite
- `PerfBurstBenchmarkSingleTurret.gd` — single-turret half
- `PerfBurstBenchmarkMultiTurret.gd` — multi-turret half

Run when: tuning firing or performance policies, collecting benchmark evidence.

## Test Infrastructure / 测试基础设施

- `scripts/tests/TestAssert.gd`
- `scripts/tests/TestFixtures.gd`

## What To Run / 改动后跑什么

### Editing `.tscn` or UI wiring
1. Scene wiring tests
2. Layout boundary test
3. Smoke test

### Editing save/load or continue orchestration
1. `SaveFlowControllerTestRunner`
2. `RestorePlanTestRunner`
3. `IntegrationTestRunner`
4. `SmokeTestRunner`

### Editing restore ownership or sequencing
1. `RestorePlanTestRunner`
2. `SaveFlowControllerTestRunner`
3. `SmokeTestRunner`
4. `IntegrationTestRunner`

### Editing gameplay state flow
1. `GameStateCoordinatorTestRunner`
2. `SmokeTestRunner`
3. `IntegrationTestRunner` if save/win flow involved

### Adding a new gameplay feature
1. Most relevant helper/scene tests
2. `SmokeTestRunner`
3. `IntegrationTestRunner` if rules/save/win flow changed
4. Performance probe only if runtime pressure or rendering cost changes

## CI / GitHub Actions

The `Godot Headless Tests` workflow in `.github/workflows/test.yml` imports
the project, validates it, then runs the configured runners in two isolated batches on
pushes to `main` and pull requests. Logs are uploaded even on failure.
