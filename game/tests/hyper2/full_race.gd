extends SceneTree
const K = preload("res://experimental/hyper2/kernel.gd")
const S = preload("res://experimental/hyper/scenario.gd")
func _initialize() -> void: call_deferred("run")
func run() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	var code: String = args[0] if args.size() > 0 else "ITA"
	var weather: String = args[1] if args.size() > 1 else "Seco"
	var race_seed:int=2026
	for arg in args:
		if arg.begins_with("seed="):race_seed=int(arg.trim_prefix("seed="))
	var k = K.new()
	var scenario: Dictionary = S.create(code, "Seco" if weather=="Variável" else weather, race_seed)
	if weather=="Variável":scenario.hyper_weather=[{"tick":600,"water":2200},{"tick":1800,"water":4400},{"tick":4500,"water":2600},{"tick":7000,"water":500},{"tick":12000,"water":4600},{"tick":15000,"water":2500},{"tick":19000,"water":0}]
	if "hyper22" in args: scenario.hyper22_physics=true
	if "hyper23" in args: scenario.hyper23_physics=true
	if "hyper30" in args: scenario.hyper30_physics=true
	if "hyper301" in args: scenario.hyper301_physics=true
	if "hyper302" in args: scenario.hyper302_physics=true
	if "hyper303" in args: scenario.hyper303_physics=true
	if "hyper304" in args: scenario.hyper304_physics=true
	if "hyper305" in args: scenario.hyper305_physics=true
	if "hyper306" in args: scenario.hyper306_physics=true
	if "hyper3061" in args: scenario.hyper3061_physics=true
	if "hyper3062" in args: scenario.hyper3062_physics=true
	if "hyper3063" in args: scenario.hyper3063_physics=true
	if "hyper3064" in args: scenario.hyper3064_physics=true
	if "hyper3065" in args or "hyper3065shadow" in args: scenario.hyper3065_physics=true
	if "hyper3065shadow" in args:scenario.hyper3065_shadow=true
	if "hyper3065route" in args:scenario.hyper3065_physics=true;scenario.hyper3065_pit_network=true
	if not k.initialize(scenario): quit(1); return
	if "wet_audit" in args:k.wet_racecraft_audit={"enabled":true}
	if "contact_forensics" in args:k.contact_forensics={"enabled":true}
	var begin: int = Time.get_ticks_msec()
	var resume_checked: bool = false
	var last_report: int = 0
	while not bool(k.state.finished) and int(k.state.tick) < 100000:
		k.step_ticks(500)
		if int(k.state.tick) - last_report >= 5000:
			last_report = int(k.state.tick)
			var rows: Array = k.classification()
			print("PROGRESS ", code," ",k.state.tick," leader laps=", rows[0].laps, " fuel=",k.state.cars[0].dynamics.fuel_g)
		if not resume_checked and int(k.state.tick) >= 2500:
			var copy = K.new()
			if not copy.restore(k.checkpoint()): printerr("restore failed"); quit(1); return
			k.step_ticks(50); copy.step_ticks(50)
			if k.sporting_hash() != copy.sporting_hash(): printerr("replay failed"); quit(1); return
			resume_checked = true
	var retired: int = 0
	var stops: int = 0
	var complete: int = 0
	for row in k.classification():
		if row.retired: retired += 1
		if row.finished and not row.retired and row.laps == k.state.race_laps: complete += 1
		stops += int(row.stops)
	var ok: bool = bool(k.state.finished) and complete > 0 and complete + retired == 24 and resume_checked and stops > 0
	print("HYPER_FULL ", JSON.stringify({"status":"PASS" if ok else "FAIL","track":code,"weather":weather,"seed":race_seed,"ticks":k.state.tick,"clock_s":float(k.state.clock_ms)/1000.0,"elapsed_ms":Time.get_ticks_msec()-begin,"complete":complete,"retired":retired,"stops":stops,"passes":k.state.racecraft_passes,"attempts":k.state.racecraft_attempts,"hash":k.sporting_hash(),"checkpoint_parity":resume_checked,"winner":k.classification()[0].name}))
	if k.state.has("wet_attack_reasons"):print("WET_ATTACK_REASONS ",JSON.stringify(k.state.wet_attack_reasons))
	if k.state.has("race_control_306"):print("RACE_CONTROL_SUMMARY ",JSON.stringify(k.state.race_control_306))
	var reason_counts:Dictionary={}
	for event in k.state.events:
		if event.type=="hyper_strategy_order":
			var reason:String=str(event.get("reason","unknown"))
			reason_counts[reason]=int(reason_counts.get(reason,0))+1
	print("PIT_REASON_COUNTS ",JSON.stringify(reason_counts))
	if int(k.state.hyper_evolution_revision)==15:
		var follow_attacks:int=0
		for event in k.state.events:
			if event.type=="racecraft_phase" and event.get("reason","")=="wet_follow_clear_corridor":follow_attacks+=1
		print("WET_FOLLOW_RETAINED_EVENTS ",follow_attacks)
	if int(k.state.hyper_evolution_revision)>=13:
		var samples:int=0;var warnings:int=0
		for car in k.state.cars:
			samples+=int(car.sector_control_3062.samples);warnings+=int(car.sector_control_3062.warnings)
		print("SECTOR_CONTROL_SUMMARY ",JSON.stringify({"samples":samples,"warnings":warnings}))
	if "wet_audit" in args:
		var audit:Dictionary=k.wet_racecraft_audit
		var consistent:bool=int(audit.get("attempts",0))==int(k.state.racecraft_attempts) and int(audit.get("passes",0))==int(k.state.racecraft_passes)
		var errors:int=0;var audited_errors:int=0
		for car in k.state.cars:errors+=int(car.evolution.error_count)
		for key in audit:
			if str(key).begins_with("driver_errors:"):audited_errors+=int(audit[key])
		consistent=consistent and errors==audited_errors
		print("WET_CAUSAL_AUDIT ",JSON.stringify({"status":"PASS" if consistent else "FAIL","counts":audit,"seed":race_seed,"weather":weather}))
		ok=ok and consistent
	if int(k.state.hyper_evolution_revision)==16:
		var contact:Dictionary=k.state.contact_3065
		var valid:bool=K.Contact3065.valid(contact,k.state.cars,int(k.state.tick))
		var kinds:Dictionary={};var max_relative:int=0
		for row in contact.history:
			kinds[row.kind]=int(kinds.get(row.kind,0))+1
			max_relative=maxi(max_relative,int(row.relative_long_mm_s))
		print("CONTACT_AUDIT "+JSON.stringify({"prevention":contact.prevention,"evidence":contact.evidence,"crossing_samples":contact.crossing_samples,"cap_samples":contact.cap_samples,"brake_demands":contact.brake_demands,"retained_kinds":kinds,"retained_max_long_mm_s":max_relative,"status":"PASS" if valid else "FAIL","total":contact.total,"evicted":contact.evicted,"retained":contact.history.size(),"active":contact.active.size(),"skipped_motion":contact.skipped_motion,"projected_hash":k.contact_projected_hash()}))
		ok=ok and valid
		if "contact_forensics" in args:
			var audit:Dictionary=k.contact_forensics
			var rows:Array=audit.get("rows",[])
			var counts:Dictionary={}
			var consistent:bool=int(audit.get("count",0))==int(contact.crossing_samples) and rows.size()==int(contact.crossing_samples) and int(audit.get("dropped",0))==0
			for row in rows:
				consistent=consistent and row.has_all(["a_settled","b_settled"]) and not row.a_plan.is_empty() and not row.b_plan.is_empty()
				for tag in row.tags:counts[tag]=int(counts.get(tag,0))+1
				print("CONTACT_CROSSING_DETAIL "+JSON.stringify(row))
			print("CONTACT_FORENSICS "+JSON.stringify({"status":"PASS" if consistent else "FAIL","count":rows.size(),"tags":counts,"track":code,"weather":weather,"seed":race_seed,"hash":k.sporting_hash()}))
			ok=ok and consistent
	if k.state.has("pit_network_3065"):
		var p:Dictionary=k.state.pit_network_3065
		var pv:bool=K.PitRoute3065.valid(p,k.state.track_profile,int(k.state.lap_length_mm),str(k.state.track_code),k.state.cars,int(k.state.tick))
		var stats:Dictionary=p.duplicate();stats.erase("net");stats["status"]="PASS" if pv else "FAIL"
		stats["pit_length_mm"]=p.net.pit.length_mm;stats["entry_track_mm"]=p.net.track_entry_mm;stats["exit_track_mm"]=p.net.track_exit_mm
		var actors:Array=[]
		for car in k.state.cars:
			if car.has(K.PitRoute3065.ACTOR):
				var actor:Dictionary=car[K.PitRoute3065.ACTOR].duplicate(true)
				actor["id"]=int(car.id);actor["team"]=str(car.team);actor["pit_stage"]=str(car.pit_stage)
				actors.append(actor)
		print("PIT_NETWORK_ACTIVE "+JSON.stringify(actors))
		print("PIT_NETWORK_AUDIT "+JSON.stringify(stats))
		ok=ok and pv
	quit(0 if ok else 1)
