// Included inside namespace hn, after Motion. Experimental binary64 filter.
// Requires IEEE754 nearest rounding, gradual underflow and strict FP flags.
// Positive result certifies separation; false means ONLY "use exact fallback".
namespace fast {
struct D{double lo,hi;};
using DV=std::array<D,3>;using DT=std::array<DV,3>;
enum class Mode{Off,Fast,Shadow};
inline Mode mode=Mode::Fast;
double adjacent(double x,bool up){
 if(!std::isfinite(x))return x;
 if(x==0)return up?std::numeric_limits<double>::denorm_min():-std::numeric_limits<double>::denorm_min();
 std::uint64_t bits;std::memcpy(&bits,&x,8);
 if((x>0)==up)++bits;else --bits;
 double y;std::memcpy(&y,&bits,8);return y;
}
double down(double x){return adjacent(x,false);}
double up(double x){return adjacent(x,true);}
D pt(double x){return {x,x};}
D add(D a,D b){return {down(a.lo+b.lo),up(a.hi+b.hi)};}
D neg(D a){return {-a.hi,-a.lo};}
D sub(D a,D b){return add(a,neg(b));}
D mul_scalar(D a,D b){
 if((a.lo==0&&a.hi==0)||(b.lo==0&&b.hi==0))return pt(0);
 if(a.lo==1&&a.hi==1)return b;if(b.lo==1&&b.hi==1)return a;
 std::array<double,4> q{a.lo*b.lo,a.lo*b.hi,a.hi*b.lo,a.hi*b.hi};
 return {down(*std::min_element(q.begin(),q.end())),up(*std::max_element(q.begin(),q.end()))};
}
#ifdef APEX_HYBRID_R6
// SIMD computes the same four rounded products. Scalar widening and min/max
// preserve the exact endpoint bit pattern and shortcut semantics of R5.
using MulFn=D(*)(D,D);
inline MulFn mul_backend=mul_scalar;
inline const char* backend_name="scalar";
#ifdef APEX_HYBRID_X86_SIMD
__attribute__((target("sse2"))) D mul_sse2(D a,D b){
 if((a.lo==0&&a.hi==0)||(b.lo==0&&b.hi==0))return pt(0);
 if(a.lo==1&&a.hi==1)return b;if(b.lo==1&&b.hi==1)return a;
 std::array<double,4> q;
 __m128d bv=_mm_setr_pd(b.lo,b.hi);
 _mm_storeu_pd(q.data(),_mm_mul_pd(_mm_set1_pd(a.lo),bv));
 _mm_storeu_pd(q.data()+2,_mm_mul_pd(_mm_set1_pd(a.hi),bv));
 return {down(*std::min_element(q.begin(),q.end())),up(*std::max_element(q.begin(),q.end()))};
}
__attribute__((target("avx2"))) D mul_avx2(D a,D b){
 if((a.lo==0&&a.hi==0)||(b.lo==0&&b.hi==0))return pt(0);
 if(a.lo==1&&a.hi==1)return b;if(b.lo==1&&b.hi==1)return a;
 std::array<double,4> q;
 auto av=_mm256_setr_pd(a.lo,a.lo,a.hi,a.hi),bv=_mm256_setr_pd(b.lo,b.hi,b.lo,b.hi);
 _mm256_storeu_pd(q.data(),_mm256_mul_pd(av,bv));
 return {down(*std::min_element(q.begin(),q.end())),up(*std::max_element(q.begin(),q.end()))};
}
#endif
bool configure_backend(const std::string& wanted){
 mul_backend=mul_scalar;backend_name="scalar";
 if(wanted=="scalar")return true;
#ifdef APEX_HYBRID_X86_SIMD
 __builtin_cpu_init();
 if((wanted=="avx2"||wanted=="auto")&&__builtin_cpu_supports("avx2")){mul_backend=mul_avx2;backend_name="avx2";return true;}
 if((wanted=="sse2"||wanted=="auto")&&__builtin_cpu_supports("sse2")){mul_backend=mul_sse2;backend_name="sse2";return true;}
#endif
 return wanted=="auto"; // forced unavailable backend is explicitly SKIPPED by harness
}
D mul(D a,D b){return mul_backend(a,b);}
#else
D mul(D a,D b){return mul_scalar(a,b);}
#endif
D div(D a,int n){return {down(a.lo/double(n)),up(a.hi/double(n))};}
D abs(D a){return {a.lo>0?a.lo:a.hi<0?-a.hi:0.,std::max(-a.lo,a.hi)};}
bool bounded(double x){return std::isfinite(x)&&std::abs(x)<=10000.;}
bool environment(){
 if(!std::numeric_limits<double>::is_iec559||sizeof(double)!=8||std::fegetround()!=FE_TONEAREST)return false;
 volatile double tiny=std::numeric_limits<double>::denorm_min(),normal=std::numeric_limits<double>::min(),half=.5;
 volatile double a=tiny+tiny,b=normal*half;
 return a>0&&b>0&&b<normal;
}
bool valid(const Motion& m,double l,double u){
 if(!(std::isfinite(l)&&std::isfinite(u)&&l>=0&&u>=l&&u<=.2+1e-15))return false;
 if(m.wa[0]!=0||m.wa[2]!=0||m.wb[0]!=0||m.wb[2]!=0)return false;
 for(auto* t:{&m.a,&m.b})for(auto& p:*t)for(double x:p)if(!bounded(x))return false;
 for(auto* v:{&m.o,&m.v,&m.wa,&m.wb})for(double x:*v)if(!bounded(x))return false;
 return abs(mul(pt(m.wa[1]),pt(u))).hi<1&&abs(mul(pt(m.wb[1]),pt(u))).hi<1;
}
DV iv(V a){return {pt(a[0]),pt(a[1]),pt(a[2])};}
DV add(DV a,DV b){for(int i=0;i<3;++i)a[i]=add(a[i],b[i]);return a;}
D dot(const DV& a,const DV& b){D v=pt(0);for(int i=0;i<3;++i)v=add(v,mul(a[i],b[i]));return v;}
void extend(D& x,D y){x.lo=std::min(x.lo,y.lo);x.hi=std::max(x.hi,y.hi);}
bool gap(D a,D b,double err){return down(b.lo-a.hi)>err||down(a.lo-b.hi)>err;}
std::pair<D,D> trig(D x){
 // Taylor through degree 17 (sin) and 16 (cos), |x|<1.
 // Alternating-series tails bounded by 1/19! and 1/18! < 2^-51.
 // Every arithmetic operation is rounded outward; no libm trig authority.
 if(x.lo==0&&x.hi==0)return {pt(0),pt(1)};
 D s=x,c=pt(1),st=x,ct=c,xx=neg(mul(x,x));
 for(int k=1;k<=8;++k){st=div(mul(st,xx),(2*k)*(2*k+1));ct=div(mul(ct,xx),(2*k-1)*(2*k));s=add(s,st);c=add(c,ct);}
 constexpr double rem=0x1p-51;
 return {add(s,{-rem,rem}),add(c,{-rem,rem})};
}
struct Filter{
 const Motion& m;
 D accel{0,0};
 bool accel_ready=false;
 explicit Filter(const Motion& input):m(input){}
 D acceleration(){
  if(!accel_ready){
   auto rad=[](const T& t){double r=0;for(auto& p:t)r=std::max(r,up(std::abs(p[0])+std::abs(p[2])));return D{0,r};};
   accel=add(mul(mul(abs(pt(m.wa[1])),abs(pt(m.wa[1]))),rad(m.a)),mul(mul(abs(pt(m.wb[1])),abs(pt(m.wb[1]))),rad(m.b)));
   accel_ready=true;
  }
  return accel;
 }
 std::pair<DT,DT> pose(double t)const{
  auto transform=[&](const T& tri,double w){
   auto [s,c]=trig(mul(pt(w),pt(t)));DT q;
   for(int i=0;i<3;++i){auto x=pt(tri[i][0]),z=pt(tri[i][2]);q[i]={add(mul(c,x),mul(s,z)),pt(tri[i][1]),sub(mul(c,z),mul(s,x))};}
   return q;
  };
  auto a=transform(m.a,m.wa[1]),b=transform(m.b,m.wb[1]);DV shift;
  for(int i=0;i<3;++i)shift[i]=add(pt(m.o[i]),mul(pt(m.v[i]),pt(t)));
  for(auto& p:b)p=add(p,shift);
  return {a,b};
 }
 bool separated(double l,double h){
  // Exact yaw-invariant vertical projection.
  D ya=pt(m.a[0][1]);for(auto& p:m.a)extend(ya,pt(p[1]));
  D sl=add(pt(m.o[1]),mul(pt(m.v[1]),pt(l))),sh=add(pt(m.o[1]),mul(pt(m.v[1]),pt(h)));
  D yb=add(pt(m.b[0][1]),sl);
  for(auto& p:m.b){extend(yb,add(pt(p[1]),sl));extend(yb,add(pt(p[1]),sh));}
  if(gap(ya,yb,0))return true;
  auto [la,lb]=pose(l);auto [ha,hb]=pose(h);
  D dt=sub(pt(h),pt(l)),err=div(mul(acceleration(),mul(dt,dt)),8);
  for(int axis:{0,2}){
   D a=la[0][axis],b=lb[0][axis];
   for(auto* t:{&la,&ha})for(auto& p:*t)extend(a,p[axis]);
   for(auto* t:{&lb,&hb})for(auto& p:*t)extend(b,p[axis]);
   if(gap(a,b,err.hi))return true;
  }
  // Approximate midpoint only proposes axes. Any finite axis is valid for
  // a separating projection once its bounds are rigorously enclosed.
  double mid=(l+h)*.5;
  auto approx_pose=[&](T t,double w,V o,V v){
   double c=std::cos(w*mid),s=std::sin(w*mid);
   for(auto& p:t)p={c*p[0]+s*p[2]+o[0]+v[0]*mid,p[1]+o[1]+v[1]*mid,-s*p[0]+c*p[2]+o[2]+v[2]*mid};
   return t;
  };
  V z{};T a=approx_pose(m.a,m.wa[1],z,z),b=approx_pose(m.b,m.wb[1],m.o,m.v),ea,eb;
  for(int i=0;i<3;++i){ea[i]=hn::sub(a[(i+1)%3],a[i]);eb[i]=hn::sub(b[(i+1)%3],b[i]);}
  V na=hn::cross(ea[0],ea[1]),nb=hn::cross(eb[0],eb[1]);
  std::array<V,17> axes;int n=0;axes[n++]=na;axes[n++]=nb;
  for(auto x:ea)axes[n++]=hn::cross(na,x);
  for(auto y:eb)axes[n++]=hn::cross(nb,y);
  for(auto x:ea)for(auto y:eb)axes[n++]=hn::cross(x,y);
  for(auto ax:axes){
   double scale=std::abs(ax[0])+std::abs(ax[1])+std::abs(ax[2]);if(!std::isfinite(scale)||scale==0)continue;
   for(double& x:ax)x/=scale;auto axis=iv(ax);
   auto range=[&](const DT& a,const DT& b){D x=dot(a[0],axis);for(auto* t:{&a,&b})for(auto& p:*t)extend(x,dot(p,axis));return x;};
   D ar=range(la,ha),br=range(lb,hb);
   double bound=mul(err,add(abs(axis[0]),abs(axis[2]))).hi;
   if(gap(ar,br,bound))return true;
  }
  return false;
 }
};
} // namespace fast
