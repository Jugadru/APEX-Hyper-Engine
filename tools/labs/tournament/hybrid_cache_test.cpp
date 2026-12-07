#include "hybrid_native.hpp"
#include <iostream>
#include <random>
int main(){try{
 using namespace hn;
 auto req=[](bool ok){if(!ok)throw std::runtime_error("cache differential mismatch");};
 auto eq=[](const IT& a,const IT& b){for(int i=0;i<3;++i)for(int j=0;j<3;++j)if(a[i][j].lo!=b[i][j].lo||a[i][j].hi!=b[i][j].hi)return false;return true;};
 std::mt19937_64 rng(30651403);auto value=[&](){return double(int(rng()%4097)-2048)/1024;};
 std::vector<T> a(64),b(64);
 for(auto* mesh:{&a,&b})for(auto& tri:*mesh)for(auto& p:tri)for(auto& x:p)x=value();
 V o{.25,-.125,.5},v{-2,.125,3},wa{0,-.4,0},wb{0,.6,0};
 std::vector<double> ts{0,-0.,.2,std::nextafter(.2,0.),std::nextafter(0.,1.),.1,.05};
 for(int k=0;k<5000;++k)ts.push_back(double(rng()%1048576)/5242880.);
 CacheCounts total{};int samples=0,invalid=0;
 for(int epoch=0;epoch<2;++epoch){
  if(epoch){a[0][0][0]+=1;wb[1]=-.5;o[1]+=.25;}
  SnapshotCache c(a,b,o,v,wa,wb);
  for(std::size_t k=0;k<ts.size();++k){
   std::size_t i=k%64,j=(k*7)%64;Motion m{a[i],b[j],o,v,wa,wb};
   Prepared direct(m),cached(m,c,i,j);auto x=direct.pose(ts[k]),y=cached.pose(ts[k]),z=cached.pose(ts[k]);
   req(eq(x.first,y.first)&&eq(x.second,y.second)&&eq(y.first,z.first)&&eq(y.second,z.second));req(direct.accel.lo==cached.accel.lo&&direct.accel.hi==cached.accel.hi);samples+=2;
  }
  Motion wrong{a[0],b[0],o,v,wa,wb};wrong.o[0]+=1;try{Prepared p(wrong,c,0,0);}catch(const std::runtime_error&){++invalid;}
  req(c.counts.pose_hits>0&&c.counts.pose_misses>SnapshotCache::pose_slots&&c.counts.time_misses>SnapshotCache::time_slots);
  total.geometry_hits+=c.counts.geometry_hits;total.pose_hits+=c.counts.pose_hits;total.pose_misses+=c.counts.pose_misses;total.time_hits+=c.counts.time_hits;total.time_misses+=c.counts.time_misses;
 }
 req(invalid==2);
 std::cout<<"APEX_HYBRID_CACHE_TEST {\"status\":\"PASS\",\"samples\":"<<samples<<",\"epochs\":2,\"invalid\":"<<invalid<<",\"geometry_hits\":"<<total.geometry_hits<<",\"pose_hits\":"<<total.pose_hits<<",\"pose_misses\":"<<total.pose_misses<<",\"time_hits\":"<<total.time_hits<<",\"time_misses\":"<<total.time_misses<<"}\n";return 0;
 }catch(const std::exception& e){std::cerr<<e.what()<<"\n";return 1;}}
