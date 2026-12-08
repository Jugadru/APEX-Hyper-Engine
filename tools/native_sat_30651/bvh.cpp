// Experimental native broad phase, not a temporal first-contact solver.
#define main apex_sat_sample_main
#include "kernel.cpp"
#undef main
#include <numeric>
#include <utility>
#include <stdexcept>
using Box=std::array<double,6>;
using Pair=std::pair<int,int>;
constexpr double guard=1e-7;
constexpr int max_visits=2000000;
enum Code{INVALID=0,DEGENERATE_OR_INVALID=1,BUDGET_EXCEEDED=2,COMPLETE=3,ACCOUNTING_ERROR=4};
struct Input{std::vector<T> a,b;V o,v,acc,wa,wb;double duration;int leaf,limit;bool allow;};
struct Result{Code status;std::uint64_t total=0,culled=0,checks=0,visits=0;std::vector<Pair> pairs;};
bool finite_v(V a){return std::all_of(a.begin(),a.end(),[](double x){return std::isfinite(x);});}
double radius_t(const T& a){double r=0;for(V p:a)r=std::max(r,norm(p));return r;}
bool prepare_mesh(const std::vector<T>& a,bool allow,double& radius){
 if(a.empty()||a.size()>100000)return false;
 radius=0;
 for(const T& t:a){T e;if(!finite_v(t[0])||!finite_v(t[1])||!finite_v(t[2])||(!allow&&!edges(t,e)))return false;
 radius=std::max(radius,radius_t(t));}
 return true;
}
Box unite(const Box& a,const Box& b){Box r;for(int i=0;i<3;++i){r[i]=std::min(a[i],b[i]);r[i+3]=std::max(a[i+3],b[i+3]);}return r;}
bool overlap(const Box& a,const Box& b){for(int i=0;i<3;++i)if(a[i]-b[i+3]>guard||b[i]-a[i+3]>guard)return false;return true;}
std::vector<Box> swept_range(const T* points,std::size_t count,V o,V v,V acc,V w,double duration){
 double mid=duration*0.5;
 V center=add(o,mul(add(v,mul(acc,0.5*mid)),mid)),end_v=add(v,mul(acc,duration));
 double rate=norm(w);std::vector<Box> boxes;boxes.reserve(count);
 for(std::size_t k=0;k<count;++k){const T& t=points[k];
  double rotation_pad=radius_t(t)*rate*mid;Box box{inf,inf,inf,-inf,-inf,-inf};
  for(V p:rotate(t,w,mid)){V q=add(p,center);for(int i=0;i<3;++i){box[i]=std::min(box[i],q[i]);box[i+3]=std::max(box[i+3],q[i]);}}
  for(int i=0;i<3;++i){double pad=rotation_pad+std::max(std::abs(v[i]),std::abs(end_v[i]))*mid+guard;box[i]-=pad;box[i+3]+=pad;}
  boxes.push_back(box);
 }
 return boxes;
}
std::vector<Box> swept(const std::vector<T>& points,V o,V v,V acc,V w,double duration){
 return swept_range(points.data(),points.size(),o,v,acc,w,duration);
}
struct Node{Box box;int count,left=-1,right=-1;std::vector<int> ids;};
struct Tree{
 std::vector<Node> nodes;
 int build(const std::vector<Box>& boxes,std::vector<int> ids,int leaf){
  Box box=boxes[ids[0]];for(int id:ids)box=unite(box,boxes[id]);
  int me=static_cast<int>(nodes.size());nodes.push_back(Node{box,static_cast<int>(ids.size())});
  if(static_cast<int>(ids.size())<=leaf){nodes[me].ids=std::move(ids);return me;}
  int axis=0;for(int i=1;i<3;++i)if(box[i+3]-box[i]>box[axis+3]-box[axis])axis=i;
  std::sort(ids.begin(),ids.end(),[&](int a,int b){double ca=boxes[a][axis]+boxes[a][axis+3],cb=boxes[b][axis]+boxes[b][axis+3];return ca==cb?a<b:ca<cb;});
  auto middle=ids.begin()+ids.size()/2;
  int left=build(boxes,std::vector<int>(ids.begin(),middle),leaf);
  int right=build(boxes,std::vector<int>(middle,ids.end()),leaf);
  nodes[me].left=left;nodes[me].right=right;return me;
 }
 explicit Tree(const std::vector<Box>& boxes,int leaf){std::vector<int> ids(boxes.size());std::iota(ids.begin(),ids.end(),0);nodes.reserve(boxes.size()*2);build(boxes,std::move(ids),leaf);}
};
Result traverse_boxes(const std::vector<Box>& aa,const std::vector<Box>& bb,const Tree& a,const Tree& b,int limit){
 Result r{COMPLETE};r.total=static_cast<std::uint64_t>(aa.size())*bb.size();
 std::vector<Pair> stack{{0,0}};
 while(!stack.empty()){
  if(r.visits>=max_visits)return {BUDGET_EXCEEDED,0,0,0,r.visits};
  auto p=stack.back();stack.pop_back();const Node& l=a.nodes[p.first];const Node& h=b.nodes[p.second];++r.visits;
  if(!overlap(l.box,h.box)){r.culled+=static_cast<std::uint64_t>(l.count)*h.count;continue;}
  bool la=l.left<0,lb=h.left<0;
  if(la&&lb){for(int i:l.ids)for(int j:h.ids){++r.checks;if(!overlap(aa[i],bb[j])){++r.culled;continue;}if(r.pairs.size()>=static_cast<std::size_t>(limit))return {BUDGET_EXCEEDED,0,0,0,r.visits};r.pairs.emplace_back(i,j);}}
  else if(!la&&(lb||l.count>=h.count)){stack.emplace_back(l.right,p.second);stack.emplace_back(l.left,p.second);}
  else{stack.emplace_back(p.first,h.right);stack.emplace_back(p.first,h.left);}
 }
 std::sort(r.pairs.begin(),r.pairs.end());
 if(r.culled+r.pairs.size()!=r.total)return {ACCOUNTING_ERROR};
 return r;
}
Result query(const Input& q){
 if(!finite_v(q.o)||!finite_v(q.v)||!finite_v(q.acc)||!finite_v(q.wa)||!finite_v(q.wb)||!std::isfinite(q.duration)||q.duration<0||q.duration>2||q.leaf<1||q.leaf>32||q.limit<1||q.limit>1000000)return {INVALID};
 double ra,rb;if(!prepare_mesh(q.a,q.allow,ra)||!prepare_mesh(q.b,q.allow,rb))return {DEGENERATE_OR_INVALID};
 double speed=std::max(norm(q.v),norm(add(q.v,mul(q.acc,q.duration))))+norm(q.wa)*ra+norm(q.wb)*rb;
 double scale=ra+rb+norm(q.o)+speed*q.duration;
 if(!std::isfinite(scale)||scale>10000||std::max(norm(q.wa),norm(q.wb))*q.duration>10000)return {INVALID};
 V zero{0,0,0};auto aa=swept(q.a,zero,zero,zero,q.wa,q.duration),bb=swept(q.b,q.o,q.v,q.acc,q.wb,q.duration);
 Tree a(aa,q.leaf),b(bb,q.leaf);
 return traverse_boxes(aa,bb,a,b,q.limit);
}
bool equal(const Result& a,const Result& b){return a.status==b.status&&a.total==b.total&&a.culled==b.culled&&a.checks==b.checks&&a.visits==b.visits&&a.pairs==b.pairs;}
std::uint64_t checksum(const Result& r){return r.status+r.total+r.culled+r.checks+r.visits+r.pairs.size();}
double read(std::ifstream& f){double x;if(!f.read(reinterpret_cast<char*>(&x),sizeof(x)))throw std::runtime_error("truncated corpus");return x;}
std::uint64_t integer(std::ifstream& f,std::uint64_t max){double x=read(f);if(!std::isfinite(x)||x<0||x>static_cast<double>(max)||std::floor(x)!=x)throw std::runtime_error("invalid integer");return static_cast<std::uint64_t>(x);}
V read_v(std::ifstream& f){return {read(f),read(f),read(f)};}
std::vector<T> mesh(std::ifstream& f){std::vector<T> a(integer(f,100000));for(T& t:a)for(V& p:t)p=read_v(f);return a;}
#ifndef APEX_BVH_NO_MAIN
int main(int argc,char** argv){
 try{
 if(argc!=2||sizeof(double)!=8||!std::numeric_limits<double>::is_iec559)return 2;
 std::uint16_t endian=1;if(*reinterpret_cast<unsigned char*>(&endian)!=1)return 2;
 std::ifstream f(argv[1],std::ios::binary);if(!f)return 2;
 auto n=integer(f,100);std::vector<Input> inputs;std::vector<Result> expected;
 for(std::uint64_t i=0;i<n;++i){
  Input q;q.a=mesh(f);q.b=mesh(f);q.o=read_v(f);q.v=read_v(f);q.acc=read_v(f);q.wa=read_v(f);q.wb=read_v(f);q.duration=read(f);q.leaf=static_cast<int>(integer(f,100));q.limit=static_cast<int>(integer(f,1000000));q.allow=integer(f,1)!=0;
  Result r{static_cast<Code>(integer(f,4))};r.total=integer(f,10000000000ULL);r.culled=integer(f,10000000000ULL);r.checks=integer(f,10000000000ULL);r.visits=integer(f,2000000);
  auto pairs=integer(f,1000000);for(std::uint64_t j=0;j<pairs;++j){int a=static_cast<int>(integer(f,100000)),b=static_cast<int>(integer(f,100000));r.pairs.emplace_back(a,b);}
  inputs.push_back(std::move(q));expected.push_back(std::move(r));
 }
 if(f.peek()!=std::char_traits<char>::eof()||n==0)return 2;
 std::size_t matched=0;std::array<int,5> statuses{};std::uint64_t total=0,culled=0,pairs=0,visits=0;
 for(std::size_t i=0;i<inputs.size();++i){auto r=query(inputs[i]);++statuses[r.status];total+=r.total;culled+=r.culled;pairs+=r.pairs.size();visits+=r.visits;if(equal(r,expected[i]))++matched;else std::cerr<<"BVH mismatch case "<<i<<" status "<<r.status<<" expected "<<expected[i].status<<" pairs "<<r.pairs.size()<<" expected "<<expected[i].pairs.size()<<"\n";}
 std::cout<<"APEX_CPP_BVH {\"cases\":"<<n<<",\"matched\":"<<matched<<",\"total\":"<<total<<",\"culled\":"<<culled<<",\"pairs\":"<<pairs<<",\"visits\":"<<visits<<",\"statuses\":[";
 for(int i=0;i<5;++i){if(i)std::cout<<",";std::cout<<statuses[i];}std::cout<<"],\"times_us\":[";
 std::uint64_t check=0;
 for(int trial=0;trial<3;++trial){auto start=std::chrono::steady_clock::now();for(const auto& q:inputs)check+=checksum(query(q));auto us=std::chrono::duration_cast<std::chrono::microseconds>(std::chrono::steady_clock::now()-start).count();if(trial)std::cout<<",";std::cout<<us;}
 std::cout<<"],\"checksum\":"<<check<<"}\n";return matched==n?0:1;
 }catch(const std::exception& e){std::cerr<<e.what()<<"\n";return 2;}
}

#endif
