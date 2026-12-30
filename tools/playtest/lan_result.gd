extends Control
## The referee awards team wins even to eliminated members. Never infer victory
## from the local turret, gate count or final shooter.
var rows := []
var gates: Label
var stats: Label
var reports: Button
var archive: Button
var leave: Button


static func summary(data: Dictionary) -> Dictionary:
	var board: Dictionary = data.public
	var me := int(data.seat)
	var won: bool = me in board.winners.map(func(f): return int(f))
	var outcome := "平局" if board.draw else ("胜利" if won else "落败")
	return {"tick":int(board.tick),"seat":me,"outcome":outcome,"result":board.result,
		"winners":board.winners,"role":data.role,"name":board.seats[me].name}


func setup(client) -> void:
	hide()
	for i in 7:
		var line := []
		for x in [728,800,880,984]:
			var label: Label = client._label(Vector2(x,167+i*40),76,17,Color.WHITE)
			label.reparent(self,false)
			line.append(label)
		rows.append(line)
	gates = client._label(Vector2(728,459),350,16,client.GOLD)
	stats = client._label(Vector2(728,501),350,16,client.MINT)
	archive = client._button(Rect2(728,551,170,48),"外交与情报",client._open_intel)
	reports = client._button(Rect2(908,551,170,48),"整轮战报",client._toggle_mail)
	leave = client._button(Rect2(728,618,350,50),"返回大厅" if client.status_file!="" else "关闭战场",client.quit,true)
	for node in [gates,stats,archive,reports,leave]:
		node.reparent(self,false)


func fill(client) -> void:
	var board: Dictionary = client.data.public
	var mail: Dictionary = client.data.mail
	var me := int(client.data.seat)
	var winners: Array = board.winners.map(func(f): return int(f))
	for i in 7:
		var row: Dictionary = board.seats[i]
		var line: Array = rows[i]
		line[0].text = "我方" if i==me else row.name
		line[0].add_theme_color_override("font_color",GameConfig.faction_color(i).lightened(.35))
		line[1].text = row.role
		line[2].text = "存活" if row.alive else "出局"
		line[2].add_theme_color_override("font_color",client.MINT if row.alive else client.MUTED)
		line[3].text = "平局" if board.draw else ("胜方" if i in winners else "负方")
		line[3].add_theme_color_override("font_color",client.GOLD if i in winners else client.MUTED)
	var owners := PackedStringArray()
	for i in 3:
		owners.append(client.GATES[i]+" "+client._name(int(board.gates[i])))
	gates.text = "   /   ".join(owners)
	stats.text = "我方履约 %d 次   ·   背约 %d 次   ·   战报 %d 轮"%[mail.ledger.honored,mail.broken,mail.salvos.size()]
	reports.disabled = client.letter.disabled
	if reports.disabled:
		reports.text = "暂无战报"
