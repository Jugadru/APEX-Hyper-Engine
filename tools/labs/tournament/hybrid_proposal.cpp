// Experimental nonlinear chord proposal generator. Never certifies physical contact or separation.
#define APEX_TOURNAMENT_NO_MAIN
#include "native.cpp"
#include <iomanip>
T yaw_pose(const T& a,V w,double t,V o,V v){
 T out=a;double c=std::cos(w[1]*t),s=std::sin(w[1]*t);
 for(V& p:out)p={c*p[0]+s*p[2]+o[0]+v[0]*t,p[1]+o[1]+v[1]*t,-s*p[0]+c*p[2]+o[2]+v[2]*t};
 return out;
}
int main(){try{
 variant="bucket-adaptive";int count=0;
 while(std::cin>>count){
  double h;T a,b;V o,v,wa,wb,z{0,0,0};
  check(bool(std::cin>>h)&&h>=0&&h<=.2+1e-15,"duration");
  for(auto* mesh:{&a,&b})for(auto& point:*mesh)for(double& x:point)check(bool(std::cin>>x)&&std::isfinite(x),"vertex");
  for(V* vec:{&o,&v,&wa,&wb})for(double& x:*vec)check(bool(std::cin>>x)&&std::isfinite(x),"motion");
  check(wa[0]==0&&wa[2]==0&&wb[0]==0&&wb[2]==0,"yaw domain");
  auto calls=raw_calls,refined=refined_calls,unresolved=unresolved_queries;
  double proposal=-1,dt=h/8;
  // Chord error per point <= acceleration bound * dt^2 / 8.
  // Inflation is merely heuristic in binary64; mathematical authority is external.
  double ms=(wa[1]*wa[1]*radius(a)+wb[1]*wb[1]*radius(b))*dt*dt/8+1e-12;
  for(int k=0;k<8&&proposal<0;++k){
   double l=k*dt,u=(k+1)*dt;
   T a0=yaw_pose(a,wa,l,z,z),a1=yaw_pose(a,wa,u,z,z);
   T b0=yaw_pose(b,wb,l,o,v),b1=yaw_pose(b,wb,u,o,v);
   double best=inf;
   auto take=[&](Answer x){if(x.possible)best=std::min(best,x.toi);};
   for(int i=0;i<3;++i){
    take(solve(true,Quad{p(a0[i]),p(b0[0]),p(b0[1]),p(b0[2])},Quad{p(a1[i]),p(b1[0]),p(b1[1]),p(b1[2])},ms));
    take(solve(true,Quad{p(b0[i]),p(a0[0]),p(a0[1]),p(a0[2])},Quad{p(b1[i]),p(a1[0]),p(a1[1]),p(a1[2])},ms));
    for(int j=0;j<3;++j)take(solve(false,Quad{p(a0[i]),p(a0[(i+1)%3]),p(b0[j]),p(b0[(j+1)%3])},Quad{p(a1[i]),p(a1[(i+1)%3]),p(b1[j]),p(b1[(j+1)%3])},ms));
   }
   if(std::isfinite(best))proposal=std::min(h,l+(u-l)*best);
  }
  std::cout<<std::setprecision(17)<<count<<" "<<proposal<<" "<<raw_calls-calls<<" "<<refined_calls-refined<<" "<<unresolved_queries-unresolved<<std::endl;
 }
 check(std::cin.eof(),"trailing proposal input");return 0;
 }catch(const std::exception& e){std::cerr<<"hybrid proposal failed: "<<e.what()<<std::endl;return 1;}}
