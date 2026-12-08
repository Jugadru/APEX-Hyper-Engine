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

}
