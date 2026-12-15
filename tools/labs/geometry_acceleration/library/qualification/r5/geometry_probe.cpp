// Isolated deterministic swept-box candidate. Historical oracle is unchanged.
#include <cmath>
#include <algorithm>
#include <array>
#include <vector>
#include <cstring>
#include <cstdint>
#include <iostream>
#include <limits>
#include <fstream>
#include <chrono>
#include <numeric>
#include <stdexcept>
extern "C" double cr_sin(double);
extern "C" double cr_cos(double);
namespace reference {
#define APEX_BVH_NO_MAIN
#include "../../../../../native_sat_30651/bvh.cpp"
#undef APEX_BVH_NO_MAIN
}
using namespace reference;
static std::vector<Box> candidate(const std::vector<T>& ts,V o,V v,V a,V w,double h){
 const double mid=h*.5,rate=norm(w);
 const V center=add(o,mul(add(v,mul(a,.5*mid)),mid)),end=add(v,mul(a,h));
 const bool rot=rate!=0&&mid!=0;
 const V u=rot?mul(w,1./rate):V{};
 const double co=rot?cr_cos(rate*mid):1.,si=rot?cr_sin(rate*mid):0.,om=1.-co;
 std::vector<Box> out;out.reserve(ts.size());
 for(const auto& t:ts){
  Box box{inf,inf,inf,-inf,-inf,-inf};
  double rp=radius_t(t)*rate*mid;
  for(V p:t){
   if(rot)p=add(add(mul(p,co),mul(cross(u,p),si)),mul(u,dot(u,p)*om));
   V q=add(p,center);
   for(int k=0;k<3;++k){box[k]=std::min(box[k],q[k]);box[k+3]=std::max(box[k+3],q[k]);}
  }
  for(int k=0;k<3;++k){double pad=rp+std::max(std::abs(v[k]),std::abs(end[k]))*mid+guard;box[k]-=pad;box[k+3]+=pad;}
  out.push_back(box);
 }
 return out;
}
int main(){
 uint64_t state=0x3065103ULL,hash=14695981039346656037ULL;
 auto dy=[&](){state^=state<<13;state^=state>>7;state^=state<<17;return double(int(state%8193)-4096)/1024.;};
 size_t words=0,diff=0;
 for(int i=0;i<256;++i){
  V o{dy(),dy(),dy()},v{dy(),dy(),dy()},a{dy(),dy(),dy()},w{dy(),dy(),dy()};
  if(i%7==0)w={0.,-0.,0.};
  std::vector<T> ts;
  for(int k=0;k<19;++k){T t;for(auto& p:t)for(auto& q:p)q=dy();if(k%5==0)t[2]=t[1];ts.push_back(t);}
  auto x=swept(ts,o,v,a,w,double(i%17)/16.),y=candidate(ts,o,v,a,w,double(i%17)/16.);
  for(size_t k=0;k<x.size();++k)for(int q=0;q<6;++q){
   ++words; if(std::memcmp(&x[k][q],&y[k][q],8))++diff;
   auto p=reinterpret_cast<const unsigned char*>(&y[k][q]);for(int j=0;j<8;++j){hash^=p[j];hash*=1099511628211ULL;}
  }
 }
 std::cout<<"GAL_R5_GEOMETRY {\"cases\":256,\"words\":"<<words<<",\"local_legacy_differences\":"<<diff<<",\"candidate_hash\":\""<<hash<<"\"}\n";
}
