extends RefCounted
## D2B: simultaneous compression, proportional rebound and unilateral
## reprojection. Global energetic restitution, NOT pairwise Newton targets
## for coupled impacts. Exactly Newton for an isolated two-body collision.
const F=preload("res://experimental/hyper2/contact_forced_30651.gd")
const M=preload("res://experimental/hyper2/contact_multi_30651.gd")
const R=preload("res://experimental/hyper2/contact_response_30651.gd")
const ENERGY_EPS:=0.00001
const MOMENTUM_EPS:=0.0001

static func step(input:Array,restitution:int)->Dictionary:
	if restitution<0 or restitution>1000:return {"status":"INVALID_RESTITUTION"}
	if restitution==0:return F.step(input)
	return F.step_with_model(input,restitution,resolve)

# Compression is the mass-orthogonal projection onto ordered velocities.
# Expansion scales its compressive impulses by e. A second projection
# removes any closing modes induced by coupled rebound, without tensile
# impulse or energy injection. It may reduce the realized restitution.
static func resolve(rows:Array,lo:int,hi:int,restitution:int)->Dictionary:
	var before:Array=[];var energy0:float=0.0;var p0:float=0.0;var mass:int=0
	for i in range(lo,hi+1):
		var m:int=int(rows[i].mass_kg);var v:float=float(rows[i].speed_mm_s)
		before.append(v);mass+=m;p0+=m*v;energy0+=0.5*m*v*v/1000000.0
	var compression:Array=M.resolve_component(rows,lo,hi)
	if compression.is_empty():
		for i in range(lo,hi+1):rows[i].speed_mm_s=before[i-lo]
		return {"status":"PASS","pools":[]}
	var e:float=float(restitution)/1000.0
	var energy_c:float=0.0;var energy_r:float=0.0
	var compressed:Array=[];var expanded:Array=[]
	for i in range(lo,hi+1):
		var m:int=int(rows[i].mass_kg);var w:float=float(rows[i].speed_mm_s)
		var v:float=w+e*(w-float(before[i-lo]))
		compressed.append(w);expanded.append(v)
		energy_c+=0.5*m*w*w/1000000.0;energy_r+=0.5*m*v*v/1000000.0
		rows[i].speed_mm_s=v
	var correction:Array=M.resolve_component(rows,lo,hi)
	var energy1:float=0.0;var p1:float=0.0;var prefix:float=0.0
	var members:Array=[];var edges:Array=[]
	for i in range(lo,hi+1):
		var m:int=int(rows[i].mass_kg);var v:float=float(rows[i].speed_mm_s)
		if v<0.0 or v>R.MAX_SPEED_MM_S:return {"status":"UNSUPPORTED_RESPONSE"}
		if i>lo and v<float(rows[i-1].speed_mm_s)-M.SPEED_EPS:return {"status":"NUMERICAL_FAILURE","reason":"closing post-impact mode"}
		energy1+=0.5*m*v*v/1000000.0;p1+=m*v
		prefix+=m*(float(before[i-lo])-v)
		if prefix< -MOMENTUM_EPS:return {"status":"NUMERICAL_FAILURE","reason":"tensile impulse"}
		if i<hi:edges.append({"rear_id":int(rows[i].id),"front_id":int(rows[i+1].id),"impulse_ns":prefix/1000.0})
		members.append({"id":int(rows[i].id),"mass_kg":m,"before_mm_s":before[i-lo],"compressed_mm_s":compressed[i-lo],"expanded_mm_s":expanded[i-lo],"after_mm_s":v})
	var compression_loss:float=energy0-energy_c
	var loss:float=energy0-energy1
	if absf(p1-p0)>MOMENTUM_EPS or absf(prefix)>MOMENTUM_EPS or compression_loss< -ENERGY_EPS or loss< -ENERGY_EPS or absf(energy_r-energy_c-e*e*compression_loss)>ENERGY_EPS or energy1>energy_r+ENERGY_EPS:return {"status":"NUMERICAL_FAILURE","reason":"impact energy or momentum"}
	return {"status":"PASS","pools":[{"members":members,"mass_kg":mass,"momentum_before_kg_mm_s":p0,"momentum_after_kg_mm_s":p1,"dissipated_j":maxf(0.0,loss),"compression_loss_j":compression_loss,"rebound_energy_j":energy_r-energy_c,"reprojection_loss_j":energy_r-energy1,"restitution_permille":restitution,"correction_pools":correction.size(),"edges":edges}]}
