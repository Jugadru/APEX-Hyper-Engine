// GAL-05: caller-owned buffers and contiguous output arena.
// No geometry copies, no cached answers, no changes to the reference.
#define GAL_SIMD_NO_MAIN
#include "simd.cpp"
#undef GAL_SIMD_NO_MAIN
namespace memory05 {
using namespace gal;
using simd::Context;
using simd::one;
constexpr int arms=9;
constexpr size_t max_vehicles=64;
static void write_scalar(const std::vector<T>& in,const Motion& m,Box* out){
 Context c(m);
 for(size_t k=0;k<in.size();++k)out[k]=one(in[k],c);
}
#if GAL_X86
// avx2: all vector operations preserve scalar operation ordering.
__attribute__((target("avx2,no-fma"),noinline))
static void write_avx2(const std::vector<T>& in,const Motion& m,Box* out){
 constexpr size_t W=4;
 using D=__m256d;
 Context c(m);
 const auto mid=_mm256_set1_pd(c.mid),rate=_mm256_set1_pd(c.rate);
 const auto zero=_mm256_setzero_pd();
 for(size_t k=0;k+W<=in.size();k+=W){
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
// avx512: all vector operations preserve scalar operation ordering.
__attribute__((target("avx512f,no-fma"),noinline))
static void write_avx512(const std::vector<T>& in,const Motion& m,Box* out){
 constexpr size_t W=8;
 using D=__m512d;
 Context c(m);
 const auto mid=_mm512_set1_pd(c.mid),rate=_mm512_set1_pd(c.rate);
 const auto zero=_mm512_setzero_pd();
 for(size_t k=0;k+W<=in.size();k+=W){
  alignas(64) double coords[9][W],bounds[6][W];
  for(size_t j=0;j<W;++j)for(size_t q=0;q<9;++q)coords[q][j]=in[k+j][q/3][q%3];
  D lo[3]={_mm512_set1_pd(inf),_mm512_set1_pd(inf),_mm512_set1_pd(inf)};
  D hi[3]={_mm512_set1_pd(-inf),_mm512_set1_pd(-inf),_mm512_set1_pd(-inf)};
  D radius=zero;
  for(int p=0;p<3;++p){
   D x=_mm512_load_pd(coords[3*p]),y=_mm512_load_pd(coords[3*p+1]),z=_mm512_load_pd(coords[3*p+2]);
   D len=_mm512_sqrt_pd((x*x+y*y)+z*z);
   // Intel MIN/MAX pick second on equal, so reverse operands to retain first scalar operand.
   radius=_mm512_max_pd(len,radius);
   D rotated[3]={x,y,z};
   if(c.rot){
    D ux=_mm512_set1_pd(c.u[0]),uy=_mm512_set1_pd(c.u[1]),uz=_mm512_set1_pd(c.u[2]);
    D co=_mm512_set1_pd(c.co),si=_mm512_set1_pd(c.si),om=_mm512_set1_pd(c.om);
    D dotp=((ux*x+uy*y)+uz*z)*om;
    rotated[0]=(x*co+(uy*z-uz*y)*si)+ux*dotp;
    rotated[1]=(y*co+(uz*x-ux*z)*si)+uy*dotp;
    rotated[2]=(z*co+(ux*y-uy*x)*si)+uz*dotp;
   }
   for(int j=0;j<3;++j){
    D q=rotated[j]+_mm512_set1_pd(c.center[j]);
    lo[j]=_mm512_min_pd(q,lo[j]);hi[j]=_mm512_max_pd(q,hi[j]);
   }
  }
  D rotpad=(radius*rate)*mid;
  for(int j=0;j<3;++j){
   D pad=(rotpad+_mm512_set1_pd(c.translation_pad[j]))+_mm512_set1_pd(guard);
   _mm512_store_pd(bounds[j],lo[j]-pad);_mm512_store_pd(bounds[j+3],hi[j]+pad);
  }
  for(size_t j=0;j<W;++j){Box box;for(int q=0;q<6;++q)box[q]=bounds[q][j];out[k+j]=box;}
 }
 for(size_t k=in.size()/W*W;k<in.size();++k)out[k]=one(in[k],c);
}
#endif
bool supported(int j){
 if(j==2||j==7)return simd::supported(3);
 if(j==3||j==8)return simd::supported(4);
 return j>=0&&j<arms;
}
using Writer=void(*)(const std::vector<T>&,const Motion&,Box*);
Writer select_writer(int j){
 if(j==4||j==5||j==6)return write_scalar;
#if GAL_X86
 if(j==7&&supported(j))return write_avx2;
 if(j==8&&supported(j))return write_avx512;
#endif
 throw std::runtime_error("unsupported writer");
}
size_t total(const std::vector<Vehicle>& cars){
 require(cars.size()<=max_vehicles,"vehicle capacity");
 size_t n=0;
 for(const auto& c:cars){require(c.triangles.size()<=faces,"triangle capacity");n+=c.triangles.size();}
 return n;
}
struct Arena {
 std::vector<Box> data;
 // One allocation for the complete ordered output; active size is exact.
 void fill(const std::vector<Vehicle>& cars,Writer fn){
  const size_t n=total(cars);data.resize(n);
  size_t offset=0;
  for(const auto& c:cars){
   if(!c.triangles.empty())fn(c.triangles,c.m,data.data()+offset);
   offset+=c.triangles.size();
  }
 }
 void clear(){data.clear();}
 void release(){std::vector<Box>().swap(data);}
};
struct Nested {
 Output data;
 void fill(const std::vector<Vehicle>& cars,Writer fn){
  (void)total(cars);data.resize(cars.size());
  for(size_t i=0;i<cars.size();++i){
   const auto& c=cars[i];auto& out=data[i];out.resize(c.triangles.size());
   if(!out.empty())fn(c.triangles,c.m,out.data());
  }
 }
};
bool flat_equal(const Output& ref,const Arena& a){
 size_t offset=0;
 for(const auto& v:ref){
  if(offset>a.data.size()||v.size()>a.data.size()-offset)return false;
  if(!v.empty()&&std::memcmp(v.data(),a.data.data()+offset,v.size()*sizeof(Box)))return false;
  offset+=v.size();
 }
 return offset==a.data.size();
}
struct Workspace {
 Arena flat;Nested nested;
 size_t bytes()const{
  size_t n=flat.data.capacity()*sizeof(Box)+nested.data.capacity()*sizeof(std::vector<Box>);
  for(const auto& b:nested.data)n+=b.capacity()*sizeof(Box);
  return n;
 }
};
struct Fresh {Output nested;Arena flat;};
void execute(int arm,const std::vector<Vehicle>& cars,Workspace& ws,Fresh& fresh){
 if(arm<4){fresh.nested=simd::run(arm==2?3:arm==3?4:arm,cars);return;}
 auto fn=select_writer(arm);
 if(arm==4)fresh.flat.fill(cars,fn);
 else if(arm==5)ws.nested.fill(cars,fn);
 else ws.flat.fill(cars,fn);
}
bool parity(int arm,const Output& ref,const Workspace& ws,const Fresh& fresh){
 if(arm<4)return equal_bits(ref,fresh.nested);
 if(arm==4)return flat_equal(ref,fresh.flat);
 if(arm==5)return equal_bits(ref,ws.nested.data);
 return flat_equal(ref,ws.flat);
}
void check_memory(const std::vector<Vehicle>& cars,int& comparisons){
 auto ref=baseline(cars);Workspace ws;
 for(int j=1;j<arms;++j)if(supported(j)){
  Fresh fresh;execute(j,cars,ws,fresh);
  require(parity(j,ref,ws,fresh),"directed memory parity");++comparisons;
 }
}
void lifecycle(){
 Arena a;Nested nested;
 std::vector<Vehicle> cars(2);
 for(auto& c:cars)c.m={{0.,0.,0.},{1.,0.,2.},{0.,.25,0.},{.125,.5,0.},.2};
 for(auto& c:cars)for(size_t k=0;k<33;++k)c.triangles.push_back(triangle(k,0));
 a.fill(cars,write_scalar);nested.fill(cars,write_scalar);
 const auto ptr=a.data.data();const auto cap=a.data.capacity();
 const auto p0=nested.data[0].data(),p1=nested.data[1].data();
 for(int t=1;t<=5;++t){
  cars[0].m.o[0]+=0.125;cars[1].m.w[1]-=.0625;
  auto ref=baseline(cars);
  meter::calls=meter::bytes=0;meter::enabled=true;
  a.fill(cars,write_scalar);nested.fill(cars,write_scalar);meter::enabled=false;
  require(meter::calls==0&&meter::bytes==0,"fixed-shape allocation");
  require(a.data.data()==ptr&&nested.data[0].data()==p0&&nested.data[1].data()==p1,"fixed-shape addresses");
  require(flat_equal(ref,a)&&equal_bits(ref,nested.data),"changing motion parity");
 }
 cars[0].triangles.resize(7);cars[1].triangles.resize(9);
 a.fill(cars,write_scalar);nested.fill(cars,write_scalar);
 require(a.data.size()==16&&a.data.capacity()==cap&&a.data.data()==ptr&&flat_equal(baseline(cars),a)&&equal_bits(baseline(cars),nested.data),"shrink parity");
 cars[0].triangles.clear();cars[1].triangles.clear();
 a.fill(cars,write_scalar);nested.fill(cars,write_scalar);
 require(a.data.empty()&&flat_equal(baseline(cars),a)&&equal_bits(baseline(cars),nested.data),"empty triangles");
 cars.clear();a.fill(cars,write_scalar);nested.fill(cars,write_scalar);
 require(a.data.empty()&&nested.data.empty(),"empty grid");
 cars.resize(2);
 for(auto& c:cars){c.m={{0.,0.,0.},{1.,0.,2.},{0.,.25,0.},{.125,.5,0.},.2};for(size_t k=0;k<33;++k)c.triangles.push_back(triangle(k,0));}
 a.fill(cars,write_scalar);nested.fill(cars,write_scalar);
 require(a.data.size()==66&&a.data.data()==ptr&&flat_equal(baseline(cars),a)&&equal_bits(baseline(cars),nested.data),"regrow within arena");
 auto before=a.data;auto nested_before=nested.data;
 std::vector<Vehicle> too_many(65);
 bool bad=false;try{a.fill(too_many,write_scalar);}catch(const std::runtime_error&){bad=true;}
 require(bad&&a.data==before,"arena invalid count atomic rejection");
 bad=false;try{nested.fill(too_many,write_scalar);}catch(const std::runtime_error&){bad=true;}
 require(bad&&equal_bits(nested.data,nested_before),"nested invalid count rejection");
 cars[0].triangles.resize(faces+1);
 bad=false;try{a.fill(cars,write_scalar);}catch(const std::runtime_error&){bad=true;}
 require(bad&&a.data==before,"arena invalid face count rejection");
 bad=false;try{nested.fill(cars,write_scalar);}catch(const std::runtime_error&){bad=true;}
 require(bad&&equal_bits(nested.data,nested_before),"nested invalid face count rejection");
 cars[0].triangles.resize(33);
 a.clear();require(a.data.empty()&&a.data.capacity()==cap,"clear retains capacity");
 a.release();require(a.data.empty()&&a.data.capacity()==0,"release frees storage");
 a.fill(cars,write_scalar);require(flat_equal(baseline(cars),a),"rebuild after release");
 std::cout<<"GAL_MEMORY_LIFECYCLE {\"status\":\"PASS\",\"motion_updates\":5,\"shrink\":true,\"empty\":true,\"regrow\":true,\"invalid_rejections\":4,\"release\":true,\"fixed_shape_allocations\":0}\n";
}
void directed(){
 int comparisons=0;
 // Repeat original 192 directed fixtures with full vectors and scalar tail.
 for(int i=0;i<192;++i){
  T t=triangle(i%17,i%11);if(i%7==0)t=T{{t[0],t[0],t[0]}};
  Motion m{{double(i%5)/8.,-.25,.5},{double(i%3-1),-.5,.25},{double(i%4-2)*2.,1.,-.5},
      i<128?V{0,0,0}:V{0,double(i%2?1:-1)*.5,0},i%13==0?0.:.25};
  if(i%5==0)m.v=m.a=V{0,0,0};
  check_memory({Vehicle{std::vector<T>(17,t),m}},comparisons);
 }
 for(size_t n:{1,2,3,4,5,7,8,9,15,16,17,31,33}){
  Vehicle v;v.m={{-0.,0.,0.},{1.,-.5,2.},{.25,-.25,.5},{.125,.5,-.25},.2};
  for(size_t i=0;i<n;++i){T t=triangle(i,0);t[0][1]=-0.;v.triangles.push_back(t);}
  check_memory({v},comparisons);
 }
 // Seeded mixed-axis adversarial finite dyadic inputs (incl signed zero and degeneracy).
 uint64_t state=0x3065103ULL;
 auto rng=[&](){state^=state<<13;state^=state>>7;state^=state<<17;return state;};
 auto dy=[&](){return double(int(rng()%8193)-4096)/1024.;};
 for(int i=0;i<256;++i){
  Vehicle v;v.m={{dy(),dy(),dy()},{dy(),dy(),dy()},{dy(),dy(),dy()},{dy(),dy(),dy()},double(i%17)/16.};
  if(i%7==0)v.m.w=V{0.,-0.,0.};
  for(int k=0;k<19;++k){T t;for(auto& p:t)for(auto& q:p)q=dy();if(k%5==0)t[2]=t[1];v.triangles.push_back(t);}
  check_memory({v},comparisons);
 }

 lifecycle();
 std::cout<<"GAL_MEMORY_DIRECTED {\"status\":\"PASS\",\"historical\":192,\"tail\":13,\"mixed\":256,\"comparisons\":"<<comparisons<<",\"supported\":[";
 bool first=true;for(int j=0;j<arms;++j)if(supported(j)){if(!first)std::cout<<",";first=false;std::cout<<j;}std::cout<<"]}\n";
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
void bench(int n,int mem){
 auto cars=make(n);const auto in=input_hash(cars);
 const auto base=initial(cars);const auto static_hash=output_hash(baseline(cars));
 Workspace ws;
 if(mem>=0){
  require(supported(mem),"unsupported memory arm");
  uint64_t first_calls=0,first_bytes=0,max_calls=0,max_bytes=0;
  for(int tick=1;tick<=4;++tick){
   motion(cars,base,tick);auto ref=baseline(cars);Fresh fresh;
   meter::calls=meter::bytes=0;meter::enabled=true;
   execute(mem,cars,ws,fresh);meter::enabled=false;
   require(parity(mem,ref,ws,fresh),"memory parity");
   if(tick==1){first_calls=meter::calls;first_bytes=meter::bytes;}
   else{max_calls=std::max(max_calls,meter::calls);max_bytes=std::max(max_bytes,meter::bytes);}
  }
  for(size_t i=0;i<cars.size();++i)cars[i].m=base[i];
  require(input_hash(cars)==in,"immutable geometry");
  struct rusage u{};require(getrusage(RUSAGE_SELF,&u)==0,"rss");
  std::cout<<"GAL_MEMORY_RESOURCE {\"vehicles\":"<<n<<",\"arm\":"<<mem<<",\"peak_rss_kib\":"<<u.ru_maxrss
   <<",\"retained_bytes\":"<<ws.bytes()<<",\"first_new_calls\":"<<first_calls<<",\"first_new_bytes\":"<<first_bytes
   <<",\"steady_new_calls\":"<<max_calls<<",\"steady_new_bytes\":"<<max_bytes<<"}\n";return;
 }
 std::vector<int> active;for(int j=0;j<arms;++j)if(supported(j))active.push_back(j);
 int count=static_cast<int>(active.size());
 for(int i=0;i<warmups;++i){
  motion(cars,base,i+1);auto ref=baseline(cars);
  for(int j:active){Fresh fresh;execute(j,cars,ws,fresh);require(parity(j,ref,ws,fresh),"warmup parity");}
 }
 size_t distinct=0;Box prev{};
 for(int i=0;i<repeats;++i){
  motion(cars,base,i+warmups+1);auto ref=baseline(cars);
  if(i==0||std::memcmp(&prev,&ref[0][0],sizeof(Box)))++distinct;
  prev=ref[0][0];
  for(int k=0;k<count;++k){
   int j=active[(i+(i/count%2?count-1-k:k))%count];
   Fresh fresh;
   auto start=Clock::now();execute(j,cars,ws,fresh);
   auto ns=std::chrono::duration_cast<std::chrono::nanoseconds>(Clock::now()-start).count();
   require(ns>0&&parity(j,ref,ws,fresh),"timed memory parity");
   std::cout<<"GAL_MEMORY_SAMPLE {\"vehicles\":"<<n<<",\"round\":"<<i<<",\"arm\":"<<j<<",\"ns\":"<<ns<<",\"equal\":true}\n";
  }
 }
 for(size_t i=0;i<cars.size();++i)cars[i].m=base[i];
 require(input_hash(cars)==in&&distinct==repeats,"immutable input / changing motion");
 std::cout<<"GAL_MEMORY_INVENTORY {\"vehicles\":"<<n<<",\"triangles\":"<<n*faces<<",\"components\":"<<n*groups<<",\"degenerate\":"<<n*degenerate
 <<",\"input_hash\":\""<<in<<"\",\"output_hash\":\""<<static_hash<<"\",\"changed_rounds\":"<<distinct<<"}\n";
}
}
#ifndef GAL_MEMORY_NO_MAIN
int main(int argc,char** argv){try{
 gal::require(std::fegetround()==FE_TONEAREST,"rounding mode");
#if GAL_X86
 gal::require((_mm_getcsr()&0x8040)==0,"FTZ/DAZ must be disabled");
#endif
 if(argc==2&&std::string(argv[1])=="--directed"){memory05::directed();return 0;}
 bool mem=argc==4&&std::string(argv[1])=="--memory";
 gal::require(argc==2||mem,"usage");
 int n=std::stoi(argv[mem?2:1]),arm=mem?std::stoi(argv[3]):-1;
 gal::require(n==2||n==8||n==16||n==24||n==40||n==64,"grid");
 gal::require(arm>=-1&&arm<memory05::arms,"arm");
 memory05::bench(n,arm);return 0;
 }catch(const std::exception& e){std::cerr<<"GAL_MEMORY_FAIL "<<e.what()<<"\n";return 1;}}
#endif // GAL_MEMORY_NO_MAIN
