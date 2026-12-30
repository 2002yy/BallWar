# PowerShell 7. Local Windows playtest build, never publish room data.
param(
    [Parameter(Mandatory)][string]$Destination,
    [Parameter(Mandatory)][string]$Godot,
    [Parameter(Mandatory)][string]$Pack
)
$ErrorActionPreference = 'Stop'
if (Test-Path -LiteralPath $Destination) {throw 'Use a new output directory'}
$engine = (Resolve-Path -LiteralPath $Godot).Path
if ($engine -like '*_console.exe') {throw 'Use the standalone Godot GUI executable'}
$pck = (Resolve-Path -LiteralPath $Pack).Path
$out = (New-Item -ItemType Directory -Path $Destination).FullName
$bundle = Join-Path $out 'dist/BallWarLAN'
$extra = foreach ($file in 'lobby.gd','lan_treaty.gd','lan_diplomacy.gd','lan_mail.gd','lan_intel.gd','lan_result.gd','lan_siege.gd','lan_sound.gd','lan_parley.gd','lan_blast.gd','lan_blast.gdshader','lan_relief.gdshader','lan_host.gd','lan_client.gd','council.gd') {
    '--add-data'
    (Join-Path $PSScriptRoot $file) + ';.'
}
$extra += '--add-data', ((Join-Path $PSScriptRoot '../../assets/ui/lan_verdict.png') + ';.')
$extra += '--add-data', ((Join-Path $PSScriptRoot '../../assets/ui/lan_siege.png') + ';.')
py -3.12 -B -m PyInstaller --onedir --windowed --noupx --name BallWarLAN --log-level WARN --distpath "$out/dist" --specpath $out --workpath "$out/work" @extra "$PSScriptRoot/lobby.py"
if ($LASTEXITCODE) {throw 'PyInstaller build failed'}
New-Item -ItemType Directory -Path "$bundle/Engine" | Out-Null
Copy-Item -LiteralPath $engine -Destination "$bundle/Engine/Godot.exe"
Copy-Item -LiteralPath $pck -Destination "$bundle/Engine/BallWar.pck"
Copy-Item -LiteralPath "$PSScriptRoot/../../LICENSE","$PSScriptRoot/../../assets/ASSET_SOURCES_AND_LICENSES.md","$PSScriptRoot/LAN.md" -Destination $bundle
@'
import importlib.metadata as meta
import pathlib, shutil, sys
notices = pathlib.Path(sys.argv[1]) / "Notices"
notices.mkdir()
shutil.copyfile(pathlib.Path(sys.base_prefix) / "LICENSE.txt", notices / "Python.txt")
for name in ("bcrypt", "cffi", "cryptography"):
    for item in meta.files(name):
        if item.name.startswith("LICENSE"):
            shutil.copyfile(item.locate(), notices / (name + "-" + item.name + ".txt"))
'@ | py -3.12 -B - "$bundle"
if ($LASTEXITCODE) {throw 'Missing Python notices'}
$env:BW_NOTICE = "$bundle/Engine/Godot-notices.txt"
$notice = Join-Path $out 'notices.gd'
@'
extends SceneTree
func _initialize() -> void:
	var f := FileAccess.open(OS.get_environment("BW_NOTICE"),FileAccess.WRITE)
	f.store_string(Engine.get_license_text()+"\n"+JSON.stringify(Engine.get_copyright_info(),"  ")+"\n"+JSON.stringify(Engine.get_license_info(),"  "))
	f.close()
	quit()
'@ | Set-Content -LiteralPath $notice -Encoding utf8
$proc = Start-Process -FilePath $engine -ArgumentList "--headless --script `"$notice`"" -WorkingDirectory $out -WindowStyle Hidden -PassThru -Wait
if ($proc.ExitCode -or !(Test-Path -LiteralPath $env:BW_NOTICE)) { throw 'Missing engine notices' }
@'
双击 BallWarLAN.exe 启动。请保留解压后的整个文件夹。

同一局域网的两台电脑使用同一版本。房主选择当前网络，创建房间，复制邀请码给好友。
好友粘贴邀请码，点击加入房间。双方自动进入战场。邀请码仅限一人使用。
仅向信任的好友提供邀请码。房主掌握对局判定与所有身份。
请保留大厅窗口。关闭战场可在大厅重新加入。房主离开大厅将解散房间。
单机练习可直接点「本机双窗口练习」。本包使用本地电脑席位，不请求外部模型。
点击炮塔或门楼，再按「集火」。可公开讨伐或护驾。双方使用同版 V14-15 BW4 包。
双方需要同一份完整解压包。旧邀请码不能使用。更换邀请码后旧码立即失效。
终局查看七方旗帜、门楼归属及本席战报。房主保留房间时，离线好友有 30 秒可从原大厅重进查看。
双方分别准备后倒计时 3 秒开战。交涉可提议停火、援助或反间。战场右上方可静音。
终局 30 秒内，房主先点「原席再战」，好友再点即可免输码加入。常规再开一局仍需分享新邀请码。
点「外交与情报」查看本席的外交记录、信誉和公开战况。读记录时仍可点右下角回复密信。
打开「密约」可与另一位玩家议价。也可点电脑炮塔，按「改与…密谈」，再选合击目标。
签约倒计时内可点「秘密换约」邀请第三方反攻原盟友，或接受电脑的挖角密信。执行前仍保密。
玩家签约后通常有 20 秒准备，前 10 秒可发出玩家邀请。最后 10 秒仍可答复或改邀电脑，最后 5 秒注意倒计时。
换约成功额外付 1 点储备，30 秒内不能再背约。双方都可能变卦。完整规则见 LAN.md。
前 3 秒判断是否齐射。之后出膛的首弹标「迟发」。点开密约结果看双方首弹的实际战果。
点「整轮战报」查看 10 秒集火的实际扣血和守住的地块。可翻看前几轮，重连和终局后也能查看。
'@ | Set-Content -LiteralPath "$bundle/开始游戏.txt" -Encoding utf8
Write-Output $bundle
