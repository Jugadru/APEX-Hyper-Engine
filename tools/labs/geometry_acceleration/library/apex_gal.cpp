// Private frozen reference primitives; no benchmark main or global allocation hooks.
#include "apex_gal.hpp"
#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <fstream>
#include <iostream>
#include <limits>
#include <vector>
#include <numeric>
#include <utility>
#include <stdexcept>
#include <atomic>
#include <thread>
#include <mutex>
#include <condition_variable>
#include <cfenv>
#include <new>
#if defined(__x86_64__) || defined(__i386__) || defined(_M_X64) || defined(_M_IX86)
#include <immintrin.h>
#define GAL_LIBRARY_X86 1
#else
#define GAL_LIBRARY_X86 0
#endif
namespace {
namespace frozen {
#define APEX_BVH_NO_MAIN
#include "../../../native_sat_30651/bvh.cpp"
#undef APEX_BVH_NO_MAIN
using Motion=apex::gal::Motion;
#include "../detail/sweep_context.inc"
#if GAL_LIBRARY_X86 && (defined(__GNUC__) || defined(__clang__)) && !defined(_MSC_VER)
#include "../detail/avx2_range.inc"
#endif
}
}
namespace apex::gal {
static_assert(sizeof(double)==8&&std::numeric_limits<double>::is_iec559&&sizeof(Triangle)==72&&sizeof(Box)==48,"binary64 contract");
bool avx2_available() noexcept{
#if GAL_LIBRARY_X86 && (defined(__GNUC__) || defined(__clang__)) && !defined(_MSC_VER)
 return __builtin_cpu_supports("avx2");
#else
 return false;
#endif
}
const char* status_name(Status s) noexcept{
 switch(s){case Status::ok:return "ok";case Status::invalid_input:return "invalid_input";case Status::not_prepared:return "not_prepared";case Status::unsupported:return "unsupported";case Status::allocation_failed:return "allocation_failed";case Status::execution_failed:return "execution_failed";}
 return "unknown";
}
namespace {
bool fp_ok() noexcept{
 if(std::fegetround()!=FE_TONEAREST)return false;
#if GAL_LIBRARY_X86
 if(_mm_getcsr()&0x8040)return false;
#elif defined(__aarch64__) || defined(__arm64__)
 // Reject flush-to-zero and alternative floating-point handling on AArch64.
 std::uint64_t fpcr=0; __asm__ volatile("mrs %0, fpcr" : "=r"(fpcr));
 if(fpcr&((1ULL<<24)|3ULL))return false;
#endif
 return true;
}
bool finite_bounded(double x){return std::isfinite(x)&&std::abs(x)<=10000.;}
bool valid(const VehicleView& v){
 if(v.count&&!v.triangles)return false;
 if(!std::isfinite(v.motion.h)||v.motion.h<0||v.motion.h>2)return false;
 for(auto p:{&v.motion.o,&v.motion.v,&v.motion.a,&v.motion.w})for(double x:*p)if(!finite_bounded(x))return false;
 for(std::size_t i=0;i<v.count;++i)for(auto& p:v.triangles[i])for(double x:p)if(!finite_bounded(x))return false;
 for(auto& b:v.probes)for(int k=0;k<3;++k)if(!finite_bounded(b[k])||!finite_bounded(b[k+3])||b[k]>b[k+3])return false;
 return true;
}
struct Row{
 std::vector<Box> boxes;
 std::array<std::vector<std::uint32_t>,probe_count> ids;
};
void process(const VehicleView& v,Row& row,Backend backend){
 if(!fp_ok())throw std::runtime_error("FP environment");
 if(backend==Backend::avx2){
#if GAL_LIBRARY_X86 && (defined(__GNUC__) || defined(__clang__)) && !defined(_MSC_VER)
  if(v.count)frozen::write_range(v.triangles,v.count,v.motion,row.boxes.data());
#else
  throw std::runtime_error("AVX2 unavailable");
#endif
 }else{
  frozen::Context c(v.motion);
  for(std::size_t i=0;i<v.count;++i)row.boxes[i]=frozen::one(v.triangles[i],c);
 }
 for(auto& b:row.boxes)for(int k=0;k<3;++k)if(!std::isfinite(b[k])||!std::isfinite(b[k+3])||b[k]>b[k+3])throw std::runtime_error("invalid computed box");
 for(std::size_t p=0;p<probe_count;++p){
  auto& ids=row.ids[p];ids.clear();
  for(std::uint32_t k=0;k<v.count;++k)if(frozen::overlap(row.boxes[k],v.probes[p]))ids.push_back(k);
 }
}
}
struct Session::Impl{
 Backend requested,actual;
 unsigned width;
 bool supported=false,prepared=false,complete=false;
 std::vector<Row> rows;
 std::mutex mu;std::condition_variable work,done;
 std::vector<std::thread> threads;
 bool stop=false,failed=false;
 std::size_t epoch=0,pending=0;
 std::atomic<std::size_t> next{0};
 const VehicleView* input=nullptr;std::size_t n=0;
 Impl(Backend b,unsigned w):requested(b),actual(b==Backend::automatic?(avx2_available()?Backend::avx2:Backend::scalar):b),width(w){
  supported=(w==1||w==2||w==4)&&(actual==Backend::scalar||(actual==Backend::avx2&&avx2_available()));
  if(!supported||width==1)return;
  try{
   threads.reserve(width);
   for(unsigned i=0;i<width;++i)threads.emplace_back([this]{loop();});
  }catch(...){shutdown();throw;}
 }
 ~Impl(){shutdown();}
 void shutdown(){
  {std::lock_guard<std::mutex> l(mu);stop=true;}
  work.notify_all();for(auto& t:threads)if(t.joinable())t.join();
 }
 void loop(){
  std::unique_lock<std::mutex> l(mu);std::size_t seen=0;
  while(true){
   work.wait(l,[&]{return stop||epoch!=seen;});if(stop)return;
   seen=epoch;auto* v=input;auto count=n;l.unlock();
   bool ok=true;
   try{for(std::size_t i=next.fetch_add(1,std::memory_order_relaxed);i<count;i=next.fetch_add(1,std::memory_order_relaxed))process(v[i],rows[i],actual);}
   catch(...){ok=false;}
   l.lock();if(!ok)failed=true;if(--pending==0)done.notify_all();
  }
 }
 void dispatch(const VehicleView* v,std::size_t count){
  if(width==1){for(std::size_t i=0;i<count;++i)process(v[i],rows[i],actual);return;}
  std::unique_lock<std::mutex> l(mu);
  input=v;n=count;failed=false;next.store(0,std::memory_order_relaxed);pending=width;++epoch;
  work.notify_all();done.wait(l,[&]{return pending==0;});input=nullptr;n=0;
  if(failed)throw std::runtime_error("worker failure");
 }
};
Session::Session(Backend b,unsigned w):impl_(std::make_unique<Impl>(b,w)){}
Session::~Session()=default;
Backend Session::backend()const noexcept{return impl_->actual;}
unsigned Session::workers()const noexcept{return impl_->width;}
Status Session::prepare(const std::size_t* counts,std::size_t n) noexcept{
 auto& s=*impl_;s.complete=false;
 if(!s.supported)return Status::unsupported;
 if(n>max_vehicles||(n&&!counts))return Status::invalid_input;
 for(std::size_t i=0;i<n;++i)if(counts[i]>max_triangles)return Status::invalid_input;
 try{
  // Build separately: failed preparation preserves previously prepared shape, not results.
  std::vector<Row> rows(n);
  for(std::size_t i=0;i<n;++i){rows[i].boxes.resize(counts[i]);for(auto& ids:rows[i].ids)ids.reserve(counts[i]);}
  s.rows.swap(rows);s.prepared=true;return Status::ok;
 }catch(const std::bad_alloc&){return Status::allocation_failed;}catch(...){return Status::execution_failed;}
}
Status Session::execute(const VehicleView* v,std::size_t n) noexcept{
 auto& s=*impl_;s.complete=false;
 if(!s.supported)return Status::unsupported;
 if(!s.prepared)return Status::not_prepared;
 if(n!=s.rows.size()||(n&&!v)||!fp_ok())return Status::invalid_input;
 // Validation is included in public call latency. No pointer reads beyond declared shape.
 for(std::size_t i=0;i<n;++i)if(v[i].count!=s.rows[i].boxes.size()||!valid(v[i]))return Status::invalid_input;
 try{s.dispatch(v,n);s.complete=true;return Status::ok;}
 catch(const std::bad_alloc&){return Status::allocation_failed;}catch(...){return Status::execution_failed;}
}
Status Session::result(std::size_t i,ResultView& out)const noexcept{
 out={};auto& s=*impl_;if(!s.complete)return Status::not_prepared;if(i>=s.rows.size())return Status::invalid_input;
 const auto& r=s.rows[i];out.boxes=r.boxes.data();out.count=r.boxes.size();
 for(std::size_t p=0;p<probe_count;++p){out.ids[p]=r.ids[p].data();out.hit_counts[p]=r.ids[p].size();}
 return Status::ok;
}
std::size_t Session::retained_bytes()const noexcept{
 std::size_t n=impl_->rows.capacity()*sizeof(Row);
 for(auto& r:impl_->rows){n+=r.boxes.capacity()*sizeof(Box);for(auto& h:r.ids)n+=h.capacity()*sizeof(std::uint32_t);}
 return n;
}
}
