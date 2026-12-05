// Isolated refit audit; no game integration or external dependency.
#define APEX_BVH_NO_MAIN
#include "bvh.cpp"
#include "refit.hpp"
std::vector<Box> read_boxes(std::ifstream& f){
 std::vector<Box> b(integer(f,100000));for(auto& x:b)for(double& v:x)v=read(f);return b;
}
std::vector<Node> read_nodes(std::ifstream& f){
 std::vector<Node> n(integer(f,200000));
 for(auto& x:n){
  for(double& v:x.box)v=read(f);x.count=static_cast<int>(integer(f,100000));
  x.left=static_cast<int>(integer(f,200000))-1;x.right=static_cast<int>(integer(f,200000))-1;
  x.ids.resize(integer(f,32));for(int& id:x.ids)id=static_cast<int>(integer(f,100000));
 }
 return n;
}
Result read_result(std::ifstream& f){
 Result r{static_cast<Code>(integer(f,4))};r.total=integer(f,10000000000ULL);r.culled=integer(f,10000000000ULL);
 r.checks=integer(f,10000000000ULL);r.visits=integer(f,2000000);
 auto n=integer(f,1000000);for(std::uint64_t i=0;i<n;++i){int a=static_cast<int>(integer(f,100000)),b=static_cast<int>(integer(f,100000));r.pairs.emplace_back(a,b);}
 return r;
}
bool same_nodes(const std::vector<Node>& a,const std::vector<Node>& b){
 if(a.size()!=b.size())return false;
 for(std::size_t i=0;i<a.size();++i)if(a[i].box!=b[i].box||a[i].count!=b[i].count||a[i].left!=b[i].left||a[i].right!=b[i].right||a[i].ids!=b[i].ids)return false;
 return true;
}
bool same_candidates(const Result& a,const Result& b){
 return a.status==COMPLETE&&b.status==COMPLETE&&a.total==b.total&&a.culled==b.culled&&a.pairs==b.pairs;
}
int invalid_tests(const Tree& tree,const std::vector<Box>& boxes,int leaf){
 int passed=0;auto out=tree.nodes,original=out;
 auto reject=[&](const std::vector<Node>& bad,const std::vector<Box>& b,int l){
  if(!refit_tree(bad,b,l,out)&&same_nodes(out,original))++passed;
 };
 auto bad=tree.nodes;bad[0].left=0;reject(bad,boxes,leaf);
 bad=tree.nodes;--bad[0].count;reject(bad,boxes,leaf);
 bad=tree.nodes;bad[0].right=bad[0].left;reject(bad,boxes,leaf);
 bad=tree.nodes;for(auto& n:bad)if(!n.ids.empty()){n.ids[0]=-1;break;}reject(bad,boxes,leaf);
 bad=tree.nodes;for(auto& n:bad)if(n.ids.size()>1){n.ids[1]=n.ids[0];break;}reject(bad,boxes,leaf);
 bad=tree.nodes;bad.push_back(bad.back());reject(bad,boxes,leaf);
 auto wrong=boxes;wrong[0][0]=wrong[0][3]+1;reject(tree.nodes,wrong,leaf);
 reject(tree.nodes,boxes,0);wrong=boxes;wrong.pop_back();reject(tree.nodes,wrong,leaf);
 return passed;
}
int main(int argc,char** argv){
 try{
 if(argc!=2||sizeof(double)!=8||!std::numeric_limits<double>::is_iec559)return 2;
 std::uint16_t endian=1;if(*reinterpret_cast<unsigned char*>(&endian)!=1)return 2;
 std::ifstream f(argv[1],std::ios::binary);if(!f)return 2;
 auto cases=integer(f,100);if(cases!=8)return 2;
 int matched=0,invalid=0,large=0,exhaustive=0;std::uint64_t pairs=0,total=0,nodes=0;
 std::vector<long long> rebuild_times(5,0),refit_times(5,0);
 std::uint64_t timing_check=0;
 for(std::uint64_t i=0;i<cases;++i){
  int leaf=static_cast<int>(integer(f,32)),limit=static_cast<int>(integer(f,1000000));
  auto a0=read_boxes(f),b0=read_boxes(f),a1=read_boxes(f),b1=read_boxes(f);
  if(a0.empty()||b0.empty()||a0.size()!=a1.size()||b0.size()!=b1.size()||leaf<1||limit<1)return 2;
  auto expected_a=read_nodes(f),expected_b=read_nodes(f);
  auto expected=read_result(f),expected_fresh=read_result(f);
  Tree old_a(a0,leaf),old_b(b0,leaf),a=old_a,b=old_b;
  auto saved_a=old_a.nodes,saved_b=old_b.nodes;
  if(!refit_tree(old_a.nodes,a1,leaf,a.nodes)||!refit_tree(old_b.nodes,b1,leaf,b.nodes))return 1;
  Tree fresh_a(a1,leaf),fresh_b(b1,leaf);
  auto r=traverse_boxes(a1,b1,a,b,limit),fresh=traverse_boxes(a1,b1,fresh_a,fresh_b,limit);
  bool ok=same_nodes(a.nodes,expected_a)&&same_nodes(b.nodes,expected_b)&&same_nodes(old_a.nodes,saved_a)&&same_nodes(old_b.nodes,saved_b)&&equal(r,expected)&&equal(fresh,expected_fresh)&&same_candidates(r,fresh);
  if(a1.size()*b1.size()<=4096){
   std::vector<Pair> brute;for(std::size_t x=0;x<a1.size();++x)for(std::size_t y=0;y<b1.size();++y)if(overlap(a1[x],b1[y]))brute.emplace_back(x,y);
   if(brute!=r.pairs)ok=false;else ++exhaustive;
  }
  if(i==0)invalid=invalid_tests(old_a,a1,leaf);
  if(a1.size()==28928&&b1.size()==28928)++large;
  if(ok)++matched;else std::cerr<<"refit mismatch case "<<i<<"\n";
  pairs+=r.pairs.size();total+=r.total;nodes+=a.nodes.size()+b.nodes.size();
  for(int trial=0;trial<5;++trial){
   auto rebuild=[&]{auto t=std::chrono::steady_clock::now();Tree x(a1,leaf),y(b1,leaf);rebuild_times[trial]+=std::chrono::duration_cast<std::chrono::microseconds>(std::chrono::steady_clock::now()-t).count();timing_check+=x.nodes[0].count+y.nodes[0].count;};
   auto refit=[&]{auto t=std::chrono::steady_clock::now();if(!refit_tree(old_a.nodes,a1,leaf,a.nodes)||!refit_tree(old_b.nodes,b1,leaf,b.nodes))throw std::runtime_error("refit timing failed");refit_times[trial]+=std::chrono::duration_cast<std::chrono::microseconds>(std::chrono::steady_clock::now()-t).count();timing_check+=a.nodes[0].count+b.nodes[0].count;};
   if((trial+i)%2){refit();rebuild();}else{rebuild();refit();}
  }
 }
 if(f.peek()!=std::char_traits<char>::eof())return 2;
 std::cout<<"APEX_CPP_REFIT {\"cases\":"<<cases<<",\"matched\":"<<matched<<",\"invalid_pass\":"<<invalid<<",\"large\":"<<large<<",\"exhaustive\":"<<exhaustive<<",\"pairs\":"<<pairs<<",\"total\":"<<total<<",\"nodes\":"<<nodes<<",\"rebuild_us\":[";
 for(int i=0;i<5;++i){if(i)std::cout<<",";std::cout<<rebuild_times[i];}
 std::cout<<"],\"refit_us\":[";for(int i=0;i<5;++i){if(i)std::cout<<",";std::cout<<refit_times[i];}
 std::cout<<"],\"timing_checksum\":"<<timing_check<<"}\n";
 return matched==8&&invalid==9&&large==1&&exhaustive>=5?0:1;
 }catch(const std::exception& e){std::cerr<<e.what()<<"\n";return 2;}
}
