extends RefCounted
## E3B2B2A: isolated accelerated planar face graph, binary64.
## Constant external acceleration per tick, inelastic impacts, unilateral
## sustained reactions. No yaw, friction, actuator model or live mutation.
const M=preload("res://experimental/hyper2/contact_planar_multi_30651.gd")
const P=preload("res://experimental/hyper2/contact_planar_30651.gd")
const C=preload("res://experimental/hyper2/contact_3065.gd")
const R=preload("res://experimental/hyper2/contact_response_30651.gd")
const DT:=0.2
const GE:=0.000001
const VE:=0.000001
const TE:=0.000000000001
const KKT:=0.000000001
const MAX_SEGMENTS:=2048
const TRACK_HALF_MM:=2200.0

static func travel(v:float,a:float,t:float)->float:
	return (v+0.5*a*t)*t

## Stable quadratic roots of d + v*t + a*t*t/2 = boundary.
## All face entries AND exits split the integration, even if a pair
## is not presently touching. No endpoint-only collision inference.
static func roots(d:float,v:float,a:float,boundary:float,remaining:float)->Array:
	var c:float=d-boundary
	var out:Array=[]
	if a==0.0:
		if v!=0.0:
			var t:float=-c/v
			if t>TE and t<=remaining:out.append(t)
		return out
	var disc:float=v*v-2.0*a*c
	if disc<0.0:return out
	var q:float=-0.5*(v+(sqrt(disc) if v>=0.0 else -sqrt(disc)))
	var candidates:Array=[-v/a] if q==0.0 else [2.0*q/a,c/q]
	for t in candidates:
		if float(t)>TE and float(t)<=remaining:out.append(float(t))
	return out

static func edges_at(rows:Array)->Dictionary:
	var edges:Array=[]
	for i in range(rows.size()):
		for j in range(i+1,rows.size()):
			var f:Dictionary=M.face(rows[i],rows[j])
			if f.status=="PENETRATION":return {"status":"NUMERICAL_PENETRATION"}
			if f.status=="CORNER":return {"status":"UNSUPPORTED_CORNER_NORMAL"}
			if f.status=="FACE":
				f.a=i;f.b=j;edges.append(f)
	return {"status":"PASS","edges":edges}

static func axis_accel(e:Dictionary)->String:
	return "ax_mm_s2" if str(e.key)=="vx_mm_s" else "ay_mm_s2"

static func normal_accel(rows:Array,e:Dictionary)->float:
	var key:String=axis_accel(e)
	return float(e.normal)*(float(rows[e.b][key])-float(rows[e.a][key]))

## A velocity-bound reaction and an opposing internal face reaction can
## carry redundant dual force while producing exactly the same acceleration.
## Remove that counterforce and transfer it to the neighbouring boundary.
## The directed longitudinal arcs are acyclic in physical x order. Process
## lower-bound arcs rear-to-front and upper-bound arcs front-to-rear.
## This is a deterministic local no-counterforce convention, not a claim
## that rigid-body contact forces are generally unique or compliant.
static func normalize_velocity_duals(rows:Array,active:Array,limits:Array,key:String,position:String)->bool:
	var by_index:Dictionary={}
	for limit in limits:by_index[int(limit.i)]=limit
	var arcs:Array=[]
	for e in active:
		if str(e.key)!=key or not by_index.has(int(e.a)) or not by_index.has(int(e.b)):continue
		var a:Dictionary=by_index[int(e.a)];var b:Dictionary=by_index[int(e.b)]
		if float(a.sign)!=float(b.sign):continue
		var rear:int=int(e.a) if float(e.normal)>0.0 else int(e.b)
		var front:int=int(e.b) if float(e.normal)>0.0 else int(e.a)
		var source:int=rear if float(a.sign)>0.0 else front
		var target:int=front if float(a.sign)>0.0 else rear
		arcs.append({"source":source,"target":target,"sign":float(a.sign),"edge":e})
	arcs.sort_custom(func(a:Dictionary,b:Dictionary)->bool:
		if float(a.sign)!=float(b.sign):return float(a.sign)>float(b.sign)
		var xa:float=float(rows[a.source][position]);var xb:float=float(rows[b.source][position])
		if xa!=xb:return xa<xb if float(a.sign)>0.0 else xa>xb
		if int(rows[a.source].id)!=int(rows[b.source].id):return int(rows[a.source].id)<int(rows[b.source].id)
		return int(rows[a.target].id)<int(rows[b.target].id))
	for arc in arcs:
		var src:Dictionary=by_index[int(arc.source)];var dst:Dictionary=by_index[int(arc.target)]
		var edge:Dictionary=arc.edge
		var delta:float=minf(float(src.lambda),float(edge.lambda))
		src.lambda=float(src.lambda)-delta
		edge.lambda=float(edge.lambda)-delta
		dst.lambda=float(dst.lambda)+delta
	for arc in arcs:
		if float(by_index[arc.source].lambda)>0.0 and float(arc.edge.lambda)>0.0:return false
	return true

static func canonical_boundaries(rows:Array,active:Array,limits:Array,walls:Array=[],lateral_limits:Array=[])->bool:
	if not normalize_velocity_duals(rows,active,limits,"vx_mm_s","x_mm"):return false
	if not normalize_velocity_duals(rows,active,lateral_limits,"vy_mm_s","y_mm"):return false
	# Independent stationarity and complementarity certificate after the
	# dual normalization: no changes to the projected acceleration.
	var rebuilt:Array=[]
	for row in rows:rebuilt.append([float(row.free_ax_mm_s2),float(row.free_ay_mm_s2)])
	for e in active:
		var f:float=float(e.normal)*float(e.lambda)
		var axis:int=0 if str(e.key)=="vx_mm_s" else 1
		rebuilt[e.a][axis]-=f/int(rows[e.a].mass_kg)
		rebuilt[e.b][axis]+=f/int(rows[e.b].mass_kg)
		var g:float=normal_accel(rows,e)
		if float(e.lambda)<0.0 or g< -KKT or (float(e.lambda)>0.0 and absf(g)>KKT):return false
	for limit in limits:
		rebuilt[limit.i][0]+=float(limit.sign)*float(limit.lambda)/int(rows[limit.i].mass_kg)
		var g:float=float(limit.sign)*float(rows[limit.i].ax_mm_s2)
		if float(limit.lambda)<0.0 or g< -KKT or (float(limit.lambda)>0.0 and absf(g)>KKT):return false
	for limit in lateral_limits:
		rebuilt[limit.i][1]+=float(limit.sign)*float(limit.lambda)/int(rows[limit.i].mass_kg)
		var g:float=float(limit.sign)*float(rows[limit.i].ay_mm_s2)
		if float(limit.lambda)<0.0 or g< -KKT or (float(limit.lambda)>0.0 and absf(g)>KKT):return false
	for wall in walls:rebuilt[wall.i][1]+=float(wall.sign)*float(wall.lambda)/int(rows[wall.i].mass_kg)
	for i in range(rows.size()):
		if absf(float(rebuilt[i][0])-float(rows[i].ax_mm_s2))>0.00000001 or absf(float(rebuilt[i][1])-float(rows[i].ay_mm_s2))>0.00000001:return false
	return true

static func forces(rows:Array,edges:Array,bounded:bool=false,walled:bool=false,lateral_bounded:bool=false)->Dictionary:
	for a in rows:
		a.ax_mm_s2=float(a.free_ax_mm_s2);a.ay_mm_s2=float(a.free_ay_mm_s2)
	var active:Array=[]
	for e in edges:
		var speed:float=M.normal_speed(rows,e)
		if speed< -VE:return {"status":"UNRESOLVED_IMPACT"}
		if absf(speed)<=VE:
			var copy:Dictionary=e.duplicate();copy.lambda=0.0;active.append(copy)
	# The longitudinal velocity domain is a unilateral constraint.
	# Boundary reactions are external, unlike car-to-car reactions.
	var limits:Array=[]
	if bounded:
		for i in range(rows.size()):
			var v:float=float(rows[i].vx_mm_s)
			if v<=VE:limits.append({"i":i,"sign":1.0,"lambda":0.0})
			elif v>=R.MAX_SPEED_MM_S-VE:limits.append({"i":i,"sign":-1.0,"lambda":0.0})
	var walls:Array=[]
	if walled:
		for wall in wall_faces(rows):
			if absf(float(rows[wall.i].vy_mm_s))<=VE:
				wall.lambda=0.0;walls.append(wall)
	var lateral_limits:Array=[]
	if lateral_bounded:
		for i in range(rows.size()):
			var v:float=float(rows[i].vy_mm_s)
			if v<=-1400.0+VE:lateral_limits.append({"i":i,"sign":1.0,"lambda":0.0})
			elif v>=1400.0-VE:lateral_limits.append({"i":i,"sign":-1.0,"lambda":0.0})
	var residual:float=0.0;var converged:bool=false
	for sweep in range(M.MAX_SWEEPS):
		for e in active:
			var a:Dictionary=rows[e.a];var b:Dictionary=rows[e.b]
			var ia:float=1.0/int(a.mass_kg);var ib:float=1.0/int(b.mass_kg)
			var updated:float=maxf(0.0,float(e.lambda)-normal_accel(rows,e)/(ia+ib))
			var delta:float=updated-float(e.lambda);e.lambda=updated
			var key:String=axis_accel(e);var n:float=float(e.normal)
			a[key]=float(a[key])-n*delta*ia;b[key]=float(b[key])+n*delta*ib
		for limit in limits:
			var row:Dictionary=rows[limit.i];var n:float=float(limit.sign)
			var inverse:float=1.0/int(row.mass_kg)
			var updated:float=maxf(0.0,float(limit.lambda)-n*float(row.ax_mm_s2)/inverse)
			var delta:float=updated-float(limit.lambda);limit.lambda=updated
			row.ax_mm_s2=float(row.ax_mm_s2)+n*delta*inverse
		for wall in walls:
			var row:Dictionary=rows[wall.i];var n:float=float(wall.sign)
			var inverse:float=1.0/int(row.mass_kg)
			var updated:float=maxf(0.0,float(wall.lambda)-n*float(row.ay_mm_s2)/inverse)
			var delta:float=updated-float(wall.lambda);wall.lambda=updated
			row.ay_mm_s2=float(row.ay_mm_s2)+n*delta*inverse
		for limit in lateral_limits:
			var row:Dictionary=rows[limit.i];var n:float=float(limit.sign)
			var inverse:float=1.0/int(row.mass_kg)
			var updated:float=maxf(0.0,float(limit.lambda)-n*float(row.ay_mm_s2)/inverse)
			var delta:float=updated-float(limit.lambda);limit.lambda=updated
			row.ay_mm_s2=float(row.ay_mm_s2)+n*delta*inverse
		residual=0.0
		for limit in lateral_limits:
			var g:float=float(limit.sign)*float(rows[limit.i].ay_mm_s2)
			residual=maxf(residual,absf(g) if float(limit.lambda)>0.0 else maxf(0.0,-g))
		for wall in walls:
			var g:float=float(wall.sign)*float(rows[wall.i].ay_mm_s2)
			residual=maxf(residual,absf(g) if float(wall.lambda)>0.0 else maxf(0.0,-g))
		for limit in limits:
			var g:float=float(limit.sign)*float(rows[limit.i].ax_mm_s2)
			residual=maxf(residual,absf(g) if float(limit.lambda)>0.0 else maxf(0.0,-g))
		for e in active:
			var g:float=normal_accel(rows,e)
			residual=maxf(residual,absf(g) if float(e.lambda)>0.0 else maxf(0.0,-g))
		if residual<=KKT:converged=true;break
	if not converged:return {"status":"FORCE_PROJECTION_NOT_CONVERGED"}
	if (bounded or lateral_bounded) and not canonical_boundaries(rows,active,limits,walls,lateral_limits):return {"status":"BOUNDARY_DUAL_CERTIFICATE_FAILURE"}
	var reactions:Array=[]
	for e in active:
		if float(e.lambda)>0.0:
			reactions.append({"a_id":int(rows[e.a].id),"b_id":int(rows[e.b].id),"axis":str(e.key),"normal":float(e.normal),"force_n":float(e.lambda)/1000.0})
	var boundaries:Dictionary={}
	for limit in limits:
		if float(limit.lambda)>0.0:boundaries[int(rows[limit.i].id)]=float(limit.sign)*float(limit.lambda)/1000.0
	var wall_forces:Dictionary={}
	for wall in walls:
		if float(wall.lambda)>0.0:wall_forces[int(rows[wall.i].id)]=float(wall.sign)*float(wall.lambda)/1000.0
	if walled:
		var rebuilt:Array=[]
		for row in rows:rebuilt.append(float(row.free_ay_mm_s2))
		for e in active:
			if str(e.key)=="vy_mm_s":
				var force:float=float(e.normal)*float(e.lambda)
				rebuilt[e.a]-=force/int(rows[e.a].mass_kg);rebuilt[e.b]+=force/int(rows[e.b].mass_kg)
		for wall in walls:
			rebuilt[wall.i]+=float(wall.sign)*float(wall.lambda)/int(rows[wall.i].mass_kg)
		for limit in lateral_limits:
			rebuilt[limit.i]+=float(limit.sign)*float(limit.lambda)/int(rows[limit.i].mass_kg)
		for i in range(rows.size()):
			if absf(float(rebuilt[i])-float(rows[i].ay_mm_s2))>0.00000001:return {"status":"WALL_FORCE_CERTIFICATE_FAILURE"}
	var lateral_forces:Dictionary={}
	for limit in lateral_limits:
		if float(limit.lambda)>0.0:lateral_forces[int(rows[limit.i].id)]=float(limit.sign)*float(limit.lambda)/1000.0
	return {"status":"PASS","reactions":reactions,"boundaries":boundaries,"wall_forces":wall_forces,"lateral_forces":lateral_forces,"kkt_residual_mm_s2":residual}

static func inward(d:float,v:float,a:float,extent:float)->bool:
	if absf(d)<extent-GE:return true
	if absf(absf(d)-extent)>GE:return false
	return signf(d)*v< -VE or (absf(v)<=VE and signf(d)*a< -KKT)

static func geometry(rows:Array,remaining:float)->Dictionary:
	var next:float=remaining
	for i in range(rows.size()):
		for j in range(i+1,rows.size()):
			var a:Dictionary=rows[i];var b:Dictionary=rows[j]
			var dx:float=float(b.x_mm)-float(a.x_mm);var dy:float=float(b.y_mm)-float(a.y_mm)
			var vx:float=float(b.vx_mm_s)-float(a.vx_mm_s);var vy:float=float(b.vy_mm_s)-float(a.vy_mm_s)
			var ax:float=float(b.ax_mm_s2)-float(a.ax_mm_s2);var ay:float=float(b.ay_mm_s2)-float(a.ay_mm_s2)
			if absf(absf(dx)-C.LENGTH_MM)<=GE and absf(absf(dy)-C.WIDTH_MM)<=GE and inward(dx,vx,ax,C.LENGTH_MM) and inward(dy,vy,ay,C.WIDTH_MM):return {"status":"UNSUPPORTED_CORNER_NORMAL"}
			for bound in [-float(C.LENGTH_MM),float(C.LENGTH_MM)]:
				for t in roots(dx,vx,ax,bound,remaining):next=minf(next,float(t))
			for bound in [-float(C.WIDTH_MM),float(C.WIDTH_MM)]:
				for t in roots(dy,vy,ay,bound,remaining):next=minf(next,float(t))
	return {"status":"PASS","dt":next}

## Independent continuous interval audit: partition at all roots of the
## tolerance-adjusted rectangle. A sign cannot change inside a partition.
static func clear_segment(rows:Array,dt:float)->bool:
	for i in range(rows.size()):
		for j in range(i+1,rows.size()):
			var a:Dictionary=rows[i];var b:Dictionary=rows[j]
			var dx:float=float(b.x_mm)-float(a.x_mm);var dy:float=float(b.y_mm)-float(a.y_mm)
			var vx:float=float(b.vx_mm_s)-float(a.vx_mm_s);var vy:float=float(b.vy_mm_s)-float(a.vy_mm_s)
			var ax:float=float(b.ax_mm_s2)-float(a.ax_mm_s2);var ay:float=float(b.ay_mm_s2)-float(a.ay_mm_s2)
			var cuts:Array=[0.0,dt]
			for bound in [-(C.LENGTH_MM-GE),C.LENGTH_MM-GE]:cuts.append_array(roots(dx,vx,ax,float(bound),dt))
			for bound in [-(C.WIDTH_MM-GE),C.WIDTH_MM-GE]:cuts.append_array(roots(dy,vy,ay,float(bound),dt))
			cuts.sort()
			var samples:Array=cuts.duplicate()
			for k in range(cuts.size()-1):samples.append((float(cuts[k])+float(cuts[k+1]))*0.5)
			for t in samples:
				if absf(dx+travel(vx,ax,float(t)))<C.LENGTH_MM-GE and absf(dy+travel(vy,ay,float(t)))<C.WIDTH_MM-GE:return false
	return true

## Optional domain law is independent from the legacy laboratory.
## Event roots are calculated from continuous velocity, not a post-tick clamp.
static func speed_event(rows:Array,remaining:float)->float:
	var next:float=remaining
	for row in rows:
		var v:float=float(row.vx_mm_s);var a:float=float(row.ax_mm_s2)
		if absf(a)<=KKT:continue
		var t:float=((float(R.MAX_SPEED_MM_S) if a>0.0 else 0.0)-v)/a
		if t>TE and t<next:next=t
	return next

## Ideal centre-coordinate constraint, not actual track edge geometry.
## Fixed, frictionless and perfectly inelastic.
static func wall_faces(rows:Array)->Array:
	var walls:Array=[]
	for i in range(rows.size()):
		var y:float=float(rows[i].y_mm)
		if absf(y+TRACK_HALF_MM)<=GE:walls.append({"i":i,"sign":1.0})
		elif absf(y-TRACK_HALF_MM)<=GE:walls.append({"i":i,"sign":-1.0})
	return walls

static func wall_event(rows:Array,remaining:float)->float:
	var next:float=remaining
	for row in rows:
		for b in [-TRACK_HALF_MM,TRACK_HALF_MM]:
			for t in roots(float(row.y_mm),float(row.vy_mm_s),float(row.ay_mm_s2),float(b),remaining):next=minf(next,float(t))
	return next

## Simultaneous fixed-wall and car-to-car impulses. A wall impulse
## is external, with a separate momentum ledger.
static func project_wall(rows:Array,edges:Array,walls:Array)->Dictionary:
	var before:Dictionary=M.totals(rows)
	for e in edges:e.lambda=0.0;e.pre=M.normal_speed(rows,e)
	for wall in walls:
		wall.lambda=0.0;wall.pre=float(wall.sign)*float(rows[wall.i].vy_mm_s)
	var residual:float=INF;var converged:bool=false;var sweeps:int=0
	for sweep in range(M.MAX_SWEEPS):
		for e in edges:
			var a:Dictionary=rows[e.a];var b:Dictionary=rows[e.b]
			var ia:float=1.0/int(a.mass_kg);var ib:float=1.0/int(b.mass_kg)
			var updated:float=maxf(0.0,float(e.lambda)-M.normal_speed(rows,e)/(ia+ib))
			var delta:float=updated-float(e.lambda);e.lambda=updated
			var n:float=float(e.normal);var key:String=str(e.key)
			a[key]=float(a[key])-n*delta*ia;b[key]=float(b[key])+n*delta*ib
		for wall in walls:
			var row:Dictionary=rows[wall.i];var n:float=float(wall.sign)
			var inverse:float=1.0/int(row.mass_kg)
			var updated:float=maxf(0.0,float(wall.lambda)-n*float(row.vy_mm_s)/inverse)
			var delta:float=updated-float(wall.lambda);wall.lambda=updated
			row.vy_mm_s=float(row.vy_mm_s)+n*delta*inverse
		residual=0.0
		for e in edges:
			var v:float=M.normal_speed(rows,e)
			residual=maxf(residual,absf(v) if float(e.lambda)>0.0 else maxf(0.0,-v))
		for wall in walls:
			var v:float=float(wall.sign)*float(rows[wall.i].vy_mm_s)
			residual=maxf(residual,absf(v) if float(wall.lambda)>0.0 else maxf(0.0,-v))
		sweeps=sweep+1
		if residual<=KKT:converged=true;break
	if not converged:return {"status":"WALL_IMPACT_NOT_CONVERGED"}
	var impulses:Array=[];var wall_impulses:Array=[];var loss:float=0.0;var wall_iy:float=0.0
	for e in edges:
		loss-=0.5*float(e.lambda)*float(e.pre)/1000000.0
		if float(e.lambda)>0.0:
			impulses.append({"a_id":int(rows[e.a].id),"b_id":int(rows[e.b].id),"axis":str(e.key),"normal":float(e.normal),"impulse_ns":float(e.lambda)/1000.0,"pre_normal_mm_s":float(e.pre),"post_normal_mm_s":M.normal_speed(rows,e)})
	for wall in walls:
		loss-=0.5*float(wall.lambda)*float(wall.pre)/1000000.0
		if float(wall.lambda)>0.0:
			var impulse:float=float(wall.sign)*float(wall.lambda)/1000.0
			wall_iy+=impulse
			wall_impulses.append({"id":int(rows[wall.i].id),"impulse_ns":impulse,"normal":float(wall.sign),"pre_normal_mm_s":float(wall.pre),"post_normal_mm_s":float(wall.sign)*float(rows[wall.i].vy_mm_s)})
	var after:Dictionary=M.totals(rows)
	if impulses.is_empty() and wall_impulses.is_empty():return {"status":"EMPTY_IMPACT"}
	if loss< -0.000001 or absf(float(before.energy)-float(after.energy)-loss)>0.00001 or absf(float(before.px)-float(after.px))>0.0001 or absf(float(after.py)-float(before.py)-wall_iy*1000.0)>0.0001:return {"status":"WALL_IMPACT_BALANCE_FAILURE"}
	return {"status":"PASS","impulses":impulses,"wall_impulses":wall_impulses,"dissipated_j":loss,"sweeps":sweeps,"kkt_residual_mm_s":residual}

## Ideal dissipative actuator speed domain, not a wall or tyre model.
static func lateral_speed_event(rows:Array,remaining:float)->float:
	var next:float=remaining
	for row in rows:
		var v:float=float(row.vy_mm_s);var a:float=float(row.ay_mm_s2)
		if absf(a)<=KKT:continue
		var t:float=((1400.0 if a>0.0 else -1400.0)-v)/a
		if t>TE and t<next:next=t
	return next

static func step(input:Array,continuous:bool=false,bounded:bool=false,walled:bool=false,lateral_bounded:bool=false,trace_motion:bool=false)->Dictionary:
	if input.size()<2 or input.size()>24:return {"status":"INVALID_INPUT"}
	var rows:Array=[];var seen:Dictionary={};var ledger:Dictionary={}
	var net_x:float=0.0;var net_y:float=0.0
	for a in input:
		if not P.valid(a) or seen.has(a.id) or not a.has_all(["free_ax_mm_s2","free_ay_mm_s2"]):return {"status":"INVALID_INPUT"}
		for key in ["free_ax_mm_s2","free_ay_mm_s2"]:
			if typeof(a[key]) not in [TYPE_FLOAT,TYPE_INT] or not is_finite(float(a[key])) or absf(float(a[key]))>40000.0:return {"status":"INVALID_INPUT"}
		if walled and absf(float(a.y_mm))>TRACK_HALF_MM:return {"status":"INITIAL_TRACK_BOUNDARY_VIOLATION"}
		seen[a.id]=true;rows.append(a.duplicate(true))
	rows.sort_custom(func(a:Dictionary,b:Dictionary)->bool:return int(a.id)<int(b.id))
	for a in rows:
		net_x+=int(a.mass_kg)*float(a.free_ax_mm_s2);net_y+=int(a.mass_kg)*float(a.free_ay_mm_s2)
		ledger[a.id]={"initial_energy_j":P.energy(a),"initial_vx":float(a.vx_mm_s),"initial_vy":float(a.vy_mm_s),"external_work_j":0.0,"contact_work_j":0.0,"contact_ix_ns":0.0,"contact_iy_ns":0.0,"external_x_work_j":0.0,"external_y_work_j":0.0,"lateral_path_mm":0.0,"lateral_input_j":0.0,"lateral_removed_j":0.0,"contact_x_work_j":0.0,"contact_y_work_j":0.0,"min_y_mm":float(a.y_mm),"max_y_mm":float(a.y_mm),"boundary_work_j":0.0,"boundary_ix_ns":0.0,"wall_impact_iy_ns":0.0,"wall_impact_work_j":0.0,"wall_reaction_iy_ns":0.0,"wall_reaction_work_j":0.0,"lateral_limit_work_j":0.0,"lateral_limit_iy_ns":0.0}
	for i in range(rows.size()):
		for j in range(i+1,rows.size()):
			var eps:float=GE if continuous else 0.0
			if absf(float(rows[j].x_mm)-float(rows[i].x_mm))<C.LENGTH_MM-eps and absf(float(rows[j].y_mm)-float(rows[i].y_mm))<C.WIDTH_MM-eps:return {"status":"INITIAL_PENETRATION"}
	var initial:Dictionary=M.totals(rows)
	var elapsed:float=0.0;var events:Array=[];var intervals:Array=[]
	var work:float=0.0;var loss:float=0.0;var reaction_work:float=0.0
	var max_kkt:float=0.0;var max_force_kkt:float=0.0;var had_reaction:bool=false
	var boundary_work:float=0.0;var boundary_ix:float=0.0;var boundary_hits:Array=[]
	var wall_iy:float=0.0;var wall_impact_work:float=0.0;var wall_reaction_work:float=0.0
	var lateral_work:float=0.0;var lateral_iy:float=0.0;var lateral_hits:Array=[]
	while true:
		var graph:Dictionary=edges_at(rows)
		if graph.status!="PASS":return graph
		var closing:bool=false
		for e in graph.edges:closing=closing or M.normal_speed(rows,e)< -VE
		var walls:Array=wall_faces(rows) if walled else []
		for wall in walls:closing=closing or float(wall.sign)*float(rows[wall.i].vy_mm_s)< -VE
		if closing:
			if events.size()>=M.MAX_EVENTS:return {"status":"EVENT_BUDGET_EXCEEDED"}
			var before:Array=rows.duplicate(true)
			var hit:Dictionary=project_wall(rows,graph.edges,walls) if not walls.is_empty() else M.project(rows,graph.edges)
			if hit.status!="PASS":return hit
			var wall_by_id:Dictionary={}
			for wall in hit.get("wall_impulses",[]):wall_by_id[int(wall.id)]=float(wall.impulse_ns)
			for i in range(rows.size()):
				var a:Dictionary=rows[i];var old:Dictionary=before[i];var l:Dictionary=ledger[a.id]
				var wi:float=float(wall_by_id.get(int(a.id),0.0))
				# Signed midpoint impulse-work allocation; total loss is
				# independently certified nonnegative.
				var ww:float=wi*(float(old.vy_mm_s)+float(a.vy_mm_s))/2000.0
				l.wall_impact_iy_ns+=wi;l.wall_impact_work_j+=ww
				wall_iy+=wi;wall_impact_work+=ww
				l.contact_work_j+=P.energy(a)-P.energy(old)-ww
				l.contact_x_work_j+=int(a.mass_kg)*(pow(float(a.vx_mm_s),2)-pow(float(old.vx_mm_s),2))/2000000.0
				l.contact_y_work_j+=int(a.mass_kg)*(pow(float(a.vy_mm_s),2)-pow(float(old.vy_mm_s),2))/2000000.0-ww
				l.contact_ix_ns+=int(a.mass_kg)*(float(a.vx_mm_s)-float(old.vx_mm_s))/1000.0
				l.contact_iy_ns+=int(a.mass_kg)*(float(a.vy_mm_s)-float(old.vy_mm_s))/1000.0-wi
			hit.time_s=elapsed;events.append(hit);loss+=float(hit.dissipated_j)
			max_kkt=maxf(max_kkt,float(hit.kkt_residual_mm_s))
			graph=edges_at(rows)
			if graph.status!="PASS":return graph
		if elapsed>=DT:break
		if intervals.size()>=MAX_SEGMENTS:return {"status":"SEGMENT_BUDGET_EXCEEDED"}
		var f:Dictionary=forces(rows,graph.edges,bounded,walled,lateral_bounded)
		if f.status!="PASS":return f
		max_force_kkt=maxf(max_force_kkt,float(f.kkt_residual_mm_s2))
		had_reaction=had_reaction or not f.reactions.is_empty() or not f.wall_forces.is_empty()
		var remaining:float=DT-elapsed
		var g:Dictionary=geometry(rows,remaining)
		if g.status!="PASS":return g
		var dt:float=float(g.dt)
		if bounded:dt=minf(dt,speed_event(rows,remaining))
		if walled:dt=minf(dt,wall_event(rows,remaining))
		if lateral_bounded:dt=minf(dt,lateral_speed_event(rows,remaining))
		if dt<=TE or not clear_segment(rows,dt):return {"status":"UNRESOLVED_CONTINUOUS_GEOMETRY"}
		var interval_work:float=0.0;var interval_reaction:float=0.0
		var motion:Dictionary={}
		for a in rows:
			var vx:float=float(a.vx_mm_s);var vy:float=float(a.vy_mm_s)
			var ax:float=float(a.ax_mm_s2);var ay:float=float(a.ay_mm_s2)
			var end_x:float=vx+ax*dt;var end_y:float=vy+ay*dt
			if bounded:
				if end_x< -VE or end_x>R.MAX_SPEED_MM_S+VE:return {"status":"UNRESOLVED_LONGITUDINAL_BOUNDARY"}
				# Canonicalize the analytic event value at binary64 roundoff
				# only; no displacement correction or clipping of overshoot.
				if absf(end_x)<=KKT:end_x=0.0
				elif absf(end_x-R.MAX_SPEED_MM_S)<=KKT:end_x=float(R.MAX_SPEED_MM_S)
				if (end_x==0.0 and vx>VE) or (end_x==R.MAX_SPEED_MM_S and vx<R.MAX_SPEED_MM_S-VE):
					boundary_hits.append({"id":int(a.id),"time_s":elapsed+dt,"speed_mm_s":end_x})
			elif end_x<0.0 or end_x>R.MAX_SPEED_MM_S:return {"status":"UNSUPPORTED_SPEED_BOUNDARY"}
			if absf(end_y)>1400.0+VE:return {"status":"UNRESOLVED_LATERAL_SPEED_BOUNDARY" if lateral_bounded else "UNSUPPORTED_SPEED_BOUNDARY"}
			if lateral_bounded and absf(absf(end_y)-1400.0)<=KKT:
				end_y=signf(end_y)*1400.0
				if absf(end_y-vy)>VE:lateral_hits.append({"id":int(a.id),"time_s":elapsed+dt,"speed_mm_s":end_y})
			if trace_motion:motion[int(a.id)]={"x_mm":float(a.x_mm),"y_mm":float(a.y_mm),"vx_mm_s":vx,"vy_mm_s":vy,"ax_mm_s2":ax,"ay_mm_s2":ay}
			var dx:float=travel(vx,ax,dt);var dy:float=travel(vy,ay,dt)
			var m:int=int(a.mass_kg);var fx:float=float(a.free_ax_mm_s2);var fy:float=float(a.free_ay_mm_s2)
			var ext:float=m*(fx*dx+fy*dy)/1000000.0
			var bf:float=float(f.boundaries.get(int(a.id),0.0))
			var ba:float=bf*1000.0/m
			var bw:float=bf*dx/1000.0
			var bi:float=bf*dt
			var wf:float=float(f.wall_forces.get(int(a.id),0.0))
			var wa:float=wf*1000.0/m
			var ww:float=wf*dy/1000.0;var wi:float=wf*dt
			if absf(ww)>0.000001:return {"status":"WALL_REACTION_WORK_FAILURE"}
			var lf:float=float(f.lateral_forces.get(int(a.id),0.0))
			var la:float=lf*1000.0/m
			var lw:float=lf*dy/1000.0;var li:float=lf*dt
			if lw>0.000001:return {"status":"LATERAL_LIMIT_ENERGY_INJECTION"}
			var react:float=m*((ax-fx-ba)*dx+(ay-fy-wa-la)*dy)/1000000.0
			var l:Dictionary=ledger[a.id]
			l.external_work_j+=ext;l.contact_work_j+=react
			l.external_x_work_j+=m*fx*dx/1000000.0;l.external_y_work_j+=m*fy*dy/1000000.0
			# Split mechanical work at a velocity zero inside each
			# continuous interval. An impulse has no travel and does
			# not enter the actuator ledger.
			var path:float=absf(dy)
			if ay!=0.0:
				var reversal:float=-vy/ay
				if reversal>0.0 and reversal<dt:
					var first:float=travel(vy,ay,reversal)
					path=absf(first)+absf(dy-first)
			var signed_work:float=m*fy*dy/1000000.0
			var absolute_work:float=m*absf(fy)*path/1000000.0
			l.lateral_path_mm+=path
			l.lateral_input_j+=maxf(0.0,(absolute_work+signed_work)*0.5)
			l.lateral_removed_j+=maxf(0.0,(absolute_work-signed_work)*0.5)
			l.contact_x_work_j+=m*(ax-fx-ba)*dx/1000000.0;l.contact_y_work_j+=m*(ay-fy-wa-la)*dy/1000000.0
			l.lateral_limit_work_j+=lw;l.lateral_limit_iy_ns+=li
			lateral_work+=lw;lateral_iy+=li
			l.wall_reaction_iy_ns+=wi;l.wall_reaction_work_j+=ww
			wall_iy+=wi;wall_reaction_work+=ww
			l.boundary_work_j+=bw;l.boundary_ix_ns+=bi
			boundary_work+=bw;boundary_ix+=bi
			if bw>0.000001:return {"status":"BOUNDARY_ENERGY_INJECTION"}
			var y0:float=float(a.y_mm);var y1:float=y0+dy
			l.min_y_mm=minf(float(l.min_y_mm),minf(y0,y1));l.max_y_mm=maxf(float(l.max_y_mm),maxf(y0,y1))
			if ay!=0.0:
				var turn:float=-vy/ay
				if turn>0.0 and turn<dt:
					var extreme:float=y0+travel(vy,ay,turn)
					l.min_y_mm=minf(float(l.min_y_mm),extreme);l.max_y_mm=maxf(float(l.max_y_mm),extreme)
			if walled and (float(l.min_y_mm)< -TRACK_HALF_MM-GE or float(l.max_y_mm)>TRACK_HALF_MM+GE):return {"status":"UNRESOLVED_TRACK_BOUNDARY"}
			l.contact_ix_ns+=m*(ax-fx-ba)*dt/1000.0;l.contact_iy_ns+=m*(ay-fy-wa-la)*dt/1000.0
			interval_work+=ext;interval_reaction+=react
			a.x_mm=float(a.x_mm)+dx;a.y_mm=float(a.y_mm)+dy;a.vx_mm_s=end_x;a.vy_mm_s=end_y
			# Analytic root roundoff only, never repair overshoot.
			if walled and absf(absf(float(a.y_mm))-TRACK_HALF_MM)<=KKT:a.y_mm=signf(float(a.y_mm))*TRACK_HALF_MM
		if absf(interval_reaction)>0.00001:return {"status":"REACTION_WORK_FAILURE"}
		work+=interval_work;reaction_work+=interval_reaction
		intervals.append({"start_s":elapsed,"end_s":elapsed+dt,"reactions":f.reactions,"external_work_j":interval_work,"reaction_work_j":interval_reaction,"boundary_forces_n":f.boundaries,"wall_forces_n":f.wall_forces,"lateral_limit_forces_n":f.lateral_forces})
		if trace_motion:intervals[-1].motion=motion
		elapsed=DT if dt==remaining else elapsed+dt
	var final:Dictionary=M.totals(rows)
	var max_actor:float=0.0;var ix:float=0.0;var iy:float=0.0;var cw:float=0.0
	for a in rows:
		var l:Dictionary=ledger[a.id];var m:int=int(a.mass_kg)
		var err:float=absf(P.energy(a)-float(l.initial_energy_j)-float(l.external_work_j)-float(l.contact_work_j)-float(l.boundary_work_j)-float(l.wall_impact_work_j)-float(l.wall_reaction_work_j)-float(l.lateral_limit_work_j))
		max_actor=maxf(max_actor,err)
		if float(l.lateral_path_mm)>1400.0*DT+GE or absf(float(l.lateral_input_j)-float(l.lateral_removed_j)-float(l.external_y_work_j))>0.00001 or absf(float(l.lateral_input_j)+float(l.lateral_removed_j)-m*absf(float(a.free_ay_mm_s2))*float(l.lateral_path_mm)/1000000.0)>0.00001:return {"status":"LATERAL_GROSS_WORK_FAILURE"}
		if absf(float(l.external_x_work_j)+float(l.external_y_work_j)-float(l.external_work_j))>0.00001 or absf(float(l.contact_x_work_j)+float(l.contact_y_work_j)-float(l.contact_work_j))>0.00001:return {"status":"AXIS_WORK_FAILURE"}
		if absf(m*(pow(float(a.vx_mm_s),2)-pow(float(l.initial_vx),2))/2000000.0-float(l.external_x_work_j)-float(l.contact_x_work_j)-float(l.boundary_work_j))>0.00001 or absf(m*(pow(float(a.vy_mm_s),2)-pow(float(l.initial_vy),2))/2000000.0-float(l.external_y_work_j)-float(l.contact_y_work_j)-float(l.wall_impact_work_j)-float(l.wall_reaction_work_j)-float(l.lateral_limit_work_j))>0.00001:return {"status":"AXIS_ENERGY_FAILURE"}
		if err>0.00001 or absf(m*(float(a.vx_mm_s)-float(l.initial_vx)-float(a.free_ax_mm_s2)*DT)/1000.0-float(l.contact_ix_ns)-float(l.boundary_ix_ns))>0.000001 or absf(m*(float(a.vy_mm_s)-float(l.initial_vy)-float(a.free_ay_mm_s2)*DT)/1000.0-float(l.contact_iy_ns)-float(l.wall_impact_iy_ns)-float(l.wall_reaction_iy_ns)-float(l.lateral_limit_iy_ns))>0.000001:return {"status":"ACTOR_BALANCE_FAILURE"}
		ix+=float(l.contact_ix_ns);iy+=float(l.contact_iy_ns);cw+=float(l.contact_work_j)
	if absf(ix)>0.000001 or absf(iy)>0.000001 or absf(cw+wall_impact_work+loss)>0.00001 or absf(float(final.px)-float(initial.px)-net_x*DT-boundary_ix*1000.0)>0.0001 or absf(float(final.py)-float(initial.py)-net_y*DT-(wall_iy+lateral_iy)*1000.0)>0.0001 or absf(float(initial.energy)+work+boundary_work+wall_reaction_work+lateral_work-float(final.energy)-loss)>0.00001 or loss< -0.000001:return {"status":"FIELD_BALANCE_FAILURE"}
	return {"status":"CONTACT" if had_reaction or not events.is_empty() else "NO_CONTACT","actors":rows,"events":events,"intervals":intervals,"ledger":ledger,"initial":initial,"final":final,"external_work_j":work,"external_ix_kg_mm_s":net_x*DT,"external_iy_kg_mm_s":net_y*DT,"reaction_work_j":reaction_work,"dissipated_j":loss,"elapsed_s":elapsed,"max_actor_energy_error_j":max_actor,"max_kkt_residual_mm_s":max_kkt,"max_force_kkt_residual_mm_s2":max_force_kkt,"boundary_work_j":boundary_work,"boundary_ix_ns":boundary_ix,"boundary_hits":boundary_hits,"wall_iy_ns":wall_iy,"wall_impact_work_j":wall_impact_work,"wall_reaction_work_j":wall_reaction_work,"lateral_limit_work_j":lateral_work,"lateral_limit_iy_ns":lateral_iy,"lateral_limit_hits":lateral_hits}
