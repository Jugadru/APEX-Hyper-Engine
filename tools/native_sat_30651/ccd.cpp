// Isolated continuous triangle surface search, preserving reference semantics.
// Reuse the previously homologated SAT math without changing its executable.
#ifndef APEX_CCD_USE_EXISTING_KERNEL
#define main apex_sat_sample_main
#include "kernel.cpp"
#undef main
#endif
#include <map>
struct SweepRow {Row motion;double duration,begin;};
enum Status {INVALID=0,DEGENERATE_OR_INVALID=1,UNRESOLVED=2,NO_CONTACT=3,CONTACT_BRACKET=4};
struct Hit {Status status;double lo=0,hi=0,witness=0;int nodes=0;};
bool finite(V a){return std::all_of(a.begin(),a.end(),[](double x){return std::isfinite(x);});}
bool valid_triangle(const T& a){T e;return finite(a[0])&&finite(a[1])&&finite(a[2])&&edges(a,e);}
double radius(const T& a){double r=0;for(V p:a)r=std::max(r,norm(p));return r;}
Hit sweep(const SweepRow& input){
 Row r=input.motion;double duration=input.duration,begin=input.begin;
 if(!finite(r.o)||!finite(r.v)||!finite(r.acc)||!finite(r.wa)||!finite(r.wb)||
    !std::isfinite(duration)||duration<0||duration>2||!std::isfinite(begin)||begin<0||begin>duration)return {INVALID};
 if(!valid_triangle(r.a)||!valid_triangle(r.b))return {DEGENERATE_OR_INVALID};
 constexpr double space_eps=1e-7,time_eps=1e-7;
 constexpr int max_nodes=65536;
 double ra=radius(r.a),rb=radius(r.b);
 double speed=std::max(norm(r.v),norm(add(r.v,mul(r.acc,duration))))+norm(r.wa)*ra+norm(r.wb)*rb;
 double scale=ra+rb+norm(r.o)+speed*duration;
 if(!std::isfinite(scale)||scale>10000||std::max(norm(r.wa),norm(r.wb))*duration>10000)return {INVALID};
 auto at=[&](double t,double cutoff){r.t=t;r.cutoff=cutoff;return sample(r);};
 double first=at(begin,inf);
 if(!std::isfinite(first))return {UNRESOLVED,begin,duration,0,1};
 if(first<=0)return {CONTACT_BRACKET,begin,begin,first,1};
 if(speed==0||duration==begin)return first>space_eps?Hit{NO_CONTACT,duration,duration,0,1}:Hit{UNRESOLVED,begin,duration,0,1};
 std::vector<std::array<double,2>> stack;stack.reserve(64);stack.push_back({begin,duration});
 double earliest=inf;int nodes=0;
 while(!stack.empty()){
  auto interval=stack.back();stack.pop_back();double lo=interval[0],hi=interval[1],mid=(lo+hi)*0.5;
  if(nodes>=max_nodes)return {UNRESOLVED,std::min(earliest,lo),duration,0,nodes};
  ++nodes;
  double cutoff=speed*(hi-lo)*0.5+space_eps,g=at(mid,cutoff);
  if(!std::isfinite(g))return {UNRESOLVED,std::min(earliest,lo),duration,0,nodes};
  if(g>cutoff)continue;
  if(hi-lo<=time_eps){
   earliest=std::min(earliest,lo);
   for(double t:{lo,mid,hi}){
    double witness=t==mid?g:at(t,inf);
    if(std::isfinite(witness)&&witness<=0)return {CONTACT_BRACKET,earliest,t,witness,nodes};
   }
   continue;
  }
  stack.push_back({mid,hi});stack.push_back({lo,mid});
 }
 if(std::isfinite(earliest))return {UNRESOLVED,earliest,duration,0,nodes};
 return {NO_CONTACT,duration,duration,0,nodes};
}
bool equal(const Hit& a,const Hit& b){return a.status==b.status&&a.lo==b.lo&&a.hi==b.hi&&a.witness==b.witness&&a.nodes==b.nodes;}
#ifndef APEX_CCD_NO_MAIN
int main(int argc,char** argv){
 if(argc!=2||sizeof(double)!=8||!std::numeric_limits<double>::is_iec559)return 2;
 std::uint16_t endian=1;if(*reinterpret_cast<unsigned char*>(&endian)!=1)return 2;
 std::ifstream f(argv[1],std::ios::binary);if(!f)return 2;
 std::vector<SweepRow> inputs;std::vector<Hit> expected;std::array<double,40> a;
 while(f.read(reinterpret_cast<char*>(a.data()),sizeof(a))){
  SweepRow q{};int k=0;auto fill=[&](V& v){for(double& x:v)x=a[k++];};
  for(V& v:q.motion.a)fill(v);for(V& v:q.motion.b)fill(v);
  for(V* v:{&q.motion.o,&q.motion.v,&q.motion.acc,&q.motion.wa,&q.motion.wb})fill(*v);
  q.duration=a[k++];q.begin=a[k++];
  double code=a[k++],lo=a[k++],hi=a[k++],witness=a[k++],nodes=a[k++];
  if(!(code>=0&&code<=4&&std::floor(code)==code&&nodes>=0&&nodes<=65536&&std::floor(nodes)==nodes&&std::isfinite(lo)&&std::isfinite(hi)&&std::isfinite(witness)))return 2;
  inputs.push_back(q);expected.push_back({static_cast<Status>(static_cast<int>(code)),lo,hi,witness,static_cast<int>(nodes)});
 }
 if(!f.eof()||f.gcount()!=0||inputs.empty())return 2;
 std::array<int,5> counts{};std::size_t passed=0;std::uint64_t nodes=0;
 for(std::size_t i=0;i<inputs.size();++i){Hit h=sweep(inputs[i]);++counts[h.status];nodes+=h.nodes;
  if(equal(h,expected[i]))++passed;else if(i<100000&&passed+5>=i)std::cerr<<"mismatch row "<<i<<" status "<<h.status<<" expected "<<expected[i].status<<" nodes "<<h.nodes<<" expected "<<expected[i].nodes<<"\n";}
 std::uint64_t checksum=0;
 std::cout<<"APEX_CPP_CCD {\"rows\":"<<inputs.size()<<",\"matched\":"<<passed<<",\"nodes\":"<<nodes<<",\"statuses\":[";
 for(int i=0;i<5;++i){if(i)std::cout<<",";std::cout<<counts[i];}std::cout<<"],\"times_us\":[";
 for(int trial=0;trial<5;++trial){auto start=std::chrono::steady_clock::now();for(const auto& q:inputs){Hit h=sweep(q);checksum+=static_cast<unsigned>(h.status)+h.nodes;}auto us=std::chrono::duration_cast<std::chrono::microseconds>(std::chrono::steady_clock::now()-start).count();if(trial)std::cout<<",";std::cout<<us;}
 std::cout<<"],\"checksum\":"<<checksum<<"}\n";return passed==inputs.size()?0:1;
}

#endif
