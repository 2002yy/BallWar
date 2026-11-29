# Launch an isolated Windows debug session. Every invocation gets a new profile.
param(
    [Parameter(Mandatory = $true)]
    [string]$Godot,
    [string]$OutputRoot = (Join-Path $env:LOCALAPPDATA 'BallWar Dev Sessions'),
    [ValidateSet('Classic', 'Reserve', 'Additive', 'Construction', 'Facility', 'Fortress', 'Breach',
        'Collision', 'Velocity', 'Piercing', 'Heavy', 'Explosive', 'Cluster', 'Interceptor', 'Homing', 'Mixed', 'MixedFortress')]
    [string]$Scenario,
    [switch]$Demo,
    [switch]$CheckControls,
    [switch]$CheckBattleTools,
    [switch]$FortressLab,
    [switch]$FortressFixture,
    [switch]$BreachLab,
    [switch]$BreachFixture,
    [switch]$CollisionLab,
    [switch]$CollisionFixture,
    [switch]$VelocityLab,
    [switch]$VelocityFixture,
    [switch]$HeavyLab,
    [switch]$HeavyFixture,
    [switch]$PiercingLab,
    [switch]$PiercingFixture,
    [switch]$ExplosiveLab,
    [switch]$ExplosiveFixture,
    [switch]$ClusterLab,
    [switch]$ClusterFixture,
    [switch]$InterceptorLab,
    [switch]$InterceptorFixture,
    [switch]$HomingLab,
    [switch]$HomingFixture,
    [switch]$MixedAmmoLab,
    [switch]$MixedAmmoFixture,
    [switch]$MixedFortressLab,
    [switch]$MixedFortressFixture
)
$ErrorActionPreference = 'Stop'
if ($CheckControls -and $CheckBattleTools) {
    throw 'Select one verification mode at a time.'
}
$fortressMode = $FortressLab -or $FortressFixture
$breachMode = $BreachLab -or $BreachFixture
if ($fortressMode -and $breachMode) {
    throw 'Select one experimental map at a time.'
}
$velocityMode = $VelocityLab -or $VelocityFixture
$heavyMode = $HeavyLab -or $HeavyFixture
$piercingMode = $PiercingLab -or $PiercingFixture
$explosiveMode = $ExplosiveLab -or $ExplosiveFixture
$clusterMode = $ClusterLab -or $ClusterFixture
$interceptorMode = $InterceptorLab -or $InterceptorFixture
$homingMode = $HomingLab -or $HomingFixture
$mixedFortressMode = $MixedFortressLab -or $MixedFortressFixture
if ($mixedFortressMode -and ($MixedAmmoLab -or $MixedAmmoFixture)) {
    throw 'Select one starting map for the mixed ammunition experiment.'
}
$mixedAmmoMode = $MixedAmmoLab -or $MixedAmmoFixture -or $mixedFortressMode
$collisionOnly = $CollisionLab -or $CollisionFixture
$weaponModes = @($collisionOnly, $velocityMode, $heavyMode, $piercingMode, $explosiveMode, $clusterMode, $interceptorMode, $homingMode, $mixedAmmoMode).Where({ $_ })
if ($weaponModes.Count -gt 1) {
    throw 'Select one experimental weapon ruleset at a time.'
}
$collisionMode = $weaponModes.Count -gt 0
if ($collisionMode -and ($fortressMode -or $breachMode)) {
    throw 'Weapon experiments select their own maps.'
}
if (($CheckControls -or $CheckBattleTools) -and ($fortressMode -or $breachMode -or $collisionMode)) {
    throw 'The standard control checks start from the ordinary menu.'
}
$scenarioArguments = @{
    Classic = @()
    Reserve = @('--reserve-lab')
    Additive = @('--additive-lab')
    Construction = @('--construction-lab')
    Facility = @('--facility-lab')
    Fortress = @('--fortress-lab')
    Breach = @('--breach-lab')
    Collision = @('--collision-lab')
    Velocity = @('--velocity-lab')
    Piercing = @('--piercing-lab')
    Heavy = @('--heavy-lab')
    Explosive = @('--explosive-lab')
    Cluster = @('--cluster-lab')
    Interceptor = @('--interceptor-lab')
    Homing = @('--homing-lab')
    Mixed = @('--mixed-ammo-lab')
    MixedFortress = @('--mixed-ammo-lab', '--mixed-fortress')
}
$demoArguments = @{
    Construction = '--construction-fixture'
    Facility = '--construction-fixture'
    Fortress = '--construction-fixture'
    Breach = '--construction-fixture'
    Collision = '--collision-fixture'
    Velocity = '--velocity-fixture'
    Piercing = '--piercing-fixture'
    Heavy = '--heavy-fixture'
    Explosive = '--explosive-fixture'
    Cluster = '--cluster-fixture'
    Interceptor = '--interceptor-fixture'
    Homing = '--homing-fixture'
    Mixed = '--mixed-ammo-fixture'
    MixedFortress = '--mixed-ammo-fixture'
}
if ($Scenario -and ($CheckControls -or $CheckBattleTools -or $fortressMode -or $breachMode -or $collisionMode)) {
    throw 'Use -Scenario by itself or with -Demo.'
}
if ($Demo -and (!$Scenario -or !$demoArguments.ContainsKey($Scenario))) {
    throw '-Demo requires a scenario with an opening demonstration.'
}
$engine = (Get-Item -LiteralPath $Godot).FullName
$project = (Get-Item -LiteralPath (Join-Path $PSScriptRoot '..')).FullName
New-Item -ItemType Directory -Path $OutputRoot -Force | Out-Null
$token = 'ballwar-dev-' + [guid]::NewGuid().ToString('N')
$profile = (New-Item -ItemType Directory -Path (Join-Path $OutputRoot $token)).FullName
[IO.File]::WriteAllText((Join-Path $profile '.ballwar-dev-speed'), $token)
$env:APPDATA = $profile
$env:BALLWAR_DEV_TOKEN = $token
Write-Host "DEV-SPEED profile: $profile"
$flags = @()
if ($CheckControls) {
    $flags = @('--headless', '--audio-driver', 'Dummy', '--script', 'res://scripts/tests/DevSpeedControlsTestRunner.gd')
}
if ($CheckBattleTools) {
    $flags = @('--headless', '--audio-driver', 'Dummy', '--script', 'res://scripts/tests/DevBattleToolsTestRunner.gd')
}
$gameArgs = @('--ballwar-dev-speed')
if ($fortressMode) {
    $gameArgs += '--fortress-lab'
}
if ($breachMode) {
    $gameArgs += '--breach-lab'
}
if ($FortressFixture -or $BreachFixture) {
    $gameArgs += '--construction-fixture'
}
if ($mixedAmmoMode) {
    $gameArgs += '--mixed-ammo-lab'
} elseif ($homingMode) {
    $gameArgs += '--homing-lab'
} elseif ($interceptorMode) {
    $gameArgs += '--interceptor-lab'
} elseif ($clusterMode) {
    $gameArgs += '--cluster-lab'
} elseif ($explosiveMode) {
    $gameArgs += '--explosive-lab'
} elseif ($piercingMode) {
    $gameArgs += '--piercing-lab'
} elseif ($heavyMode) {
    $gameArgs += '--heavy-lab'
} elseif ($velocityMode) {
    $gameArgs += '--velocity-lab'
} elseif ($collisionMode) {
    $gameArgs += '--collision-lab'
}
if ($CollisionFixture) {
    $gameArgs += '--collision-fixture'
}
if ($VelocityFixture) {
    $gameArgs += '--velocity-fixture'
}
if ($HeavyFixture) {
    $gameArgs += '--heavy-fixture'
}
if ($PiercingFixture) {
    $gameArgs += '--piercing-fixture'
}
if ($ExplosiveFixture) {
    $gameArgs += '--explosive-fixture'
}
if ($ClusterFixture) {
    $gameArgs += '--cluster-fixture'
}
if ($InterceptorFixture) {
    $gameArgs += '--interceptor-fixture'
}
if ($HomingFixture) {
    $gameArgs += '--homing-fixture'
}
if ($mixedFortressMode) {
    $gameArgs += '--mixed-fortress'
}
if ($MixedAmmoFixture -or $MixedFortressFixture) {
    $gameArgs += '--mixed-ammo-fixture'
}
if ($Scenario) {
    $gameArgs += $scenarioArguments[$Scenario]
}
if ($Demo) {
    $gameArgs += $demoArguments[$Scenario]
}
& $engine --path $project @flags -- @gameArgs
exit $LASTEXITCODE
