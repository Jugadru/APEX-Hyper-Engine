// Experimental standalone SAT sample kernel; no Godot ABI or live integration.
#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <fstream>
#include <iostream>
#include <limits>
#include <vector>
using V=std::array<double,3>;
using T=std::array<V,3>;
constexpr double inf=std::numeric_limits<double>::infinity();
V add(V a,V b){return {a[0]+b[0],a[1]+b[1],a[2]+b[2]};}
V sub(V a,V b){return {a[0]-b[0],a[1]-b[1],a[2]-b[2]};}
V mul(V a,double s){return {a[0]*s,a[1]*s,a[2]*s};}
double dot(V a,V b){return a[0]*b[0]+a[1]*b[1]+a[2]*b[2];}
V cross(V a,V b){return {a[1]*b[2]-a[2]*b[1],a[2]*b[0]-a[0]*b[2],a[0]*b[1]-a[1]*b[0]};}
double norm(V a){return std::sqrt(dot(a,a));}
bool unit(V a,V& out){double n=norm(a);if(!(n>1e-14&&std::isfinite(n)))return false;out=mul(a,1.0/n);return true;}
bool edges(const T& t,T& e){for(int i=0;i<3;++i)if(!unit(sub(t[(i+1)%3],t[i]),e[i]))return false;V n;return unit(cross(e[0],e[1]),n);}
T rotate(T a,V w,double t){double speed=norm(w);if(speed==0||t==0)return a;V u=mul(w,1.0/speed);double c=std::cos(speed*t),s=std::sin(speed*t);for(V& p:a)p=add(add(mul(p,c),mul(cross(u,p),s)),mul(u,dot(u,p)*(1.0-c)));return a;}
double axis_gap(const T& a,const T& b,V raw){V n;if(!unit(raw,n))return -inf;
 double a0=dot(a[0],n),a1=dot(a[1],n),a2=dot(a[2],n),b0=dot(b[0],n),b1=dot(b[1],n),b2=dot(b[2],n);
 double al=std::min(std::min(a0,a1),a2),ah=std::max(std::max(a0,a1),a2),bl=std::min(std::min(b0,b1),b2),bh=std::max(std::max(b0,b1),b2);
 return std::max(bl-ah,al-bh);}
double gap(T a,T b,double cutoff){V origin=a[0];for(V& p:a)p=sub(p,origin);for(V& p:b)p=sub(p,origin);
 T ea,eb;if(!edges(a,ea)||!edges(b,eb))return std::numeric_limits<double>::quiet_NaN();V na,nb;
 if(!unit(cross(ea[0],ea[1]),na)||!unit(cross(eb[0],eb[1]),nb))return std::numeric_limits<double>::quiet_NaN();
 double g=axis_gap(a,b,na);if(g>cutoff)return g;g=std::max(g,axis_gap(a,b,nb));if(g>cutoff)return g;
 for(V x:ea){g=std::max(g,axis_gap(a,b,cross(na,x)));if(g>cutoff)return g;for(V y:eb){g=std::max(g,axis_gap(a,b,cross(x,y)));if(g>cutoff)return g;}}
 for(V y:eb){g=std::max(g,axis_gap(a,b,cross(nb,y)));if(g>cutoff)return g;}return g;}
struct Row{T a,b;V o,v,acc,wa,wb;double t,cutoff,expected;};
double sample(const Row& r){T a=rotate(r.a,r.wa,r.t),b=rotate(r.b,r.wb,r.t);V o=add(r.o,mul(add(r.v,mul(r.acc,0.5*r.t)),r.t));for(V& p:b)p=add(p,o);return gap(a,b,r.cutoff);}
int main(int argc,char** argv){
 if(argc!=2||sizeof(double)!=8||!std::numeric_limits<double>::is_iec559)return 2;
 std::uint16_t endian=1;if(*reinterpret_cast<unsigned char*>(&endian)!=1)return 2;
 std::ifstream f(argv[1],std::ios::binary);if(!f)return 2;
 std::vector<Row> rows;std::array<double,36> a;
 while(f.read(reinterpret_cast<char*>(a.data()),sizeof(a))){
  for(int i=0;i<34;++i)if(!std::isfinite(a[i]))return 2;
  if(std::isnan(a[34]))return 2;
  Row r;int k=0;auto fill=[&](V& v){for(double& x:v)x=a[k++];};
  for(V& v:r.a)fill(v);for(V& v:r.b)fill(v);for(V* v:{&r.o,&r.v,&r.acc,&r.wa,&r.wb})fill(*v);
  r.t=a[k++];r.cutoff=a[k++];r.expected=a[k++];rows.push_back(r);
 }
 if(!f.eof()||f.gcount()!=0||rows.size()!=16384)return 2;
 std::size_t equal=0,decisions=0,nans=0;double max_error=0;
 for(const Row& r:rows){double g=sample(r);bool both_nan=std::isnan(g)&&std::isnan(r.expected);if(both_nan)++nans;
  if(g==r.expected||both_nan)++equal;
  if((g>r.cutoff)==(r.expected>r.cutoff)&&std::isnan(g)==std::isnan(r.expected))++decisions;
  if(std::isfinite(g)&&std::isfinite(r.expected))max_error=std::max(max_error,std::abs(g-r.expected));}
 std::uint64_t checksum=0;std::cout<<"APEX_CPP_KERNEL {\"rows\":"<<rows.size()<<",\"exact_equal\":"<<equal<<",\"decision_equal\":"<<decisions<<",\"nan_equal\":"<<nans<<",\"max_error\":"<<max_error<<",\"times_us\":[";
 for(int trial=0;trial<5;++trial){auto start=std::chrono::steady_clock::now();for(const Row& r:rows)if(sample(r)>r.cutoff)++checksum;auto us=std::chrono::duration_cast<std::chrono::microseconds>(std::chrono::steady_clock::now()-start).count();if(trial)std::cout<<",";std::cout<<us;}
 std::cout<<"],\"checksum\":"<<checksum<<"}\n";return equal==rows.size()&&decisions==rows.size()?0:1;
}
