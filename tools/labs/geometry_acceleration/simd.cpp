// GAL-03: scalar hoisting vs explicit binary64 SIMD; no sporting authority.
#define GAL_SCALAR_NO_MAIN
#include "scalar.cpp"
#undef GAL_SCALAR_NO_MAIN
#if defined(__x86_64__) || defined(__i386__)
#include <immintrin.h>
#define GAL_X86 1
#else
#define GAL_X86 0
#endif
namespace simd {
using namespace gal;
constexpr int arms=6;
struct Context {
 double mid,rate,co=1.,si=0.,om=0.;bool rot;V center,u{},translation_pad{};
 explicit Context(const Motion& m){
  mid=m.h*.5;rate=norm(m.w);
  center=add(m.o,mul(add(m.v,mul(m.a,.5*mid)),mid));
  V end_v=add(m.v,mul(m.a,m.h));
  for(int k=0;k<3;++k)translation_pad[k]=std::max(std::abs(m.v[k]),std::abs(end_v[k]))*mid;
  rot=rate!=0&&mid!=0;
  if(rot){u=mul(m.w,1./rate);co=std::cos(rate*mid);si=std::sin(rate*mid);om=1.-co;}
 }
};
static Box one(const T& t,const Context& c){
 double rotation_pad=radius_t(t)*c.rate*c.mid;Box box{inf,inf,inf,-inf,-inf,-inf};
 for(V p:t){
  if(c.rot)p=add(add(mul(p,c.co),mul(cross(c.u,p),c.si)),mul(c.u,dot(c.u,p)*c.om));
  V q=add(p,c.center);
  for(int k=0;k<3;++k){box[k]=std::min(box[k],q[k]);box[k+3]=std::max(box[k+3],q[k]);}
 }
 for(int k=0;k<3;++k){double pad=rotation_pad+c.translation_pad[k]+guard;box[k]-=pad;box[k+3]+=pad;}
 return box;
}
static std::vector<Box> hoisted(const std::vector<T>& in,const Motion& m){
 Context c(m);std::vector<Box> out;out.reserve(in.size());for(const auto& t:in)out.push_back(one(t,c));return out;
}
#if GAL_X86
// sse2: all vector operations preserve scalar operation ordering.
__attribute__((target("sse2,no-avx"),noinline))
static std::vector<Box> sse2(const std::vector<T>& in,const Motion& m){
 constexpr size_t W=2;
 using D=__m128d;
 Context c(m);
 std::vector<Box> out;out.reserve(in.size());
 const auto mid=_mm_set1_pd(c.mid),rate=_mm_set1_pd(c.rate);
 const auto zero=_mm_setzero_pd();
 for(size_t k=0;k+W<=in.size();k+=W){
  alignas(64) double coords[9][W],bounds[6][W];
  for(size_t j=0;j<W;++j)for(size_t q=0;q<9;++q)coords[q][j]=in[k+j][q/3][q%3];
  D lo[3]={_mm_set1_pd(inf),_mm_set1_pd(inf),_mm_set1_pd(inf)};
  D hi[3]={_mm_set1_pd(-inf),_mm_set1_pd(-inf),_mm_set1_pd(-inf)};
  D radius=zero;
  for(int p=0;p<3;++p){
   D x=_mm_load_pd(coords[3*p]),y=_mm_load_pd(coords[3*p+1]),z=_mm_load_pd(coords[3*p+2]);
   D len=_mm_sqrt_pd((x*x+y*y)+z*z);
   // Intel MIN/MAX pick second on equal, so reverse operands to retain first scalar operand.
   radius=_mm_max_pd(len,radius);
   D rotated[3]={x,y,z};
   if(c.rot){
    D ux=_mm_set1_pd(c.u[0]),uy=_mm_set1_pd(c.u[1]),uz=_mm_set1_pd(c.u[2]);
    D co=_mm_set1_pd(c.co),si=_mm_set1_pd(c.si),om=_mm_set1_pd(c.om);
    D dotp=((ux*x+uy*y)+uz*z)*om;
    rotated[0]=(x*co+(uy*z-uz*y)*si)+ux*dotp;
    rotated[1]=(y*co+(uz*x-ux*z)*si)+uy*dotp;
    rotated[2]=(z*co+(ux*y-uy*x)*si)+uz*dotp;
   }
   for(int j=0;j<3;++j){
    D q=rotated[j]+_mm_set1_pd(c.center[j]);
    lo[j]=_mm_min_pd(q,lo[j]);hi[j]=_mm_max_pd(q,hi[j]);
   }
  }
  D rotpad=(radius*rate)*mid;
  for(int j=0;j<3;++j){
   D pad=(rotpad+_mm_set1_pd(c.translation_pad[j]))+_mm_set1_pd(guard);
   _mm_store_pd(bounds[j],lo[j]-pad);_mm_store_pd(bounds[j+3],hi[j]+pad);
  }
  for(size_t j=0;j<W;++j){Box box;for(int q=0;q<6;++q)box[q]=bounds[q][j];out.push_back(box);}
 }
 for(size_t k=out.size();k<in.size();++k)out.push_back(one(in[k],c));
 return out;
}
// avx2: all vector operations preserve scalar operation ordering.
__attribute__((target("avx2,no-fma"),noinline))
static std::vector<Box> avx2(const std::vector<T>& in,const Motion& m){
 constexpr size_t W=4;
 using D=__m256d;
 Context c(m);
 std::vector<Box> out;out.reserve(in.size());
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
  for(size_t j=0;j<W;++j){Box box;for(int q=0;q<6;++q)box[q]=bounds[q][j];out.push_back(box);}
 }
 for(size_t k=out.size();k<in.size();++k)out.push_back(one(in[k],c));
 return out;
}
// avx512: all vector operations preserve scalar operation ordering.
__attribute__((target("avx512f,no-fma"),noinline))
static std::vector<Box> avx512(const std::vector<T>& in,const Motion& m){
 constexpr size_t W=8;
 using D=__m512d;
 Context c(m);
 std::vector<Box> out;out.reserve(in.size());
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
  for(size_t j=0;j<W;++j){Box box;for(int q=0;q<6;++q)box[q]=bounds[q][j];out.push_back(box);}
 }
 for(size_t k=out.size();k<in.size();++k)out.push_back(one(in[k],c));
 return out;
}
#endif
bool supported(int j){
 if(j==0||j==1||j==5)return true;
#if GAL_X86
 __builtin_cpu_init();
 if(j==2)return __builtin_cpu_supports("sse2");
 if(j==3)return __builtin_cpu_supports("avx2");
 if(j==4)return __builtin_cpu_supports("avx512f");
#endif
 return false;
}
int choose(bool force_scalar){if(force_scalar)return 1;for(int j=4;j>=2;--j)if(supported(j))return j;return 1;}
using Kernel=std::vector<Box>(*)(const std::vector<T>&,const Motion&);
Kernel select(int j,bool force_scalar=false){
 if(j==5)j=choose(force_scalar);
 if(j==1)return hoisted;
#if GAL_X86
 if(j==2&&supported(j))return sse2;
 if(j==3&&supported(j))return avx2;
 if(j==4&&supported(j))return avx512;
#endif
 throw std::runtime_error("unsupported backend");
}
Output run(int j,const std::vector<Vehicle>& cars,bool force_scalar=false){
 if(j==0)return baseline(cars);
 auto fn=select(j,force_scalar);
 Output out;out.reserve(cars.size());for(const auto& c:cars)out.push_back(fn(c.triangles,c.m));return out;
}
void check(const std::vector<Vehicle>& cars,int& comparisons){
 auto ref=baseline(cars);
 for(int j=1;j<arms;++j)if(supported(j)){require(equal_bits(ref,run(j,cars)),"SIMD directed parity");++comparisons;}
 require(equal_bits(ref,run(5,cars,true))&&choose(true)==1,"forced fallback parity");++comparisons;
}
void directed_simd(){
 int comparisons=0;
 // Repeat original 192 directed fixtures with full vectors and scalar tail.
 for(int i=0;i<192;++i){
  T t=triangle(i%17,i%11);if(i%7==0)t=T{{t[0],t[0],t[0]}};
  Motion m{{double(i%5)/8.,-.25,.5},{double(i%3-1),-.5,.25},{double(i%4-2)*2.,1.,-.5},
      i<128?V{0,0,0}:V{0,double(i%2?1:-1)*.5,0},i%13==0?0.:.25};
  if(i%5==0)m.v=m.a=V{0,0,0};
  check({Vehicle{std::vector<T>(17,t),m}},comparisons);
 }
 for(size_t n:{1,2,3,4,5,7,8,9,15,16,17,31,33}){
  Vehicle v;v.m={{-0.,0.,0.},{1.,-.5,2.},{.25,-.25,.5},{.125,.5,-.25},.2};
  for(size_t i=0;i<n;++i){T t=triangle(i,0);t[0][1]=-0.;v.triangles.push_back(t);}
  check({v},comparisons);
 }
 // Seeded mixed-axis adversarial finite dyadic inputs (incl signed zero and degeneracy).
 uint64_t state=0x3065103ULL;
 auto rng=[&](){state^=state<<13;state^=state>>7;state^=state<<17;return state;};
 auto dy=[&](){return double(int(rng()%8193)-4096)/1024.;};
 for(int i=0;i<256;++i){
  Vehicle v;v.m={{dy(),dy(),dy()},{dy(),dy(),dy()},{dy(),dy(),dy()},{dy(),dy(),dy()},double(i%17)/16.};
  if(i%7==0)v.m.w=V{0.,-0.,0.};
  for(int k=0;k<19;++k){T t;for(auto& p:t)for(auto& q:p)q=dy();if(k%5==0)t[2]=t[1];v.triangles.push_back(t);}
  check({v},comparisons);
 }
 std::cout<<"GAL_SIMD_DIRECTED {\"status\":\"PASS\",\"historical\":192,\"tail\":13,\"mixed\":256,\"comparisons\":"<<comparisons<<",\"auto_backend\":"<<choose(false)<<",\"supported\":[";
 bool first=true;for(int j=0;j<arms;++j)if(supported(j)){if(!first)std::cout<<",";first=false;std::cout<<j;}std::cout<<"]}\n";
}
void bench_simd(int n,int mem){
 auto cars=make(n);auto in=input_hash(cars);auto ref=baseline(cars);
 if(mem>=0){
  require(supported(mem),"unsupported memory arm");
  meter::calls=meter::bytes=0;meter::enabled=true;auto out=run(mem,cars);meter::enabled=false;
  require(equal_bits(ref,out)&&input_hash(cars)==in,"memory parity");
  struct rusage u{};require(getrusage(RUSAGE_SELF,&u)==0,"rss");
  std::cout<<"GAL_SIMD_MEMORY {\"vehicles\":"<<n<<",\"arm\":"<<mem<<",\"peak_rss_kib\":"<<u.ru_maxrss<<",\"new_calls\":"<<meter::calls<<",\"new_bytes\":"<<meter::bytes<<"}\n";return;
 }
 std::vector<int> active;for(int j=0;j<arms;++j)if(supported(j))active.push_back(j);
 for(int i=0;i<warmups;++i)for(int j:active)require(equal_bits(ref,run(j,cars)),"warmup parity");
 int count=static_cast<int>(active.size());
 for(int i=0;i<repeats;++i)for(int k=0;k<count;++k){
  int j=active[(i+(i/count%2?count-1-k:k))%count];
  auto start=Clock::now();auto out=run(j,cars);
  auto ns=std::chrono::duration_cast<std::chrono::nanoseconds>(Clock::now()-start).count();
  require(ns>0&&equal_bits(ref,out),"timed SIMD parity");
  std::cout<<"GAL_SIMD_SAMPLE {\"vehicles\":"<<n<<",\"round\":"<<i<<",\"arm\":"<<j<<",\"ns\":"<<ns<<",\"equal\":true}\n";
 }
 require(input_hash(cars)==in,"immutable input");
 std::cout<<"GAL_SIMD_INVENTORY {\"vehicles\":"<<n<<",\"triangles\":"<<n*faces<<",\"components\":"<<n*groups<<",\"degenerate\":"<<n*degenerate
 <<",\"input_hash\":\""<<in<<"\",\"output_hash\":\""<<output_hash(ref)<<"\"}\n";
}
}
#ifndef GAL_SIMD_NO_MAIN
int main(int argc,char** argv){try{
 gal::require(std::fegetround()==FE_TONEAREST,"rounding mode");
#if GAL_X86
 gal::require((_mm_getcsr()&0x8040)==0,"FTZ/DAZ must be disabled");
#endif
 if(argc==2&&std::string(argv[1])=="--directed"){simd::directed_simd();return 0;}
 bool mem=argc==4&&std::string(argv[1])=="--memory";
 gal::require(argc==2||mem,"usage");
 int n=std::stoi(argv[mem?2:1]),arm=mem?std::stoi(argv[3]):-1;
 gal::require(n==2||n==8||n==16||n==24||n==40||n==64,"grid");
 gal::require(arm>=-1&&arm<simd::arms,"arm");
 simd::bench_simd(n,arm);return 0;
 }catch(const std::exception& e){std::cerr<<"GAL_SIMD_FAIL "<<e.what()<<"\n";return 1;}}
#endif // GAL_SIMD_NO_MAIN
