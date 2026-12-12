// GAL-02: data layout only, same original scalar arithmetic and ordinals.
#define GAL_SCALAR_NO_MAIN
#include "scalar.cpp"
#undef GAL_SCALAR_NO_MAIN
#include <memory>
void* operator new(std::size_t n,std::align_val_t alignment){
 void* p=nullptr;if(posix_memalign(&p,static_cast<size_t>(alignment),n?n:1)!=0)throw std::bad_alloc();
 if(meter::enabled){++meter::calls;meter::bytes+=n;}return p;
}
void* operator new[](std::size_t n,std::align_val_t a){return ::operator new(n,a);}
void operator delete(void* p,std::align_val_t) noexcept {std::free(p);}
void operator delete[](void* p,std::align_val_t) noexcept {std::free(p);}
void operator delete(void* p,std::size_t,std::align_val_t) noexcept {std::free(p);}
void operator delete[](void* p,std::size_t,std::align_val_t) noexcept {std::free(p);}
namespace layout {
using namespace gal;
constexpr int arms=6;
constexpr size_t lanes=8;
struct SoA {
 std::array<std::vector<double>,9> coord;
 explicit SoA(const std::vector<T>& in){
  for(auto& v:coord)v.resize(in.size());
  for(size_t k=0;k<in.size();++k)for(size_t j=0;j<9;++j)coord[j][k]=in[k][j/3][j%3];
 }
 T get(size_t k)const{T t;for(size_t j=0;j<9;++j)t[j/3][j%3]=coord[j][k];return t;}
 size_t bytes()const{size_t n=0;for(const auto& v:coord)n+=v.capacity()*sizeof(double);return n;}
};
struct alignas(64) Block {double x[9][lanes];};
static_assert(sizeof(Block)==9*lanes*sizeof(double),"AoSoA block size");
struct AoSoA{
 std::vector<Block> block;
 explicit AoSoA(const std::vector<T>& in):block((in.size()+lanes-1)/lanes){
  for(size_t k=0;k<in.size();++k)for(size_t j=0;j<9;++j)block[k/lanes].x[j][k%lanes]=in[k][j/3][j%3];
 }
 T get(size_t k)const{T t;for(size_t j=0;j<9;++j)t[j/3][j%3]=block[k/lanes].x[j][k%lanes];return t;}
 size_t bytes()const{return block.capacity()*sizeof(Block);}
};
template<class L>void roundtrip(const L& data,const std::vector<T>& in){
 for(size_t k=0;k<in.size();++k){auto t=data.get(k);require(!std::memcmp(&t,&in[k],sizeof(T)),"coordinate/ordinal parity");}
}
// Preserve the operation sequence of the frozen original swept() in bvh.cpp.
template<class Read>std::vector<Box> swept_layout(size_t count,const Motion& m,Read read){
 const auto& o=m.o;const auto& v=m.v;const auto& acc=m.a;const auto& w=m.w;
 double mid=m.h*.5;
 V center=add(o,mul(add(v,mul(acc,.5*mid)),mid)),end_v=add(v,mul(acc,m.h));
 double rate=norm(w);std::vector<Box> boxes;boxes.reserve(count);
 for(size_t k=0;k<count;++k){
  const T t=read(k);
  double rotation_pad=radius_t(t)*rate*mid;Box box{inf,inf,inf,-inf,-inf,-inf};
  for(V p:rotate(t,w,mid)){V q=add(p,center);for(int i=0;i<3;++i){box[i]=std::min(box[i],q[i]);box[i+3]=std::max(box[i+3],q[i]);}}
  for(int i=0;i<3;++i){double pad=rotation_pad+std::max(std::abs(v[i]),std::abs(end_v[i]))*mid+guard;box[i]-=pad;box[i+3]+=pad;}
  boxes.push_back(box);
 }
 return boxes;
}
template<class L>std::vector<L> prepare(const std::vector<Vehicle>& cars){
 std::vector<L> out;out.reserve(cars.size());for(const auto& c:cars)out.emplace_back(c.triangles);return out;
}
template<class L>size_t bytes(const std::vector<L>& data){size_t n=data.capacity()*sizeof(L);for(const auto& x:data)n+=x.bytes();return n;}
template<class L>Output converted(const std::vector<Vehicle>& cars,const std::vector<L>& data){
 Output out;out.reserve(cars.size());for(size_t i=0;i<cars.size();++i)
  out.push_back(swept_layout(cars[i].triangles.size(),cars[i].m,[&](size_t k){return data[i].get(k);}));
 return out;
}
Output aos(const std::vector<Vehicle>& cars){
 Output out;out.reserve(cars.size());for(const auto& c:cars)
  out.push_back(swept_layout(c.triangles.size(),c.m,[&](size_t k){return c.triangles[k];}));
 return out;
}
Output run(int arm,const std::vector<Vehicle>& cars,const std::vector<SoA>& s,const std::vector<AoSoA>& b){
 switch(arm){
 case 0:return baseline(cars);
 case 1:return aos(cars);
 case 2:return converted(cars,s);
 case 3:return converted(cars,b);
 case 4:return converted(cars,prepare<SoA>(cars));
 case 5:return converted(cars,prepare<AoSoA>(cars));
 default:throw std::runtime_error("arm");
 }
}
void verify(const std::vector<Vehicle>& cars){
 auto s=prepare<SoA>(cars);auto b=prepare<AoSoA>(cars);auto ref=baseline(cars);
 for(size_t i=0;i<cars.size();++i){roundtrip(s[i],cars[i].triangles);roundtrip(b[i],cars[i].triangles);}
 for(int j=1;j<arms;++j)require(equal_bits(ref,run(j,cars,s,b)),"directed layout parity");
}
void directed_layout(){
 for(int i=0;i<192;++i){
  T t=triangle(i%17,i%11);if(i%7==0)t=T{{t[0],t[0],t[0]}};
  Motion m{{double(i%5)/8.,-.25,.5},{double(i%3-1),-.5,.25},{double(i%4-2)*2.,1.,-.5},
      i<128?V{0,0,0}:V{0,double(i%2?1:-1)*.5,0},i%13==0?0.:.25};
  if(i%5==0)m.v=m.a=V{0,0,0};
  verify({Vehicle{{t},m}});
 }
 for(size_t n:{1,7,8,9,17,31,33}){
  Vehicle v;v.m={{-0.,0.,0.},{1.,-.5,2.},{.25,-.25,.5},{.125,.5,-.25},.2};
  for(size_t i=0;i<n;++i){T t=triangle(i,0);t[0][1]=-0.;v.triangles.push_back(t);}
  verify({v});
 }
 std::cout<<"GAL_LAYOUT_DIRECTED {\"status\":\"PASS\",\"historical_directed\":192,\"tail_cases\":7,\"candidate_checks\":995}\n";
}
void bench_layout(int n,int mem){
 auto cars=make(n);const auto in=input_hash(cars);auto ref=baseline(cars);
 std::vector<SoA> s;std::vector<AoSoA> b;
 if(mem<0||mem==2)s=prepare<SoA>(cars);
 if(mem<0||mem==3)b=prepare<AoSoA>(cars);
 for(size_t i=0;i<cars.size();++i){
  if(!s.empty())roundtrip(s[i],cars[i].triangles);
  if(!b.empty())roundtrip(b[i],cars[i].triangles);
 }
 if(mem>=0){
  // Fresh per-arm process. Count conversion separately for prepared layouts.
  uint64_t prep_calls=0,prep_bytes=0;
  if(mem==2||mem==3){
   s.clear();std::vector<SoA>().swap(s);b.clear();std::vector<AoSoA>().swap(b);
   meter::calls=meter::bytes=0;meter::enabled=true;
   if(mem==2)s=prepare<SoA>(cars);else b=prepare<AoSoA>(cars);
   meter::enabled=false;prep_calls=meter::calls;prep_bytes=meter::bytes;
  }
  meter::calls=meter::bytes=0;meter::enabled=true;auto out=run(mem,cars,s,b);meter::enabled=false;
  require(equal_bits(ref,out)&&input_hash(cars)==in,"resource parity");
  struct rusage u{};require(getrusage(RUSAGE_SELF,&u)==0,"rss");
  std::cout<<"GAL_LAYOUT_MEMORY {\"vehicles\":"<<n<<",\"arm\":"<<mem<<",\"peak_rss_kib\":"<<u.ru_maxrss
   <<",\"prepared_bytes\":"<<bytes(s)+bytes(b)<<",\"prep_new_calls\":"<<prep_calls<<",\"prep_new_bytes\":"<<prep_bytes
   <<",\"query_new_calls\":"<<meter::calls<<",\"query_new_bytes\":"<<meter::bytes<<"}\n";return;
 }
 // Separately measure conversion incl allocation, not roundtrip validation.
 for(int i=0;i<repeats;++i)for(int k=0;k<2;++k){
  int which=(i+k)%2;
  auto start=Clock::now();long long ns;
  if(which==0){
   auto x=prepare<SoA>(cars);ns=std::chrono::duration_cast<std::chrono::nanoseconds>(Clock::now()-start).count();
   for(size_t j=0;j<cars.size();++j)roundtrip(x[j],cars[j].triangles);
  }else{
   auto x=prepare<AoSoA>(cars);ns=std::chrono::duration_cast<std::chrono::nanoseconds>(Clock::now()-start).count();
   for(size_t j=0;j<cars.size();++j)roundtrip(x[j],cars[j].triangles);
  }
  require(ns>0,"conversion timer");
  std::cout<<"GAL_LAYOUT_CONVERSION {\"vehicles\":"<<n<<",\"round\":"<<i<<",\"layout\":"<<which<<",\"ns\":"<<ns<<"}\n";
 }
 for(int i=0;i<warmups;++i)for(int j=0;j<arms;++j)require(equal_bits(ref,run(j,cars,s,b)),"warmup parity");
 // Rotating Latin schedule, alternating direction each cycle.
 for(int i=0;i<repeats;++i)for(int k=0;k<arms;++k){
  int j=(i+(i/arms%2?arms-1-k:k))%arms;
  auto start=Clock::now();auto out=run(j,cars,s,b);
  auto ns=std::chrono::duration_cast<std::chrono::nanoseconds>(Clock::now()-start).count();
  require(ns>0&&equal_bits(ref,out),"sample parity");
  std::cout<<"GAL_LAYOUT_SAMPLE {\"vehicles\":"<<n<<",\"round\":"<<i<<",\"arm\":"<<j<<",\"ns\":"<<ns<<",\"equal\":true}\n";
 }
 require(input_hash(cars)==in,"immutable input");
 for(size_t i=0;i<cars.size();++i){roundtrip(s[i],cars[i].triangles);roundtrip(b[i],cars[i].triangles);}
 std::cout<<"GAL_LAYOUT_INVENTORY {\"vehicles\":"<<n<<",\"triangles\":"<<n*faces<<",\"components\":"<<n*groups
  <<",\"degenerate\":"<<n*degenerate<<",\"input_hash\":\""<<in<<"\",\"output_hash\":\""<<output_hash(ref)
  <<"\",\"soa_bytes\":"<<bytes(s)<<",\"aosoa_bytes\":"<<bytes(b)<<"}\n";
}
}
int main(int argc,char** argv){try{
 gal::require(std::fegetround()==FE_TONEAREST,"rounding mode");
 if(argc==2&&std::string(argv[1])=="--directed"){layout::directed_layout();return 0;}
 bool mem=argc==4&&std::string(argv[1])=="--memory";
 gal::require(argc==2||mem,"usage");
 int n=std::stoi(argv[mem?2:1]),arm=mem?std::stoi(argv[3]):-1;
 gal::require(n==2||n==8||n==16||n==24||n==40||n==64,"grid");
 gal::require(arm>=-1&&arm<layout::arms,"arm");
 layout::bench_layout(n,arm);return 0;
 }catch(const std::exception& e){std::cerr<<"GAL_LAYOUT_FAIL "<<e.what()<<"\n";return 1;}}
