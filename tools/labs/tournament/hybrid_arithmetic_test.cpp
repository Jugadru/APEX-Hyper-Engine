#include "hybrid_native.hpp"
#include <iostream>
#include <random>
int main(){try{
 using namespace hn;
 auto require=[](bool b){if(!b)throw std::runtime_error("arithmetic mismatch");};
 auto equal=[](const I& a,const I& b){return a.lo==b.lo&&a.hi==b.hi;};
 auto baseline=[](I a,I b){std::array<Z,4> p{a.lo*b.lo,a.lo*b.hi,a.hi*b.lo,a.hi*b.hi};return I{floorq(*std::min_element(p.begin(),p.end()),S),ceilq(*std::max_element(p.begin(),p.end()),S)};};
 std::vector<Z> values{0,1,-1,S,-S,S-1,S+1,-S-1,-S+1,Z(1)<<240,-(Z(1)<<240)};
 for(auto& x:values){require(scaled_floor(x)==floorq(x,S));require(scaled_ceil(x)==ceilq(x,S));}
 std::vector<I> intervals;for(auto& x:values)for(auto& y:values)if(x<=y)intervals.push_back({x,y});
 std::uint64_t pairs=0;
 for(auto& a:intervals)for(auto& b:intervals){require(equal(mul(a,b),baseline(a,b)));++pairs;}
 std::mt19937_64 rng(30651402);
 auto gen=[&](){Z n=Z(rng())<<128;n+=Z(rng())<<64;n+=rng();return rng()&1? n:-n;};
 for(int i=0;i<20000;++i){
  Z a=gen(),b=gen(),c=gen(),d=gen();if(a>b)std::swap(a,b);if(c>d)std::swap(c,d);
  require(scaled_floor(a)==floorq(a,S)&&scaled_ceil(a)==ceilq(a,S));
  require(equal(mul({a,b},{c,d}),baseline({a,b},{c,d})));++pairs;
 }
 auto sc=trig(point(0));Z e=Z(1)<<10;require(equal(sc.first,{-e,e})&&equal(sc.second,{S-e,S+e}));
 std::cout<<"APEX_HYBRID_ARITHMETIC_R2 {\"status\":\"PASS\",\"products\":"<<pairs<<",\"signed_floor_ceil\":20011,\"zero_trig\":1}\n";return 0;
 }catch(const std::exception& e){std::cerr<<e.what()<<"\n";return 1;}}
