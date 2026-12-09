// GAL-09: paired instrumentation A/B, per-job wall/thread CPU, and Tracy trace.
#include <array>
#include <chrono>
#include <cstdint>
#include <ctime>
#include <stdexcept>
#include <sched.h>
#ifdef GAL_TRACY
#include <tracy/Tracy.hpp>
#define GAL_ZONE(var,name,active) ZoneNamedN(var,name,active)
#else
#define GAL_ZONE(var,name,active) ((void)0)
#endif
namespace profile09 {
using Time=std::chrono::steady_clock;
constexpr size_t max_jobs=64*((28928+255)/256);
struct alignas(64) Sample{
 uint64_t wall=0,cpu=0;size_t triangles=0;int start_cpu=-1,end_cpu=-1;bool valid=false;
};
static std::array<Sample,max_jobs> samples;
static bool enabled=false,capture=false;
static uintptr_t base=0;static size_t stride=0,count=0;
uint64_t now(){return std::chrono::duration_cast<std::chrono::nanoseconds>(Time::now().time_since_epoch()).count();}
bool cpu_time(uint64_t& out) noexcept{
 timespec t{};if(clock_gettime(CLOCK_THREAD_CPUTIME_ID,&t)!=0)return false;
 out=uint64_t(t.tv_sec)*1000000000ULL+uint64_t(t.tv_nsec);return true;
}
struct JobZone{
 Sample* dest=nullptr;uint64_t start=0,cs=0;bool ok=false;
 JobZone(const void* addr,size_t triangles){
  if(!enabled)return;
  uintptr_t p=reinterpret_cast<uintptr_t>(addr);
  if(p<base||!stride||(p-base)%stride||(p-base)/stride>=count)throw std::runtime_error("profile descriptor range");
  dest=&samples[(p-base)/stride];dest->triangles=triangles;dest->start_cpu=sched_getcpu();
  ok=cpu_time(cs);start=now();
 }
 ~JobZone(){
  if(!dest)return;
  auto end=now();uint64_t ce=0;bool good=cpu_time(ce);
  dest->end_cpu=sched_getcpu();dest->wall=end-start;dest->cpu=good&&ok&&ce>=cs?ce-cs:0;
  dest->valid=good&&ok&&ce>=cs&&end>=start&&dest->start_cpu>=0&&dest->end_cpu>=0;
 }
};
}
#define GAL_PROFILE_JOB(j) GAL_ZONE(tracy_job,"GAL job",profile09::capture); profile09::JobZone gal_job_zone(&(j),(j).count)
#define GAL_SCHEDULER_NO_MAIN
#include "scheduler.cpp"
#undef GAL_SCHEDULER_NO_MAIN
#undef GAL_PROFILE_JOB
namespace profile09 {
using namespace gal;
using sched08::Workspace;
struct Timing{uint64_t total=0,build=0,dispatch=0;};
Timing execute_profile(int arm,bool on,const std::vector<Vehicle>& cars,Workspace& ws){
 // Prepare descriptors exactly as GAL-08; no instrumentation allocation during the call.
 enabled=on;
 const auto t=now();uint64_t b=0,e=0;
 {
  GAL_ZONE(whole,"GAL query",capture);
  {
   GAL_ZONE(prep,"GAL build descriptors",capture);
   ws.build(cars,arm==5?faces:2048);
  }
  b=now();
  if(on){
   count=ws.jobs.size();require(count<=samples.size(),"profile capacity");
   base=reinterpret_cast<uintptr_t>(ws.jobs.data());stride=sizeof(sched08::Job);
   for(size_t i=0;i<count;++i)samples[i]=Sample{};
  }
  const auto start_dispatch=now();
  {
   GAL_ZONE(wait,"GAL dispatch and barrier",capture);
   ws.dispatch(arm,false);
  }
  e=now();
  enabled=false;
  return {e-t,b-t,e-start_dispatch};
 }
}
void output_profile(int n,int profile,int round,int arm,const Timing& t,bool on,const Workspace& ws){
 std::cout<<"GAL_PROFILE_SAMPLE {\"vehicles\":"<<n<<",\"profile\":"<<profile<<",\"round\":"<<round
  <<",\"arm\":"<<arm<<",\"instrumented\":"<<(on?"true":"false")<<",\"ns\":"<<t.total<<",\"build_ns\":"<<t.build<<",\"dispatch_ns\":"<<t.dispatch<<",\"equal\":true";
 if(on){
  uint64_t wall=0,cpu=0,maxwall=0;size_t tris=0,migrations=0;
  std::array<uint64_t,4> cpu_sums{},wall_sums{},job_counts{},tri_counts{};
  require(count==ws.jobs.size(),"profile inventory");
  for(size_t i=0;i<count;++i){
   const auto& s=samples[i];require(s.valid&&s.triangles==ws.jobs[i].count&&s.wall>0,"job profile validity");
   require(s.start_cpu==s.end_cpu,"pinned worker migrated");
   auto it=std::find(sched08::cpus.begin(),sched08::cpus.end(),s.start_cpu);
   require(it!=sched08::cpus.end(),"unexpected worker CPU");
   size_t slot=it-sched08::cpus.begin();
   require(slot<sched08::width(),"unexpected worker slot");
   wall+=s.wall;cpu+=s.cpu;maxwall=std::max(maxwall,s.wall);tris+=s.triangles;
   cpu_sums[slot]+=s.cpu;wall_sums[slot]+=s.wall;job_counts[slot]++;tri_counts[slot]+=s.triangles;
   migrations+=s.start_cpu!=s.end_cpu;
  }
  require(tris==size_t(n)*faces&&cpu>0,"profile total");
  std::cout<<",\"jobs\":"<<count<<",\"triangles\":"<<tris<<",\"worker_wall_ns\":"<<wall<<",\"worker_cpu_ns\":"<<cpu<<",\"max_job_wall_ns\":"<<maxwall<<",\"migrations\":"<<migrations;
  auto arr=[](const char* name,const auto& xs){std::cout<<",\""<<name<<"\":[";for(size_t i=0;i<sched08::width();++i){if(i)std::cout<<",";std::cout<<xs[i];}std::cout<<"]";};
  arr("per_cpu_ns",cpu_sums);arr("per_wall_ns",wall_sums);arr("per_jobs",job_counts);arr("per_triangles",tri_counts);
 }
 std::cout<<"}\n";
}
void bench(int n,int profile,bool trace){
 auto cars=make(n);auto in=input_hash(cars);auto initial=memory05::initial(cars);
 auto static_hash=output_hash(baseline(cars));Workspace ws;ws.prepare(4);ws.prepare(5);ws.prepare(6);
 // Keep same native persistent pool and capacity. No external library in this executable.
 for(int i=0;i<warmups;++i){
  sched08::motion(cars,initial,i+1,profile);auto ref=baseline(cars);
  for(int arm:{4,5,6})for(bool on:{false,true}){
   execute_profile(arm,on,cars,ws);require(memory05::flat_equal(ref,ws.control.arena),"warmup parity");
  }
 }
 const int rounds=trace?16:repeats;
 for(int i=0;i<rounds;++i){
  sched08::motion(cars,initial,i+warmups+1,profile);auto ref=baseline(cars);
  // Paired rotating six-arm schedule: mode and instrumentation order both vary.
  for(int k=0;k<6;++k){
   int id=(i+(i/6%2?5-k:k))%6,arm=4+id/2;bool on=id%2;
   if(trace&&!on)continue;
   auto t=execute_profile(arm,on,cars,ws);
   require(t.total>0&&t.build<=t.total&&t.dispatch<=t.total&&memory05::flat_equal(ref,ws.control.arena),"profile parity");
   output_profile(n,profile,i,arm,t,on,ws);
  }
#ifdef GAL_TRACY
  if(trace)FrameMarkNamed("GAL round");
#endif
 }
 for(size_t i=0;i<cars.size();++i)cars[i].m=initial[i];require(input_hash(cars)==in,"immutable input");
 struct rusage u{};require(getrusage(RUSAGE_SELF,&u)==0,"rss");
 std::cout<<"GAL_PROFILE_INVENTORY {\"vehicles\":"<<n<<",\"profile\":"<<profile<<",\"triangles\":"<<n*faces<<",\"components\":"<<n*groups<<",\"degenerate\":"<<n*degenerate
 <<",\"input_hash\":\""<<in<<"\",\"output_hash\":\""<<static_hash<<"\",\"rounds\":"<<rounds<<",\"workers\":"<<sched08::width()<<",\"process_peak_rss_kib\":"<<u.ru_maxrss<<",\"profile_buffer_bytes\":"<<sizeof(samples)<<"}\n";
}
}
int main(int argc,char** argv){try{
 parallel07::init();
 if(argc==2&&std::string(argv[1])=="--capture"){
#ifdef GAL_TRACY
  // Wait for actual collector, bound startup time, capture only synthetic data.
  auto until=std::chrono::steady_clock::now()+std::chrono::seconds(45);
  while(!TracyIsConnected&&std::chrono::steady_clock::now()<until)std::this_thread::sleep_for(std::chrono::milliseconds(20));
  gal::require(TracyIsConnected,"Tracy collector missing");profile09::capture=true;
  profile09::bench(24,1,true);
  gal::require(TracyIsConnected,"Tracy connection lost");
  std::cout<<"GAL_TRACY_CAPTURE PASS\n";
  return 0;
#else
  throw std::runtime_error("Tracy not built");
#endif
 }
 gal::require(argc==3,"usage");
 int n=std::stoi(argv[1]),p=std::stoi(argv[2]);
 gal::require(n==2||n==8||n==16||n==24||n==40||n==64,"grid");gal::require(p==0||p==1,"profile");
 profile09::bench(n,p,false);return 0;
 }catch(const std::exception& e){std::cerr<<"GAL_PROFILE_FAIL "<<e.what()<<"\n";return 1;}}
