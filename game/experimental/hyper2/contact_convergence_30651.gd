extends RefCounted
## D2D: explicit low-speed restitution regularization, experimental only.
## No changes to D2B or live race state. Dissipative impacts with small
## rebound modes become inelastic before geometric resolution is lost.
const B=preload("res://experimental/hyper2/contact_restitution_30651.gd")
const F=preload("res://experimental/hyper2/contact_forced_30651.gd")
const M=preload("res://experimental/hyper2/contact_multi_30651.gd")
const LOW_CLOSURE_MM_S:=50.0
# sqrt(2 * 80000 mm/s² * 1e-6 mm) = 0.4 mm/s.
# 0.5 mm/s is a conservative resolution margin for this oracle.
const LOW_REBOUND_MM_S:=0.5

static func effective_restitution(requested:int,max_pool_span:float)->int:
	if requested<=0 or requested>=1000:return requested
	if max_pool_span<=LOW_CLOSURE_MM_S+M.SPEED_EPS or max_pool_span*requested/1000.0<=LOW_REBOUND_MM_S+M.SPEED_EPS:return 0
	return requested

static func step(input:Array,restitution:int)->Dictionary:
	if restitution<0 or restitution>1000:return {"status":"INVALID_RESTITUTION"}
	if restitution==0 or restitution==1000:return B.step(input,restitution)
	return F.step_with_model(input,restitution,resolve)

static func resolve(rows:Array,lo:int,hi:int,restitution:int)->Dictionary:
	# Determine the largest speed span of the genuinely compressing pools.
	# Do not count separating neighbours that have not exchanged impulse.
	var scratch:Array=rows.duplicate(true)
	var compression:Array=M.resolve_component(scratch,lo,hi)
	if compression.is_empty():return {"status":"PASS","pools":[]}
	var span:float=0.0
	for pool in compression:
		var min_v:float=INF;var max_v:float=-INF
		for member in pool.members:
			min_v=minf(min_v,float(member.before_mm_s))
			max_v=maxf(max_v,float(member.before_mm_s))
		span=maxf(span,max_v-min_v)
	var effective:int=effective_restitution(restitution,span)
	# One law for the whole touching component; a high-energy coupled
	# collision is not selectively damped by a low-speed neighbouring edge.
	var result:Dictionary=B.resolve(rows,lo,hi,effective)
	if result.status!="PASS":return result
	for pool in result.pools:
		pool["requested_restitution_permille"]=restitution
		pool["effective_restitution_permille"]=effective
		pool["compression_span_mm_s"]=span
		pool["regularized"]=effective!=restitution
		# This is energy the requested law could return before any
		# reprojection, not measured additional loss vs a counterfactual.
		pool["suppressed_rebound_budget_j"]=float(pool.compression_loss_j)*pow(float(restitution)/1000.0,2.0) if effective!=restitution else 0.0
	return result
