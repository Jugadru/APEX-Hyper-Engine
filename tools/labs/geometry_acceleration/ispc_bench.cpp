// GAL-04: compare ISPC AoS/SoA with native scalar/SIMD on identical work.
#define GAL_SIMD_NO_MAIN
#include "simd.cpp"
#undef GAL_SIMD_NO_MAIN
#include "gal_ispc_generated.h"
namespace gal04 {
using namespace gal;
constexpr int arms=8;
using Packed=std::vector<std::vector<double>>;
bool supported(int j){return j!=3||simd::supported(4);}
bool prepared(int j){return j==6||j==7;}
bool soa(int j){return j==5||j==7;}
std::vector<double> pack(const std::vector<T>& in,bool s){
 std::vector<double> a(in.size()*9);
 if(!s){std::memcpy(a.data(),in.data(),a.size()*sizeof(double));}
 else for(size_t k=0;k<in.size();++k)for(size_t q=0;q<9;++q)a[q*in.size()+k]=in[k][q/3][q%3];
 return a;
}
Packed prepare(const std::vector<Vehicle>& cars,bool s){
 Packed a;a.reserve(cars.size());for(const auto& c:cars)a.push_back(pack(c.triangles,s));return a;
}
void roundtrip(const Packed& p,const std::vector<Vehicle>& cars,bool s){
 require(p.size()==cars.size(),"packed car inventory");
 for(size_t k=0;k<cars.size();++k){
  const auto& v=cars[k].triangles;require(p[k].size()==v.size()*9,"packed triangle inventory");
  for(size_t i=0;i<v.size();++i)for(size_t q=0;q<9;++q){
   const double& x=p[k][s?q*v.size()+i:9*i+q];
   require(!std::memcmp(&x,&v[i][q/3][q%3],sizeof(double)),"coordinate/ordinal parity");
  }
 }
}
size_t bytes(const Packed& a){
 size_t n=a.capacity()*sizeof(std::vector<double>);for(const auto& p:a)n+=p.capacity()*sizeof(double);return n;
}
std::vector<Box> sweep(const std::vector<double>& in,size_t count,const Motion& m,bool s){
 require(count>0&&count<=faces&&in.size()==count*9,"bounded ABI");
 simd::Context ctx(m);
 const double c[]={ctx.mid,ctx.rate,ctx.co,ctx.si,ctx.om,ctx.u[0],ctx.u[1],ctx.u[2],
  ctx.center[0],ctx.center[1],ctx.center[2],ctx.translation_pad[0],ctx.translation_pad[1],ctx.translation_pad[2],
  ctx.rot?1.:0.,inf,guard};
 std::vector<double> flat(count*6);
 ispc::gal_sweep(in.data(),flat.data(),static_cast<int>(count),s?1:0,c);
 std::vector<Box> out(count);
 std::memcpy(out.data(),flat.data(),flat.size()*sizeof(double));
 return out;
}
Output run(int j,const std::vector<Vehicle>& cars,const Packed& a,const Packed& b){
 if(j<4)return simd::run(j==3?4:j,cars);
 require(simd::supported(3),"ISPC AVX2 unsupported");
 Output out;out.reserve(cars.size());
 bool s=soa(j);
 for(size_t i=0;i<cars.size();++i){
  const auto& v=cars[i];
  if(prepared(j))out.push_back(sweep((s?b:a)[i],v.triangles.size(),v.m,s));
  else out.push_back(sweep(pack(v.triangles,s),v.triangles.size(),v.m,s));
 }
 return out;
}
void check_ispc(const std::vector<Vehicle>& cars,int& comparisons){
 auto ref=baseline(cars);auto a=prepare(cars,false),b=prepare(cars,true);
 roundtrip(a,cars,false);roundtrip(b,cars,true);
 for(int j=1;j<arms;++j)if(supported(j)){
  require(equal_bits(ref,run(j,cars,a,b)),"ISPC directed bit parity");
  ++comparisons;
 }
}
void directed(){
 int comparisons=0;
 // Repeat original 192 directed fixtures with full vectors and scalar tail.
 for(int i=0;i<192;++i){
  T t=triangle(i%17,i%11);if(i%7==0)t=T{{t[0],t[0],t[0]}};
  Motion m{{double(i%5)/8.,-.25,.5},{double(i%3-1),-.5,.25},{double(i%4-2)*2.,1.,-.5},
      i<128?V{0,0,0}:V{0,double(i%2?1:-1)*.5,0},i%13==0?0.:.25};
  if(i%5==0)m.v=m.a=V{0,0,0};
  check_ispc({Vehicle{std::vector<T>(17,t),m}},comparisons);
 }
 for(size_t n:{1,2,3,4,5,7,8,9,15,16,17,31,33}){
  Vehicle v;v.m={{-0.,0.,0.},{1.,-.5,2.},{.25,-.25,.5},{.125,.5,-.25},.2};
  for(size_t i=0;i<n;++i){T t=triangle(i,0);t[0][1]=-0.;v.triangles.push_back(t);}
  check_ispc({v},comparisons);
 }
 // Seeded mixed-axis adversarial finite dyadic inputs (incl signed zero and degeneracy).
 uint64_t state=0x3065103ULL;
 auto rng=[&](){state^=state<<13;state^=state>>7;state^=state<<17;return state;};
 auto dy=[&](){return double(int(rng()%8193)-4096)/1024.;};
 for(int i=0;i<256;++i){
  Vehicle v;v.m={{dy(),dy(),dy()},{dy(),dy(),dy()},{dy(),dy(),dy()},{dy(),dy(),dy()},double(i%17)/16.};
  if(i%7==0)v.m.w=V{0.,-0.,0.};
  for(int k=0;k<19;++k){T t;for(auto& p:t)for(auto& q:p)q=dy();if(k%5==0)t[2]=t[1];v.triangles.push_back(t);}
  check_ispc({v},comparisons);
 }

 std::cout<<"GAL_ISPC_DIRECTED {\"status\":\"PASS\",\"historical\":192,\"tail\":13,\"mixed\":256,\"comparisons\":"<<comparisons<<",\"supported\":[";
 bool first=true;for(int j=0;j<arms;++j)if(supported(j)){if(!first)std::cout<<",";first=false;std::cout<<j;}std::cout<<"]}\n";
}
void bench(int n,int mem){
 auto cars=make(n);auto in=input_hash(cars);auto ref=baseline(cars);
 Packed a,b;
 if(mem>=0){
  require(supported(mem),"unsupported arm");
  uint64_t pc=0,pb=0;long long prep_ns=0;
  if(prepared(mem)){
   meter::calls=meter::bytes=0;meter::enabled=true;
   auto start=Clock::now();if(soa(mem))b=prepare(cars,true);else a=prepare(cars,false);
   prep_ns=std::chrono::duration_cast<std::chrono::nanoseconds>(Clock::now()-start).count();
   meter::enabled=false;pc=meter::calls;pb=meter::bytes;
   roundtrip(soa(mem)?b:a,cars,soa(mem));
  }
  meter::calls=meter::bytes=0;meter::enabled=true;auto out=run(mem,cars,a,b);meter::enabled=false;
  require(equal_bits(ref,out)&&input_hash(cars)==in,"memory parity");
  struct rusage u{};require(getrusage(RUSAGE_SELF,&u)==0,"rss");
  std::cout<<"GAL_ISPC_MEMORY {\"vehicles\":"<<n<<",\"arm\":"<<mem<<",\"peak_rss_kib\":"<<u.ru_maxrss
   <<",\"prepared_bytes\":"<<bytes(a)+bytes(b)<<",\"prep_ns_single\":"<<prep_ns<<",\"prep_new_calls\":"<<pc
   <<",\"prep_new_bytes\":"<<pb<<",\"new_calls\":"<<meter::calls<<",\"new_bytes\":"<<meter::bytes<<"}\n";return;
 }
 a=prepare(cars,false);b=prepare(cars,true);
 roundtrip(a,cars,false);roundtrip(b,cars,true);
 std::vector<int> active;for(int j=0;j<arms;++j)if(supported(j))active.push_back(j);
 int count=static_cast<int>(active.size());
 for(int i=0;i<warmups;++i)for(int j:active)require(equal_bits(ref,run(j,cars,a,b)),"warmup parity");
 for(int i=0;i<repeats;++i)for(int k=0;k<count;++k){
  int j=active[(i+(i/count%2?count-1-k:k))%count];
  auto start=Clock::now();auto out=run(j,cars,a,b);
  auto ns=std::chrono::duration_cast<std::chrono::nanoseconds>(Clock::now()-start).count();
  require(ns>0&&equal_bits(ref,out),"timed ISPC parity");
  std::cout<<"GAL_ISPC_SAMPLE {\"vehicles\":"<<n<<",\"round\":"<<i<<",\"arm\":"<<j<<",\"ns\":"<<ns<<",\"equal\":true}\n";
 }
 require(input_hash(cars)==in,"immutable input");
 roundtrip(a,cars,false);roundtrip(b,cars,true);
 std::cout<<"GAL_ISPC_INVENTORY {\"vehicles\":"<<n<<",\"triangles\":"<<n*faces<<",\"components\":"<<n*groups<<",\"degenerate\":"<<n*degenerate
 <<",\"input_hash\":\""<<in<<"\",\"output_hash\":\""<<output_hash(ref)<<"\"}\n";
}
}
int main(int argc,char** argv){try{
 gal::require(std::fegetround()==FE_TONEAREST,"rounding mode");
#if GAL_X86
 gal::require((_mm_getcsr()&0x8040)==0,"FTZ/DAZ must be disabled");
#endif
 gal::require(simd::supported(3),"ISPC AVX2 runner required");
 if(argc==2&&std::string(argv[1])=="--directed"){gal04::directed();return 0;}
 bool mem=argc==4&&std::string(argv[1])=="--memory";
 gal::require(argc==2||mem,"usage");
 int n=std::stoi(argv[mem?2:1]),arm=mem?std::stoi(argv[3]):-1;
 gal::require(n==2||n==8||n==16||n==24||n==40||n==64,"grid");
 gal::require(arm>=-1&&arm<gal04::arms,"arm");
 gal04::bench(n,arm);return 0;
 }catch(const std::exception& e){std::cerr<<"GAL_ISPC_FAIL "<<e.what()<<"\n";return 1;}}
