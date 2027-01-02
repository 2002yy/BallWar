extends RefCounted

const PATH := "user://court_expedition.cfg"
const SEEDS := [731,1471,2693]
enum Supply { NONE, FORTIFY, STORES }
var record := ""
var supply := Supply.NONE
var saved := true


func finished() -> bool:
	return record.count("W") == 2 or record.count("L") == 2


func score() -> String:
	return "%d 胜   %d 负" % [record.count("W"),record.count("L")]


func settle(won: bool) -> void:
	if finished():
		return
	record += "W" if won else "L"
	supply = Supply.NONE


func choose(value: int) -> bool:
	if finished() or record.is_empty() or supply != Supply.NONE or value not in [Supply.FORTIFY,Supply.STORES]:
		return false
	supply = value
	return true


func save() -> bool:
	var file := ConfigFile.new()
	file.set_value("series","record",record)
	file.set_value("series","supply",supply)
	var temp := PATH + ".%d.tmp" % OS.get_process_id()
	saved = file.save(temp)==OK and DirAccess.rename_absolute(temp,PATH)==OK
	return saved


func restore() -> void:
	var file := ConfigFile.new()
	if file.load(PATH) != OK:
		return
	var marks = file.get_value("series","record")
	var value = file.get_value("series","supply")
	if marks in ["W","L","WL","LW"] and value is int and value in Supply.values():
		record = marks
		supply = value
