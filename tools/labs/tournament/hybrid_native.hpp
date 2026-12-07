#pragma once
// Experimental binary64 input / outward integer intervals. No live authority.
#include <boost/multiprecision/cpp_int.hpp>
#include <tight_inclusion/ccd.hpp>
#include <array>
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <limits>
#include <stdexcept>
#include <vector>
#ifdef APEX_HYBRID_R4
#include <chrono>
#include <functional>
#endif
#ifdef APEX_HYBRID_R5
#include <cfenv>
#endif
#ifdef APEX_HYBRID_R6
#if (defined(__x86_64__) || defined(__i386__)) && (defined(__GNUC__) || defined(__clang__))
#include <immintrin.h>
#define APEX_HYBRID_X86_SIMD 1
#endif
#endif
#ifdef APEX_HYBRID_R3
#include <memory>
#endif
namespace hn {
using Z=boost::multiprecision::number<boost::multiprecision::cpp_int_backend<>,boost::multiprecision::et_off>;
using V=std::array<double,3>;using T=std::array<V,3>;
const Z S=Z(1)<<80;
struct I {Z lo,hi;};
I point(Z x){return {x,x};}
Z floorq(Z x,const Z& d){if(x>=0)return x/d;return -((-x+d-1)/d);}
Z ceilq(Z x,const Z& d){return -floorq(-x,d);}
I enc(double x){
 if(!std::isfinite(x))throw std::runtime_error("nonfinite");
 std::uint64_t bits;std::memcpy(&bits,&x,8);int e=int((bits>>52)&2047);
 Z n=(bits&((std::uint64_t(1)<<52)-1))+(e?(std::uint64_t(1)<<52):0);
 if(bits>>63)n=-n;
 int k=(e?e-1023:-1022)-52+80;
 if(k>=0)return point(n<<k);
 Z d=Z(1)<<(-k);return {floorq(n,d),ceilq(n,d)};
}
I add(I a,I b){return {a.lo+b.lo,a.hi+b.hi};}
I neg(I a){return {-a.hi,-a.lo};}
I sub(I a,I b){return add(a,neg(b));}
#ifdef APEX_HYBRID_R2
// Exact signed floor/ceiling for the fixed binary scale, using only nonnegative shifts.
Z scaled_floor(const Z& x){if(x>=0)return x>>80;return -(((-x)+S-1)>>80);}
Z scaled_ceil(const Z& x){return -scaled_floor(-x);}
I mul(I a,I b){
 if((a.lo==0&&a.hi==0)||(b.lo==0&&b.hi==0))return point(0);
 if(a.lo==S&&a.hi==S)return b;
 if(b.lo==S&&b.hi==S)return a;
 std::array<Z,4> p{a.lo*b.lo,a.lo*b.hi,a.hi*b.lo,a.hi*b.hi};
 return {scaled_floor(*std::min_element(p.begin(),p.end())),scaled_ceil(*std::max_element(p.begin(),p.end()))};
}
#else
I mul(I a,I b){std::array<Z,4> p{a.lo*b.lo,a.lo*b.hi,a.hi*b.lo,a.hi*b.hi};return {floorq(*std::min_element(p.begin(),p.end()),S),ceilq(*std::max_element(p.begin(),p.end()),S)};}
#endif
I div(I a,int n){return {floorq(a.lo,Z(n)),ceilq(a.hi,Z(n))};}
I abs(I a){return {a.lo>0?a.lo:(a.hi<0?-a.hi:Z(0)),std::max(Z(-a.lo),a.hi)};}
using IV=std::array<I,3>;using IT=std::array<IV,3>;
IV iv(V a){return {enc(a[0]),enc(a[1]),enc(a[2])};}
IV add(IV a,IV b){for(int i=0;i<3;++i)a[i]=add(a[i],b[i]);return a;}
IV sub(IV a,IV b){for(int i=0;i<3;++i)a[i]=sub(a[i],b[i]);return a;}
IV times(IV a,I k){for(auto& x:a)x=mul(x,k);return a;}
I dot(IV a,IV b){I r=point(0);for(int i=0;i<3;++i)r=add(r,mul(a[i],b[i]));return r;}
IV cross(IV a,IV b){return {sub(mul(a[1],b[2]),mul(a[2],b[1])),sub(mul(a[2],b[0]),mul(a[0],b[2])),sub(mul(a[0],b[1]),mul(a[1],b[0]))};}
V sub(V a,V b){for(int i=0;i<3;++i)a[i]-=b[i];return a;}
V cross(V a,V b){return {a[1]*b[2]-a[2]*b[1],a[2]*b[0]-a[0]*b[2],a[0]*b[1]-a[1]*b[0]};}
std::pair<I,I> trig(I x){
 if(abs(x).hi>=S)throw std::runtime_error("yaw outside Taylor domain");
#ifdef APEX_HYBRID_R2
 // Preserve the original Taylor remainder interval, including at exactly zero.
 if(x.lo==0&&x.hi==0){Z e=Z(1)<<10;return {{-e,e},{S-e,S+e}};}
#endif
 I s=x,c=point(S),st=x,ct=c,xx=neg(mul(x,x));
 for(int k=1;k<=12;++k){st=div(mul(st,xx),(2*k)*(2*k+1));ct=div(mul(ct,xx),(2*k-1)*(2*k));s=add(s,st);c=add(c,ct);}
 const Z e=Z(1)<<10;return {add(s,{-e,e}),add(c,{-e,e})};
}
struct Motion{T a,b;V o,v,wa,wb;};
#ifdef APEX_HYBRID_R5
#include "hybrid_fast_filter.hpp"
#endif
#ifdef APEX_HYBRID_R3
// Snapshot-owned cache. Geometry and motion are immutable for its lifetime.
// Direct-mapped caches use full key equality: a hash collision is only a miss.
struct CacheCounts{
 std::uint64_t geometry_hits=0,geometry_misses=0,pose_hits=0,pose_misses=0,time_hits=0,time_misses=0;
};
struct Geometry {IT tri;I radius;};
Geometry encode_geometry(const T& t){
 Geometry g;Z r=0;for(int i=0;i<3;++i){g.tri[i]=iv(t[i]);r=std::max(r,add(abs(g.tri[i][0]),abs(g.tri[i][2])).hi);}g.radius={0,r};return g;
}
std::uint64_t time_bits(double t){std::uint64_t x;std::memcpy(&x,&t,8);return x;}
std::uint64_t mix(std::uint64_t x){x^=x>>30;x*=0xbf58476d1ce4e5b9ULL;x^=x>>27;x*=0x94d049bb133111ebULL;return x^(x>>31);}
struct SnapshotCache{
 static constexpr std::size_t time_slots=2048,pose_slots=4096;
 struct TimeEntry{bool valid=false;std::uint64_t bits=0;std::pair<I,I> a,b;IV shift;};
 struct PoseEntry{bool valid=false;std::uint64_t bits=0;std::size_t id=0;IT tri;};
 const std::vector<T>& a;const std::vector<T>& b;const V offset,velocity,angular_a,angular_b;
 const IV o,v;const I wa,wb;
 std::vector<std::unique_ptr<Geometry>> ga,gb;
 std::vector<TimeEntry> times;
 std::vector<PoseEntry> pa,pb;
 CacheCounts counts;
 SnapshotCache(const std::vector<T>& aa,const std::vector<T>& bb,V off,V vel,V w1,V w2):
  a(aa),b(bb),offset(off),velocity(vel),angular_a(w1),angular_b(w2),o(iv(off)),v(iv(vel)),wa(enc(w1[1])),wb(enc(w2[1])),
  ga(aa.size()),gb(bb.size()),times(time_slots),pa(pose_slots),pb(pose_slots){
  if(w1[0]!=0||w1[2]!=0||w2[0]!=0||w2[2]!=0)throw std::runtime_error("unsupported cached rotation");
 }
 SnapshotCache(const SnapshotCache&)=delete;SnapshotCache& operator=(const SnapshotCache&)=delete;
 const Geometry& geometry(bool side,std::size_t id){
  auto& slots=side?gb:ga;const auto& source=side?b:a;
  if(id>=slots.size())throw std::runtime_error("cache geometry id");
  auto& g=slots[id];if(g){++counts.geometry_hits;return *g;}
  ++counts.geometry_misses;g=std::make_unique<Geometry>(encode_geometry(source[id]));return *g;
 }
 const TimeEntry& time(double t){
  auto bits=time_bits(t);auto& entry=times[mix(bits)&(time_slots-1)];
  if(entry.valid&&entry.bits==bits){++counts.time_hits;return entry;}
  ++counts.time_misses;I tt=enc(t);
  TimeEntry next;next.bits=bits;next.a=trig(mul(wa,tt));next.b=trig(mul(wb,tt));next.shift=add(o,hn::times(v,tt));next.valid=true;
  entry=std::move(next);return entry;
 }
 IT posed(bool side,std::size_t id,double t){
  auto bits=time_bits(t);auto& slot=(side?pb:pa)[mix(bits^mix(id))&(pose_slots-1)];
  if(slot.valid&&slot.bits==bits&&slot.id==id){++counts.pose_hits;return slot.tri;}
  ++counts.pose_misses;const auto& g=geometry(side,id);const auto& e=time(t);
  auto sc=side?e.b:e.a;auto [s,c]=sc;IT x=g.tri;
  for(auto& p:x){I xx=p[0],z=p[2];p[0]=add(mul(c,xx),mul(s,z));p[2]=sub(mul(c,z),mul(s,xx));}
  if(side)for(auto& p:x)p=add(p,e.shift);
  slot.tri=x;slot.bits=bits;slot.id=id;slot.valid=true;return x;
 }
};
#endif
struct Prepared{
 IT a,b;IV o,v;I wa,wb,accel;
#ifdef APEX_HYBRID_R3
 SnapshotCache* cache=nullptr;std::size_t ia=0,ib=0;
 Prepared(const Motion& m,SnapshotCache& c,std::size_t i,std::size_t j):o(c.o),v(c.v),wa(c.wa),wb(c.wb),cache(&c),ia(i),ib(j){
  if(i>=c.a.size()||j>=c.b.size()||m.a!=c.a[i]||m.b!=c.b[j]||m.o!=c.offset||m.v!=c.velocity||m.wa!=c.angular_a||m.wb!=c.angular_b)throw std::runtime_error("cache snapshot mismatch");
  auto& ga=c.geometry(false,i);auto& gb=c.geometry(true,j);a=ga.tri;b=gb.tri;
  accel=add(mul(mul(abs(wa),abs(wa)),ga.radius),mul(mul(abs(wb),abs(wb)),gb.radius));
 }
#endif
 explicit Prepared(const Motion& m):o(iv(m.o)),v(iv(m.v)),wa(enc(m.wa[1])),wb(enc(m.wb[1])){
  if(m.wa[0]!=0||m.wa[2]!=0||m.wb[0]!=0||m.wb[2]!=0)throw std::runtime_error("unsupported rotation");
  for(int i=0;i<3;++i){a[i]=iv(m.a[i]);b[i]=iv(m.b[i]);}
  auto radius=[](const IT& t){Z r=0;for(auto& p:t)r=std::max(r,add(abs(p[0]),abs(p[2])).hi);return I{0,r};};
  accel=add(mul(mul(abs(wa),abs(wa)),radius(a)),mul(mul(abs(wb),abs(wb)),radius(b)));
 }
 std::pair<IT,IT> pose(double t)const{
#ifdef APEX_HYBRID_R3
  if(cache)return {cache->posed(false,ia,t),cache->posed(true,ib,t)};
#endif
  I tt=enc(t);auto mesh=[&](IT x,I w){auto [s,c]=trig(mul(w,tt));for(auto& p:x){I a=p[0],z=p[2];p[0]=add(mul(c,a),mul(s,z));p[2]=sub(mul(c,z),mul(s,a));}return x;};
  auto aa=mesh(a,wa),bb=mesh(b,wb);auto shift=add(o,times(v,tt));for(auto& p:bb)p=add(p,shift);return {aa,bb};
 }
};
T approx(IT a){T t{};for(int i=0;i<3;++i)for(int j=0;j<3;++j)t[i][j]=std::ldexp(Z(a[i][j].lo+a[i][j].hi).convert_to<double>(),-81);return t;}
bool separated(const Prepared& p,double l,double h){
#ifdef APEX_HYBRID_R2
 // World-Y is invariant under yaw. Prove this cardinal projection before
 // calculating trigonometric poses. No approximate filter can exclude a pair.
 auto yshift=[&](double t){return add(p.o[1],mul(p.v[1],enc(t)));};
 I aa=p.a[0][1],bb=add(p.b[0][1],yshift(l));
 auto extend=[](I& range,const I& x){range.lo=std::min(range.lo,x.lo);range.hi=std::max(range.hi,x.hi);};
 for(auto& v:p.a)extend(aa,v[1]);
 I yl=yshift(l),yh=yshift(h);
 for(auto& v:p.b){extend(bb,add(v[1],yl));extend(bb,add(v[1],yh));}
 if(bb.lo>aa.hi||aa.lo>bb.hi)return true;
 auto [la,lb]=p.pose(l);auto [ha,hb]=p.pose(h);
 I dt=sub(enc(h),enc(l)),err=div(mul(p.accel,mul(dt,dt)),8);
 for(int axis:{0,2}){
  I ar=la[0][axis],br=lb[0][axis];
  for(auto* t:{&la,&ha})for(auto& v:*t)extend(ar,v[axis]);
  for(auto* t:{&lb,&hb})for(auto& v:*t)extend(br,v[axis]);
  if(br.lo-ar.hi>err.hi||ar.lo-br.hi>err.hi)return true;
 }
 // Remaining axes are evaluated with the original outward-rounded math.
 auto [ma,mb]=p.pose((l+h)*.5);auto a=approx(ma),b=approx(mb);
#else
 auto [la,lb]=p.pose(l);auto [ha,hb]=p.pose(h);auto [ma,mb]=p.pose((l+h)*.5);auto a=approx(ma),b=approx(mb);
#endif
 T ea,eb;for(int i=0;i<3;++i){ea[i]=sub(a[(i+1)%3],a[i]);eb[i]=sub(b[(i+1)%3],b[i]);}
 V na=cross(ea[0],ea[1]),nb=cross(eb[0],eb[1]);
#ifdef APEX_HYBRID_R2
 std::vector<V> axes{na,nb};
#else
 std::vector<V> axes{{1,0,0},{0,1,0},{0,0,1},na,nb};
#endif
 for(auto x:ea)axes.push_back(cross(na,x));
 for(auto y:eb)axes.push_back(cross(nb,y));
 for(auto x:ea)for(auto y:eb)axes.push_back(cross(x,y));
#ifndef APEX_HYBRID_R2
 I dt=sub(enc(h),enc(l)),err=div(mul(p.accel,mul(dt,dt)),8);
#endif
 for(auto ax:axes){
  double scale=std::abs(ax[0])+std::abs(ax[1])+std::abs(ax[2]);if(!std::isfinite(scale)||scale==0)continue;
  for(double& x:ax)x/=scale;auto n=iv(ax);
  auto range=[&](const IT& x,const IT& y){I q=dot(x[0],n);for(auto* t:{&x,&y})for(auto& v:*t){auto z=dot(v,n);q.lo=std::min(q.lo,z.lo);q.hi=std::max(q.hi,z.hi);}return q;};
  I aa=range(la,ha),bb=range(lb,hb);Z gap=std::max(Z(bb.lo-aa.hi),Z(aa.lo-bb.hi));Z bound=mul(err,add(abs(n[0]),abs(n[2]))).hi;
  if(gap>bound)return true;
 }
 return false;
}
bool witness(const Prepared& p,double t){
 auto [a,b]=p.pose(t);
 auto segment=[](IV x,IV y,const IT& f){
  IV n=cross(sub(f[1],f[0]),sub(f[2],f[0]));I dp=dot(n,sub(x,f[0])),dq=dot(n,sub(y,f[0]));
  if(dp.hi<0&&dq.lo>0){std::swap(x,y);std::swap(dp,dq);}
  if(!(dp.lo>0&&dq.hi<0))return false;
  I den=sub(dp,dq);IV num=add(times(x,neg(dq)),times(y,dp));
  for(int i=0;i<3;++i)if(dot(cross(sub(f[(i+1)%3],f[i]),sub(num,times(f[i],den))),n).lo<=0)return false;
  return true;
 };
 for(int i=0;i<3;++i)if(segment(a[i],a[(i+1)%3],b)||segment(b[i],b[(i+1)%3],a))return true;return false;
}
using P=ticcd::Vector3;using Q=std::array<P,4>;
P p(V a){return P(a[0],a[1],a[2]);}
struct Stats{std::uint64_t raw=0,refined=0,unresolved=0,interval_nodes=0;
#ifdef APEX_HYBRID_R4
 std::uint64_t calls=0,root_excluded=0,hint_calls=0,hint_used=0,legacy_calls=0,witness_calls=0;
 std::uint64_t prep_ns=0,separator_ns=0,proposal_ns=0,witness_ns=0;
#ifdef APEX_HYBRID_R5
 std::uint64_t fast_attempts=0,fast_hits=0,exact_fallbacks=0,shadow_checks=0,shadow_mismatches=0,unsupported=0,fast_ns=0,exact_ns=0;
#endif
#endif
};
#ifdef APEX_HYBRID_R4
using Clock=std::chrono::steady_clock;
struct ScopedTimer{
 std::uint64_t& total;Clock::time_point t=Clock::now();
 explicit ScopedTimer(std::uint64_t& x):total(x){}
 ~ScopedTimer(){total+=std::chrono::duration_cast<std::chrono::nanoseconds>(Clock::now()-t).count();}
};
#endif
struct Candidate{bool hit;double t,actual;};
Candidate raw(bool vf,const Q& a,const Q& b,double ms,Stats& s){
 ++s.raw;double t=std::numeric_limits<double>::infinity(),actual=1e-6;
 auto method=ticcd::CCDRootFindingMethod::BUCKET_DEPTH_FIRST_SEARCH;
 bool hit=vf?ticcd::vertexFaceCCD(a[0],a[1],a[2],a[3],b[0],b[1],b[2],b[3],ticcd::Array3(-1,-1,-1),ms,t,1e-6,1.,100000,actual,false,method):ticcd::edgeEdgeCCD(a[0],a[1],a[2],a[3],b[0],b[1],b[2],b[3],ticcd::Array3(-1,-1,-1),ms,t,1e-6,1.,100000,actual,false,method);
 if((hit&&(!std::isfinite(t)||t<0||t>1))||!std::isfinite(actual)||actual<0)throw std::runtime_error("invalid proposal");
 return {hit,t,actual};
}
Q at(const Q& a,const Q& b,double t){Q q;for(int i=0;i<4;++i)q[i]=a[i]+(b[i]-a[i])*t;return q;}
Candidate adapt(bool vf,const Q& a,const Q& b,double ms,Stats& s){
 auto first=raw(vf,a,b,ms,s);if(!first.hit||first.actual<=1e-6)return first;
 ++s.refined;double l=0,h=1;
 for(int i=0;i<17;++i){double m=(l+h)*.5;auto x=raw(vf,at(a,b,l),at(a,b,m),ms,s);if(x.hit)h=m;else l=m;}
 auto last=raw(vf,at(a,b,l),at(a,b,h),ms,s);if(!last.hit){++s.unresolved;return first;}return {true,l,last.actual};
}
T yaw(T a,V w,double t,V o,V v){double c=std::cos(w[1]*t),s=std::sin(w[1]*t);for(auto& p:a)p={c*p[0]+s*p[2]+o[0]+v[0]*t,p[1]+o[1]+v[1]*t,-s*p[0]+c*p[2]+o[2]+v[2]*t};return a;}
double radius(T a){double r=0;for(auto p:a)r=std::max(r,std::sqrt(p[0]*p[0]+p[1]*p[1]+p[2]*p[2]));return r;}
double proposal(const Motion& m,double begin,double h,Stats& s){
 V z{};double dt=(h-begin)/8,ms=(m.wa[1]*m.wa[1]*radius(m.a)+m.wb[1]*m.wb[1]*radius(m.b))*dt*dt/8+1e-12;
 for(int k=0;k<8;++k){
  double l=begin+k*dt,u=k==7?h:begin+(k+1)*dt;T a=yaw(m.a,m.wa,l,z,z),a1=yaw(m.a,m.wa,u,z,z),b=yaw(m.b,m.wb,l,m.o,m.v),b1=yaw(m.b,m.wb,u,m.o,m.v);
  double best=std::numeric_limits<double>::infinity();auto take=[&](Candidate x){if(x.hit)best=std::min(best,x.t);};
  for(int i=0;i<3;++i){
   take(adapt(true,Q{p(a[i]),p(b[0]),p(b[1]),p(b[2])},Q{p(a1[i]),p(b1[0]),p(b1[1]),p(b1[2])},ms,s));
   take(adapt(true,Q{p(b[i]),p(a[0]),p(a[1]),p(a[2])},Q{p(b1[i]),p(a1[0]),p(a1[1]),p(a1[2])},ms,s));
   for(int j=0;j<3;++j)take(adapt(false,Q{p(a[i]),p(a[(i+1)%3]),p(b[j]),p(b[(j+1)%3])},Q{p(a1[i]),p(a1[(i+1)%3]),p(b1[j]),p(b1[(j+1)%3])},ms,s));
  }
  if(std::isfinite(best))return std::min(h,l+(u-l)*best);
 }
 return -1;
}
enum Status {NO_CONTACT,CONTACT_BRACKET,UNRESOLVED};
struct Hit{Status status;double lo,hi;int nodes,excluded,leafs;};
Hit solve(const Motion& m,double begin,double h,Stats& stats,bool precheck=true,double supplied_hint=-2
#ifdef APEX_HYBRID_R3
 ,SnapshotCache* cache=nullptr,std::size_t ia=0,std::size_t ib=0
#endif
#ifdef APEX_HYBRID_R4
 ,const std::function<double()>& hint_provider={}
#endif
 ){
 if(!std::isfinite(begin)||!std::isfinite(h)||begin<0||h<begin||h>.2+1e-15)throw std::runtime_error("unsupported time");
#ifdef APEX_HYBRID_R4
 ++stats.calls;auto prep_start=Clock::now();
#endif
#ifdef APEX_HYBRID_R3
 Prepared p=cache?Prepared(m,*cache,ia,ib):Prepared(m);
#else
 Prepared p(m);
#endif
#ifdef APEX_HYBRID_R4
 stats.prep_ns+=std::chrono::duration_cast<std::chrono::nanoseconds>(Clock::now()-prep_start).count();
#ifdef APEX_HYBRID_R5
 bool use_fast=fast::mode!=fast::Mode::Off&&fast::environment()&&fast::valid(m,begin,h);
 if(fast::mode!=fast::Mode::Off&&!use_fast)++stats.unsupported;
 fast::Filter filter(m);
 auto sep=[&](double l,double u){
  ScopedTimer t(stats.separator_ns);
  if(use_fast){
   ++stats.fast_attempts;bool result;
   {ScopedTimer f(stats.fast_ns);result=filter.separated(l,u);}
   if(result){
    ++stats.fast_hits;
    if(fast::mode==fast::Mode::Shadow){
     ++stats.shadow_checks;ScopedTimer e(stats.exact_ns);
     if(!separated(p,l,u)){++stats.shadow_mismatches;return false;}
    }
    return true;
   }
  }
  ++stats.exact_fallbacks;ScopedTimer e(stats.exact_ns);return separated(p,l,u);
 };
#else
 auto sep=[&](double l,double u){ScopedTimer t(stats.separator_ns);return separated(p,l,u);};
#endif
 auto wit=[&](double t){++stats.witness_calls;ScopedTimer timer(stats.witness_ns);return witness(p,t);};
 if(precheck){++stats.interval_nodes;if(sep(begin,h)){++stats.root_excluded;return {NO_CONTACT,h,h,1,1,0};}}
 double hint=supplied_hint;
 if(supplied_hint==-2){++stats.hint_calls;ScopedTimer t(stats.proposal_ns);hint=hint_provider?hint_provider():proposal(m,begin,h,stats);}
 if(hint>begin&&hint<h)++stats.hint_used;
#else
 auto sep=[&](double l,double u){return separated(p,l,u);};
 auto wit=[&](double t){return witness(p,t);};
 if(precheck){++stats.interval_nodes;if(sep(begin,h))return {NO_CONTACT,h,h,1,1,0};}
 double hint=supplied_hint==-2?proposal(m,begin,h,stats):supplied_hint;
#endif
 std::vector<std::array<double,2>> stack;
 if(hint>begin&&hint<h)stack={{hint,h},{begin,hint}};else stack={{begin,h}};
 double earliest=std::numeric_limits<double>::infinity();int nodes=0,excluded=0,leafs=0;
 while(!stack.empty()){
  auto q=stack.back();stack.pop_back();double l=q[0],u=q[1],mid=(l+u)*.5;
  if(++nodes>65536||l-earliest>=2e-6)return {UNRESOLVED,std::min(l,earliest),h,nodes,excluded,leafs};
  ++stats.interval_nodes;
  if(sep(l,u)){++excluded;continue;}
  if(u-l<=1e-7||mid<=l||mid>=u){
   ++leafs;earliest=std::min(earliest,l);
   for(double t:{l,mid,u})if(t-earliest<2e-6&&wit(t))return {CONTACT_BRACKET,earliest,t,nodes,excluded,leafs};
   continue;
  }
  stack.push_back({mid,u});stack.push_back({l,mid});
 }
 return std::isfinite(earliest)?Hit{UNRESOLVED,earliest,h,nodes,excluded,leafs}:Hit{NO_CONTACT,h,h,nodes,excluded,leafs};
}
const char* name(Status s){return s==NO_CONTACT?"NO_CONTACT":s==CONTACT_BRACKET?"CONTACT_BRACKET":"UNRESOLVED";}
}
