extends RefCounted
## Rev16 candidate A: swept overlap of synthetic track-coordinate rectangles.
## Evidence only: no impulse, damage, blame, retirement or position correction.
const KEY:="contact_3065"
const LENGTH_MM:=5000
const WIDTH_MM:=1800
const MAX_STEP_MM:=22000
const SEARCH_MM:=LENGTH_MM+MAX_STEP_MM
const MAX_HISTORY:=256
const FRACTION:=1000000
static func initial()->Dictionary:
	return {"total":0,"evicted":0,"active":{},"history":[],"skipped_motion":0}

static func snapshot(roster:Array)->Dictionary:
	var rows:Dictionary={}
	for car in roster:
		if bool(car.finished) or str(car.pit_stage)!="TRACK" or int(car.progress_units)<=0:continue
		rows[int(car.id)]=[int(car.dynamics.distance_mm),int(car.mega_30.lateral_mm)]
	return rows

static func pair_key(a:int,b:int)->String:
	return "%d:%d"%[mini(a,b),maxi(a,b)]

static func axis_interval(start:int,delta:int,limit:int)->Array:
	# Inclusive bounds on normalized tick time; inward rounding avoids expanding contact.
	if delta==0:return [0,FRACTION] if absi(start)<=limit else []
	var t1:float=float(-limit-start)*FRACTION/float(delta)
	var t2:float=float(limit-start)*FRACTION/float(delta)
	var lo:int=maxi(0,ceili(minf(t1,t2)));var hi:int=mini(FRACTION,floori(maxf(t1,t2)))
	return [lo,hi] if lo<=hi else []

static func sweep(a0:Array,a1:Array,b0:Array,b1:Array,lap:int)->Dictionary:
	var longitudinal:int=posmod(int(b0[0])-int(a0[0])+lap/2,lap)-lap/2
	var dx:int=(int(b1[0])-int(b0[0]))-(int(a1[0])-int(a0[0]))
	var lateral:int=int(b0[1])-int(a0[1])
	var dy:int=(int(b1[1])-int(b0[1]))-(int(a1[1])-int(a0[1]))
	var ix:Array=axis_interval(longitudinal,dx,LENGTH_MM)
	var iy:Array=axis_interval(lateral,dy,WIDTH_MM)
	if ix.is_empty() or iy.is_empty():return {}
	var enter:int=maxi(int(ix[0]),int(iy[0]));var leave:int=mini(int(ix[1]),int(iy[1]))
	if enter>leave:return {}
	return {"enter_ppm":enter,"exit_ppm":leave,"kind":"INITIAL_OVERLAP" if enter==0 else ("LONGITUDINAL" if int(ix[0])>int(iy[0]) else ("LATERAL" if int(iy[0])>int(ix[0]) else "COMBINED")),"relative_long_mm_s":absi(dx)*5,"relative_lat_mm_s":absi(dy)*5,"end_overlap":leave==FRACTION}

static func observe(x:Dictionary,before:Dictionary,after:Dictionary,lap:int,tick:int)->void:
	var rows:Array=[]
	for id in before:
		if not after.has(id):continue
		var movement:int=int(after[id][0])-int(before[id][0])
		if movement<0 or movement>MAX_STEP_MM or absi(int(after[id][1])-int(before[id][1]))>280:
			x.skipped_motion=int(x.skipped_motion)+1;continue
		rows.append([posmod(int(before[id][0]),lap),int(id)])
	rows.sort_custom(func(a:Array,b:Array)->bool:return int(a[1])<int(b[1]) if a[0]==b[0] else int(a[0])<int(b[0]))
	var pairs:Dictionary={}
	for i in range(rows.size()):
		for offset in range(1,rows.size()):
			var j:int=(i+offset)%rows.size()
			var gap:int=int(rows[j][0])-int(rows[i][0])
			if j<=i:gap+=lap
			if gap>SEARCH_MM:break
			var a:int=mini(int(rows[i][1]),int(rows[j][1]));var b:int=maxi(int(rows[i][1]),int(rows[j][1]))
			pairs[pair_key(a,b)]=[a,b]
	var keys:Array=pairs.keys();keys.sort()
	var active:Dictionary={}
	for key in keys:
		var pair:Array=pairs[key];var a:int=int(pair[0]);var b:int=int(pair[1])
		var hit:Dictionary=sweep(before[a],after[a],before[b],after[b],lap)
		if hit.is_empty():continue
		if bool(hit.end_overlap):active[key]=pair
		if x.active.has(key) and int(hit.enter_ppm)==0:continue
		x.total=int(x.total)+1
		hit["id"]=int(x.total);hit["tick"]=tick;hit["a"]=a;hit["b"]=b
		x.history.append(hit)
		if x.history.size()>MAX_HISTORY:x.history.pop_front();x.evicted=int(x.evicted)+1
	x.active=active

static func valid(x:Variant,roster:Array,tick:int)->bool:
	if not x is Dictionary or not x.has_all(initial().keys()):return false
	for key in ["total","evicted","skipped_motion"]:
		if typeof(x[key])!=TYPE_INT or int(x[key])<0:return false
	if not x.history is Array or not x.active is Dictionary or x.history.size()>MAX_HISTORY or x.active.size()>435:return false
	if int(x.total)!=int(x.evicted)+x.history.size() or int(x.total)>tick*435 or int(x.skipped_motion)>tick*30:return false
	var ids:Dictionary={}
	for car in roster:
		if not car is Dictionary or typeof(car.get("id"))!=TYPE_INT:return false
		ids[int(car.id)]=true
	for key in x.active:
		var p:Variant=x.active[key]
		if not p is Array or p.size()!=2 or typeof(p[0])!=TYPE_INT or typeof(p[1])!=TYPE_INT:return false
		if not ids.has(p[0]) or not ids.has(p[1]) or p[0]>=p[1] or key!=pair_key(p[0],p[1]):return false
	var previous_tick:int=0
	for i in range(x.history.size()):
		var row:Variant=x.history[i]
		if not row is Dictionary:return false
		for key in ["id","tick","a","b","enter_ppm","exit_ppm","relative_long_mm_s","relative_lat_mm_s"]:
			if typeof(row.get(key))!=TYPE_INT:return false
		if int(row.id)!=int(x.evicted)+i+1 or int(row.tick)<1 or int(row.tick)<previous_tick or int(row.tick)>tick:return false
		previous_tick=int(row.tick)
		if not ids.has(row.a) or not ids.has(row.b) or int(row.a)>=int(row.b):return false
		if int(row.enter_ppm)<0 or int(row.exit_ppm)<int(row.enter_ppm) or int(row.exit_ppm)>FRACTION:return false
		if typeof(row.get("end_overlap"))!=TYPE_BOOL or bool(row.end_overlap)!=(int(row.exit_ppm)==FRACTION):return false
		if row.get("kind") not in ["INITIAL_OVERLAP","LONGITUDINAL","LATERAL","COMBINED"] or (row.kind=="INITIAL_OVERLAP")!=(int(row.enter_ppm)==0):return false
		if int(row.relative_long_mm_s)<0 or int(row.relative_long_mm_s)>MAX_STEP_MM*5 or int(row.relative_lat_mm_s)<0 or int(row.relative_lat_mm_s)>2800:return false
	return true
