// Experimental flat temporal BVH replay, not live race authority.
#define APEX_BVH_NO_MAIN
#include "../../native_sat_30651/bvh.cpp"
#include "../../native_sat_30651/refit.hpp"
#include <map>
#include <iomanip>
#define APEX_CCD_USE_EXISTING_KERNEL
#define APEX_CCD_NO_MAIN
namespace ccd {
#include "../../native_sat_30651/ccd.cpp"
#include "../../native_sat_30651/degenerate.hpp"
}
#include "hybrid_native.hpp"
namespace temporal {
hn::Stats hybrid_stats;
#ifdef APEX_HYBRID_R4
// The mode never decides contact or exclusion; it only selects a split point.
enum class HintMode{Bucket,Direct,Legacy};
HintMode hybrid_hint_mode=HintMode::Bucket;
#endif
#ifdef APEX_HYBRID_R3
hn::CacheCounts hybrid_cache_stats;
#endif
ccd::Hit hybrid_sweep(const ccd::SweepRow& in
#ifdef APEX_HYBRID_R3
 ,hn::SnapshotCache& cache,std::size_t i,std::size_t j
#endif
 ){
 auto m=in.motion;V z{};
 if(m.acc!=z)return {ccd::INVALID};
 auto x=hn::solve({m.a,m.b,m.o,m.v,m.wa,m.wb},in.begin,in.duration,hybrid_stats
#ifdef APEX_HYBRID_R3
 ,true,
#ifdef APEX_HYBRID_R4
 hybrid_hint_mode==HintMode::Direct?-1:-2,
#else
 -2,
#endif
 &cache,i,j
#endif
#ifdef APEX_HYBRID_R4
 ,hybrid_hint_mode==HintMode::Legacy?std::function<double()>([&](){
  ++hybrid_stats.legacy_calls;
  auto proposal=ccd::sweep(in);
  // Even legacy NO_CONTACT is only a missing hint, not proof.
  if(proposal.status==ccd::CONTACT_BRACKET||proposal.status==ccd::UNRESOLVED)
   return std::isfinite(proposal.lo)?proposal.lo:-1.;
  return -1.;
 }):std::function<double()>{}
#endif
 );
 return {x.status==hn::NO_CONTACT?ccd::NO_CONTACT:x.status==hn::CONTACT_BRACKET?ccd::CONTACT_BRACKET:ccd::UNRESOLVED,x.lo,x.hi,0,x.nodes};
}
constexpr double eps=1e-7;
constexpr double bracket_limit=2e-6;
struct Refinement {bool separated=false;int nodes=0,leaves=0;double margin=0;};
double l1(V a){return std::abs(a[0])+std::abs(a[1])+std::abs(a[2]);}
T pose(T a,double w,double t,V o,V v){
 double c=std::cos(w*t),s=std::sin(w*t);
 for(V& p:a)p={c*p[0]+s*p[2]+o[0]+v[0]*t,p[1]+o[1]+v[1]*t,-s*p[0]+c*p[2]+o[2]+v[2]*t};
 return a;
}
double margin(T a,T b,V v,double spin,double half,double guard_value){
 T ea,eb;for(int i=0;i<3;++i){ea[i]=sub(a[(i+1)%3],a[i]);eb[i]=sub(b[(i+1)%3],b[i]);}
 V na=cross(ea[0],ea[1]),nb=cross(eb[0],eb[1]);
 std::vector<V> axes{na,nb,{1,0,0},{0,1,0},{0,0,1}};
 for(V x:ea){axes.push_back(cross(na,x));for(V y:eb)axes.push_back(cross(x,y));}
 for(V y:eb)axes.push_back(cross(nb,y));
 double best=-inf;
 for(V raw:axes){double scale=l1(raw);if(scale<=1e-20||!std::isfinite(scale))continue;
  V n{raw[0]/scale,raw[1]/scale,raw[2]/scale};double al=inf,ah=-inf,bl=inf,bh=-inf;
  for(V p:a){double d=dot(p,n);al=std::min(al,d);ah=std::max(ah,d);}
  for(V p:b){double d=dot(p,n);bl=std::min(bl,d);bh=std::max(bh,d);}
  double speed=std::abs(dot(n,v))+(std::abs(n[0])+std::abs(n[2]))*spin;
  best=std::max(best,std::max(bl-ah,al-bh)-speed*half-guard_value);
 }return best;
}
Refinement refine(const Row& q,double duration){
 Refinement out;V z{0,0,0};
 if(!finite_v(q.o)||!finite_v(q.v)||!finite_v(q.acc)||!finite_v(q.wa)||!finite_v(q.wb)||!std::isfinite(duration)||duration<0||duration>0.2||q.acc!=z||q.wa[0]!=0||q.wa[2]!=0||q.wb[0]!=0||q.wb[2]!=0||std::max(std::abs(q.wa[1]),std::abs(q.wb[1]))*duration>0.5)return out;
 double ra=0,rb=0,scale=1;
 for(V p:q.a){if(!finite_v(p))return out;ra=std::max(ra,std::abs(p[0])+std::abs(p[2]));scale=std::max(scale,l1(p));}
 for(V p:q.b){if(!finite_v(p))return out;rb=std::max(rb,std::abs(p[0])+std::abs(p[2]));scale=std::max(scale,l1(p));}
 double spin=std::abs(q.wa[1])*ra+std::abs(q.wb[1])*rb;scale+=l1(q.o)+(l1(q.v)+spin)*duration;
 if(!std::isfinite(scale)||scale>100)return out;
 double guard_value=1e-12*scale,min_margin=inf;std::vector<std::array<double,2>> stack{{0,duration}};
 while(!stack.empty()){
  if(out.nodes>=4096)return out;
  auto interval=stack.back();stack.pop_back();double lo=interval[0],hi=interval[1],mid=(lo+hi)*0.5;++out.nodes;
  double g=margin(pose(q.a,q.wa[1],mid,z,z),pose(q.b,q.wb[1],mid,q.o,q.v),q.v,spin,(hi-lo)*0.5,guard_value);
  if(std::isfinite(g)&&g>0){++out.leaves;min_margin=std::min(min_margin,g);continue;}
  if(!std::isfinite(g)||hi-lo<=1e-14||mid<=lo||mid>=hi)return out;
  stack.push_back({mid,hi});stack.push_back({lo,mid});
 }
 out.separated=true;out.margin=min_margin;return out;
}
double box_radius(const Box& b){double squared=0;for(int i=0;i<3;++i){double e=std::max(std::abs(b[i]),std::abs(b[i+3]));squared+=e*e;}return std::sqrt(squared);}
V axis_angular(V w){return {std::sqrt(w[1]*w[1]+w[2]*w[2]),std::sqrt(w[0]*w[0]+w[2]*w[2]),std::sqrt(w[0]*w[0]+w[1]*w[1])};}
double lower_bound(const Box& a,const Box& b,V o,V vlo,V vhi,V aa,V ab,double duration,double ra,double rb){
 double lo=0,hi=duration;
 for(int i=0;i<3;++i){
  double extra=aa[i]*ra+ab[i]*rb;
  double g=b[i]+o[i]-a[i+3]-guard,c=extra-vlo[i];
  if(g>0){if(c<=0)return inf;lo=std::max(lo,g/c-eps);}else if(c<0)hi=std::min(hi,g/c+eps);
  if(lo>hi)return inf;
  g=a[i]-b[i+3]-o[i]-guard;c=extra+vhi[i];
  if(g>0){if(c<=0)return inf;lo=std::max(lo,g/c-eps);}else if(c<0)hi=std::min(hi,g/c+eps);
  if(lo>hi)return inf;
 }return std::max(0.0,lo);
}
struct Item{double lower;int a,b;std::uint64_t count;bool leaf;};
void push(std::vector<Item>& h,Item x){h.push_back(x);std::size_t i=h.size()-1;while(i>0){auto p=(i-1)/2;if(h[p].lower<=x.lower)break;h[i]=h[p];i=p;}h[i]=x;}
Item pop(std::vector<Item>& h){Item out=h[0],last=h.back();h.pop_back();if(h.empty())return out;std::size_t i=0;while(2*i+1<h.size()){auto c=2*i+1;if(c+1<h.size()&&h[c+1].lower<h[c].lower)++c;if(last.lower<=h[c].lower)break;h[i]=h[c];i=c;}h[i]=last;return out;}
struct Uncertainty{int a,b;double begin,end;ccd::Hit hit;Refinement refined;bool degenerate,applied;};
struct Outcome{
 std::string status="INVALID";double lo=0,hi=0,legacy=0,gap=0;
 std::uint64_t total=0,excluded=0,tested=0,visits=0,separated=0,unresolved=0,witnesses=0,refined=0,refinement_nodes=0,degenerate_tested=0;
 int seed_checks=0;bool seed_valid=false;Pair witness{-1,-1};std::vector<Uncertainty> raw;
 long long build_us=0,query_us=0;
};
Outcome search(const Input& q,const std::vector<Node>& topology_a,const std::vector<Node>& topology_b,Pair seed){
 Outcome r;
 auto now=[](){return std::chrono::steady_clock::now();};auto start=now();
 if(!finite_v(q.o)||!finite_v(q.v)||!finite_v(q.acc)||!finite_v(q.wa)||!finite_v(q.wb)||!std::isfinite(q.duration)||q.duration<0||q.duration>2||q.leaf<1||q.leaf>32||q.limit<1||q.limit>1000000)return r;
 double ra,rb;if(!prepare_mesh(q.a,q.allow,ra)||!prepare_mesh(q.b,q.allow,rb)){r.status="DEGENERATE_OR_INVALID";return r;}
 V end=add(q.v,mul(q.acc,q.duration));double wa=norm(q.wa),wb=norm(q.wb);
 double speed=std::max(norm(q.v),norm(end))+wa*ra+wb*rb,scale=ra+rb+norm(q.o)+speed*q.duration;
 if(!std::isfinite(scale)||scale>10000||std::max(wa,wb)*q.duration>10000)return r;
 V vlo,vhi;for(int i=0;i<3;++i){vlo[i]=std::min(q.v[i],end[i]);vhi[i]=std::max(q.v[i],end[i]);}
 V axa=axis_angular(q.wa),axb=axis_angular(q.wb),zero{0,0,0};
 auto aa=swept(q.a,zero,zero,zero,zero,0),bb=swept(q.b,zero,zero,zero,zero,0);
 std::vector<Node> a,b;
 if(!refit_tree(topology_a,aa,q.leaf,a)||!refit_tree(topology_b,bb,q.leaf,b)){r.status="INVALID_TOPOLOGY";return r;}
 std::vector<double> ar,br,al,bl;for(auto& n:a)ar.push_back(box_radius(n.box));for(auto& n:b)br.push_back(box_radius(n.box));for(auto& x:aa)al.push_back(box_radius(x));for(auto& x:bb)bl.push_back(box_radius(x));
#ifdef APEX_HYBRID_R3
 hn::SnapshotCache cache(q.a,q.b,q.o,q.v,q.wa,q.wb);
 hybrid_cache_stats={};
#endif
 r.build_us=std::chrono::duration_cast<std::chrono::microseconds>(now()-start).count();auto query_start=now();
 r.total=static_cast<std::uint64_t>(aa.size())*bb.size();double best=q.duration,earliest=inf,legacy=inf;
 auto motion=[&](int i,int j){return Row{q.a[i],q.b[j],q.o,q.v,q.acc,q.wa,q.wb,0,inf,0};};
 if(seed!=Pair{-1,-1}){
  if(seed.first<0||seed.second<0||static_cast<std::size_t>(seed.first)>=q.a.size()||static_cast<std::size_t>(seed.second)>=q.b.size()){r.status="INVALID_SEED";return r;}
  auto m=motion(seed.first,seed.second);
  if(ccd::valid_triangle(m.a)&&ccd::valid_triangle(m.b)){r.seed_checks=1;auto hit=hybrid_sweep({m,q.duration,0}
#ifdef APEX_HYBRID_R3
 ,cache,seed.first,seed.second
#endif
 );if(hit.status==ccd::CONTACT_BRACKET){best=hit.hi;earliest=legacy=hit.lo;r.witness=seed;r.seed_valid=true;}}
 }
 auto node_bound=[&](int i,int j){return lower_bound(a[i].box,b[j].box,q.o,vlo,vhi,axa,axb,best,ar[i],br[j]);};
 std::vector<Item> heap;push(heap,{node_bound(0,0),0,0,r.total,false});
 while(!heap.empty()){
  if(r.visits>=max_visits||heap.size()>250000){r.status="BUDGET_EXCEEDED";return r;}
  auto item=pop(heap);double lower=item.lower;++r.visits;
  if(lower>best){r.excluded+=item.count;for(auto& p:heap)r.excluded+=p.count;heap.clear();break;}
  int i=item.a,j=item.b;
  if(item.leaf){
   if(r.tested+static_cast<unsigned>(r.seed_checks)>=static_cast<unsigned>(q.limit)){r.status="BUDGET_EXCEEDED";return r;}
   auto m=motion(i,j);
   bool bad=!ccd::valid_triangle(m.a)||!ccd::valid_triangle(m.b);
   if(bad)++r.degenerate_tested;
   auto h=bad?ccd::sweep_degenerate({m,best,lower}):hybrid_sweep({m,best,lower}
#ifdef APEX_HYBRID_R3
 ,cache,i,j
#endif
 );++r.tested;
   if(h.status==ccd::NO_CONTACT)++r.separated;
   else if(h.status==ccd::UNRESOLVED){legacy=std::min(legacy,h.lo);Refinement re;bool applied=false;r.refinement_nodes+=re.nodes;r.raw.push_back({i,j,lower,best,h,re,bad,applied});
    if(applied){++r.separated;++r.refined;}else{++r.unresolved;earliest=std::min(earliest,h.lo);}}
   else if(h.status==ccd::CONTACT_BRACKET){++r.witnesses;earliest=std::min(earliest,h.lo);legacy=std::min(legacy,h.lo);if(r.witness.first<0||h.hi<best){best=h.hi;r.witness={i,j};}}
   else{r.status="NARROW_INVALID";return r;}
   continue;
  }
  const auto& l=a[i];const auto& h=b[j];bool la=l.left<0,lb=h.left<0;
  if(la&&lb){for(int x:l.ids)for(int y:h.ids){double bound=std::max(lower,lower_bound(aa[x],bb[y],q.o,vlo,vhi,axa,axb,best,al[x],bl[y]));if(bound>best)++r.excluded;else push(heap,{bound,x,y,1,true});}}
  else{
   std::array<Pair,2> children=(!la&&(lb||l.count>=h.count))?std::array<Pair,2>{{{l.left,j},{l.right,j}}}:std::array<Pair,2>{{{i,h.left},{i,h.right}}};
   for(auto p:children){auto count=static_cast<std::uint64_t>(a[p.first].count)*b[p.second].count;double bound=std::max(lower,node_bound(p.first,p.second));if(bound>best)r.excluded+=count;else push(heap,{bound,p.first,p.second,count,false});}
  }
 }
 if(r.excluded+r.tested!=r.total||r.separated+r.unresolved+r.witnesses!=r.tested||r.raw.size()!=r.unresolved+r.refined){r.status="ACCOUNTING_ERROR";return r;}
 r.status="NO_CONTACT";r.lo=r.hi=q.duration;r.legacy=std::isfinite(legacy)?std::min(legacy,best):q.duration;
 if(r.witness.first>=0){r.lo=std::min(earliest,best);r.hi=best;r.status=best-r.lo<bracket_limit?"CONTACT_BRACKET":"UNRESOLVED";auto m=motion(r.witness.first,r.witness.second);m.t=best;r.gap=sample(m);if(!hn::witness(hn::Prepared({m.a,m.b,m.o,m.v,m.wa,m.wb}),best)||!std::isfinite(r.gap)||r.gap>0){r.status="WITNESS_INVALID";return r;}}
 else if(std::isfinite(earliest)){r.status="UNRESOLVED";r.lo=earliest;}
#ifdef APEX_HYBRID_R3
 hybrid_cache_stats=cache.counts;
#endif
 r.query_us=std::chrono::duration_cast<std::chrono::microseconds>(now()-query_start).count();return r;
}
}
void require(bool v,const char* msg){if(!v)throw std::runtime_error(msg);}
std::vector<Node> read_topology(std::ifstream& f,std::size_t faces){
 auto n=integer(f,2*faces-1);require(n>0,"empty topology");std::vector<Node> out(n);
 for(auto& x:out){x.count=static_cast<int>(integer(f,faces));x.left=static_cast<int>(integer(f,n))-1;x.right=static_cast<int>(integer(f,n))-1;x.ids.resize(integer(f,4));for(int& id:x.ids)id=static_cast<int>(integer(f,faces-1));}
 return out;
}
void print_case(const temporal::Outcome& r,int weather,int index){
 std::cout<<std::setprecision(17)<<"APEX_NATIVE_TEMPORAL_CASE {\"weather\":\""<<(weather?"wet":"dry")<<"\",\"index\":"<<index<<",\"status\":\""<<r.status<<"\",\"lower_s\":"<<r.lo<<",\"upper_s\":"<<r.hi<<",\"legacy_lower_s\":"<<r.legacy<<",\"witness_pair\":["<<r.witness.first<<","<<r.witness.second<<"],\"witness_gap\":"<<r.gap<<",\"total\":"<<r.total<<",\"excluded\":"<<r.excluded<<",\"tested\":"<<r.tested<<",\"separated\":"<<r.separated<<",\"unresolved\":"<<r.unresolved<<",\"legacy_unresolved\":"<<r.raw.size()<<",\"refined_separated\":"<<r.refined<<",\"refinement_nodes\":"<<r.refinement_nodes<<",\"witnesses\":"<<r.witnesses<<",\"node_visits\":"<<r.visits<<",\"seed_checks\":"<<r.seed_checks<<",\"seed_valid\":"<<(r.seed_valid?"true":"false")<<",\"degenerate_tested\":"<<r.degenerate_tested<<",\"build_us\":"<<r.build_us<<",\"query_us\":"<<r.query_us<<",\"uncertain_pairs\":[";
 for(std::size_t i=0;i<r.raw.size();++i){auto& u=r.raw[i];if(i)std::cout<<",";std::cout<<"{\"pair\":["<<u.a<<","<<u.b<<"],\"begin_s\":"<<u.begin<<",\"end_s\":"<<u.end<<",\"lower_s\":"<<u.hit.lo<<",\"upper_s\":"<<u.hit.hi<<",\"nodes\":"<<u.hit.nodes<<",\"degenerate\":"<<(u.degenerate?"true":"false")<<",\"applied\":"<<(u.applied?"true":"false")<<",\"refinement_nodes\":"<<u.refined.nodes<<"}";}
 std::cout<<"]}\n";
}
