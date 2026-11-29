extends SceneTree
const Q=preload("res://experimental/hyper2/contact_multibody_quantized_30651.gd")
const B=preload("res://experimental/hyper2/contact_restitution_30651.gd")
var checks:int=0
var failures:Array[String]=[]
func ck(ok:bool,label:String)->void:
	checks+=1
	if not ok:failures.append(label);printerr("FAIL ",label)
func _initialize()->void:call_deferred("run")
func actor(id:int,m:int,x:int,v:int,a:int=0)->Dictionary:
	return {"id":id,"mass_kg":m,"position_mm":x,"speed_mm_s":v,"free_accel_mm_s2":a}
func speed(a:Dictionary)->float:
	return float(a.speed_numerator)/int(a.speed_denominator)/1000.0
func valid(r:Dictionary,input:Array)->bool:
	if r.get("status") not in ["CONTACT","NO_CONTACT"]:return false
	if r.schema!=1 or r.actors.size()!=input.size() or r.max_speed_error_um_s>1.001 or r.max_position_error_um>0.50001 or absf(r.quantization_energy_error_j)>r.quantization_energy_bound_j+0.000000001:return false
	var before:Dictionary={};var after:Dictionary={}
	for a in input:before[a.id]=a
	var prev:Dictionary={}
	for a in r.actors:
		if not before.has(a.id) or after.has(a.id):return false
		if a.mass_kg!=before[a.id].mass_kg or a.speed_denominator<=0 or a.speed_numerator<0 or speed(a)>106000.0 or a.travel_um<0:return false
		if a.position_um!=(int(before[a.id].position_mm)-int(r.origin_mm))*1000+int(a.travel_um):return false
		if not prev.is_empty():
			var gap:int=int(a.position_um)-int(prev.position_um)
			if gap<5000000:return false
			if gap==5000000 and int(prev.speed_numerator)*int(a.speed_denominator)>int(a.speed_numerator)*int(prev.speed_denominator):return false
		prev=a;after[a.id]=a
	var covered:Dictionary={}
	for group in r.components:
		var mass:int=0;var target:int=0;var actual:int=0
		for id in group.ids:
			if not after.has(id) or covered.has(id):return false
			covered[id]=true
			var a:Dictionary=after[id];var old:Dictionary=before[id]
			if a.component!=group.component or a.speed_denominator!=group.denominator:return false
			mass+=int(a.mass_kg)
			target+=int(a.mass_kg)*(int(old.speed_mm_s)*1000+int(old.free_accel_mm_s2)*200)
			actual+=int(a.mass_kg)*int(a.speed_numerator)
		if mass!=group.mass_kg or mass!=group.denominator or actual!=target*mass or actual!=group.actual_momentum_numerator or target!=group.target_kg_um_s:return false
	return covered.size()==input.size()
func run()->void:
	var pair:Array=[actor(7,641,0,50000),actor(2,787,9000,10000)]
	var initial:Array=pair.duplicate(true)
	var r:Dictionary=Q.step(pair,0)
	ck(valid(r,pair) and r.components.size()==1,"unequal mass compression conserves exact rational momentum")
	ck(r.actors[0].speed_numerator==r.actors[1].speed_numerator and r.actors[0].speed_denominator==1428,"common rational velocity without artificial separation")
	ck(r.components[0].correction_numerator!=0,"nontrivial rational correction retained")
	ck(pair==initial,"input immutable")
	pair.reverse()
	ck(Q.step(pair,0)==r,"roster reversal deterministic")
	var shifted:Array=initial.duplicate(true)
	for a in shifted:a.position_mm+=900000000
	var shifted_result:Dictionary=Q.step(shifted,0)
	ck(valid(shifted_result,shifted) and shifted_result.actors==r.actors and shifted_result.components==r.components,"translation invariant local coordinates")
	var independent:Array=initial.duplicate(true);independent.append(actor(99,700,500000,23000,1234))
	var sep:Dictionary=Q.step(independent,0)
	ck(valid(sep,independent) and sep.components.size()==2 and sep.actors[0]==r.actors[0] and sep.actors[1]==r.actors[1],"distant car cannot absorb collision rounding")
	ck(sep.actors[2].speed_numerator==700*(23000000+1234*200),"unrelated free velocity represented exactly")
	var force_input:Array=[actor(1,641,0,20000,4000),actor(2,787,5000,20000,-2000)]
	var forced:Dictionary=Q.step(force_input,0)
	ck(valid(forced,force_input) and forced.components.size()==1 and forced.event_count==0,"sustained force couples momentum without impact")
	var split_input:Array=[actor(1,700,0,20000,0),actor(2,700,5000,20000,4000)]
	var split:Dictionary=Q.step(split_input,0)
	ck(valid(split,split_input) and split.status=="NO_CONTACT" and split.components.size()==2,"separating contact remains independent")
	var bounce:Array=[actor(1,700,0,21000,10000),actor(2,700,5000,20000,-10000)]
	ck(Q.step(bounce,1000).event_count==3 and valid(Q.step(bounce,1000),bounce),"repeated resolved events canonicalized")
	ck(Q.step(bounce,250).status=="UNRESOLVED_REBOUND_SCALE","collapse rejection preserved")
	ck(Q.step([actor(1,700,0,30000),actor(2,700,4999,20000)],0).status=="INITIAL_PENETRATION","invalid geometry not repaired")
	ck(Q.step([actor(1,500,0,70000),actor(2,1000,5000,0)],1000).status=="UNSUPPORTED_RESPONSE","unsupported speed not clipped")
	var full:Array=[]
	for i in range(24):full.append(actor(i,641+7*i,5000*i,96000-4000*i))
	var stress:Dictionary=Q.step(full,0)
	ck(valid(stress,full) and stress.components.size()==1 and stress.components[0].ids.size()==24,"24-car exact component momentum")
	var hidden_input:Array=[actor(1,641,0,24000,-20000),actor(2,787,5100,20000,20000)]
	var hidden:Dictionary=Q.step(hidden_input,250)
	ck(valid(hidden,hidden_input) and hidden.event_count==1,"non-grid event time and continuous forces")
	var cases:int=0;var passed:int=0;var max_speed_error:float=0.0;var max_pos_error:float=0.0;var max_energy_error:float=0.0
	for m1 in [641,700,787]:
		for m2 in [641,700,787]:
			for m3 in [641,700,787]:
				for ms in [50,100,150,200]:
					for e in [0,100,500,1000]:
						var d:int=5000+20000*ms/1000
						var trial:Array=[actor(1,m1,0,50000),actor(2,m2,d,30000),actor(3,m3,2*d,10000)]
						var q:Dictionary=Q.step(trial,e)
						cases+=1
						if valid(q,trial):
							passed+=1
							max_speed_error=maxf(max_speed_error,q.max_speed_error_um_s)
							max_pos_error=maxf(max_pos_error,q.max_position_error_um)
							max_energy_error=maxf(max_energy_error,absf(q.quantization_energy_error_j))
					for base in [-4000,0,4000]:
						var d:int=5000+10000*ms/1000+2000*ms*ms/1000000
						var trial:Array=[actor(1,m1,0,40000,base+4000),actor(2,m2,d,30000,base),actor(3,m3,2*d,20000,base-4000)]
						var q:Dictionary=Q.step(trial,0)
						cases+=1
						if valid(q,trial):
							passed+=1
							max_speed_error=maxf(max_speed_error,q.max_speed_error_um_s)
							max_pos_error=maxf(max_pos_error,q.max_position_error_um)
							max_energy_error=maxf(max_energy_error,absf(q.quantization_energy_error_j))
	ck(cases==756 and passed==cases,"756 canonical contact cases")
	print("HYPER30651_MULTI_QUANTIZED "+JSON.stringify({"status":"PASS" if failures.is_empty() else "FAIL","checks":checks,"failures":failures,"parameter_cases":cases,"parameter_pass":passed,"max_speed_error_um_s":max_speed_error,"max_position_error_um":max_pos_error,"max_energy_rounding_j":max_energy_error,"example":r,"hidden":hidden,"scope":"isolated_component_rational_end_state"}))
	quit(0 if failures.is_empty() else 1)
