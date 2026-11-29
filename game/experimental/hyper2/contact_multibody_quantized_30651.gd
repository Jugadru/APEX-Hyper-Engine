extends RefCounted
## D2C: isolated canonical end-of-tick representation of D2B.
## Preserve exact momentum independently in each dynamically coupled
## component; never redistribute rounding error to unrelated vehicles.
## This is a conversion oracle, not an integer event integrator.
const B=preload("res://experimental/hyper2/contact_restitution_30651.gd")
const M=preload("res://experimental/hyper2/contact_multi_30651.gd")
const R=preload("res://experimental/hyper2/contact_response_30651.gd")
const C=preload("res://experimental/hyper2/contact_3065.gd")
const SCALE:=1000

static func root(parent:Dictionary,id:int)->int:
	while int(parent[id])!=id:id=int(parent[id])
	return id

static func join(parent:Dictionary,a:int,b:int)->void:
	var ra:int=root(parent,a);var rb:int=root(parent,b)
	if ra!=rb:parent[maxi(ra,rb)]=mini(ra,rb)

static func step(input:Array,restitution:int)->Dictionary:
	var oracle:Dictionary=B.step(input,restitution)
	if oracle.status not in ["CONTACT","NO_CONTACT"]:return oracle
	var source:Dictionary={};var parent:Dictionary={}
	for row in input:
		source[int(row.id)]=row;parent[int(row.id)]=int(row.id)
	# Use only physical interactions, not geometric proximity. Zero-valued
	# edges in a coupled restitution record must not merge unrelated pools.
	for event in oracle.events:
		for pool in event.pools:
			if pool.has("edges"):
				for edge in pool.edges:
					if float(edge.impulse_ns)>0.0000001:join(parent,int(edge.rear_id),int(edge.front_id))
			else:
				for i in range(1,pool.members.size()):join(parent,int(pool.members[0].id),int(pool.members[i].id))
	for interval in oracle.intervals:
		for edge in interval.reactions:
			if float(edge.force_n)>0.0:join(parent,int(edge.rear_id),int(edge.front_id))
	var groups:Dictionary={}
	for row in oracle.actors:
		var id:int=int(row.id);var g:int=root(parent,id);var m:int=int(row.mass_kg)
		if not groups.has(g):groups[g]={"mass_kg":0,"target_kg_um_s":0,"rounded_kg_um_s":0,"ids":[]}
		var group:Dictionary=groups[g]
		var initial:Dictionary=source[id]
		# Exact external impulse for a 200 ms tick: a(mm/s²)*200 um/s.
		group.mass_kg=int(group.mass_kg)+m
		group.target_kg_um_s=int(group.target_kg_um_s)+m*(int(initial.speed_mm_s)*SCALE+int(initial.free_accel_mm_s2)*200)
		group.rounded_kg_um_s=int(group.rounded_kg_um_s)+m*roundi(float(row.speed_mm_s)*SCALE)
		group.ids.append(id)
	var ids:Array=groups.keys();ids.sort()
	var ledger:Array=[]
	for id in ids:
		var g:Dictionary=groups[id]
		var mass:int=int(g.mass_kg)
		var residual:int=int(g.target_kg_um_s)-int(g.rounded_kg_um_s)
		if absi(residual)>mass/2+1:return {"status":"MOMENTUM_ROUNDING_BUDGET_EXCEEDED"}
		g["correction_numerator"]=residual
		g["actual_momentum_numerator"]=0
	var actors:Array=[];var max_speed_error:float=0.0;var max_position_error:float=0.0
	var energy_error:float=0.0;var energy_budget:float=0.0
	var previous:Dictionary={}
	for row in oracle.actors:
		var id:int=int(row.id);var m:int=int(row.mass_kg)
		var g:Dictionary=groups[root(parent,id)]
		var denom:int=int(g.mass_kg)
		var num:int=roundi(float(row.speed_mm_s)*SCALE)*denom+int(g.correction_numerator)
		if num<0 or num>R.MAX_SPEED_MM_S*SCALE*denom:return {"status":"UNSUPPORTED_QUANTIZED_SPEED"}
		var exact_speed:float=float(row.speed_mm_s)*SCALE
		var speed_error:float=float(num)/denom-exact_speed
		if absf(speed_error)>1.001:return {"status":"SPEED_ROUNDING_BUDGET_EXCEEDED"}
		var exact_pos:float=float(row.position_mm)*SCALE
		var pos:int=roundi(exact_pos)
		var position_error:float=float(pos)-exact_pos
		if absf(position_error)>0.50001:return {"status":"POSITION_ROUNDING_BUDGET_EXCEEDED"}
		var initial_local:int=(int(source[id].position_mm)-int(oracle.origin_mm))*SCALE
		if pos<initial_local:return {"status":"UNSUPPORTED_QUANTIZED_TRAVEL"}
		var actor:Dictionary={"id":id,"mass_kg":m,"component":root(parent,id),"position_um":pos,"travel_um":pos-initial_local,"speed_numerator":num,"speed_denominator":denom}
		if not previous.is_empty():
			var gap:int=pos-int(previous.position_um)
			if gap<C.LENGTH_MM*SCALE:return {"status":"UNREPRESENTABLE_CLEARANCE"}
			# Reject rounding that turns a near-touching closing pair into
			# a penetration risk; no displacement or speed clamp.
			if gap==C.LENGTH_MM*SCALE and int(previous.speed_numerator)*denom>num*int(previous.speed_denominator):
				return {"status":"UNREPRESENTABLE_CONTACT_ORDER"}
		previous=actor;actors.append(actor)
		g.actual_momentum_numerator=int(g.actual_momentum_numerator)+m*num
		max_speed_error=maxf(max_speed_error,absf(speed_error))
		max_position_error=maxf(max_position_error,absf(position_error))
		# Audit numerical energy change separately from physical dissipation.
		# Algebraic difference avoids subtracting two large kinetic energies.
		var delta_j:float=0.5*m*speed_error*(2.0*exact_speed+speed_error)/1000000000000.0
		energy_error+=delta_j
		energy_budget+=0.5*m*1.001*(2.0*absf(exact_speed)+1.001)/1000000000000.0
	for id in ids:
		var g:Dictionary=groups[id]
		if int(g.actual_momentum_numerator)!=int(g.target_kg_um_s)*int(g.mass_kg):return {"status":"MOMENTUM_IDENTITY_FAILURE"}
		ledger.append({"component":id,"ids":g.ids,"mass_kg":g.mass_kg,"target_kg_um_s":g.target_kg_um_s,"actual_momentum_numerator":g.actual_momentum_numerator,"denominator":g.mass_kg,"correction_numerator":g.correction_numerator})
	if absf(energy_error)>energy_budget+0.000000001:return {"status":"ENERGY_ROUNDING_BUDGET_EXCEEDED"}
	return {"schema":1,"status":str(oracle.status),"origin_mm":int(oracle.origin_mm),"actors":actors,"components":ledger,"event_count":oracle.events.size(),"physical_dissipated_j":float(oracle.dissipated_j),"external_work_j":float(oracle.external_work_j),"max_speed_error_um_s":max_speed_error,"max_position_error_um":max_position_error,"quantization_energy_error_j":energy_error,"quantization_energy_bound_j":energy_budget}
