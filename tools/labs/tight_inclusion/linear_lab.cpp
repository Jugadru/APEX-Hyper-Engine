// Independent linear-motion laboratory. Not a live solver or a curved-motion proof.
#include <tight_inclusion/ccd.hpp>
#include <type_traits>
#include <stdexcept>
#define APEX_CCD_NO_MAIN
#include "../../native_sat_30651/ccd.cpp"
using P=ticcd::Vector3;
static_assert(std::is_same<ticcd::Scalar,double>::value,"binary64 required");
constexpr double tol=1e-6;
struct Answer {bool possible;double toi;double actual=tol;int feature=-1;};
using Method=ticcd::CCDRootFindingMethod;
int external_failures=0,fixture_index=0;
void check(bool ok,const char* why){if(!ok)throw std::runtime_error(why);}
P p(V x){return P(x[0],x[1],x[2]);}
Answer vf(P x,P a,P b,P c,P x1,P a1,P b1,P c1,double ms=0,Method method=Method::BREADTH_FIRST_SEARCH){
 double t=inf,actual=tol;
 bool hit=ticcd::vertexFaceCCD(x,a,b,c,x1,a1,b1,c1,ticcd::Array3(-1,-1,-1),ms,t,tol,1.0,1000000,actual,false,method);
 check(hit?(std::isfinite(t)&&t>=0&&t<=1):(std::isinf(t)&&t>0),"VF invalid output");
 return {hit,t,actual};
}
Answer ee(P a,P b,P c,P d,P a1,P b1,P c1,P d1,double ms=0,Method method=Method::BREADTH_FIRST_SEARCH){
 double t=inf,actual=tol;
 bool hit=ticcd::edgeEdgeCCD(a,b,c,d,a1,b1,c1,d1,ticcd::Array3(-1,-1,-1),ms,t,tol,1.0,1000000,actual,false,method);
 check(hit?(std::isfinite(t)&&t>=0&&t<=1):(std::isinf(t)&&t>0),"EE invalid output");
 return {hit,t,actual};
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
int main(){try{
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
   // Diagnostic only: the upstream default traversal cannot replace the BFS gate.
   // Bound extra work; none of these calls count toward the original 2040 queries.
   if(external_failures<=4){
    std::uint64_t diagnostic_queries=0;
    auto alt=triangles(t,t0,t,t1,diagnostic_queries,Method::BUCKET_DEPTH_FIRST_SEARCH);
    std::cout<<"APEX_TICCD_ALTERNATIVE method=bucket_dfs queries="<<diagnostic_queries
             <<" hit="<<alt.possible<<" toi="<<alt.toi<<" output_tolerance="<<alt.actual
             <<" feature="<<alt.feature<<std::endl;
   }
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
 std::cout<<"APEX_TICCD_DIAGNOSTIC_TOTALS fixtures="<<fixture_index<<" external_failures="<<external_failures<<std::endl;
 check(fixture_index==144&&external_failures==0,"external analytical fixture gate failed");
 std::cout.precision(17);
 std::cout<<"APEX_TICCD_LINEAR_LAB {\"status\":\"PASS\",\"primitive_fixtures\":8,\"triangle_cases\":136,\"primitive_queries\":"<<queries<<",\"analytical_contacts\":"<<contacts<<",\"analytical_separations\":"<<separated<<",\"apex_witnesses\":"<<apex_witness<<",\"apex_unresolved\":"<<apex_unresolved<<",\"external_max_early_normalized\":"<<max_early<<",\"false_negatives\":0}\n";
 return 0;
 }catch(const std::exception& e){std::cerr<<"Tight Inclusion lab failed: "<<e.what()<<"\n";return 1;}}
