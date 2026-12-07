// Experimental component-partition temporal search. The flat oracle is unchanged.
#define APEX_TEMPORAL_NO_MAIN
#include "hybrid_mesh_search.hpp"
#include <functional>
#include <cstdlib>
#include <string>
std::vector<Node> component_topology(const std::vector<Box>& boxes,const std::vector<int>& counts,int leaf){
 require(!boxes.empty()&&boxes.size()<=100000&&counts.size()<=4096&&!counts.empty(),"component topology size");
 require(leaf>=1&&leaf<=32,"leaf size");
 std::vector<Tree> parts;std::vector<Box> roots;std::vector<int> starts;std::size_t start=0;
 for(int n:counts){
  require(n>0&&start+static_cast<std::size_t>(n)<=boxes.size(),"component range");
  starts.push_back(static_cast<int>(start));
  parts.emplace_back(std::vector<Box>(boxes.begin()+start,boxes.begin()+start+n),leaf);
  roots.push_back(parts.back().nodes[0].box);start+=n;
 }
 require(start==boxes.size(),"component coverage");
 // Exactly one component at each TLAS leaf. Replace it by its BLAS root.
 Tree top(roots,1);std::vector<Node> result;result.reserve(2*boxes.size()-1);
 std::function<int(int,int)> graft=[&](int group,int id){
  Node n=parts[group].nodes[id];int me=static_cast<int>(result.size());result.push_back(n);
  if(n.left<0){for(int& x:result[me].ids)x+=starts[group];}
  else{int l=graft(group,n.left),r=graft(group,n.right);result[me].left=l;result[me].right=r;}
  return me;
 };
 std::function<int(int)> expand=[&](int id){
  const Node& n=top.nodes[id];
  if(n.left<0){require(n.ids.size()==1,"top leaf");return graft(n.ids[0],0);}
  int me=static_cast<int>(result.size());result.push_back(n);
  int l=expand(n.left),r=expand(n.right);
  result[me].left=l;result[me].right=r;result[me].count=result[l].count+result[r].count;
  result[me].box=unite(result[l].box,result[r].box);return me;
 };
 require(expand(0)==0,"root index");
 std::vector<Node> checked;require(refit_tree(result,boxes,leaf,checked),"grafted topology invalid");
 require(checked.size()==result.size(),"topology size mismatch");
 return checked;
}
std::vector<int> read_counts(std::ifstream& f){
 require(integer(f,98)==98,"component count");std::vector<int> c;
 for(int i=0;i<98;++i)c.push_back(static_cast<int>(integer(f,28928)));
 require(std::accumulate(c.begin(),c.end(),0)==28928,"face counts");
 return c;
}
int main(int argc,char** argv){try{
#ifdef APEX_HYBRID_R4
 const char* env=std::getenv("APEX_HYBRID_HINT");
 std::string mode=env?env:"bucket";
 if(mode=="bucket")temporal::hybrid_hint_mode=temporal::HintMode::Bucket;
 else if(mode=="direct")temporal::hybrid_hint_mode=temporal::HintMode::Direct;
 else if(mode=="legacy")temporal::hybrid_hint_mode=temporal::HintMode::Legacy;
 else throw std::runtime_error("invalid proposal mode");
#endif
#ifdef APEX_HYBRID_R5
 const char* filter_env=std::getenv("APEX_HYBRID_FILTER");
 std::string filter_mode=filter_env?filter_env:"fast";
 if(filter_mode=="off")hn::fast::mode=hn::fast::Mode::Off;
 else if(filter_mode=="fast")hn::fast::mode=hn::fast::Mode::Fast;
 else if(filter_mode=="shadow")hn::fast::mode=hn::fast::Mode::Shadow;
 else throw std::runtime_error("invalid filter mode");
#endif
#ifdef APEX_HYBRID_R6
 const char* simd_env=std::getenv("APEX_HYBRID_SIMD");
 std::string simd_mode=simd_env?simd_env:"scalar";
 if(!hn::fast::configure_backend(simd_mode)){std::cerr<<"APEX_SIMD_UNSUPPORTED "<<simd_mode<<"\n";return 77;}
 std::cout<<"APEX_HYBRID_SIMD {\"requested\":\""<<simd_mode<<"\",\"actual\":\""<<hn::fast::backend_name<<"\"}\n";
 if(argc==2&&std::string(argv[1])=="--capability")return 0;
#endif
 require(argc>=2&&argc<=38&&sizeof(double)==8&&std::numeric_limits<double>::is_iec559,"invocation");
 std::uint16_t endian=1;require(*reinterpret_cast<unsigned char*>(&endian)==1,"endian");
 std::vector<Node> previous_a,previous_b;std::vector<int> previous_ca,previous_cb;
 for(int k=1;k<argc;++k){
  std::string path=argv[k];std::ifstream f(path,std::ios::binary);require(bool(f),"missing export");
  require(integer(f,3065103)==3065103,"schema");int weather=static_cast<int>(integer(f,1)),index=static_cast<int>(integer(f,19));require(index>=1,"index");
  Input q;q.duration=read(f);q.o=read_v(f);q.v=read_v(f);q.acc=read_v(f);q.wa=read_v(f);q.wb=read_v(f);q.leaf=4;q.limit=100000;q.allow=true;
  Pair seed{static_cast<int>(integer(f,28928))-1,static_cast<int>(integer(f,28928))-1};
  q.a=mesh(f);q.b=mesh(f);require(q.a.size()==28928&&q.b.size()==28928,"face inventory");
  auto old_a=read_topology(f,q.a.size()),old_b=read_topology(f,q.b.size());require(f.peek()==std::char_traits<char>::eof(),"trailing original export");
  std::ifstream groups(path+".groups",std::ios::binary);require(bool(groups),"missing component ranges");
  require(integer(groups,3065104)==3065104,"component schema");
  require(integer(groups,1)==static_cast<unsigned>(weather)&&integer(groups,19)==static_cast<unsigned>(index),"component identity");
  auto ca=read_counts(groups),cb=read_counts(groups);require(groups.peek()==std::char_traits<char>::eof(),"component trailing data");
  V z{0,0,0};auto start=std::chrono::steady_clock::now();
  auto aa=swept(q.a,z,z,z,z,0),bb=swept(q.b,z,z,z,z,0);
  bool reused=!previous_a.empty();
  if(reused){require(ca==previous_ca&&cb==previous_cb,"component partition changed");}
  else{previous_a=component_topology(aa,ca,q.leaf);previous_b=component_topology(bb,cb,q.leaf);previous_ca=ca;previous_cb=cb;}
  auto topology_us=std::chrono::duration_cast<std::chrono::microseconds>(std::chrono::steady_clock::now()-start).count();
  temporal::hybrid_stats={};auto r=temporal::search(q,previous_a,previous_b,seed);
  auto stats=temporal::hybrid_stats;
  std::cout<<"APEX_HYBRID_MESH_STATS {\"weather\":\""<<(weather?"wet":"dry")<<"\",\"index\":"<<index<<",\"raw\":"<<stats.raw<<",\"refined\":"<<stats.refined<<",\"proposal_unresolved\":"<<stats.unresolved<<",\"interval_nodes\":"<<stats.interval_nodes<<"}\n";
#ifdef APEX_HYBRID_R3
  auto cc=temporal::hybrid_cache_stats;
  std::cout<<"APEX_HYBRID_CACHE {\"weather\":\""<<(weather?"wet":"dry")<<"\",\"index\":"<<index<<",\"geometry_hits\":"<<cc.geometry_hits<<",\"geometry_misses\":"<<cc.geometry_misses<<",\"pose_hits\":"<<cc.pose_hits<<",\"pose_misses\":"<<cc.pose_misses<<",\"time_hits\":"<<cc.time_hits<<",\"time_misses\":"<<cc.time_misses<<"}\n";
#endif
#ifdef APEX_HYBRID_R4
  std::cout<<"APEX_HYBRID_PROFILE {\"weather\":\""<<(weather?"wet":"dry")<<"\",\"index\":"<<index<<",\"mode\":\""<<mode<<"\",\"calls\":"<<stats.calls<<",\"root_excluded\":"<<stats.root_excluded<<",\"hint_calls\":"<<stats.hint_calls<<",\"hint_used\":"<<stats.hint_used<<",\"legacy_calls\":"<<stats.legacy_calls<<",\"witness_calls\":"<<stats.witness_calls<<",\"prep_ns\":"<<stats.prep_ns<<",\"separator_ns\":"<<stats.separator_ns<<",\"proposal_ns\":"<<stats.proposal_ns<<",\"witness_ns\":"<<stats.witness_ns<<"}\n";
#endif
#ifdef APEX_HYBRID_R5
  std::cout<<"APEX_HYBRID_FILTER {\"weather\":\""<<(weather?"wet":"dry")<<"\",\"index\":"<<index<<",\"filter\":\""<<filter_mode<<"\",\"attempts\":"<<stats.fast_attempts<<",\"hits\":"<<stats.fast_hits<<",\"fallbacks\":"<<stats.exact_fallbacks<<",\"shadow_checks\":"<<stats.shadow_checks<<",\"shadow_mismatches\":"<<stats.shadow_mismatches<<",\"unsupported\":"<<stats.unsupported<<",\"fast_ns\":"<<stats.fast_ns<<",\"exact_ns\":"<<stats.exact_ns<<"}\n";
#endif
  print_case(r,weather,index);
  std::cout<<"APEX_TEMPORAL_COMPONENT_META {\"weather\":\""<<(weather?"wet":"dry")<<"\",\"index\":"<<index<<",\"reused\":"<<(reused?"true":"false")<<",\"topology_us\":"<<topology_us<<",\"nodes\":"<<previous_a.size()+previous_b.size()<<"}\n";
  // Keep all outcomes, including failures; independent verifier gates acceptance.
 }
 return 0;
 }catch(const std::exception& e){std::cerr<<"component temporal replay failed: "<<e.what()<<"\n";return 1;}}
