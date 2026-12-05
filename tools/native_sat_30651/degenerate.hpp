#pragma once
// Included inside ccd namespace after the homologated scalar CCD kernel.
// Arbitrary projection axes can certify separation, not intersection.
// Degenerate geometry is never silently removed or promoted to a witness.
double degenerate_gap(T a,T b){
 V origin=a[0];for(V& p:a)p=sub(p,origin);for(V& p:b)p=sub(p,origin);
 std::vector<V> axes{{1,0,0},{0,1,0},{0,0,1}};T ea,eb;
 for(int i=0;i<3;++i){ea[i]=sub(a[(i+1)%3],a[i]);eb[i]=sub(b[(i+1)%3],b[i]);}
 V na=cross(ea[0],ea[1]),nb=cross(eb[0],eb[1]);axes.push_back(na);axes.push_back(nb);
 for(V x:ea){axes.push_back(cross(na,x));for(V y:eb)axes.push_back(cross(x,y));}
 for(V y:eb)axes.push_back(cross(nb,y));
 for(V p:a)for(V q:b){
  V d=sub(q,p);axes.push_back(d);
  for(V x:ea){V u;if(unit(x,u))axes.push_back(sub(d,mul(u,dot(d,u))));}
  for(V y:eb){V u;if(unit(y,u))axes.push_back(sub(d,mul(u,dot(d,u))));}
 }
 double g=-inf;for(V raw:axes)g=std::max(g,axis_gap(a,b,raw));return g;
}
double degenerate_sample(const Row& r,double t){
 T a=rotate(r.a,r.wa,t),b=rotate(r.b,r.wb,t);
 V o=add(r.o,mul(add(r.v,mul(r.acc,0.5*t)),t));for(V& p:b)p=add(p,o);
 return degenerate_gap(a,b);
}
Hit sweep_degenerate(const SweepRow& input){
 const Row& r=input.motion;double duration=input.duration,begin=input.begin;
 if(!finite(r.o)||!finite(r.v)||!finite(r.acc)||!finite(r.wa)||!finite(r.wb)||
    !std::isfinite(duration)||duration<0||duration>2||!std::isfinite(begin)||begin<0||begin>duration)return {INVALID};
 for(V p:r.a)if(!finite(p))return {DEGENERATE_OR_INVALID};
 for(V p:r.b)if(!finite(p))return {DEGENERATE_OR_INVALID};
 constexpr double space_eps=1e-7,time_eps=1e-7;constexpr int max_nodes=65536;
 double ra=radius(r.a),rb=radius(r.b);
 double speed=std::max(norm(r.v),norm(add(r.v,mul(r.acc,duration))))+norm(r.wa)*ra+norm(r.wb)*rb;
 double scale=ra+rb+norm(r.o)+speed*duration;
 if(!std::isfinite(scale)||scale>10000||std::max(norm(r.wa),norm(r.wb))*duration>10000)return {INVALID};
 std::vector<std::array<double,2>> stack{{begin,duration}};int nodes=0;
 while(!stack.empty()){
  auto interval=stack.back();stack.pop_back();double lo=interval[0],hi=interval[1];
  if(nodes>=max_nodes)return {UNRESOLVED,lo,duration,0,nodes};
  ++nodes;double mid=(lo+hi)*0.5,g=degenerate_sample(r,mid);
  if(std::isfinite(g)&&g>speed*(hi-lo)*0.5+space_eps)continue;
  if(!std::isfinite(g)||hi-lo<=time_eps||speed==0)return {UNRESOLVED,lo,duration,0,nodes};
  stack.push_back({mid,hi});stack.push_back({lo,mid});
 }
 return {NO_CONTACT,duration,duration,0,nodes};
}
