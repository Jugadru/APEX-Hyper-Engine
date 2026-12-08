// GAL-01: unchanged APEX swept-box baseline, not a collision solver.
#include <cstdlib>
#include <new>
#include <cstring>
#include <cfenv>
#include <iomanip>
#include <string>
#include <sys/resource.h>
#define APEX_BVH_NO_MAIN
#include "../../native_sat_30651/bvh.cpp"
namespace meter {
thread_local bool enabled=false;
thread_local uint64_t calls=0,bytes=0;
}
void* operator new(std::size_t n) {
 if(void* p=std::malloc(n?n:1)){if(meter::enabled){++meter::calls;meter::bytes+=n;}return p;}
 throw std::bad_alloc();
}
void* operator new[](std::size_t n){return ::operator new(n);}
void operator delete(void* p) noexcept {std::free(p);}
void operator delete[](void* p) noexcept {std::free(p);}
void operator delete(void* p,std::size_t) noexcept {std::free(p);}
void operator delete[](void* p,std::size_t) noexcept {std::free(p);}
namespace gal {
constexpr size_t faces=28928,groups=98,degenerate=288;
constexpr int repeats=101,warmups=3;
static_assert(sizeof(double)==8&&std::numeric_limits<double>::is_iec559&&sizeof(T)==72&&sizeof(Box)==48,"binary64 inventory");
using Clock=std::chrono::steady_clock;
void require(bool b,const char* why){if(!b)throw std::runtime_error(why);}
struct Motion{V o,v,a,w;double h;};
struct Vehicle{std::vector<T> triangles;Motion m;};
using Output=std::vector<std::vector<Box>>;
T triangle(size_t k,size_t car){
 // Deterministic dyadic, independent stable ordinal (car,k).
 // 288 deliberately collapsed triangles per vehicle, never discarded.
 double x=(int(k%83)-41)/16.,y=(int((k/83)%17)-8)/32.,z=(int((k*17+car*13)%113)-56)/16.;
 V p{x,y,z};
 if(k<28800&&k%100==0)return T{{p,p,p}};
 return T{{p, V{x+.0625,y,z}, V{x,y+.03125,z+.0625}}};
}
std::vector<Vehicle> make(size_t n){
 std::vector<Vehicle> out;out.reserve(n);
 for(size_t i=0;i<n;++i){
  Vehicle v;v.triangles.reserve(faces);
  for(size_t k=0;k<faces;++k)v.triangles.push_back(triangle(k,i));
  v.m={{double(i%8)*6.,0.,double(i/8)*9.},{double(int(i%5)-2)*.5,.125,12.+double(i%7)},
       {-.25,0.,.5},i%3==0?V{0.,0.,0.}:V{.125,double(int(i%5)-2)*.25,.0625},.2};
  out.push_back(std::move(v));
 }
 return out;
}
Output baseline(const std::vector<Vehicle>& cars){
 Output out;out.reserve(cars.size());
 for(const auto& car:cars){const auto& m=car.m;out.push_back(swept(car.triangles,m.o,m.v,m.a,m.w,m.h));}
 return out;
}
uint64_t hash_bytes(uint64_t h,const void* ptr,size_t n){
 const auto* p=static_cast<const unsigned char*>(ptr);
 for(size_t i=0;i<n;++i){h^=p[i];h*=1099511628211ULL;}return h;
}
uint64_t input_hash(const std::vector<Vehicle>& cars){
 uint64_t h=14695981039346656037ULL;
 for(const auto& c:cars){
  h=hash_bytes(h,c.triangles.data(),c.triangles.size()*sizeof(T));
  for(const V* p:{&c.m.o,&c.m.v,&c.m.a,&c.m.w})h=hash_bytes(h,p->data(),sizeof(V));
  h=hash_bytes(h,&c.m.h,sizeof(double));
 }
 return h;
}
uint64_t output_hash(const Output& out){
 uint64_t h=14695981039346656037ULL;
 for(const auto& b:out)h=hash_bytes(h,b.data(),b.size()*sizeof(Box));return h;
}
bool equal_bits(const Output& a,const Output& b){
 if(a.size()!=b.size())return false;
 for(size_t i=0;i<a.size();++i)if(a[i].size()!=b[i].size()||
  std::memcmp(a[i].data(),b[i].data(),a[i].size()*sizeof(Box)))return false;
 return true;
}
template<size_t N> void array(const std::array<double,N>& a){
 std::cout<<"[";for(size_t i=0;i<N;++i){if(i)std::cout<<",";std::cout<<a[i];}std::cout<<"]";
}
void directed(){
 // 128 exact translation fixtures (including stationary, quadratic reversal,
 // zero duration), 64 yaw fixtures for independent rational chord proof.
 for(int i=0;i<192;++i){
  T t=triangle(i%17,i%11);if(i%7==0)t=T{{t[0],t[0],t[0]}};
  Motion m{{double(i%5)/8.,-.25,.5},{double(i%3-1),-.5,.25},{double(i%4-2)*2.,1.,-.5},
      i<128?V{0,0,0}:V{0,double(i%2?1:-1)*.5,0},i%13==0?0.:.25};
  if(i%5==0)m.v=m.a=V{0,0,0};
  auto b=swept(std::vector<T>{t},m.o,m.v,m.a,m.w,m.h);
  require(b.size()==1,"directed inventory");
  std::cout<<"GAL_DIRECTED {\"id\":"<<i<<",\"triangle\":[";
  for(int k=0;k<3;++k){if(k)std::cout<<",";array(t[k]);}
  std::cout<<"],\"o\":";array(m.o);std::cout<<",\"v\":";array(m.v);std::cout<<",\"a\":";array(m.a);
  std::cout<<",\"w\":";array(m.w);std::cout<<",\"duration\":"<<m.h<<",\"box\":";array(b[0]);std::cout<<"}\n";
 }
}
void bench(int n,bool counters){
 auto cars=make(n);uint64_t in=input_hash(cars);
 size_t deg=0;
 for(const auto& car:cars)for(const auto& t:car.triangles){T e;if(!edges(t,e))++deg;}
 require(deg==size_t(n)*degenerate,"degenerate inventory");
 // 80*295+18*296 == faces; stable implicit component ranges.
 require(80*295+18*296==faces,"component inventory");
 const Output ref=baseline(cars);size_t output_bytes=0;
 for(const auto& car:ref){require(car.size()==faces,"face coverage");output_bytes+=car.capacity()*sizeof(Box);
  for(const auto& b:car)for(int k=0;k<3;++k)require(std::isfinite(b[k])&&std::isfinite(b[k+3])&&b[k]<=b[k+3],"invalid bounds");}
 uint64_t digest=output_hash(ref);
 if(counters){for(int i=0;i<5;++i)require(equal_bits(ref,baseline(cars)),"counter parity");std::cout<<"GAL_COUNTER "<<n<<" "<<digest<<"\n";return;}
 for(int i=0;i<2*warmups;++i)require(equal_bits(ref,baseline(cars)),"warmup parity");
 for(int round=0;round<repeats;++round)for(int k=0;k<2;++k){
  int arm=(k+round)%2;
  const auto start=Clock::now();auto out=baseline(cars);
  const auto ns=std::chrono::duration_cast<std::chrono::nanoseconds>(Clock::now()-start).count();
  require(ns>0&&equal_bits(ref,out),"sample parity");
  std::cout<<"GAL_SAMPLE {\"vehicles\":"<<n<<",\"round\":"<<round<<",\"arm\":"<<arm<<",\"ns\":"<<ns<<",\"equal\":true}\n";
 }
 // Separate allocation measurement, not mixed into timed samples.
 meter::calls=meter::bytes=0;meter::enabled=true;
 auto alloc_out=baseline(cars);meter::enabled=false;
 require(equal_bits(ref,alloc_out)&&input_hash(cars)==in,"immutable data / allocation parity");
 struct rusage usage{};require(getrusage(RUSAGE_SELF,&usage)==0,"RSS");
 std::cout<<"GAL_INVENTORY {\"vehicles\":"<<n<<",\"triangles\":"<<n*faces<<",\"components\":"<<n*groups
  <<",\"degenerate\":"<<deg<<",\"input_hash\":\""<<in<<"\",\"output_hash\":\""<<digest
  <<"\",\"input_coordinate_bytes\":"<<n*faces*sizeof(T)<<",\"output_capacity_bytes\":"<<output_bytes
  <<",\"ordinary_new_calls\":"<<meter::calls<<",\"ordinary_new_requested_bytes\":"<<meter::bytes
  <<",\"process_peak_rss_kib\":"<<usage.ru_maxrss<<",\"warmups_per_arm\":"<<warmups<<",\"repetitions_per_arm\":"<<repeats<<"}\n";
}
}
#ifndef GAL_SCALAR_NO_MAIN
int main(int argc,char** argv){try{
 std::cout<<std::setprecision(17);
 gal::require(std::fegetround()==FE_TONEAREST,"rounding mode");
 if(argc==2&&std::string(argv[1])=="--directed"){gal::directed();return 0;}
 bool counters=argc==3&&std::string(argv[1])=="--counter";
 gal::require(argc==2||counters,"usage");
 int n=std::stoi(argv[counters?2:1]);
 gal::require(n==2||n==8||n==16||n==24||n==40||n==64,"grid");
 gal::bench(n,counters);return 0;
 }catch(const std::exception& e){std::cerr<<"GAL_FAIL "<<e.what()<<"\n";return 1;}}
#endif // GAL_SCALAR_NO_MAIN
