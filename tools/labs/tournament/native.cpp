// Independent linear-motion laboratory. Not a live solver or a curved-motion proof.
#include <tight_inclusion/ccd.hpp>
#include <type_traits>
#include <chrono>
#include <string>
#include <stdexcept>
#define APEX_CCD_NO_MAIN
#include "../../native_sat_30651/ccd.cpp"
using P=ticcd::Vector3;
static_assert(std::is_same<ticcd::Scalar,double>::value,"binary64 required");
constexpr double tol=1e-6;
struct Answer {bool possible;double toi;double actual=tol;int feature=-1;};
using Method=ticcd::CCDRootFindingMethod;
int external_failures=0,fixture_index=0;
std::string variant;
std::uint64_t raw_calls=0, refined_calls=0, unresolved_queries=0;
void check(bool ok,const char* why){if(!ok)throw std::runtime_error(why);}
P p(V x){return P(x[0],x[1],x[2]);}
using Quad=std::array<P,4>;
Answer raw(bool vertex,const Quad& a,const Quad& b,double ms,Method method,long cap){
 ++raw_calls;
 double t=inf,actual=tol;
 bool hit=vertex?ticcd::vertexFaceCCD(a[0],a[1],a[2],a[3],b[0],b[1],b[2],b[3],ticcd::Array3(-1,-1,-1),ms,t,tol,1.0,cap,actual,false,method)
 :ticcd::edgeEdgeCCD(a[0],a[1],a[2],a[3],b[0],b[1],b[2],b[3],ticcd::Array3(-1,-1,-1),ms,t,tol,1.0,cap,actual,false,method);
 check(hit?(std::isfinite(t)&&t>=0&&t<=1):(std::isinf(t)&&t>0),"invalid external output");
 check(std::isfinite(actual)&&actual>=0,"invalid output tolerance");
 return {hit,t,actual};
}
Quad at(const Quad& a,const Quad& b,double t){
 Quad out;for(int i=0;i<4;++i)out[i]=a[i]+(b[i]-a[i])*t;return out;
}
Answer solve(bool vertex,const Quad& a,const Quad& b,double ms){
 const bool adaptive=variant=="bfs-adaptive"||variant=="bucket-adaptive";
 const Method method=(variant=="bucket"||variant=="bucket-adaptive")?Method::BUCKET_DEPTH_FIRST_SEARCH:Method::BREADTH_FIRST_SEARCH;
 const long cap=adaptive?100000:1000000;
 auto first=raw(vertex,a,b,ms,method,cap);
 if(!adaptive||!first.possible||first.actual<=tol)return first;
 ++refined_calls;
 // Only for these dyadic-input linear fixtures. No use of analytic answer.
 // Refine by searching the earlier half first; false is a conservative exclusion.
 // A possible terminal leaf is not a physical contact witness.
 double lo=0,hi=1;
 for(int i=0;i<17;++i){
  double mid=(lo+hi)*.5;
  auto left=raw(vertex,at(a,b,lo),at(a,b,mid),ms,method,cap);
  if(left.possible)hi=mid;
  else lo=mid;
 }
 auto leaf=raw(vertex,at(a,b,lo),at(a,b,hi),ms,method,cap);
 if(!leaf.possible){++unresolved_queries;return first;}
 // First possible time in original normalized domain; original error gate unchanged.
 return {true,lo,leaf.actual};
}
Answer vf(P x,P a,P b,P c,P x1,P a1,P b1,P c1,double ms=0,Method=Method::BREADTH_FIRST_SEARCH){
 return solve(true,Quad{x,a,b,c},Quad{x1,a1,b1,c1},ms);
}
Answer ee(P a,P b,P c,P d,P a1,P b1,P c1,P d1,double ms=0,Method=Method::BREADTH_FIRST_SEARCH){
 return solve(false,Quad{a,b,c,d},Quad{a1,b1,c1,d1},ms);
}
Answer triangles(const T& a,const T& b,const T& a1,const T& b1,std::uint64_t& queries,Method method=Method::BREADTH_FIRST_SEARCH){
 Answer out{false,inf};
 int feature=0;
 auto take=[&](Answer x){++queries;if(x.possible&&(!out.possible||x.toi<out.toi)){out=x;out.feature=feature;}++feature;};
 for(int i=0;i<3;++i){
  take(vf(p(a[i]),p(b[0]),p(b[1]),p(b[2]),p(a1[i]),p(b1[0]),p(b1[1]),p(b1[2]),0,method));
  take(vf(p(b[i]),p(a[0]),p(a[1]),p(a[2]),p(b1[i]),p(a1[0]),p(a1[1]),p(a1[2]),0,method));
  for(int j=0;j<3;++j)take(ee(p(a[i]),p(a[(i+1)%3]),p(b[j]),p(b[(j+1)%3]),p(a1[i]),p(a1[(i+1)%3]),p(b1[j]),p(b1[(j+1)%3]),0,method));
 }
 return out;
}
bool expect(Answer h,bool possible,double t){
 const int id=fixture_index++;
 const bool same=h.possible==possible;
 const bool bound=!possible||(h.toi<=t+1e-12&&t-h.toi<=2e-5);
 const bool ok=same&&bound;
 std::cout.precision(17);
 std::cout<<"APEX_TICCD_FIXTURE id="<<id<<" kind="<<(id<8?"primitive":"triangle")
          <<" expected_hit="<<possible<<" observed_hit="<<h.possible<<" expected_toi="<<t
          <<" observed_toi="<<h.toi<<" output_tolerance="<<h.actual<<" feature="<<h.feature
          <<" early="<<(possible&&h.possible?t-h.toi:0)<<" status="<<(ok?"PASS":"FAIL")<<std::endl;
 if(!ok)++external_failures;
 return ok;
}
#ifndef APEX_TOURNAMENT_NO_MAIN
int main(int argc,char** argv){try{
 check(argc==2,"method required");variant=argv[1];
 check(variant=="baseline"||variant=="bucket"||variant=="bfs-adaptive"||variant=="bucket-adaptive","unknown method");
 const auto started=std::chrono::steady_clock::now();
 // Direct primitive fixtures. Static face/edge, one translating feature.
 P a(0,0,0),b(2,0,0),c(0,0,2);
 expect(vf(P(.25,1,.25),a,b,c,P(.25,-1,.25),a,b,c),true,.5);
 expect(vf(P(.25,1,.25),a,b,c,P(.25,.5,.25),a,b,c),false,0);
 expect(vf(P(.25,1,.25),a,b,c,P(.25,0,.25),a,b,c),true,1);
 expect(vf(P(.25,1,.25),a,b,c,P(.25,.125,.25),a,b,c,.25),true,6.0/7.0);
 P e0(-1,0,0),e1(1,0,0),f0(0,-1,1),f1(0,1,1);
 expect(ee(e0,e1,f0,f1,e0,e1,P(0,-1,-1),P(0,1,-1)),true,.5);
 expect(ee(e0,e1,f0,f1,e0,e1,P(0,-1,.5),P(0,1,.5)),false,0);
 expect(ee(e0,e1,f0,f1,e0,e1,P(0,-1,0),P(0,1,0)),true,1);
 expect(ee(e0,e1,f0,f1,e0,e1,P(0,-1,.125),P(0,1,.125),.25),true,6.0/7.0);
 // Identical parallel triangles start strictly separated. Their analytical
 // contact is exactly the plane crossing; no initial penetration ambiguity.
 V z{0,0,0};T t{{z,V{2,0,0},V{0,0,2}}};
 std::vector<std::array<double,2>> heights{{1,-1},{1,0},{1,.5},{1,2},{.25,-.5},{2,.25},{-1,1},{-1,-.25}};
 for(int i=0;i<128;++i){
  double h0=.25*(1+(i*17)%16),h1;
  switch(i%4){case 0:h1=-h0;break;case 1:h1=0;break;case 2:h1=.25*(1+(i*7)%8);break;default:h1=h0+1;break;}
  if(i%3==0){h0=-h0;h1=-h1;}heights.push_back({h0,h1});
 }
 int contacts=0,separated=0,apex_witness=0,apex_unresolved=0;std::uint64_t queries=0;
 double max_early=0;
 for(auto h:heights){
  double h0=h[0],h1=h[1];bool contact=h0*h1<=0;double exact=contact?h0/(h0-h1):1;
  V o{0,h0,0},v{0,h1-h0,0};
  T t0=t,t1=t;for(V& x:t0)x=add(x,o);for(V& x:t1)x=add(x,V{0,h1,0});
  auto external=triangles(t,t0,t,t1,queries);
  if(!expect(external,contact,exact)){
   std::cout<<"APEX_TICCD_FAILED_MOTION h0="<<h0<<" h1="<<h1<<std::endl;

  }
  Row motion{t,t,o,v,z,z,z,0,inf,0};
  auto native=sweep({motion,1.0,0.0});
  if(contact){
   ++contacts;max_early=std::max(max_early,exact-external.toi);
   check(native.status==CONTACT_BRACKET||native.status==UNRESOLVED,"APEX excluded known contact");
   check(native.lo<=exact+1e-7&&native.hi>=exact-1e-7,"APEX contact interval misses analytical time");
   if(native.status==CONTACT_BRACKET){++apex_witness;check(native.hi-native.lo<2e-6,"APEX bracket width");}
   else ++apex_unresolved;
  }else{++separated;check(native.status==NO_CONTACT,"APEX did not exclude known separation");}
 }
 check(heights.size()==136&&queries==2040&&contacts+separated==136&&apex_witness+apex_unresolved==contacts,"accounting");
 std::cout<<"APEX_TOURNAMENT_NATIVE method="<<variant<<" raw_calls="<<raw_calls<<" refined_calls="<<refined_calls
          <<" unresolved_queries="<<unresolved_queries<<" elapsed_ms="<<std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::steady_clock::now()-started).count()<<std::endl;
 std::cout<<"APEX_TICCD_DIAGNOSTIC_TOTALS fixtures="<<fixture_index<<" external_failures="<<external_failures<<std::endl;
 check(fixture_index==144&&external_failures==0,"external analytical fixture gate failed");
 std::cout.precision(17);
 std::cout<<"APEX_TICCD_LINEAR_LAB {\"status\":\"PASS\",\"primitive_fixtures\":8,\"triangle_cases\":136,\"primitive_queries\":"<<queries<<",\"analytical_contacts\":"<<contacts<<",\"analytical_separations\":"<<separated<<",\"apex_witnesses\":"<<apex_witness<<",\"apex_unresolved\":"<<apex_unresolved<<",\"external_max_early_normalized\":"<<max_early<<",\"false_negatives\":0}\n";
 return 0;
 }catch(const std::exception& e){std::cerr<<"Tight Inclusion lab failed: "<<e.what()<<"\n";return 1;}}

#endif
