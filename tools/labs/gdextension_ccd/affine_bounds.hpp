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
}
