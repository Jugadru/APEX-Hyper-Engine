// GAL-06: cache hint and output alignment experiments; full binary64 geometry.
#define GAL_MEMORY_NO_MAIN
#include "memory.cpp"
#undef GAL_MEMORY_NO_MAIN
#include <new>
#include <type_traits>
namespace cache06 {
using namespace gal;
using memory05::Writer;
using simd::Context;
using simd::one;
constexpr int arms=9;
#if GAL_X86
// avx2: all vector operations preserve scalar operation ordering.
template<int Distance,int Hint>
__attribute__((target("avx2,no-fma"),noinline))
static void write_prefetch(const std::vector<T>& in,const Motion& m,Box* out){
 constexpr size_t W=4;
 using D=__m256d;
 Context c(m);
 const auto mid=_mm256_set1_pd(c.mid),rate=_mm256_set1_pd(c.rate);
 const auto zero=_mm256_setzero_pd();
 for(size_t k=0;k+W<=in.size();k+=W){
  // Never form an out-of-range pointer. Prefetch hints only; no output changes.
  if(in.size()-k>=size_t(Distance)+W){
   for(size_t j=0;j<W;++j)_mm_prefetch(reinterpret_cast<const char*>(&in[k+Distance+j]),static_cast<_mm_hint>(Hint));
  }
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
 for(size_t k=in.size()/W*W;k<in.size();++k)out[k]=one(in[k],c);
}
#endif
// Explicit 64-byte allocation, counted once in the existing laboratory meter.
// No global aligned-new replacement; this allocator is local to the experiment.
template<class T>struct Aligned {
 using value_type=T;
 using is_always_equal=std::true_type;
 Aligned() noexcept=default;
 template<class U>Aligned(const Aligned<U>&) noexcept{}
 T* allocate(size_t n){
  if(n>std::numeric_limits<size_t>::max()/sizeof(T))throw std::bad_array_new_length();
  size_t bytes=n*sizeof(T);
  auto* p=static_cast<T*>(::operator new(bytes,std::align_val_t(64)));
  if(meter::enabled){++meter::calls;meter::bytes+=bytes;}
  return p;
 }
 void deallocate(T* p,size_t) noexcept{::operator delete(p,std::align_val_t(64));}
 template<class U>bool operator==(const Aligned<U>&)const noexcept{return true;}
 template<class U>bool operator!=(const Aligned<U>&)const noexcept{return false;}
};
struct Workspace{
 memory05::Arena flat;
 std::vector<Box,Aligned<Box>> aligned;
 size_t bytes()const{return (flat.data.capacity()+aligned.capacity())*sizeof(Box);}
};
bool supported(int j){return j>=0&&j<arms&&(j<2||simd::supported(3));}
Writer writer_for(int j){
#if GAL_X86
 require(simd::supported(3),"AVX2 required");
 switch(j){
 case 3:case 8:return memory05::write_avx2;
 case 4:return write_prefetch<32,_MM_HINT_T0>;
 case 5:return write_prefetch<128,_MM_HINT_T0>;
 case 6:return write_prefetch<128,_MM_HINT_T1>;
 case 7:return write_prefetch<128,_MM_HINT_NTA>;
 }
#endif
 throw std::runtime_error("unsupported cache writer");
}
void execute(int j,const std::vector<Vehicle>& cars,Workspace& ws,Output& fresh){
 if(j<3){fresh=simd::run(j==2?3:j,cars);return;}
 auto fn=writer_for(j);
 if(j!=8){ws.flat.fill(cars,fn);return;}
 auto n=memory05::total(cars);
 ws.aligned.resize(n);
 require(n==0||reinterpret_cast<uintptr_t>(ws.aligned.data())%64==0,"alignment");
 size_t offset=0;
 for(const auto& car:cars){
  if(!car.triangles.empty())fn(car.triangles,car.m,ws.aligned.data()+offset);
  offset+=car.triangles.size();
 }
}
bool parity(int j,const Output& ref,const Workspace& ws,const Output& fresh){
 if(j<3)return equal_bits(ref,fresh);
 if(j!=8)return memory05::flat_equal(ref,ws.flat);
 size_t offset=0;
 for(const auto& v:ref){
  if(offset>ws.aligned.size()||v.size()>ws.aligned.size()-offset)return false;
  if(!v.empty()&&std::memcmp(v.data(),ws.aligned.data()+offset,v.size()*sizeof(Box)))return false;
  offset+=v.size();
 }
 return offset==ws.aligned.size();
}
void check_cache(const std::vector<Vehicle>& cars,int& comparisons){
 auto ref=baseline(cars);Workspace ws;
 for(int j=1;j<arms;++j)if(supported(j)){
  Output fresh;execute(j,cars,ws,fresh);require(parity(j,ref,ws,fresh),"directed cache parity");++comparisons;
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
  check_cache({Vehicle{std::vector<T>(17,t),m}},comparisons);
 }
 for(size_t n:{1,2,3,4,5,7,8,9,15,16,17,31,33}){
  Vehicle v;v.m={{-0.,0.,0.},{1.,-.5,2.},{.25,-.25,.5},{.125,.5,-.25},.2};
  for(size_t i=0;i<n;++i){T t=triangle(i,0);t[0][1]=-0.;v.triangles.push_back(t);}
  check_cache({v},comparisons);
 }
 // Seeded mixed-axis adversarial finite dyadic inputs (incl signed zero and degeneracy).
 uint64_t state=0x3065103ULL;
 auto rng=[&](){state^=state<<13;state^=state>>7;state^=state<<17;return state;};
 auto dy=[&](){return double(int(rng()%8193)-4096)/1024.;};
 for(int i=0;i<256;++i){
  Vehicle v;v.m={{dy(),dy(),dy()},{dy(),dy(),dy()},{dy(),dy(),dy()},{dy(),dy(),dy()},double(i%17)/16.};
  if(i%7==0)v.m.w=V{0.,-0.,0.};
  for(int k=0;k<19;++k){T t;for(auto& p:t)for(auto& q:p)q=dy();if(k%5==0)t[2]=t[1];v.triangles.push_back(t);}
  check_cache({v},comparisons);
 }

 // Exercise prefetch start and end boundaries, including complete SIMD blocks.
 for(size_t n:{0,31,32,33,35,36,37,127,128,129,131,132,133,257}){
  Vehicle v;v.m={{-0.,0.,0.},{1.,-.5,2.},{.25,-.25,.5},{.125,.5,-.25},.2};
  for(size_t i=0;i<n;++i)v.triangles.push_back(triangle(i,0));
  check_cache({v},comparisons);
 }
 std::cout<<"GAL_CACHE_DIRECTED {\"status\":\"PASS\",\"historical\":192,\"tail\":13,\"mixed\":256,\"prefetch_boundary\":14,\"comparisons\":"<<comparisons<<"}\n";
}
void bench(int n,int mem){
 auto cars=make(n);const auto in=input_hash(cars);const auto base=memory05::initial(cars);const auto static_hash=output_hash(baseline(cars));
 Workspace ws;
 if(mem>=0){
  require(supported(mem),"unsupported memory arm");
  uint64_t first_calls=0,first_bytes=0,max_calls=0,max_bytes=0;
  size_t alignment_mod64=0;
  for(int tick=1;tick<=4;++tick){
   memory05::motion(cars,base,tick);auto ref=baseline(cars);Output fresh;
   meter::calls=meter::bytes=0;meter::enabled=true;execute(mem,cars,ws,fresh);meter::enabled=false;
   require(parity(mem,ref,ws,fresh),"memory parity");
   if(tick==1){first_calls=meter::calls;first_bytes=meter::bytes;}
   else{max_calls=std::max(max_calls,meter::calls);max_bytes=std::max(max_bytes,meter::bytes);}
   alignment_mod64=reinterpret_cast<uintptr_t>(mem==8?ws.aligned.data():mem>=3?ws.flat.data.data():fresh[0].data())%64;
  }
  for(size_t i=0;i<cars.size();++i)cars[i].m=base[i];
  require(input_hash(cars)==in,"immutable geometry");
  struct rusage u{};require(getrusage(RUSAGE_SELF,&u)==0,"rss");
  std::cout<<"GAL_CACHE_RESOURCE {\"vehicles\":"<<n<<",\"arm\":"<<mem<<",\"peak_rss_kib\":"<<u.ru_maxrss
   <<",\"retained_bytes\":"<<ws.bytes()<<",\"first_new_calls\":"<<first_calls<<",\"first_new_bytes\":"<<first_bytes
   <<",\"steady_new_calls\":"<<max_calls<<",\"steady_new_bytes\":"<<max_bytes<<",\"output_address_mod64\":"<<alignment_mod64<<"}\n";return;
 }
 for(int i=0;i<warmups;++i){
  memory05::motion(cars,base,i+1);auto ref=baseline(cars);
  for(int j=0;j<arms;++j){Output fresh;execute(j,cars,ws,fresh);require(parity(j,ref,ws,fresh),"warmup parity");}
 }
 size_t distinct=0;Box prev{};
 for(int i=0;i<repeats;++i){
  memory05::motion(cars,base,i+warmups+1);auto ref=baseline(cars);
  if(i==0||std::memcmp(&prev,&ref[0][0],sizeof(Box)))++distinct;
  prev=ref[0][0];
  for(int k=0;k<arms;++k){
   int j=(i+(i/arms%2?arms-1-k:k))%arms;Output fresh;
   auto start=Clock::now();execute(j,cars,ws,fresh);
   auto ns=std::chrono::duration_cast<std::chrono::nanoseconds>(Clock::now()-start).count();
   require(ns>0&&parity(j,ref,ws,fresh),"timed cache parity");
   std::cout<<"GAL_CACHE_SAMPLE {\"vehicles\":"<<n<<",\"round\":"<<i<<",\"arm\":"<<j<<",\"ns\":"<<ns<<",\"equal\":true}\n";
  }
 }
 for(size_t i=0;i<cars.size();++i)cars[i].m=base[i];
 require(input_hash(cars)==in&&distinct==repeats,"immutable input / changing motion");
 std::cout<<"GAL_CACHE_INVENTORY {\"vehicles\":"<<n<<",\"triangles\":"<<n*faces<<",\"components\":"<<n*groups<<",\"degenerate\":"<<n*degenerate
 <<",\"input_hash\":\""<<in<<"\",\"output_hash\":\""<<static_hash<<"\",\"changed_rounds\":"<<distinct<<"}\n";
}
}
int main(int argc,char** argv){try{
 gal::require(std::fegetround()==FE_TONEAREST,"rounding mode");
#if GAL_X86
 gal::require((_mm_getcsr()&0x8040)==0,"FTZ/DAZ must be disabled");
#endif
 gal::require(simd::supported(3),"AVX2 runner required");
 if(argc==2&&std::string(argv[1])=="--directed"){cache06::directed();return 0;}
 bool mem=argc==4&&std::string(argv[1])=="--memory";
 gal::require(argc==2||mem,"usage");
 int n=std::stoi(argv[mem?2:1]),arm=mem?std::stoi(argv[3]):-1;
 gal::require(n==2||n==8||n==16||n==24||n==40||n==64,"grid");
 gal::require(arm>=-1&&arm<cache06::arms,"arm");
 cache06::bench(n,arm);return 0;
 }catch(const std::exception& e){std::cerr<<"GAL_CACHE_FAIL "<<e.what()<<"\n";return 1;}}
