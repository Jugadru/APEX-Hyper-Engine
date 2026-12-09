// GAL-08: scheduler experiments; same stable output ordinal and AVX2 arithmetic.
#define GAL_THREADS_NO_MAIN
#include "threads.cpp"
#undef GAL_THREADS_NO_MAIN
#include <atomic>
#ifdef GAL_SCHED_EXTERNAL
#include <taskflow/taskflow.hpp>
#include <taskflow/algorithm/for_each.hpp>
#include <oneapi/tbb/parallel_for.h>
#include <oneapi/tbb/task_arena.h>
#endif
namespace sched08 {
using namespace gal;
using simd::Context;
using simd::one;
using parallel07::cpus;
using parallel07::pin;
constexpr int arms=12;
#if GAL_X86
// avx2: all vector operations preserve scalar operation ordering.
__attribute__((target("avx2,no-fma"),noinline))
static void write_range(const T* in,size_t n,const Motion& m,Box* out){
 constexpr size_t W=4;
 using D=__m256d;
 Context c(m);
 const auto mid=_mm256_set1_pd(c.mid),rate=_mm256_set1_pd(c.rate);
 const auto zero=_mm256_setzero_pd();
 for(size_t k=0;k+W<=n;k+=W){
  alignas(64) double coords[9][W],bounds[6][W];
  for(size_t j=0;j<W;++j)for(size_t q=0;q<9;++q)coords[q][j]=in[k+j][q/3][q%3];
  D lo[3]={_mm256_set1_pd(inf),_mm256_set1_pd(inf),_mm256_set1_pd(inf)};
  D hi[3]={_mm256_set1_pd(-inf),_mm256_set1_pd(-inf),_mm256_set1_pd(-inf)};
  D radius=zero;
  for(int p=0;p<3;++p){
   D x=_mm256_load_pd(coords[3*p]),y=_mm256_load_pd(coords[3*p+1]),z=_mm256_load_pd(coords[3*p+2]);
   D len=_mm256_sqrt_pd((x*x+y*y)+z*z);
   // Intel MIN/MAX pick second on equal, so reverse operands to retain first scalar operand.
   radius=_mm256_max_pd(len,radius);
   D rotated[3]={x,y,z};
   if(c.rot){
    D ux=_mm256_set1_pd(c.u[0]),uy=_mm256_set1_pd(c.u[1]),uz=_mm256_set1_pd(c.u[2]);
    D co=_mm256_set1_pd(c.co),si=_mm256_set1_pd(c.si),om=_mm256_set1_pd(c.om);
    D dotp=((ux*x+uy*y)+uz*z)*om;
    rotated[0]=(x*co+(uy*z-uz*y)*si)+ux*dotp;
    rotated[1]=(y*co+(uz*x-ux*z)*si)+uy*dotp;
    rotated[2]=(z*co+(ux*y-uy*x)*si)+uz*dotp;
   }
   for(int j=0;j<3;++j){
    D q=rotated[j]+_mm256_set1_pd(c.center[j]);
    lo[j]=_mm256_min_pd(q,lo[j]);hi[j]=_mm256_max_pd(q,hi[j]);
   }
  }
  D rotpad=(radius*rate)*mid;
  for(int j=0;j<3;++j){
   D pad=(rotpad+_mm256_set1_pd(c.translation_pad[j]))+_mm256_set1_pd(guard);
   _mm256_store_pd(bounds[j],lo[j]-pad);_mm256_store_pd(bounds[j+3],hi[j]+pad);
  }
  for(size_t j=0;j<W;++j){Box box;for(int q=0;q<6;++q)box[q]=bounds[q][j];out[k+j]=box;}
 }
 for(size_t k=n/W*W;k<n;++k)out[k]=one(in[k],c);
}
#endif
struct Job{const T* input;size_t count;const Motion* motion;Box* output;};
void run_job(const Job& j){
#ifdef GAL_PROFILE_JOB
 GAL_PROFILE_JOB(j);
#endif
 require(std::fegetround()==FE_TONEAREST,"worker FP rounding");
#if GAL_X86
 require((_mm_getcsr()&0x8040)==0,"worker FTZ/DAZ");
 write_range(j.input,j.count,*j.motion,j.output);
#else
 throw std::runtime_error("AVX2 required");
#endif
}
struct ChunkPool {
 std::mutex mu;std::condition_variable work,done;
 std::vector<std::thread> workers;
 bool stop=false,bad=false,measure=false;
 size_t epoch=0,pending=0,ready=0;
 const std::vector<Job>* jobs=nullptr;
 bool dynamic=false;std::atomic<size_t> next{0};
 uint64_t calls=0,bytes=0;
 size_t count;
 explicit ChunkPool(size_t n):count(n){
  require(n>0&&n<=cpus.size(),"pool size");
  try{
   workers.reserve(n);
   for(size_t i=0;i<n;++i)workers.emplace_back([this,i]{loop(i);});
   std::unique_lock<std::mutex> lock(mu);done.wait(lock,[&]{return ready==count;});
   require(!bad,"worker initialization");
  }catch(...){shutdown();throw;}
 }
 ChunkPool(const ChunkPool&)=delete;ChunkPool& operator=(const ChunkPool&)=delete;
 ~ChunkPool(){shutdown();}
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
   auto* tasks=jobs;bool met=measure;bool dyn=dynamic;
   const size_t n=tasks?tasks->size():0,begin=n*id/count,end=n*(id+1)/count;
   lock.unlock();
   bool success=true;meter::calls=meter::bytes=0;meter::enabled=met;
   try{
    if(dyn){for(size_t i=next.fetch_add(1,std::memory_order_relaxed);i<n;i=next.fetch_add(1,std::memory_order_relaxed))run_job((*tasks)[i]);}
    else for(size_t i=begin;i<end;++i)run_job((*tasks)[i]);
   }catch(...){success=false;}
   meter::enabled=false;
   uint64_t nc=meter::calls,nb=meter::bytes;
   lock.lock();calls+=nc;bytes+=nb;if(!success)bad=true;
   --pending;if(pending==0)done.notify_all();
  }
 }
 // Caller must serialize calls. No worker access to input/output after return.
 void dispatch(const std::vector<Job>* tasks,bool dyn,bool met=false){
  std::unique_lock<std::mutex> lock(mu);
  require(!bad&&pending==0&&!stop,"pool state");
  jobs=tasks;dynamic=dyn;next.store(0,std::memory_order_relaxed);measure=met;calls=bytes=0;
  pending=count;++epoch;work.notify_all();
  done.wait(lock,[&]{return pending==0;});
  jobs=nullptr;
  require(!bad,"worker failure");
 }
};

bool supported(int j){
 if(j==3&&cpus.size()<4)return false;
#ifndef GAL_SCHED_EXTERNAL
 if(j>=8)return false;
#endif
 return j>=0&&j<arms;
}
size_t width(){return cpus.size()>=4?4:2;}
struct Affinity{
 Affinity(){
  cpu_set_t mask;CPU_ZERO(&mask);for(size_t k=0;k<width();++k)CPU_SET(cpus[k],&mask);
  require(pthread_setaffinity_np(pthread_self(),sizeof(mask),&mask)==0,"library affinity");
 }
 ~Affinity(){cpu_set_t mask;CPU_ZERO(&mask);CPU_SET(cpus[0],&mask);(void)pthread_setaffinity_np(pthread_self(),sizeof(mask),&mask);}
};
struct Workspace{
 parallel07::Workspace control;
 std::unique_ptr<ChunkPool> native;
 std::vector<Job> jobs;
#ifdef GAL_SCHED_EXTERNAL
 std::unique_ptr<tf::Executor> tfexec;
 std::unique_ptr<oneapi::tbb::task_arena> tbb;
#endif
 void prepare(int j){
  if(j==2||j==3){control.pool(j==2?2:4);return;}
  if(j<4)return;
  // All task descriptors allocated once, enough for every bounded 256-triangle chunk.
  if(jobs.capacity()==0)jobs.reserve(64*((faces+255)/256));
  if(j<=7){if(!native)native=std::make_unique<ChunkPool>(width());return;}
#ifdef GAL_SCHED_EXTERNAL
  Affinity affinity;
  if(j<=9&&!tfexec)tfexec=std::make_unique<tf::Executor>(width());
  if(j>=10&&!tbb){tbb=std::make_unique<oneapi::tbb::task_arena>(int(width()));tbb->initialize();}
#endif
 }
 size_t retained()const{return control.arena.data.capacity()*sizeof(Box)+jobs.capacity()*sizeof(Job);}
 void build(const std::vector<Vehicle>& cars,size_t grain){
  control.arena.data.resize(memory05::total(cars));jobs.clear();size_t off=0;
  for(const auto& c:cars){
   for(size_t k=0;k<c.triangles.size();k+=grain){
    size_t n=std::min(grain,c.triangles.size()-k);
    require(jobs.size()<jobs.capacity(),"descriptor capacity");
    jobs.push_back({c.triangles.data()+k,n,&c.m,control.arena.data.data()+off+k});
   }
   off+=c.triangles.size();
  }
 }
 void dispatch(int j,bool met){
  if(j<=7){native->dispatch(&jobs,j!=4,met);if(met){meter::calls+=native->calls;meter::bytes+=native->bytes;}return;}
#ifdef GAL_SCHED_EXTERNAL
  Affinity affinity;
  if(j<=9){
   tf::Taskflow graph;
   auto f=[this](size_t k){run_job(jobs[k]);};
   if(j==8)graph.for_each_index(size_t(0),jobs.size(),size_t(1),f,tf::StaticPartitioner{});
   else graph.for_each_index(size_t(0),jobs.size(),size_t(1),f,tf::GuidedPartitioner{});
   tfexec->run(graph).get();
  }else{
   tbb->execute([&]{
    auto body=[&](const oneapi::tbb::blocked_range<size_t>& range){for(size_t k=range.begin();k<range.end();++k)run_job(jobs[k]);};
    oneapi::tbb::blocked_range<size_t> range(0,jobs.size(),1);
    if(j==10)oneapi::tbb::parallel_for(range,body,oneapi::tbb::static_partitioner{});
    else oneapi::tbb::parallel_for(range,body,oneapi::tbb::auto_partitioner{});
   });
  }
#else
  throw std::runtime_error("external scheduler not built");
#endif
 }
};
void execute(int j,const std::vector<Vehicle>& cars,Workspace& ws,Output& fresh,bool met=false){
 if(j==0){fresh=baseline(cars);return;}
 if(j<=3){parallel07::execute(j==1?3:j==2?5:6,cars,ws.control,fresh,met);return;}
 ws.prepare(j);
 ws.build(cars,j==5?faces:j==7?256:2048);
 ws.dispatch(j,met);
}
bool parity(int j,const Output& ref,const Workspace& ws,const Output& fresh){
 return j==0?equal_bits(ref,fresh):memory05::flat_equal(ref,ws.control.arena);
}
void check_sched(const std::vector<Vehicle>& cars,int& comparisons){
 static Workspace ws;
 auto ref=baseline(cars);
 for(int j=1;j<arms;++j)if(supported(j)){Output fresh;execute(j,cars,ws,fresh);require(parity(j,ref,ws,fresh),"scheduler directed parity");++comparisons;}
}
void directed(){
 int comparisons=0;
 // Repeat original 192 directed fixtures with full vectors and scalar tail.
 for(int i=0;i<192;++i){
  T t=triangle(i%17,i%11);if(i%7==0)t=T{{t[0],t[0],t[0]}};
  Motion m{{double(i%5)/8.,-.25,.5},{double(i%3-1),-.5,.25},{double(i%4-2)*2.,1.,-.5},
      i<128?V{0,0,0}:V{0,double(i%2?1:-1)*.5,0},i%13==0?0.:.25};
  if(i%5==0)m.v=m.a=V{0,0,0};
  check_sched({Vehicle{std::vector<T>(17,t),m}},comparisons);
 }
 for(size_t n:{1,2,3,4,5,7,8,9,15,16,17,31,33}){
  Vehicle v;v.m={{-0.,0.,0.},{1.,-.5,2.},{.25,-.25,.5},{.125,.5,-.25},.2};
  for(size_t i=0;i<n;++i){T t=triangle(i,0);t[0][1]=-0.;v.triangles.push_back(t);}
  check_sched({v},comparisons);
 }
 // Seeded mixed-axis adversarial finite dyadic inputs (incl signed zero and degeneracy).
 uint64_t state=0x3065103ULL;
 auto rng=[&](){state^=state<<13;state^=state>>7;state^=state<<17;return state;};
 auto dy=[&](){return double(int(rng()%8193)-4096)/1024.;};
 for(int i=0;i<256;++i){
  Vehicle v;v.m={{dy(),dy(),dy()},{dy(),dy(),dy()},{dy(),dy(),dy()},{dy(),dy(),dy()},double(i%17)/16.};
  if(i%7==0)v.m.w=V{0.,-0.,0.};
  for(int k=0;k<19;++k){T t;for(auto& p:t)for(auto& q:p)q=dy();if(k%5==0)t[2]=t[1];v.triangles.push_back(t);}
  check_sched({v},comparisons);
 }


 // Unequal partitions, empty grid, short tails, chunk boundaries, repeat and changed shapes.
 for(int epoch=0;epoch<32;++epoch){
  std::vector<Vehicle> cars(epoch%9);
  for(size_t i=0;i<cars.size();++i){
   cars[i].m={{double(epoch)/16.,0.,0.},{1.,0.,2.},{0.,.25,0.},{.125,.5,0.},.2};
   size_t n=(i+epoch)%6==0?0:size_t(253+((i+epoch)%9)*257);
   for(size_t k=0;k<n;++k)cars[i].triangles.push_back(triangle(k,i));
  }
  check_sched(cars,comparisons);
 }
 std::cout<<"GAL_SCHED_DIRECTED {\"status\":\"PASS\",\"historical\":192,\"tail\":13,\"mixed\":256,\"partition_epochs\":32,\"comparisons\":"<<comparisons<<",\"workers\":"<<width()<<",\"supported\":[";
 bool first=true;for(int j=0;j<arms;++j)if(supported(j)){if(!first)std::cout<<",";first=false;std::cout<<j;}std::cout<<"]}\n";
}
void motion(std::vector<Vehicle>& cars,const std::vector<Motion>& base,int tick,int profile){
 memory05::motion(cars,base,tick);
 // Skew actual rotation costs, not artificial sleeps; full geometry unchanged.
 if(profile==1)for(size_t i=0;i<cars.size();++i)
  if(i<cars.size()/2)cars[i].m.w=V{0.,0.,0.};
  else cars[i].m.w=V{.125,.5+double(tick%7)/32.,.0625};
}
void bench(int n,int profile,int mem){
 auto cars=make(n);auto in=input_hash(cars);auto base=memory05::initial(cars);auto static_hash=output_hash(baseline(cars));
 Workspace ws;
 if(mem>=0){
  require(supported(mem),"unsupported memory arm");
  auto start=Clock::now();ws.prepare(mem);
  auto startup=std::chrono::duration_cast<std::chrono::nanoseconds>(Clock::now()-start).count();
  uint64_t first_calls=0,first_bytes=0,max_calls=0,max_bytes=0;
  for(int tick=1;tick<=4;++tick){
   motion(cars,base,tick,profile);auto ref=baseline(cars);Output fresh;
   meter::calls=meter::bytes=0;meter::enabled=true;execute(mem,cars,ws,fresh,true);meter::enabled=false;
   require(parity(mem,ref,ws,fresh),"resource parity");
   if(tick==1){first_calls=meter::calls;first_bytes=meter::bytes;}
   else{max_calls=std::max(max_calls,meter::calls);max_bytes=std::max(max_bytes,meter::bytes);}
  }
  for(size_t i=0;i<cars.size();++i)cars[i].m=base[i];require(input_hash(cars)==in,"immutable input");
  struct rusage u{};require(getrusage(RUSAGE_SELF,&u)==0,"rss");
  std::cout<<"GAL_SCHED_RESOURCE {\"vehicles\":"<<n<<",\"profile\":"<<profile<<",\"arm\":"<<mem<<",\"peak_rss_kib\":"<<u.ru_maxrss
   <<",\"retained_bytes\":"<<ws.retained()<<",\"first_new_calls\":"<<first_calls<<",\"first_new_bytes\":"<<first_bytes
   <<",\"steady_new_calls\":"<<max_calls<<",\"steady_new_bytes\":"<<max_bytes<<",\"startup_ns_single\":"<<startup
   <<",\"allocation_scope\":\""<<(mem>=8?"caller_only":"caller_and_native_workers")<<"\"}\n";return;
 }
 std::vector<int> active;for(int j=0;j<arms;++j)if(supported(j)){active.push_back(j);ws.prepare(j);}
 const int count=static_cast<int>(active.size());
 // Empty scheduler dispatch measured separately, descriptors already allocated.
 for(int j:active)if(j>=4){
  ws.jobs.clear();
  for(int i=0;i<warmups;++i)ws.dispatch(j,false);
  for(int i=0;i<repeats;++i){
   auto start=Clock::now();ws.dispatch(j,false);
   auto ns=std::chrono::duration_cast<std::chrono::nanoseconds>(Clock::now()-start).count();
   require(ns>0,"scheduler latency");
   std::cout<<"GAL_SCHED_SYNC {\"vehicles\":"<<n<<",\"profile\":"<<profile<<",\"arm\":"<<j<<",\"round\":"<<i<<",\"ns\":"<<ns<<"}\n";
  }
 }
 for(int i=0;i<warmups;++i){
  motion(cars,base,i+1,profile);auto ref=baseline(cars);
  for(int j:active){Output fresh;execute(j,cars,ws,fresh);require(parity(j,ref,ws,fresh),"warmup parity");}
 }
 size_t distinct=0;Box prev{};
 for(int i=0;i<repeats;++i){
  motion(cars,base,i+warmups+1,profile);auto ref=baseline(cars);
  if(i==0||std::memcmp(&prev,&ref[0][0],sizeof(Box)))++distinct;
  prev=ref[0][0];
  for(int k=0;k<count;++k){
   int j=active[(i+(i/count%2?count-1-k:k))%count];Output fresh;
   auto start=Clock::now();execute(j,cars,ws,fresh);
   auto ns=std::chrono::duration_cast<std::chrono::nanoseconds>(Clock::now()-start).count();
   require(ns>0&&parity(j,ref,ws,fresh),"timed scheduler parity");
   std::cout<<"GAL_SCHED_SAMPLE {\"vehicles\":"<<n<<",\"profile\":"<<profile<<",\"round\":"<<i<<",\"arm\":"<<j<<",\"ns\":"<<ns<<",\"equal\":true}\n";
  }
 }
 for(size_t i=0;i<cars.size();++i)cars[i].m=base[i];
 require(input_hash(cars)==in&&distinct==repeats,"immutable dynamic input");
 std::cout<<"GAL_SCHED_INVENTORY {\"vehicles\":"<<n<<",\"profile\":"<<profile<<",\"triangles\":"<<n*faces<<",\"components\":"<<n*groups<<",\"degenerate\":"<<n*degenerate
 <<",\"input_hash\":\""<<in<<"\",\"output_hash\":\""<<static_hash<<"\",\"changed_rounds\":"<<distinct<<"}\n";
}
}
#ifndef GAL_SCHEDULER_NO_MAIN
int main(int argc,char** argv){try{
 parallel07::init();
 if(argc==2&&std::string(argv[1])=="--directed"){sched08::directed();return 0;}
 bool mem=argc==5&&std::string(argv[1])=="--memory";
 gal::require(argc==3||mem,"usage");
 int n=std::stoi(argv[mem?2:1]),profile=std::stoi(argv[mem?3:2]),arm=mem?std::stoi(argv[4]):-1;
 gal::require(n==2||n==8||n==16||n==24||n==40||n==64,"grid");
 gal::require(profile==0||profile==1,"profile");
 gal::require(arm>=-1&&arm<sched08::arms,"arm");
 sched08::bench(n,profile,arm);return 0;
 }catch(const std::exception& e){std::cerr<<"GAL_SCHED_FAIL "<<e.what()<<"\n";return 1;}}
#endif // GAL_SCHEDULER_NO_MAIN
