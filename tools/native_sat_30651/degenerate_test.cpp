// Independent exact parity corpus for degenerate pair and integrated mesh paths.
#define APEX_TEMPORAL_NO_MAIN
#include "temporal.cpp"
int main(int argc,char** argv){try{
 require(argc==3&&sizeof(double)==8&&std::numeric_limits<double>::is_iec559,"invocation");
 std::uint16_t endian=1;require(*reinterpret_cast<unsigned char*>(&endian)==1,"endian");
 std::ifstream f(argv[1],std::ios::binary);require(bool(f),"missing pair corpus");
 std::array<double,40> a;int count=0,matched=0;std::array<int,5> statuses{};std::uint64_t nodes=0;
 while(f.read(reinterpret_cast<char*>(a.data()),sizeof(a))){
  ccd::SweepRow q{};int k=0;auto fill=[&](V& v){for(double& x:v)x=a[k++];};
  for(V& v:q.motion.a)fill(v);for(V& v:q.motion.b)fill(v);
  for(V* v:{&q.motion.o,&q.motion.v,&q.motion.acc,&q.motion.wa,&q.motion.wb})fill(*v);
  q.duration=a[k++];q.begin=a[k++];
  double code=a[k++],lo=a[k++],hi=a[k++],witness=a[k++],n=a[k++];
  require(code>=0&&code<=3&&std::floor(code)==code&&n>=0&&n<=65536&&std::floor(n)==n&&std::isfinite(lo)&&std::isfinite(hi)&&witness==0,"invalid pair expectation");
  ccd::Hit expected{static_cast<ccd::Status>(static_cast<int>(code)),lo,hi,witness,static_cast<int>(n)};
  auto h=ccd::sweep_degenerate(q);++count;++statuses[h.status];nodes+=h.nodes;
  require(h.status!=ccd::CONTACT_BRACKET,"degenerate path emitted witness");
  if(ccd::equal(h,expected))++matched;else std::cerr<<"degenerate pair mismatch "<<count<<" status "<<h.status<<" expected "<<expected.status<<" nodes "<<h.nodes<<" expected "<<expected.nodes<<"\n";
 }
 require(f.eof()&&f.gcount()==0&&count==148,"pair inventory");
 std::cout<<"APEX_NATIVE_DEGENERATE_PAIRS {\"rows\":"<<count<<",\"matched\":"<<matched<<",\"nodes\":"<<nodes<<",\"statuses\":[";
 for(int i=0;i<5;++i){if(i)std::cout<<",";std::cout<<statuses[i];}std::cout<<"]}\n";
 require(matched==count,"pair parity");
 std::ifstream m(argv[2],std::ios::binary);require(bool(m),"missing mesh corpus");
 int meshes=static_cast<int>(integer(m,200));require(meshes==144,"mesh inventory");
 V z{0,0,0};
 for(int i=1;i<=meshes;++i){
  Input q;q.a=mesh(m);q.b=mesh(m);q.o=read_v(m);q.v=read_v(m);q.acc=read_v(m);q.wa=read_v(m);q.wb=read_v(m);q.duration=read(m);q.leaf=4;q.limit=100000;q.allow=true;
  Pair seed{static_cast<int>(integer(m,q.a.size()))-1,static_cast<int>(integer(m,q.b.size()))-1};
  require(!q.a.empty()&&!q.b.empty()&&q.a.size()<=4&&q.b.size()<=4,"mesh size");
  auto aa=swept(q.a,z,z,z,z,0),bb=swept(q.b,z,z,z,z,0);
  Tree ta(aa,4),tb(bb,4);auto r=temporal::search(q,ta.nodes,tb.nodes,seed);
  require(r.status=="CONTACT_BRACKET"||r.status=="NO_CONTACT"||r.status=="UNRESOLVED","mesh unexpected status");
  print_case(r,0,i);
 }
 require(m.peek()==std::char_traits<char>::eof(),"trailing mesh data");
 return 0;
 }catch(const std::exception& e){std::cerr<<"degenerate parity failed: "<<e.what()<<"\n";return 1;}}
