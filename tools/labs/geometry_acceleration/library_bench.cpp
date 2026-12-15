// GAL-13: independent consumer comparison against frozen benchmark oracle.
#define GAL_GRID_NO_MAIN
#include "large_grid.cpp"
#undef GAL_GRID_NO_MAIN
#include "library/apex_gal.hpp"
namespace library13{
using namespace gal;
namespace api=apex::gal;
using spatial10::Hits;using spatial10::Queries;
constexpr int arms=6;
int width(){return parallel07::cpus.size()>=4?4:2;}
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
std::unique_ptr<api::Session> session(int j){
 sched08::Affinity affinity;
 return std::make_unique<api::Session>(j==3?api::Backend::scalar:j==4?api::Backend::avx2:api::Backend::automatic,j==5?width():1);
}
void check_library(const std::vector<Vehicle>& cars,int& comparisons){
 auto ref=baseline(cars);auto q=spatial10::queries(cars,1);Hits h;spatial10::scan(ref,q,h);auto v=views(cars,q);
 static auto s1=session(3),s2=session(4),s3=session(5);
 for(auto* s:{s1.get(),s2.get(),s3.get()}){
  prepare(*s,cars);require(s->execute(v.data(),v.size())==api::Status::ok,"directed execute");check(*s,ref,h);++comparisons;
 }
}
void lifecycle(){
 using api::Status;
 auto s=session(5);api::ResultView result;
 require(s->execute(nullptr,0)==Status::not_prepared,"unprepared");
 auto cars=make(2);for(auto& c:cars)c.triangles.resize(17);
 auto q=spatial10::queries(cars,1);auto v=views(cars,q);
 prepare(*s,cars);require(s->result(0,result)==Status::not_prepared,"before execution");
 auto good=[&]{require(s->execute(v.data(),v.size())==Status::ok,"recover");auto r=baseline(cars);Hits h;spatial10::scan(r,q,h);check(*s,r,h);};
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
 std::atomic<int> ok{0};std::thread t1([&]{auto x=session(3);prepare(*x,cars);if(x->execute(v.data(),v.size())==Status::ok)++ok;});
 std::thread t2([&]{auto x=session(4);prepare(*x,cars);if(x->execute(v.data(),v.size())==Status::ok)++ok;});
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
 std::cout<<"GAL_LIBRARY_DIRECTED {\"status\":\"PASS\",\"comparisons\":"<<comparisons<<",\"invalid_rejections\":11,\"independent_sessions\":2,\"extended_shapes\":4}\n";
}
void bench(int n,int profile,int mem){
 auto cars=make(n);auto in=input_hash(cars);auto base=memory05::initial(cars);auto static_hash=output_hash(baseline(cars));auto q=spatial10::queries(cars,0);auto v=views(cars,q);
 grid12::Workspace w;grid12::Pools pools;Hits fresh_hits;
 std::array<std::unique_ptr<api::Session>,3> sessions;
 auto setup=[&](int j){
  if(j==1||j==2){w.prepare(cars);if(j==2)pools.get(width());}
  if(j>=3){sessions[j-3]=session(j);prepare(*sessions[j-3],cars);}
 };
 auto trial=[&](int j,const Output& ref,const Hits& h,bool met){
  Output fresh;
  auto start=Clock::now();
  if(j<3)grid12::execute(j==0?0:j==1?2:width()==4?8:7,cars,q,w,pools,fresh,fresh_hits,met);
  else require(sessions[j-3]->execute(v.data(),v.size())==api::Status::ok,"library execution");
  auto ns=spatial10::elapsed(start,Clock::now());
  if(met)meter::enabled=false;
  if(j<3)grid12::check(j,ref,h,w,fresh,fresh_hits);
  else check(*sessions[j-3],ref,h);
  require(ns>0,"timer");return ns;
 };
 if(mem>=0){
  auto start=Clock::now();setup(mem);auto prep=spatial10::elapsed(start,Clock::now());
  uint64_t first=0,first_bytes=0,steady=0,steady_bytes=0;
  for(int tick=1;tick<=4;++tick){
   sched08::motion(cars,base,tick,profile);q=spatial10::queries(cars,tick);update(v,cars,q);auto ref=baseline(cars);Hits h;spatial10::scan(ref,q,h);
   meter::calls=meter::bytes=0;meter::enabled=true;trial(mem,ref,h,true);meter::enabled=false;
   if(tick==1){first=meter::calls;first_bytes=meter::bytes;}else{steady=std::max(steady,meter::calls);steady_bytes=std::max(steady_bytes,meter::bytes);}
  }
  struct rusage u{};require(getrusage(RUSAGE_SELF,&u)==0,"rss");
  size_t retained=mem>=3?sessions[mem-3]->retained_bytes():w.retained()+grid12::hit_bytes(fresh_hits);
  std::cout<<"GAL_LIBRARY_RESOURCE {\"vehicles\":"<<n<<",\"profile\":"<<profile<<",\"arm\":"<<mem<<",\"rss_kib\":"<<u.ru_maxrss<<",\"retained_bytes\":"<<retained<<",\"setup_ns\":"<<prep<<",\"first_new_calls\":"<<first<<",\"first_new_bytes\":"<<first_bytes<<",\"steady_new_calls\":"<<steady<<",\"steady_new_bytes\":"<<steady_bytes<<"}\n";
 }else{
  for(int j=0;j<arms;++j)setup(j);
  for(int i=-warmups;i<repeats;++i){
   int tick=i+warmups+1;sched08::motion(cars,base,tick,profile);q=spatial10::queries(cars,tick);update(v,cars,q);
   auto ref=baseline(cars);Hits h;auto o=spatial10::scan(ref,q,h);require(o.checks==size_t(n)*faces*6,"oracle coverage");
   for(int k=0;k<arms;++k){
    int j=i<0?k:(i+(i/arms%2?arms-1-k:k))%arms;auto ns=trial(j,ref,h,false);
    if(i>=0)std::cout<<"GAL_LIBRARY_SAMPLE {\"vehicles\":"<<n<<",\"profile\":"<<profile<<",\"round\":"<<i<<",\"arm\":"<<j<<",\"ns\":"<<ns<<",\"equal\":true,\"checks\":"<<o.checks<<",\"hits\":"<<o.hits<<",\"hit_hash\":\""<<spatial10::hits_hash(h)<<"\"}\n";
   }
  }
  std::cout<<"GAL_LIBRARY_INVENTORY {\"vehicles\":"<<n<<",\"profile\":"<<profile<<",\"triangles\":"<<n*faces<<",\"input_hash\":\""<<in<<"\",\"output_hash\":\""<<static_hash<<"\",\"workers\":"<<width()<<"}\n";
 }
 for(size_t i=0;i<cars.size();++i)cars[i].m=base[i];require(input_hash(cars)==in,"immutable input");
}
}
int main(int argc,char** argv){try{
 parallel07::init();gal::require(apex::gal::avx2_available(),"AVX2 control");
 if(argc==2&&std::string(argv[1])=="--directed"){library13::directed();return 0;}
 bool mem=argc==5&&std::string(argv[1])=="--memory";gal::require(argc==3||mem,"usage");
 int n=std::stoi(argv[mem?2:1]),p=std::stoi(argv[mem?3:2]),arm=mem?std::stoi(argv[4]):-1;
 gal::require(n==2||n==8||n==16||n==24||n==40||n==64||n==96||n==128,"grid");gal::require(p==0||p==1,"profile");gal::require(arm>=-1&&arm<6,"arm");
 library13::bench(n,p,arm);return 0;
 }catch(const std::exception& e){std::cerr<<"GAL_LIBRARY_FAIL "<<e.what()<<"\n";return 1;}}
