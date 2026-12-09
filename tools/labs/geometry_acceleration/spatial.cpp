// GAL-10: experimental range lookup over unchanged swept binary64 boxes.
// NOT a collision detector, not a replacement for the production GEO hierarchy.
#define GAL_SCHEDULER_NO_MAIN
#include "scheduler.cpp"
#undef GAL_SCHEDULER_NO_MAIN
namespace spatial10 {
using namespace gal;
constexpr int arms=5, probes=6;
constexpr size_t leaf_size=16;
using IDs=std::vector<uint32_t>;
using Hits=std::vector<IDs>;
struct Stats{uint64_t checks=0,culled=0,visits=0,hits=0;};
Box local_box(const T& t){
 Box b{inf,inf,inf,-inf,-inf,-inf};
 for(auto& p:t)for(int k=0;k<3;++k){b[k]=std::min(b[k],p[k]);b[k+3]=std::max(b[k+3],p[k]);}
 return b;
}
double midpoint(const Box& b,int axis){return b[axis]*.5+b[axis+3]*.5;}
bool valid(const Box& b){
 for(int k=0;k<3;++k)if(!std::isfinite(b[k])||!std::isfinite(b[k+3])||b[k]>b[k+3])return false;
 return true;
}
bool contains(const Box& a,const Box& b){for(int k=0;k<3;++k)if(a[k]>b[k]||a[k+3]<b[k+3])return false;return true;}
uint32_t morton(const Box& b,const V& lo,const V& hi){
 uint32_t key=0;
 for(int k=0;k<3;++k){
  double span=hi[k]-lo[k];require(std::isfinite(span)&&span>=0,"Morton span");
  const double f=span==0?0.:std::max(0.,std::min(1.,(midpoint(b,k)-lo[k])/span));
  uint32_t q=static_cast<uint32_t>(f*1023.);
  for(int bit=0;bit<10;++bit)key|=((q>>bit)&1u)<<(3*bit+k);
 }
 return key;
}
struct Node{Box b{};uint32_t begin=0,end=0,left=0,right=0;};
static_assert(sizeof(Node)==64,"compact node size");
struct Index{
 std::vector<Node> nodes;
 IDs ids;
 std::vector<std::pair<uint32_t,uint32_t>> keys;
 bool blocks=false;
 size_t bytes()const{return nodes.capacity()*sizeof(Node)+ids.capacity()*sizeof(uint32_t)+keys.capacity()*sizeof(keys[0]);}
 uint32_t add_node(uint32_t begin,uint32_t end){
  uint32_t me=static_cast<uint32_t>(nodes.size());nodes.push_back(Node{{},begin,end,0,0});
  if(end-begin>leaf_size){
   const auto mid=begin+(end-begin)/2;
   uint32_t l=add_node(begin,mid),r=add_node(mid,end);
   nodes[me].left=l;nodes[me].right=r;
  }
  return me;
 }
 void build(const std::vector<Box>& boxes,bool sort_morton,bool flat_blocks){
  require(boxes.size()<=faces,"bounded triangle inventory");
  for(const auto& b:boxes)require(valid(b),"invalid box");
  blocks=flat_blocks;ids.resize(boxes.size());std::iota(ids.begin(),ids.end(),0u);nodes.clear();
  if(boxes.empty())return;
  if(sort_morton){
   V lo{inf,inf,inf},hi{-inf,-inf,-inf};
   for(const auto& b:boxes)for(int k=0;k<3;++k){auto x=midpoint(b,k);lo[k]=std::min(lo[k],x);hi[k]=std::max(hi[k],x);}
   keys.resize(boxes.size());
   for(uint32_t i=0;i<boxes.size();++i)keys[i]={morton(boxes[i],lo,hi),i};
   std::sort(keys.begin(),keys.end()); // original ordinal breaks every Morton tie
   for(size_t i=0;i<ids.size();++i)ids[i]=keys[i].second;
  }
  // balanced median topology, not Karras radix LBVH; no geometric quantization.
  size_t leaves=1;while(leaves*leaf_size<boxes.size())leaves*=2;
  nodes.reserve(blocks?(boxes.size()+leaf_size-1)/leaf_size:2*leaves-1);
  if(blocks){for(uint32_t i=0;i<ids.size();i+=leaf_size)nodes.push_back(Node{{},i,std::min<uint32_t>(i+leaf_size,ids.size()),0,0});}
  else add_node(0,static_cast<uint32_t>(ids.size()));
 }
 void refit(const std::vector<Box>& boxes){
  require(boxes.size()==ids.size(),"shape changed; rebuild required");
  for(size_t n=nodes.size();n-->0;){
   auto& x=nodes[n];
   if(x.left)x.b=unite(nodes[x.left].b,nodes[x.right].b);
   else{
    require(x.begin<x.end,"empty leaf");
    x.b=boxes[ids[x.begin]];
    for(uint32_t k=x.begin+1;k<x.end;++k)x.b=unite(x.b,boxes[ids[k]]);
   }
  }
 }
 void audit(const std::vector<Box>& boxes)const{
  require(ids.size()==boxes.size()&&nodes.empty()==boxes.empty(),"topology size");
  std::vector<unsigned char> seen(ids.size(),0);
  for(auto id:ids){require(id<ids.size()&&!seen[id],"bijection");seen[id]=1;}
  std::vector<unsigned char> covered(ids.size(),0);
  for(size_t i=0;i<nodes.size();++i){
   const auto& x=nodes[i];require(valid(x.b)&&x.begin<x.end&&x.end<=ids.size(),"node range");
   if(x.left){
    require(x.left>i&&x.right>x.left&&x.right<nodes.size(),"child indices");
    auto& l=nodes[x.left];auto& r=nodes[x.right];
    require(l.begin==x.begin&&l.end==r.begin&&r.end==x.end&&contains(x.b,l.b)&&contains(x.b,r.b),"parent enclosure");
   }else{
    require(x.end-x.begin<=leaf_size,"leaf size");
    for(uint32_t k=x.begin;k<x.end;++k){require(!covered[k]&&contains(x.b,boxes[ids[k]]),"leaf enclosure / partition");covered[k]=1;}
   }
  }
  for(auto x:covered)require(x==1,"coverage");
 }
 void lookup(const std::vector<Box>& boxes,const Box& q,IDs& out,Stats& stats)const{
  auto visit=[&](uint32_t n){
   const auto& x=nodes[n];++stats.visits;
   if(!overlap(x.b,q)){stats.culled+=x.end-x.begin;return false;}
   if(x.left)return true;
   for(uint32_t k=x.begin;k<x.end;++k){++stats.checks;uint32_t id=ids[k];if(overlap(boxes[id],q))out.push_back(id);}
   return false;
  };
  if(blocks){for(uint32_t n=0;n<nodes.size();++n)(void)visit(n);}
  else if(!nodes.empty()){
   std::array<uint32_t,64> stack{};size_t top=0;stack[top++]=0;
   while(top){uint32_t n=stack[--top];if(visit(n)){require(top+2<=stack.size(),"stack budget");stack[top++]=nodes[n].right;stack[top++]=nodes[n].left;}}
  }
  std::sort(out.begin(),out.end()); // public output always original ordinal
  stats.hits+=out.size();
 }
};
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
struct Workspace{
 std::vector<Index> index;
 Hits hits;
 void prepare(int arm,const std::vector<Vehicle>& cars){
  if(!arm)return;
  index.resize(cars.size());
  if(arm==4)return; // rebuilt from swept boxes every query
  for(size_t i=0;i<cars.size();++i){
   std::vector<Box> local;local.reserve(cars[i].triangles.size());
   for(const auto& t:cars[i].triangles)local.push_back(local_box(t));
   index[i].build(local,arm==3,arm==1);
   // Persistent Morton keys need not occupy memory after topology is built.
   std::vector<std::pair<uint32_t,uint32_t>>().swap(index[i].keys);
  }
 }
 size_t retained()const{
  size_t bytes=index.capacity()*sizeof(Index)+hits.capacity()*sizeof(IDs);
  for(const auto& x:index)bytes+=x.bytes();
  for(const auto& x:hits)bytes+=x.capacity()*sizeof(uint32_t);
  return bytes;
 }
};
struct Timing{uint64_t total=0,update=0,lookup=0;Stats stats;};
uint64_t elapsed(Clock::time_point a,Clock::time_point b){return std::chrono::duration_cast<std::chrono::nanoseconds>(b-a).count();}
Timing execute(int arm,const Output& boxes,const Queries& qs,Workspace& w){
 require(boxes.size()==qs.size(),"shape");
 auto t=Clock::now();
 if(arm){
  require(w.index.size()==boxes.size(),"index shape");
  for(size_t i=0;i<boxes.size();++i){
   if(arm==4)w.index[i].build(boxes[i],true,false);
   w.index[i].refit(boxes[i]);
  }
 }
 auto b=Clock::now();Stats s;
 if(!arm)s=scan(boxes,qs,w.hits);
 else{
  w.hits.resize(boxes.size()*probes);
  for(size_t i=0;i<boxes.size();++i)for(int p=0;p<probes;++p){
   auto& h=w.hits[i*probes+p];h.clear();w.index[i].lookup(boxes[i],qs[i][p],h,s);
  }
 }
 auto e=Clock::now();
 return {elapsed(t,e),elapsed(t,b),elapsed(b,e),s};
}
uint64_t total(const Output& boxes){uint64_t n=0;for(const auto& b:boxes)n+=b.size()*probes;return n;}
uint64_t hit_count(const Hits& hits){uint64_t n=0;for(const auto& h:hits)n+=h.size();return n;}
void check(const Timing& t,const Output& boxes,const Hits& ref,const Workspace& ws){
 require(t.stats.checks+t.stats.culled==total(boxes)&&t.stats.hits==hit_count(ref),"exhaustive accounting");
 require(ref==ws.hits,"range result differs from exhaustive original-ordinal scan");
}
uint64_t hits_hash(const Hits& h){
 uint64_t x=14695981039346656037ULL;
 for(auto& v:h){uint64_t n=v.size();x=hash_bytes(x,&n,sizeof(n));x=hash_bytes(x,v.data(),v.size()*sizeof(uint32_t));}
 return x;
}
void check_spatial(const std::vector<Vehicle>& cars,int& comparisons){
 auto boxes=baseline(cars);auto qs=queries(cars,1);Hits ref;scan(boxes,qs,ref);
 for(int j=1;j<arms;++j){
  Workspace ws;ws.prepare(j,cars);auto t=execute(j,boxes,qs,ws);check(t,boxes,ref,ws);
  for(size_t i=0;i<boxes.size();++i)ws.index[i].audit(boxes[i]);
  ++comparisons;
 }
}
void adversarial(int& comparisons){
 // Exact guard threshold, nextafter, signed zero, coincident centroids,
 // zero spans, wide boxes crossing distant cells, empty and multi-level trees.
 const Box origin{0.,-0.,0.,0.,0.,0.};
 const double beyond=std::nextafter(guard,inf);
 require(overlap(origin,Box{guard,0,0,guard,0,0})&&!overlap(origin,Box{beyond,0,0,beyond,0,0}),"guard fixture");
 for(int mode=0;mode<8;++mode){
  Output boxes(1);auto& b=boxes[0];
  size_t n=mode==0?0:mode==1?1:mode==2?16:mode==3?17:mode==4?33:mode==5?257:mode==6?1025:4097;
  for(size_t i=0;i<n;++i){
   if(mode<=3)b.push_back(origin);
   else if(i%7==0)b.push_back(Box{guard,0,0,guard,0,0});
   else if(i%7==1)b.push_back(Box{beyond,0,0,beyond,0,0});
   else if(i%7==2)b.push_back(Box{-100.,0.,0.,100.,0.,0.});
   else{double x=double(int(i%97)-48)/8.;b.push_back(Box{x,-.25,0.,x+.125,.25,.125});}
  }
  Queries q(1);q[0]={origin,Box{-200,-200,-200,200,200,200},Box{200,200,200,201,201,201},Box{-1,-1,-1,1,1,1},Box{guard,0,0,guard,0,0},Box{-0.,-0.,-0.,0.,0.,0.}};
  Hits ref;scan(boxes,q,ref);
  require(ref[1].size()==n&&ref[2].empty(),"all / none oracle");
  for(int j=1;j<arms;++j){
   Workspace w;w.index.resize(1);
   if(j!=4)w.index[0].build(b,j==3,j==1);
   auto t=execute(j,boxes,q,w);check(t,boxes,ref,w);w.index[0].audit(b);++comparisons;
  }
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
  check_spatial({Vehicle{std::vector<T>(17,t),m}},comparisons);
 }
 for(size_t n:{1,2,3,4,5,7,8,9,15,16,17,31,33}){
  Vehicle v;v.m={{-0.,0.,0.},{1.,-.5,2.},{.25,-.25,.5},{.125,.5,-.25},.2};
  for(size_t i=0;i<n;++i){T t=triangle(i,0);t[0][1]=-0.;v.triangles.push_back(t);}
  check_spatial({v},comparisons);
 }
 // Seeded mixed-axis adversarial finite dyadic inputs (incl signed zero and degeneracy).
 uint64_t state=0x3065103ULL;
 auto rng=[&](){state^=state<<13;state^=state>>7;state^=state<<17;return state;};
 auto dy=[&](){return double(int(rng()%8193)-4096)/1024.;};
 for(int i=0;i<256;++i){
  Vehicle v;v.m={{dy(),dy(),dy()},{dy(),dy(),dy()},{dy(),dy(),dy()},{dy(),dy(),dy()},double(i%17)/16.};
  if(i%7==0)v.m.w=V{0.,-0.,0.};
  for(int k=0;k<19;++k){T t;for(auto& p:t)for(auto& q:p)q=dy();if(k%5==0)t[2]=t[1];v.triangles.push_back(t);}
  check_spatial({v},comparisons);
 }


 // Unequal partitions, empty grid, short tails, chunk boundaries, repeat and changed shapes.
 for(int epoch=0;epoch<32;++epoch){
  std::vector<Vehicle> cars(epoch%9);
  for(size_t i=0;i<cars.size();++i){
   cars[i].m={{double(epoch)/16.,0.,0.},{1.,0.,2.},{0.,.25,0.},{.125,.5,0.},.2};
   size_t n=(i+epoch)%6==0?0:size_t(253+((i+epoch)%9)*257);
   for(size_t k=0;k<n;++k)cars[i].triangles.push_back(triangle(k,i));
  }
  check_spatial(cars,comparisons);
 }

 adversarial(comparisons);
 std::cout<<"GAL_SPATIAL_DIRECTED {\"status\":\"PASS\",\"historical\":192,\"tail\":13,\"mixed\":256,\"partition_epochs\":32,\"spatial_adversarial\":8,\"comparisons\":"<<comparisons<<"}\n";
}
void bench(int n,int profile,int mem){
 auto cars=make(n);auto in=input_hash(cars);auto base=memory05::initial(cars);auto static_hash=output_hash(baseline(cars));
 auto prepare=[&](int j,Workspace& w){
  auto t=Clock::now();w.prepare(j,cars);return elapsed(t,Clock::now());
 };
 if(mem>=0){
  Workspace w;
  meter::calls=meter::bytes=0;meter::enabled=true;auto prep=prepare(mem,w);meter::enabled=false;
  const auto pc=meter::calls,pb=meter::bytes;
  uint64_t first_calls=0,first_bytes=0,max_calls=0,max_bytes=0;
  for(int tick=1;tick<=4;++tick){
   sched08::motion(cars,base,tick,profile);auto boxes=baseline(cars);auto qs=queries(cars,tick);Hits ref;scan(boxes,qs,ref);
   meter::calls=meter::bytes=0;meter::enabled=true;auto t=execute(mem,boxes,qs,w);meter::enabled=false;
   check(t,boxes,ref,w);
   if(tick==1){first_calls=meter::calls;first_bytes=meter::bytes;}
   else{max_calls=std::max(max_calls,meter::calls);max_bytes=std::max(max_bytes,meter::bytes);}
   if(tick==4&&mem)for(size_t i=0;i<boxes.size();++i)w.index[i].audit(boxes[i]);
  }
  for(size_t i=0;i<cars.size();++i)cars[i].m=base[i];require(input_hash(cars)==in,"immutable input");
  struct rusage u{};require(getrusage(RUSAGE_SELF,&u)==0,"rss");
  std::cout<<"GAL_SPATIAL_RESOURCE {\"vehicles\":"<<n<<",\"profile\":"<<profile<<",\"arm\":"<<mem<<",\"peak_rss_kib\":"<<u.ru_maxrss<<",\"retained_bytes\":"<<w.retained()<<",\"prep_ns_single\":"<<prep<<",\"prep_new_calls\":"<<pc<<",\"prep_new_bytes\":"<<pb<<",\"first_new_calls\":"<<first_calls<<",\"first_new_bytes\":"<<first_bytes<<",\"steady_new_calls\":"<<max_calls<<",\"steady_new_bytes\":"<<max_bytes<<"}\n";return;
 }
 std::array<Workspace,arms> work;
 for(int j=0;j<arms;++j)prepare(j,work[j]);
 for(int i=0;i<warmups;++i){
  sched08::motion(cars,base,i+1,profile);auto boxes=baseline(cars);auto qs=queries(cars,i+1);Hits ref;scan(boxes,qs,ref);
  for(int j=0;j<arms;++j){auto t=execute(j,boxes,qs,work[j]);check(t,boxes,ref,work[j]);}
 }
 size_t distinct=0;Box prev{};
 for(int i=0;i<repeats;++i){
  int tick=i+warmups+1;sched08::motion(cars,base,tick,profile);
  auto start=Clock::now();auto boxes=baseline(cars);auto sweep_ns=elapsed(start,Clock::now());
  auto qs=queries(cars,tick);Hits ref;auto oracle=scan(boxes,qs,ref);auto digest=hits_hash(ref);
  require(oracle.checks==total(boxes),"oracle accounting");
  if(i==0||std::memcmp(&prev,&boxes[0][0],sizeof(Box)))++distinct;prev=boxes[0][0];
  std::cout<<"GAL_SPATIAL_ORACLE {\"vehicles\":"<<n<<",\"profile\":"<<profile<<",\"round\":"<<i<<",\"checks\":"<<oracle.checks<<",\"hits\":"<<oracle.hits<<",\"hit_hash\":\""<<digest<<"\",\"sweep_ns\":"<<sweep_ns<<"}\n";
  for(int k=0;k<arms;++k){
   int j=(i+(i/arms%2?arms-1-k:k))%arms;auto t=execute(j,boxes,qs,work[j]);check(t,boxes,ref,work[j]);
   require(t.total>0,"timer");
   if(i==repeats-1&&j)for(size_t z=0;z<boxes.size();++z)work[j].index[z].audit(boxes[z]);
   std::cout<<"GAL_SPATIAL_SAMPLE {\"vehicles\":"<<n<<",\"profile\":"<<profile<<",\"round\":"<<i<<",\"arm\":"<<j<<",\"ns\":"<<t.total<<",\"update_ns\":"<<t.update<<",\"lookup_ns\":"<<t.lookup<<",\"checks\":"<<t.stats.checks<<",\"culled\":"<<t.stats.culled<<",\"visits\":"<<t.stats.visits<<",\"hits\":"<<t.stats.hits<<",\"hit_hash\":\""<<hits_hash(work[j].hits)<<"\",\"equal\":true}\n";
  }
 }
 for(size_t i=0;i<cars.size();++i)cars[i].m=base[i];require(input_hash(cars)==in&&distinct==repeats,"immutable dynamic input");
 std::cout<<"GAL_SPATIAL_INVENTORY {\"vehicles\":"<<n<<",\"profile\":"<<profile<<",\"triangles\":"<<n*faces<<",\"components\":"<<n*groups<<",\"degenerate\":"<<n*degenerate<<",\"input_hash\":\""<<in<<"\",\"output_hash\":\""<<static_hash<<"\",\"changed_rounds\":"<<distinct<<",\"probes_per_vehicle\":"<<probes<<"}\n";
}
}
#ifndef GAL_SPATIAL_NO_MAIN
int main(int argc,char** argv){try{
 parallel07::init();
 gal::require(std::fegetround()==FE_TONEAREST,"rounding mode");
 if(argc==2&&std::string(argv[1])=="--directed"){spatial10::directed();return 0;}
 bool mem=argc==5&&std::string(argv[1])=="--memory";gal::require(argc==3||mem,"usage");
 int n=std::stoi(argv[mem?2:1]),profile=std::stoi(argv[mem?3:2]),arm=mem?std::stoi(argv[4]):-1;
 gal::require(n==2||n==8||n==16||n==24||n==40||n==64,"grid");gal::require(profile==0||profile==1,"profile");gal::require(arm>=-1&&arm<spatial10::arms,"arm");
 spatial10::bench(n,profile,arm);return 0;
 }catch(const std::exception& e){std::cerr<<"GAL_SPATIAL_FAIL "<<e.what()<<"\n";return 1;}}
#endif // GAL_SPATIAL_NO_MAIN
