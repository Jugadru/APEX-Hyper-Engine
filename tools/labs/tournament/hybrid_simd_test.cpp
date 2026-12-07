#include "hybrid_native.hpp"
#include <iostream>
#include <random>
int main(){try{
 using namespace hn;namespace f=hn::fast;
 auto req=[](bool x){if(!x)throw std::runtime_error("SIMD differential mismatch");};
 auto bits=[](double x){std::uint64_t b;std::memcpy(&b,&x,8);return b;};
 req(f::environment());
 std::mt19937_64 rng(30651406);
 std::vector<double> v{0.,-0.,1.,-1.,std::numeric_limits<double>::denorm_min(),-std::numeric_limits<double>::denorm_min(),std::numeric_limits<double>::min(),-std::numeric_limits<double>::min(),std::nextafter(1.,0.),std::nextafter(1.,2.)};
 for(int i=0;i<30000;++i)v.push_back(std::ldexp(double(int(rng()%2097153)-1048576),int(rng()%100)-65));
 for(const std::string mode:{"scalar","sse2","avx2","auto"}){
  if(!f::configure_backend(mode)){std::cout<<"APEX_HYBRID_SIMD_TEST {\"mode\":\""<<mode<<"\",\"status\":\"SKIPPED\",\"reason\":\"unsupported CPU\"}\n";continue;}
  int n=0;for(std::size_t i=0;i<v.size();++i){
   double a=v[i],b=v[(i*17+1)%v.size()],c=v[(i*31+7)%v.size()],d=v[(i*43+2)%v.size()];
   f::D x{std::min(a,b),std::max(a,b)},y{std::min(c,d),std::max(c,d)};
   auto ref=f::mul_scalar(x,y),got=f::mul(x,y);
   req(bits(ref.lo)==bits(got.lo)&&bits(ref.hi)==bits(got.hi));++n;
  }
  std::cout<<"APEX_HYBRID_SIMD_TEST {\"mode\":\""<<mode<<"\",\"backend\":\""<<f::backend_name<<"\",\"status\":\"PASS\",\"products\":"<<n<<"}\n";
 }
 req(f::configure_backend("scalar")&&std::string(f::backend_name)=="scalar");
 return 0;
 }catch(const std::exception& e){std::cerr<<e.what()<<"\n";return 1;}}
