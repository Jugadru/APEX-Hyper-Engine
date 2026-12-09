// GAL-07: persistent static partitions, serialized caller, no sporting authority.
#define GAL_MEMORY_NO_MAIN
#include "memory.cpp"
#undef GAL_MEMORY_NO_MAIN
#include <thread>
#include <mutex>
#include <condition_variable>
#include <memory>
#include <pthread.h>
#include <sched.h>
namespace parallel07 {
using namespace gal;
using memory05::Writer;
constexpr int arms=7;
std::vector<int> cpus;
void pin(int cpu){
 cpu_set_t mask;CPU_ZERO(&mask);CPU_SET(cpu,&mask);
 require(pthread_setaffinity_np(pthread_self(),sizeof(mask),&mask)==0,"pin thread");
}
void init(){
 cpu_set_t mask;CPU_ZERO(&mask);require(sched_getaffinity(0,sizeof(mask),&mask)==0,"affinity");
 for(int i=0;i<CPU_SETSIZE&&cpus.size()<4;++i)if(CPU_ISSET(i,&mask))cpus.push_back(i);
 require(cpus.size()>=2,"two logical CPUs required");
 pin(cpus[0]);
 require(simd::supported(3),"AVX2 required");
}
bool supported(int j){return j!=6||cpus.size()>=4;}
int threads(int j){return j==4?1:j==5?2:j==6?4:0;}
struct Pool {
 std::mutex mu;std::condition_variable work,done;
 std::vector<std::thread> workers;
 bool stop=false,bad=false,measure=false;
 size_t epoch=0,pending=0,ready=0;
 const std::vector<Vehicle>* input=nullptr;Box* output=nullptr;
 std::array<size_t,65> offset{};
 Writer writer=nullptr;
 uint64_t calls=0,bytes=0;
 size_t count;
 explicit Pool(size_t n):count(n){
  require(n>0&&n<=cpus.size(),"pool size");
  try{
   workers.reserve(n);
   for(size_t i=0;i<n;++i)workers.emplace_back([this,i]{loop(i);});
   std::unique_lock<std::mutex> lock(mu);done.wait(lock,[&]{return ready==count;});
   require(!bad,"worker initialization");
  }catch(...){shutdown();throw;}
 }
 Pool(const Pool&)=delete;Pool& operator=(const Pool&)=delete;
 ~Pool(){shutdown();}
 void shutdown(){
  {std::lock_guard<std::mutex> lock(mu);stop=true;}
  work.notify_all();for(auto& t:workers)if(t.joinable())t.join();
 }
 void loop(size_t id){
  bool ok=true;
  try{pin(cpus[id]);ok=std::fegetround()==FE_TONEAREST;
#if GAL_X86
   ok=ok&&(_mm_getcsr()&0x8040)==0;
#endif
  }catch(...){ok=false;}
  std::unique_lock<std::mutex> lock(mu);
  if(!ok)bad=true;
  ++ready;done.notify_all();
  size_t seen=0;
  while(true){
   work.wait(lock,[&]{return stop||epoch!=seen;});
   if(stop)return;
   seen=epoch;
   auto* cars=input;auto* out=output;auto fn=writer;bool met=measure;
   const size_t begin=cars?cars->size()*id/count:0,end=cars?cars->size()*(id+1)/count:0;
   lock.unlock();
   bool success=true;meter::calls=meter::bytes=0;meter::enabled=met;
   try{
    for(size_t i=begin;i<end;++i){
     const auto& c=(*cars)[i];
     if(!c.triangles.empty())fn(c.triangles,c.m,out+offset[i]);
    }
   }catch(...){success=false;}
   meter::enabled=false;
   uint64_t nc=meter::calls,nb=meter::bytes;
   lock.lock();calls+=nc;bytes+=nb;if(!success)bad=true;
   --pending;if(pending==0)done.notify_all();
  }
 }
 // Caller must serialize calls. No worker access to input/output after return.
 void dispatch(const std::vector<Vehicle>* cars,Box* out,Writer fn,bool met=false){
  std::unique_lock<std::mutex> lock(mu);
  require(!bad&&pending==0&&!stop,"pool state");
  input=cars;output=out;writer=fn;measure=met;calls=bytes=0;
  offset[0]=0;if(cars)for(size_t i=0;i<cars->size();++i)offset[i+1]=offset[i]+(*cars)[i].triangles.size();
  pending=count;++epoch;work.notify_all();
  done.wait(lock,[&]{return pending==0;});
  input=nullptr;output=nullptr;
  require(!bad,"worker failure");
 }
};
struct Workspace{
 memory05::Arena arena;
 std::unique_ptr<Pool> p1,p2,p4;
 Pool& pool(int n){
  auto& p=n==1?p1:n==2?p2:p4;
  if(!p)p=std::make_unique<Pool>(n);
  return *p;
 }
};
void execute(int j,const std::vector<Vehicle>& cars,Workspace& ws,Output& fresh,bool met=false){
 if(j<2){fresh=simd::run(j,cars);return;}
 if(j==2){fresh=simd::run(3,cars);return;}
 if(j==3){ws.arena.fill(cars,memory05::select_writer(7));return;}
 auto& p=ws.pool(threads(j));ws.arena.data.resize(memory05::total(cars));
 p.dispatch(&cars,ws.arena.data.data(),memory05::select_writer(7),met);
 if(met){meter::calls+=p.calls;meter::bytes+=p.bytes;}
}
bool parity(int j,const Output& ref,const Workspace& ws,const Output& fresh){
 return j<3?equal_bits(ref,fresh):memory05::flat_equal(ref,ws.arena);
}
void check_parallel(const std::vector<Vehicle>& cars,int& comparisons){
 // Reuse pools across all directed tests, not one thread creation per fixture.
 static Workspace ws;
 auto ref=baseline(cars);
 for(int j=1;j<arms;++j)if(supported(j)){
  Output fresh;execute(j,cars,ws,fresh);require(parity(j,ref,ws,fresh),"directed parallel parity");++comparisons;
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
  check_parallel({Vehicle{std::vector<T>(17,t),m}},comparisons);
 }
 for(size_t n:{1,2,3,4,5,7,8,9,15,16,17,31,33}){
  Vehicle v;v.m={{-0.,0.,0.},{1.,-.5,2.},{.25,-.25,.5},{.125,.5,-.25},.2};
  for(size_t i=0;i<n;++i){T t=triangle(i,0);t[0][1]=-0.;v.triangles.push_back(t);}
  check_parallel({v},comparisons);
 }
 // Seeded mixed-axis adversarial finite dyadic inputs (incl signed zero and degeneracy).
 uint64_t state=0x3065103ULL;
 auto rng=[&](){state^=state<<13;state^=state>>7;state^=state<<17;return state;};
 auto dy=[&](){return double(int(rng()%8193)-4096)/1024.;};
 for(int i=0;i<256;++i){
  Vehicle v;v.m={{dy(),dy(),dy()},{dy(),dy(),dy()},{dy(),dy(),dy()},{dy(),dy(),dy()},double(i%17)/16.};
  if(i%7==0)v.m.w=V{0.,-0.,0.};
  for(int k=0;k<19;++k){T t;for(auto& p:t)for(auto& q:p)q=dy();if(k%5==0)t[2]=t[1];v.triangles.push_back(t);}
  check_parallel({v},comparisons);
 }

 // Unequal/empty vehicle partitions, changing inventory, repeated dispatch and destruction.
 Workspace ws;
 for(int epoch=0;epoch<32;++epoch){
  std::vector<Vehicle> cars(epoch%9);
  for(size_t i=0;i<cars.size();++i){
   cars[i].m={{double(epoch)/16.,0.,0.},{1.,0.,2.},{0.,.25,0.},{.125,.5,0.},.2};
   for(size_t k=0;k<(i+epoch)%19;++k)cars[i].triangles.push_back(triangle(k,i));
  }
  auto ref=baseline(cars);
  for(int j=3;j<arms;++j)if(supported(j)){
   Output fresh;execute(j,cars,ws,fresh);require(parity(j,ref,ws,fresh),"partition parity");
  }
 }
 std::cout<<"GAL_THREADS_DIRECTED {\"status\":\"PASS\",\"historical\":192,\"tail\":13,\"mixed\":256,\"partition_epochs\":32,\"comparisons\":"<<comparisons<<",\"cpus\":[";
 for(size_t i=0;i<cpus.size();++i){if(i)std::cout<<",";std::cout<<cpus[i];}
 std::cout<<"],\"supported\":[";bool first=true;for(int j=0;j<arms;++j)if(supported(j)){if(!first)std::cout<<",";first=false;std::cout<<j;}std::cout<<"]}\n";
}
void bench(int n,int mem){
 auto cars=make(n);auto in=input_hash(cars);auto base=memory05::initial(cars);auto static_hash=output_hash(baseline(cars));
 Workspace ws;
 if(mem>=0){
  require(supported(mem),"unsupported arm");
  // Pool construction measured separately; no thread creation in steady dispatch.
  uint64_t startup_ns=0;
  if(mem>=4){auto start=Clock::now();ws.pool(threads(mem));startup_ns=std::chrono::duration_cast<std::chrono::nanoseconds>(Clock::now()-start).count();}
  uint64_t first_calls=0,first_bytes=0,max_calls=0,max_bytes=0;
  for(int tick=1;tick<=4;++tick){
   memory05::motion(cars,base,tick);auto ref=baseline(cars);Output fresh;
   meter::calls=meter::bytes=0;meter::enabled=true;execute(mem,cars,ws,fresh,true);meter::enabled=false;
   require(parity(mem,ref,ws,fresh),"resource parity");
   if(tick==1){first_calls=meter::calls;first_bytes=meter::bytes;}
   else{max_calls=std::max(max_calls,meter::calls);max_bytes=std::max(max_bytes,meter::bytes);}
  }
  for(size_t i=0;i<cars.size();++i)cars[i].m=base[i];
  require(input_hash(cars)==in,"immutable input");
  struct rusage u{};require(getrusage(RUSAGE_SELF,&u)==0,"rss");
  std::cout<<"GAL_THREADS_RESOURCE {\"vehicles\":"<<n<<",\"arm\":"<<mem<<",\"peak_rss_kib\":"<<u.ru_maxrss
   <<",\"retained_bytes\":"<<ws.arena.data.capacity()*sizeof(Box)<<",\"first_new_calls\":"<<first_calls<<",\"first_new_bytes\":"<<first_bytes
   <<",\"steady_new_calls\":"<<max_calls<<",\"steady_new_bytes\":"<<max_bytes<<",\"pool_startup_ns_single\":"<<startup_ns<<"}\n";return;
 }
 std::vector<int> active;for(int j=0;j<arms;++j)if(supported(j))active.push_back(j);
 const int count=static_cast<int>(active.size());
 for(int j:active)if(j>=4){
  auto& p=ws.pool(threads(j));
  for(int i=0;i<warmups;++i)p.dispatch(nullptr,nullptr,nullptr);
  for(int i=0;i<repeats;++i){
   auto start=Clock::now();p.dispatch(nullptr,nullptr,nullptr);
   auto ns=std::chrono::duration_cast<std::chrono::nanoseconds>(Clock::now()-start).count();
   require(ns>0,"dispatch timer");
   std::cout<<"GAL_THREADS_SYNC {\"vehicles\":"<<n<<",\"arm\":"<<j<<",\"round\":"<<i<<",\"ns\":"<<ns<<"}\n";
  }
 }
 for(int i=0;i<warmups;++i){
  memory05::motion(cars,base,i+1);auto ref=baseline(cars);
  for(int j:active){Output fresh;execute(j,cars,ws,fresh);require(parity(j,ref,ws,fresh),"warmup parity");}
 }
 size_t distinct=0;Box prev{};
 for(int i=0;i<repeats;++i){
  memory05::motion(cars,base,i+warmups+1);auto ref=baseline(cars);
  if(i==0||std::memcmp(&prev,&ref[0][0],sizeof(Box)))++distinct;
  prev=ref[0][0];
  for(int k=0;k<count;++k){
   int j=active[(i+(i/count%2?count-1-k:k))%count];Output fresh;
   auto start=Clock::now();execute(j,cars,ws,fresh);
   auto ns=std::chrono::duration_cast<std::chrono::nanoseconds>(Clock::now()-start).count();
   require(ns>0&&parity(j,ref,ws,fresh),"timed parallel parity");
   std::cout<<"GAL_THREADS_SAMPLE {\"vehicles\":"<<n<<",\"round\":"<<i<<",\"arm\":"<<j<<",\"ns\":"<<ns<<",\"equal\":true}\n";
  }
 }
 for(size_t i=0;i<cars.size();++i)cars[i].m=base[i];
 require(input_hash(cars)==in&&distinct==repeats,"immutable dynamic input");
 std::cout<<"GAL_THREADS_INVENTORY {\"vehicles\":"<<n<<",\"triangles\":"<<n*faces<<",\"components\":"<<n*groups<<",\"degenerate\":"<<n*degenerate
 <<",\"input_hash\":\""<<in<<"\",\"output_hash\":\""<<static_hash<<"\",\"changed_rounds\":"<<distinct<<"}\n";
}
}
#ifndef GAL_THREADS_NO_MAIN
int main(int argc,char** argv){try{
 parallel07::init();
 if(argc==2&&std::string(argv[1])=="--directed"){parallel07::directed();return 0;}
 bool mem=argc==4&&std::string(argv[1])=="--memory";
 gal::require(argc==2||mem,"usage");
 int n=std::stoi(argv[mem?2:1]),arm=mem?std::stoi(argv[3]):-1;
 gal::require(n==2||n==8||n==16||n==24||n==40||n==64,"grid");
 gal::require(arm>=-1&&arm<parallel07::arms,"arm");
 parallel07::bench(n,arm);return 0;
 }catch(const std::exception& e){std::cerr<<"GAL_THREADS_FAIL "<<e.what()<<"\n";return 1;}}
#endif // GAL_THREADS_NO_MAIN
