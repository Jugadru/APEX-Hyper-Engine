// Experimental component-partition temporal search. The flat oracle is unchanged.
#define APEX_TEMPORAL_NO_MAIN
#include "temporal.cpp"
#include <functional>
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
void fixtures(){
 std::vector<Box> a{{0,0,0,1,1,1},{2,0,0,3,1,1},{4,0,0,5,1,1},{6,0,0,7,1,1},{8,0,0,9,1,1}};
 Tree flat(a,2);auto nodes=component_topology(a,{2,1,2},2);Tree multi=flat;multi.nodes=nodes;
 auto f=traverse_boxes(a,a,flat,flat,100),m=traverse_boxes(a,a,multi,multi,100);
 require(f.status==COMPLETE&&m.status==COMPLETE&&f.pairs==m.pairs&&f.total==m.total&&f.culled==m.culled,"topology candidate parity");
 int rejected=0;
 for(auto c:std::vector<std::vector<int>>{{},{2,0,3},{6},{2,2},{-1,6}}){try{component_topology(a,c,2);}catch(const std::runtime_error&){++rejected;}}
 require(rejected==5,"invalid component counts");
 V z{0,0,0};T tri{{V{0,0,0},V{2,0,0},V{0,0,2}}},point{{z,z,z}};
 Input q;q.a={tri,point};q.b={tri};q.o={3,0,0};q.v={-10,0,0};q.acc=q.wa=q.wb=z;q.duration=.5;q.leaf=4;q.limit=100000;q.allow=true;
 auto aa=swept(q.a,z,z,z,z,0),bb=swept(q.b,z,z,z,z,0);
 auto ta=component_topology(aa,{1,1},4),tb=component_topology(bb,{1},4);
 auto r=temporal::search(q,ta,tb,{-1,-1});
 require(r.status=="CONTACT_BRACKET"&&std::abs(r.hi-.1)<2e-6&&r.excluded+r.tested==2,"temporal fixture");
 q.o=z;q.v=z;q.duration=0;q.limit=1;
 r=temporal::search(q,ta,tb,{-1,-1});require(r.status=="BUDGET_EXCEEDED","global pair budget");
 q.limit=100000;q.a={point};aa=swept(q.a,z,z,z,z,0);ta=component_topology(aa,{1},4);
 r=temporal::search(q,ta,tb,{-1,-1});require(r.status=="UNRESOLVED"&&r.degenerate_tested==1&&r.witnesses==0&&r.refined==0,"degenerate unresolved");
 std::cout<<"APEX_TEMPORAL_COMPONENT_FIXTURES {\"valid\":4,\"invalid\":5}\n";
}
int main(int argc,char** argv){try{
 require(argc>=2&&argc<=38&&sizeof(double)==8&&std::numeric_limits<double>::is_iec559,"invocation");
 std::uint16_t endian=1;require(*reinterpret_cast<unsigned char*>(&endian)==1,"endian");fixtures();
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
  auto r=temporal::search(q,previous_a,previous_b,seed);
  print_case(r,weather,index);
  std::cout<<"APEX_TEMPORAL_COMPONENT_META {\"weather\":\""<<(weather?"wet":"dry")<<"\",\"index\":"<<index<<",\"reused\":"<<(reused?"true":"false")<<",\"topology_us\":"<<topology_us<<",\"nodes\":"<<previous_a.size()+previous_b.size()<<"}\n";
  require(r.status=="CONTACT_BRACKET","component temporal result inconclusive");
 }
 return 0;
 }catch(const std::exception& e){std::cerr<<"component temporal replay failed: "<<e.what()<<"\n";return 1;}}
