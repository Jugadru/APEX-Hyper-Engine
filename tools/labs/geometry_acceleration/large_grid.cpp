// GAL-12: full synthetic sweep + six exact range queries per vehicle.
// No changes to the sporting grid limits, production code, or previous lab limits.
#define GAL_SPATIAL_NO_MAIN
#include "spatial.cpp"
#undef GAL_SPATIAL_NO_MAIN
namespace grid12 {
using namespace gal;
using spatial10::Hits;using spatial10::Queries;using spatial10::probes;using spatial10::elapsed;
constexpr int arms=9;constexpr size_t max_grid=128;
bool supported(int j){return j>=0&&j<arms&&((j!=4&&j!=6&&j!=8)||parallel07::cpus.size()>=4);}
int workers(int j){return j<3?1:(j%2==1?2:4);}
bool fused(int j){return j==2||j>=7;}
bool dynamic(int j){return j>=5;}
size_t validate_shape(const std::vector<Vehicle>& cars){
 require(cars.size()<=max_grid,"grid bound");
 size_t n=0;for(const auto& c:cars){require(c.triangles.size()<=faces,"face bound");n+=c.triangles.size();}
 return n;
}
struct Workspace{
 Output boxes;Hits hits;
 void prepare(const std::vector<Vehicle>& cars){
  validate_shape(cars);boxes.resize(cars.size());hits.resize(cars.size()*probes);
  for(size_t i=0;i<cars.size();++i){
   size_t n=cars[i].triangles.size();boxes[i].resize(n);
   // Reserve exact worst-case result capacity; no hidden result truncation.
   for(int p=0;p<probes;++p)hits[i*probes+p].reserve(n);
  }
 }
 size_t retained()const{
  size_t n=boxes.capacity()*sizeof(std::vector<Box>)+hits.capacity()*sizeof(spatial10::IDs);
  for(const auto& b:boxes)n+=b.capacity()*sizeof(Box);
  for(const auto& h:hits)n+=h.capacity()*sizeof(uint32_t);return n;
 }
};
enum Phase{SWEEP,LOOKUP,FUSED};
void lookup_one(const std::vector<Box>& b,const std::array<Box,probes>& q,Hits& hits,size_t i){
 for(int p=0;p<probes;++p){
  auto& h=hits[i*probes+p];h.clear();
  for(uint32_t k=0;k<b.size();++k)if(overlap(b[k],q[p]))h.push_back(k);
 }
}
void job(const std::vector<Vehicle>& cars,const Queries& qs,Workspace& ws,size_t i,Phase phase){
 require(std::fegetround()==FE_TONEAREST,"worker rounding");
#if GAL_X86
 require((_mm_getcsr()&0x8040)==0,"worker FTZ/DAZ");
 const auto& car=cars[i];auto& b=ws.boxes[i];
 if(phase!=LOOKUP&&!b.empty())sched08::write_range(car.triangles.data(),car.triangles.size(),car.m,b.data());
 if(phase!=SWEEP)lookup_one(b,qs[i],ws.hits,i);
#else
 throw std::runtime_error("AVX2 required");
#endif
}
struct Pool{
 std::mutex mu;std::condition_variable work,done;
 std::vector<std::thread> threads;const size_t width;
 bool stop=false,bad=false,dyn=false,met=false;
 size_t epoch=0,ready=0,pending=0;std::atomic<size_t> next{0};
 const std::vector<Vehicle>* cars=nullptr;const Queries* qs=nullptr;Workspace* ws=nullptr;Phase phase=SWEEP;
 uint64_t calls=0,bytes=0;
 explicit Pool(size_t n):width(n){
  require(n>0&&n<=parallel07::cpus.size(),"worker capacity");
  try{
   threads.reserve(n);
   for(size_t i=0;i<n;++i)threads.emplace_back([this,i]{loop(i);});
   std::unique_lock<std::mutex> lock(mu);done.wait(lock,[&]{return ready==width;});
   require(!bad,"worker init");
  }catch(...){shutdown();throw;}
 }
 Pool(const Pool&)=delete;Pool& operator=(const Pool&)=delete;
 ~Pool(){shutdown();}
 void shutdown(){
  {std::lock_guard<std::mutex> lock(mu);stop=true;}
  work.notify_all();for(auto& t:threads)if(t.joinable())t.join();
 }
 void loop(size_t id){
  bool ok=true;try{parallel07::pin(parallel07::cpus[id]);}catch(...){ok=false;}
  std::unique_lock<std::mutex> lock(mu);if(!ok)bad=true;
  ++ready;done.notify_all();size_t seen=0;
  while(true){
   work.wait(lock,[&]{return stop||epoch!=seen;});if(stop)return;seen=epoch;
   auto* c=cars;auto* q=qs;auto* w=ws;auto p=phase;bool d=dyn,m=met;
   size_t n=c->size();lock.unlock();
   bool success=true;meter::calls=meter::bytes=0;meter::enabled=m;
   try{
    if(d){for(size_t i=next.fetch_add(1,std::memory_order_relaxed);i<n;i=next.fetch_add(1,std::memory_order_relaxed))job(*c,*q,*w,i,p);}
    else for(size_t i=n*id/width;i<n*(id+1)/width;++i)job(*c,*q,*w,i,p);
   }catch(...){success=false;}
   meter::enabled=false;auto nc=meter::calls,nb=meter::bytes;
   lock.lock();calls+=nc;bytes+=nb;if(!success)bad=true;
   if(--pending==0)done.notify_all();
  }
 }
 // A single serialized caller; barrier completes before input/output lifetime ends.
 void dispatch(const std::vector<Vehicle>& c,const Queries& q,Workspace& w,Phase p,bool d,bool m){
  std::unique_lock<std::mutex> lock(mu);
  require(!stop&&!bad&&pending==0,"pool state");
  cars=&c;qs=&q;ws=&w;phase=p;dyn=d;met=m;calls=bytes=0;next.store(0,std::memory_order_relaxed);
  pending=width;++epoch;work.notify_all();done.wait(lock,[&]{return pending==0;});
  cars=nullptr;qs=nullptr;ws=nullptr;require(!bad,"worker failure");
 }
};
struct Pools{
 std::unique_ptr<Pool> p2,p4;
 Pool& get(int n){
  auto& p=n==2?p2:p4;if(!p)p=std::make_unique<Pool>(n);return *p;
 }
};
struct Timing{uint64_t ns=0,sweep=0,lookup=0,fused_ns=0;};
Timing execute(int arm,const std::vector<Vehicle>& cars,const Queries& qs,Workspace& ws,Pools& pools,Output& fresh,Hits& fresh_hits,bool met=false){
 require(cars.size()==qs.size(),"query shape");
 auto start=Clock::now();
 if(arm==0){
  fresh=baseline(cars);auto mid=Clock::now();spatial10::scan(fresh,qs,fresh_hits);auto end=Clock::now();
  return {elapsed(start,end),elapsed(start,mid),elapsed(mid,end),0};
 }
 auto run=[&](Phase p){
  if(arm<3){for(size_t i=0;i<cars.size();++i)job(cars,qs,ws,i,p);}
  else{
   auto& pool=pools.get(workers(arm));pool.dispatch(cars,qs,ws,p,dynamic(arm),met);
   if(met){meter::calls+=pool.calls;meter::bytes+=pool.bytes;}
  }
 };
 if(fused(arm)){run(FUSED);auto end=Clock::now();return {elapsed(start,end),0,0,elapsed(start,end)};}
 run(SWEEP);auto mid=Clock::now();run(LOOKUP);auto end=Clock::now();
 return {elapsed(start,end),elapsed(start,mid),elapsed(mid,end),0};
}
bool same_boxes(const Output& a,const Output& b){
 if(a.size()!=b.size())return false;
 for(size_t i=0;i<a.size();++i)if(a[i].size()!=b[i].size()||(!a[i].empty()&&std::memcmp(a[i].data(),b[i].data(),a[i].size()*sizeof(Box))))return false;
 return true;
}
void check(int arm,const Output& ref,const Hits& hits,const Workspace& ws,const Output& fresh,const Hits& fresh_hits){
 require(same_boxes(ref,arm?ws.boxes:fresh)&&hits==(arm?ws.hits:fresh_hits),"full pipeline bitwise box and exact ID parity");
}
uint64_t input_prefix(const std::vector<Vehicle>& cars,size_t n){
 require(n<=cars.size(),"prefix");
 uint64_t h=14695981039346656037ULL;
 for(size_t i=0;i<n;++i){
  const auto& c=cars[i];h=hash_bytes(h,c.triangles.data(),c.triangles.size()*sizeof(T));
  for(const V* p:{&c.m.o,&c.m.v,&c.m.a,&c.m.w})h=hash_bytes(h,p->data(),sizeof(V));
  h=hash_bytes(h,&c.m.h,sizeof(double));
 }return h;
}
uint64_t output_prefix(const Output& b,size_t n){
 require(n<=b.size(),"prefix");uint64_t h=14695981039346656037ULL;
 for(size_t i=0;i<n;++i)h=hash_bytes(h,b[i].data(),b[i].size()*sizeof(Box));return h;
}
size_t hit_bytes(const Hits& h){
 size_t n=h.capacity()*sizeof(spatial10::IDs);for(const auto& v:h)n+=v.capacity()*sizeof(uint32_t);return n;
}
void check_grid(const std::vector<Vehicle>& cars,int& comparisons){
 static Pools pools;
 auto ref=baseline(cars);auto qs=spatial10::queries(cars,1);Hits hits;spatial10::scan(ref,qs,hits);Workspace ws;ws.prepare(cars);
 for(int j=1;j<arms;++j)if(supported(j)){
  if(j>=3)pools.get(workers(j));
  Output fresh;Hits fresh_hits;execute(j,cars,qs,ws,pools,fresh,fresh_hits);
  check(j,ref,hits,ws,fresh,fresh_hits);++comparisons;
 }
}
void adversarial(){
 const Box origin{0.,-0.,0.,0.,0.,0.};double beyond=std::nextafter(guard,inf);
 for(int mode=0;mode<8;++mode){
  Output b(1);size_t n=mode==0?0:mode==1?1:mode==2?16:mode==3?17:mode==4?33:mode==5?257:mode==6?1025:4097;
  for(size_t i=0;i<n;++i){
   if(mode<=3)b[0].push_back(origin);
   else if(i%7==0)b[0].push_back(Box{guard,0,0,guard,0,0});
   else if(i%7==1)b[0].push_back(Box{beyond,0,0,beyond,0,0});
   else if(i%7==2)b[0].push_back(Box{-100.,0.,0.,100.,0.,0.});
   else{double x=double(int(i%97)-48)/8.;b[0].push_back(Box{x,-.25,0.,x+.125,.25,.125});}
  }
  Queries q(1);q[0]={origin,Box{-200,-200,-200,200,200,200},Box{200,200,200,201,201,201},Box{-1,-1,-1,1,1,1},Box{guard,0,0,guard,0,0},Box{-0.,-0.,-0.,0.,0.,0.}};
  Hits ref,h(probes);spatial10::scan(b,q,ref);lookup_one(b[0],q[0],h,0);
  require(h==ref&&ref[1].size()==n&&ref[2].empty(),"guard/all/none parity");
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
  check_grid({Vehicle{std::vector<T>(17,t),m}},comparisons);
 }
 for(size_t n:{1,2,3,4,5,7,8,9,15,16,17,31,33}){
  Vehicle v;v.m={{-0.,0.,0.},{1.,-.5,2.},{.25,-.25,.5},{.125,.5,-.25},.2};
  for(size_t i=0;i<n;++i){T t=triangle(i,0);t[0][1]=-0.;v.triangles.push_back(t);}
  check_grid({v},comparisons);
 }
 // Seeded mixed-axis adversarial finite dyadic inputs (incl signed zero and degeneracy).
 uint64_t state=0x3065103ULL;
 auto rng=[&](){state^=state<<13;state^=state>>7;state^=state<<17;return state;};
 auto dy=[&](){return double(int(rng()%8193)-4096)/1024.;};
 for(int i=0;i<256;++i){
  Vehicle v;v.m={{dy(),dy(),dy()},{dy(),dy(),dy()},{dy(),dy(),dy()},{dy(),dy(),dy()},double(i%17)/16.};
  if(i%7==0)v.m.w=V{0.,-0.,0.};
  for(int k=0;k<19;++k){T t;for(auto& p:t)for(auto& q:p)q=dy();if(k%5==0)t[2]=t[1];v.triangles.push_back(t);}
  check_grid({v},comparisons);
 }


 // Unequal partitions, empty grid, short tails, chunk boundaries, repeat and changed shapes.
 for(int epoch=0;epoch<32;++epoch){
  std::vector<Vehicle> cars(epoch%9);
  for(size_t i=0;i<cars.size();++i){
   cars[i].m={{double(epoch)/16.,0.,0.},{1.,0.,2.},{0.,.25,0.},{.125,.5,0.},.2};
   size_t n=(i+epoch)%6==0?0:size_t(253+((i+epoch)%9)*257);
   for(size_t k=0;k<n;++k)cars[i].triangles.push_back(triangle(k,i));
  }
  check_grid(cars,comparisons);
 }

 adversarial();
 // Exercise larger-than-game bounds on tiny per-car fixtures only; full inventories in benchmark.
 for(size_t n:{64,65,96,128}){
  std::vector<Vehicle> cars(n);
  for(size_t i=0;i<n;++i){
   cars[i].m={{double(i%8)*6.,0.,double(i/8)*9.},{1.,0.,2.},{0.,.25,0.},{.125,.5,0.},.2};
   for(size_t k=0;k<i%19;++k)cars[i].triangles.push_back(triangle(k,i));
  }
  check_grid(cars,comparisons);
 }
 Workspace w;std::vector<Vehicle> empty;w.prepare(empty);
 bool reject=false;try{w.prepare(std::vector<Vehicle>(129));}catch(const std::runtime_error&){reject=true;}
 require(reject&&w.boxes.empty()&&w.hits.empty(),"129-car rejection");
 std::vector<Vehicle> over(1);over[0].triangles.resize(faces+1);
 reject=false;try{w.prepare(over);}catch(const std::runtime_error&){reject=true;}
 require(reject&&w.boxes.empty()&&w.hits.empty(),"over-limit faces rejection");
 std::cout<<"GAL_GRID_DIRECTED {\"status\":\"PASS\",\"historical\":192,\"tail\":13,\"mixed\":256,\"partition_epochs\":32,\"spatial_adversarial\":8,\"extended_shapes\":4,\"invalid_rejections\":2,\"comparisons\":"<<comparisons<<",\"supported\":[";
 bool first=true;for(int j=0;j<arms;++j)if(supported(j)){if(!first)std::cout<<",";first=false;std::cout<<j;}std::cout<<"]}\n";
}
void bench(int n,int profile,int resource){
 auto cars=make(n);auto in=input_hash(cars);auto base=memory05::initial(cars);
 require(validate_shape(cars)==size_t(n)*faces,"full geometry");
 size_t deg=0;for(const auto& c:cars)for(const auto& t:c.triangles){T e;if(!edges(t,e))++deg;}
 require(deg==size_t(n)*degenerate,"degenerate inventory");
 uint64_t static_hash=0,prefix_in=input_prefix(cars,std::min(n,64)),prefix_out=0;
 {auto b=baseline(cars);static_hash=output_hash(b);prefix_out=output_prefix(b,std::min(n,64));}
 Workspace ws;Pools pools;Hits fresh_hits;
 if(resource>=0){
  require(supported(resource),"unsupported resource arm");
  uint64_t prep_ns=0,prep_calls=0,prep_bytes=0,startup_ns=0;
  if(resource){
   meter::calls=meter::bytes=0;meter::enabled=true;auto t=Clock::now();ws.prepare(cars);
   prep_ns=elapsed(t,Clock::now());meter::enabled=false;prep_calls=meter::calls;prep_bytes=meter::bytes;
   if(resource>=3){t=Clock::now();pools.get(workers(resource));startup_ns=elapsed(t,Clock::now());}
  }
  uint64_t first_calls=0,first_bytes=0,steady_calls=0,steady_bytes=0;
  for(int tick=1;tick<=4;++tick){
   sched08::motion(cars,base,tick,profile);auto q=spatial10::queries(cars,tick);auto ref=baseline(cars);Hits hits;spatial10::scan(ref,q,hits);
   Output fresh;meter::calls=meter::bytes=0;meter::enabled=true;
   execute(resource,cars,q,ws,pools,fresh,fresh_hits,true);meter::enabled=false;
   check(resource,ref,hits,ws,fresh,fresh_hits);
   if(tick==1){first_calls=meter::calls;first_bytes=meter::bytes;}
   else{steady_calls=std::max(steady_calls,meter::calls);steady_bytes=std::max(steady_bytes,meter::bytes);}
  }
  struct rusage u{};require(getrusage(RUSAGE_SELF,&u)==0,"rss");
  std::cout<<"GAL_GRID_RESOURCE {\"vehicles\":"<<n<<",\"profile\":"<<profile<<",\"arm\":"<<resource<<",\"peak_rss_kib\":"<<u.ru_maxrss<<",\"retained_bytes\":"<<ws.retained()+hit_bytes(fresh_hits)<<",\"prep_ns_single\":"<<prep_ns<<",\"prep_new_calls\":"<<prep_calls<<",\"prep_new_bytes\":"<<prep_bytes<<",\"pool_startup_ns_single\":"<<startup_ns<<",\"first_new_calls\":"<<first_calls<<",\"first_new_bytes\":"<<first_bytes<<",\"steady_new_calls\":"<<steady_calls<<",\"steady_new_bytes\":"<<steady_bytes<<"}\n";
 }else{
  ws.prepare(cars);
  std::vector<int> active;for(int j=0;j<arms;++j)if(supported(j)){active.push_back(j);if(j>=3)pools.get(workers(j));}
  int count=active.size();size_t distinct=0;Box prev{};
  for(int i=-warmups;i<repeats;++i){
   int tick=i+warmups+1;sched08::motion(cars,base,tick,profile);auto q=spatial10::queries(cars,tick);
   auto ref=baseline(cars);Hits hits;auto oracle=spatial10::scan(ref,q,hits);
   require(oracle.checks==size_t(n)*faces*probes,"oracle full universe");
   if(i>=0){if(i==0||std::memcmp(&prev,&ref[0][0],sizeof(Box)))++distinct;prev=ref[0][0];}
   for(int k=0;k<count;++k){
    int j=active[i<0?k:(i+(i/count%2?count-1-k:k))%count];Output fresh;
    auto t=execute(j,cars,q,ws,pools,fresh,fresh_hits);
    require(t.ns>0,"timer");check(j,ref,hits,ws,fresh,fresh_hits);
    if(i>=0)std::cout<<"GAL_GRID_SAMPLE {\"vehicles\":"<<n<<",\"profile\":"<<profile<<",\"round\":"<<i<<",\"arm\":"<<j<<",\"ns\":"<<t.ns<<",\"sweep_ns\":"<<t.sweep<<",\"lookup_ns\":"<<t.lookup<<",\"fused_ns\":"<<t.fused_ns<<",\"checks\":"<<oracle.checks<<",\"hits\":"<<oracle.hits<<",\"hit_hash\":\""<<spatial10::hits_hash(j?ws.hits:fresh_hits)<<"\",\"equal\":true}\n";
   }
  }
  require(distinct==repeats,"changed motion");
  std::cout<<"GAL_GRID_INVENTORY {\"vehicles\":"<<n<<",\"profile\":"<<profile<<",\"triangles\":"<<n*faces<<",\"components\":"<<n*groups<<",\"degenerate\":"<<deg<<",\"input_hash\":\""<<in<<"\",\"output_hash\":\""<<static_hash<<"\",\"prefix_vehicles\":"<<std::min(n,64)<<",\"prefix_input_hash\":\""<<prefix_in<<"\",\"prefix_output_hash\":\""<<prefix_out<<"\",\"changed_rounds\":"<<distinct<<"}\n";
 }
 for(size_t i=0;i<cars.size();++i)cars[i].m=base[i];require(input_hash(cars)==in,"immutable input");
}
}
#ifndef GAL_GRID_NO_MAIN
int main(int argc,char** argv){try{
 parallel07::init();
 if(argc==2&&std::string(argv[1])=="--directed"){grid12::directed();return 0;}
 bool mem=argc==5&&std::string(argv[1])=="--memory";gal::require(argc==3||mem,"usage");
 int n=std::stoi(argv[mem?2:1]),profile=std::stoi(argv[mem?3:2]),arm=mem?std::stoi(argv[4]):-1;
 gal::require(n==2||n==8||n==16||n==24||n==40||n==64||n==96||n==128,"grid");gal::require(profile==0||profile==1,"profile");
 gal::require(arm>=-1&&arm<grid12::arms,"arm");grid12::bench(n,profile,arm);return 0;
 }catch(const std::exception& e){std::cerr<<"GAL_GRID_FAIL "<<e.what()<<"\n";return 1;}}
#endif // GAL_GRID_NO_MAIN
