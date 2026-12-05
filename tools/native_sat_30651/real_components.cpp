// Replay original-mesh short-window export; no live physics or temporal CCD.
#define APEX_BVH_NO_MAIN
#include "bvh.cpp"
#include "multilevel.hpp"
#include <fstream>
#include <stdexcept>
#include <memory>
using apex_multi::Forest;
void require(bool ok,const char* msg){if(!ok)throw std::runtime_error(msg);}
double rd(std::ifstream& f){double x;require(bool(f.read(reinterpret_cast<char*>(&x),8)),"truncated export");require(std::isfinite(x),"nonfinite export");return x;}
int num(std::ifstream& f,int max){double x=rd(f);require(x>=0&&x<=max&&std::floor(x)==x,"bad integer");return static_cast<int>(x);}
V vec3(std::ifstream& f){return {rd(f),rd(f),rd(f)};}
struct MeshData{std::vector<T> triangles;std::vector<int> counts,ids;std::vector<Box> reference;std::vector<unsigned char> bad;};
MeshData load_mesh(std::ifstream& f){
 MeshData m;require(num(f,98)==98,"component count");require(num(f,28928)==28928,"face count");require(num(f,18988)==18988,"vertex inventory");require(num(f,288)==288,"degenerate inventory");
 for(int g=0;g<98;++g){int n=num(f,28928);require(n>0&&m.ids.size()+n<=28928,"bad component range");m.counts.push_back(n);m.ids.insert(m.ids.end(),n,g);}
 require(m.ids.size()==28928,"incomplete component mapping");m.triangles.resize(28928);m.reference.resize(28928);int bad=0;
 for(T& t:m.triangles){for(V& p:t)p=vec3(f);T e;bool deg=!edges(t,e);m.bad.push_back(deg);bad+=deg;}
 require(bad==288,"native degeneracy mismatch");
 for(Box& b:m.reference){for(double& x:b)x=rd(f);for(int i=0;i<3;++i)require(b[i]<=b[i+3],"invalid reference box");}
 return m;
}
bool parity(const Result& r,const std::vector<Pair>& expected){return r.status==COMPLETE&&r.total==836829184ULL&&r.culled+r.pairs.size()==r.total&&r.pairs==expected;}
int main(int argc,char** argv){try{
 require(argc>=2&&argc<=38&&sizeof(double)==8&&std::numeric_limits<double>::is_iec559,"bad invocation");std::uint16_t endian=1;require(*reinterpret_cast<unsigned char*>(&endian)==1,"little endian required");
 std::optional<Forest> old_a,old_b;std::vector<int> counts_a,counts_b;std::uint64_t total_pairs=0,total_culled=0,total_candidates=0,total_bad_candidates=0,total_bounds=0;int refits=0;
 for(int k=1;k<argc;++k){std::ifstream f(argv[k],std::ios::binary);require(bool(f),"missing export");require(num(f,3065102)==3065102,"schema");int weather=num(f,1),index=num(f,19);require(index>=1,"index");
  double duration=rd(f);require(duration>=0&&duration<=0.0001,"window");V o=vec3(f),v=vec3(f),acc=vec3(f),wa=vec3(f),wb=vec3(f),z{0,0,0};
  auto a=load_mesh(f),b=load_mesh(f);require(a.counts==b.counts,"component partition mismatch");
  int n=num(f,100000);std::vector<Pair> expected;expected.reserve(n);
  for(int i=0;i<n;++i){int x=num(f,28927),y=num(f,28927);expected.emplace_back(x,y);}
  require(f.peek()==std::char_traits<char>::eof(),"trailing bytes");require(std::is_sorted(expected.begin(),expected.end())&&std::adjacent_find(expected.begin(),expected.end())==expected.end(),"reference pairs not unique sorted");
  double ra,rb;require(prepare_mesh(a.triangles,true,ra)&&prepare_mesh(b.triangles,true,rb),"invalid mesh");
  double speed=std::max(norm(v),norm(add(v,mul(acc,duration))))+norm(wa)*ra+norm(wb)*rb;
  require(std::isfinite(ra+rb+norm(o)+speed*duration)&&ra+rb+norm(o)+speed*duration<=10000&&std::max(norm(wa),norm(wb))*duration<=10000,"motion domain");
  auto aa=swept(a.triangles,z,z,z,wa,duration),bb=swept(b.triangles,o,v,acc,wb,duration);
  require(aa==a.reference&&bb==b.reference,"native swept box mismatch");total_bounds+=aa.size()+bb.size();
  auto now=[](){return std::chrono::steady_clock::now();};auto elapsed=[&](auto t){return std::chrono::duration_cast<std::chrono::microseconds>(now()-t).count();};
  auto t=now();Tree fa(aa,4),fb(bb,4);auto flat_build=elapsed(t);t=now();auto flat=traverse_boxes(aa,bb,fa,fb,100000);auto flat_query=elapsed(t);require(parity(flat,expected),"flat native pair mismatch");
  t=now();auto ma=Forest::build(aa,a.ids,98),mb=Forest::build(bb,b.ids,98);auto multi_build=elapsed(t);require(ma&&mb,"component build failed");t=now();auto multi=ma->candidates(*mb);auto multi_query=elapsed(t);require(parity(multi,expected),"component pair mismatch");
  long long refit_us=0;std::size_t changed=0,reused=0;bool did_refit=false;
  if(old_a){require(counts_a==a.counts&&counts_b==b.counts,"partition changed between exports");Forest::Update sa,sb;t=now();require(old_a->update(aa,sa)&&old_b->update(bb,sb),"component refit failed");refit_us=elapsed(t);require(parity(old_a->candidates(*old_b),expected),"refitted pair mismatch");changed=sa.changed+sb.changed;reused=sa.reused+sb.reused;require(changed+reused==196,"refit accounting");++refits;did_refit=true;}
  else{old_a=std::move(ma);old_b=std::move(mb);counts_a=a.counts;counts_b=b.counts;}
  std::uint64_t bad=0;for(Pair p:expected)if(a.bad[p.first]||b.bad[p.second])++bad;
  total_pairs+=flat.total;total_culled+=flat.culled;total_candidates+=n;total_bad_candidates+=bad;
  std::cout<<"APEX_REAL_COMPONENT_CASE {\"weather\":\""<<(weather?"wet":"dry")<<"\",\"index\":"<<index<<",\"parts\":196,\"triangles\":57856,\"degenerate\":576,\"bounds_equal\":57856,\"total\":"<<flat.total<<",\"culled\":"<<flat.culled<<",\"candidates\":"<<n<<",\"degenerate_candidates\":"<<bad<<",\"flat_build_us\":"<<flat_build<<",\"flat_query_us\":"<<flat_query<<",\"multi_build_us\":"<<multi_build<<",\"multi_query_us\":"<<multi_query<<",\"refit\":"<<(did_refit?"true":"false")<<",\"refit_us\":"<<refit_us<<",\"changed\":"<<changed<<",\"reused\":"<<reused<<"}\n";
 }
 std::cout<<"APEX_REAL_COMPONENT_TOTALS {\"cases\":"<<argc-1<<",\"refits\":"<<refits<<",\"bounds_equal\":"<<total_bounds<<",\"total\":"<<total_pairs<<",\"culled\":"<<total_culled<<",\"candidates\":"<<total_candidates<<",\"degenerate_candidates\":"<<total_bad_candidates<<"}\n";return 0;
 }catch(const std::exception& e){std::cerr<<"component replay failed: "<<e.what()<<"\n";return 1;}}
