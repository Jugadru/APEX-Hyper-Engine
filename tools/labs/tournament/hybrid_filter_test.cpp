#include "hybrid_native.hpp"
#include <iostream>
#include <random>
using R=boost::multiprecision::cpp_rational;
R rational(double x){
 if(!std::isfinite(x))throw std::runtime_error("oracle nonfinite");
 std::uint64_t b;std::memcpy(&b,&x,8);int e=int((b>>52)&2047);
 hn::Z n=(b&((std::uint64_t(1)<<52)-1))+(e?(std::uint64_t(1)<<52):0);
 if(b>>63)n=-n;int k=(e?e-1023:-1022)-52;
 if(k>=0)return R(n<<k);return R(n)/R(hn::Z(1)<<(-k));
}
int main(){try{
 using namespace hn;
 namespace f=hn::fast;
 auto req=[](bool x){if(!x)throw std::runtime_error("filter differential failed");};
 req(f::environment());
 std::mt19937_64 rng(30651405);
 auto val=[&](){return std::ldexp(double(int(rng()%2097153)-1048576),int(rng()%100)-65);};
 auto encl=[&](f::D a,R x){req(rational(a.lo)<=x&&x<=rational(a.hi));};
 int steps=0,ops=0,geometric=0,positives=0,uncertain=0;
 std::vector<double> v{0.,-0.,1.,-1.,std::numeric_limits<double>::denorm_min(),-std::numeric_limits<double>::denorm_min(),std::numeric_limits<double>::min(),-std::numeric_limits<double>::min(),std::nextafter(1.,0.),std::nextafter(1.,2.)};
 for(int i=0;i<6000;++i)v.push_back(val());
 for(double x:v){
  req(f::down(x)==std::nextafter(x,-std::numeric_limits<double>::infinity())&&f::up(x)==std::nextafter(x,std::numeric_limits<double>::infinity()));steps+=2;
 }
 for(std::size_t i=0;i<v.size();++i){
  double a=v[i],b=v[(i*17+1)%v.size()],c=v[(i*31+7)%v.size()],d=v[(i*43+2)%v.size()];
  f::D x{std::min(a,b),std::max(a,b)},y{std::min(c,d),std::max(c,d)};
  auto s=f::add(x,y),m=f::mul(x,y),q=f::div(x,17),diff=f::sub(x,y);
  for(double u:{x.lo,x.hi})for(double w:{y.lo,y.hi}){
   encl(s,rational(u)+rational(w));encl(m,rational(u)*rational(w));encl(diff,rational(u)-rational(w));encl(q,rational(u)/17);ops+=4;
  }
 }
 T a{{{0,0,0},{2,0,0},{0,2,0}}},b{{{.25,.25,-1},{.25,.25,1},{.5,.25,1}}};V z{};
 std::vector<Motion> directed{{a,b,z,z,z,z},{a,a,z,z,z,z},{a,a,{0,0,1},{0,0,-10},z,z},{a,a,{0,0,1},z,z,z},{a,a,{0,1e-12,0},z,z,z},{a,a,{0,0,1e-12},z,z,z},{a,a,{0,5,0},z,{0,.2,0},{0,-.4,0}}};
 auto check=[&](const Motion& m,double l,double h){
  req(f::valid(m,l,h));f::Filter filter(m);bool yes=filter.separated(l,h);bool exact=separated(Prepared(m),l,h);
  if(yes){req(exact);++positives;}else ++uncertain;
  ++geometric;
 };
 for(auto& m:directed)for(auto t:{0.,.025,.1,.2})check(m,0,t);
 for(int i=0;i<4000;++i){
  auto coord=[&](){return double(int(rng()%8193)-4096)/2048;};
  Motion m{a,b,{coord(),coord(),coord()},{coord(),coord(),coord()},{0,coord(),0},{0,coord(),0}};
  if(i%3==0)m.o[1]+=5;
  if(i%5==0)m.b=m.a;
  if(i%7==0)m.o[2]=std::ldexp(1.,-40);
  for(auto* tri:{&m.a,&m.b})for(auto& p:*tri)for(double& x:p)x+=coord()*.125;
  double l=double(rng()%100)/1000.;double h=l+double(rng()%100)/1000.;
  check(m,l,h);
 }
 req(positives>0&&uncertain>0);
 Motion invalid{a,b,z,z,{1,0,0},z};req(!f::valid(invalid,0,.2));invalid.wa={0,10,0};req(!f::valid(invalid,0,.2));
 invalid.wa=z;invalid.o[0]=1e100;req(!f::valid(invalid,0,.2));
 req(std::fesetround(FE_UPWARD)==0);req(!f::environment());req(std::fesetround(FE_TONEAREST)==0);req(f::environment());
 std::cout<<"APEX_HYBRID_FILTER_TEST {\"status\":\"PASS\",\"adjacent_checks\":"<<steps<<",\"rational_enclosures\":"<<ops<<",\"geometric\":"<<geometric<<",\"fast_positive\":"<<positives<<",\"inconclusive\":"<<uncertain<<",\"unsupported_checks\":4}\n";
 return 0;
 }catch(const std::exception& e){std::cerr<<e.what()<<"\n";return 1;}}
