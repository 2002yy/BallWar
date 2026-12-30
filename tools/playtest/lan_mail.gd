extends Control
## Private drawer. The client selects a proposal, the host prices and settles it.
signal request(kind: String, target: int, revision: int)
signal dismiss
signal refresh
const GOLD := Color("#ffdc95")
const MINT := Color("#90ecdb")
const RED := Color("#ffad98")
const SOFT := Color("#bdccda")
var partner: Label
var title: Label
var terms: Label
var detail: Label
var note: Label
var main: Button
var other: Button
var back: Button
var later: Button
var contact: Button
var switching := false
var candidate := -1
var last_rev := -1
var confirm_until := 0
var peer := ""
var target := -1
var last_press := -1000
var review := -1
var first_only := false
var count := 0


func _text(y: int, size_px: int, color: Color) -> Label:
	var label := Label.new()
	label.position = Vector2(0,y)
	label.size = Vector2(350,size_px+8)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_font_size_override("font_size",size_px)
	label.add_theme_color_override("font_color",color)
	add_child(label)
	return label


func _button(y: int, primary := false) -> Button:
	var btn := Button.new()
	btn.theme_type_variation = &"PrimaryButton" if primary else &"SecondaryButton"
	btn.position = Vector2(0,y)
	btn.size = Vector2(350,50)
	btn.add_theme_font_size_override("font_size",17)
	btn.pressed.connect(_pressed.bind(btn))
	add_child(btn)
	return btn


func _ready() -> void:
	position = Vector2(728,171)
	size = Vector2(350,500)
	partner = _text(0,17,MINT)
	title = _text(46,24,GOLD)
	terms = _text(97,18,Color.WHITE)
	detail = _text(143,16,SOFT)
	note = _text(220,16,MINT)
	main = _button(282,true)
	other = _button(350)
	contact = _button(389)
	contact.hide()
	back = _button(444)
	later = _button(444)
	later.position.x = 180
	later.size.x = 170
	_configure(back,"back","返回战场")
	hide()


func _configure(btn: Button, kind: String, text: String, enabled := true) -> void:
	btn.set_meta("kind",kind)
	btn.text = text
	btn.disabled = not enabled
	btn.visible = kind != ""


func _pressed(btn: Button) -> void:
	if btn.disabled or not visible:
		return
	var kind: String = btn.get_meta("kind")
	if kind=="switch_menu":
		switching = not switching
		confirm_until = 0
		refresh.emit()
		return
	if kind == "back":
		confirm_until = 0
		review = -1
		last_rev = -1
		dismiss.emit()
		return
	if kind in ["history","previous","toggle","return"]:
		match kind:
			"history":
				review = count-1
				first_only = false
			"previous":
				review = posmod(review-1,count)
			"toggle":
				first_only = not first_only
			"return":
				review = -1
				last_rev = -1
		refresh.emit()
		return
	var now := Time.get_ticks_msec()
	if now-last_press < 180:
		return
	last_press = now
	if kind == "betray" and now >= confirm_until:
		confirm_until = now+3000
		btn.text = "确认倒戈  ·  攻击"+peer
		return
	confirm_until = 0
	var id := candidate if kind in ["contact","switch_side"] else target
	if kind=="poach":
		id = int(btn.get_meta("inviter"))
	request.emit(kind,id,last_rev)


static func outcome(shot: Dictionary, salvo: Dictionary, board: Dictionary, brief := false) -> String:
	var loss := int(shot.get("loss",0))
	match shot.kind:
		"flying":
			return "终局未落弹" if board.finished else "飞行中"
		"land":
			return "夺%d格"%int(shot.cells) if brief else "夺地%d格 · 火力耗尽，未命中"%int(shot.cells)
		"expired":
			return "已消散"
		"wall":
			var wall := "%d号墙"%int(shot.subject)
			if brief:
				return "破墙" if shot.destroyed else "撞墙"
			return ("击破%s" if shot.destroyed else "被%s拦截")%wall+" · 墙损%d"%loss
		"turret":
			var victim: String = board.seats[int(shot.subject)].name
			var blocked: bool = shot.subject != salvo.target
			if loss == 0:
				return "未扣血" if brief else victim+"挡下 · 未扣血"
			if brief:
				if blocked:
					return "被拦截"
				return "击溃" if shot.destroyed else "扣血%d"%loss
			var verb := "击溃" if shot.destroyed else "命中"
			if blocked:
				return "被%s拦截 · 扣血%d"%[victim,loss]+(" · 击溃" if shot.destroyed else "")
			return verb+victim+" · 扣血%d"%loss
	return "战果未知"


static func _partner(salvo: Dictionary, me: int) -> int:
	var pair: Array = salvo.get("members",[0,2])
	return int(pair[1]) if int(pair[0])==me else int(pair[0])


static func summary(data: Dictionary, salvo: Dictionary, brief := false) -> String:
	var lines := PackedStringArray()
	var me := int(data.seat)
	for f in [me,_partner(salvo,me)]:
		if salvo.traitor >= 0 and int(salvo.traitor) != f:
			continue
		var who: String = "我方" if f == me else data.public.seats[f].name
		var text := "本轮未开火" if salvo.sample>=0 or data.public.get("finished",false) else "等待首弹"
		for shot in salvo.shots:
			if int(shot.side) == f:
				text = outcome(shot,salvo,data.public,brief)
				if shot.get("late",false):
					if brief:
						text = "迟发·"+text
					else:
						var hit := outcome(shot,salvo,data.public,true)
						if shot.kind=="wall":
							hit += " · 墙损%d"%shot.loss
						elif shot.kind=="turret" and shot.subject!=salvo.target:
							hit = "%s拦截 · 扣血%d"%[data.public.seats[int(shot.subject)].name,shot.loss]
						text = "迟发 %.1f秒 · "%(shot.delay/60.0)+hit
		lines.append(who+("" if brief else "  ·  ")+text)
	return ("  /  " if brief else "\n").join(lines)


static func contribution(who: String, row: Dictionary, sampled: bool) -> String:
	var line := "%s  ·  %d 发  ·  目标扣血 %d"%[who,row.rounds,row.hp]
	if row.kill:
		line += "  ·  击溃"
	elif row.air > 0:
		line += "  ·  在途 %d"%row.air
	var extra := "墙损%d"%row.wall
	if row.breaches > 0:
		extra += " 破%d"%row.breaches
	if row.other > 0:
		extra += " · 他塔扣%d"%row.other
	var land := "夺%d格 · 守住%d格"%[row.taken,row.held] if sampled else "地块待结算"
	return line+"\n"+extra+" · "+land


func _review(data: Dictionary, readonly: bool) -> void:
	var board: Dictionary = data.public
	var salvo: Dictionary = data.mail.salvos[review]
	var me := int(data.seat)
	var dest: String = board.seats[int(salvo.target)].name
	var ally := _partner(salvo,me)
	var ally_name: String = board.seats[ally].name
	partner.text = "与%s的战报"%ally_name
	var label := "倒戈攻" if salvo.traitor>=0 else "合击"
	if salvo.get("defector",-1)>=0:
		label = "换约攻"
	title.text = "%s%s  ·  第 %d / %d 轮"%[label,dest,review+1,count]
	var sampled: bool = salvo.sample>=0
	if first_only:
		terms.text = "首发战果"
		detail.text = summary(data,salvo)
		note.text = "每席首弹跟踪 10 秒，齐射只看前 3 秒。"
	else:
		if sampled:
			terms.text = "终局提前结算" if salvo.sample<salvo.until else "集火 10 秒  ·  地块按结束时统计"
		else:
			terms.text = "集火还剩 %d 秒  ·  含首发"%ceili((salvo.until-board.tick)/60.0)
		detail.text = contribution("我方",salvo.totals[str(me)],sampled) if salvo.totals.has(str(me)) else "我方  ·  原约取消，反击不计入本轮"
		note.text = contribution(ally_name,salvo.totals[str(ally)],sampled) if salvo.totals.has(str(ally)) else ally_name+"  ·  原约取消，反击不计入本轮"
	_configure(main,"toggle","查看整轮战报" if first_only else "只看首发")
	_configure(other,"previous" if count>1 else "","上一轮" if review>0 else "最近一轮")
	back.size.x = 350 if readonly else 170
	_configure(back,"back","返回结算" if board.finished else "返回战场")
	_configure(later,"" if readonly else "return","返回密约")


func _prices(data: Dictionary, valid: bool, online: bool) -> void:
	# The host can change the available targets without changing the contract revision.
	# Use only its current lists and public names. Do not infer why an ID is absent.
	var mail: Dictionary = data.mail
	var seats: Array = data.public.seats
	var share := PackedInt32Array(mail.actions.get("offer",[]))
	var sponsor := PackedInt32Array(mail.actions.get("sponsor",[]))
	var alive: bool = seats[int(mail.get("peer",2-int(data.seat)))].alive
	var ready: bool = online and alive and valid and mail.balance>=2
	_configure(main,"offer","提议平摊  ·  各付 2 储备",ready and target in share)
	_configure(other,"sponsor","我来出资  ·  付 4 储备",ready and target in sponsor)
	note.text = "每方每局最多投入 8 储备。"
	if not alive:
		note.text = "对方已出局，无法再签约。"
	elif not online:
		note.text = "对方离线，等对方回来再谈。"
	elif mail.balance<2:
		note.text = "额度不足，可以等对方出资。"
	elif share.is_empty() and sponsor.is_empty():
		note.text = "暂无可合击的目标，请稍后再试。"
	elif valid and main.disabled and other.disabled:
		terms.text = "暂不能合击这座炮塔"
		var names := PackedStringArray()
		for id in 7:
			if id in share or id in sponsor:
				names.append(seats[id].name)
		note.text = "在地图上改选" + "、".join(names)
	elif valid and mail.balance<4:
		note.text = "额度不足 4，只能提议平摊。"


func _invite_time(data: Dictionary) -> String:
	var left := ceili((data.mail.invite_until-data.public.tick)/60.0)
	return "邀请玩家还剩 %d 秒"%left if left>0 else "玩家邀请已截止"


func _reply_time(seconds: int) -> String:
	if seconds<=5:
		title.add_theme_color_override("font_color",RED)
	return "剩 %d 秒答复"%seconds


func update(data: Dictionary, selected: int) -> void:
	var mail: Dictionary = data.mail
	var board: Dictionary = data.public
	var me := int(data.seat)
	var rev := int(mail.rev)
	count = mail.salvos.size()
	var readonly: bool = board.finished or not board.seats[me].alive
	if rev != last_rev:
		switching = false
		if mail.phase not in ["idle","result"]:
			review = -1
		last_rev = rev
		confirm_until = 0
		back.size.x = 350
		_configure(later,"","")
		_configure(main,"","")
		_configure(other,"","")
	var phase: String = mail.phase
	var actions: Dictionary = mail.actions
	var seconds := maxi(0,ceili((mail.until-board.tick)/60.0))
	var ally := int(mail.get("peer",2-me))
	peer = board.seats[ally].name
	candidate = selected
	contact.hide()
	main.position.y = 282
	other.position.y = 350
	target = selected if phase == "idle" else int(mail.foe)
	var valid: bool = target in range(7) and target!=me and target!=ally and board.seats[target].alive
	var name_text := str(board.seats[target].name) if target in range(7) else ""
	var online: bool = ally not in [0,2] or data.online.size()==2
	var price := "各付 2 储备" if mail.payer<0 else ("我付 4 储备" if int(mail.payer)==me else peer+"付 4 储备")
	title.add_theme_color_override("font_color",GOLD)
	partner.text = "与%s密谈  ·  额度 %d/8  ·  背约 %d 次"%[peer,int(mail.balance),int(mail.get("broken",0))]
	note.add_theme_color_override("font_color",MINT)
	if readonly and count>0 and review<0:
		review = count-1
		first_only = false
	if review>=0 and review<count:
		_review(data,readonly)
		return
	match phase:
		"idle":
			title.text = "合击  ·  "+name_text if valid else "一起攻打哪座炮塔？"
			terms.text = "点地图上的第三方炮塔选目标"
			detail.text = "谈妥后双方各得 2 火力，同时集火。\n齐射只看开火时间，夺地也会消耗火力。"
			if not mail.salvos.is_empty():
				var last: Dictionary = mail.salvos.back()
				detail.text = "上次攻%s  ·  首发战果\n"%board.seats[int(last.target)].name+summary(data,last)
			_prices(data,valid,online)
			if actions.has("contact"):
				main.position.y = 275
				other.position.y = 332
				var change := selected in PackedInt32Array(actions.contact)
				_configure(contact,"contact","改与%s密谈"%name_text if change else "点另一座炮塔可换搭档",change)
				if mail.notice!="":
					note.text = mail.notice
		"pending":
			var mine: bool = int(mail.sender)==me
			title.text = "合击%s  ·  "%name_text+("等答复 %d 秒"%seconds if mine else _reply_time(seconds))
			terms.text = price+"，双方各得 2 火力"
			detail.text = "签约后等待双方冷却，按时扣款集火。\n开火前，双方都能自费倒戈。"
			note.text = "等%s答复…"%peer if mine else peer+"在等你答复"
			if not mine and int(mail.payer)==me:
				note.text = peer+"要你全额出资，接不接？"
				if ally not in [0,2] and mail.get("broken",0)>0:
					note.text = "你曾背约，%s要求你全付。"%peer
			if not online:
				note.text = "对方掉线，暂时无法签约"
			elif not mine and not actions.has("accept"):
				var due := 2 if mail.payer<0 else (4 if int(mail.payer)==me else 0)
				note.text = "额度不足" if mail.balance<due else "暂时无法签约"
				note.text += "，可以还价。" if actions.has("counter") else "，可以拒绝。"
			if mine:
				_configure(other,"withdraw","撤回提案")
			else:
				_configure(main,"accept","签约  ·  "+price,online and actions.has("accept"))
				_configure(other,"counter","还价  ·  请对方付 4 储备",online and actions.has("counter"))
				if not actions.has("counter"):
					_configure(other,"","")
				back.size.x = 170
				_configure(back,"decline","拒绝提案")
				_configure(later,"back","稍后再谈")
				return
		"invited","sealed":
			var sealed: bool = phase=="sealed"
			title.text = "密签成功  ·  %d 秒后执行"%seconds if sealed else "换约  ·  "+_reply_time(seconds)
			terms.text = "与%s合击%s"%[peer,name_text]
			detail.text = "%s想背弃与%s的原约。\n你付 2 点，对方付 3 点。执行时扣款。"%[peer,name_text]
			note.text = "到期未签，原约照常。"
			if sealed:
				note.text = "双方已确认。离线仍尝试执行。"
			elif not online:
				note.text = "对方离线，暂时无法签约。"
			elif not actions.has("join_switch"):
				note.text = "额度不足，无法签约。" if mail.balance<2 else "暂时无法签约。"
			_configure(main,"" if sealed else "join_switch","同意换约  ·  我付 2 储备",online and actions.has("join_switch"))
			_configure(other,"" if sealed else "pass_switch","拒绝换约",actions.has("pass_switch"))
		"armed":
			title.text = "合击%s  ·  %d 秒后执行"%[name_text,seconds]
			terms.text = price+"，双方各得 2 火力"
			detail.text = "已锁定合击。掉线仍按时执行。\n若临阵倒戈，你将自付 2 储备，转火对方。"
			note.text = "约定尚未兑现，小心对方变卦。"
			note.add_theme_color_override("font_color",RED)
			if mail.has("waiting"):
				title.text = "等待%s答复  ·  %d 秒"%[board.seats[int(mail.waiting)].name,seconds]
				terms.text = "提议反攻%s  ·  我付 3 储备"%peer
				detail.text = "对方确认后换约。执行时才扣款。\n未获确认，原约继续。"
				note.text = "原盟友暂不知情。"
				_configure(main,"back","回战场等待")
				_configure(other,"","")
				_configure(back,"","")
				return
			if mail.has("replacement"):
				title.text = "已密签%s  ·  %d 秒"%[board.seats[int(mail.replacement)].name,seconds]
				terms.text = "届时反攻%s  ·  我付 %d 储备"%[peer,mail.fee]
				detail.text = "原盟友暂不知情，执行时才扣款。\n新约未能执行时，尝试履行原约。"
				note.text = "换约含 1 点违约金，执行后失信。"
				_configure(main,"back","回战场等待")
				_configure(other,"","")
				_configure(back,"","")
				return
			var invited: bool = actions.has("poach")
			var can_switch: bool = invited or not actions.get("switch_side",[]).is_empty()
			# Do not move a betrayal button under the cursor when the invitation window closes.
			if switching:
				_switch(data,selected,seconds)
				return
			if mail.has("invite_until"):
				detail.text = _invite_time(data)+"，开火时间不变。\n临阵倒戈会自付 2 点，立即反攻。"
			if mail.get("notice","")!="":
				note.text = mail.notice
			elif invited:
				note.text = "%s愿出 4 储备，邀你反攻%s。"%[board.seats[int(actions.poach[0])].name,peer]
			_configure(main,"switch_menu","查看挖角密信" if invited else "秘密换约  ·  邀请新盟友",can_switch)
			var danger := "确认倒戈  ·  攻击"+peer if Time.get_ticks_msec()<confirm_until else "临阵倒戈  ·  自付 2 储备"
			if not actions.has("betray"):
				danger = "额度不足，无法倒戈" if mail.balance<2 else "集火冷却中，暂不能倒戈"
				if mail.get("cooling",false):
					danger = "背约冷却中"
			_configure(other,"betray",danger,actions.has("betray"))
			_configure(back,"back","回战场等齐射")
			return
		"firing","result":
			var betrayed: bool = int(mail.traitor)>=0
			title.text = "炮手就位…" if phase=="firing" else mail.report
			if betrayed:
				title.add_theme_color_override("font_color",RED)
				title.text = "你突然转火了！" if int(mail.traitor)==me else peer+"背叛了你！"
			terms.text = "已付 %d 储备  ·  剩余额度 %d"%[int(mail.spent),int(mail.balance)]
			detail.text = "等炮弹出膛…"
			if betrayed:
				detail.text = "原约取消。倒戈方自费，另一方保留储备。"
				if mail.report=="盟友换约":
					detail.text = "对方另签密约，转火我方。\n原约取消，你的储备已保留。"
				if int(mail.traitor)!=me:
					var ready: bool = ally in data.options.focus
					_configure(main,"retaliate","立刻反击  ·  "+peer if ready else "集火冷却中",ready)
			elif phase == "result" and not mail.get("released",false):
				detail.text = "本次提案已结束。"
			if mail.get("defector",-1)>=0:
				title.text = ("双方换约  ·  攻" if mail.mutual else "换约成功  ·  攻")+name_text
				detail.text = "与%s反攻原盟友。"%peer
			if mail.get("released",mail.fired>0) and count>0:
				var salvo: Dictionary = mail.salvos.back()
				detail.text = "攻%s  ·  首发战果\n"%board.seats[int(salvo.target)].name+summary(data,salvo)
			note.text = "%d 秒后可以再次提议。"%seconds if phase=="result" else "等炮弹真正出膛…"
			if mail.get("fallback",false):
				note.text = "换约未成，按原约结算。"
	_configure(back,"back","返回战场")
	if phase in ["idle","result"] and count>0 and mail.salvos.back().has("totals") and not mail.salvos.back().get("unknown",false):
		back.size.x = 170
		_configure(later,"history","整轮战报")


func _switch(data: Dictionary, selected: int, seconds: int) -> void:
	var actions: Dictionary = data.mail.actions
	var seats: Array = data.public.seats
	title.text = "反攻%s  ·  %d 秒后执行"%[peer,seconds]
	terms.text = "点地图选新盟友，签妥后不能撤销"
	detail.text = "原约照常倒计时。换约成功才扣款。\n失信后 30 秒不能再背约。"
	note.text = "报价含 1 点违约金。被拒仍守原约。"
	if data.mail.has("invite_until"):
		note.text = _invite_time(data)+"  ·  含 1 点违约金"
	if actions.has("poach"):
		var inviter := int(actions.poach[0])
		_configure(main,"poach","接受%s挖角  ·  我付 1，对方付 4"%seats[inviter].name)
		main.set_meta("inviter",inviter)
	else:
		_configure(main,"","")
	var ok := selected in PackedInt32Array(actions.get("switch_side",[]))
	var label := "请%s签约  ·  我付 3，对方付 2"%seats[selected].name if ok else "请点选第三方炮塔"
	if ok and selected in [0,2] and data.online.size()!=2:
		ok = false
		label = "另一位玩家离线，暂不能邀请"
	if selected in [0,2] and data.mail.has("invite_until") and data.public.tick>=data.mail.invite_until:
		ok = false
		label = "邀请已截止，可改邀电脑" if not actions.switch_side.is_empty() else "邀请玩家已截止"
	if not actions.has("switch_side"):
		label = "主动换约需要 3 点额度"
	_configure(other,"switch_side",label,ok)
	_configure(back,"switch_menu","返回原约")
