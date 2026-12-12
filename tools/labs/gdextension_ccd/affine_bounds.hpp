#pragma once
// GEO-05B2A: conservative swept bounds for explicitly affine-linear
// trajectories M(u)=(1-u)*M0+u*M1, 0<=u<=1. NOT arbitrary joint paths.
// Each transform: 3 column vectors and translation, 12 binary64 values.
// Each coordinate of a transformed vertex is linear in u; triangle
// points are convex combinations of vertices. Endpoint extrema suffice.
// Requires IEEE binary64 round-to-nearest, no fast math or FP contraction.
#include <cfenv>
namespace apex_affine {
struct Interval {double lo,hi;};
constexpr double domain=10000.0;
inline double down(double x){return std::nextafter(x,-inf);}
inline double up(double x){return std::nextafter(x,inf);}
inline Interval sum(Interval a,Interval b){return {down(a.lo+b.lo),up(a.hi+b.hi)};}
inline Interval product(double a,double b){double x=a*b;return {down(x),up(x)};}
inline bool valid(double x){return std::isfinite(x)&&std::abs(x)<=domain;}
inline bool transform_valid(const double* t){
    for(int i=0;i<24;++i)if(!valid(t[i]))return false;
    return true;
}
inline bool bounds(const T& tri,const double* t,Box& out){
    if(std::fegetround()!=FE_TONEAREST||!transform_valid(t))return false;
    for(const V& p:tri)for(double x:p)if(!valid(x))return false;
    Box next{inf,inf,inf,-inf,-inf,-inf};
    for(int endpoint=0;endpoint<2;++endpoint){
        const double* m=t+12*endpoint;
        for(const V& p:tri)for(int k=0;k<3;++k){
            Interval v{m[9+k],m[9+k]};
            for(int j=0;j<3;++j)v=sum(v,product(m[3*j+k],p[j]));
            next[k]=std::min(next[k],v.lo);
            next[k+3]=std::max(next[k+3],v.hi);
        }
    }
    for(int k=0;k<3;++k){
        next[k]=down(next[k]-guard);next[k+3]=up(next[k+3]+guard);
        if(!std::isfinite(next[k])||!std::isfinite(next[k+3])||std::abs(next[k])>20000||std::abs(next[k+3])>20000)return false;
    }
    out=next;return true;
}
// GEO-05B2B1: explicit quadratic Bezier affine trajectory.
// M(u)=(1-u)^2 M0+2u(1-u) M1+u^2 M2, u in [0,1].
// Subdivide the coordinate control intervals with outward-rounded
// de Casteljau. The convex hull of each leaf encloses its entire curve.
// No assumption that these control matrices reproduce a real joint path.
inline Interval half_sum(Interval a,Interval b){
    Interval h=sum(a,b);
    return {down(h.lo*0.5),up(h.hi*0.5)};
}
inline void bezier_enclose(Interval a,Interval b,Interval c,int depth,double& lo,double& hi){
    if(depth==0){
        lo=std::min(lo,std::min(a.lo,std::min(b.lo,c.lo)));
        hi=std::max(hi,std::max(a.hi,std::max(b.hi,c.hi)));
        return;
    }
    Interval ab=half_sum(a,b),bc=half_sum(b,c),mid=half_sum(ab,bc);
    bezier_enclose(a,ab,mid,depth-1,lo,hi);
    bezier_enclose(mid,bc,c,depth-1,lo,hi);
}
inline bool quadratic_bounds(const T& tri,const double* t,int depth,Box& out){
    if(std::fegetround()!=FE_TONEAREST||depth<0||depth>6)return false;
    for(int i=0;i<36;++i)if(!valid(t[i]))return false;
    for(const V& p:tri)for(double x:p)if(!valid(x))return false;
    Box next{inf,inf,inf,-inf,-inf,-inf};
    for(const V& p:tri)for(int k=0;k<3;++k){
        Interval q[3];
        for(int control=0;control<3;++control){
            const double* m=t+12*control;
            Interval v{m[9+k],m[9+k]};
            for(int j=0;j<3;++j)v=sum(v,product(m[3*j+k],p[j]));
            q[control]=v;
        }
        bezier_enclose(q[0],q[1],q[2],depth,next[k],next[k+3]);
    }
    for(int k=0;k<3;++k){
        next[k]=down(next[k]-guard);next[k+3]=up(next[k+3]+guard);
        if(!std::isfinite(next[k])||!std::isfinite(next[k+3])||std::abs(next[k])>20000||std::abs(next[k+3])>20000)return false;
    }
    out=next;return true;
}

// GEO-05B2B2A: nominal wheel roll about the actual local X axis.
// Fixed affine mount M; p(theta)=M*Rx(theta)*p_local.
// Ordered theta interval within [-1,1] radians. This is not an arbitrary
// steering, suspension or moving-mount trajectory. No libm trig reliance.
// On this domain sin is increasing and cos is even/decreasing for theta>=0.
// Taylor sin degree 13 and cos degree 14 have errors <=1/15! and 1/16!
// respectively, both <1e-12; all arithmetic is outward rounded.
inline Interval negate(Interval a){return {-a.hi,-a.lo};}
inline Interval mul_i(Interval a,Interval b){
    double p[4]={a.lo*b.lo,a.lo*b.hi,a.hi*b.lo,a.hi*b.hi};
    return {down(*std::min_element(p,p+4)),up(*std::max_element(p,p+4))};
}
inline Interval divide_positive(Interval a,double b){return {down(a.lo/b),up(a.hi/b)};}
inline Interval trig_point(double x,bool sine){
    Interval term=sine?Interval{x,x}:Interval{1,1}, total=term;
    Interval square=product(x,x);
    for(int n=1;n<=(sine?6:7);++n){
        const double d=sine?(2*n)*(2*n+1):(2*n-1)*(2*n);
        term=negate(divide_positive(mul_i(term,square),d));
        total=sum(total,term);
    }
    return sum(total,{-1e-12,1e-12});
}
inline bool wheel_bounds(const T& tri,const double* m,double a,double b,Box& out){
    if(std::fegetround()!=FE_TONEAREST||!std::isfinite(a)||!std::isfinite(b)||a<-1||b>1||a>b)return false;
    for(int i=0;i<12;++i)if(!valid(m[i]))return false;
    for(const V& p:tri)for(double x:p)if(!valid(x))return false;
    const Interval sa=trig_point(a,true),sb=trig_point(b,true);
    const Interval ca=trig_point(a,false),cb=trig_point(b,false);
    Interval sn{sa.lo,sb.hi};
    Interval cs{std::min(ca.lo,cb.lo),a<=0&&b>=0?1.0:std::max(ca.hi,cb.hi)};
    Box next{inf,inf,inf,-inf,-inf,-inf};
    for(const V& p:tri)for(int k=0;k<3;++k){
        Interval base=sum({m[9+k],m[9+k]},product(m[k],p[0]));
        Interval ccoef=sum(product(m[3+k],p[1]),product(m[6+k],p[2]));
        Interval scoef=sum(product(m[6+k],p[1]),negate(product(m[3+k],p[2])));
        Interval v=sum(sum(base,mul_i(ccoef,cs)),mul_i(scoef,sn));
        next[k]=std::min(next[k],v.lo);
        next[k+3]=std::max(next[k+3],v.hi);
    }
    for(int k=0;k<3;++k){
        next[k]=down(next[k]-guard);next[k+3]=up(next[k+3]+guard);
        if(!std::isfinite(next[k])||!std::isfinite(next[k+3])||std::abs(next[k])>20000||std::abs(next[k+3])>20000)return false;
    }
    out=next;return true;
}

// GEO-05B2B2B: fixed affine root, chassis Rx(pitch)*Rz(roll),
// local heave and optional Rx(DRS) at its authored hinge.
// All angle intervals independently bounded in [-1,1] radians.
// This rectangular parameter domain encloses correlated paths too,
// but is not a model of dynamic suspension or arbitrary root movement.
using IV=std::array<Interval,3>;
inline bool angle_range(const double* p){return std::isfinite(p[0])&&std::isfinite(p[1])&&p[0]>=-1&&p[1]<=1&&p[0]<=p[1];}
struct TrigRange{Interval s,c;};
inline TrigRange trig_range(const double* p){
    double a=p[0],b=p[1];
    auto sa=trig_point(a,true),sb=trig_point(b,true);
    auto ca=trig_point(a,false),cb=trig_point(b,false);
    return {{sa.lo,sb.hi},{std::min(ca.lo,cb.lo),a<=0&&b>=0?1.0:std::max(ca.hi,cb.hi)}};
}
inline IV rx(IV p,const TrigRange& a){
    return {p[0],sum(mul_i(p[1],a.c),negate(mul_i(p[2],a.s))),
                  sum(mul_i(p[1],a.s),mul_i(p[2],a.c))};
}
inline IV rz(IV p,const TrigRange& a){
    return {sum(mul_i(p[0],a.c),negate(mul_i(p[1],a.s))),
            sum(mul_i(p[0],a.s),mul_i(p[1],a.c)),p[2]};
}
inline bool body_bounds(const T& tri,const double* m,Box& out){
    // 12 root values, 3 hinge coordinates, pitch/roll/DRS/heave pairs.
    if(std::fegetround()!=FE_TONEAREST)return false;
    for(int i=0;i<15;++i)if(!valid(m[i]))return false;
    for(int i=15;i<=19;i+=2)if(!angle_range(m+i))return false;
    if(!valid(m[21])||!valid(m[22])||m[21]>m[22])return false;
    for(const V& p:tri)for(double x:p)if(!valid(x))return false;
    auto pitch=trig_range(m+15),roll=trig_range(m+17),drs=trig_range(m+19);
    Box next{inf,inf,inf,-inf,-inf,-inf};
    for(const V& v:tri){
        IV p{{{v[0],v[0]},{v[1],v[1]},{v[2],v[2]}}};
        p=rx(p,drs);
        for(int j=0;j<3;++j)p[j]=sum(p[j],{m[12+j],m[12+j]});
        p=rx(rz(p,roll),pitch);
        p[1]=sum(p[1],{m[21],m[22]});
        for(int k=0;k<3;++k){
            Interval x{m[9+k],m[9+k]};
            for(int j=0;j<3;++j)x=sum(x,mul_i({m[3*j+k],m[3*j+k]},p[j]));
            next[k]=std::min(next[k],x.lo);next[k+3]=std::max(next[k+3],x.hi);
        }
    }
    for(int k=0;k<3;++k){
        next[k]=down(next[k]-guard);next[k+3]=up(next[k+3]+guard);
        if(!std::isfinite(next[k])||!std::isfinite(next[k+3])||std::abs(next[k])>20000||std::abs(next[k+3])>20000)return false;
    }
    out=next;return true;
}

// GEO-05B2B2C: anchored telescoping link, not a multibody solver.
// A=Rx(pitch)*Rz(roll)*inner+heave*Y, B=outer in model space.
// For mesh-local p=(x,y,z), lambda=1/2+y/authored_height.
// The axial center is (1-lambda)A+lambda B. The radial offset
// has Euclidean norm sqrt(x*x+z*z) for ANY alignment twist.
// Bound its world projection by (|x|+|z|)*sum_j |root[k,j]|.
// This loses radial direction information but cannot omit a valid
// trajectory in the admitted parameter box, even during twist.
// Reject if a noncollapsed link cannot be certified by an axis gap.
inline bool linkage_bounds(const T& tri,const double* m,Box& out){
    if(std::fegetround()!=FE_TONEAREST)return false;
    for(int i=0;i<19;++i)if(!valid(m[i]))return false;
    if(m[18]<0.001||!angle_range(m+19)||!angle_range(m+21))return false;
    if(!valid(m[23])||!valid(m[24])||m[23]>m[24])return false;
    for(const V& v:tri)for(double x:v)if(!valid(x))return false;
    IV a{{{m[12],m[12]},{m[13],m[13]},{m[14],m[14]}}};
    a=rx(rz(a,trig_range(m+21)),trig_range(m+19));
    a[1]=sum(a[1],{m[23],m[24]});
    bool separated=false;
    for(int j=0;j<3;++j){
        auto d=sum({m[15+j],m[15+j]},negate(a[j]));
        if(d.lo>0.001||d.hi<-0.001)separated=true;
    }
    if(!separated)return false;
    IV norm1{};
    for(int k=0;k<3;++k){
        norm1[k]={0,0};
        for(int j=0;j<3;++j){
            double x=std::abs(m[3*j+k]);
            norm1[k]=sum(norm1[k],{x,x});
        }
    }
    Box next{inf,inf,inf,-inf,-inf,-inf};
    for(const V& v:tri){
        Interval l=sum({0.5,0.5},divide_positive({v[1],v[1]},m[18]));
        Interval om=sum({1,1},negate(l));
        IV center{};
        for(int j=0;j<3;++j)center[j]=sum(mul_i(om,a[j]),mul_i(l,{m[15+j],m[15+j]}));
        Interval radial=sum({std::abs(v[0]),std::abs(v[0])},{std::abs(v[2]),std::abs(v[2])});
        for(int k=0;k<3;++k){
            Interval x{m[9+k],m[9+k]};
            for(int j=0;j<3;++j)x=sum(x,mul_i({m[3*j+k],m[3*j+k]},center[j]));
            double pad=mul_i(radial,norm1[k]).hi;
            x=sum(x,{-pad,pad});
            next[k]=std::min(next[k],x.lo);next[k+3]=std::max(next[k+3],x.hi);
        }
    }
    for(int k=0;k<3;++k){
        next[k]=down(next[k]-guard);next[k+3]=up(next[k+3]+guard);
        if(!std::isfinite(next[k])||!std::isfinite(next[k+3])||std::abs(next[k])>20000||std::abs(next[k+3])>20000)return false;
    }
    out=next;return true;
}

// GEO-06A: global vehicle envelope of a previously certified local box.
// World path R_y(theta)*p + quadratic Bezier translation. theta is in
// the admitted interval [-1,1]; translation hull encloses all u in [0,1].
// Independent angular/translation bounds include correlated paths too.
// This is an outer envelope, not a tight trajectory or contact witness.
struct GlobalMotion {TrigRange yaw;IV translation;};
inline bool global_motion(const double* d,GlobalMotion& out){
    if(std::fegetround()!=FE_TONEAREST||!angle_range(d))return false;
    for(int i=2;i<11;++i)if(!valid(d[i]))return false;
    out.yaw=trig_range(d);
    for(int k=0;k<3;++k)out.translation[k]={std::min({d[2+k],d[5+k],d[8+k]}),
                                           std::max({d[2+k],d[5+k],d[8+k]})};
    return true;
}
inline bool global_box(const Box& box,const GlobalMotion& m,Box& out){
    IV p{};
    for(int k=0;k<3;++k){
        if(!std::isfinite(box[k])||!std::isfinite(box[k+3])||box[k]>box[k+3]||
           std::abs(box[k])>20000||std::abs(box[k+3])>20000)return false;
        p[k]={box[k],box[k+3]};
    }
    IV q{sum(mul_i(p[0],m.yaw.c),mul_i(p[2],m.yaw.s)),p[1],
         sum(negate(mul_i(p[0],m.yaw.s)),mul_i(p[2],m.yaw.c))};
    Box next{};
    for(int k=0;k<3;++k){
        auto v=sum(q[k],m.translation[k]);
        next[k]=down(v.lo-guard);next[k+3]=up(v.hi+guard);
        if(!std::isfinite(next[k])||!std::isfinite(next[k+3])||std::abs(next[k])>20000||std::abs(next[k+3])>20000)return false;
    }
    out=next;return true;
}

}
