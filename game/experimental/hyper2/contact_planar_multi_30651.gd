extends RefCounted
## E3B2B1: chronological, frictionless, inelastic planar face graph.
## Scalar binary64, constant velocities between events, no live mutation.
## Dual projected Gauss-Seidel solves the mass-weighted simultaneous
## velocity projection; the result is accepted only with a KKT certificate.
const P=preload("res://experimental/hyper2/contact_planar_30651.gd")
const C=preload("res://experimental/hyper2/contact_3065.gd")
const DT:=0.2
const GE:=0.000001
const VE:=0.000001
const TE:=0.000000000001
const KKT:=0.000000001
const MAX_SWEEPS:=20000
const MAX_EVENTS:=276

static func totals(rows:Array)->Dictionary:
	var px:float=0.0;var py:float=0.0;var energy:float=0.0
	for a in rows:
		px+=int(a.mass_kg)*float(a.vx_mm_s)
		py+=int(a.mass_kg)*float(a.vy_mm_s)
		energy+=P.energy(a)
	return {"px":px,"py":py,"energy":energy}

static func normal_speed(rows:Array,e:Dictionary)->float:
	var key:String=str(e.key)
	return float(e.normal)*(float(rows[e.b][key])-float(rows[e.a][key]))

static func face(a:Dictionary,b:Dictionary)->Dictionary:
	var dx:float=float(b.x_mm)-float(a.x_mm);var dy:float=float(b.y_mm)-float(a.y_mm)
	var sx:float=absf(dx)-C.LENGTH_MM;var sy:float=absf(dy)-C.WIDTH_MM
	if sx< -GE and sy< -GE:return {"status":"PENETRATION"}
	if absf(sx)<=GE and absf(sy)<=GE:
		var cx:float=signf(dx)*(float(b.vx_mm_s)-float(a.vx_mm_s))
		var cy:float=signf(dy)*(float(b.vy_mm_s)-float(a.vy_mm_s))
		return {"status":"CORNER" if cx< -VE and cy< -VE else "NONE"}
	if absf(sx)<=GE and sy< -GE:return {"status":"FACE","key":"vx_mm_s","normal":signf(dx)}
	if absf(sy)<=GE and sx< -GE:return {"status":"FACE","key":"vy_mm_s","normal":signf(dy)}
	return {"status":"NONE"}

static func next_pair(a:Dictionary,b:Dictionary,remaining:float)->Dictionary:
	var dx:float=float(b.x_mm)-float(a.x_mm);var dy:float=float(b.y_mm)-float(a.y_mm)
	var vx:float=float(b.vx_mm_s)-float(a.vx_mm_s);var vy:float=float(b.vy_mm_s)-float(a.vy_mm_s)
	var sx:Array=P.slab(dx,vx,C.LENGTH_MM);var sy:Array=P.slab(dy,vy,C.WIDTH_MM)
	if sx.is_empty() or sy.is_empty():return {"status":"NONE"}
	var t:float=maxf(0.0,maxf(float(sx[0]),float(sy[0])))
	var hi:float=minf(remaining,minf(float(sx[1]),float(sy[1])))
	if t>hi+TE or t>remaining:return {"status":"NONE"}
	var x:float=dx+vx*t;var y:float=dy+vy*t
	var on_x:bool=absf(absf(x)-C.LENGTH_MM)<=GE
	var on_y:bool=absf(absf(y)-C.WIDTH_MM)<=GE
	var cx:bool=on_x and signf(x)*vx< -VE
	var cy:bool=on_y and signf(y)*vy< -VE
	if on_x and on_y:
		return {"status":"CORNER","time_s":t} if cx and cy else {"status":"NONE"}
	if cx or cy:return {"status":"FACE","time_s":t}
	return {"status":"NONE"}

static func project(rows:Array,edges:Array)->Dictionary:
	var before:Dictionary=totals(rows)
	for e in edges:
		e.lambda=0.0;e.pre=normal_speed(rows,e)
	var converged:bool=false;var sweeps:int=0;var residual:float=INF
	for sweep in range(MAX_SWEEPS):
		for e in edges:
			var a:Dictionary=rows[e.a];var b:Dictionary=rows[e.b]
			var inv_a:float=1.0/int(a.mass_kg);var inv_b:float=1.0/int(b.mass_kg)
			var updated:float=maxf(0.0,float(e.lambda)-normal_speed(rows,e)/(inv_a+inv_b))
			var delta:float=updated-float(e.lambda)
			e.lambda=updated
			var key:String=str(e.key);var n:float=float(e.normal)
			a[key]=float(a[key])-n*delta*inv_a;b[key]=float(b[key])+n*delta*inv_b
		residual=0.0
		for e in edges:
			var speed:float=normal_speed(rows,e)
			residual=maxf(residual,absf(speed) if float(e.lambda)>0.0 else maxf(0.0,-speed))
		sweeps=sweep+1
		if residual<=KKT:converged=true;break
	if not converged:return {"status":"PROJECTION_NOT_CONVERGED"}
	var after:Dictionary=totals(rows)
	var loss:float=0.0;var impulses:Array=[]
	for e in edges:
		loss-=0.5*float(e.lambda)*float(e.pre)/1000000.0
		if float(e.lambda)>0.0:
			impulses.append({"a_id":int(rows[e.a].id),"b_id":int(rows[e.b].id),"axis":str(e.key),"normal":float(e.normal),"impulse_ns":float(e.lambda)/1000.0,"pre_normal_mm_s":float(e.pre),"post_normal_mm_s":normal_speed(rows,e)})
	if impulses.is_empty():return {"status":"EMPTY_IMPACT"}
	if loss< -0.000001 or absf(float(before.energy)-float(after.energy)-loss)>0.00001 or absf(float(before.px)-float(after.px))>0.0001 or absf(float(before.py)-float(after.py))>0.0001:return {"status":"IMPACT_BALANCE_FAILURE"}
	return {"status":"PASS","impulses":impulses,"dissipated_j":loss,"sweeps":sweeps,"kkt_residual_mm_s":residual}

static func step(input:Array)->Dictionary:
	if input.size()<2 or input.size()>24:return {"status":"INVALID_INPUT"}
	var rows:Array=[];var seen:Dictionary={}
	for a in input:
		if not P.valid(a) or seen.has(a.id):return {"status":"INVALID_INPUT"}
		seen[a.id]=true;rows.append(a.duplicate(true))
	rows.sort_custom(func(a:Dictionary,b:Dictionary)->bool:return int(a.id)<int(b.id))
	for i in range(rows.size()):
		for j in range(i+1,rows.size()):
			if absf(float(rows[j].x_mm)-float(rows[i].x_mm))<C.LENGTH_MM and absf(float(rows[j].y_mm)-float(rows[i].y_mm))<C.WIDTH_MM:return {"status":"INITIAL_PENETRATION"}
	var initial:Dictionary=totals(rows)
	var elapsed:float=0.0;var events:Array=[];var loss:float=0.0
	var max_residual:float=0.0;var max_sweeps:int=0
	while true:
		var remaining:float=DT-elapsed;var next:float=remaining+1.0
		for i in range(rows.size()):
			for j in range(i+1,rows.size()):
				var hit:Dictionary=next_pair(rows[i],rows[j],remaining)
				if hit.status!="NONE":next=minf(next,float(hit.time_s))
		if next>remaining:
			for a in rows:P.advance(a,remaining)
			elapsed=DT;break
		if events.size()>=MAX_EVENTS:return {"status":"EVENT_BUDGET_EXCEEDED"}
		for a in rows:P.advance(a,next)
		elapsed+=next
		var edges:Array=[]
		for i in range(rows.size()):
			for j in range(i+1,rows.size()):
				var f:Dictionary=face(rows[i],rows[j])
				if f.status=="PENETRATION":return {"status":"NUMERICAL_PENETRATION"}
				if f.status=="CORNER":return {"status":"UNSUPPORTED_CORNER_NORMAL","time_s":elapsed}
				if f.status=="FACE":
					f.a=i;f.b=j;edges.append(f)
		var result:Dictionary=project(rows,edges)
		if result.status!="PASS":return result
		# A coupled face impulse can activate a previously grazing corner.
		# Reject the whole candidate rather than invent a diagonal normal.
		for i in range(rows.size()):
			for j in range(i+1,rows.size()):
				if face(rows[i],rows[j]).status=="CORNER":return {"status":"UNSUPPORTED_CORNER_NORMAL","time_s":elapsed}
		result.time_s=elapsed;events.append(result)
		loss+=float(result.dissipated_j)
		max_residual=maxf(max_residual,float(result.kkt_residual_mm_s));max_sweeps=maxi(max_sweeps,int(result.sweeps))
		if elapsed>=DT:break
	for i in range(rows.size()):
		for j in range(i+1,rows.size()):
			if face(rows[i],rows[j]).status=="PENETRATION":return {"status":"NUMERICAL_PENETRATION"}
	var final:Dictionary=totals(rows)
	if absf(float(initial.energy)-float(final.energy)-loss)>0.00001 or absf(float(initial.px)-float(final.px))>0.0001 or absf(float(initial.py)-float(final.py))>0.0001:return {"status":"FIELD_BALANCE_FAILURE"}
	return {"status":"NO_CONTACT" if events.is_empty() else "CONTACT","actors":rows,"events":events,"elapsed_s":elapsed,"dissipated_j":loss,"initial":initial,"final":final,"max_kkt_residual_mm_s":max_residual,"max_sweeps":max_sweeps}
