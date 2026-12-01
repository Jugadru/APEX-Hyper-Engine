extends SceneTree
const F=preload("res://experimental/hyper2/contact_planar_forced_30651.gd")
const M=preload("res://experimental/hyper2/contact_planar_multi_30651.gd")
var checks:int=0
var failures:Array[String]=[]
func ck(ok:bool,label:String)->void:
	checks+=1
	if not ok:failures.append(label);printerr("FAIL ",label)
func _initialize()->void:call_deferred("run")
func actor(id:int,m:int,x:float,y:float,vx:float,vy:float,ax:float,ay:float)->Dictionary:
	return {"id":id,"mass_kg":m,"x_mm":x,"y_mm":y,"vx_mm_s":vx,"vy_mm_s":vy,"free_ax_mm_s2":ax,"free_ay_mm_s2":ay}
# E4C3A: an independent prefix-momentum oracle for a compressed
# chain. Monotonically descending free acceleration guarantees that
# every face is active; no fitted reference values from the solver.
func chain_case(n:int,axis:String,direction:int,scale:int,mixed:bool)->bool:
	var rows:Array=[];var mass_sum:int=0;var weighted:float=0.0
	for i in range(n):
		var mass:int=[641,700,787][i%3] if mixed else 700
		var accel:float=direction*scale*(float(n-1)/2.0-i)/maxi(1,n-1)
		var x:float=direction*i*5000.0 if axis=="X" else 0.0
		var y:float=direction*(i-1)*1800.0 if axis=="Y" else 0.0
		# Reverse the IDs relative to the geometric sequence.
		rows.append(actor(n-i,mass,x,y,40000,0,accel if axis=="X" else 0.0,accel if axis=="Y" else 0.0))
		mass_sum+=mass;weighted+=mass*accel
	var common:float=weighted/mass_sum
	var original:PackedByteArray=var_to_bytes(rows)
	var out:Dictionary=F.step(rows,false,true,true,true)
	if out.status!="CONTACT":return false
	if not out.events.is_empty() or out.intervals.size()!=1 or out.intervals[0].reactions.size()!=n-1:return false
	var by_id:Dictionary={}
	for row in out.actors:by_id[int(row.id)]=row
	var prefix:float=0.0
	var key:String="vx_mm_s" if axis=="X" else "vy_mm_s"
	var pos:String="x_mm" if axis=="X" else "y_mm"
	var free_key:String="free_ax_mm_s2" if axis=="X" else "free_ay_mm_s2"
	var start_v:float=40000.0 if axis=="X" else 0.0
	for i in range(n):
		var old:Dictionary=rows[i];var now:Dictionary=by_id[int(old.id)]
		if absf(float(now[key])-start_v-common*0.2)>0.000001 or absf(float(now[pos])-float(old[pos])-start_v*0.2-common*0.02)>0.000001:return false
		prefix+=int(old.mass_kg)*(float(old[free_key])-common)*direction/1000.0
		if i<n-1:
			var expected:float=prefix;var found:bool=false
			for edge in out.intervals[0].reactions:
				if mini(int(edge.a_id),int(edge.b_id))==n-i-1 and maxi(int(edge.a_id),int(edge.b_id))==n-i:
					found=str(edge.axis)==key and expected>0.0 and absf(float(edge.force_n)-expected)<0.000001
			if not found:return false
	if absf(prefix)>0.000001 or absf(float(out.dissipated_j))>0.000001 or absf(float(out.reaction_work_j))>0.00001:return false
	if var_to_bytes(rows)!=original:return false
	rows.reverse()
	return var_to_bytes(F.step(rows,false,true,true,true))==var_to_bytes(out)

func check_accelerated_graphs()->Dictionary:
	var cases:int=0;var passed:int=0
	for n in [3,24]:
		for direction in [-1,1]:
			for scale in [1000,2000,4000]:
				for mixed in [false,true]:
					var ok:bool=chain_case(n,"X",direction,scale,mixed)
					cases+=1
					if ok:passed+=1
					else:failures.append("accelerated longitudinal chain "+str([n,direction,scale,mixed]))
	# The fixed lateral centre corridor admits a three-car chain,
	# not 24 side-by-side bodies. Exercise both signs and mixed masses.
	for direction in [-1,1]:
		for scale in [1000,2000,4000]:
			for mixed in [false,true]:
				var ok:bool=chain_case(3,"Y",direction,scale,mixed)
				cases+=1
				if ok:passed+=1
				else:failures.append("accelerated lateral chain "+str([direction,scale,mixed]))
	ck(cases==36 and passed==cases,"complete accelerated chain matrix")
	# Orthogonal three-body graph: A touches B longitudinally and C
	# laterally. C is offset behind A, so B/C are separated by
	# 6000 mm longitudinally and do not introduce a corner constraint.
	var mixed_graph:Array=[actor(1,700,0,0,40000,0,2000,1000),actor(2,700,5000,0,40000,0,-2000,0),actor(3,700,-1000,1800,40000,0,0,-1000)]
	var h:Dictionary=F.step(mixed_graph,false,true,true,true)
	ck(h.status=="CONTACT","accelerated orthogonal graph "+str(h.status))
	if h.status=="CONTACT":
		ck(h.events.is_empty() and h.intervals.size()==1 and h.intervals[0].reactions.size()==2,"two simultaneous orthogonal reactions")
		var fx:float=0.0;var fy:float=0.0
		for edge in h.intervals[0].reactions:
			if edge.axis=="vx_mm_s":fx+=float(edge.force_n)
			else:fy+=float(edge.force_n)
		ck(absf(fx-1400.0)<0.000001 and absf(fy-700.0)<0.000001,"orthogonal analytical forces")
		ck(absf(float(h.actors[0].vx_mm_s)-40000.0)<0.000001 and absf(float(h.actors[0].vy_mm_s))<0.000001 and absf(float(h.reaction_work_j))<0.00001,"orthogonal constrained acceleration")
		mixed_graph.reverse()
		ck(var_to_bytes(F.step(mixed_graph,false,true,true,true))==var_to_bytes(h),"orthogonal order determinism")
	# 24 actual touching cars across several ticks: sustained force,
	# release, and reactivation. Analytical three-phase oracle uses
	# only equal masses and two groups of equal free acceleration.
	var rows:Array=[]
	for i in range(24):rows.append(actor(i+1,700,i*5000.0,0,40000,0,1000 if i<12 else -1000,0))
	var sustained:bool=true
	for tick in range(10):
		var out:Dictionary=F.step(rows,tick>0,true,true,true)
		if out.status!="CONTACT":sustained=false;break
		if not out.events.is_empty() or out.intervals.size()!=1 or out.intervals[0].reactions.size()!=23:sustained=false;break
		for i in range(24):
			if absf(float(out.actors[i].vx_mm_s)-40000.0)>0.000001 or absf(float(out.actors[i].x_mm)-(i*5000.0+(tick+1)*8000.0))>0.000001:sustained=false
		rows=bytes_to_var(var_to_bytes(out.actors))
		if not sustained:break
	ck(sustained,"24-car ten-tick compressed chain")
	if sustained:
		# Open a 40 mm gap between the groups without tension.
		for i in range(24):rows[i].free_ax_mm_s2=-1000.0 if i<12 else 1000.0
		h=F.step(rows,true,true,true,true)
		ck(h.status=="NO_CONTACT","24-car chain release "+str(h.status))
		if h.status=="NO_CONTACT":
			ck(h.events.is_empty() and absf(float(h.actors[12].x_mm)-float(h.actors[11].x_mm)-5040.0)<0.000001,"exact released gap")
			rows=bytes_to_var(var_to_bytes(h.actors))
			# Close again. Relative initial speed +400 mm/s and
			# relative acceleration -8000 mm/s2 give the positive
			# root (400+sqrt(800000))/8000 = 0.1618... seconds.
			for i in range(24):rows[i].free_ax_mm_s2=4000.0 if i<12 else -4000.0
			var saved:PackedByteArray=var_to_bytes(rows)
			h=F.step(rows,true,true,true,true)
			ck(h.status=="CONTACT","24-car accelerated reactivation "+str(h.status))
			if h.status=="CONTACT":
				var t:float=(400.0+sqrt(800000.0))/8000.0
				var approach:float=8000.0*t-400.0
				# Reduced mass of the two 8400 kg groups = 4200 kg.
				var expected:float=0.5*4200.0*approach*approach/1000000.0
				ck(h.events.size()==1 and absf(float(h.events[0].time_s)-t)<0.000000001,"analytic reactivation chronology")
				ck(absf(float(h.dissipated_j)-expected)<0.00001,"analytic 24-car impact loss")
				var joined:bool=true
				for i in range(24):
					joined=joined and absf(float(h.actors[i].vx_mm_s)-40000.0)<0.000001
					if i>0:joined=joined and absf(float(h.actors[i].x_mm)-float(h.actors[i-1].x_mm)-5000.0)<0.000001
				ck(joined,"24-car post-impact sustained convergence")
				ck(var_to_bytes(F.step(bytes_to_var(saved),true,true,true,true))==var_to_bytes(h),"24-car binary input replay")
			ck(var_to_bytes(rows)==saved,"reactivation input immutable")
	return {"cases":cases,"passed":passed}

func run()->void:
	var graph_report:Dictionary=check_accelerated_graphs()
	var free:Array=[actor(1,700,0,0,30000,0,10000,1000),actor(2,700,100000,0,30000,0,-10000,-1000)]
	var h:Dictionary=F.step(free)
	ck(h.status=="NO_CONTACT","free acceleration")
	if h.status=="NO_CONTACT":
		ck(absf(float(h.actors[0].x_mm)-6200.0)<0.000001 and absf(float(h.actors[0].y_mm)-20.0)<0.000001,"exact free trajectory")
		ck(h.events.is_empty() and absf(float(h.reaction_work_j))<0.00001,"no phantom reactions")
	var lateral:Array=[actor(1,700,0,-1000,40000,0,0,4000),actor(2,700,0,1000,40000,0,0,-4000)]
	# gap 200 mm; closing acceleration 8000 mm/s2; t=sqrt(0.05)>0.2, so miss.
	ck(F.step(lateral).status=="NO_CONTACT","accelerated lateral near miss")
	lateral[0].y_mm=-950.0;lateral[1].y_mm=950.0
	var saved:PackedByteArray=var_to_bytes(lateral)
	h=F.step(lateral)
	ck(h.status=="CONTACT","accelerated lateral impact "+str(h.status))
	if h.status=="CONTACT":
		var t:float=sqrt(100.0/4000.0)
		ck(h.events.size()==1 and absf(float(h.events[0].time_s)-t)<0.000000000001,"quadratic impact time")
		ck(absf(float(h.dissipated_j)-280.0)<0.00001,"analytic impact energy")
		ck(absf(float(h.actors[0].vy_mm_s))<0.000001 and absf(float(h.actors[1].vy_mm_s))<0.000001,"sustained lateral convergence")
		ck(absf(float(h.actors[1].y_mm)-float(h.actors[0].y_mm)-1800.0)<0.000001,"no side penetration")
		ck(h.intervals[-1].reactions.size()==1 and absf(float(h.intervals[-1].reactions[0].force_n)-2800.0)<0.000001,"analytic sustained reaction")
	ck(var_to_bytes(lateral)==saved,"immutable inputs")
	var same:Array=[lateral[1],lateral[0]]
	ck(var_to_bytes(F.step(same))==var_to_bytes(h),"canonical input order")
	var release:Array=[actor(1,700,0,0,40000,0,0,-1000),actor(2,700,0,1800,40000,0,0,1000)]
	h=F.step(release)
	ck(h.status=="NO_CONTACT" and h.events.is_empty(),"separating acceleration no tension")
	if h.status=="NO_CONTACT":ck(absf(float(h.actors[1].y_mm)-float(h.actors[0].y_mm)-1840.0)<0.000001,"separating exact gap")
	var coast:Array=[actor(1,700,0,0,50000,0,0,0),actor(2,700,6000,0,40000,0,0,0),actor(3,700,11500,0,40000,0,0,0)]
	var ref:Dictionary=M.step(coast)
	h=F.step(coast)
	ck(h.status=="CONTACT" and ref.status=="CONTACT","zero-force multibody equivalence")
	if h.status=="CONTACT" and ref.status=="CONTACT":
		ck(h.events.size()==ref.events.size() and absf(float(h.dissipated_j)-float(ref.dissipated_j))<0.00001,"zero-force chronology and energy")
		for i in range(3):
			for key in ["x_mm","y_mm","vx_mm_s","vy_mm_s"]:
				ck(absf(float(h.actors[i][key])-float(ref.actors[i][key]))<0.000001,"zero-force state "+key)
	# Active side force ceases when the rectangles slide past their ends.
	var slide:Array=[actor(1,700,0,0,30000,0,0,1000),actor(2,700,4500,1800,40000,0,0,-1000)]
	h=F.step(slide)
	ck(h.status=="CONTACT","tangential exit releases normal reaction "+str(h.status))
	if h.status=="CONTACT":
		ck(h.intervals.size()>=2 and h.intervals[0].reactions.size()==1 and h.intervals[-1].reactions.is_empty(),"reaction released at face exit")
		ck(absf(float(h.intervals[0].end_s)-0.05)<0.000000000001,"exact face exit time")
		ck(absf(float(h.actors[0].vy_mm_s)-150.0)<0.000001,"free acceleration after release")
	var corner:Array=[actor(1,700,0,0,45000,0,0,1000),actor(2,700,5000,1800,35000,0,0,-1000)]
	ck(F.step(corner).status=="UNSUPPORTED_CORNER_NORMAL","accelerated corner fails explicitly")
	ck(F.step([actor(1,700,0,0,40000,0,0,0),actor(2,700,0,1799,40000,0,0,0)]).status=="INITIAL_PENETRATION","initial overlap rejected")
	# E4B1: longitudinal velocity bounds as chronological external
	# reactions, independent from the previous strict reject path.
	var stop:Array=[actor(1,700,0,0,1000,0,-10000,0),actor(2,700,100000,0,40000,0,0,0)]
	var stop_bytes:PackedByteArray=var_to_bytes(stop)
	ck(F.step(stop).status=="UNSUPPORTED_SPEED_BOUNDARY","legacy strict domain preserved")
	h=F.step(stop,false,true)
	ck(h.status=="NO_CONTACT","bounded braking stop "+str(h.status))
	if h.status=="NO_CONTACT":
		ck(absf(float(h.actors[0].x_mm)-50.0)<0.000001 and float(h.actors[0].vx_mm_s)==0.0,"analytic stop displacement and velocity")
		ck(h.boundary_hits.size()==1 and absf(float(h.boundary_hits[0].time_s)-0.1)<0.000000000001,"stop occurs inside tick")
		ck(absf(float(h.boundary_work_j))<0.000001 and absf(float(h.boundary_ix_ns)-700.0)<0.000001,"stationary reaction impulse without work")
		ck(h.intervals.size()==2 and absf(float(h.intervals[-1].boundary_forces_n[1])-7000.0)<0.000001,"sustained nonreverse reaction")
	ck(var_to_bytes(stop)==stop_bytes,"bounded input immutable")
	var cap:Array=[actor(1,700,0,0,105000,0,10000,0),actor(2,700,100000,0,40000,0,0,0)]
	h=F.step(cap,false,true)
	ck(h.status=="NO_CONTACT","maximum speed event "+str(h.status))
	if h.status=="NO_CONTACT":
		ck(absf(float(h.actors[0].x_mm)-21150.0)<0.000001 and float(h.actors[0].vx_mm_s)==106000.0,"analytic cap displacement")
		ck(absf(float(h.boundary_work_j)+74200.0)<0.00001 and absf(float(h.boundary_ix_ns)+700.0)<0.000001,"governor external work and impulse")
		ck(h.boundary_hits.size()==1 and absf(float(h.boundary_hits[0].time_s)-0.1)<0.000000000001,"cap event chronology")
	# A touching stopped pair with asymmetric inward free acceleration
	# needs coupled normal and boundary reactions, not a sequential clip.
	var held:Array=[actor(1,700,0,0,0,0,1000,0),actor(2,700,5000,0,0,0,-3000,0)]
	h=F.step(held,false,true)
	ck(h.status=="CONTACT","coupled zero-speed face "+str(h.status))
	if h.status=="CONTACT":
		ck(absf(float(h.actors[0].vx_mm_s))<0.000001 and absf(float(h.actors[1].vx_mm_s))<0.000001,"both actors remain stopped")
		ck(absf(float(h.boundary_ix_ns)-280.0)<0.000001 and absf(float(h.boundary_work_j))<0.00001,"coupled reaction external balance")
		ck(absf(float(h.intervals[0].reactions[0].force_n)-700.0)<0.000001,"coupled contact force")
		ck(not h.intervals[0].boundary_forces_n.has(1) and absf(float(h.intervals[0].boundary_forces_n.get(2,0.0))-1400.0)<0.000001,"no redundant rear stop reaction")
		var perm:Array=[held[1],held[0]]
		ck(var_to_bytes(F.step(perm,false,true))==var_to_bytes(h),"bounded canonical input order")
	# The upper bound mirrors the stop: a governor on the rear actor
	# must not create a redundant opposing governor on the front actor.
	var capped_pair:Array=[actor(2,700,0,0,106000,0,3000,0),actor(1,700,5000,0,106000,0,-1000,0)]
	h=F.step(capped_pair,false,true)
	ck(h.status=="CONTACT","coupled maximum-speed face "+str(h.status))
	if h.status=="CONTACT":
		ck(h.intervals[0].reactions.size()==1 and absf(float(h.intervals[0].reactions[0].force_n)-700.0)<0.000001,"upper-bound canonical contact force")
		ck(not h.intervals[0].boundary_forces_n.has(1) and absf(float(h.intervals[0].boundary_forces_n.get(2,0.0))+1400.0)<0.000001,"no redundant front governor")
		ck(absf(float(h.boundary_work_j)+29680.0)<0.00001 and absf(float(h.boundary_ix_ns)+280.0)<0.000001,"upper-bound external energy and impulse")
	# Three stopped cars, with IDs deliberately unrelated to physical order.
	# 700 N from the driven rear to the middle; the last has no load
	# from the middle because its own braking is balanced at its boundary.
	var chain:Array=[actor(9,700,0,0,0,0,1000,0),actor(2,700,5000,0,0,0,-3000,0),actor(5,700,10000,0,0,0,-1000,0)]
	h=F.step(chain,false,true)
	ck(h.status=="CONTACT","canonical three-car stop chain "+str(h.status))
	if h.status=="CONTACT":
		var interval:Dictionary=h.intervals[0]
		var upstream:float=0.0;var downstream:float=0.0
		for reaction in interval.reactions:
			if int(reaction.a_id)==5 or int(reaction.b_id)==5:downstream+=float(reaction.force_n)
			else:upstream+=float(reaction.force_n)
		ck(absf(upstream-700.0)<0.000001 and absf(downstream)<0.000001,"chain no fictitious downstream compression")
		ck(not interval.boundary_forces_n.has(9) and absf(float(interval.boundary_forces_n.get(2,0.0))-1400.0)<0.000001 and absf(float(interval.boundary_forces_n.get(5,0.0))-700.0)<0.000001,"chain independent external reactions")
		ck(absf(float(h.boundary_ix_ns)-420.0)<0.000001 and absf(float(h.boundary_work_j))<0.00001,"chain external balance")
		var permutation:Array=[chain[2],chain[0],chain[1]]
		ck(var_to_bytes(F.step(permutation,false,true))==var_to_bytes(h),"chain input permutation parity")
	# Preserve actual compressive transmission when the middle is driven.
	var loaded:Array=[actor(9,700,0,0,0,0,1000,0),actor(2,700,5000,0,0,0,2000,0),actor(5,700,10000,0,0,0,-4000,0)]
	h=F.step(loaded,false,true)
	ck(h.status=="CONTACT","loaded three-car stop chain "+str(h.status))
	if h.status=="CONTACT":
		var total:float=0.0
		for reaction in h.intervals[0].reactions:total+=float(reaction.force_n)
		ck(h.intervals[0].reactions.size()==2 and absf(total-2800.0)<0.000001,"true compression preserved through driven middle")
		ck(absf(float(h.intervals[0].boundary_forces_n.get(9,0.0)))<0.000001 and absf(float(h.intervals[0].boundary_forces_n.get(2,0.0)))<0.000001 and absf(float(h.intervals[0].boundary_forces_n.get(5,0.0))-700.0)<0.000001,"loaded chain boundary remains physical")
	# E4B2: ideal lateral centre boundary, not actual barrier geometry.
	var wall_hit:Array=[actor(1,700,0,2100,40000,1000,0,0),actor(2,700,100000,0,40000,0,0,0)]
	var wall_before:PackedByteArray=var_to_bytes(wall_hit)
	h=F.step(wall_hit,false,true,true)
	ck(h.status=="CONTACT","lateral boundary impact "+str(h.status))
	if h.status=="CONTACT":
		ck(h.events.size()==1 and absf(float(h.events[0].time_s)-0.1)<0.000000000001,"exact wall impact time")
		ck(absf(float(h.actors[0].y_mm)-2200.0)<0.000001 and absf(float(h.actors[0].vy_mm_s))<0.000001,"no lateral overshoot")
		ck(absf(float(h.wall_iy_ns)+700.0)<0.000001 and absf(float(h.dissipated_j)-350.0)<0.00001,"external wall impulse and energy loss")
		ck(h.events[0].impulses.is_empty() and h.events[0].wall_impulses.size()==1,"wall not counted as car collision")
		ck(absf(float(h.wall_impact_work_j)+350.0)<0.00001,"isolated wall impact work")
	ck(var_to_bytes(wall_hit)==wall_before,"wall input immutable")
	var pushed:Array=[actor(1,700,0,400,40000,0,0,2000),actor(2,700,0,2200,40000,0,0,1000)]
	h=F.step(pushed,false,true,true)
	ck(h.status=="CONTACT","coupled sustained wall contact "+str(h.status))
	if h.status=="CONTACT":
		ck(h.events.is_empty() and absf(float(h.intervals[0].reactions[0].force_n)-1400.0)<0.000001,"sustained car contact force")
		ck(absf(float(h.intervals[0].wall_forces_n[2])+2100.0)<0.000001,"sustained external wall reaction")
		ck(absf(float(h.wall_iy_ns)+420.0)<0.000001 and absf(float(h.wall_reaction_work_j))<0.00001,"sustained wall zero work")
		ck(absf(float(h.actors[0].y_mm)-400.0)<0.000001 and absf(float(h.actors[1].y_mm)-2200.0)<0.000001,"coupled wall clearance")
	var strike:Array=[actor(1,700,0,300,40000,1000,0,0),actor(2,700,0,2200,40000,0,0,0)]
	h=F.step(strike,false,true,true)
	ck(h.status=="CONTACT","simultaneous car-wall impact "+str(h.status))
	if h.status=="CONTACT":
		ck(h.events.size()==1 and absf(float(h.events[0].time_s)-0.1)<0.000000000001 and h.events[0].impulses.size()==1 and h.events[0].wall_impulses.size()==1,"joint event not sequential correction")
		ck(absf(float(h.wall_iy_ns)+700.0)<0.000001 and absf(float(h.dissipated_j)-350.0)<0.00001,"joint momentum and energy")
		ck(absf(float(h.actors[0].vy_mm_s))<0.000001 and absf(float(h.actors[1].vy_mm_s))<0.000001,"joint convergence")
		var permutation:Array=[strike[1],strike[0]]
		ck(var_to_bytes(F.step(permutation,false,true,true))==var_to_bytes(h),"joint order parity")
	var departure:Array=[actor(1,700,0,-2200,40000,0,0,1000),actor(2,700,100000,0,40000,0,0,0)]
	h=F.step(departure,false,true,true)
	ck(h.status=="NO_CONTACT" and absf(float(h.actors[0].y_mm)+2180.0)<0.000001 and h.intervals[0].wall_forces_n.is_empty(),"wall release without attraction")
	ck(F.step([actor(1,700,0,2201,40000,0,0,0),actor(2,700,100000,0,40000,0,0,0)],false,true,true).status=="INITIAL_TRACK_BOUNDARY_VIOLATION","initial exterior rejected")
	var both:Array=[actor(1,700,0,2200,0,0,-1000,2000),actor(2,700,100000,0,40000,0,0,0)]
	h=F.step(both,false,true,true)
	ck(h.status=="CONTACT","both-axis boundaries "+str(h.status))
	if h.status=="CONTACT":
		ck(absf(float(h.boundary_ix_ns)-140.0)<0.000001 and absf(float(h.wall_iy_ns)+280.0)<0.000001,"both-axis external impulse")
		ck(absf(float(h.boundary_work_j))+absf(float(h.wall_reaction_work_j))<0.00001,"stationary both-axis work")
	# E4B3B: separate lateral actuator speed limit.
	var lateral_cap:Array=[actor(1,700,0,0,40000,1300,0,1000),actor(2,700,100000,0,40000,0,0,0)]
	ck(F.step(lateral_cap,false,true,true).status=="UNSUPPORTED_SPEED_BOUNDARY","previous strict lateral speed rejection")
	h=F.step(lateral_cap,false,true,true,true)
	ck(h.status=="NO_CONTACT","positive lateral speed event "+str(h.status))
	if h.status=="NO_CONTACT":
		ck(h.events.is_empty() and h.lateral_limit_hits.size()==1 and absf(float(h.lateral_limit_hits[0].time_s)-0.1)<0.000000000001,"lateral cap event chronology")
		ck(absf(float(h.actors[0].y_mm)-275.0)<0.000001 and float(h.actors[0].vy_mm_s)==1400.0,"piecewise lateral motion")
		ck(absf(float(h.lateral_limit_work_j)+98.0)<0.00001 and absf(float(h.lateral_limit_iy_ns)+70.0)<0.000001,"lateral governor work and impulse")
		ck(absf(float(h.wall_iy_ns))<0.000001 and absf(float(h.ledger[1].contact_work_j))<0.00001,"governor not wall or internal contact")
	var capped_contact:Array=[actor(8,700,0,-1000,40000,1400,0,2000),actor(2,700,0,800,40000,1400,0,-1000)]
	h=F.step(capped_contact,false,true,true,true)
	ck(h.status=="CONTACT","coupled lateral cap and face "+str(h.status))
	if h.status=="CONTACT":
		ck(absf(float(h.intervals[0].reactions[0].force_n)-700.0)<0.000001,"canonical lateral contact reaction")
		ck(absf(float(h.intervals[0].lateral_limit_forces_n.get(8,0.0))+700.0)<0.000001 and absf(float(h.intervals[0].lateral_limit_forces_n.get(2,0.0)))<0.000001,"no redundant lateral governor")
		ck(absf(float(h.lateral_limit_work_j)+196.0)<0.00001 and absf(float(h.lateral_limit_iy_ns)+140.0)<0.000001,"coupled lateral work balance")
		ck(absf(float(h.actors[0].vy_mm_s)-1400.0)<0.000001 and absf(float(h.actors[1].vy_mm_s)-1400.0)<0.000001,"coupled cap feasible")
		var perm:Array=[capped_contact[1],capped_contact[0]]
		ck(var_to_bytes(F.step(perm,false,true,true,true))==var_to_bytes(h),"lateral cap input order")
	var cap_wall:Array=[actor(1,700,0,2000,40000,1300,0,1000),actor(2,700,100000,0,40000,0,0,0)]
	h=F.step(cap_wall,false,true,true,true)
	ck(h.status=="CONTACT","cap followed by wall impact "+str(h.status))
	if h.status=="CONTACT":
		ck(h.lateral_limit_hits.size()==1 and h.events.size()==1 and float(h.lateral_limit_hits[0].time_s)<float(h.events[0].time_s),"cap then wall chronological")
		ck(absf(float(h.events[0].time_s)-(0.1+65.0/1400.0))<0.000000000001,"analytic wall after cap time")
		ck(absf(float(h.actors[0].y_mm)-2200.0)<0.000001 and absf(float(h.actors[0].vy_mm_s))<0.000001,"wall stops capped actor")
	var cap_cases:int=0;var cap_pass:int=0
	for mass in [641,700,787]:
		for direction in [-1,1]:
			for speed in [1000,1200,1300]:
				for accel in [2500,4000]:
					var data:Array=[actor(1,mass,0,0,40000,direction*speed,0,direction*accel),actor(2,700,100000,0,40000,0,0,0)]
					var out:Dictionary=F.step(data,false,true,true,true)
					var ok:bool=out.status=="NO_CONTACT"
					if ok:
						var t:float=float(1400-speed)/accel
						var dist:float=speed*t+0.5*accel*t*t+1400.0*(0.2-t)
						var impulse:float=mass*accel*(0.2-t)/1000.0
						ok=out.lateral_limit_hits.size()==1 and absf(float(out.lateral_limit_hits[0].time_s)-t)<0.000000000001
						ok=ok and absf(float(out.actors[0].y_mm)-direction*dist)<0.000001 and absf(float(out.actors[0].vy_mm_s)-direction*1400.0)<0.000001
						ok=ok and absf(float(out.lateral_limit_iy_ns)+direction*impulse)<0.000001 and absf(float(out.lateral_limit_work_j)+impulse*1.4)<0.00001
						data.reverse();ok=ok and var_to_bytes(F.step(data,false,true,true,true))==var_to_bytes(out)
					cap_cases+=1
					if ok:cap_pass+=1
					else:failures.append("lateral cap matrix "+str([mass,direction,speed,accel,out.status]))
	ck(cap_cases==36 and cap_pass==cap_cases,"complete lateral speed parameter matrix")
	var wall_cases:int=0;var wall_pass:int=0
	for mass in [641,700,787]:
		for direction in [-1,1]:
			for speed in [500,1000,1200]:
				for accel in [0,1000]:
					var data:Array=[actor(1,mass,0,direction*2150.0,40000,direction*speed,0,direction*accel),actor(2,700,100000,0,40000,0,0,0)]
					var out:Dictionary=F.step(data,false,true,true)
					var ok:bool=out.status=="CONTACT"
					if ok:
						var t:float=100.0/(speed+sqrt(float(speed*speed+100*accel)))
						var hit_speed:float=speed+accel*t
						ok=out.events.size()==1 and absf(float(out.events[0].time_s)-t)<0.000000000001
						ok=ok and absf(float(out.dissipated_j)-0.5*mass*hit_speed*hit_speed/1000000.0)<0.00001
						ok=ok and absf(float(out.wall_iy_ns)+direction*mass*(speed+accel*0.2)/1000.0)<0.000001
						ok=ok and absf(float(out.actors[0].y_mm)-direction*2200.0)<0.000001 and absf(float(out.actors[0].vy_mm_s))<0.000001
					wall_cases+=1
					if ok:wall_pass+=1
					else:failures.append("wall matrix "+str([mass,direction,speed,accel,out.status]))
	ck(wall_cases==36 and wall_pass==wall_cases,"complete wall parameter matrix")
	# E4C2B: equal positive/negative mechanical work cannot disappear
	# just because the endpoint displacement and net work are zero.
	var reversal_cases:int=0;var reversal_pass:int=0
	for mass in [641,700,787]:
		for direction in [-1,1]:
			for speed in [200,500,700]:
				var rows:Array=[actor(1,mass,0,0,40000,-direction*speed,0,direction*speed*10),actor(2,700,100000,0,40000,0,0,0)]
				var out:Dictionary=F.step(rows,false,true,true,true)
				var ok:bool=out.status=="NO_CONTACT"
				if ok:
					var l:Dictionary=out.ledger[1]
					var expected:float=0.5*mass*speed*speed/1000000.0
					ok=absf(float(out.actors[0].y_mm))<0.000001 and absf(float(l.external_y_work_j))<0.00001
					ok=ok and absf(float(l.lateral_path_mm)-speed*0.1)<0.000001 and absf(float(l.lateral_input_j)-expected)<0.00001 and absf(float(l.lateral_removed_j)-expected)<0.00001
					rows.reverse();ok=ok and var_to_bytes(out)==var_to_bytes(F.step(rows,false,true,true,true))
				reversal_cases+=1
				if ok:reversal_pass+=1
				else:failures.append("gross reversal matrix "+str([mass,direction,speed,out.status]))
	ck(reversal_cases==18 and reversal_pass==reversal_cases,"complete gross lateral reversal matrix")
	# The wall impulse removes kinetic energy but must not be assigned
	# to the free actuator. Constant 1000 mm/s hits at 0.1 s.
	var pure_wall:Array=[actor(1,700,0,2100,40000,1000,0,0),actor(2,700,100000,0,40000,0,0,0)]
	h=F.step(pure_wall,false,true,true,true)
	ck(h.status=="CONTACT","gross work isolated wall "+str(h.status))
	if h.status=="CONTACT":
		ck(absf(float(h.ledger[1].lateral_path_mm)-100.0)<0.000001 and float(h.ledger[1].lateral_input_j)==0.0 and float(h.ledger[1].lateral_removed_j)==0.0 and absf(float(h.dissipated_j)-350.0)<0.00001,"wall energy excluded from actuator")
	var cases:int=0;var passed:int=0;var max_error:float=0.0;var max_force:float=0.0
	for ma in [641,700,787]:
		for mb in [641,700,787]:
			for axis in ["X","Y"]:
				for direction in [-1,1]:
					for accel in [1000,2000,4000]:
						# Equal starting velocity, touching face, asymmetric
						# masses and convergent force; independent common a.
						var rows:Array=[]
						if axis=="X":
							rows=[actor(1,ma,0,0,40000,0,direction*accel,0),actor(2,mb,direction*5000.0,0,40000,0,-direction*accel,0)]
						else:
							rows=[actor(1,ma,0,0,40000,0,0,direction*accel),actor(2,mb,0,direction*1800.0,40000,0,0,-direction*accel)]
						var out:Dictionary=F.step(rows);var ok:bool=out.status=="CONTACT"
						if ok:
							var common:float=float(direction*accel*(ma-mb))/(ma+mb)
							var key:String="vx_mm_s" if axis=="X" else "vy_mm_s"
							var target:float=(40000.0 if axis=="X" else 0.0)+common*0.2
							ok=out.events.is_empty() and out.intervals.size()==1 and out.intervals[0].reactions.size()==1
							ok=ok and absf(float(out.actors[0][key])-target)<0.000001 and absf(float(out.actors[1][key])-target)<0.000001
							var force:float=2.0*float(ma)*mb/(ma+mb)*accel/1000.0
							if out.intervals[0].reactions.size()==1:ok=ok and absf(float(out.intervals[0].reactions[0].force_n)-force)<0.000001
							max_error=maxf(max_error,float(out.max_actor_energy_error_j));max_force=maxf(max_force,float(out.max_force_kkt_residual_mm_s2))
							ok=ok and absf(float(out.reaction_work_j))<0.00001 and absf(float(out.dissipated_j))<0.000001
							rows.reverse();ok=ok and var_to_bytes(out)==var_to_bytes(F.step(rows))
						cases+=1
						if ok:passed+=1
						else:failures.append("matrix "+str([ma,mb,axis,direction,accel,out.status]))
	ck(cases==108 and passed==cases,"complete accelerated contact matrix")
	print("HYPER30651_PLANAR_FORCED "+JSON.stringify({"checks":checks,"parameter_cases":cases,"parameter_pass":passed,"wall_parameter_cases":wall_cases,"wall_parameter_pass":wall_pass,"lateral_cap_cases":cap_cases,"lateral_cap_pass":cap_pass,"reversal_cases":reversal_cases,"reversal_pass":reversal_pass,"accelerated_graph_cases":int(graph_report.cases),"accelerated_graph_pass":int(graph_report.passed),"max_actor_energy_error_j":max_error,"max_force_kkt_residual_mm_s2":max_force,"failures":failures,"scope":"isolated_binary64_planar_constant_forces","status":"PASS" if failures.is_empty() else "FAIL"}))
	quit(0 if failures.is_empty() else 1)
