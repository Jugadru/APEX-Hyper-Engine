#include "hybrid_native.hpp"
#include <iostream>
int main(){try{
 using namespace hn;
 auto req=[](bool ok){if(!ok)throw std::runtime_error("hint contract failed");};
 T a{{{0,0,0},{2,0,0},{0,2,0}}}, b{{{.25,.25,-1},{.25,.25,1},{.5,.25,1}}};V z{};
 std::vector<std::pair<Motion,Status>> cases{
  {{a,b,z,z,z,z},CONTACT_BRACKET},
  {{a,a,{0,0,1},z,z,z},NO_CONTACT},
  {{a,a,z,z,z,z},UNRESOLVED},
  {{a,a,{0,0,1},{0,0,-10},z,z},UNRESOLVED},
  {{a,a,{0,5,0},z,{0,.2,0},{0,-.4,0}},NO_CONTACT},
  {{a,b,{0,0,2},{0,0,-10},z,z},CONTACT_BRACKET}
 };
 int tests=0;
 for(const auto& x:cases){
  double h=.2;
  for(double hint:{-1.,0.,.001,.099,.1,.100001,.199,.2,1.,std::numeric_limits<double>::quiet_NaN(),std::numeric_limits<double>::infinity()}){
   Stats s;auto hit=solve(x.first,0,h,s,true,hint);
   req(hit.status==x.second);
   if(hit.status==CONTACT_BRACKET){req(hit.lo>=0&&hit.hi<=h&&hit.hi>=hit.lo&&hit.hi-hit.lo<2e-6);req(witness(Prepared(x.first),hit.hi));}
   ++tests;
  }
 }
 // Inject false proposal; independent certificate still governs the result.
 Stats s;int invoked=0;auto x=solve(cases[0].first,0,.2,s,true,-2,nullptr,0,0,[&](){++invoked;return .199;});
 req(x.status==CONTACT_BRACKET&&invoked==1&&s.hint_calls==1);
 Stats t;auto y=solve(cases[1].first,0,.2,t,true,-2,nullptr,0,0,[&](){throw std::runtime_error("root should have excluded");return .1;});
 req(y.status==NO_CONTACT&&t.root_excluded==1&&t.hint_calls==0);
 std::cout<<"APEX_HYBRID_HINT_TEST {\"status\":\"PASS\",\"scenarios\":6,\"hint_checks\":"<<tests<<",\"provider_checks\":2}\n";return 0;
 }catch(const std::exception& e){std::cerr<<e.what()<<"\n";return 1;}}
