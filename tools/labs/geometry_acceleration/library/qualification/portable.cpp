// GAL-14: installed library, portable consumer with unchanged reference oracle.
#include <apex_gal.hpp>
#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <fstream>
#include <iostream>
#include <limits>
#include <vector>
#include <numeric>
#include <utility>
#include <stdexcept>
#include <cstring>
#include <cfenv>
#include <thread>
#include <atomic>
#include <memory>
#include <string>
#ifdef _WIN32
#define NOMINMAX
#include <windows.h>
#include <psapi.h>
#else
#include <sys/resource.h>
#endif
namespace frozen14{
#define APEX_BVH_NO_MAIN
#include "../../../../native_sat_30651/bvh.cpp"
#undef APEX_BVH_NO_MAIN
}
namespace portable14{
using namespace frozen14;
namespace api=apex::gal;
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
std::vector<Motion> initial(const std::vector<Vehicle>& cars){
 std::vector<Motion> out;out.reserve(cars.size());for(const auto& c:cars)out.push_back(c.m);return out;
}
void motion(std::vector<Vehicle>& cars,const std::vector<Motion>& base,int tick){
 for(size_t i=0;i<cars.size();++i){
  auto m=base[i];m.o[0]+=double(tick)/64.;m.o[2]+=double(tick)/32.;
  m.v[2]+=double(tick%17)/16.;m.w[1]+=double((tick+int(i))%7-3)/32.;
  m.a[0]+=double(tick%5)/64.;
  cars[i].m=m;
 }
}
void motion(std::vector<Vehicle>& cars,const std::vector<Motion>& base,int tick,int profile){
 motion(cars,base,tick);
 // Skew actual rotation costs, not artificial sleeps; full geometry unchanged.
 if(profile==1)for(size_t i=0;i<cars.size();++i)
  if(i<cars.size()/2)cars[i].m.w=V{0.,0.,0.};
  else cars[i].m.w=V{.125,.5+double(tick%7)/32.,.0625};
}

constexpr int probes=6;
using IDs=std::vector<uint32_t>;using Hits=std::vector<IDs>;
struct Stats{uint64_t checks=0,hits=0;};
using Queries=std::vector<std::array<Box,probes>>;
Queries queries(const std::vector<Vehicle>& cars,int tick){
 Queries qs(cars.size());
 constexpr double centers[probes][3]={{0,0,0},{-2,.25,1},{2,-.125,-1},{0,.5,3},{7,0,0},{0,0,-3}};
 constexpr double half[probes]={.125,.25,.5,0.,.125,.0625};
 for(size_t i=0;i<cars.size();++i)for(int p=0;p<probes;++p)for(int k=0;k<3;++k){
  double x=cars[i].m.o[k]+centers[p][k]+(k==2?double(tick%9)/32.:0.);
  qs[i][p][k]=x-half[p];qs[i][p][k+3]=x+half[p];
 }
 return qs;
}
Stats scan(const Output& boxes,const Queries& qs,Hits& out){
 require(boxes.size()==qs.size(),"query shape");out.resize(boxes.size()*probes);Stats s;
 for(size_t i=0;i<boxes.size();++i)for(int p=0;p<probes;++p){
  auto& h=out[i*probes+p];h.clear();
  for(uint32_t k=0;k<boxes[i].size();++k){++s.checks;if(overlap(boxes[i][k],qs[i][p]))h.push_back(k);}
  s.hits+=h.size();
 }
 return s;
}
std::vector<api::VehicleView> views(const std::vector<Vehicle>& cars,const Queries& q){
 std::vector<api::VehicleView> v;v.reserve(cars.size());
 for(size_t i=0;i<cars.size();++i){
  auto& c=cars[i];v.push_back({c.triangles.data(),c.triangles.size(),{c.m.o,c.m.v,c.m.a,c.m.w,c.m.h},q[i]});
 }return v;
}
void update(std::vector<api::VehicleView>& v,const std::vector<Vehicle>& cars,const Queries& q){
 for(size_t i=0;i<v.size();++i){auto& m=cars[i].m;v[i].motion={m.o,m.v,m.a,m.w,m.h};v[i].probes=q[i];}
}
void prepare(api::Session& s,const std::vector<Vehicle>& cars){
 std::vector<size_t> n;for(auto& c:cars)n.push_back(c.triangles.size());
 require(s.prepare(n.data(),n.size())==api::Status::ok,"prepare");
}
void check(api::Session& s,const Output& ref,const Hits& h){
 for(size_t i=0;i<ref.size();++i){
  api::ResultView r;require(s.result(i,r)==api::Status::ok&&r.count==ref[i].size(),"box shape");
  require(!r.count||!std::memcmp(r.boxes,ref[i].data(),r.count*sizeof(Box)),"box bit parity");
  for(size_t p=0;p<6;++p){auto& x=h[i*6+p];require(r.hit_counts[p]==x.size()&&(!x.size()||!std::memcmp(r.ids[p],x.data(),x.size()*sizeof(uint32_t))),"ID parity");}
 }
 api::ResultView r;require(s.result(ref.size(),r)==api::Status::invalid_input&&r.count==0,"out of range view");
}

uint64_t peak_bytes(){
#ifdef _WIN32
 PROCESS_MEMORY_COUNTERS m{};m.cb=sizeof(m);require(GetProcessMemoryInfo(GetCurrentProcess(),&m,sizeof(m))!=0,"peak memory");return m.PeakWorkingSetSize;
#else
 struct rusage u{};require(getrusage(RUSAGE_SELF,&u)==0,"peak memory");
#ifdef __APPLE__
 return u.ru_maxrss;
#else
 return uint64_t(u.ru_maxrss)*1024;
#endif
#endif
}
uint64_t hit_hash(const Hits& h){
 uint64_t x=14695981039346656037ULL;for(auto& v:h){uint64_t n=v.size();x=hash_bytes(x,&n,sizeof(n));x=hash_bytes(x,v.data(),v.size()*sizeof(uint32_t));}return x;
}
std::vector<int> active(){std::vector<int> a{0,1,2,3,4};if(api::avx2_available())a.push_back(5);return a;}
std::unique_ptr<api::Session> session(int j){
 return std::make_unique<api::Session>(j==1?api::Backend::scalar:j==5?api::Backend::avx2:api::Backend::automatic,j==3?2:j==4?4:1);
}
uint64_t directed_digest=14695981039346656037ULL,translation_digest=14695981039346656037ULL;
int fixture_number=0;
void check_library(const std::vector<Vehicle>& cars,int& comparisons){
 auto ref=baseline(cars);auto q=queries(cars,1);Hits h;scan(ref,q,h);auto v=views(cars,q);
 static std::vector<std::unique_ptr<api::Session>> ss;
 if(ss.empty())for(int j:active())if(j)ss.push_back(session(j));
 for(auto& s:ss){prepare(*s,cars);require(s->execute(v.data(),v.size())==api::Status::ok,"directed execute");check(*s,ref,h);++comparisons;}
 uint64_t b=output_hash(ref),ids=hit_hash(h);
 // Diagnose the frozen oracle's arithmetic without changing its results.
 if(fixture_number==229||fixture_number==231||fixture_number==262||fixture_number==264||fixture_number==270||fixture_number==278||fixture_number==298||fixture_number==315||fixture_number==385||fixture_number==386||fixture_number==398||fixture_number==407||fixture_number==414||fixture_number==431||fixture_number==433||fixture_number==434||fixture_number==446||fixture_number==449||fixture_number==452||fixture_number==454||fixture_number==458){
  auto word=[](double x){uint64_t u;std::memcpy(&u,&x,8);return u;};
  for(size_t i=0;i<cars.size();++i){
   const auto& m=cars[i].m; double mid=m.h*.5, sq=dot(m.w,m.w), rate=norm(m.w), angle=rate*mid;
   double c=std::cos(angle),sn=std::sin(angle);
   std::cout<<"GAL_PORTABLE_MATH "<<fixture_number<<" "<<i<<" "<<word(mid)<<" "<<word(sq)<<" "<<word(rate)<<" "<<word(angle)<<" "<<word(c)<<" "<<word(sn)<<" "<<word(1.-c)<<" "<<std::fegetround()<<"\n";
   if(rate==0||mid==0)continue;
   V u=mul(m.w,1./rate);
   for(size_t j=0;j<cars[i].triangles.size();++j){
    const auto& t=cars[i].triangles[j];auto rotated=rotate(t,m.w,mid);
    for(size_t k=0;k<3;++k){V p=t[k],a=mul(p,c),b=mul(cross(u,p),sn),d=mul(u,dot(u,p)*(1.-c));
     std::cout<<"GAL_PORTABLE_ROTATE "<<fixture_number<<" "<<i<<" "<<j<<" "<<k;
     for(const auto& v:{u,a,b,d,add(a,b),rotated[k]})for(double x:v)std::cout<<" "<<word(x);
     std::cout<<"\n";
    }
   }
  }
 }
 // Diagnostic only: retain independent per-fixture input, box and ID digests.
 std::cout<<"GAL_PORTABLE_CASE {\"case\":"<<fixture_number<<",\"input_hash\":\""<<input_hash(cars)<<"\",\"box_hash\":\""<<b<<"\",\"id_hash\":\""<<ids<<"\"}\n";
 // Raw binary64 words make the first differing bound inspectable without rounding.
 for(size_t i=0;i<ref.size();++i)for(size_t j=0;j<ref[i].size();++j){
  // Directed fixtures have small or uneven inventories; emit all bounds only for the first 461 cases.
  if(fixture_number>=461)break;
  std::cout<<"GAL_PORTABLE_BOUND "<<fixture_number<<" "<<i<<" "<<j;
  for(double value:ref[i][j]){uint64_t bits;std::memcpy(&bits,&value,sizeof(bits));std::cout<<" "<<bits;}
  std::cout<<"\n";
 }
 directed_digest=hash_bytes(hash_bytes(directed_digest,&b,8),&ids,8);
 if(fixture_number<128)translation_digest=hash_bytes(hash_bytes(translation_digest,&b,8),&ids,8);
 ++fixture_number;
}
void lifecycle(){
 using api::Status;
 auto s=std::make_unique<api::Session>(api::Backend::automatic,4);api::ResultView result;
 require(s->execute(nullptr,0)==Status::not_prepared,"unprepared");
 auto cars=make(2);for(auto& c:cars)c.triangles.resize(17);
 auto q=portable14::queries(cars,1);auto v=views(cars,q);
 prepare(*s,cars);require(s->result(0,result)==Status::not_prepared,"before execution");
 auto good=[&]{require(s->execute(v.data(),v.size())==Status::ok,"recover");auto r=baseline(cars);Hits h;portable14::scan(r,q,h);check(*s,r,h);};
 auto rejected=[&]{require(s->result(0,result)==Status::not_prepared&&result.boxes==nullptr,"stale result");good();};
 good();
 auto bad=v;bad[0].count++;require(s->execute(bad.data(),bad.size())==Status::invalid_input,"shape rejection");rejected();
 bad=v;bad[0].triangles=nullptr;require(s->execute(bad.data(),bad.size())==Status::invalid_input,"null rejection");rejected();
 bad=v;bad[0].motion.h=-1;require(s->execute(bad.data(),bad.size())==Status::invalid_input,"duration rejection");rejected();
 bad=v;bad[0].motion.v[0]=std::numeric_limits<double>::infinity();require(s->execute(bad.data(),bad.size())==Status::invalid_input,"motion rejection");rejected();
 bad=v;bad[0].probes[0][0]=1e5;require(s->execute(bad.data(),bad.size())==Status::invalid_input,"probe rejection");rejected();
 bad=v;auto t=cars[0].triangles;t[0][0][0]=std::numeric_limits<double>::quiet_NaN();bad[0].triangles=t.data();require(s->execute(bad.data(),bad.size())==Status::invalid_input,"NaN rejection");rejected();
 require(s->execute(nullptr,2)==Status::invalid_input,"null batch");rejected();
 require(s->prepare(nullptr,129)==Status::invalid_input,"grid cap");rejected();
 size_t over=api::max_triangles+1;require(s->prepare(&over,1)==Status::invalid_input,"face cap");rejected();
 require(std::fesetround(FE_DOWNWARD)==0,"set rounding");auto st=s->execute(v.data(),v.size());require(std::fesetround(FE_TONEAREST)==0&&st==Status::invalid_input,"rounding rejection");rejected();
 api::Session invalid(api::Backend::scalar,3);require(invalid.prepare(nullptr,0)==Status::unsupported,"unsupported worker count");
 require(s->prepare(nullptr,0)==Status::ok&&s->execute(nullptr,0)==Status::ok&&s->result(0,result)==Status::invalid_input,"empty");
 // Independent sessions simultaneously on separate caller threads.
 std::atomic<int> ok{0};std::thread t1([&]{auto x=std::make_unique<api::Session>(api::Backend::scalar,1);prepare(*x,cars);if(x->execute(v.data(),v.size())==Status::ok)++ok;});
 std::thread t2([&]{auto x=std::make_unique<api::Session>(api::Backend::automatic,2);prepare(*x,cars);if(x->execute(v.data(),v.size())==Status::ok)++ok;});
 t1.join();t2.join();require(ok==2,"independent sessions");
}

void directed(){
 int comparisons=0;
 // Repeat original 192 directed fixtures with full vectors and scalar tail.
 for(int i=0;i<192;++i){
  T t=triangle(i%17,i%11);if(i%7==0)t=T{{t[0],t[0],t[0]}};
  Motion m{{double(i%5)/8.,-.25,.5},{double(i%3-1),-.5,.25},{double(i%4-2)*2.,1.,-.5},
      i<128?V{0,0,0}:V{0,double(i%2?1:-1)*.5,0},i%13==0?0.:.25};
  if(i%5==0)m.v=m.a=V{0,0,0};
  check_library({Vehicle{std::vector<T>(17,t),m}},comparisons);
 }
 for(size_t n:{1,2,3,4,5,7,8,9,15,16,17,31,33}){
  Vehicle v;v.m={{-0.,0.,0.},{1.,-.5,2.},{.25,-.25,.5},{.125,.5,-.25},.2};
  for(size_t i=0;i<n;++i){T t=triangle(i,0);t[0][1]=-0.;v.triangles.push_back(t);}
  check_library({v},comparisons);
 }
 // Seeded mixed-axis adversarial finite dyadic inputs (incl signed zero and degeneracy).
 uint64_t state=0x3065103ULL;
 auto rng=[&](){state^=state<<13;state^=state>>7;state^=state<<17;return state;};
 auto dy=[&](){return double(int(rng()%8193)-4096)/1024.;};
 for(int i=0;i<256;++i){
  Vehicle v;v.m={{dy(),dy(),dy()},{dy(),dy(),dy()},{dy(),dy(),dy()},{dy(),dy(),dy()},double(i%17)/16.};
  if(i%7==0)v.m.w=V{0.,-0.,0.};
  for(int k=0;k<19;++k){T t;for(auto& p:t)for(auto& q:p)q=dy();if(k%5==0)t[2]=t[1];v.triangles.push_back(t);}
  check_library({v},comparisons);
 }


 // Unequal partitions, empty grid, short tails, chunk boundaries, repeat and changed shapes.
 for(int epoch=0;epoch<32;++epoch){
  std::vector<Vehicle> cars(epoch%9);
  for(size_t i=0;i<cars.size();++i){
   cars[i].m={{double(epoch)/16.,0.,0.},{1.,0.,2.},{0.,.25,0.},{.125,.5,0.},.2};
   size_t n=(i+epoch)%6==0?0:size_t(253+((i+epoch)%9)*257);
   for(size_t k=0;k<n;++k)cars[i].triangles.push_back(triangle(k,i));
  }
  check_library(cars,comparisons);
 }

 for(size_t n:{64,65,96,128}){
  std::vector<Vehicle> cars(n);
  for(size_t i=0;i<n;++i){cars[i].m={{double(i%8)*6.,0.,double(i/8)*9.},{1.,0.,2.},{0.,.25,0.},{.125,.5,0.},.2};for(size_t k=0;k<i%19;++k)cars[i].triangles.push_back(triangle(k,i));}
  check_library(cars,comparisons);
 }

 lifecycle();
 if(!api::avx2_available()){
  api::Session s(api::Backend::avx2,1);require(s.prepare(nullptr,0)==api::Status::unsupported,"unsupported explicit AVX2");
 }
 require(fixture_number==497,"fixture inventory");
 std::cout<<"GAL_PORTABLE_DIRECTED {\"status\":\"PASS\",\"cases\":497,\"comparisons\":"<<comparisons<<",\"invalid_rejections\":11,\"independent_sessions\":2,\"avx2\":"<<(api::avx2_available()?"true":"false")<<",\"translation_hash\":\""<<translation_digest<<"\",\"directed_hash\":\""<<directed_digest<<"\"}\n";
}
void bench(int n,int p,int mem){
 auto cars=make(n);const auto in=input_hash(cars);const auto base=initial(cars);
 size_t deg=0;for(auto& c:cars)for(auto& t:c.triangles){T e;if(!edges(t,e))++deg;}
 require(deg==size_t(n)*degenerate,"degeneration count");
 auto static_hash=output_hash(baseline(cars));auto q=queries(cars,0);auto v=views(cars,q);
 auto aa=active();std::array<std::unique_ptr<api::Session>,6> ss;
 auto setup=[&](int j){if(j){ss[j]=session(j);prepare(*ss[j],cars);}};
 auto trial=[&](int j,const Output& ref,const Hits& h){
  Output b;Hits got;auto t=Clock::now();
  if(j==0){b=baseline(cars);scan(b,q,got);}
  else require(ss[j]->execute(v.data(),v.size())==api::Status::ok,"execute");
  auto ns=std::chrono::duration_cast<std::chrono::nanoseconds>(Clock::now()-t).count();
  if(j==0){require(b.size()==ref.size()&&got==h,"reference IDs");for(size_t i=0;i<b.size();++i)require(b[i].size()==ref[i].size()&&(!b[i].size()||!std::memcmp(b[i].data(),ref[i].data(),b[i].size()*sizeof(Box))),"reference bits");}
  else check(*ss[j],ref,h);
  require(ns>0,"timer");return ns;
 };
 if(mem>=0){
  require(std::find(aa.begin(),aa.end(),mem)!=aa.end(),"unsupported resource");
  setup(mem);
  for(int tick=1;tick<=4;++tick){motion(cars,base,tick,p);q=queries(cars,tick);update(v,cars,q);auto ref=baseline(cars);Hits h;scan(ref,q,h);trial(mem,ref,h);}
  std::cout<<"GAL_PORTABLE_RESOURCE {\"vehicles\":"<<n<<",\"profile\":"<<p<<",\"arm\":"<<mem<<",\"peak_bytes\":"<<peak_bytes()<<",\"retained_bytes\":"<<(mem?ss[mem]->retained_bytes():0)<<"}\n";
 }else{
  for(int j:aa)setup(j);
  int count=static_cast<int>(aa.size());Box prev{};size_t distinct=0;
  for(int i=-warmups;i<repeats;++i){
   int tick=i+warmups+1;motion(cars,base,tick,p);q=queries(cars,tick);update(v,cars,q);auto ref=baseline(cars);Hits h;auto st=scan(ref,q,h);
   require(st.checks==size_t(n)*faces*probes,"full oracle");
   if(i>=0){
    if(i==0||std::memcmp(&prev,&ref[0][0],sizeof(Box)))++distinct;prev=ref[0][0];
    std::cout<<"GAL_PORTABLE_ORACLE {\"round\":"<<i<<",\"box_hash\":\""<<output_hash(ref)<<"\",\"id_hash\":\""<<hit_hash(h)<<"\",\"hits\":"<<st.hits<<",\"checks\":"<<st.checks<<"}\n";
   }
   for(int k=0;k<count;++k){
    int j=aa[i<0?k:(i+(i/count%2?count-1-k:k))%count];auto ns=trial(j,ref,h);
    if(i>=0)std::cout<<"GAL_PORTABLE_SAMPLE {\"round\":"<<i<<",\"arm\":"<<j<<",\"ns\":"<<ns<<",\"equal\":true}\n";
   }
  }
  require(distinct==repeats,"changed motion");
  std::cout<<"GAL_PORTABLE_INVENTORY {\"vehicles\":"<<n<<",\"profile\":"<<p<<",\"triangles\":"<<n*faces<<",\"components\":"<<n*groups<<",\"degenerate\":"<<deg<<",\"input_hash\":\""<<in<<"\",\"output_hash\":\""<<static_hash<<"\",\"changed_rounds\":"<<distinct<<"}\n";
 }
 for(size_t i=0;i<cars.size();++i)cars[i].m=base[i];require(input_hash(cars)==in,"immutable input");
}
}
int main(int argc,char** argv){try{
 uint16_t endian=1;portable14::require(*reinterpret_cast<unsigned char*>(&endian)==1,"little endian");
 if(argc==2&&std::string(argv[1])=="--directed"){portable14::directed();return 0;}
 bool mem=argc==5&&std::string(argv[1])=="--memory";portable14::require(argc==3||mem,"usage");
 int n=std::stoi(argv[mem?2:1]),p=std::stoi(argv[mem?3:2]),j=mem?std::stoi(argv[4]):-1;
 portable14::require(n==2||n==8||n==16||n==24||n==40||n==64||n==96||n==128,"grid");portable14::require(p==0||p==1,"profile");
 portable14::bench(n,p,j);return 0;
 }catch(const std::exception& e){std::cerr<<"GAL_PORTABLE_FAIL "<<e.what()<<"\n";return 1;}}
