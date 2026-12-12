struct Context {
 double mid,rate,co=1.,si=0.,om=0.;bool rot;V center,u{},translation_pad{};
 explicit Context(const Motion& m){
  mid=m.h*.5;rate=norm(m.w);
  center=add(m.o,mul(add(m.v,mul(m.a,.5*mid)),mid));
  V end_v=add(m.v,mul(m.a,m.h));
  for(int k=0;k<3;++k)translation_pad[k]=std::max(std::abs(m.v[k]),std::abs(end_v[k]))*mid;
  rot=rate!=0&&mid!=0;
  if(rot){u=mul(m.w,1./rate);co=std::cos(rate*mid);si=std::sin(rate*mid);om=1.-co;}
 }
};
static Box one(const T& t,const Context& c){
 double rotation_pad=radius_t(t)*c.rate*c.mid;Box box{inf,inf,inf,-inf,-inf,-inf};
 for(V p:t){
  if(c.rot)p=add(add(mul(p,c.co),mul(cross(c.u,p),c.si)),mul(c.u,dot(c.u,p)*c.om));
  V q=add(p,c.center);
  for(int k=0;k<3;++k){box[k]=std::min(box[k],q[k]);box[k+3]=std::max(box[k+3],q[k]);}
 }
 for(int k=0;k<3;++k){double pad=rotation_pad+c.translation_pad[k]+guard;box[k]-=pad;box[k+3]+=pad;}
 return box;
}
